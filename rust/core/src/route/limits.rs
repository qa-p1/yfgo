//! What neither the route files nor the pieces of the map have: the arrows on lanes, the towns on signs, and how high, wide,
//! long and heavy a vehicle may be. `rust/world` takes them from the planet file of OpenStreetMap into a small file, by squares
//! of a quarter of a degree (the same as for places), and a region keeps the squares that it touches.
//!
//! A region file is `YFLR`, version, and then for each square its number, its length and a zstd frame. `limits.list` of the
//! world is `YFLL`, version, how many squares, and for each its distance from the one before and its length.
use super::cost::{Sign, SignKind, Signs};
use super::finish::{Names, StreetFacts};
use super::map::FromMap;
use crate::area::format::{broken, put_varint, varint};
use crate::pack::cells::cell_of;
use crate::{Bounds, Point, Result};
use std::collections::HashMap;
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

const REGION: &[u8] = b"YFLR";
const LIST: &[u8] = b"YFLL";
const VERSION: u64 = 1;
const NEAR: f64 = 12.0;
const TURNED: f64 = 20.0;
/// Squares that stay in memory.
const KEEP: usize = 24;
/// No square is larger than this when unpacked.
const MOST: u64 = 64 << 20;

/// A street with a sign, or a single point such as a bar over the road. 0 and an empty text are "nobody wrote it".
#[derive(Clone, Debug, PartialEq, Default)]
pub struct Limited {
    pub line: Vec<Point>,
    /// Along the line and against it, as `turn:lanes` has them.
    pub lanes: (String, String),
    pub toward: (String, String),
    /// Metres, and tonnes.
    pub height: f32,
    pub width: f32,
    pub length: f32,
    pub weight: f32,
}

impl Limited {
    /// From the tags of a way or a point. `None` when it has nothing of this. Such a thing has no line yet.
    pub fn from_tags(tags: &[(&str, &str)]) -> Option<Self> {
        let get = |k: &str| tags.iter().find(|t| t.0 == k).map(|t| t.1.trim());
        let first = |l: &[&str]| l.iter().find_map(|k| get(k)).unwrap_or("").to_owned();
        let one = matches!(get("oneway"), Some("yes" | "1" | "true")) || get("junction") == Some("roundabout");
        // On a one way street the plain tag is meant along it. On another nobody can tell which side it is.
        let both = |plain: &str| {
            let (f, b) = (format!("{plain}:forward"), format!("{plain}:backward"));
            let ahead = if one { first(&[&f, plain]) } else { first(&[&f]) };
            (ahead, first(&[&b]))
        };
        let least = |l: &[&str], read: fn(&str) -> Option<f32>| {
            l.iter()
                .filter_map(|k| get(k).and_then(read))
                .fold(0.0, |a: f32, b| if a == 0.0 { b } else { a.min(b) })
        };
        let v = Self {
            line: vec![],
            lanes: both("turn:lanes"),
            toward: both("destination"),
            height: least(&["maxheight", "maxheight:physical", "maxheight:signed"], metres_of),
            width: least(&["maxwidth", "maxwidth:physical"], metres_of),
            length: least(&["maxlength"], metres_of),
            weight: least(&["maxweight", "maxweightrating", "maxweight:signed"], tonnes_of),
        };
        let empty = v == Self::default();
        (!empty).then_some(v)
    }

    pub fn write(&self, b: &mut Vec<u8>) {
        let texts = [&self.lanes.0, &self.lanes.1, &self.toward.0, &self.toward.1];
        let sizes = [self.height, self.width, self.length, self.weight];
        let mut has = 0u64;
        for (i, t) in texts.iter().enumerate() {
            has |= u64::from(!t.is_empty()) << i;
        }
        for (i, s) in sizes.iter().enumerate() {
            has |= u64::from(*s > 0.0) << (i + 4);
        }
        put_varint(b, has);
        for t in texts.iter().filter(|t| !t.is_empty()) {
            let t = short(t);
            put_varint(b, t.len() as u64);
            b.extend(t.as_bytes());
        }
        for s in sizes.iter().filter(|s| **s > 0.0) {
            put_varint(b, (s * 100.0).round() as u64);
        }
        put_varint(b, self.line.len() as u64);
        let (mut x, mut y) = (0i64, 0i64);
        for p in &self.line {
            let q = ((p.0 * 1e6).round() as i64, (p.1 * 1e6).round() as i64);
            for d in [q.0 - x, q.1 - y] {
                put_varint(b, ((d << 1) ^ (d >> 63)) as u64);
            }
            (x, y) = q;
        }
    }

