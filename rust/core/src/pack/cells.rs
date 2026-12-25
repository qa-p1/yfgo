//! The places of the whole world as one long file in squares of a quarter of a degree, so that a region loads only its own.
//!
//! `places.000`, `places.001` and so on: the file, cut where it had to be. Every square is a zstd frame of its own. In it,
//! each place is its length and then what `Place::write` gives. Sixteen squares of one degree lie side by side, so most
//! regions are one request.
//!
//! `places.list`, packed with zstd as a whole: `YFPL`, version, when it was made (i64), the names of the kinds and of the
//! flags that the places use by number, how many squares, and for each its distance from the one before and its length.
use crate::area::format::{broken, put_varint, varint};
use crate::area::Shape;
use crate::search::kinds::{kinds, Kind};
use crate::search::Place;
use crate::{lon, Error, Point, Result, Stop};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::ops::Range;
use std::path::{Path, PathBuf};

const MAGIC: &[u8] = b"YFPL";
const VERSION: u64 = 1;
/// No list of the world is larger than this when unpacked.
const MOST: u64 = 256 << 20;

/// The number of the square that a point is in: 16 follow each other in one degree.
pub fn cell_of(at: Point) -> u32 {
    let part = |v: f64, most: u32| ((v * 4.0).floor().max(0.0) as u32).min(most - 1);
    let (x, y) = (part(lon(at.0) + 180.0, 1440), part(at.1 + 90.0, 720));
    ((y / 4) * 360 + x / 4) * 16 + (y % 4) * 4 + x % 4
}

/// South-west corner of a square.
#[cfg(test)]
fn corner(cell: u32) -> Point {
    let (d, s) = (cell / 16, cell % 16);
    (
        (d % 360) as f64 - 180.0 + (s % 4) as f64 / 4.0,
        (d / 360) as f64 - 90.0 + (s / 4) as f64 / 4.0,
    )
}

/// The squares that a shape touches, with those a little beside it.
pub fn cells(shape: &Shape) -> Vec<u32> {
    // Pieces that are much smaller than a square, but not so many that a country takes long.
    let z = if shape.km2() < 300_000.0 { 13 } else { 10 };
    let mut out = std::collections::BTreeSet::new();
    for r in shape.cover((z, z)) {
        // Whole blocks of pieces at once: a block that starts at a multiple of its size is a square of the map.
        let first = crate::area::format::first(z);
        let (mut at, end) = (r.start - first, r.end - first);
        while at < end {
            let mut up = 0;
            while up < z && at % (4 << (2 * up)) == 0 && at + (4 << (2 * up)) <= end {
                up += 1;
            }
            let (_, x, y) = crate::area::format::piece_of(crate::area::format::first(z - up) + (at >> (2 * up)));
            let n = 2f64.powi((z - up) as i32);
            let a = crate::mvt::unworld((x as f64 / n, (y + 1) as f64 / n));
            let b = crate::mvt::unworld(((x + 1) as f64 / n, y as f64 / n));
            let side = |v: f64, most: i64| ((v * 4.0).floor() as i64).clamp(0, most);
            for j in side(a.1 + 90.0, 719)..=side(b.1 + 90.0 - 1e-9, 719) {
                for i in side(a.0 + 180.0, 1439)..=side(b.0 + 180.0 - 1e-9, 1439) {
                    out.insert(cell_of((i as f64 / 4.0 - 179.9, j as f64 / 4.0 - 89.9)));
                }
            }
            at += 1 << (2 * up);
        }
    }
    out.into_iter().collect()
}

/// What the list says about the places of the world.
#[derive(Clone, Debug, Default)]
pub struct List {
    pub made: i64,
    kinds: Vec<Kind>,
    /// Bit in the file and bit in this app.
    flags: Vec<(u32, u32)>,
    /// Sorted: square, where it begins and ends.
    cells: Vec<(u32, u64, u64)>,
}

