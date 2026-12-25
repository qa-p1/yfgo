//! Makes the search index of a region, `places.yfs`. Places come in any order and wait on disk, so a region of a million
//! places needs little memory. The parts of the file are described in `index.rs`.
use crate::area::format::{beside, number, put_varint};
use crate::many::{many, threads};
use crate::mvt::piece;
use crate::search::index::{MAGIC, PARTS, VERSION, ZOOM};
use crate::search::kinds::{kinds, Kind};
use crate::search::place::{flag, Place};
use crate::search::words::{is_unspaced, latin, plain, sound};
use crate::{Error, Point, Result, Stop};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

/// Places in one packed block.
pub(crate) const BLOCK: usize = 64;
/// How much the words may take in memory before they go to disk.
const WORDS: usize = 48 << 20;
/// Places that one core works on at a time.
const PIECE: usize = BLOCK * 16;

/// A street with its lines and the numbers of its houses.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Street {
    pub name: String,
    pub names: Vec<(String, String)>,
    pub lines: Vec<Vec<Point>>,
    pub houses: Vec<(String, Point)>,
    /// The quarter or town it is in.
    pub area: String,
}

struct Waiting {
    square: u32,
    /// Sorted down: the best known of a square comes first.
    known: u8,
    from: u64,
    length: u32,
    extra: u32,
}

pub struct Builder {
    to: PathBuf,
    spill: BufWriter<File>,
    end: u64,
    waiting: Vec<Waiting>,
    /// Squares that a street goes through beside its own: square, number in `waiting`.
    passing: Vec<(u32, u32)>,
}

/// Places as a [`Builder`] wants them. Every core can fill one of its own.
#[derive(Default)]
pub struct Ready {
    raw: Vec<u8>,
    waiting: Vec<Waiting>,
}

impl Ready {
    pub fn put(&mut self, p: &Place) {
        self.add(p, &[]);
    }

    fn add(&mut self, p: &Place, extra: &[u8]) {
        if !p.at.0.is_finite() || !p.at.1.is_finite() {
            return;
        }
        let from = self.raw.len();
        p.write(p.kind.0 as u64, &mut self.raw);
        self.waiting.push(Waiting {
            square: square_of(p.at),
            known: (p.known.clamp(0.0, 1.0) * 255.0) as u8,
            from: from as u64,
            length: (self.raw.len() - from) as u32,
            extra: extra.len() as u32,
        });
        self.raw.extend(extra);
    }
}

/// Some blocks of places that lie side by side in the index.
struct Piece {
    /// The keys begin at 0 here.
    hot: Vec<u8>,
    keys: Vec<u8>,
    ids: Vec<u8>,
    areas: Vec<u8>,
    cold: Vec<Vec<u8>>,
    words: Vec<(Box<str>, Vec<u32>)>,
}

impl Piece {
    fn new(from: usize, l: &[u32], waiting: &[Waiting], all: &[u8], list: &[Kind]) -> Result<Self> {
        let mut o = Self {
            hot: Vec::with_capacity(20 * l.len()),
            keys: vec![],
            ids: Vec::with_capacity(8 * l.len()),
            areas: vec![],
            cold: vec![],
            words: vec![],
        };
        let mut words: HashMap<Box<str>, Vec<u32>> = HashMap::new();
        let mut pack = zstd::bulk::Compressor::new(6)?;
        for (at, block) in l.chunks(BLOCK).enumerate() {
            let mut raw = vec![];
            for (j, &w) in block.iter().enumerate() {
                let (i, w) = ((from + at * BLOCK + j) as u32, &waiting[w as usize]);
                let (a, b) = (w.from as usize, w.from as usize + w.length as usize);
                let p = Place::read(all.get(a..b).unwrap_or(&[]), &mut 0, list)?;
                let key = key(&p);
                words_into(&mut words, &key, i);
                o.hot.extend(((p.at.0 * 1e7).round() as i32).to_le_bytes());
                o.hot.extend(((p.at.1 * 1e7).round() as i32).to_le_bytes());
                o.hot.extend((o.keys.len() as u32).to_le_bytes());
                o.hot.extend(p.flags.to_le_bytes());
                o.hot.extend(p.kind.0.to_le_bytes());
                o.hot.extend([w.known, 0]);
                o.keys.extend(key.as_bytes());
                o.ids.extend(p.id.to_le_bytes());
                let about = kinds().about(p.kind);
                if about.group == "area" && about.id != "street" {
                    o.areas.extend(i.to_le_bytes());
                }
                write_cold(&p, all.get(b..b + w.extra as usize).unwrap_or(&[]), &mut raw);
            }
            o.cold.push(pack.compress(&raw)?);
        }
        o.words = words.into_iter().collect();
        Ok(o)
    }
}

