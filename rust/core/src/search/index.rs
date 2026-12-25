//! The search index `places.yfs`: one file, mapped into memory. Opening it reads nothing but the head.
//!
//! Head: `YFSEARCH`, version (u32), how many places (u32), when it was made (i64, Unix seconds), then place and length (u64
//! each) of eleven parts, and the checksum of part 6 (u32):
//!
//! 0. The names of the kinds and of the flags that this file uses, one in a line, with an empty line between them.
//! 1. 20 bytes for each place: longitude, latitude (i32, 1e-7 degrees), where its words begin in part 3 (u32), flags (u32),
//!    kind (u16), how known (u8), a spare byte. Places are in the order of the squares, the best known of a square first.
//! 2. The squares of the map (zoom 14, by their number on the Hilbert curve) and their first place.
//! 3. All names of each place as plain words. This is what is compared.
//! 4. Everything that is shown: blocks of 64 places, packed. 5. Where each block begins.
//! 6. A dictionary (`fst`) of all words. `\x01`, the sound of a word, `\x00` and the word lead to the same place.
//! 7. The places of each word.
//! 8. The streets that go through each square. 9. The cities, towns and quarters. 10. The number of each place (u64).
//!
//! The plan spoke of three letter pieces for typing errors. Walking through the dictionary with a count of the wrong letters
//! finds the same words, needs no extra list, and takes some milliseconds for a million words.
use crate::area::format::varint;
use crate::area::shape::Shape;
use crate::search::build::{square_of, unzig, Street, BEST, BLOCK, STEP};
use crate::search::kinds::{kinds, Kind};
use crate::search::place::{flag, Place};
use crate::{metres, Error, Point, Result};
use fst::{Automaton, IntoStreamer, Streamer};
use memmap2::Mmap;
use std::ops::Range;
use std::path::Path;
use std::sync::{Arc, Mutex};

pub(crate) const MAGIC: &[u8; 8] = b"YFSEARCH";
pub(crate) const VERSION: u32 = 1;
pub(crate) const PARTS: usize = 11;
pub(crate) const ZOOM: u8 = 14;

/// A part of the mapped file that `fst` can hold on to.
struct Slice(Arc<Mmap>, Range<usize>);

impl AsRef<[u8]> for Slice {
    fn as_ref(&self) -> &[u8] {
        self.0.get(self.1.clone()).unwrap_or(&[])
    }
}

/// The small things about a place that the order needs.
#[derive(Clone, Copy, Debug)]
pub struct Hot {
    pub at: Point,
    pub flags: u32,
    pub kind: Kind,
    pub known: f32,
}

type Block = Arc<Vec<u8>>;

pub struct File {
    map: Arc<Mmap>,
    parts: [Range<usize>; PARTS],
    count: u32,
    pub made: i64,
    kinds: Vec<Kind>,
    /// Bit in the file, bit in this app. Empty when they are the same.
    flags: Vec<(u32, u32)>,
    words: fst::Map<Slice>,
    /// Blocks that were unpacked last.
    open: Mutex<Vec<(usize, Block)>>,
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    b.get(at..at + 4)
        .and_then(|s| s.try_into().ok())
        .map_or(0, u32::from_le_bytes)
}

fn u64_at(b: &[u8], at: usize) -> u64 {
    b.get(at..at + 8)
        .and_then(|s| s.try_into().ok())
        .map_or(0, u64::from_le_bytes)
}

fn broken(why: &str) -> Error {
    Error::Broken(why.into())
}