    pub fn read(b: &[u8], at: &mut usize) -> Result<Self> {
        let has = varint(b, at)?;
        let mut text = |i: u64| -> Result<String> {
            if has >> i & 1 == 0 {
                return Ok(String::new());
            }
            let n = varint(b, at)? as usize;
            let t = b
                .get(*at..at.saturating_add(n))
                .ok_or_else(|| broken("a sign ends too early"))?;
            *at += n;
            Ok(String::from_utf8_lossy(t).into_owned())
        };
        let texts = [text(0)?, text(1)?, text(2)?, text(3)?];
        let mut size = |i: u64| -> Result<f32> {
            Ok(if has >> i & 1 == 0 {
                0.0
            } else {
                varint(b, at)? as f32 / 100.0
            })
        };
        let sizes = [size(4)?, size(5)?, size(6)?, size(7)?];
        let n = varint(b, at)? as usize;
        if n > b.len() {
            return Err(broken("a line with too many points"));
        }
        let (mut x, mut y) = (0i64, 0i64);
        let mut line = Vec::with_capacity(n);
        for _ in 0..n {
            let mut d = || -> Result<i64> {
                let v = varint(b, at)?;
                Ok((v >> 1) as i64 ^ -((v & 1) as i64))
            };
            x = x.wrapping_add(d()?);
            y = y.wrapping_add(d()?);
            line.push((x as f64 / 1e6, y as f64 / 1e6));
        }
        let [a, c, d, e] = texts;
        Ok(Self {
            line,
            lanes: (a, c),
            toward: (d, e),
            height: sizes[0],
            width: sizes[1],
            length: sizes[2],
            weight: sizes[3],
        })
    }

    /// The squares that it lies in.
    pub fn cells(&self) -> Vec<u32> {
        let mut l: Vec<u32> = self.line.iter().map(|&p| cell_of(p)).collect();
        l.sort_unstable();
        l.dedup();
        l
    }

    fn signs(&self, at: Point) -> impl Iterator<Item = Sign> {
        [
            (self.height, SignKind::MaxHeight(self.height)),
            (self.width, SignKind::MaxWidth(self.width)),
            (self.length, SignKind::MaxLength(self.length)),
            (self.weight, SignKind::MaxWeight(self.weight)),
        ]
        .into_iter()
        .filter(|s| s.0 > 0.0)
        .map(move |s| Sign { at, kind: s.1 })
    }
}

/// Nobody reads more than this on a sign.
fn short(t: &str) -> &str {
    let mut n = t.len().min(200);
    while !t.is_char_boundary(n) {
        n -= 1;
    }
    &t[..n]
}

/// `3.8`, `3.8 m`, `12'6"`, `12 ft`. Words such as `default` or `none` say nothing.
fn metres_of(t: &str) -> Option<f32> {
    let t = t.split(';').next()?.trim();
    let v = if let Some((feet, rest)) = t.split_once('\'') {
        let inches = rest.trim().trim_end_matches(['"', '\'']).trim();
        let inches: f32 = if inches.is_empty() { 0.0 } else { inches.parse().ok()? };
        feet.trim().parse::<f32>().ok()? * 0.3048 + inches * 0.0254
    } else if let Some(f) = t.strip_suffix("ft") {
        f.trim().parse::<f32>().ok()? * 0.3048
    } else {
        t.trim_end_matches('m').trim().replace(',', ".").parse().ok()?
    };
    (0.5..100.0).contains(&v).then_some(v)
}

