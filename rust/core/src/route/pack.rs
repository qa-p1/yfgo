//! The streets of a region in one file, `routes.rd5s`: the cells of BRouter's files that lie inside a shape with a margin,
//! byte for byte, and beside them the same large streets once more in coarser cells, so that a way across a country does
//! not read every lane on it.
//!
//! The file: `YFROUTE1`, where the list is, how long it is and its check sum. Then for each degree of the world its cells as
//! in a `.rd5` file. Then the list: degree, level (0 all streets, 1 the large ones), cells per degree, place, size.
use super::file::{
    cell_in, check, decode, encode, number_at, seal, unseal, write_degree, Cell, Crossing, RouteFile, Spot, Street,
    NO_TAGS,
};
use super::tags::{Tags, Words};
use crate::{Error, Point, Result, Stop};
use memmap2::Mmap;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::File;
use std::io::{BufWriter, Read, Seek, SeekFrom, Write};
use std::ops::Range;
use std::path::{Path, PathBuf};

const MAGIC: &[u8; 8] = b"YFROUTE1";
const HEAD: usize = 24;
const ENTRY: usize = 24;
/// The large streets are kept in cells this fine.
pub const COARSE: i32 = 32;
/// Streets are kept this far outside a region, so that a way along its edge is found.
pub const MARGIN: f64 = 10_000.0;

type Key = (i32, i32, u8);
/// (number, place, size)
type Lies = (u32, u64, u32);

/// A `routes.rd5s` file, mapped into memory.
pub struct Packed {
    map: Mmap,
    list: HashMap<Key, (i32, Range<usize>)>,
}

impl Packed {
    pub fn open(path: &Path) -> Result<Self> {
        let file = File::open(path)?;
        // SAFETY: the file is only read, and a new version of a region is a new file, never written in place.
        let map = unsafe { Mmap::map(&file)? };
        let bad = |t: &str| Error::Broken(t.into());
        if map.get(..8) != Some(MAGIC) {
            return Err(bad("not a file of streets"));
        }
        let word = |i: usize| number_at(&map, i).ok_or_else(|| bad("a file of streets is too short"));
        let at = ((word(8)? as u64) << 32 | word(12)? as u64) as usize;
        let size = word(16)? as usize * ENTRY;
        let raw = at.checked_add(size).and_then(|end| map.get(at..end));
        let raw = raw.ok_or_else(|| bad("a file of streets has no list"))?;
        if check(raw) != word(20)? {
            return Err(bad("the list of a file of streets is damaged"));
        }
        let mut list = HashMap::new();
        for e in raw.as_chunks::<ENTRY>().0 {
            let two = |i: usize| (e[i] as i32) << 8 | e[i + 1] as i32;
            let long = |i: usize| e[i..i + 8].iter().fold(0u64, |v, &b| v << 8 | b as u64) as usize;
            let (from, size, cells) = (long(8), long(16), e[5] as i32);
            let end = from.checked_add(size).filter(|&e| e <= map.len());
            let (Some(end), true) = (end, matches!(cells, 32 | 80)) else {
                return Err(bad("the list of a file of streets points nowhere"));
            };
            list.insert((two(0), two(2), e[4]), (cells, from..end));
        }
        Ok(Self { map, list })
    }

    /// What is kept for a degree, and how finely it is cut.
    pub fn degree(&self, dx: i32, dy: i32, level: u8) -> Option<(&[u8], i32)> {
        let (cells, r) = self.list.get(&(dx, dy, level))?;
        Some((self.map.get(r.clone())?, *cells))
    }

    pub fn degrees(&self) -> impl Iterator<Item = (i32, i32)> + '_ {
        self.list.keys().filter(|k| k.2 == 0).map(|k| (k.0, k.1))
    }
}

/// Large streets and ferries: what a long way is made of.
pub fn is_large(tags: &Tags) -> bool {
    let w = Words::streets();
    match w.get(tags, "highway") {
        Some(k) => matches!(
            k.trim_end_matches("_link"),
            "motorway" | "trunk" | "primary" | "secondary"
        ),
        None => w.get(tags, "route") == Some("ferry"),
    }
}

/// Where the bytes of the world's route files come from: a file here, or ranges of one on a server.
pub trait Bytes {
    fn read(&mut self, from: u64, size: u64) -> Result<Vec<u8>>;
}

impl Bytes for File {
    fn read(&mut self, from: u64, size: u64) -> Result<Vec<u8>> {
        self.seek(SeekFrom::Start(from))?;
        let mut b = vec![0; size as usize];
        self.read_exact(&mut b)?;
        Ok(b)
    }
}

