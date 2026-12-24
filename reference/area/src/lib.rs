//! Any shape, any size: which pieces of a PMTiles file (version 3) lie inside a shape, how many bytes they are, and
//! which byte ranges to ask for. The whole planet is one file; nothing but the wanted pieces is ever loaded.
use std::io::{Error, ErrorKind, Read, Result};
use std::ops::Range;

/// Reads bytes from a file on this device or, with `Range:` requests, from a server.
pub trait Source {
    fn read(&mut self, from: u64, len: u64) -> Result<Vec<u8>>;
}

impl Source for std::fs::File {
    fn read(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
        use std::io::{Seek, SeekFrom};
        self.seek(SeekFrom::Start(from))?;
        let mut b = vec![0; len as usize];
        self.read_exact(&mut b)?;
        Ok(b)
    }
}

/// A closed line of (longitude, latitude). The last point need not repeat the first.
pub type Shape = Vec<(f64, f64)>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Entry {
    pub id: u64,
    pub offset: u64,
    pub length: u32,
    /// How many pieces in a row are this same one. 0 points to another directory.
    pub run: u32,
}

#[derive(Clone, Debug)]
pub struct Head {
    pub root: (u64, u64),
    pub leaves: u64,
    pub data: u64,
    pub zoom: (u8, u8),
    zipped: bool,
}

/// What lies inside a shape.
#[derive(Debug, Default)]
pub struct Pieces {
    pub entries: Vec<Entry>,
    pub bytes: u64,
    /// What was read to find out.
    pub asked: u64,
}

fn broken(why: &str) -> Error {
    Error::new(ErrorKind::InvalidData, why)
}

pub fn head(s: &mut dyn Source) -> Result<Head> {
    let b = s.read(0, 127)?;
    if b.len() < 127 || &b[..7] != b"PMTiles" || b[7] != 3 {
        return Err(broken("this is not a PMTiles 3 file"));
    }
    let n = |i: usize| (0..8).fold(0u64, |v, k| v | (b[8 + i * 8 + k] as u64) << (8 * k));
    if b[97] > 2 {
        return Err(broken(
            "the directory is packed in a way that is not known here",
        ));
    }
    Ok(Head {
        root: (n(0), n(1)),
        leaves: n(4),
        data: n(6),
        zoom: (b[100], b[101]),
        zipped: b[97] == 2,
    })
}

/// Reads one directory.
pub fn directory(raw: &[u8], zipped: bool) -> Result<Vec<Entry>> {
    let mut plain = Vec::new();
    if zipped {
        flate2::read::GzDecoder::new(raw).read_to_end(&mut plain)?;
    } else {
        plain.extend_from_slice(raw);
    }
    let mut at = 0;
    let mut next = || -> Result<u64> {
        let (mut v, mut shift) = (0u64, 0);
        loop {
            let b = *plain
                .get(at)
                .ok_or_else(|| broken("a directory ends too early"))?;
            at += 1;
            v |= ((b & 127) as u64) << shift;
            if b < 128 {
                return Ok(v);
            }
            shift += 7;
            if shift > 63 {
                return Err(broken("a number has no end"));
            }
        }
    };
    let n = next()? as usize;
    if n > 10_000_000 {
        return Err(broken("the directory is too long"));
    }
    let mut out = vec![
        Entry {
            id: 0,
            offset: 0,
            length: 0,
            run: 0
        };
        n
    ];
    let mut id = 0;
    for e in out.iter_mut() {
        id += next()?;
        e.id = id;
    }
    for e in out.iter_mut() {
        e.run = next()? as u32;
    }
    for e in out.iter_mut() {
        e.length = next()? as u32;
    }
    for i in 0..n {
        let v = next()?;
        out[i].offset = match v {
            0 if i > 0 => out[i - 1].offset + out[i - 1].length as u64,
            0 => return Err(broken("the first piece has no place")),
            v => v - 1,
        };
    }
    Ok(out)
}

/// The number of a piece: all of zoom 0, then all of zoom 1 and so on, each along a Hilbert curve.
pub fn number(z: u8, x: u32, y: u32) -> u64 {
    let before = ((1u64 << (2 * z as u32)) - 1) / 3;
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
    before + d
}

fn world(p: (f64, f64)) -> (f64, f64) {
    let la = p.1.clamp(-85.051, 85.051).to_radians();
    (
        (p.0 + 180.0) / 360.0,
        (1.0 - la.tan().asinh() / std::f64::consts::PI) / 2.0,
    )
}

/// The numbers of all pieces that touch a shape, as sorted ranges. A square that lies fully inside is one range for
/// every deeper zoom, so a whole country takes only some thousand steps.
pub fn cover(shape: &Shape, zoom: (u8, u8)) -> Vec<Range<u64>> {
    let line: Vec<(f64, f64)> = shape.iter().map(|&p| world(p)).collect();
    let mut out = vec![];
    if line.len() > 2 {
        walk(&line, 0, 0, 0, zoom, &mut out);
    }
    out.sort_by_key(|r: &Range<u64>| r.start);
    let mut joined: Vec<Range<u64>> = vec![];
    for r in out {
        match joined.last_mut() {
            Some(l) if l.end >= r.start => l.end = l.end.max(r.end),
            _ => joined.push(r),
        }
    }
    joined
}