/// `7.5`, `7.5 t`, `5 st`, `16000 lbs`, `800 kg`.
fn tonnes_of(t: &str) -> Option<f32> {
    let t = t.split(';').next()?.trim();
    let end = t.find(|c: char| c.is_ascii_alphabetic()).unwrap_or(t.len());
    let v: f32 = t[..end].trim().replace(',', ".").parse().ok()?;
    let v = match t[end..].trim() {
        "" | "t" => v,
        "st" => v * 0.907,
        "lbs" | "lb" => v * 0.000_453_6,
        "kg" => v / 1000.0,
        _ => return None,
    };
    (0.1..500.0).contains(&v).then_some(v)
}

/// The things of one square as the world file has them.
pub fn pack(l: &[Limited]) -> Result<Vec<u8>> {
    let mut b = vec![];
    l.iter().for_each(|v| v.write(&mut b));
    Ok(zstd::encode_all(b.as_slice(), 19)?)
}

fn unpack(b: &[u8]) -> Result<Vec<Limited>> {
    use std::io::Read;
    let mut plain = vec![];
    zstd::Decoder::new(b)?.take(MOST).read_to_end(&mut plain)?;
    let (mut at, mut out) = (0, vec![]);
    while at < plain.len() {
        out.push(Limited::read(&plain, &mut at)?);
    }
    Ok(out)
}

/// `limits.list`: the squares in order, with the lengths of their frames, which lie one after the other in the world file.
pub fn write_list(cells: &[(u32, u64)]) -> Vec<u8> {
    let mut b = LIST.to_vec();
    put_varint(&mut b, VERSION);
    put_varint(&mut b, cells.len() as u64);
    let mut last = 0;
    for &(c, size) in cells {
        put_varint(&mut b, (c - last) as u64);
        put_varint(&mut b, size);
        last = c;
    }
    b
}

/// Where each square is in the world file.
pub fn read_list(b: &[u8]) -> Result<Vec<(u32, Range<u64>)>> {
    if b.get(..4) != Some(LIST) {
        return Err(broken("this is no list of limits"));
    }
    let mut at = 4;
    if varint(b, &mut at)? != VERSION {
        return Err(broken("the list of limits is of a newer kind"));
    }
    let n = varint(b, &mut at)? as usize;
    if n > b.len() {
        return Err(broken("too many squares"));
    }
    let (mut cell, mut from) = (0u64, 0u64);
    let mut out = Vec::with_capacity(n);
    for _ in 0..n {
        cell += varint(b, &mut at)?;
        let size = varint(b, &mut at)?;
        let end = from.checked_add(size).ok_or_else(|| broken("a wrong size"))?;
        out.push((u32::try_from(cell).map_err(|_| broken("a wrong square"))?, from..end));
        from = end;
    }
    Ok(out)
}

/// Writes the file of a region from squares as they came from the world file.
pub fn write_region(cells: &[(u32, Vec<u8>)], to: &Path) -> Result<()> {
    let mut b = REGION.to_vec();
    put_varint(&mut b, VERSION);
    for (c, frame) in cells {
        put_varint(&mut b, *c as u64);
        put_varint(&mut b, frame.len() as u64);
        b.extend(frame);
    }
    let part = to.with_extension("new");
    std::fs::write(&part, b)?;
    std::fs::rename(part, to)?;
    Ok(())
}

struct Cell {
    list: Vec<Limited>,
    /// Which of them lie in each small square of about 250 m.
    grid: HashMap<(i32, i32), Vec<u32>>,
}

const SMALL: f64 = 0.0025;

fn small(p: Point) -> (i32, i32) {
    ((p.0 / SMALL).floor() as i32, (p.1 / SMALL).floor() as i32)
}