impl Bytes for &[u8] {
    fn read(&mut self, from: u64, size: u64) -> Result<Vec<u8>> {
        let end = from.saturating_add(size) as usize;
        self.get(from as usize..end)
            .map(<[u8]>::to_vec)
            .ok_or_else(|| Error::Broken("a range past the end".into()))
    }
}

/// One route file inside the world file: its name, where it starts and how long it is.
#[derive(Clone, Debug, PartialEq)]
pub struct Part {
    pub name: String,
    pub from: u64,
    pub size: u64,
}

/// Makes a `routes.rd5s` without asking for anything itself: it says which bytes it `wants`, gets them with `give` in any
/// order, and when nothing is wanted any more, `finish` writes the file. So a download can pause, and go on after the app was
/// closed by starting over with the bytes that were kept.
pub struct Packing {
    shape: Area,
    files: Vec<Known>,
    /// What to ask for, and what it is.
    open: BTreeMap<u64, (u64, What)>,
    out: BufWriter<File>,
    part: PathBuf,
    to: PathBuf,
    at: u64,
    /// By degree: the number of each cell, and where it lies in the unfinished file.
    cells: HashMap<(i32, i32), Vec<Lies>>,
    per: HashMap<(i32, i32), i32>,
    pub bytes: u64,
}

struct Known {
    part: Part,
    corner: (i32, i32),
    ends: Option<[u64; 25]>,
    fine: i32,
}

#[derive(Clone, Debug)]
enum What {
    Head(usize),
    Tail(usize, u32),
    List(usize, i32, i32, u64),
    /// Cells that lie one after the other: (degree, number, where from the start of this range, size).
    Cells(Vec<((i32, i32), u32, u32, u32)>),
}

/// Ranges with less than this between them are asked for together.
const GAP: u64 = 32 << 10;
const MOST: u64 = 4 << 20;

impl Packing {
    pub fn new(files: &[Part], shapes: &[Vec<Point>], to: &Path) -> Result<Self> {
        let shape = Area::new(shapes, MARGIN);
        let part = to.with_extension("part");
        let mut out = BufWriter::new(File::create(&part)?);
        out.write_all(&[0; HEAD])?;
        let mut me = Self {
            shape,
            files: vec![],
            open: BTreeMap::new(),
            out,
            part,
            to: to.into(),
            at: HEAD as u64,
            cells: HashMap::new(),
            per: HashMap::new(),
            bytes: 0,
        };
        for f in files {
            let Some(corner) = RouteFile::corner(&f.name) else {
                continue;
            };
            let touched = (0..25).any(|i| me.shape.degree(corner.0 + i / 5, corner.1 + i % 5) != Cover::None);
            if touched && f.size >= 200 {
                me.open.insert(f.from, (200, What::Head(me.files.len())));
                me.files.push(Known {
                    part: f.clone(),
                    corner,
                    ends: None,
                    fine: 80,
                });
            }
        }
        Ok(me)
    }

    /// The ranges (start, size) that are still missing. Empty when all is there.
    pub fn wants(&self) -> Vec<(u64, u64)> {
        self.open.iter().map(|(&from, w)| (from, w.0)).collect()
    }