fn walk(line: &[(f64, f64)], z: u8, x: u32, y: u32, zoom: (u8, u8), out: &mut Vec<Range<u64>>) {
    let w = 1.0 / (1u64 << z) as f64;
    let (l, t) = (x as f64 * w, y as f64 * w);
    let inside = |p: (f64, f64)| {
        let (mut c, mut j) = (false, line.len() - 1);
        for i in 0..line.len() {
            let (a, b) = (line[i], line[j]);
            if (a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 {
                c = !c
            }
            j = i;
        }
        c
    };
    // Does any part of the line go through the square?
    let crosses = (0..line.len()).any(|i| {
        let (a, b) = (line[i], line[(i + 1) % line.len()]);
        let (mut t0, mut t1) = (0.0f64, 1.0f64);
        for (p, q) in [
            (a.0 - b.0, a.0 - l),
            (b.0 - a.0, l + w - a.0),
            (a.1 - b.1, a.1 - t),
            (b.1 - a.1, t + w - a.1),
        ] {
            if p == 0.0 {
                if q < 0.0 {
                    return false;
                }
            } else if p < 0.0 {
                t0 = t0.max(q / p)
            } else {
                t1 = t1.min(q / p)
            }
        }
        t0 <= t1
    });
    if !crosses {
        if inside((l + w / 2.0, t + w / 2.0)) {
            for deep in z.max(zoom.0)..=zoom.1 {
                let many = 1u64 << (2 * (deep - z) as u32);
                let first = number(deep, x << (deep - z), y << (deep - z));
                let base = ((1u64 << (2 * deep as u32)) - 1) / 3;
                let start = base + (first - base) / many * many;
                out.push(start..start + many);
            }
        }
        return;
    }
    if z >= zoom.0 {
        let n = number(z, x, y);
        out.push(n..n + 1);
    }
    if z < zoom.1 {
        for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            walk(line, z + 1, 2 * x + i, 2 * y + j, zoom, out);
        }
    }
}

/// Finds the pieces inside a shape. Reads only directories, no map.
pub fn pieces(s: &mut dyn Source, shape: &Shape, deepest: u8) -> Result<Pieces> {
    let h = head(s)?;
    let want = cover(shape, (h.zoom.0, h.zoom.1.min(deepest)));
    let mut p = Pieces {
        asked: 127 + h.root.1,
        ..Default::default()
    };
    let root = directory(&s.read(h.root.0, h.root.1)?, h.zipped)?;
    collect(s, &h, &root, u64::MAX, &want, &mut p, 0)?;
    let mut seen = std::collections::HashSet::new();
    p.bytes = p
        .entries
        .iter()
        .filter(|e| seen.insert(e.offset))
        .map(|e| e.length as u64)
        .sum();
    Ok(p)
}

fn touches(want: &[Range<u64>], r: Range<u64>) -> bool {
    let i = want.partition_point(|w| w.end <= r.start);
    want.get(i).is_some_and(|w| w.start < r.end)
}

fn collect(
    s: &mut dyn Source,
    h: &Head,
    dir: &[Entry],
    end: u64,
    want: &[Range<u64>],
    p: &mut Pieces,
    depth: u8,
) -> Result<()> {
    if depth > 4 {
        return Err(broken("the directories go in a circle"));
    }
    let mut leaves = vec![];
    for (i, e) in dir.iter().enumerate() {
        if e.run > 0 {
            if touches(want, e.id..e.id + e.run as u64) {
                p.entries.push(*e)
            }
        } else if touches(want, e.id..dir.get(i + 1).map(|n| n.id).unwrap_or(end)) {
            leaves.push((*e, dir.get(i + 1).map(|n| n.id).unwrap_or(end)));
        }
    }
    // Directories that lie beside each other are asked for in one go.
    let mut i = 0;
    while i < leaves.len() {
        let mut j = i;
        let (from, mut to) = (
            leaves[i].0.offset,
            leaves[i].0.offset + leaves[i].0.length as u64,
        );
        while j + 1 < leaves.len()
            && leaves[j + 1].0.offset >= from
            && leaves[j + 1].0.offset <= to + 65_536
            && to - from < 4_000_000
        {
            j += 1;
            to = to.max(leaves[j].0.offset + leaves[j].0.length as u64);
        }
        let raw = s.read(h.leaves + from, to - from)?;
        p.asked += to - from;
        for (e, next) in &leaves[i..=j] {
            let a = (e.offset - from) as usize;
            let part = raw
                .get(a..a + e.length as usize)
                .ok_or_else(|| broken("a directory is not whole"))?;
            collect(s, h, &directory(part, h.zipped)?, *next, want, p, depth + 1)?;
        }
        i = j + 1;
    }
    Ok(())
}

/// The byte ranges to ask for, joined where less than `gap` bytes lie between them, none longer than `most`.
pub fn ranges(entries: &[Entry], data: u64, gap: u64, most: u64) -> Vec<Range<u64>> {
    let mut l: Vec<Range<u64>> = entries
        .iter()
        .map(|e| data + e.offset..data + e.offset + e.length as u64)
        .collect();
    l.sort_by_key(|r| r.start);
    let mut out: Vec<Range<u64>> = vec![];
    for r in l {
        match out.last_mut() {
            Some(o) if r.start <= o.end + gap && r.end.max(o.end) - o.start <= most => {
                o.end = o.end.max(r.end)
            }
            Some(o) if r.end <= o.end => {}
            _ => out.push(r),
        }
    }
    out
}
