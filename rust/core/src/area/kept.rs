//! What is known of a far map file: its head and those directories that were read so far.
//!
//! The core has no network. So every question here answers either with what was asked, or with the byte ranges it needs
//! first. The app loads them, gives them back with [`Kept::give`] and asks again. Once the directories of an area are
//! there, the next answer needs nothing and takes some milliseconds, which lets the size follow the finger.
use crate::area::format::{broken, directory, number, put_varint, unpack, varint, Entry, Head, Pack, FRONT};
use crate::area::shape::Shape;
use crate::{Error, Result};
use std::collections::{HashMap, HashSet};
use std::ops::Range;
use std::sync::Arc;

/// An answer, or the bytes that are needed first.
#[derive(Debug, Clone, PartialEq)]
pub enum Step<T> {
    Need(Vec<Range<u64>>),
    Done(T),
}

impl<T> Step<T> {
    pub fn done(self) -> Option<T> {
        match self {
            Step::Done(t) => Some(t),
            Step::Need(_) => None,
        }
    }
}

/// Reads bytes from a file on this device or, in programs that may wait, from a server.
pub trait Source {
    fn load(&mut self, from: u64, len: u64) -> Result<Vec<u8>>;
}

impl Source for std::fs::File {
    fn load(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
        use std::io::{Read, Seek, SeekFrom};
        self.seek(SeekFrom::Start(from))?;
        let mut b = vec![];
        self.take(len).read_to_end(&mut b)?;
        if b.len() as u64 != len {
            return Err(broken("the file ends too early"));
        }
        Ok(b)
    }
}

/// What lies inside a shape.
#[derive(Debug, Clone)]
pub struct Pieces {
    /// In the order of their numbers.
    pub entries: Vec<Entry>,
    /// What they weigh, each different piece once.
    pub bytes: u64,
    /// The head of the file that they are in.
    pub head: Head,
    /// Only for updates: these entries (by their place in `entries`) are the same as in the old region.
    pub same: Vec<bool>,
}

impl Pieces {
    pub(crate) fn new(entries: Vec<Entry>, mut head: Head) -> Self {
        // A map that is cut at a zoom must say so, or whoever draws it asks for pieces that are not there.
        if let Some(e) = entries.last() {
            head.zoom.1 = head.zoom.1.min(crate::area::format::piece_of(e.id).0);
        }
        let mut seen = HashSet::new();
        let bytes = entries
            .iter()
            .filter(|e| seen.insert(e.offset))
            .map(|e| e.length as u64)
            .sum();
        Self {
            entries,
            bytes,
            head,
            same: vec![],
        }
    }

    /// How many bytes must be loaded: all, or for an update only what changed.
    pub fn to_load(&self) -> u64 {
        let mut seen = HashSet::new();
        self.entries
            .iter()
            .enumerate()
            .filter(|(i, e)| !self.same.get(*i).copied().unwrap_or(false) && seen.insert(e.offset))
            .map(|(_, e)| e.length as u64)
            .sum()
    }
}

struct Leaf {
    raw: Vec<u8>,
    /// Bytes of the pieces that come here for the first time in the file, and those that repeat an earlier one.
    sum: Option<(u64, Vec<(u64, u32)>)>,
    /// When it was of use last.
    used: u64,
}

/// How many entries of directories stay unpacked: 24 bytes each.
const OPEN: usize = 1_500_000;
/// How many directories are kept on disk, those that were of use last: 130 KB each. Who has measured a whole country once should not
/// read it again at every start.
const SAVED: usize = 64;

#[derive(Default)]
pub struct Kept {
    head: Option<Head>,
    root: Arc<Vec<Entry>>,
    front: Vec<u8>,
    leaves: HashMap<u64, Leaf>,
    open: HashMap<u64, (u64, Arc<Vec<Entry>>)>,
    count: usize,
    now: u64,
    /// Directories that were asked for: from, how long.
    wanted: HashMap<u64, u64>,
}

impl Kept {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn head(&self) -> Option<&Head> {
        self.head.as_ref()
    }