    /// Takes the bytes of one wanted range.
    pub fn give(&mut self, from: u64, data: &[u8]) -> Result<()> {
        let Some((size, what)) = self.open.get(&from).cloned() else {
            return Ok(()); // the same range twice does no harm
        };
        if data.len() as u64 != size {
            return Err(Error::Broken("a range has the wrong size".into()));
        }
        let bad = |t: &str| Error::Broken(t.into());
        match what {
            What::Head(i) => {
                let f = self.files.get_mut(i).ok_or_else(|| bad("no such file"))?;
                let mut ends = [0u64; 25];
                for (d, c) in ends.iter_mut().zip(data.as_chunks::<8>().0) {
                    *d = c.iter().fold(0, |v, &b| v << 8 | b as u64);
                }
                if ends[0] >> 48 != Words::VERSION {
                    return Err(bad("this route file needs another word list"));
                }
                ends.iter_mut().for_each(|d| *d &= 0xffff_ffff_ffff);
                if ends[0] < 200 || ends.windows(2).any(|w| w[0] > w[1]) || ends[24] > f.part.size {
                    return Err(bad("the header points past the end"));
                }
                f.ends = Some(ends);
                self.open.remove(&from);
                let end = f.part.from + ends[24];
                if ends[24] + 12 <= f.part.size {
                    self.open.insert(end, (12, What::Tail(i, check(data))));
                } else {
                    self.lists(i);
                }
            }
            What::Tail(i, sum) => {
                let said = number_at(data, 8).unwrap_or(0);
                let f = self.files.get_mut(i).ok_or_else(|| bad("no such file"))?;
                f.fine = match said ^ sum {
                    0 => 80,
                    2 => 32,
                    _ => return Err(bad("the header does not add up")),
                };
                self.open.remove(&from);
                self.lists(i);
            }
            What::List(i, dx, dy, block) => {
                self.open.remove(&from);
                let fine = self.files.get(i).map_or(80, |f| f.fine);
                self.wanted_cells(data, (dx, dy), fine, from, block)?;
            }
            What::Cells(l) => {
                for &(d, n, at, size) in &l {
                    let b = data.get(at as usize..(at + size) as usize);
                    let b = b.ok_or_else(|| bad("a cell past the end"))?;
                    unseal(b)?;
                    self.out.write_all(b)?;
                    self.cells.entry(d).or_default().push((n, self.at, size));
                    self.at += size as u64;
                }
                self.open.remove(&from);
            }
        }
        self.bytes += size;
        Ok(())
    }

    fn lists(&mut self, i: usize) {
        let Some(f) = self.files.get(i) else { return };
        let Some(ends) = f.ends else { return };
        for k in 0..25i32 {
            let (dx, dy) = (f.corner.0 + k / 5, f.corner.1 + k % 5);
            let start = if k == 0 { 200 } else { ends[k as usize - 1] };
            let (block, list) = (ends[k as usize] - start, (f.fine * f.fine * 4) as u64);
            if block > list && self.shape.degree(dx, dy) != Cover::None {
                self.open
                    .insert(f.part.from + start, (list, What::List(i, dx, dy, block)));
            }
        }
    }

    fn wanted_cells(&mut self, list: &[u8], d: (i32, i32), fine: i32, from: u64, block: u64) -> Result<()> {
        self.per.insert(d, fine);
        let all = self.shape.degree(d.0, d.1) == Cover::All;
        let near = self.shape.near(d.0, d.1);
        let mut last = list.len() as u64;
        let mut join: Option<(u64, u64, Vec<_>)> = None;
        for n in 0..(fine * fine) as u32 {
            let end = number_at(list, n as usize * 4).unwrap_or(0) as u64;
            let (start, size) = (last, end.saturating_sub(last));
            last = last.max(end);
            if size < 5 {
                continue;
            }
            if end > block {
                return Err(Error::Broken("a cell past the end".into()));
            }
            let step = 1.0 / fine as f64;
            let (x, y) = ((n as i32 % fine) as f64 * step, (n as i32 / fine) as f64 * step);
            let middle = (d.0 as f64 + x + step / 2.0, d.1 as f64 + y + step / 2.0);
            if !all && !self.shape.touches(&near, middle, step) {
                continue;
            }
            let at = from + start;
            match &mut join {
                Some((first, stop, l)) if at - *stop <= GAP && at + size - *first <= MOST => {
                    l.push((d, n, (at - *first) as u32, size as u32));
                    *stop = at + size;
                }
                _ => {
                    if let Some((first, stop, l)) = join.take() {
                        self.open.insert(first, (stop - first, What::Cells(l)));
                    }
                    join = Some((at, at + size, vec![(d, n, 0, size as u32)]));
                }
            }
        }
        if let Some((first, stop, l)) = join {
            self.open.insert(first, (stop - first, What::Cells(l)));
        }
        Ok(())
    }