/// Adds the words of a place to a list of words.
fn words_into(all: &mut HashMap<Box<str>, Vec<u32>>, key: &str, place: u32) {
    for w in words_of(key) {
        // Longer than any word that somebody types.
        let end = w.char_indices().nth(40).map_or(w.len(), |c| c.0);
        match all.get_mut(&w[..end]) {
            Some(l) => {
                if l.last() != Some(&place) {
                    l.push(place);
                }
            }
            None => drop(all.insert(w[..end].into(), vec![place])),
        }
    }
}

pub(crate) fn square_of(at: Point) -> u32 {
    let (x, y) = piece(ZOOM, at);
    (number(ZOOM, x, y) - crate::area::format::first(ZOOM)) as u32
}

impl Builder {
    pub fn new(to: &Path) -> Result<Self> {
        let spill = File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(true)
            .open(beside(to, "places"))?;
        Ok(Self {
            to: to.into(),
            spill: BufWriter::with_capacity(1 << 18, spill),
            end: 0,
            waiting: vec![],
            passing: vec![],
        })
    }

    pub fn len(&self) -> usize {
        self.waiting.len()
    }

    pub fn is_empty(&self) -> bool {
        self.waiting.is_empty()
    }

    pub fn put(&mut self, p: &Place) -> Result<()> {
        self.add(p, &[])
    }

    fn add(&mut self, p: &Place, extra: &[u8]) -> Result<()> {
        let mut r = Ready::default();
        r.add(p, extra);
        self.take(r)
    }

    /// Takes places that were made ready somewhere else.
    pub fn take(&mut self, r: Ready) -> Result<()> {
        if self.waiting.len() + r.waiting.len() >= u32::MAX as usize {
            return Ok(());
        }
        self.spill.write_all(&r.raw)?;
        self.waiting.extend(r.waiting.into_iter().map(|w| Waiting {
            from: w.from + self.end,
            ..w
        }));
        self.end += r.raw.len() as u64;
        Ok(())
    }

    /// A street is found by its name, and its houses by their numbers.
    pub fn street(&mut self, s: &Street) -> Result<()> {
        let Some(longest) = s.lines.iter().max_by_key(|l| l.len()).filter(|l| !l.is_empty()) else {
            return Ok(());
        };
        let at = longest[longest.len() / 2];
        let square = square_of(at);
        let length: f64 = s
            .lines
            .iter()
            .flat_map(|l| l.windows(2))
            .map(|w| crate::metres(w[0], w[1]))
            .sum();
        let p = Place {
            id: crate::search::place::other_id(&format!("street {} {}", s.name, square >> 4)),
            names: s.names.clone(),
            area: s.area.clone(),
            // A long street is better known than a lane.
            known: (length as f32 / 20_000.0).clamp(0.02, 0.3),
            ..Place::new(&s.name, "street", at)
        };
        let mut squares: Vec<u32> = s.lines.iter().flat_map(|l| squares_along(l)).collect();
        squares.sort_unstable();
        squares.dedup();
        let i = self.waiting.len() as u32;
        self.add(&p, &write_street(s, at))?;
        if self.waiting.len() as u32 > i {
            self.passing
                .extend(squares.into_iter().filter(|&q| q != square).map(|q| (q, i)));
        }
        Ok(())
    }

    /// Takes back everything that was put here.
    pub fn forget(self) {
        drop(self.spill);
        let _ = std::fs::remove_file(beside(&self.to, "places"));
    }

    /// Writes the index. It gets its name only when it is whole.
    pub fn finish(mut self, made: i64, stop: &Stop) -> Result<()> {
        self.spill.flush()?;
        let done = self.write(made, stop);
        let _ = std::fs::remove_file(beside(&self.to, "places"));
        for n in ["keys", "cold", "ids", "part"] {
            if done.is_err() {
                let _ = std::fs::remove_file(beside(&self.to, n));
            }
        }
        done
    }