    /// Takes the bytes of one range that was asked for. More or less than asked is fine: what is whole is kept.
    pub fn give(&mut self, from: u64, bytes: &[u8]) -> Result<()> {
        if self.head.is_none() {
            if from != 0 {
                return Ok(());
            }
            let head = Head::read(bytes)?;
            let end = head.root.0.saturating_add(head.root.1);
            let Some(raw) = bytes.get(head.root.0 as usize..end as usize) else {
                return Err(broken("the first directory is not in the first 16 KB"));
            };
            self.root = Arc::new(directory(raw, head.pack)?);
            self.front = bytes[..end as usize].to_vec();
            self.head = Some(head);
            return Ok(());
        }
        let end = from + bytes.len() as u64;
        let inside: Vec<(u64, u64)> = self
            .wanted
            .iter()
            .filter(|(&a, &n)| a >= from && a + n <= end)
            .map(|(&a, &n)| (a, n))
            .collect();
        for (a, n) in inside {
            let at = (a - from) as usize;
            let raw = bytes[at..at + n as usize].to_vec();
            // A broken one is found now, while it can still be asked for again.
            directory(&raw, self.head.as_ref().map_or(Pack::Gzip, |h| h.pack))?;
            let used = self.now;
            self.leaves.insert(a, Leaf { raw, sum: None, used });
            self.wanted.remove(&a);
        }
        Ok(())
    }

    /// The exact pieces inside a shape.
    pub fn pieces(&mut self, shape: &Shape, deepest: u8) -> Result<Step<Pieces>> {
        let Some(head) = self.head.clone() else {
            return Ok(front());
        };
        let want = shape.cover((head.zoom.0, head.zoom.1.min(deepest)));
        let (mut entries, mut need): (Vec<Entry>, _) = (vec![], vec![]);
        self.collect(
            &self.root.clone(),
            u64::MAX,
            &want,
            0,
            false,
            &mut need,
            &mut |_, dir| {
                entries.extend(dir.iter().filter(|e| touches(&want, e.id..e.id + e.run as u64)));
            },
        )?;
        if !need.is_empty() {
            return Ok(self.ask(need));
        }
        entries.sort_unstable_by_key(|e| e.id);
        Ok(Step::Done(Pieces::new(entries, head)))
    }

    /// What the pieces inside a shape weigh, without a list of them. This is what is asked while a finger draws.
    pub fn size(&mut self, shape: &Shape, deepest: u8) -> Result<Step<u64>> {
        let Some(head) = self.head.clone() else {
            return Ok(front());
        };
        let want = shape.cover((head.zoom.0, head.zoom.1.min(deepest)));
        let (mut sum, mut seen, mut need) = (0, HashSet::new(), vec![]);
        self.collect(
            &self.root.clone(),
            u64::MAX,
            &want,
            0,
            true,
            &mut need,
            &mut |whole, dir| {
                if let Some((own, again)) = whole {
                    sum += *own;
                    sum += again
                        .iter()
                        .filter(|e| seen.insert(e.0))
                        .map(|e| e.1 as u64)
                        .sum::<u64>();
                    return;
                }
                for e in dir.iter().filter(|e| touches(&want, e.id..e.id + e.run as u64)) {
                    if seen.insert(e.offset) {
                        sum += e.length as u64;
                    }
                }
            },
        )?;
        if !need.is_empty() {
            return Ok(self.ask(need));
        }
        Ok(Step::Done(sum))
    }

    /// The bytes of one piece in the file, for the map that is seen online. `None`: this map has nothing there.
    pub fn piece(&mut self, z: u8, x: u32, y: u32) -> Result<Step<Option<Range<u64>>>> {
        let Some(head) = self.head.clone() else {
            return Ok(front());
        };
        if z > 30 || x >= 1 << z || y >= 1 << z {
            return Ok(Step::Done(None));
        }
        let id = number(z, x, y);
        let mut dir = self.root.clone();
        for _ in 0..5 {
            let Some(e) = dir.partition_point(|e| e.id <= id).checked_sub(1).map(|i| dir[i]) else {
                return Ok(Step::Done(None));
            };
            if e.run > 0 {
                let from = head.data.0.saturating_add(e.offset);
                let has = id < e.id + e.run as u64;
                return Ok(Step::Done(has.then(|| from..from + e.length as u64)));
            }
            let at = head.leaves.0.saturating_add(e.offset);
            match self.open(at)? {
                Some(d) => dir = d,
                None => return Ok(self.ask(vec![(at, e.length as u64)])),
            }
        }
        Err(broken("the directories go in a circle"))
    }