impl List {
    pub fn read(b: &[u8]) -> Result<Self> {
        let mut plain = vec![];
        zstd::Decoder::new(b)
            .and_then(|d| d.take(MOST).read_to_end(&mut plain))
            .map_err(|e| broken(&format!("the list of places: {e}")))?;
        let b = plain.as_slice();
        if b.get(..4) != Some(MAGIC) {
            return Err(broken("this is no list of places"));
        }
        let mut at = 4;
        if varint(b, &mut at)? != VERSION {
            return Err(broken("the list of places is of a newer kind"));
        }
        let made = varint(b, &mut at)? as i64;
        let words = |at: &mut usize| -> Result<Vec<String>> {
            let n = varint(b, at)?;
            (0..n)
                .map(|_| {
                    let n = varint(b, at)? as usize;
                    let w = b
                        .get(*at..at.saturating_add(n))
                        .ok_or_else(|| broken("the list of places ends too early"))?;
                    *at += n;
                    Ok(String::from_utf8_lossy(w).into_owned())
                })
                .collect()
        };
        // Another version of the app may have other kinds in another order.
        let k = kinds();
        let list = words(&mut at)?
            .iter()
            .map(|w| k.named(w).unwrap_or(k.other()))
            .collect();
        let flags = words(&mut at)?
            .iter()
            .enumerate()
            .filter(|(i, _)| *i < 28)
            .map(|(i, w)| (1 << i, k.flag(w)))
            .collect();
        let (mut cells, mut cell, mut from) = (vec![], 0u64, 0u64);
        for i in 0..varint(b, &mut at)? {
            cell += varint(b, &mut at)? + (i > 0) as u64;
            let end = from
                .checked_add(varint(b, &mut at)?)
                .ok_or_else(|| broken("the list of places goes too far"))?;
            cells.push((
                u32::try_from(cell).map_err(|_| broken("a square outside the world"))?,
                from,
                end,
            ));
            from = end;
        }
        Ok(Self {
            made,
            kinds: list,
            flags,
            cells,
        })
    }

    /// How long the whole file is.
    pub fn size(&self) -> u64 {
        self.cells.last().map_or(0, |c| c.2)
    }

    /// Squares with places inside a shape, and where they are in the file.
    pub fn inside(&self, shape: &Shape) -> Vec<(u32, Range<u64>)> {
        cells(shape)
            .into_iter()
            .filter_map(|c| {
                let i = self.cells.binary_search_by_key(&c, |e| e.0).ok()?;
                Some((c, self.cells[i].1..self.cells[i].2))
            })
            .collect()
    }

    /// Every place of one square, one after the other.
    pub fn each(&self, frame: impl Read, on: &mut dyn FnMut(Place) -> Result<()>) -> Result<()> {
        self.raw(frame, &mut |b| on(self.place(b)?))
    }

    /// One place from the bytes of [`Self::raw`].
    pub fn place(&self, b: &[u8]) -> Result<Place> {
        let mut p = Place::read(b, &mut 0, &self.kinds)?;
        let theirs = p.flags;
        p.flags &= !crate::search::place::flag::ALL;
        for (a, b) in &self.flags {
            if theirs & a != 0 {
                p.flags |= b;
            }
        }
        Ok(p)
    }

    /// The kind of a place, without reading the rest of it.
    pub fn kind(&self, b: &[u8]) -> Result<Kind> {
        let k = varint(b, &mut 21)? as usize;
        Ok(self.kinds.get(k).copied().unwrap_or(kinds().other()))
    }

    /// The bytes of every place of a frame.
    pub fn raw(&self, frame: impl Read, on: &mut dyn FnMut(&[u8]) -> Result<()>) -> Result<()> {
        let bad = |e: std::io::Error| broken(&format!("a square of places: {e}"));
        let mut d = std::io::BufReader::new(zstd::Decoder::new(frame).map_err(bad)?);
        let mut b = vec![];
        loop {
            let (mut n, mut shift) = (0u64, 0);
            loop {
                let mut c = [0];
                if d.read(&mut c).map_err(bad)? == 0 {
                    return if shift == 0 {
                        Ok(())
                    } else {
                        Err(broken("a square of places ends too early"))
                    };
                }
                n |= ((c[0] & 127) as u64) << shift;
                shift += 7;
                if c[0] < 128 {
                    break;
                }
                if shift > 28 {
                    return Err(broken("a place is too long"));
                }
            }
            b.clear();
            (&mut d).take(n).read_to_end(&mut b).map_err(bad)?;
            if b.len() as u64 != n {
                return Err(broken("a square of places ends too early"));
            }
            on(&b)?;
        }
    }
}