    fn write(&mut self, made: i64, stop: &Stop) -> Result<()> {
        // SAFETY: this file is ours, and nobody writes to it from here on.
        let map = match self.end {
            0 => None,
            _ => Some(unsafe { memmap2::Mmap::map(self.spill.get_ref())? }),
        };
        let all: &[u8] = map.as_deref().unwrap_or(&[]);
        let n = self.waiting.len();
        let mut order: Vec<u32> = (0..n as u32).collect();
        order.sort_unstable_by_key(|&i| {
            let w = &self.waiting[i as usize];
            (w.square, 255 - w.known, i)
        });
        let mut out = Parts::new(&self.to)?;
        let list: Vec<_> = kinds().all().map(|k| k.0).collect();
        let mut names = String::new();
        kinds().all().for_each(|k| {
            names.push_str(&k.1.id);
            names.push('\n');
        });
        names.push('\n');
        kinds().flags().iter().for_each(|f| {
            names.push_str(&f.id);
            names.push('\n');
        });
        out.part(0, names.as_bytes())?;

        let mut words = Words::new(&self.to);
        let mut squares: Vec<u8> = vec![];
        let mut last_square = None;
        for (i, &w) in order.iter().enumerate() {
            let q = self.waiting[w as usize].square;
            if last_square != Some(q) {
                squares.extend(q.to_le_bytes());
                squares.extend((i as u32).to_le_bytes());
                last_square = Some(q);
            }
        }
        let mut areas: Vec<u8> = vec![];
        let (mut keys, mut cold) = (Side::new(&self.to, "keys")?, Side::new(&self.to, "cold")?);
        let mut cold_at: Vec<u8> = vec![];
        let mut ids = Side::new(&self.to, "ids")?;
        out.begin();
        // Every core makes some blocks, and this one puts them side by side.
        let pieces: Vec<(usize, &[u32])> = (0..).step_by(PIECE).zip(order.chunks(PIECE)).collect();
        for l in pieces.chunks(threads() * 4) {
            if stop.stopped() {
                return Err(Error::Stopped);
            }
            for p in many(l, |(from, l)| Piece::new(*from, l, &self.waiting, all, &list)) {
                let mut p = p?;
                for h in p.hot.as_chunks_mut::<20>().0 {
                    let at = u32::from_le_bytes([h[8], h[9], h[10], h[11]]) as u64 + keys.end;
                    h[8..12].copy_from_slice(&(at as u32).to_le_bytes());
                }
                out.more(&p.hot)?;
                keys.put(&p.keys)?;
                ids.put(&p.ids)?;
                areas.extend(p.areas);
                for b in p.cold {
                    cold_at.extend((cold.end as u32).to_le_bytes());
                    cold.put(&b)?;
                }
                for (w, l) in p.words {
                    words.add(w, l);
                }
                words.rest()?;
            }
        }
        if keys.end > u32::MAX as u64 || cold.end > u32::MAX as u64 {
            return Err(Error::Broken("the region has too many places for one index".into()));
        }
        // One more, so that the end of the last key is known.
        let mut hot = vec![0; 8];
        hot.extend((keys.end as u32).to_le_bytes());
        hot.extend([0; 8]);
        out.more(&hot)?;
        out.end(1)?;
        squares.extend(u32::MAX.to_le_bytes());
        squares.extend((n as u32).to_le_bytes());
        out.part(2, &squares)?;
        drop(squares);
        out.side(3, keys)?;
        out.side(4, cold)?;
        out.side(10, ids)?;
        cold_at.extend(0u32.to_le_bytes());
        out.part(5, &cold_at)?;
        drop(cold_at);
        words.finish(&mut out, &self.waiting, &order, stop)?;
        // The numbers of the streets are known only now.
        let mut place_of = vec![0u32; n];
        order
            .iter()
            .enumerate()
            .for_each(|(i, &w)| place_of[w as usize] = i as u32);
        let mut pass: Vec<(u32, u32)> = self.passing.iter().map(|p| (p.0, place_of[p.1 as usize])).collect();
        pass.sort_unstable();
        let mut b = Vec::with_capacity(pass.len() * 8);
        for (s, i) in pass {
            b.extend(s.to_le_bytes());
            b.extend(i.to_le_bytes());
        }
        out.part(8, &b)?;
        out.part(9, &areas)?;
        out.finish(n as u32, made)
    }
}

