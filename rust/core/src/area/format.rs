//! PMTiles 3: one file with all pieces of a map. The head, the directories, and a writer for new files.
//! <https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md>
use crate::{Error, Result};
use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;

/// The head and the first directory lie in the first 16 KB of every file.
pub const FRONT: u64 = 16_384;
const HEAD: u64 = 127;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct Entry {
    pub id: u64,
    pub offset: u64,
    pub length: u32,
    /// How many pieces in a row are this same one. 0 points to another directory.
    pub run: u32,
}

/// How something is packed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pack {
    Plain,
    Gzip,
    Zstd,
}

impl Pack {
    fn of(b: u8) -> Option<Self> {
        // 0 means that the maker did not say, which is always plain in practice.
        match b {
            0 | 1 => Some(Pack::Plain),
            2 => Some(Pack::Gzip),
            4 => Some(Pack::Zstd),
            _ => None,
        }
    }
    fn code(self) -> u8 {
        match self {
            Pack::Plain => 1,
            Pack::Gzip => 2,
            Pack::Zstd => 4,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Head {
    /// Where the first directory is: from and how long.
    pub root: (u64, u64),
    pub about: (u64, u64),
    pub leaves: (u64, u64),
    pub data: (u64, u64),
    pub zoom: (u8, u8),
    /// How the directories are packed.
    pub pack: Pack,
    /// How each piece is packed.
    pub tiles: Pack,
    /// 1 vector, 2 png, 3 jpeg, 4 webp, 5 avif.
    pub kind: u8,
    /// West, south, east, north.
    pub bounds: [f64; 4],
}

pub(crate) fn broken(why: &str) -> Error {
    Error::Broken(why.into())
}

fn u64_at(b: &[u8], at: usize) -> u64 {
    b.get(at..at + 8)
        .and_then(|s| s.try_into().ok())
        .map_or(0, u64::from_le_bytes)
}

fn degrees_at(b: &[u8], at: usize) -> f64 {
    b.get(at..at + 4)
        .and_then(|s| s.try_into().ok())
        .map_or(0.0, |s| i32::from_le_bytes(s) as f64 / 1e7)
}

impl Head {
    pub fn read(b: &[u8]) -> Result<Self> {
        if b.len() < HEAD as usize || &b[..7] != b"PMTiles" || b[7] != 3 {
            return Err(broken("this is not a PMTiles 3 file"));
        }
        let pack = Pack::of(b[97]).ok_or_else(|| broken("the directory is packed in a way that is not known here"))?;
        let tiles = Pack::of(b[98]).ok_or_else(|| broken("the pieces are packed in a way that is not known here"))?;
        let head = Self {
            root: (u64_at(b, 8), u64_at(b, 16)),
            about: (u64_at(b, 24), u64_at(b, 32)),
            leaves: (u64_at(b, 40), u64_at(b, 48)),
            data: (u64_at(b, 56), u64_at(b, 64)),
            zoom: (b[100], b[101]),
            pack,
            tiles,
            kind: b[99],
            bounds: [
                degrees_at(b, 102),
                degrees_at(b, 106),
                degrees_at(b, 110),
                degrees_at(b, 114),
            ],
        };
        if head.zoom.0 > head.zoom.1 || head.zoom.1 > 30 || head.root.1 > 64 << 20 {
            return Err(broken("the head of the map file makes no sense"));
        }
        Ok(head)
    }

    /// `entries`: pieces that can be asked for, entries in the directories, different pieces.
    fn write(&self, entries: [u64; 3], ordered: bool) -> Vec<u8> {
        let mut b = b"PMTiles\x03".to_vec();
        for (a, n) in [self.root, self.about, self.leaves, self.data] {
            b.extend(a.to_le_bytes());
            b.extend(n.to_le_bytes());
        }
        for n in entries {
            b.extend(n.to_le_bytes());
        }
        b.extend([
            ordered as u8,
            self.pack.code(),
            self.tiles.code(),
            self.kind,
            self.zoom.0,
            self.zoom.1,
        ]);
        let d = |v: f64| ((v * 1e7).round() as i32).to_le_bytes();
        for v in self.bounds {
            b.extend(d(v));
        }
        let [w, s, e, n] = self.bounds;
        b.push(self.zoom.0.max(self.zoom.1.min(10)));
        b.extend(d((w + e) / 2.0));
        b.extend(d((s + n) / 2.0));
        b
    }
}

/// Unpacks, but never more than `most` bytes, so a small bad file cannot fill the memory.
pub fn unpack(raw: &[u8], pack: Pack, most: u64) -> Result<Vec<u8>> {
    let mut out = vec![];
    match pack {
        Pack::Plain => return Ok(raw.to_vec()),
        Pack::Gzip => flate2::read::MultiGzDecoder::new(raw)
            .take(most + 1)
            .read_to_end(&mut out)
            .map_err(|e| Error::Broken(e.to_string()))?,
        Pack::Zstd => zstd::stream::read::Decoder::new(raw)?
            .take(most + 1)
            .read_to_end(&mut out)
            .map_err(|e| Error::Broken(e.to_string()))?,
    };
    if out.len() as u64 > most {
        return Err(broken("what is packed here is too large"));
    }
    Ok(out)
}

pub fn gzip(plain: &[u8]) -> Vec<u8> {
    let mut e = flate2::write::GzEncoder::new(vec![], flate2::Compression::default());
    // Writing into memory cannot fail.
    let _ = e.write_all(plain);
    e.finish().unwrap_or_default()
}

/// Reads one directory.
pub fn directory(raw: &[u8], pack: Pack) -> Result<Vec<Entry>> {
    let plain = unpack(raw, pack, 256 << 20)?;
    let mut at = 0;
    let n = varint(&plain, &mut at)? as usize;
    // Each entry takes at least four bytes, so a wrong number is found before any memory is taken.
    if n > plain.len() / 4 {
        return Err(broken("the directory is too long"));
    }
    let mut out = vec![Entry::default(); n];
    let mut id = 0u64;
    for e in out.iter_mut() {
        id = id
            .checked_add(varint(&plain, &mut at)?)
            .ok_or_else(|| broken("a piece has no number"))?;
        e.id = id;
    }
    for e in out.iter_mut() {
        e.run = varint(&plain, &mut at)? as u32;
    }
    for e in out.iter_mut() {
        e.length = varint(&plain, &mut at)? as u32;
    }
    let mut end = None;
    for e in out.iter_mut() {
        e.offset = match (varint(&plain, &mut at)?, end) {
            (0, Some(end)) => end,
            (0, None) => return Err(broken("the first piece has no place")),
            (v, _) => v - 1,
        };
        let next = e.offset.checked_add(e.length as u64);
        end = Some(next.ok_or_else(|| broken("a piece lies past the end"))?);
    }
    Ok(out)
}

/// Writes one directory, not packed. The entries must be in the order of their numbers.
pub fn write_directory(entries: &[Entry]) -> Vec<u8> {
    let mut b = Vec::with_capacity(entries.len() * 6 + 8);
    put_varint(&mut b, entries.len() as u64);
    let mut last = 0;
    for e in entries {
        put_varint(&mut b, e.id - last);
        last = e.id;
    }
    for e in entries {
        put_varint(&mut b, e.run as u64);
    }
    for e in entries {
        put_varint(&mut b, e.length as u64);
    }
    let mut end = None;
    for e in entries {
        put_varint(&mut b, if end == Some(e.offset) { 0 } else { e.offset + 1 });
        end = Some(e.offset + e.length as u64);
    }
    b
}

pub fn varint(b: &[u8], at: &mut usize) -> Result<u64> {
    let (mut v, mut shift) = (0u64, 0);
    loop {
        let x = *b.get(*at).ok_or_else(|| broken("the data ends too early"))?;
        *at += 1;
        v |= ((x & 127) as u64) << shift;
        if x < 128 {
            return Ok(v);
        }
        shift += 7;
        if shift > 63 {
            return Err(broken("a number has no end"));
        }
    }
}

pub fn put_varint(b: &mut Vec<u8>, mut v: u64) {
    while v > 127 {
        b.push(v as u8 | 128);
        v >>= 7;
    }
    b.push(v as u8);
}

/// The first number of a zoom.
pub fn first(z: u8) -> u64 {
    ((1u64 << (2 * z as u32)) - 1) / 3
}

/// The number of a piece: all of zoom 0, then all of zoom 1 and so on, each along a Hilbert curve.
pub fn number(z: u8, x: u32, y: u32) -> u64 {
    let (mut x, mut y, mut d, mut s) = (x as i64, y as i64, 0u64, 1i64 << z >> 1);
    while s > 0 {
        let (rx, ry) = ((x & s > 0) as i64, (y & s > 0) as i64);
        d += (s * s) as u64 * ((3 * rx) ^ ry) as u64;
        if ry == 0 {
            if rx == 1 {
                x = s - 1 - (x & (s - 1));
                y = s - 1 - (y & (s - 1));
            }
            std::mem::swap(&mut x, &mut y);
        }
        s >>= 1;
    }
    first(z) + d
}

/// The piece with this number: zoom, x, y.
pub fn piece_of(id: u64) -> (u8, u32, u32) {
    let mut z = 0u8;
    while z < 31 && first(z + 1) <= id {
        z += 1;
    }
    let (mut t, mut x, mut y, mut s) = (id - first(z), 0u64, 0u64, 1u64);
    while s < 1 << z {
        let (rx, ry) = (1 & (t / 2), 1 & (t ^ (1 & (t / 2))));
        if ry == 0 {
            if rx == 1 {
                x = s - 1 - x;
                y = s - 1 - y;
            }
            std::mem::swap(&mut x, &mut y);
        }
        x += s * rx;
        y += s * ry;
        t /= 4;
        s *= 2;
    }
    (z, x as u32, y as u32)
}

/// The front of a new file: head, first directory, words about the map and the other directories. The pieces follow
/// straight after it.
pub fn front(entries: &[Entry], like: &Head, about: &str) -> Result<Vec<u8>> {
    let pack = |e: &[Entry]| gzip(&write_directory(e));
    let (mut root, mut leaves, mut size) = (pack(entries), vec![], 4096usize);
    while HEAD + root.len() as u64 > FRONT {
        leaves.clear();
        let mut top = vec![];
        for part in entries.chunks(size) {
            let l = pack(part);
            top.push(Entry {
                id: part[0].id,
                offset: leaves.len() as u64,
                length: l.len() as u32,
                run: 0,
            });
            leaves.extend(l);
        }
        root = pack(&top);
        size *= 2;
    }
    let about = gzip(about.as_bytes());
    let at_about = HEAD + root.len() as u64;
    let at_leaves = at_about + about.len() as u64;
    let mut different = std::collections::HashSet::new();
    let (mut asked, mut bytes) = (0, 0);
    for e in entries {
        asked += e.run as u64;
        different.insert(e.offset);
        bytes = bytes.max(e.offset + e.length as u64);
    }
    let head = Head {
        root: (HEAD, root.len() as u64),
        about: (at_about, about.len() as u64),
        leaves: (at_leaves, leaves.len() as u64),
        data: (at_leaves + leaves.len() as u64, bytes),
        pack: Pack::Gzip,
        ..like.clone()
    };
    let mut b = head.write([asked, entries.len() as u64, different.len() as u64], true);
    b.extend(root);
    b.extend(about);
    b.extend(leaves);
    Ok(b)
}

/// Makes a new map file from pieces, given in any order. Equal pieces are stored once. The pieces wait in a file beside
/// the new one, so the memory holds only their list.
pub struct Writer {
    to: std::path::PathBuf,
    body: std::io::BufWriter<std::fs::File>,
    like: Head,
    about: String,
    entries: Vec<Entry>,
    seen: HashMap<(u32, u32, u64), u64>,
    end: u64,
}

impl Writer {
    /// `about` is JSON, with at least `vector_layers` for a vector map. `tiles` says how the pieces come packed.
    pub fn new(to: &Path, zoom: (u8, u8), bounds: [f64; 4], kind: u8, tiles: Pack, about: &str) -> Result<Self> {
        let body = std::fs::File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(true)
            .open(beside(to, "body"))?;
        Ok(Self {
            to: to.into(),
            body: std::io::BufWriter::new(body),
            like: Head {
                root: (0, 0),
                about: (0, 0),
                leaves: (0, 0),
                data: (0, 0),
                zoom,
                pack: Pack::Gzip,
                tiles,
                kind,
                bounds,
            },
            about: about.into(),
            entries: vec![],
            seen: HashMap::new(),
            end: 0,
        })
    }

    pub fn put(&mut self, z: u8, x: u32, y: u32, piece: &[u8]) -> Result<()> {
        let mut crc = flate2::Crc::new();
        crc.update(piece);
        // Two sums of different kinds: the same for two different pieces is as good as impossible.
        let other = piece.iter().fold(0xcbf2_9ce4_8422_2325u64, |h, &b| {
            (h ^ b as u64).wrapping_mul(0x100_0000_01b3)
        });
        let key = (piece.len() as u32, crc.sum(), other);
        let offset = match self.seen.get(&key) {
            Some(&o) => o,
            None => {
                self.body.write_all(piece)?;
                let o = self.end;
                self.end += piece.len() as u64;
                self.seen.insert(key, o);
                o
            }
        };
        self.entries.push(Entry {
            id: number(z, x, y),
            offset,
            length: piece.len() as u32,
            run: 1,
        });
        Ok(())
    }

    /// Writes the file. It has its name only when it is whole.
    pub fn finish(mut self) -> Result<()> {
        self.body.flush()?;
        let mut body = self.body.into_inner().map_err(|e| Error::File(e.to_string()))?;
        self.entries.sort_by_key(|e| e.id);
        self.entries.dedup_by_key(|e| e.id);
        // Put the pieces in the order of their numbers, so that neighbours are read together.
        let mut order = HashMap::new();
        let (mut list, mut end): (Vec<Entry>, u64) = (vec![], 0);
        let mut copy = vec![];
        for e in &self.entries {
            let offset = *order.entry(e.offset).or_insert_with(|| {
                let at = end;
                end += e.length as u64;
                copy.push((e.offset, e.length));
                at
            });
            match list.last_mut() {
                Some(l) if l.offset == offset && l.id + l.run as u64 == e.id && l.length == e.length => l.run += 1,
                _ => list.push(Entry { offset, ..*e }),
            }
        }
        let part = beside(&self.to, "part");
        let mut out = std::io::BufWriter::new(std::fs::File::create(&part)?);
        out.write_all(&front(&list, &self.like, &self.about)?)?;
        let mut b = vec![];
        for (from, length) in copy {
            b.resize(length as usize, 0);
            body.seek(SeekFrom::Start(from))?;
            body.read_exact(&mut b)?;
            out.write_all(&b)?;
        }
        let out = out.into_inner().map_err(|e| Error::File(e.to_string()))?;
        out.sync_all()?;
        drop(body);
        std::fs::rename(&part, &self.to)?;
        std::fs::remove_file(beside(&self.to, "body"))?;
        Ok(())
    }
}

/// `map.pmtiles` and `part` give `map.pmtiles.part`.
pub(crate) fn beside(to: &Path, end: &str) -> std::path::PathBuf {
    let mut n = to.as_os_str().to_owned();
    n.push(".");
    n.push(end);
    n.into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pieces_have_the_numbers_of_the_standard() {
        let n = [(0, 0, 0), (1, 0, 0), (1, 0, 1), (1, 1, 1), (1, 1, 0), (2, 0, 0)];
        assert_eq!(n.map(|(z, x, y)| number(z, x, y)), [0, 1, 2, 3, 4, 5]);
        // From the PMTiles 3 text.
        assert_eq!(number(12, 3423, 1763), 19_078_479);
    }

    #[test]
    fn a_number_leads_back_to_its_piece() {
        let mut r = crate::testing::Dice(7);
        for _ in 0..20_000 {
            let z = r.below(20) as u8;
            let (x, y) = (r.below(1 << z) as u32, r.below(1 << z) as u32);
            assert_eq!(piece_of(number(z, x, y)), (z, x, y));
        }
    }

    #[test]
    fn a_directory_there_and_back() {
        let mut r = crate::testing::Dice(3);
        for round in 0..200 {
            let (mut id, mut end) = (0, 0);
            let list: Vec<Entry> = (0..r.below(300))
                .map(|_| {
                    id += 1 + r.below(9);
                    let e = Entry {
                        id,
                        offset: if r.below(4) == 0 { r.below(1 << 36) } else { end },
                        length: 1 + r.below(90_000) as u32,
                        run: r.below(4) as u32,
                    };
                    end = e.offset + e.length as u64;
                    e
                })
                .collect();
            let plain = write_directory(&list);
            assert_eq!(directory(&plain, Pack::Plain).unwrap(), list, "{round}");
            assert_eq!(directory(&gzip(&plain), Pack::Gzip).unwrap(), list);
        }
    }

    #[test]
    fn a_broken_directory_is_an_error() {
        assert!(directory(&[255; 40], Pack::Plain).is_err());
        assert!(directory(&[200, 200, 200, 1, 0], Pack::Plain).is_err());
        assert!(directory(b"nothing packed", Pack::Gzip).is_err());
        assert!(directory(&[1, 0, 1, 5, 0], Pack::Plain).is_err());
    }
}