/// The places of one square as one frame.
pub fn pack(places: &[Place]) -> Result<Vec<u8>> {
    let mut z = zstd::Encoder::new(vec![], 15)?;
    z.include_checksum(true)?;
    let (mut b, mut n) = (vec![], vec![]);
    for p in places {
        b.clear();
        n.clear();
        p.write(p.kind.0 as u64, &mut b);
        put_varint(&mut n, b.len() as u64);
        z.write_all(&n)?;
        z.write_all(&b)?;
    }
    Ok(z.finish()?)
}

/// Writes the file. Squares come in the order of their numbers.
pub struct Writer<W: Write> {
    to: W,
    cells: Vec<(u32, u64)>,
}

impl<W: Write> Writer<W> {
    pub fn new(to: W) -> Self {
        Self { to, cells: vec![] }
    }

    /// All places of one square, the best known first.
    pub fn put(&mut self, cell: u32, places: &[Place]) -> Result<()> {
        if places.is_empty() {
            return Ok(());
        }
        self.put_packed(cell, &pack(places)?)
    }

    /// The same, packed before by [`pack`] in another thread.
    pub fn put_packed(&mut self, cell: u32, frame: &[u8]) -> Result<()> {
        if self.cells.last().is_some_and(|l| l.0 >= cell) {
            return Err(broken("the squares are not in order"));
        }
        self.to.write_all(frame)?;
        self.cells.push((cell, frame.len() as u64));
        Ok(())
    }

    /// Gives back what the list file has to hold.
    pub fn finish(mut self, made: i64) -> Result<Vec<u8>> {
        self.to.flush()?;
        let mut b = MAGIC.to_vec();
        put_varint(&mut b, VERSION);
        put_varint(&mut b, made.max(0) as u64);
        let k = kinds();
        let mut words = |l: Vec<&str>| {
            put_varint(&mut b, l.len() as u64);
            for w in l {
                put_varint(&mut b, w.len() as u64);
                b.extend(w.as_bytes());
            }
        };
        words(k.all().map(|k| k.1.id.as_str()).collect());
        words(k.flags().iter().map(|f| f.id.as_str()).collect());
        put_varint(&mut b, self.cells.len() as u64);
        let mut next = 0;
        for (cell, n) in &self.cells {
            put_varint(&mut b, (cell - next) as u64);
            put_varint(&mut b, *n);
            next = cell + 1;
        }
        Ok(zstd::encode_all(b.as_slice(), 19)?)
    }
}

/// The loading of the squares of one region. It can stop at any moment: each square that is whole is a file of its own.
pub struct Load {
    folder: PathBuf,
    /// Square, where it is, and whether it is there.
    cells: Vec<(u32, Range<u64>, bool)>,
}

/// Squares with less than this between them come in one request.
const GAP: u64 = 32 << 10;
const REQUEST: u64 = 8 << 20;

impl Load {
    pub fn begin(folder: &Path, list: &List, shape: &Shape) -> Result<Self> {
        std::fs::create_dir_all(folder)?;
        // Squares of another month are of no use: the folder is named by the caller for one month, but may be old.
        let stamp = folder.join("made");
        let made = list.made.to_string();
        if std::fs::read_to_string(&stamp).ok().as_deref() != Some(&made) {
            for f in std::fs::read_dir(folder)?.flatten() {
                std::fs::remove_file(f.path())?;
            }
            std::fs::write(&stamp, made)?;
        }
        let cells = list
            .inside(shape)
            .into_iter()
            .map(|(c, r)| {
                let n = std::fs::metadata(folder.join(format!("{c}.places"))).map_or(0, |m| m.len());
                let there = n == r.end - r.start;
                (c, r, there)
            })
            .collect();
        Ok(Self {
            folder: folder.into(),
            cells,
        })
    }