    /// Writes the lists, makes the coarse copy of the large streets and gives the file its name.
    pub fn finish(mut self, stop: &Stop) -> Result<u64> {
        if !self.open.is_empty() {
            return Err(Error::Nothing("some bytes are still missing".into()));
        }
        self.out.flush()?;
        // The cells came in any order. They are put in the order of the format now, degree by degree.
        let done = self.to.with_extension("new");
        let written = (|| -> Result<u64> {
            let raw = File::open(&self.part)?;
            // SAFETY: nobody else knows this file, and nothing writes to it any more.
            let raw = unsafe { Mmap::map(&raw)? };
            let mut out = Out::new(&done)?;
            let mut degrees: Vec<_> = self.cells.keys().copied().collect();
            degrees.sort_unstable();
            for d in &degrees {
                let fine = self.per.get(d).copied().unwrap_or(80);
                let which: HashMap<u32, (u64, u32)> = self.cells[d].iter().map(|c| (c.0, (c.1, c.2))).collect();
                let block = write_degree(fine, |x, y| {
                    let &(at, size) = which.get(&((y * fine + x) as u32))?;
                    raw.get(at as usize..at as usize + size as usize).map(<[u8]>::to_vec)
                });
                out.add((d.0, d.1, 0), fine, &block)?;
            }
            out.end()?;
            drop(raw);
            let first = Packed::open(&done)?;
            let mut out = Out::again(&done, &first)?;
            for chunk in degrees.chunks(threads()) {
                if stop.stopped() {
                    return Err(Error::Stopped);
                }
                let blocks: Vec<Result<Vec<u8>>> = std::thread::scope(|s| {
                    let l: Vec<_> = chunk
                        .iter()
                        .map(|&d| {
                            let first = &first;
                            s.spawn(move || coarse(first, d))
                        })
                        .collect();
                    let lost = || Err(Error::Broken("a thread ended".into()));
                    l.into_iter().map(|t| t.join().unwrap_or_else(|_| lost())).collect()
                });
                for (d, b) in chunk.iter().zip(blocks) {
                    out.add((d.0, d.1, 1), COARSE, &b?)?;
                }
            }
            out.end()
        })();
        let _ = std::fs::remove_file(&self.part);
        match written {
            Ok(size) => {
                std::fs::rename(&done, &self.to)?;
                Ok(size)
            }
            Err(e) => {
                let _ = std::fs::remove_file(&done);
                Err(e)
            }
        }
    }
}

pub(crate) fn threads() -> usize {
    std::thread::available_parallelism().map_or(2, |n| n.get()).clamp(1, 6)
}

struct Out {
    file: BufWriter<File>,
    at: u64,
    list: Vec<u8>,
}

impl Out {
    fn new(path: &Path) -> Result<Self> {
        let mut file = BufWriter::new(File::create(path)?);
        file.write_all(&[0; HEAD])?;
        Ok(Self {
            file,
            at: HEAD as u64,
            list: vec![],
        })
    }

    /// Goes on behind what is there. The old list stays as dead bytes, some hundred for each degree.
    fn again(path: &Path, old: &Packed) -> Result<Self> {
        let mut file = std::fs::OpenOptions::new().write(true).open(path)?;
        let at = file.seek(SeekFrom::End(0))?;
        let mut me = Self {
            file: BufWriter::new(file),
            at,
            list: vec![],
        };
        for (&k, (cells, r)) in &old.list {
            me.note(k, *cells, r.start as u64, r.len() as u64);
        }
        Ok(me)
    }

    fn note(&mut self, k: Key, cells: i32, from: u64, size: u64) {
        self.list.extend((k.0 as u16).to_be_bytes());
        self.list.extend((k.1 as u16).to_be_bytes());
        self.list.extend([k.2, cells as u8, 0, 0]);
        self.list.extend(from.to_be_bytes());
        self.list.extend(size.to_be_bytes());
    }

    fn add(&mut self, k: Key, cells: i32, block: &[u8]) -> Result<()> {
        if !block.is_empty() {
            self.note(k, cells, self.at, block.len() as u64);
            self.file.write_all(block)?;
            self.at += block.len() as u64;
        }
        Ok(())
    }

    fn end(&mut self) -> Result<u64> {
        self.file.write_all(&self.list)?;
        self.file.seek(SeekFrom::Start(0))?;
        self.file.write_all(MAGIC)?;
        self.file.write_all(&self.at.to_be_bytes())?;
        self.file.write_all(&((self.list.len() / ENTRY) as u32).to_be_bytes())?;
        self.file.write_all(&check(&self.list).to_be_bytes())?;
        self.file.flush()?;
        self.file.get_ref().sync_all()?;
        Ok(self.at + self.list.len() as u64)
    }
}