impl Cell {
    fn new(list: Vec<Limited>) -> Self {
        let mut grid: HashMap<(i32, i32), Vec<u32>> = HashMap::new();
        for (i, v) in list.iter().enumerate() {
            let mut put = |s: (i32, i32)| {
                let l = grid.entry(s).or_default();
                if l.last() != Some(&(i as u32)) {
                    l.push(i as u32);
                }
            };
            if let [p] = v.line[..] {
                put(small(p));
            }
            for w in v.line.windows(2) {
                let (a, b) = (small(w[0]), small(w[1]));
                // Lines are short between two points. One over half the world is damaged.
                if (a.0 - b.0).abs() > 400 || (a.1 - b.1).abs() > 400 {
                    continue;
                }
                for x in a.0.min(b.0)..=a.0.max(b.0) {
                    for y in a.1.min(b.1)..=a.1.max(b.1) {
                        put((x, y));
                    }
                }
            }
        }
        Self { list, grid }
    }
}

type Kept = HashMap<u32, (u64, Arc<Cell>)>;

/// The limits of all saved regions.
pub struct Limits {
    files: Vec<Vec<u8>>,
    /// Square, which file, and where in it. The first file that has a square wins.
    at: HashMap<u32, (usize, Range<usize>)>,
    kept: Mutex<(u64, Kept)>,
}

impl Limits {
    /// A file that cannot be read is left out.
    pub fn open(files: &[PathBuf]) -> Self {
        Self::read(files.iter().filter_map(|f| std::fs::read(f).ok()).collect())
    }

    pub fn read(files: Vec<Vec<u8>>) -> Self {
        let mut at = HashMap::new();
        for (i, b) in files.iter().enumerate() {
            let mut p = 4;
            if b.get(..4) != Some(REGION) || varint(b, &mut p).ok() != Some(VERSION) {
                continue;
            }
            while p < b.len() {
                let (Ok(c), Ok(n)) = (varint(b, &mut p), varint(b, &mut p)) else {
                    break;
                };
                let end = p.saturating_add(n as usize);
                if end > b.len() {
                    break;
                }
                at.entry(c as u32).or_insert((i, p..end));
                p = end;
            }
        }
        Self {
            files,
            at,
            kept: Mutex::default(),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.at.is_empty()
    }

    fn cell(&self, c: u32) -> Option<Arc<Cell>> {
        let (file, range) = self.at.get(&c)?;
        let mut k = self.kept.lock().unwrap_or_else(|e| e.into_inner());
        k.0 += 1;
        let now = k.0;
        if let Some(x) = k.1.get_mut(&c) {
            x.0 = now;
            return Some(x.1.clone());
        }
        let list = unpack(&self.files[*file][range.clone()]).unwrap_or_default();
        let cell = Arc::new(Cell::new(list));
        if k.1.len() >= KEEP {
            if let Some(old) = k.1.iter().min_by_key(|x| x.1 .0).map(|x| *x.0) {
                k.1.remove(&old);
            }
        }
        k.1.insert(c, (now, cell.clone()));
        Some(cell)
    }

    /// Calls `on` for each thing that may be near a point, with the metres to it.
    fn near(&self, p: Point, on: &mut dyn FnMut(&Limited)) {
        let Some(c) = self.cell(cell_of(p)) else { return };
        let (x, y) = small(p);
        // A small square is 250 m wide, so the ones beside it matter only at its edge.
        let edge = 15.0 / 111_000.0;
        let dx = edge / p.1.to_radians().cos().max(0.05);
        let mut seen: Vec<(i32, i32)> = vec![(x, y)];
        for q in [(p.0 - dx, p.1), (p.0 + dx, p.1), (p.0, p.1 - edge), (p.0, p.1 + edge)] {
            let s = small(q);
            if !seen.contains(&s) {
                seen.push(s);
            }
        }
        let mut done: Vec<u32> = vec![];
        for s in seen {
            for &i in c.grid.get(&s).into_iter().flatten() {
                if !done.contains(&i) {
                    done.push(i);
                    on(&c.list[i as usize]);
                }
            }
        }
    }

    /// The street with a sign that a piece of a way lies on, and whether it goes along it.
    fn on(&self, a: Point, b: Point, keep: &dyn Fn(&Limited) -> bool) -> Option<(Limited, bool)> {
        let middle = (a.0 + crate::lon(b.0 - a.0) / 2.0, (a.1 + b.1) / 2.0);
        let way = crate::bearing(a, b);
        let box_ = Bounds::around(middle, NEAR * 2.0);
        let mut best: Option<(f64, Limited, bool)> = None;
        self.near(middle, &mut |v| {
            if !keep(v) {
                return;
            }
            for w in v.line.windows(2) {
                if w[0].0.max(w[1].0) < box_.west
                    || w[0].0.min(w[1].0) > box_.east
                    || w[0].1.max(w[1].1) < box_.south
                    || w[0].1.min(w[1].1) > box_.north
                {
                    continue;
                }
                let Some((off, ..)) = crate::nearest_on(w, middle) else {
                    continue;
                };
                let d = ((way - crate::bearing(w[0], w[1])).abs() + 180.0) % 360.0 - 180.0;
                let turned = d.abs().min(180.0 - d.abs());
                let score = off + turned / 10.0;
                if off <= NEAR && turned <= TURNED && best.as_ref().is_none_or(|b| score < b.0) {
                    best = Some((score, v.clone(), d.abs() < 90.0));
                }
            }
        });
        best.map(|b| (b.1, b.2))
    }
}

/// The map and the limits together, as one who knows names and signs.
pub struct Known {
    pub map: Arc<FromMap>,
    pub limits: Limits,
}

impl Names for Known {
    fn street(&self, a: Point, b: Point) -> Option<StreetFacts> {
        let mut f = self.map.street(a, b);
        let told = |v: &Limited| {
            !(v.lanes.0.is_empty() && v.lanes.1.is_empty() && v.toward.0.is_empty() && v.toward.1.is_empty())
        };
        if let Some((v, along)) = self.limits.on(a, b, &told) {
            let f = f.get_or_insert_with(Default::default);
            (f.lanes, f.toward) = if along {
                (v.lanes.0, v.toward.0)
            } else {
                (v.lanes.1, v.toward.1)
            };
            // A sign has several towns, "Agra;Mathura". Two are enough.
            f.toward = f
                .toward
                .split(';')
                .map(str::trim)
                .take(2)
                .collect::<Vec<_>>()
                .join(", ");
        }
        f
    }
}

impl Signs for Known {
    fn along(&self, line: &[Point]) -> Vec<Sign> {
        let mut l = self.map.along(line);
        l.extend(self.tight(line));
        l
    }