    pub fn bytes(&self) -> u64 {
        self.cells.iter().map(|c| c.1.end - c.1.start).sum()
    }

    pub fn done(&self) -> u64 {
        self.cells.iter().filter(|c| c.2).map(|c| c.1.end - c.1.start).sum()
    }

    /// What must still be loaded.
    pub fn left(&self) -> Vec<Range<u64>> {
        let mut out: Vec<Range<u64>> = vec![];
        let mut left: Vec<&Range<u64>> = self.cells.iter().filter(|c| !c.2).map(|c| &c.1).collect();
        left.sort_by_key(|r| r.start);
        for r in left {
            match out.last_mut() {
                Some(l) if r.start - l.end <= GAP && r.end - l.start <= REQUEST => l.end = r.end,
                _ => out.push(r.clone()),
            }
        }
        out
    }

    /// Takes one range that was asked for, or any other.
    pub fn give(&mut self, from: u64, bytes: &[u8]) -> Result<()> {
        let end = from.saturating_add(bytes.len() as u64);
        for (c, r, there) in self.cells.iter_mut().filter(|c| !c.2) {
            if r.start < from || r.end > end {
                continue;
            }
            let b = &bytes[(r.start - from) as usize..(r.end - from) as usize];
            // The checksum in the frame finds what came damaged.
            std::io::copy(
                &mut zstd::Decoder::new(b).map_err(|e| broken(&e.to_string()))?,
                &mut std::io::sink(),
            )
            .map_err(|e| broken(&format!("a square of places came damaged: {e}")))?;
            let to = self.folder.join(format!("{c}.places"));
            let part = to.with_extension("part");
            std::fs::write(&part, b)?;
            std::fs::rename(&part, &to)?;
            *there = true;
        }
        Ok(())
    }

    /// Every place that is there.
    pub fn each(&self, list: &List, stop: &Stop, on: &mut dyn FnMut(Place) -> Result<()>) -> Result<()> {
        self.raw(list, stop, &mut |b| on(list.place(b)?))
    }

    /// The bytes of every place that is there, for [`List::place`].
    pub fn raw(&self, list: &List, stop: &Stop, on: &mut dyn FnMut(&[u8]) -> Result<()>) -> Result<()> {
        for (c, _, there) in &self.cells {
            if stop.stopped() {
                return Err(Error::Stopped);
            }
            if *there {
                let f = std::fs::File::open(self.folder.join(format!("{c}.places")))?;
                list.raw(std::io::BufReader::new(f), on)?;
            }
        }
        Ok(())
    }
}