/// The large streets of one degree, in coarse cells.
fn coarse(p: &Packed, d: (i32, i32)) -> Result<Vec<u8>> {
    let Some((block, fine)) = p.degree(d.0, d.1, 0) else {
        return Ok(vec![]);
    };
    let read = |cx: i32, cy: i32| -> Result<Option<Cell>> {
        let (dx, dy) = (cx.div_euclid(fine), cy.div_euclid(fine));
        let here = if (dx, dy) == d {
            Some((block, fine))
        } else {
            p.degree(dx, dy, 0).filter(|b| b.1 == fine)
        };
        let Some(b) = here.map(|b| cell_in(b.0, fine, cx, cy)).transpose()?.flatten() else {
            return Ok(None);
        };
        let size = 1_000_000 / fine;
        decode(unseal(b)?, cx * size, cy * size).map(Some)
    };
    let big = 1_000_000 / COARSE;
    let home = |s: Spot| (s.x / big, s.y / big);
    #[derive(Default)]
    struct New {
        cell: Cell,
        tags: HashMap<Tags, u32>,
        nodes: HashSet<Spot>,
    }
    let mut out: HashMap<(i32, i32), New> = HashMap::new();
    // All crossings of the degree that a large street touches, and the links from other cells.
    let mut crossings: HashMap<Spot, (i16, Option<Tags>)> = HashMap::new();
    let mut turns = vec![];
    let mut links = vec![];
    let mut large: HashSet<(Spot, Spot)> = HashSet::new();
    let mut touched: HashSet<Spot> = HashSet::new();
    for cy in d.1 * fine..(d.1 + 1) * fine {
        for cx in d.0 * fine..(d.0 + 1) * fine {
            let Some(c) = read(cx, cy)? else { continue };
            let keep: Vec<bool> = c.tags.iter().map(is_large).collect();
            for x in &c.crossings {
                crossings.insert(x.at, (x.height, c.node_tags.get(x.tags as usize).cloned()));
            }
            for s in c.streets.iter().filter(|s| keep[s.tags as usize]) {
                let n = out.entry(home(s.a)).or_default();
                let tags = &c.tags[s.tags as usize];
                let next = n.cell.tags.len() as u32;
                let t = *n.tags.entry(tags.clone()).or_insert(next);
                if t == next {
                    n.cell.tags.push(tags.clone());
                }
                let first = n.cell.bends.len();
                n.cell.bends.extend(&c.bends[s.bends.clone()]);
                n.cell.streets.push(Street {
                    a: s.a,
                    b: s.b,
                    tags: t,
                    bends: first..n.cell.bends.len(),
                });
                large.insert((s.a, s.b));
                touched.extend([s.a, s.b]);
            }
            links.extend(c.elsewhere);
            turns.extend(c.turns);
        }
    }
    // Links between coarse cells: those that the fine cells had, and those between two of this degree.
    let mut back: HashSet<(Spot, Spot)> = large.iter().map(|&(a, b)| (b, a)).collect();
    let mut far: HashMap<(i32, i32), HashSet<(Spot, Spot)>> = HashMap::new();
    let size = 1_000_000 / fine;
    for (p, q) in links {
        let deg = (q.x / 1_000_000, q.y / 1_000_000);
        if deg == d {
            continue;
        }
        let c = (q.x / size, q.y / size);
        if let std::collections::hash_map::Entry::Vacant(e) = far.entry(c) {
            let cell = read(c.0, c.1)?.unwrap_or_default();
            let l = cell.streets.iter().filter(|s| is_large(&cell.tags[s.tags as usize]));
            e.insert(l.map(|s| (s.a, s.b)).collect());
        }
        if far.get(&c).is_some_and(|l| l.contains(&(q, p))) {
            back.insert((p, q));
            touched.insert(p);
        }
    }
    let inside = |s: Spot| (s.x / 1_000_000, s.y / 1_000_000) == d;
    for (p, q) in back {
        if inside(p) && home(p) != home(q) {
            out.entry(home(p)).or_default().cell.elsewhere.push((p, q));
        }
    }
    for p in touched.into_iter().filter(|&p| inside(p)) {
        let n = out.entry(home(p)).or_default();
        if !n.nodes.insert(p) {
            continue;
        }
        let (height, tags) = crossings.get(&p).cloned().unwrap_or((super::file::NO_HEIGHT, None));
        let tags = match tags {
            None => NO_TAGS,
            Some(t) => match n.cell.node_tags.iter().position(|x| *x == t) {
                Some(i) => i as u32,
                None => {
                    n.cell.node_tags.push(t);
                    n.cell.node_tags.len() as u32 - 1
                }
            },
        };
        n.cell.crossings.push(Crossing { at: p, height, tags });
    }
    for (p, t) in turns {
        if let Some(n) = out.get_mut(&home(p)).filter(|n| n.nodes.contains(&p)) {
            n.cell.turns.push((p, t));
        }
    }
    for n in out.values_mut() {
        n.cell.elsewhere.sort_unstable();
    }
    Ok(write_degree(COARSE, |x, y| {
        let c = (d.0 * COARSE + x, d.1 * COARSE + y);
        out.get(&c).map(|n| seal(encode(&n.cell, c.0 * big, c.1 * big)))
    }))
}

