//! One route file: 5 by 5 degrees of the world, cut into small cells that are read one at a time.
//! The format is BRouter's (MIT, see BROUTER-LICENSE). What is read here can also be written, for regions and for tests.
use super::bits::{Bits, Pen};
use super::tags::{stored, value, Tags, Words};
use crate::{Error, Result};
use memmap2::Mmap;
use std::collections::HashMap;
use std::fs::File;
use std::ops::Range;
use std::path::Path;

/// Millionths of a degree around the whole world.
pub const ROUND: i32 = 360_000_000;

/// A point as the files keep it: millionths of a degree, counted from 180 west and 90 south.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, PartialOrd, Ord, Default)]
pub struct Spot {
    pub x: i32,
    pub y: i32,
}

impl Spot {
    pub fn new(lon: f64, lat: f64) -> Self {
        Self {
            x: ((lon + 180.0) * 1e6).round() as i32,
            y: ((lat + 90.0) * 1e6).round() as i32,
        }
        .tidy()
    }
    pub fn of(p: crate::Point) -> Self {
        Self::new(p.0, p.1)
    }
    pub fn point(self) -> crate::Point {
        (self.lon(), self.lat())
    }
    pub fn lon(self) -> f64 {
        self.x as f64 / 1e6 - 180.0
    }
    pub fn lat(self) -> f64 {
        self.y as f64 / 1e6 - 90.0
    }
    /// 180 east and 180 west are the same place.
    pub fn tidy(self) -> Self {
        Self {
            x: self.x.rem_euclid(ROUND),
            y: self.y.clamp(0, ROUND / 2),
        }
    }
    /// How far east `o` is, the short way around.
    pub fn east_to(self, o: Spot) -> i32 {
        let d = o.x - self.x;
        if d > ROUND / 2 {
            d - ROUND
        } else if d < -ROUND / 2 {
            d + ROUND
        } else {
            d
        }
    }
    pub fn metres_to(self, o: Spot) -> f64 {
        let c = (self.lat() + o.lat()).to_radians() / 2.0;
        (self.east_to(o) as f64 * 0.111_320 * c.cos()).hypot((self.y - o.y) as f64 * 0.110_574)
    }
    /// The direction to another point in degrees, 0 is north.
    pub fn way_to(self, o: Spot) -> f32 {
        let k = self.lat().to_radians().cos();
        (self.east_to(o) as f64 * k).atan2((o.y - self.y) as f64).to_degrees() as f32
    }
    pub fn key(self) -> u64 {
        (self.x as u64) << 32 | self.y as u32 as u64
    }
}

/// "You may not turn from `from` to `to` here", or with `only`: "you must".
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Turn {
    pub only: bool,
    pub not_for_bikes: bool,
    pub not_for_cars: bool,
    pub from: Spot,
    pub to: Spot,
}

/// What the files say where the height is not known.
pub const NO_HEIGHT: i16 = i16::MIN;
/// A crossing or a street without tags.
pub const NO_TAGS: u32 = u32::MAX;

#[derive(Debug, Clone, PartialEq)]
pub struct Street {
    pub a: Spot,
    pub b: Spot,
    /// Which of the cell's `tags`.
    pub tags: u32,
    /// Which of the cell's `bends`, from `a` to `b`.
    pub bends: Range<usize>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Crossing {
    pub at: Spot,
    /// Quarter metres.
    pub height: i16,
    /// Which of the cell's `node_tags`.
    pub tags: u32,
}

#[derive(Default, Debug, Clone, PartialEq)]
pub struct Cell {
    pub tags: Vec<Tags>,
    pub node_tags: Vec<Tags>,
    pub streets: Vec<Street>,
    /// Points between the ends of the streets, with the height in quarter metres.
    pub bends: Vec<(Spot, i16)>,
    pub crossings: Vec<Crossing>,
    /// (crossing, the crossing in another cell where the street is kept)
    pub elsewhere: Vec<(Spot, Spot)>,
    pub turns: Vec<(Spot, Turn)>,
}

fn broken(why: &str) -> Error {
    Error::Broken(why.into())
}

/// The codes of the tags. Common ones have few bits.
struct Tree {
    /// (left, right) for a fork, or (which tags, LEAF).
    nodes: Vec<(u32, u32)>,
}

const LEAF: u32 = u32::MAX;

impl Tree {
    fn read(b: &mut Bits, tags: &mut Vec<Tags>) -> Result<Tree> {
        let mut t = Tree { nodes: vec![] };
        t.grow(b, tags, 0)?;
        Ok(t)
    }