/// All the ways a place is written, plain, with a line for each: its name first, then other names, then those that are not
/// in Latin letters again in Latin letters.
pub(crate) fn key(p: &Place) -> String {
    let mut list: Vec<String> = vec![plain(&p.name)];
    let mut foreign: Vec<String> = vec![];
    for n in std::iter::once(&p.name).chain(p.names.iter().map(|n| &n.1)).take(80) {
        let w = plain(n);
        let l = latin(&w);
        if l != w && !foreign.iter().any(|f| *f == *l) {
            foreign.push(l.into_owned());
        }
        if !list.contains(&w) {
            list.push(w);
        }
    }
    if !p.brand.is_empty() {
        let b = plain(&p.brand);
        if !list[0].contains(&b) && !b.is_empty() {
            list.push(b);
        }
    }
    for f in foreign {
        if !list.contains(&f) {
            list.push(f);
        }
    }
    let mut o = String::new();
    for (i, l) in list.iter().enumerate() {
        // Names in a hundred languages are cut, never in the middle of one.
        if i > 0 && o.len() + l.len() > 1500 {
            break;
        }
        if i > 0 {
            o.push('\n');
        }
        o.push_str(l);
    }
    o
}

fn write_cold(p: &Place, extra: &[u8], b: &mut Vec<u8>) {
    p.write_words(b);
    put_varint(b, extra.len() as u64);
    b.extend(extra);
}