/// Cuts the streets of a region out of the world's route files. `on` hears how many bytes were read and how many are wanted
/// as far as is known.
pub fn pack_routes(
    source: &mut dyn Bytes,
    files: &[Part],
    shapes: &[Vec<Point>],
    to: &Path,
    stop: &Stop,
    on: &mut dyn FnMut(u64, u64),
) -> Result<u64> {
    let mut p = Packing::new(files, shapes, to)?;
    loop {
        let wants = p.wants();
        if wants.is_empty() {
            return p.finish(stop);
        }
        for (from, size) in wants {
            if stop.stopped() {
                let _ = std::fs::remove_file(&p.part);
                return Err(Error::Stopped);
            }
            p.give(from, &source.read(from, size)?)?;
            on(p.bytes, p.bytes + p.open.values().map(|w| w.0).sum::<u64>());
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Cover {
    None,
    Some,
    All,
}

/// Shapes with a margin around them, in degrees from 180 west and 90 south.
struct Area {
    rings: Vec<Vec<Point>>,
    margin: f64,
}

impl Area {
    fn new(shapes: &[Vec<Point>], margin: f64) -> Self {
        let mut rings = vec![];
        for s in shapes {
            let mut r: Vec<Point> = vec![];
            for &(x, y) in s.iter().filter(|p| p.0.is_finite() && p.1.is_finite()) {
                let mut x = x + 180.0;
                // A shape over the line of 180 degrees goes on past 360.
                if let Some(l) = r.last() {
                    x -= ((x - l.0) / 360.0).round() * 360.0;
                }
                r.push((x, y.clamp(-90.0, 90.0) + 90.0));
            }
            if r.is_empty() {
                continue;
            }
            for turn in [-360.0, 0.0, 360.0] {
                let moved: Vec<Point> = r.iter().map(|p| (p.0 + turn, p.1)).collect();
                if moved.iter().any(|p| p.0 > -1.0) && moved.iter().any(|p| p.0 < 361.0) {
                    rings.push(moved);
                }
            }
        }
        Self { rings, margin }
    }

    /// Metres from a point to an edge.
    fn off(p: Point, a: Point, b: Point) -> f64 {
        let k = (p.1 - 90.0).to_radians().cos().max(0.01);
        let (ax, ay, bx, by) = ((a.0 - p.0) * k, a.1 - p.1, (b.0 - p.0) * k, b.1 - p.1);
        let (dx, dy) = (bx - ax, by - ay);
        let l = dx * dx + dy * dy;
        let t = if l > 0.0 {
            (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0)
        } else {
            0.0
        };
        (ax + dx * t).hypot(ay + dy * t) * 111_195.0
    }

    fn inside(&self, p: Point) -> bool {
        self.rings.iter().any(|r| {
            let mut c = false;
            for (i, a) in r.iter().enumerate() {
                let b = r[(i + 1) % r.len()];
                if (a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 {
                    c = !c;
                }
            }
            c
        })
    }

    /// Half the width of a square of so many degrees, corner to corner, in metres.
    fn half(step: f64) -> f64 {
        step * 111_195.0 * std::f64::consts::FRAC_1_SQRT_2
    }

    /// The edges that can matter for a degree.
    fn near(&self, dx: i32, dy: i32) -> Vec<(Point, Point)> {
        let m = (dx as f64 + 0.5, dy as f64 + 0.5);
        let most = self.margin + Self::half(1.0) * 1.05;
        let edges = self
            .rings
            .iter()
            .flat_map(|r| (0..r.len()).map(|i| (r[i], r[(i + 1) % r.len()])));
        edges.filter(|(a, b)| Self::off(m, *a, *b) < most).collect()
    }

    fn degree(&self, dx: i32, dy: i32) -> Cover {
        let inside = self.inside((dx as f64 + 0.5, dy as f64 + 0.5));
        match (self.near(dx, dy).is_empty(), inside) {
            (true, true) => Cover::All,
            (true, false) => Cover::None,
            _ => Cover::Some,
        }
    }

    fn touches(&self, near: &[(Point, Point)], middle: Point, step: f64) -> bool {
        let most = self.margin + Self::half(step);
        self.inside(middle) || near.iter().any(|(a, b)| Self::off(middle, *a, *b) < most)
    }
}