    fn tight(&self, line: &[Point]) -> Vec<Sign> {
        let mut out: Vec<Sign> = vec![];
        let mut put = |s: Sign| {
            if !out.iter().any(|o| o.kind == s.kind) {
                out.push(s);
            }
        };
        let limits = |v: &Limited| v.height + v.width + v.length + v.weight > 0.0;
        for w in line.windows(2) {
            if let Some((v, _)) = self.limits.on(w[0], w[1], &limits) {
                let middle = ((w[0].0 + w[1].0) / 2.0, (w[0].1 + w[1].1) / 2.0);
                v.signs(middle).for_each(&mut put);
            }
        }
        // Bars and gates are points on the street.
        for &p in line {
            self.limits.near(p, &mut |v| {
                if let [at] = v.line[..] {
                    if crate::nearest_on(line, at).is_some_and(|n| n.0 < 4.0) {
                        v.signs(at).for_each(&mut put);
                    }
                }
            });
        }
        out
    }

    fn limits(&self) -> bool {
        !self.limits.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bridge() -> Limited {
        Limited {
            line: vec![(77.2, 28.6), (77.202, 28.6), (77.203, 28.6005)],
            height: 3.8,
            ..Default::default()
        }
    }

    fn known(l: &[Limited]) -> Known {
        let cell = l[0].cells()[0];
        let mut b = REGION.to_vec();
        put_varint(&mut b, VERSION);
        let f = pack(l).unwrap();
        put_varint(&mut b, cell as u64);
        put_varint(&mut b, f.len() as u64);
        b.extend(f);
        let f = PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/files/cp.pmtiles"));
        Known {
            map: Arc::new(FromMap::new(crate::Tiles::open(&[f]).unwrap(), "en")),
            limits: Limits::read(vec![b]),
        }
    }

    #[test]
    fn tags_are_read() {
        let t = |l: &[(&str, &str)]| Limited::from_tags(l);
        assert_eq!(t(&[("highway", "primary"), ("name", "x")]), None);
        assert_eq!(t(&[("maxheight", "default")]), None);
        assert!((t(&[("maxheight", "12'6\"")]).unwrap().height - 3.81).abs() < 0.001);
        assert_eq!(
            t(&[("maxheight", "3.8 m"), ("maxheight:physical", "4")])
                .unwrap()
                .height,
            3.8
        );
        assert_eq!(t(&[("maxweight", "7.5 t")]).unwrap().weight, 7.5);
        assert!((t(&[("maxweight", "16000 lbs")]).unwrap().weight - 7.26).abs() < 0.01);
        let one = t(&[
            ("turn:lanes", "left|through"),
            ("oneway", "yes"),
            ("destination", "Agra"),
        ])
        .unwrap();
        assert_eq!((one.lanes.0.as_str(), one.toward.0.as_str()), ("left|through", "Agra"));
        // On a street with two directions the plain tag says nothing sure.
        assert_eq!(t(&[("turn:lanes", "left|through")]), None);
        let two = t(&[("turn:lanes:backward", "right")]).unwrap();
        assert_eq!((two.lanes.0.as_str(), two.lanes.1.as_str()), ("", "right"));
    }

    #[test]
    fn there_and_back() {
        let l = [
            bridge(),
            Limited {
                line: vec![(-179.9, -45.5)],
                lanes: ("left|".into(), "through;right".into()),
                toward: ("Übersee".into(), String::new()),
                weight: 12.5,
                ..Default::default()
            },
        ];
        assert_eq!(unpack(&pack(&l).unwrap()).unwrap(), l);
        let cells = [(3, 100), (9, 50), (4_000_000, 7)];
        let r = read_list(&write_list(&cells)).unwrap();
        assert_eq!(r, [(3, 0..100), (9, 100..150), (4_000_000, 150..157)]);
        assert!(read_list(b"YFLLxyz").is_err() && read_list(b"").is_err());
    }

    #[test]
    fn a_low_bridge_is_found_on_its_street_only() {
        let k = known(&[bridge()]);
        assert!(k.limits());
        let on = k.tight(&[(77.2005, 28.60002), (77.2015, 28.60002)]);
        assert!(matches!(on[..], [Sign { kind: SignKind::MaxHeight(h), .. }] if h == 3.8));
        // The street that crosses it, and the one beside it.
        assert!(k.tight(&[(77.201, 28.599), (77.201, 28.601)]).is_empty());
        assert!(k.tight(&[(77.2005, 28.6004), (77.2015, 28.6004)]).is_empty());
    }

    #[test]
    fn lanes_belong_to_a_direction() {
        let v = Limited {
            lanes: ("left|through".into(), "right".into()),
            toward: ("Agra;Mathura;Gwalior".into(), String::new()),
            ..bridge()
        };
        let k = known(&[v]);
        let f = k.street((77.2005, 28.6), (77.2015, 28.6)).unwrap();
        assert_eq!((f.lanes.as_str(), f.toward.as_str()), ("left|through", "Agra, Mathura"));
        let b = k.street((77.2015, 28.6), (77.2005, 28.6)).unwrap();
        assert_eq!((b.lanes.as_str(), b.toward.as_str()), ("right", ""));
    }

    #[test]
    fn a_damaged_file_is_left_out() {
        for b in [&b""[..], b"YFLR", b"YFLR\x01\x05\xff", b"nothing"] {
            assert!(Limits::read(vec![b.to_vec()]).is_empty());
        }
    }
}