/// Cuts places into their squares, each sorted by how known they are.
pub fn by_cell(places: Vec<Place>) -> Vec<(u32, Vec<Place>)> {
    let mut m: HashMap<u32, Vec<Place>> = HashMap::new();
    for p in places {
        m.entry(cell_of(p.at)).or_default().push(p);
    }
    let mut l: Vec<(u32, Vec<Place>)> = m.into_iter().collect();
    l.sort_by_key(|c| c.0);
    for (_, p) in &mut l {
        p.sort_by(|a, b| b.known.total_cmp(&a.known).then(a.id.cmp(&b.id)));
    }
    l
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::search::index::tests::some_places;
    use crate::testing::{folder, Dice};

    #[test]
    fn a_square_is_where_its_points_are() {
        let mut r = Dice(1);
        for _ in 0..20_000 {
            let p = (r.between(-180.0, 180.0), r.between(-90.0, 90.0));
            let c = corner(cell_of(p));
            assert!(
                p.0 >= c.0 && p.0 < c.0 + 0.25 && p.1 >= c.1 && p.1 <= c.1 + 0.25,
                "{p:?} {c:?}"
            );
        }
        assert!(cell_of((180.0, 90.0)) < 360 * 180 * 16);
        assert!(cell_of((f64::NAN, 0.0)) < 360 * 180 * 16);
    }

    #[test]
    fn a_shape_finds_the_squares_of_all_its_points() {
        let mut r = Dice(2);
        for i in 0..60 {
            let at = (r.between(-180.0, 180.0), r.between(-80.0, 80.0));
            let metres = [900.0, 30_000.0, 700_000.0][i % 3];
            let s = Shape::Circle { at, metres };
            let c = cells(&s);
            for _ in 0..200 {
                let p = crate::go(at, r.between(0.0, 360.0), metres * r.part());
                if p.1.abs() < 85.0 {
                    assert!(c.binary_search(&cell_of(p)).is_ok(), "{at:?} {metres} {p:?}");
                }
            }
            if metres < 1000.0 {
                assert!(c.len() <= 6);
            }
        }
    }

    #[test]
    fn written_loaded_and_read_again() {
        let dir = folder("cells");
        let mut places = some_places(3000, 4);
        for (i, p) in places.iter_mut().enumerate() {
            p.at = (77.0 + (i % 60) as f64 / 40.0, 28.0 + (i / 60) as f64 / 40.0);
            p.flags = kinds().flag("vegan") | crate::search::place::flag::WEB_OVERTURE;
        }
        let mut file = vec![];
        let mut w = Writer::new(&mut file);
        for (c, l) in by_cell(places.clone()) {
            w.put(c, &l).unwrap();
        }
        let raw = w.finish(1_782_000_000).unwrap();
        let list = List::read(&raw).unwrap();
        assert_eq!((list.made, list.size()), (1_782_000_000, file.len() as u64));
        let shape = Shape::square(77.3, 28.2, 77.9, 28.9);
        let mut l = Load::begin(&dir.join("p"), &list, &shape).unwrap();
        assert!(l.bytes() > 0 && l.done() == 0);
        // Half of it, then the app is closed.
        let first = l.left()[0].clone();
        l.give(first.start, &file[first.start as usize..first.end as usize])
            .unwrap();
        let mut l = Load::begin(&dir.join("p"), &list, &shape).unwrap();
        assert!(l.done() > 0);
        while let Some(r) = l.left().first().cloned() {
            l.give(r.start, &file[r.start as usize..r.end as usize]).unwrap();
        }
        assert_eq!(l.done(), l.bytes());
        let mut got = HashMap::new();
        l.each(&list, &Stop::new(), &mut |p| {
            got.insert(p.id, p);
            Ok(())
        })
        .unwrap();
        for p in places.iter().filter(|p| shape.has(p.at)) {
            let g = &got[&p.id];
            assert_eq!((&g.name, g.kind, g.flags), (&p.name, p.kind, p.flags));
        }
        // Another month begins again.
        let newer = List { made: 5, ..list };
        assert_eq!(Load::begin(&dir.join("p"), &newer, &shape).unwrap().done(), 0);
    }

    #[test]
    fn damage_is_an_error_and_no_crash() {
        let dir = folder("cells2");
        let places = some_places(300, 5);
        let mut file = vec![];
        let mut w = Writer::new(&mut file);
        for (c, l) in by_cell(places) {
            w.put(c, &l).unwrap();
        }
        let raw = w.finish(7).unwrap();
        let list = List::read(&raw).unwrap();
        let all = Shape::square(-179.9, -84.0, 179.9, 84.0);
        let mut l = Load::begin(&dir, &list, &all).unwrap();
        let r = l.left()[0].clone();
        let mut b = file[r.start as usize..r.end as usize].to_vec();
        let m = b.len() / 2;
        b[m] ^= 0x55;
        assert!(l.give(r.start, &b).is_err());
        let mut d = Dice(6);
        for _ in 0..500 {
            let mut b = raw.clone();
            let i = d.below(b.len() as u64) as usize;
            b[i] = d.next() as u8;
            b.truncate(d.below(b.len() as u64 + 1) as usize);
            let _ = List::read(&b);
            let mut f = file.clone();
            let i = d.below(f.len() as u64) as usize;
            f[i] = d.next() as u8;
            let _ = list.each(f.as_slice(), &mut |_| Ok(()));
        }
    }
}