    /// Goes through all directories that a list of ranges touches. `on` gets the sums of a directory that lies fully
    /// inside when `sums` is set, or else its entries.
    #[allow(clippy::type_complexity, clippy::too_many_arguments)]
    fn collect(
        &mut self,
        dir: &[Entry],
        end: u64,
        want: &[Range<u64>],
        depth: u8,
        sums: bool,
        need: &mut Vec<(u64, u64)>,
        on: &mut dyn FnMut(Option<&(u64, Vec<(u64, u32)>)>, &[Entry]),
    ) -> Result<()> {
        if depth > 4 {
            return Err(broken("the directories go in a circle"));
        }
        let here: Vec<Entry> = dir.iter().filter(|e| e.run > 0).copied().collect();
        if !here.is_empty() {
            on(None, &here);
        }
        if here.len() == dir.len() {
            return Ok(());
        }
        let base = self.head.as_ref().map_or(0, |h| h.leaves.0);
        for (i, e) in dir.iter().enumerate().filter(|(_, e)| e.run == 0) {
            let next = dir.get(i + 1).map_or(end, |n| n.id);
            if !touches(want, e.id..next) {
                continue;
            }
            let at = base.saturating_add(e.offset);
            if !self.leaves.contains_key(&at) {
                need.push((at, e.length as u64));
                continue;
            }
            let all = want
                .get(want.partition_point(|w| w.end <= e.id))
                .is_some_and(|w| w.start <= e.id && w.end >= next);
            if let Some(s) = self
                .leaves
                .get(&at)
                .and_then(|l| l.sum.as_ref())
                .filter(|_| all && sums)
            {
                on(Some(s), &[]);
                continue;
            }
            let Some(d) = self.open(at)? else { continue };
            if d.iter().all(|e| e.run > 0) {
                on(None, &d);
                if all && sums {
                    self.sum(at, &d);
                }
            } else {
                self.collect(&d, next, want, depth + 1, sums, need, on)?;
            }
        }
        Ok(())
    }

    fn sum(&mut self, at: u64, d: &[Entry]) {
        let (mut own, mut again, mut top) = (0, vec![], None);
        for e in d {
            if top.is_none_or(|t| e.offset >= t) {
                own += e.length as u64;
                top = Some(e.offset + e.length as u64);
            } else {
                again.push((e.offset, e.length));
            }
        }
        again.sort_unstable();
        again.dedup();
        if let Some(l) = self.leaves.get_mut(&at) {
            l.sum = Some((own, again));
        }
    }

    /// Unpacks a directory, or gives the one that still is.
    fn open(&mut self, at: u64) -> Result<Option<Arc<Vec<Entry>>>> {
        self.now += 1;
        let Some(l) = self.leaves.get_mut(&at) else {
            return Ok(None);
        };
        l.used = self.now;
        if let Some(o) = self.open.get_mut(&at) {
            o.0 = self.now;
            return Ok(Some(o.1.clone()));
        }
        let Ok(d) = directory(&l.raw, self.head.as_ref().map_or(Pack::Gzip, |h| h.pack)) else {
            // It was damaged on the disk: it is asked for again.
            self.leaves.remove(&at);
            return Ok(None);
        };
        let d = Arc::new(d);
        self.count += d.len();
        while self.count > OPEN {
            let Some(old) = self.open.iter().min_by_key(|o| o.1 .0).map(|o| *o.0) else {
                break;
            };
            if let Some((_, d)) = self.open.remove(&old) {
                self.count -= d.len();
            }
        }
        self.open.insert(at, (self.now, d.clone()));
        Ok(Some(d))
    }

    /// Directories that lie beside each other are asked for in one go.
    fn ask<T>(&mut self, mut need: Vec<(u64, u64)>) -> Step<T> {
        need.sort_unstable();
        need.dedup();
        let mut out: Vec<Range<u64>> = vec![];
        for (a, n) in need {
            self.wanted.insert(a, n);
            match out.last_mut() {
                Some(l) if a <= l.end + 65_536 && a + n - l.start < 4_000_000 => l.end = l.end.max(a + n),
                _ => out.push(a..a + n),
            }
        }
        Step::Need(out)
    }