impl File {
    pub fn open(path: &Path) -> Result<Self> {
        let file = std::fs::File::open(path)?;
        // SAFETY: an index is written under another name and never changed after it got its own.
        let map = Arc::new(unsafe { Mmap::map(&file)? });
        if map.get(..8) != Some(MAGIC) {
            return Err(broken("this is no search index"));
        }
        if u32_at(&map, 8) != VERSION {
            return Err(broken("this index was made by another version of the app"));
        }
        let mut parts: [Range<usize>; PARTS] = std::array::from_fn(|_| 0..0);
        for (i, p) in parts.iter_mut().enumerate() {
            let (a, n) = (u64_at(&map, 24 + i * 16), u64_at(&map, 32 + i * 16));
            let end = a.checked_add(n).filter(|e| *e <= map.len() as u64);
            *p = a as usize..end.ok_or_else(|| broken("the search index is not whole"))? as usize;
        }
        let count = u32_at(&map, 12);
        if parts[1].len() as u64 != (count as u64 + 1) * 20
            || parts[10].len() as u64 != count as u64 * 8
            || parts[2].len() < 8
            || !parts[2].len().is_multiple_of(8)
        {
            return Err(broken("the search index is not whole"));
        }
        let names = String::from_utf8_lossy(&map[parts[0].clone()]).into_owned();
        let (kind_names, flag_names) = names.split_once("\n\n").unwrap_or((&names, ""));
        let list = kind_names
            .lines()
            .map(|n| kinds().named(n).unwrap_or(kinds().other()))
            .collect();
        let mut flags: Vec<(u32, u32)> = flag_names
            .lines()
            .take(28)
            .enumerate()
            .map(|(i, n)| (1 << i, kinds().flag(n)))
            .collect();
        if flags.iter().all(|f| f.0 == f.1) {
            flags.clear();
        }
        // `fst` trusts its bytes, so they are checked first. 15 MB, the words of a country, take some milliseconds.
        if crate::tiles::crc(&map[parts[6].clone()]) != u32_at(&map, 24 + PARTS * 16) {
            return Err(broken("the words of the search index are damaged"));
        }
        let words = fst::Map::new(Slice(map.clone(), parts[6].clone()))
            .map_err(|_| broken("the words of the search index are damaged"))?;
        Ok(Self {
            made: u64_at(&map, 16) as i64,
            map,
            parts,
            count,
            kinds: list,
            flags,
            words,
            open: Mutex::new(vec![]),
        })
    }

    fn part(&self, i: usize) -> &[u8] {
        self.map.get(self.parts[i].clone()).unwrap_or(&[])
    }

    pub fn len(&self) -> u32 {
        self.count
    }

    pub fn is_empty(&self) -> bool {
        self.count == 0
    }

    pub fn hot(&self, i: u32) -> Hot {
        let b = self
            .part(1)
            .get(i as usize * 20..i as usize * 20 + 20)
            .unwrap_or(&[0; 20]);
        let flags = u32_at(b, 12);
        Hot {
            at: self.at_of(b),
            flags: if self.flags.is_empty() {
                flags
            } else {
                self.flags
                    .iter()
                    .filter(|f| flags & f.0 > 0)
                    .fold(flags & !flag::ALL, |o, f| o | f.1)
            },
            kind: self
                .kinds
                .get(u16::from_le_bytes([b[16], b[17]]) as usize)
                .copied()
                .unwrap_or(kinds().other()),
            known: b[18] as f32 / 255.0,
        }
    }

    pub fn id(&self, i: u32) -> u64 {
        u64_at(self.part(10), i as usize * 8)
    }

    fn at_of(&self, b: &[u8]) -> Point {
        (u32_at(b, 0) as i32 as f64 / 1e7, u32_at(b, 4) as i32 as f64 / 1e7)
    }

    /// All names of a place as plain words, one name in a line.
    pub fn key(&self, i: u32) -> &str {
        let hot = self.part(1);
        let (a, b) = (
            u32_at(hot, i as usize * 20 + 8) as usize,
            u32_at(hot, i as usize * 20 + 28) as usize,
        );
        self.part(3)
            .get(a..b)
            .and_then(|k| std::str::from_utf8(k).ok())
            .unwrap_or("")
    }

    fn block(&self, n: usize) -> Block {
        let mut open = self.open.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(i) = open.iter().position(|o| o.0 == n) {
            let o = open.remove(i);
            open.push(o.clone());
            return o.1;
        }
        let (at, cold) = (self.part(5), self.part(4));
        let from = u32_at(at, n * 4) as usize;
        let end = match u32_at(at, n * 4 + 4) as usize {
            0 => cold.len(),
            e => e,
        };
        let raw = cold.get(from..end.max(from)).unwrap_or(&[]);
        let b = Arc::new(crate::area::format::unpack(raw, crate::area::Pack::Zstd, 64 << 20).unwrap_or_default());
        if open.len() >= 32 {
            open.remove(0);
        }
        open.push((n, b.clone()));
        b
    }