    fn grow(&mut self, b: &mut Bits, out: &mut Vec<Tags>, depth: u32) -> Result<u32> {
        if depth > 64 || self.nodes.len() > 200_000 || b.over() {
            return Err(broken("the tag tree has no end"));
        }
        let me = self.nodes.len();
        self.nodes.push((NO_TAGS, LEAF));
        if b.bit() {
            let l = self.grow(b, out, depth + 1)?;
            let r = self.grow(b, out, depth + 1)?;
            self.nodes[me] = (l, r);
            return Ok(me as u32);
        }
        let (mut tags, mut key) = (Tags::new(), 0u32);
        loop {
            let step = b.number();
            if step == 0 {
                break;
            }
            key = key.wrapping_add(step);
            let v = b.number();
            tags.push((key as u16, value(v)));
            if tags.len() > 400 || b.over() {
                return Err(broken("too many tags"));
            }
        }
        if !tags.is_empty() {
            self.nodes[me].0 = out.len() as u32;
            out.push(tags);
        }
        Ok(me as u32)
    }

    fn next(&self, b: &mut Bits) -> u32 {
        let mut n = self.nodes[0];
        while n.1 != LEAF {
            n = self.nodes[if b.bit() { n.1 } else { n.0 } as usize];
        }
        n.0
    }