    /// Everything that is known, to keep on disk. `id` names the exact file it is from.
    pub fn save(&self, id: &str) -> Vec<u8> {
        let mut b = vec![];
        let mut put = |x: &[u8]| {
            put_varint(&mut b, x.len() as u64);
            b.extend(x);
        };
        put(id.as_bytes());
        put(&self.front);
        let mut l: Vec<_> = self.leaves.iter().collect();
        l.sort_unstable_by_key(|(_, l)| std::cmp::Reverse(l.used));
        l.truncate(SAVED);
        // The one of use last comes last, so that the order is the same after the next start.
        for (at, l) in l.into_iter().rev() {
            put(&at.to_le_bytes());
            put(&l.raw);
        }
        b
    }

    /// Takes back what was saved. `None` when it is from another file or broken: then start with nothing.
    pub fn load(id: &str, saved: &[u8]) -> Option<Self> {
        let mut at = 0;
        let mut take = || {
            let n = varint(saved, &mut at).ok()? as usize;
            let b = saved.get(at..at.checked_add(n)?)?;
            at += n;
            Some(b)
        };
        if take()? != id.as_bytes() {
            return None;
        }
        let mut k = Self::new();
        k.give(0, take()?).ok()?;
        while let Some(p) = take() {
            let from = u64::from_le_bytes(p.try_into().ok()?);
            let raw = take()?.to_vec();
            k.now += 1;
            let used = k.now;
            // It is unpacked when it is needed, and not all of them at every start.
            k.leaves.insert(from, Leaf { raw, sum: None, used });
        }
        Some(k)
    }

    /// The words of the maker about the map, where the bytes of `head.about` were loaded.
    pub fn about(&self, raw: &[u8]) -> Result<String> {
        let pack = self.head.as_ref().map_or(Pack::Gzip, |h| h.pack);
        Ok(String::from_utf8_lossy(&unpack(raw, pack, 16 << 20)?).into_owned())
    }
}

fn front<T>() -> Step<T> {
    Step::Need(std::iter::once(0..FRONT).collect())
}

fn touches(want: &[Range<u64>], r: Range<u64>) -> bool {
    let i = want.partition_point(|w| w.end <= r.start);
    want.get(i).is_some_and(|w| w.start < r.end)
}

/// Something that asks for bytes and takes them.
pub trait Asks {
    fn give(&mut self, from: u64, bytes: &[u8]) -> Result<()>;
}

impl Asks for Kept {
    fn give(&mut self, from: u64, bytes: &[u8]) -> Result<()> {
        Kept::give(self, from, bytes)
    }
}

/// Asks a source for everything that a question needs until it is answered. For files on this device.
pub fn until<K: Asks, T>(
    kept: &mut K,
    source: &mut dyn Source,
    question: &mut dyn FnMut(&mut K) -> Result<Step<T>>,
) -> Result<T> {
    for _ in 0..64 {
        match question(kept)? {
            Step::Done(t) => return Ok(t),
            Step::Need(l) => {
                for r in l {
                    let b = match source.load(r.start, r.end - r.start) {
                        // The first 16 KB may be more than a small file has.
                        Err(Error::Broken(_)) if r.start == 0 => small_front(source)?,
                        b => b?,
                    };
                    kept.give(r.start, &b)?;
                }
            }
        }
    }
    Err(broken("the map file asks for its directories again and again"))
}

fn small_front(source: &mut dyn Source) -> Result<Vec<u8>> {
    let h = Head::read(&source.load(0, 127)?)?;
    source.load(0, h.root.0.saturating_add(h.root.1))
}

/// Finds the pieces inside a shape. Reads only directories, no map.
pub fn pieces(source: &mut dyn Source, shape: &Shape, deepest: u8) -> Result<Pieces> {
    until(&mut Kept::new(), source, &mut |k: &mut Kept| k.pieces(shape, deepest))
}