    fn read(&self, i: u32) -> Option<(Place, Block, Range<usize>)> {
        if i >= self.count {
            return None;
        }
        let b = self.block(i as usize / BLOCK);
        let mut at = 0;
        for k in 0..=i as usize % BLOCK {
            let mut p = Place::default();
            p.read_words(&b, &mut at).ok()?;
            let n = varint(&b, &mut at).ok()? as usize;
            let extra = at..at.checked_add(n)?;
            at = extra.end;
            if k == i as usize % BLOCK {
                let h = self.hot(i);
                p.at = h.at;
                p.flags = h.flags;
                p.kind = h.kind;
                p.known = h.known;
                p.id = self.id(i);
                return Some((p, b.clone(), extra));
            }
        }
        None
    }

    /// Everything about a place.
    pub fn place(&self, i: u32) -> Option<Place> {
        self.read(i).map(|p| p.0)
    }

    /// The lines and houses of a street.
    pub fn street(&self, i: u32) -> Option<(Place, Street)> {
        let (p, b, r) = self.read(i)?;
        let b = b.get(r)?;
        let mut at = 0;
        let mut last = ((p.at.0 * 1e6).round() as i64, (p.at.1 * 1e6).round() as i64);
        let mut s = Street {
            name: p.name.clone(),
            names: p.names.clone(),
            area: p.area.clone(),
            ..Street::default()
        };
        let mut step = |at: &mut usize| -> Option<Point> {
            last.0 += unzig(varint(b, at).ok()?);
            last.1 += unzig(varint(b, at).ok()?);
            Some((last.0 as f64 / 1e6, last.1 as f64 / 1e6))
        };
        for _ in 0..varint(b, &mut at).ok()? {
            let n = varint(b, &mut at).ok()?;
            s.lines.push((0..n).map(|_| step(&mut at)).collect::<Option<_>>()?);
        }
        for _ in 0..varint(b, &mut at).ok()? {
            let n = varint(b, &mut at).ok()? as usize;
            let name = String::from_utf8_lossy(b.get(at..at.checked_add(n)?)?).into_owned();
            at += n;
            s.houses.push((name, step(&mut at)?));
        }
        Some((p, s))
    }

    /// The first place at or after a square.
    fn first_at(&self, square: u64) -> u32 {
        let b = self.part(2);
        let (mut a, mut e) = (0, b.len() / 8 - 1);
        while a < e {
            let m = (a + e) / 2;
            if (u32_at(b, m * 8) as u64) < square {
                a = m + 1;
            } else {
                e = m;
            }
        }
        u32_at(b, a * 8 + 4).min(self.count)
    }

    /// The places in the squares that a shape touches, as ranges.
    pub fn inside(&self, shape: &Shape) -> Vec<Range<u32>> {
        let base = crate::area::format::first(ZOOM);
        shape
            .cover((ZOOM, ZOOM))
            .into_iter()
            .map(|r| self.first_at(r.start - base)..self.first_at(r.end - base))
            .filter(|r| r.start < r.end)
            .collect()
    }

    /// Goes through places from near to far, in rings: `on` gets the ranges of each ring and says whether to go on.
    pub fn rings(&self, at: Point, most: f64, on: &mut dyn FnMut(f64, &[Range<u32>]) -> bool) {
        // Half around the earth is everywhere. What is not a number would never end.
        let most = most.min(20_100_000.0);
        if most.is_nan() || !at.0.is_finite() || !at.1.is_finite() {
            return;
        }
        let (mut before, mut r): (Vec<Range<u32>>, f64) = (vec![], 1_500.0);
        loop {
            let r0 = r.min(most);
            let now = self.inside(&Shape::Circle { at, metres: r0 });
            // Without what the smaller ring had.
            let new = without(&now, &before);
            if !on(r0, &new) || r0 >= most {
                return;
            }
            before = now;
            r *= 2.5;
        }
    }