    /// Writes a tree for tags that are used so often, and gives the bits for each.
    fn write(p: &mut Pen, tags: &[Tags], often: &[u32], none: u32) -> (Vec<Vec<bool>>, Vec<bool>) {
        // Huffman: the two rarest are joined until one is left.
        enum N {
            Leaf(usize),
            Fork(Box<N>, Box<N>),
        }
        let mut l: Vec<(u32, usize, N)> = (0..tags.len()).map(|i| (often[i], i, N::Leaf(i))).collect();
        if none > 0 || l.is_empty() {
            l.push((none, tags.len(), N::Leaf(tags.len())));
        }
        while l.len() > 1 {
            l.sort_by_key(|x| std::cmp::Reverse((x.0, x.1)));
            if let (Some(a), Some(b)) = (l.pop(), l.pop()) {
                l.push((a.0 + b.0, a.1.min(b.1), N::Fork(Box::new(a.2), Box::new(b.2))));
            }
        }
        fn go(n: &N, p: &mut Pen, tags: &[Tags], path: &mut Vec<bool>, out: &mut [Vec<bool>]) {
            match n {
                N::Fork(a, b) => {
                    p.bit(true);
                    path.push(false);
                    go(a, p, tags, path, out);
                    path.pop();
                    path.push(true);
                    go(b, p, tags, path, out);
                    path.pop();
                }
                N::Leaf(i) => {
                    p.bit(false);
                    let mut last = 0;
                    for &(k, v) in tags.get(*i).map(Vec::as_slice).unwrap_or_default() {
                        p.number(k as u32 - last);
                        p.number(stored(v));
                        last = k as u32;
                    }
                    p.number(0);
                    out[*i] = path.clone();
                }
            }
        }
        let mut codes = vec![vec![]; tags.len() + 1];
        if let Some((_, _, n)) = l.first() {
            go(n, p, tags, &mut vec![], &mut codes);
        }
        let none = codes.pop().unwrap_or_default();
        (codes, none)
    }
}

pub fn decode(body: &[u8], x0: i32, y0: i32) -> Result<Cell> {
    let b = &mut Bits::new(body);
    let mut cell = Cell::default();
    let ways = Tree::read(b, &mut cell.tags)?;
    let nodes = Tree::read(b, &mut cell.node_tags)?;
    let noise = [b.number(), b.number(), b.number(), b.number(), b.number()];
    if noise.iter().any(|&n| n > 30) {
        return Err(broken("numbers that are too noisy"));
    }
    let [near, height, far_x, far_y, bend] = noise;
    let count = b.noisy(5) as usize;
    if count > 200_000 {
        return Err(broken("too many crossings"));
    }
    let mut ids = vec![0u32; count];
    b.sorted(&mut ids, 29, 0);
    let at: Vec<Spot> = ids
        .iter()
        .map(|&id| Spot {
            x: x0 + even(id) as i32,
            y: y0 + even(id >> 1) as i32,
        })
        .collect();
    b.noisy(10);
    let mut h = 0i16;
    for n in 0..count {
        let p = at[n];
        let mut what = b.number();
        if what == 13 {
            continue;
        }
        let mut except = 0;
        while what != 0 {
            let bits = b.noisy(5);
            match what {
                2 => except = b.bounded(1023),
                1 => {
                    let only = b.bit();
                    let mut q = || {
                        let (x, y) = (b.difference(10), b.difference(10));
                        Spot {
                            x: p.x.wrapping_add(x),
                            y: p.y.wrapping_add(y),
                        }
                        .tidy()
                    };
                    let (from, to) = (q(), q());
                    let turn = Turn {
                        only,
                        not_for_bikes: except & 1 != 0,
                        not_for_cars: except & 2 != 0,
                        from,
                        to,
                    };
                    cell.turns.push((p.tidy(), turn));
                    except = 0;
                }
                _ => b.skip(bits as usize),
            }
            if b.over() {
                return Err(broken("a crossing has no end"));
            }
            what = b.number();
        }
        h = (h as i32).wrapping_add(b.difference(height)) as i16;
        let tags = nodes.next(b);
        cell.crossings.push(Crossing {
            at: p.tidy(),
            height: h,
            tags,
        });
        for _ in 0..b.noisy(1) {
            if b.over() {
                return Err(broken("a crossing has streets without end"));
            }
            let other = (n as i32).wrapping_add(b.difference(near));
            let (to, back) = if other != n as i32 {
                let to = at.get(other as usize).ok_or_else(|| broken("a street leads nowhere"))?;
                (*to, false)
            } else {
                let back = b.bit();
                let (x, y) = (b.difference(far_x), b.difference(far_y));
                let to = Spot {
                    x: p.x.wrapping_add(x),
                    y: p.y.wrapping_add(y),
                };
                (to, back)
            };
            let tags = ways.next(b);
            if back {
                cell.elsewhere.push((p.tidy(), to.tidy()));
                continue;
            }
            let first = cell.bends.len();
            let (mut q, mut e, mut left) = (p, h, b.number().min(1 << 24) as i32 + 1);
            while left > 1 {
                if b.over() {
                    return Err(broken("a street has no end"));
                }
                q.x = q.x.wrapping_add(b.predicted(to.x.wrapping_sub(q.x) / left));
                q.y = q.y.wrapping_add(b.predicted(to.y.wrapping_sub(q.y) / left));
                e = (e as i32).wrapping_add(b.difference(bend)) as i16;
                cell.bends.push((q.tidy(), e));
                left -= 1;
            }
            if tags == NO_TAGS {
                cell.bends.truncate(first);
                continue;
            }
            cell.streets.push(Street {
                a: p.tidy(),
                b: to.tidy(),
                tags,
                bends: first..cell.bends.len(),
            });
        }
    }
    if b.position().div_ceil(8) != body.len() {
        return Err(broken("a part of this route file was not read to its end"));
    }
    Ok(cell)
}

/// Every second bit, put together.
fn even(v: u32) -> u32 {
    let mut v = v & 0x5555_5555;
    v = (v | v >> 1) & 0x3333_3333;
    v = (v | v >> 2) & 0x0f0f_0f0f;
    v = (v | v >> 4) & 0x00ff_00ff;
    (v | v >> 8) & 0x7fff
}

fn spread(v: u32) -> u32 {
    (0..15).fold(0, |o, i| o | (v >> i & 1) << (2 * i))
}

/// Writes a cell. Streets that start at a crossing which is not in `crossings` are left out.
pub fn encode(cell: &Cell, x0: i32, y0: i32) -> Vec<u8> {
    let id = |s: Spot| {
        let (x, y) = (s.x - x0, s.y - y0);
        ((0..1 << 15).contains(&x) && (0..1 << 15).contains(&y)).then(|| spread(x as u32) | spread(y as u32) << 1)
    };
    let mut list: Vec<(u32, Crossing)> = cell.crossings.iter().filter_map(|c| Some((id(c.at)?, *c))).collect();
    list.sort_by_key(|c| c.0);
    list.dedup_by_key(|c| c.0);
    let which: HashMap<Spot, usize> = list.iter().enumerate().map(|(i, c)| (c.1.at, i)).collect();
    let mut streets: Vec<Vec<&Street>> = vec![vec![]; list.len()];
    let mut back: Vec<Vec<Spot>> = vec![vec![]; list.len()];
    let mut turns: Vec<Vec<&Turn>> = vec![vec![]; list.len()];
    let mut often = vec![0u32; cell.tags.len()];
    for s in &cell.streets {
        if let (Some(&i), Some(o)) = (which.get(&s.a), often.get_mut(s.tags as usize)) {
            streets[i].push(s);
            *o += 1;
        }
    }
    for (p, q) in &cell.elsewhere {
        if let Some(&i) = which.get(p) {
            back[i].push(*q);
        }
    }
    for (p, t) in &cell.turns {
        if let Some(&i) = which.get(p) {
            turns[i].push(t);
        }
    }
    let mut node_often = vec![0u32; cell.node_tags.len()];
    let mut plain = 0;
    for (_, c) in &list {
        match node_often.get_mut(c.tags as usize) {
            Some(o) => *o += 1,
            None => plain += 1,
        }
    }
    let p = &mut Pen::default();
    let backs = back.iter().map(Vec::len).sum::<usize>() as u32;
    let (way_codes, back_code) = Tree::write(p, &cell.tags, &often, backs);
    let (node_codes, plain_code) = Tree::write(p, &cell.node_tags, &node_often, plain);
    let (near, height, far, bend) = (4, 3, 12, 2);
    [near, height, far, far, bend].iter().for_each(|&n| p.number(n));
    p.noisy(5, list.len() as u32);
    p.sorted(&list.iter().map(|c| c.0).collect::<Vec<_>>(), 29);
    p.noisy(10, 0);
    let mut h = 0i32;
    for (n, (_, c)) in list.iter().enumerate() {
        for t in &turns[n] {
            let except = t.not_for_bikes as u32 | (t.not_for_cars as u32) << 1;
            if except > 0 {
                p.number(2);
                p.noisy(5, 0);
                p.bounded(1023, except);
            }
            p.number(1);
            p.noisy(5, 0);
            p.bit(t.only);
            for q in [t.from, t.to] {
                p.difference(10, c.at.east_to(q));
                p.difference(10, q.y - c.at.y);
            }
        }
        p.number(0);
        p.difference(height, c.height as i32 - h);
        h = c.height as i32;
        let code = node_codes.get(c.tags as usize).unwrap_or(&plain_code);
        code.iter().for_each(|&b| p.bit(b));
        p.noisy(1, (streets[n].len() + back[n].len()) as u32);
        for s in &streets[n] {
            match which.get(&s.b).filter(|&&m| m != n) {
                Some(&m) => p.difference(near, m as i32 - n as i32),
                None => {
                    p.difference(near, 0);
                    p.bit(false);
                    p.difference(far, s.a.east_to(s.b));
                    p.difference(far, s.b.y - s.a.y);
                }
            }
            way_codes[s.tags as usize].iter().for_each(|&b| p.bit(b));
            let bends = cell.bends.get(s.bends.clone()).unwrap_or_default();
            p.number(bends.len() as u32);
            // Counted without the jump at 180 degrees, as the reader does.
            let end = (s.a.x + s.a.east_to(s.b), s.b.y);
            let (mut x, mut y, mut e, mut left) = (s.a.x, s.a.y, h, bends.len() as i32 + 1);
            for (q, height) in bends {
                let next = x + Spot {
                    x: x.rem_euclid(ROUND),
                    y,
                }
                .east_to(*q);
                p.predicted((end.0 - x) / left, next - x);
                p.predicted((end.1 - y) / left, q.y - y);
                p.difference(bend, *height as i32 - e);
                (x, y, e) = (next, q.y, *height as i32);
                left -= 1;
            }
        }
        for q in &back[n] {
            p.difference(near, 0);
            p.bit(true);
            p.difference(far, c.at.east_to(*q));
            p.difference(far, q.y - c.at.y);
            back_code.iter().for_each(|&b| p.bit(b));
        }
    }
    std::mem::take(p).done()
}

/// A cell with its check sum, as the files keep it.
pub fn seal(mut body: Vec<u8>) -> Vec<u8> {
    let sum = check(&body) ^ 2;
    body.extend(sum.to_be_bytes());
    body
}

pub fn unseal(data: &[u8]) -> Result<&[u8]> {
    let (body, sum) = data.split_at(data.len().saturating_sub(4));
    if sum.len() != 4 || check(body) ^ 2 != u32::from_be_bytes([sum[0], sum[1], sum[2], sum[3]]) {
        return Err(broken("a part of this route file is damaged"));
    }
    Ok(body)
}

/// A `.rd5` file, mapped into memory.
pub struct RouteFile {
    map: Mmap,
    degrees: [u64; 25],
    /// Cells per degree.
    pub cells: i32,
}

/// The number at a place of a file, or nothing past its end.
pub fn number_at(data: &[u8], at: usize) -> Option<u32> {
    let b = data.get(at..at.checked_add(4)?)?;
    Some(u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
}

impl RouteFile {
    /// `E75_N25.rd5` for Delhi.
    pub fn name(p: Spot) -> String {
        let (x, y) = (p.x.div_euclid(5_000_000) * 5 - 180, p.y.div_euclid(5_000_000) * 5 - 90);
        format!(
            "{}{}_{}{}.rd5",
            if x < 0 { 'W' } else { 'E' },
            x.abs(),
            if y < 0 { 'S' } else { 'N' },
            y.abs()
        )
    }

    /// The degree of the south west corner that a file name says, counted from 180 west and 90 south.
    pub fn corner(name: &str) -> Option<(i32, i32)> {
        let (x, y) = name.strip_suffix(".rd5")?.split_once('_')?;
        let part = |s: &str, minus: char, plus: char| -> Option<i32> {
            let n: i32 = s.get(1..)?.parse().ok()?;
            match s.chars().next()? {
                c if c == minus => Some(-n),
                c if c == plus => Some(n),
                _ => None,
            }
        };
        let (x, y) = (part(x, 'W', 'E')? + 180, part(y, 'S', 'N')? + 90);
        ((0..360).contains(&x) && (0..180).contains(&y) && x % 5 == 0 && y % 5 == 0).then_some((x, y))
    }

    pub fn open(path: &Path) -> Result<Self> {
        let file = File::open(path)?;
        // SAFETY: the file is only read, and files of a region are replaced by a new name, never written in place.
        let map = unsafe { Mmap::map(&file)? };
        let head = map.get(..200).ok_or_else(|| broken("this route file is too short"))?;
        let mut degrees = [0u64; 25];
        for (d, c) in degrees.iter_mut().zip(head.chunks_exact(8)) {
            *d = c.iter().fold(0, |v, &b| v << 8 | b as u64);
        }
        if degrees[0] >> 48 != Words::VERSION {
            return Err(broken("this route file needs another word list"));
        }
        degrees.iter_mut().for_each(|d| *d &= 0xffff_ffff_ffff);
        let mut last = 200;
        for d in degrees {
            if d < last || d > map.len() as u64 {
                return Err(broken("the header points past the end"));
            }
            last = d;
        }
        // The end says when it was made and how finely it is cut.
        let cells = match number_at(&map, degrees[24] as usize + 8) {
            None => 80,
            Some(sum) if sum == check(head) => 80,
            Some(sum) if sum ^ 2 == check(head) => 32,
            Some(_) => return Err(broken("the header does not add up")),
        };
        Ok(Self { map, degrees, cells })
    }

    /// Everything that is kept for one degree: the list of its cells and the cells.
    pub fn degree(&self, dx: i32, dy: i32) -> &[u8] {
        let deg = (dx.rem_euclid(5) * 5 + dy.rem_euclid(5)) as usize;
        let start = if deg == 0 { 200 } else { self.degrees[deg - 1] };
        self.map
            .get(start as usize..self.degrees[deg] as usize)
            .unwrap_or_default()
    }
}

/// The bytes of one cell in what is kept for its degree. `None` when there is nothing.
pub fn cell_in(degree: &[u8], cells: i32, cx: i32, cy: i32) -> Result<Option<&[u8]>> {
    if degree.is_empty() {
        return Ok(None);
    }
    let i = (cy.rem_euclid(cells) * cells + cx.rem_euclid(cells)) as usize;
    let list = (cells * cells * 4) as usize;
    let short = || broken("a part of this route file is missing");
    let from = if i == 0 {
        list
    } else {
        number_at(degree, i * 4 - 4).ok_or_else(short)? as usize
    };
    let to = number_at(degree, i * 4).ok_or_else(short)? as usize;
    if to.saturating_sub(from) < 5 {
        return Ok(None);
    }
    degree.get(from..to).map(Some).ok_or_else(short)
}

/// CRC-32 as BRouter writes it, without the last flip of all bits.
pub fn check(data: &[u8]) -> u32 {
    static TABLE: std::sync::OnceLock<[[u32; 256]; 8]> = std::sync::OnceLock::new();
    let t = TABLE.get_or_init(|| {
        let mut t = [[0u32; 256]; 8];
        for (i, v) in t[0].iter_mut().enumerate() {
            *v = (0..8).fold(i as u32, |c, _| if c & 1 == 1 { 0xedb8_8320 ^ c >> 1 } else { c >> 1 });
        }
        for k in 1..8 {
            for i in 0..256 {
                t[k][i] = t[k - 1][i] >> 8 ^ t[0][(t[k - 1][i] & 255) as usize];
            }
        }
        t
    });
    // Eight bytes at a time: every cell is checked, so this must be quick.
    let mut parts = data.chunks_exact(8);
    let mut c = !0u32;
    for p in &mut parts {
        let a = c ^ u32::from_le_bytes([p[0], p[1], p[2], p[3]]);
        c = t[7][(a & 255) as usize]
            ^ t[6][(a >> 8 & 255) as usize]
            ^ t[5][(a >> 16 & 255) as usize]
            ^ t[4][(a >> 24) as usize]
            ^ t[3][p[4] as usize]
            ^ t[2][p[5] as usize]
            ^ t[1][p[6] as usize]
            ^ t[0][p[7] as usize];
    }
    parts
        .remainder()
        .iter()
        .fold(c, |c, &b| t[0][((c ^ b as u32) & 255) as usize] ^ c >> 8)
}

/// Writes one `.rd5` file. `cells` has the cell numbers of the whole world at 80 to a degree.
pub fn write_file(cells: &HashMap<(i32, i32), Cell>, corner: (i32, i32), per_degree: i32) -> Vec<u8> {
    let size = 1_000_000 / per_degree;
    let mut out = vec![0u8; 200];
    let mut ends = vec![];
    for i in 0..25 {
        let (dx, dy) = (corner.0 + i / 5, corner.1 + i % 5);
        let block = write_degree(per_degree, |x, y| {
            let c = (dx * per_degree + x, dy * per_degree + y);
            cells.get(&c).map(|cell| seal(encode(cell, c.0 * size, c.1 * size)))
        });
        out.extend(block);
        ends.push(out.len() as u64);
    }
    ends[0] |= Words::VERSION << 48;
    for (i, e) in ends.iter().enumerate() {
        out[i * 8..i * 8 + 8].copy_from_slice(&e.to_be_bytes());
    }
    let sum = check(&out[..200]) ^ if per_degree == 32 { 2 } else { 0 };
    out.extend([0u8; 8]);
    out.extend(sum.to_be_bytes());
    out
}

/// The list and the cells of one degree, or nothing when all are empty.
pub fn write_degree(cells: i32, mut cell: impl FnMut(i32, i32) -> Option<Vec<u8>>) -> Vec<u8> {
    let list = (cells * cells * 4) as usize;
    let mut out = vec![0u8; list];
    for y in 0..cells {
        for x in 0..cells {
            out.extend(cell(x, y).unwrap_or_default());
            let i = ((y * cells + x) * 4) as usize;
            let end = out.len() as u32;
            out[i..i + 4].copy_from_slice(&end.to_be_bytes());
        }
    }
    if out.len() == list {
        out.clear();
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn delhi() -> RouteFile {
        RouteFile::open(Path::new(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/files/E75_N25.rd5"
        )))
        .unwrap()
    }

    #[test]
    fn a_real_cell_is_the_same_after_writing_it() {
        let f = delhi();
        let size = 1_000_000 / f.cells;
        let mut seen = 0;
        for cx in 257 * f.cells..258 * f.cells {
            for cy in 118 * f.cells..119 * f.cells {
                let Some(b) = cell_in(f.degree(257, 118), f.cells, cx, cy).unwrap() else {
                    continue;
                };
                let one = decode(unseal(b).unwrap(), cx * size, cy * size).unwrap();
                let two = decode(&encode(&one, cx * size, cy * size), cx * size, cy * size).unwrap();
                assert_eq!(one.crossings.len(), two.crossings.len());
                assert_eq!(one.streets.len(), two.streets.len());
                assert_eq!(one.turns, two.turns);
                for (s, t) in one.streets.iter().zip(&two.streets) {
                    assert_eq!((s.a, s.b), (t.a, t.b));
                    assert_eq!(one.tags[s.tags as usize], two.tags[t.tags as usize]);
                    assert_eq!(one.bends[s.bends.clone()], two.bends[t.bends.clone()]);
                }
                for (s, t) in one.crossings.iter().zip(&two.crossings) {
                    let tags = |c: &Cell, i: u32| c.node_tags.get(i as usize).cloned();
                    assert_eq!((s.at, s.height), (t.at, t.height));
                    assert_eq!(tags(&one, s.tags), tags(&two, t.tags));
                }
                seen += one.streets.len();
            }
        }
        assert!(seen > 10_000, "{seen}");
    }

    #[test]
    fn a_street_over_the_line_of_180_degrees() {
        let (a, b) = (Spot::new(179.999, -17.0), Spot::new(-179.998, -17.001));
        assert!((a.metres_to(b) - 338.0).abs() < 5.0);
        let c = Cell {
            tags: vec![vec![(1, 2)]],
            crossings: vec![Crossing {
                at: a,
                height: 12,
                tags: NO_TAGS,
            }],
            bends: vec![(Spot::new(-179.9995, -17.0005), 16)],
            streets: vec![Street {
                a,
                b,
                tags: 0,
                bends: 0..1,
            }],
            ..Default::default()
        };
        let corner = (a.x / 12_500 * 12_500, a.y / 12_500 * 12_500);
        assert_eq!(decode(&encode(&c, corner.0, corner.1), corner.0, corner.1).unwrap(), c);
    }

    #[test]
    fn any_bytes_are_an_error_and_never_a_crash() {
        let mut seed = 3u64;
        let mut rnd = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 40) as u8
        };
        for n in 0..3000 {
            let bytes: Vec<u8> = (0..n % 300).map(|_| rnd()).collect();
            let _ = decode(&bytes, 0, 0);
        }
        // A real cell with one wrong bit, where the check sum did not see it.
        let f = delhi();
        let (n, size) = (f.cells as f64, 1_000_000 / f.cells);
        let (cx, cy) = ((257.218 * n) as i32, (118.622 * n) as i32);
        let body = unseal(cell_in(f.degree(257, 118), f.cells, cx, cy).unwrap().unwrap()).unwrap();
        for i in (0..body.len() * 8).step_by(97) {
            let mut b = body.to_vec();
            b[i / 8] ^= 1 << (i % 8);
            let _ = decode(&b, cx * size, cy * size);
        }
    }

    #[test]
    fn names_of_files_go_both_ways() {
        for (x, y) in [(77.2, 28.6), (-0.12, 51.5), (-70.6, -33.4), (179.9, -17.0)] {
            let s = Spot::new(x, y);
            let c = RouteFile::corner(&RouteFile::name(s)).unwrap();
            assert_eq!(c, (s.x / 5_000_000 * 5, s.y / 5_000_000 * 5));
        }
        assert_eq!(RouteFile::corner("../../x.rd5"), None);
        assert_eq!(RouteFile::corner("E999_N0.rd5"), None);
    }
}