/// The squares that a line goes through.
fn squares_along(l: &[Point]) -> Vec<u32> {
    let mut o: Vec<u32> = vec![square_of(l[0])];
    for w in l.windows(2) {
        let steps = (crate::metres(w[0], w[1]) / 300.0).ceil().clamp(1.0, 1000.0) as usize;
        for i in 1..=steps {
            let t = i as f64 / steps as f64;
            let q = square_of((w[0].0 + (w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t));
            if o.last() != Some(&q) {
                o.push(q);
            }
        }
    }
    o
}

fn zig(v: i64) -> u64 {
    ((v << 1) ^ (v >> 63)) as u64
}

pub(crate) fn unzig(v: u64) -> i64 {
    (v >> 1) as i64 ^ -((v & 1) as i64)
}

/// Lines and houses as steps of a millionth of a degree from the place of the street.
fn write_street(s: &Street, at: Point) -> Vec<u8> {
    let mut b = vec![];
    let whole = |p: Point| ((p.0 * 1e6).round() as i64, (p.1 * 1e6).round() as i64);
    let mut last = whole(at);
    let mut step = |b: &mut Vec<u8>, p: Point| {
        let q = whole(p);
        put_varint(b, zig(q.0 - last.0));
        put_varint(b, zig(q.1 - last.1));
        last = q;
    };
    put_varint(&mut b, s.lines.len() as u64);
    for l in &s.lines {
        put_varint(&mut b, l.len() as u64);
        l.iter().for_each(|&p| step(&mut b, p));
    }
    put_varint(&mut b, s.houses.len() as u64);
    for (n, p) in &s.houses {
        let n = &n.as_bytes()[..n.len().min(60)];
        put_varint(&mut b, n.len() as u64);
        b.extend(n);
        step(&mut b, *p);
    }
    b
}

/// A part that grows on disk beside the index while others are written.
struct Side {
    path: PathBuf,
    file: BufWriter<File>,
    end: u64,
}

impl Side {
    fn new(to: &Path, name: &str) -> Result<Self> {
        let path = beside(to, name);
        Ok(Self {
            file: BufWriter::with_capacity(1 << 17, File::create(&path)?),
            path,
            end: 0,
        })
    }
    fn put(&mut self, b: &[u8]) -> Result<()> {
        self.file.write_all(b)?;
        self.end += b.len() as u64;
        Ok(())
    }
}

/// The parts of the new file, one after the other.
pub(crate) struct Parts {
    to: PathBuf,
    file: BufWriter<File>,
    at: [(u64, u64); PARTS],
    end: u64,
    from: u64,
    /// Checksum of the dictionary.
    sum: u32,
}

const HEAD: u64 = 8 + 4 + 4 + 8 + PARTS as u64 * 16 + 4;

impl Parts {
    fn new(to: &Path) -> Result<Self> {
        let mut file = BufWriter::with_capacity(1 << 18, File::create(beside(to, "part"))?);
        file.write_all(&[0; HEAD as usize])?;
        Ok(Self {
            to: to.into(),
            file,
            at: [(0, 0); PARTS],
            end: HEAD,
            from: 0,
            sum: 0,
        })
    }
    fn begin(&mut self) {
        self.from = self.end;
    }
    fn more(&mut self, b: &[u8]) -> Result<()> {
        self.file.write_all(b)?;
        self.end += b.len() as u64;
        Ok(())
    }
    fn end(&mut self, i: usize) -> Result<()> {
        self.at[i] = (self.from, self.end - self.from);
        Ok(())
    }
    fn part(&mut self, i: usize, b: &[u8]) -> Result<()> {
        self.begin();
        self.more(b)?;
        self.end(i)
    }
    fn side(&mut self, i: usize, s: Side) -> Result<()> {
        drop(s.file.into_inner().map_err(|e| Error::from(e.into_error()))?);
        self.begin();
        self.end += std::io::copy(&mut File::open(&s.path)?, &mut self.file)?;
        std::fs::remove_file(&s.path)?;
        self.end(i)
    }
    fn finish(mut self, n: u32, made: i64) -> Result<()> {
        self.file.seek(SeekFrom::Start(0))?;
        self.file.write_all(MAGIC)?;
        self.file.write_all(&VERSION.to_le_bytes())?;
        self.file.write_all(&n.to_le_bytes())?;
        self.file.write_all(&made.to_le_bytes())?;
        for (a, l) in self.at {
            self.file.write_all(&a.to_le_bytes())?;
            self.file.write_all(&l.to_le_bytes())?;
        }
        self.file.write_all(&self.sum.to_le_bytes())?;
        let f = self.file.into_inner().map_err(|e| Error::from(e.into_error()))?;
        f.sync_all()?;
        drop(f);
        std::fs::rename(beside(&self.to, "part"), &self.to)?;
        Ok(())
    }
}

/// Words with the places they are in. What does not fit into memory is sorted into files and joined at the end.
struct Words {
    to: PathBuf,
    now: HashMap<Box<str>, Vec<u32>>,
    size: usize,
    runs: Vec<PathBuf>,
}

/// The words of a key: all of them, and for scripts without spaces also every later beginning of a word.
pub(crate) fn words_of(key: &str) -> Vec<&str> {
    let mut l: Vec<&str> = vec![];
    for w in key.split(['\n', ' ']).filter(|w| !w.is_empty()) {
        l.push(w);
        if w.chars().next().is_some_and(is_unspaced) {
            l.extend(
                w.char_indices()
                    .skip(1)
                    .take(12)
                    .filter(|(_, c)| is_unspaced(*c))
                    .map(|(i, _)| &w[i..]),
            );
        }
    }
    l.sort_unstable();
    l.dedup();
    l
}

impl Words {
    fn new(to: &Path) -> Self {
        Self {
            to: to.into(),
            now: HashMap::new(),
            size: 0,
            runs: vec![],
        }
    }

    /// A word with its places. They come after all that are here already.
    fn add(&mut self, w: Box<str>, mut places: Vec<u32>) {
        self.size += places.len() * 4;
        match self.now.get_mut(&w) {
            Some(l) => l.append(&mut places),
            None => {
                self.size += w.len() + 68;
                self.now.insert(w, places);
            }
        }
    }

    /// Goes to disk when it is too much for the memory.
    fn rest(&mut self) -> Result<()> {
        if self.size > WORDS {
            self.spill()?;
        }
        Ok(())
    }

    fn spill(&mut self) -> Result<()> {
        let mut l: Vec<(Box<str>, Vec<u32>)> = std::mem::take(&mut self.now).into_iter().collect();
        self.size = 0;
        l.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        let p = beside(&self.to, &format!("words{}", self.runs.len()));
        let mut f = BufWriter::new(File::create(&p)?);
        for (w, ids) in l {
            f.write_all(&(w.len() as u32).to_le_bytes())?;
            f.write_all(&(ids.len() as u32).to_le_bytes())?;
            f.write_all(w.as_bytes())?;
            for i in ids {
                f.write_all(&i.to_le_bytes())?;
            }
        }
        f.flush()?;
        self.runs.push(p);
        Ok(())
    }

    /// Writes the lists of places (part 7) and the dictionary (part 6).
    fn finish(mut self, out: &mut Parts, waiting: &[Waiting], order: &[u32], stop: &Stop) -> Result<()> {
        if !self.runs.is_empty() {
            self.spill()?;
        }
        let known = |i: u32| waiting[order[i as usize] as usize].known;
        // Sounds are kept in memory: there are only as many as different words.
        let mut dictionary: Vec<(Vec<u8>, u64)> = vec![];
        let mut sounds: Vec<(Vec<u8>, u64)> = vec![];
        let mut at = 0u64;
        out.begin();
        let mut one = |out: &mut Parts, w: &str, ids: &[u32]| -> Result<()> {
            let value = if let [only] = ids {
                (*only as u64) << 1 | 1
            } else {
                let b = postings(ids, &known);
                out.more(&b)?;
                let v = at << 1;
                at += b.len() as u64;
                v
            };
            dictionary.push((w.as_bytes().to_vec(), value));
            if w.len() > 2 && w.bytes().all(|b| b.is_ascii_lowercase()) {
                let mut k = vec![1];
                k.extend(sound(w).as_bytes());
                k.push(0);
                k.extend(w.as_bytes());
                sounds.push((k, value));
            }
            Ok(())
        };
        if self.runs.is_empty() {
            let mut l: Vec<(Box<str>, Vec<u32>)> = std::mem::take(&mut self.now).into_iter().collect();
            l.sort_unstable_by(|a, b| a.0.cmp(&b.0));
            for (i, (w, ids)) in l.into_iter().enumerate() {
                if i % 256 == 0 && stop.stopped() {
                    return Err(Error::Stopped);
                }
                one(out, &w, &ids)?;
            }
        } else {
            let mut runs: Vec<Run> = self.runs.iter().map(|p| Run::open(p)).collect::<Result<_>>()?;
            let mut n = 0u32;
            while let Some(w) = runs.iter().filter_map(|r| r.word.as_ref()).min().cloned() {
                n += 1;
                if n.is_multiple_of(256) && stop.stopped() {
                    return Err(Error::Stopped);
                }
                let mut ids = vec![];
                for r in runs.iter_mut().filter(|r| r.word.as_ref() == Some(&w)) {
                    ids.append(&mut r.ids);
                    r.next()?;
                }
                // Runs were made one after the other, so the numbers are in order already.
                one(out, &w, &ids)?;
            }
            drop(runs);
            self.runs.iter().for_each(|p| drop(std::fs::remove_file(p)));
        }
        out.end(7)?;
        let mut b = fst::MapBuilder::memory();
        // They begin with a 1, so they come before all words.
        sounds.sort_unstable();
        for (k, v) in sounds.into_iter().chain(dictionary) {
            b.insert(k, v).map_err(|e| Error::Broken(e.to_string()))?;
        }
        let b = b.into_inner().map_err(|e| Error::Broken(e.to_string()))?;
        out.sum = crate::tiles::crc(&b);
        out.part(6, &b)
    }
}

impl Drop for Words {
    fn drop(&mut self) {
        self.runs.iter().for_each(|p| drop(std::fs::remove_file(p)));
    }
}

struct Run {
    file: BufReader<File>,
    word: Option<String>,
    ids: Vec<u32>,
}

impl Run {
    fn open(p: &Path) -> Result<Self> {
        let mut r = Self {
            file: BufReader::new(File::open(p)?),
            word: None,
            ids: vec![],
        };
        r.next()?;
        Ok(r)
    }
    fn next(&mut self) -> Result<()> {
        let mut h = [0u8; 8];
        self.word = None;
        self.ids.clear();
        if self.file.read_exact(&mut h).is_err() {
            return Ok(());
        }
        let n = |i: usize| u32::from_le_bytes([h[i], h[i + 1], h[i + 2], h[i + 3]]) as usize;
        let mut w = vec![0; n(0)];
        self.file.read_exact(&mut w)?;
        let mut b = vec![0; n(4) * 4];
        self.file.read_exact(&mut b)?;
        self.ids = b
            .as_chunks::<4>()
            .0
            .iter()
            .map(|c| u32::from_le_bytes([c[0], c[1], c[2], c[3]]))
            .collect();
        self.word = Some(String::from_utf8_lossy(&w).into_owned());
        Ok(())
    }
}

/// How many places stand in one step of a long list.
pub(crate) const STEP: usize = 256;
/// So many of the best known places of a long list come first in it.
pub(crate) const BEST: usize = 48;

/// The places of a word: how many, then for long lists the best known ones and a table to jump, then small steps.
fn postings(ids: &[u32], known: &dyn Fn(u32) -> u8) -> Vec<u8> {
    let mut b = vec![];
    put_varint(&mut b, ids.len() as u64);
    let mut steps = vec![];
    let mut table = vec![];
    for part in ids.chunks(STEP) {
        table.push((part[0], steps.len() as u32));
        let mut last = part[0];
        for &i in &part[1..] {
            put_varint(&mut steps, (i - last) as u64);
            last = i;
        }
    }
    if ids.len() > STEP {
        let mut best: Vec<u32> = ids.to_vec();
        best.select_nth_unstable_by_key(BEST - 1, |&i| (255 - known(i), i));
        best.truncate(BEST);
        for i in best {
            b.extend(i.to_le_bytes());
        }
    }
    for (i, at) in table {
        b.extend(i.to_le_bytes());
        if ids.len() > STEP {
            b.extend(at.to_le_bytes());
        }
    }
    b.extend(steps);
    b
}

/// Places that are only for people who type their exact name.
pub fn is_weak(p: &Place) -> bool {
    p.flags & flag::WEAK > 0
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// All words with their places, made with a file for every `each` places. The places are numbered as an index does.
    pub fn spilled(to: &Path, l: &[Place], each: usize) -> Vec<(String, Vec<u32>)> {
        let mut order: Vec<&Place> = l.iter().collect();
        order.sort_by_key(|p| (square_of(p.at), 255 - (p.known.clamp(0.0, 1.0) * 255.0) as u8, p.id));
        let mut w = Words::new(to);
        for (i, p) in order.iter().enumerate() {
            let mut l = HashMap::new();
            words_into(&mut l, &key(p), i as u32);
            l.into_iter().for_each(|(k, v)| w.add(k, v));
            if i % each == each - 1 {
                w.spill().unwrap();
            }
        }
        w.spill().unwrap();
        let mut runs: Vec<Run> = w.runs.iter().map(|p| Run::open(p).unwrap()).collect();
        assert!(runs.len() > 3);
        let mut out = vec![];
        while let Some(x) = runs.iter().filter_map(|r| r.word.as_ref()).min().cloned() {
            let mut ids = vec![];
            for r in runs.iter_mut().filter(|r| r.word.as_ref() == Some(&x)) {
                ids.append(&mut r.ids);
                r.next().unwrap();
            }
            out.push((x, ids));
        }
        out
    }

    #[test]
    fn a_key_has_every_way_to_write_a_name() {
        let mut p = Place::new("India Gate", "sight", (77.2, 28.6));
        p.names = vec![("hi".into(), "इंडिया गेट".into()), ("ur".into(), "India Gate".into())];
        assert_eq!(key(&p), "india gate\nइंडिया गेट\nindiyaa get");
        assert_eq!(words_of("東京タワー\ntokyo tower tower")[0], "tokyo");
        assert!(words_of("東京タワー").contains(&"タワー"));
    }

    #[test]
    fn a_stopped_build_leaves_nothing() {
        let to = crate::testing::folder("stopped").join("p.yfs");
        let mut b = Builder::new(&to).unwrap();
        b.put(&Place::new("x", "cafe", (1.0, 1.0))).unwrap();
        let s = Stop::new();
        s.stop();
        assert_eq!(b.finish(0, &s), Err(Error::Stopped));
        assert_eq!(std::fs::read_dir(to.parent().unwrap()).unwrap().count(), 0);
    }
}