    /// The streets that go through the square of a point and those beside it.
    pub fn streets_near(&self, at: Point) -> Vec<u32> {
        let street = kinds().named("street").unwrap_or(kinds().other());
        let mut squares: Vec<u32> = [(0.0, 0.0), (0.0, 250.0), (90.0, 250.0), (180.0, 250.0), (270.0, 250.0)]
            .iter()
            .map(|&(b, m)| square_of(crate::go(at, b, m)))
            .collect();
        squares.sort_unstable();
        squares.dedup();
        let mut out = vec![];
        let pass = self.part(8);
        for s in squares {
            out.extend((self.first_at(s as u64)..self.first_at(s as u64 + 1)).filter(|&i| self.hot(i).kind == street));
            let (mut a, mut e) = (0, pass.len() / 8);
            while a < e {
                let m = (a + e) / 2;
                if u32_at(pass, m * 8) < s {
                    a = m + 1;
                } else {
                    e = m;
                }
            }
            while a < pass.len() / 8 && u32_at(pass, a * 8) == s {
                out.push(u32_at(pass, a * 8 + 4));
                a += 1;
            }
        }
        out.sort_unstable();
        out.dedup();
        out
    }

    /// Cities, towns, villages and quarters within so many metres.
    pub fn areas_near(&self, at: Point, within: f64) -> Vec<(f64, u32)> {
        let b = self.part(9);
        let mut out = vec![];
        for r in self.inside(&Shape::Circle { at, metres: within }) {
            let (mut a, mut e) = (0, b.len() / 4);
            while a < e {
                let m = (a + e) / 2;
                if u32_at(b, m * 4) < r.start {
                    a = m + 1;
                } else {
                    e = m;
                }
            }
            while a < b.len() / 4 && u32_at(b, a * 4) < r.end {
                let i = u32_at(b, a * 4);
                let d = metres(at, self.hot(i).at);
                if d <= within {
                    out.push((d, i));
                }
                a += 1;
            }
        }
        out.sort_by(|a, b| a.0.total_cmp(&b.0));
        out
    }

    // Words

    /// The list of places of exactly this word.
    pub fn word(&self, w: &str) -> Option<Posting> {
        self.words.get(w).map(Posting)
    }

    /// Words that begin like this, with their lists, at most so many. The word itself comes first.
    pub fn beginning(&self, start: &str, most: usize) -> Vec<(String, Posting)> {
        let mut s = self
            .words
            .search(fst::automaton::Str::new(start).starts_with())
            .into_stream();
        let mut o = vec![];
        while let Some((k, v)) = s.next() {
            if o.len() >= most {
                break;
            }
            if k.first() != Some(&1) {
                o.push((String::from_utf8_lossy(k).into_owned(), Posting(v)));
            }
        }
        o
    }

    /// Words that sound the same.
    pub fn sounding(&self, sound: &str, most: usize) -> Vec<(String, Posting)> {
        let start = format!("\u{1}{sound}\u{0}");
        let mut s = self
            .words
            .search(fst::automaton::Str::new(&start).starts_with())
            .into_stream();
        let mut o = vec![];
        while let Some((k, v)) = s.next() {
            if o.len() >= most {
                break;
            }
            o.push((String::from_utf8_lossy(&k[start.len()..]).into_owned(), Posting(v)));
        }
        o
    }

    /// Words with at most so many wrong letters, and with `open` also longer words that begin nearly like this. Gives the
    /// number of wrong letters.
    pub fn nearly(&self, word: &str, wrong: usize, open: bool, most: usize) -> Vec<(String, usize, Posting)> {
        let a = Nearly {
            word: word.as_bytes(),
            wrong: wrong as u8,
            open,
        };
        let mut s = self.words.search_with_state(&a).into_stream();
        let mut o = vec![];
        while let Some((k, v, state)) = s.next() {
            if o.len() >= most {
                break;
            }
            if k.first() != Some(&1) {
                let n = state
                    .as_ref()
                    .map_or(wrong, |s| s.done.min(s.best(word.len())) as usize);
                o.push((String::from_utf8_lossy(k).into_owned(), n, Posting(v)));
            }
        }
        o
    }