/// The byte ranges to ask for, joined where less than `gap` bytes lie between them, none longer than `most` unless one
/// piece alone is.
pub fn ranges(entries: &[Entry], data: u64, gap: u64, most: u64) -> Vec<Range<u64>> {
    let mut l: Vec<Range<u64>> = entries
        .iter()
        .map(|e| data + e.offset..data + e.offset + e.length as u64)
        .collect();
    l.sort_unstable_by_key(|r| (r.start, r.end));
    let mut out: Vec<Range<u64>> = vec![];
    for r in l {
        match out.last_mut() {
            Some(o) if r.end <= o.end => {}
            Some(o) if r.start <= o.end + gap && r.end - o.start <= most => o.end = r.end,
            _ => out.push(r),
        }
    }
    out
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::testing::{file, Dice};
    use std::fs::File;

    fn cp() -> File {
        File::open(file("cp.pmtiles")).unwrap()
    }

    /// Counts what is asked.
    struct Counting(File, u64);
    impl Source for Counting {
        fn load(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
            self.1 += 1;
            self.0.load(from, len)
        }
    }

    #[test]
    fn a_smaller_shape_and_less_detail_weigh_less() {
        let all = pieces(&mut cp(), &Shape::square(77.205, 28.620, 77.235, 28.645), 15).unwrap();
        let part = pieces(&mut cp(), &Shape::square(77.215, 28.630, 77.220, 28.635), 15).unwrap();
        assert!(part.bytes < all.bytes && !part.entries.is_empty());
        let flat = pieces(&mut cp(), &Shape::square(77.205, 28.620, 77.235, 28.645), 12).unwrap();
        assert!(flat.bytes < all.bytes);
    }

    #[test]
    fn a_piece_is_a_packed_map_tile() {
        let mut f = cp();
        let p = pieces(&mut f, &Shape::square(77.215, 28.630, 77.220, 28.635), 15).unwrap();
        let e = p.entries.last().unwrap();
        assert_eq!(&f.load(p.head.data.0 + e.offset, 2).unwrap(), &[0x1f, 0x8b]);
    }

    /// A map large enough to have directories under directories.
    pub(crate) fn large(name: &str) -> std::path::PathBuf {
        let p = crate::testing::folder(name).join("large.pmtiles");
        let mut w = crate::area::Writer::new(&p, (0, 15), [76.0, 27.0, 79.0, 30.0], 1, Pack::Plain, "{}").unwrap();
        let mut r = Dice(5);
        for range in Shape::square(76.6, 28.2, 77.8, 29.0).cover((0, 15)) {
            for id in range {
                let (z, x, y) = crate::area::format::piece_of(id);
                let n = r.below(60) as usize + 1;
                let b: Vec<u8> = if r.below(5) == 0 {
                    b"nothing here".to_vec()
                } else {
                    (0..n).map(|_| r.next() as u8).collect()
                };
                w.put(z, x, y, &b).unwrap();
            }
        }
        w.finish().unwrap();
        p
    }

    #[test]
    fn the_size_is_the_sum_of_the_pieces_and_needs_nothing_the_second_time() {
        let p = large("size");
        let (mut s, mut k) = (Counting(File::open(&p).unwrap(), 0), Kept::new());
        let mut r = Dice(6);
        for i in 0..40 {
            let (x, y, w) = (r.between(76.7, 77.5), r.between(28.3, 28.8), r.between(0.01, 0.4));
            let shape = Shape::Line {
                points: vec![(x, y), (x + w, y), (x + w / 2.0, y + w)],
            };
            let exact = until(&mut k, &mut s, &mut |k: &mut Kept| k.pieces(&shape, 15))
                .unwrap()
                .bytes;
            let size = until(&mut k, &mut s, &mut |k: &mut Kept| k.size(&shape, 15)).unwrap();
            assert!((size as f64 / exact as f64 - 1.0).abs() < 0.01, "{i}: {size} {exact}");
            let before = s.1;
            assert_eq!(
                until(&mut k, &mut s, &mut |k: &mut Kept| k.size(&shape, 15)).unwrap(),
                size
            );
            assert_eq!(s.1, before, "the second answer asks nothing");
        }
        // Kept on disk, all of it is there again.
        let saved = k.save("planet 1");
        assert!(Kept::load("planet 2", &saved).is_none() && Kept::load("planet 1", &saved[..200]).is_none());
        let mut again = Kept::load("planet 1", &saved).unwrap();
        let shape = Shape::square(76.8, 28.4, 77.2, 28.7);
        let a = until(&mut k, &mut s, &mut |k: &mut Kept| k.size(&shape, 15)).unwrap();
        let b = until(&mut again, &mut s, &mut |k: &mut Kept| k.size(&shape, 15)).unwrap();
        assert!((a as f64 / b as f64 - 1.0).abs() < 0.01);
    }

    #[test]
    fn only_what_was_of_use_last_is_kept_and_a_damaged_directory_comes_again() {
        let p = large("last");
        let (mut s, mut k) = (Counting(File::open(&p).unwrap(), 0), Kept::new());
        let all = Shape::square(76.6, 28.2, 77.8, 29.0);
        until(&mut k, &mut s, &mut |k: &mut Kept| k.size(&all, 15)).unwrap();
        // As if a country had been measured.
        let one = k.leaves.values().next().unwrap().raw.clone();
        for i in 0..500u64 {
            let (raw, used) = (one.clone(), 0);
            k.leaves.insert(1 << 40 | i, Leaf { raw, sum: None, used });
        }
        let (z, x, y) = (15, 23412, 13661);
        let there = until(&mut k, &mut s, &mut |k: &mut Kept| k.piece(z, x, y)).unwrap();
        assert!(there.is_some());
        let saved = k.save("planet 1");
        let mut again = Kept::load("planet 1", &saved).unwrap();
        assert_eq!(again.leaves.len(), SAVED.min(k.leaves.len()));
        let before = s.1;
        let found = until(&mut again, &mut s, &mut |k: &mut Kept| k.piece(z, x, y)).unwrap();
        assert_eq!(
            (found, s.1),
            (there.clone(), before),
            "the last one is there without a question"
        );

        for l in again.leaves.values_mut() {
            l.raw.fill(0xff);
        }
        again.open.clear();
        let found = until(&mut again, &mut s, &mut |k: &mut Kept| k.piece(z, x, y)).unwrap();
        assert_eq!(found, there);
        assert!(s.1 > before);
    }

    #[test]
    fn one_piece_is_found_without_the_others() {
        let p = large("one");
        let t = crate::Tiles::open(std::slice::from_ref(&p)).unwrap();
        let (mut s, mut k) = (Counting(File::open(&p).unwrap(), 0), Kept::new());
        let mut r = Dice(7);
        for _ in 0..200 {
            let (z, at) = (10 + r.below(6) as u8, (r.between(76.4, 78.0), r.between(28.0, 29.2)));
            let (x, y) = crate::mvt::piece(z, at);
            let found = until(&mut k, &mut s, &mut |k: &mut Kept| k.piece(z, x, y)).unwrap();
            let bytes = found.map(|r| s.0.load(r.start, r.end - r.start).unwrap());
            assert_eq!(bytes, t.get(z, x, y));
        }
    }

    #[test]
    fn every_wanted_byte_is_in_a_range() {
        let p = pieces(&mut cp(), &Shape::square(77.21, 28.625, 77.23, 28.64), 15).unwrap();
        for gap in [0, 500, 20_000] {
            let data = p.head.data.0;
            let r = ranges(&p.entries, data, gap, 300_000);
            assert!(p.entries.iter().all(|e| r
                .iter()
                .any(|r| r.start <= data + e.offset && r.end >= data + e.offset + e.length as u64)));
            assert!(r.windows(2).all(|w| w[0].end <= w[1].start));
            assert!(gap < 20_000 || r.len() < p.entries.len());
        }
    }

    #[test]
    fn nonsense_is_an_error_and_no_crash() {
        struct Junk(Vec<u8>);
        impl Source for Junk {
            fn load(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
                self.0
                    .get(from as usize..(from + len) as usize)
                    .map(<[u8]>::to_vec)
                    .ok_or_else(|| Error::Broken("past the end".into()))
            }
        }
        let shape = Shape::square(77.0, 28.0, 78.0, 29.0);
        assert!(pieces(&mut Junk(vec![7; 40_000]), &shape, 15).is_err());
        assert!(pieces(&mut Junk(vec![]), &shape, 15).is_err());
        let good = std::fs::read(large("junk")).unwrap();
        let mut r = Dice(2);
        for _ in 0..200 {
            let mut b = good.clone();
            for _ in 0..3 {
                let i = r.below(3000) as usize;
                b[i] = r.next() as u8;
            }
            let _ = pieces(&mut Junk(b), &shape, 15);
        }
    }
}