    /// How many places a word has.
    pub fn many(&self, p: Posting) -> usize {
        if p.0 & 1 == 1 {
            return 1;
        }
        varint(self.part(7), &mut ((p.0 >> 1) as usize)).unwrap_or(0) as usize
    }

    /// The best known places of a word that many places have.
    pub fn best(&self, p: Posting) -> Vec<u32> {
        let b = self.part(7);
        let mut at = (p.0 >> 1) as usize;
        if p.0 & 1 == 1 || varint(b, &mut at).unwrap_or(0) as usize <= STEP {
            return vec![];
        }
        (0..BEST)
            .map(|i| u32_at(b, at + i * 4))
            .filter(|i| *i < self.count)
            .collect()
    }

    /// The places of a word that lie in these ranges, or all. `on` says whether to go on.
    pub fn each(&self, p: Posting, only: Option<&[Range<u32>]>, on: &mut dyn FnMut(u32) -> bool) {
        let has = |i: u32| {
            only.is_none_or(|l| {
                let k = l.partition_point(|r| r.end <= i);
                l.get(k).is_some_and(|r| r.start <= i)
            })
        };
        if p.0 & 1 == 1 {
            let i = (p.0 >> 1) as u32;
            if i < self.count && has(i) {
                on(i);
            }
            return;
        }
        let b = self.part(7);
        let mut at = (p.0 >> 1) as usize;
        let n = (varint(b, &mut at).unwrap_or(0) as usize).min(self.count as usize);
        let long = n > STEP;
        if long {
            at += BEST * 4;
        }
        let steps = n.div_ceil(STEP);
        let row = if long { 8 } else { 4 };
        let body = at + steps * row;
        for s in 0..steps {
            let first = u32_at(b, at + s * row);
            if let Some(l) = only {
                // Jump over a step that has nothing wanted.
                let next = if s + 1 < steps {
                    u32_at(b, at + (s + 1) * row)
                } else {
                    u32::MAX
                };
                let k = l.partition_point(|r| r.end <= first);
                if l.get(k).is_none_or(|r| r.start >= next) {
                    continue;
                }
            }
            let mut from = body + if long { u32_at(b, at + s * row + 4) as usize } else { 0 };
            let mut i = first;
            for k in 0..STEP.min(n - s * STEP) {
                if k > 0 {
                    let Ok(d) = varint(b, &mut from) else { return };
                    i = i.saturating_add(d as u32);
                }
                if i < self.count && has(i) && !on(i) {
                    return;
                }
            }
        }
    }
}

/// Ranges of `a` that are not in `b`. Both sorted.
fn without(a: &[Range<u32>], b: &[Range<u32>]) -> Vec<Range<u32>> {
    let (mut o, mut k) = (vec![], 0);
    for r in a {
        let mut from = r.start;
        while k < b.len() && b[k].end <= from {
            k += 1;
        }
        let mut j = k;
        while j < b.len() && b[j].start < r.end {
            if b[j].start > from {
                o.push(from..b[j].start);
            }
            from = from.max(b[j].end);
            j += 1;
        }
        if from < r.end {
            o.push(from..r.end);
        }
    }
    o
}

/// Where the places of a word are.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Posting(u64);

/// Walks through the dictionary and counts wrong letters on the way. Two letters that changed places are one.
struct Nearly<'a> {
    word: &'a [u8],
    wrong: u8,
    open: bool,
}

/// One row of the count, the row before it, and the letter that led here.
#[derive(Clone)]
struct Row {
    now: Vec<u8>,
    before: Vec<u8>,
    letter: u8,
    /// With `open`: the least number of wrong letters of any beginning so far.
    done: u8,
}

impl Row {
    fn best(&self, n: usize) -> u8 {
        self.now.get(n).copied().unwrap_or(u8::MAX)
    }
}

impl Automaton for Nearly<'_> {
    type State = Option<Row>;

    fn start(&self) -> Self::State {
        Some(Row {
            now: (0..=self.word.len()).map(|i| i.min(200) as u8).collect(),
            before: vec![],
            letter: 0,
            done: u8::MAX,
        })
    }

    fn is_match(&self, s: &Self::State) -> bool {
        s.as_ref()
            .is_some_and(|s| s.best(self.word.len()) <= self.wrong || self.open && s.done <= self.wrong)
    }

    fn can_match(&self, s: &Self::State) -> bool {
        s.as_ref()
            .is_some_and(|s| s.done <= self.wrong || s.now.iter().any(|&n| n <= self.wrong))
    }

    fn accept(&self, s: &Self::State, letter: u8) -> Self::State {
        let s = s.as_ref()?;
        // Sounds live under this sign.
        if letter == 1 {
            return None;
        }
        if s.done <= self.wrong && s.now.iter().all(|&n| n > self.wrong) {
            // The beginning fits already, the rest is free.
            return Some(s.clone());
        }
        let n = self.word.len();
        let mut now = Vec::with_capacity(n + 1);
        now.push(s.now[0].saturating_add(1));
        for j in 1..=n {
            let mut v = s.now[j]
                .saturating_add(1)
                .min(now[j - 1] + 1)
                .min(s.now[j - 1].saturating_add((self.word[j - 1] != letter) as u8));
            if j > 1 && !s.before.is_empty() && self.word[j - 2] == letter && self.word[j - 1] == s.letter {
                v = v.min(s.before[j - 2].saturating_add(1));
            }
            now.push(v);
        }
        let done = if self.open { s.done.min(now[n]) } else { u8::MAX };
        if done > self.wrong && now.iter().all(|&v| v > self.wrong) {
            return None;
        }
        Some(Row {
            now,
            before: s.now.clone(),
            letter,
            done,
        })
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::search::build::Builder;
    use crate::search::place::osm_id;
    use crate::search::words::{changes, plain};
    use crate::testing::{folder, Dice};
    use crate::Stop;

    const SYLLABLES: [&str; 24] = [
        "ra", "ma", "na", "pur", "gar", "kan", "del", "sha", "li", "bad", "vi", "ko", "tri", "ba", "zar", "chow", "ki",
        "lon", "ber", "ta", "sun", "mer", "os", "ne",
    ];

    pub(crate) fn some_places(n: usize, seed: u64) -> Vec<Place> {
        let mut r = Dice(seed);
        let ids = [
            "cafe",
            "restaurant",
            "pharmacy",
            "clothes",
            "park",
            "sight",
            "metro",
            "suburb",
            "temple",
        ];
        (0..n)
            .map(|i| {
                let words: Vec<String> = (0..1 + r.below(3))
                    .map(|_| (0..1 + r.below(4)).map(|_| SYLLABLES[r.below(24) as usize]).collect())
                    .collect();
                Place {
                    id: osm_id('n', i as u64 + 1),
                    known: (r.part() * 0.6) as f32,
                    phone: if r.below(2) == 0 {
                        format!("+91 {}", r.below(10_000_000_000))
                    } else {
                        String::new()
                    },
                    ..Place::new(
                        &words.join(" "),
                        ids[r.below(9) as usize],
                        (r.between(77.0, 77.4), r.between(28.4, 28.8)),
                    )
                }
            })
            .collect()
    }

    pub(crate) fn index(name: &str, places: &[Place], streets: &[Street]) -> File {
        let p = folder(name).join("places.yfs");
        let mut b = Builder::new(&p).unwrap();
        places.iter().for_each(|x| b.put(x).unwrap());
        streets.iter().for_each(|s| b.street(s).unwrap());
        b.finish(1_766_000_000, &Stop::new()).unwrap();
        assert_eq!(
            std::fs::read_dir(p.parent().unwrap()).unwrap().count(),
            1,
            "nothing is left beside the index"
        );
        File::open(&p).unwrap()
    }

    #[test]
    fn everything_that_goes_in_comes_out() {
        let l = some_places(3000, 1);
        let f = index("all", &l, &[]);
        assert_eq!((f.len(), f.made), (3000, 1_766_000_000));
        let mut got: Vec<Place> = (0..f.len()).map(|i| f.place(i).unwrap()).collect();
        got.sort_by_key(|p| p.id);
        for (a, b) in l.iter().zip(&got) {
            assert!((a.known - b.known).abs() < 0.01 && metres(a.at, b.at) < 0.1);
            assert_eq!((&a.name, &a.phone, a.kind, a.id), (&b.name, &b.phone, b.kind, b.id));
        }
    }

    #[test]
    fn words_find_their_places_as_a_plain_search_does() {
        let l = some_places(4000, 2);
        let f = index("words", &l, &[]);
        let all: Vec<(u32, String)> = (0..f.len()).map(|i| (i, f.key(i).to_owned())).collect();
        let list = |p: Posting| {
            let mut o = vec![];
            f.each(p, None, &mut |i| {
                o.push(i);
                true
            });
            o
        };
        let mut r = Dice(3);
        for _ in 0..60 {
            let w = plain(&l[r.below(4000) as usize].name)
                .split(' ')
                .next()
                .unwrap()
                .to_owned();
            let want: Vec<u32> = all
                .iter()
                .filter(|a| a.1.split([' ', '\n']).any(|x| x == w))
                .map(|a| a.0)
                .collect();
            let p = f.word(&w).unwrap();
            assert_eq!(list(p), want);
            assert_eq!(f.many(p), want.len());
            // Only some ranges.
            let only = [100..900, 2000..2100];
            let mut got = vec![];
            f.each(p, Some(&only), &mut |i| {
                got.push(i);
                true
            });
            assert_eq!(
                got,
                want.iter()
                    .copied()
                    .filter(|i| only.iter().any(|r| r.contains(i)))
                    .collect::<Vec<_>>()
            );
            // Beginnings and nearly the same words, against a plain count.
            let start = &w[..w.len().min(3)];
            let words: std::collections::BTreeSet<&str> = all.iter().flat_map(|a| a.1.split([' ', '\n'])).collect();
            let got: Vec<String> = f.beginning(start, 100_000).into_iter().map(|b| b.0).collect();
            assert_eq!(
                got,
                words
                    .iter()
                    .filter(|x| x.starts_with(start))
                    .copied()
                    .collect::<Vec<_>>()
            );
            for k in 1..3 {
                let got: Vec<(String, usize)> = f
                    .nearly(&w, k, false, 100_000)
                    .into_iter()
                    .map(|n| (n.0, n.1))
                    .collect();
                let want: Vec<(String, usize)> = words
                    .iter()
                    .map(|x| (x.to_string(), changes(&w, x, k)))
                    .filter(|x| x.1 <= k)
                    .collect();
                assert_eq!(got, want, "{w} {k}");
            }
        }
    }

    #[test]
    fn a_wrong_beginning_finds_longer_words() {
        let l = [
            Place::new("Connaught Place", "suburb", (77.0, 28.0)),
            Place::new("Conifer", "cafe", (77.0, 28.0)),
        ];
        let f = index("open", &l, &[]);
        let w: Vec<_> = f
            .nearly("conau", 1, true, 100)
            .into_iter()
            .map(|n| (n.0, n.1))
            .collect();
        assert_eq!(w, [("connaught".into(), 1)]);
        assert_eq!(f.sounding(&crate::search::words::sound("konnot"), 9).len(), 1);
    }

    #[test]
    fn rings_go_from_near_to_far_and_miss_nothing() {
        let f = index("rings", &some_places(5000, 4), &[]);
        let at = (77.2, 28.6);
        let (mut seen, mut last) = (std::collections::HashSet::new(), 0.0);
        f.rings(at, 100_000.0, &mut |r, l| {
            for i in l.iter().cloned().flatten() {
                assert!(seen.insert(i), "twice");
            }
            for i in 0..f.len() {
                if metres(at, f.hot(i).at) < r {
                    assert!(seen.contains(&i));
                }
            }
            assert!(r > last);
            last = r;
            true
        });
        assert_eq!(seen.len(), 5000);
    }

    #[test]
    fn long_lists_know_their_best() {
        let mut l = some_places(6000, 5);
        l.iter_mut().for_each(|p| p.name = "Starbucks".into());
        l[4321].known = 0.99;
        let f = index("best", &l, &[]);
        let p = f.word("starbucks").unwrap();
        assert_eq!(f.many(p), 6000);
        let best = f.best(p);
        assert_eq!(best.len(), BEST);
        assert!(best.iter().any(|&i| f.hot(i).known > 0.98));
        let mut n = 0;
        f.each(p, None, &mut |_| {
            n += 1;
            true
        });
        assert_eq!(n, 6000);
    }

    #[test]
    fn streets_keep_their_lines_and_houses() {
        let s = Street {
            name: "Janpath".into(),
            names: vec![("hi".into(), "जनपथ".into())],
            lines: vec![vec![(77.2196, 28.6320), (77.2190, 28.6200), (77.2185, 28.6060)]],
            area: "Connaught Place".into(),
            houses: vec![("12".into(), (77.2193, 28.6259)), ("12A".into(), (77.2194, 28.6262))],
        };
        let f = index("streets", &some_places(500, 6), std::slice::from_ref(&s));
        for at in [(77.2196, 28.6318), (77.2185, 28.6062)] {
            let l = f.streets_near(at);
            assert_eq!(l.len(), 1, "{at:?}");
            let (_, t) = f.street(l[0]).unwrap();
            assert_eq!(t.houses.len(), 2);
            assert!(metres(t.houses[1].1, s.houses[1].1) < 0.2 && metres(t.lines[0][2], s.lines[0][2]) < 0.2);
            assert_eq!(t.names, s.names);
        }
        assert!(f.streets_near((77.35, 28.45)).is_empty());
    }

    #[test]
    fn words_that_do_not_fit_into_memory_are_the_same() {
        // The same index once with files on the way and once without.
        let l = some_places(3000, 7);
        let f = index("spill", &l, &[]);
        let to = folder("spill2").join("p.yfs");
        let mut w = super::super::build::tests::spilled(&to, &l, 700);
        w.sort();
        for (word, ids) in w {
            let mut got = vec![];
            f.each(f.word(&word).unwrap(), None, &mut |i| {
                got.push(i);
                true
            });
            assert_eq!(got, ids, "{word}");
        }
    }

    #[test]
    fn a_broken_index_is_an_error_and_no_crash() {
        let d = folder("bad");
        let p = d.join("places.yfs");
        let mut b = Builder::new(&p).unwrap();
        some_places(400, 8).iter().for_each(|x| b.put(x).unwrap());
        b.finish(0, &Stop::new()).unwrap();
        let good = std::fs::read(&p).unwrap();
        let q = d.join("q.yfs");
        for n in [0, 5, 100, 5000, good.len() - 1] {
            std::fs::write(&q, &good[..n]).unwrap();
            assert!(File::open(&q).is_err(), "{n}");
        }
        let mut r = Dice(9);
        for _ in 0..300 {
            let mut b = good.clone();
            for _ in 0..5 {
                let i = r.below(b.len() as u64) as usize;
                b[i] = r.next() as u8;
            }
            std::fs::write(&q, &b).unwrap();
            if let Ok(f) = File::open(&q) {
                for i in (0..f.len().min(400)).step_by(7) {
                    let _ = (f.place(i), f.street(i), f.key(i), f.hot(i));
                }
                f.rings((77.2, 28.6), 50_000.0, &mut |_, _| true);
                f.areas_near((77.2, 28.6), 9000.0);
                f.streets_near((77.2, 28.6));
                for (_, p) in f.beginning("ra", 50) {
                    f.each(p, None, &mut |_| true);
                    f.best(p);
                }
                f.nearly("ramana", 2, true, 50);
            }
        }
    }

    #[test]
    fn an_empty_index_works() {
        let f = index("empty", &[], &[]);
        assert!(f.is_empty() && f.place(0).is_none() && f.word("x").is_none());
        assert!(f
            .inside(&Shape::Circle {
                at: (77.0, 28.0),
                metres: 1e6
            })
            .is_empty());
    }
}
