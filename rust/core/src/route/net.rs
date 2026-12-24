//! The streets around, loaded cell by cell while a search looks at them.
use super::facts::{Facts, NodeFacts};
use super::file::{cell_in, decode, unseal, Cell, RouteFile, Spot, Turn, NO_HEIGHT};
use super::pack::{is_large, Packed, COARSE};
use super::plain::{MapStreets, PLAIN};
use super::tags::Tags;
use crate::{Error, Point, Result};
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// A quick hash for small keys that nobody chooses to harm us.
#[derive(Default, Clone, Copy)]
pub struct Quick(u64);

impl Hasher for Quick {
    fn finish(&self) -> u64 {
        self.0 ^ self.0 >> 32
    }
    fn write(&mut self, bytes: &[u8]) {
        bytes.iter().for_each(|&b| self.write_u64(b as u64));
    }
    fn write_u32(&mut self, v: u32) {
        self.write_u64(v as u64);
    }
    fn write_i32(&mut self, v: i32) {
        self.write_u64(v as u32 as u64);
    }
    fn write_u64(&mut self, v: u64) {
        self.0 = (self.0.rotate_left(5) ^ v).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
    fn write_usize(&mut self, v: usize) {
        self.write_u64(v as u64);
    }
}

pub type QuickMap<K, V> = HashMap<K, V, BuildHasherDefault<Quick>>;
pub type QuickSet<K> = HashSet<K, BuildHasherDefault<Quick>>;

pub const NONE: u32 = u32::MAX;

/// A street between two crossings. A way along it is `number * 2`, against it `number * 2 + 1`.
#[derive(Clone, Copy, Debug)]
pub struct St {
    pub a: u32,
    pub b: u32,
    pub tags: u32,
    first: u32,
    bends: u32,
    /// Metres.
    pub long: f32,
    /// The direction when leaving `a` and when coming to `b`, in degrees.
    pub leave: i16,
    pub come: i16,
    /// Decimetres that it goes up and down from `a` to `b`, without small shakes.
    pub up: u16,
    pub down: u16,
}

#[derive(Clone, Copy, Debug)]
pub struct Node {
    pub at: Spot,
    /// The place on a globe a little smaller than the earth, so that a straight line is never longer than a way.
    pub ball: [f32; 3],
    pub height: i16,
    pub facts: u32,
    link: u32,
    pub degree: u8,
    here: u8,
    pub turns: bool,
}

const FULL: u8 = 1;
const LARGE: u8 = 2;

enum Source {
    Folder(HashMap<(i32, i32), RouteFile>),
    Packed(Packed),
    Map(Arc<dyn MapStreets>),
}

/// One cell of one source: (source, level, x, y).
type Key = (u16, u8, i32, i32);

/// The levels: all streets of a cell, the coarse copy of the large ones, and a fine cell of which only the large ones were
/// taken. To the first and the last, [`BY_32`] is added when the file is cut into 32 cells per degree and not into 80.
const ALL: u8 = 0;
const COPY: u8 = 1;
const ONLY_LARGE: u8 = 2;
const BY_32: u8 = 4;

#[derive(Default)]
pub struct Net {
    sources: Vec<Source>,
    seen: QuickMap<Key, bool>,
    pub streets: Vec<St>,
    pub nodes: Vec<Node>,
    bends: Vec<(Spot, i16)>,
    links: Vec<(u32, u32)>,
    by_spot: QuickMap<u64, u32>,
    turns: QuickMap<u32, Vec<Turn>>,
    elsewhere: QuickMap<u32, Vec<Spot>>,
    /// Crossings with streets in other cells that nobody asked for yet.
    waiting: Vec<u32>,
    /// Large streets that are here already, because a coarse and a fine cell can both have them.
    twins: QuickSet<u64>,
    pub tags: Vec<Tags>,
    pub facts: Vec<Facts>,
    tag_ids: HashMap<Tags, u32>,
    pub node_facts: Vec<NodeFacts>,
    node_ids: HashMap<Tags, u32>,
    /// Streets by small squares, for finding the nearest one.
    grid: QuickMap<(i32, i32), Vec<u32>>,
    in_grid: usize,
    /// The last damage that was seen. It is told only if no way was found.
    pub damage: Option<String>,
}

/// The squares of the grid, in millionths of a degree.
const SQUARE: i32 = 2_000;

impl Net {
    /// Files with streets: folders with `.rd5` and `.rd5s` files, or such files themselves. The first one that has a cell
    /// gives it.
    pub fn open(paths: &[PathBuf]) -> Result<Self> {
        let mut me = Net::default();
        me.node_facts.push(NodeFacts::default());
        for p in paths {
            let list = if p.is_dir() {
                let mut l: Vec<PathBuf> = std::fs::read_dir(p)?.filter_map(|e| Some(e.ok()?.path())).collect();
                l.sort();
                l
            } else if p.exists() {
                vec![p.clone()]
            } else {
                return Err(Error::File(format!("{} is not there", p.display())));
            };
            let mut folder = HashMap::new();
            for f in list {
                match me.open_one(&f, &mut folder) {
                    Ok(()) => {}
                    Err(e) => {
                        log::warn!("a file of streets cannot be read: {e}");
                        me.damage = Some(e.to_string());
                    }
                }
            }
            if !folder.is_empty() {
                me.sources.push(Source::Folder(folder));
            }
        }
        Ok(me)
    }

    fn open_one(&mut self, f: &Path, folder: &mut HashMap<(i32, i32), RouteFile>) -> Result<()> {
        match f.extension().and_then(|e| e.to_str()) {
            Some("rd5s") => self.sources.push(Source::Packed(Packed::open(f)?)),
            Some("rd5") => {
                if let Some(c) = f.file_name().and_then(|n| n.to_str()).and_then(RouteFile::corner) {
                    folder.insert(c, RouteFile::open(f)?);
                }
            }
            _ => {}
        }
        Ok(())
    }

    /// Streets drawn on the map, for where no route file is.
    pub fn use_map(&mut self, map: Arc<dyn MapStreets>) {
        self.sources.retain(|s| !matches!(s, Source::Map(_)));
        self.sources.push(Source::Map(map));
        self.forget();
    }

    pub fn is_empty(&self) -> bool {
        self.sources.is_empty()
    }

    /// Lets go of everything that was loaded. Numbers of streets are not valid after this.
    pub fn forget(&mut self) {
        let sources = std::mem::take(&mut self.sources);
        let damage = self.damage.take();
        *self = Net {
            sources,
            damage,
            ..Default::default()
        };
        self.node_facts.push(NodeFacts::default());
    }

    /// The cell of a source where a point is, and whether it may have something.
    fn cell_at(&self, i: usize, p: Spot, large: bool) -> Option<Key> {
        let (dx, dy) = (p.x / 1_000_000, p.y / 1_000_000);
        let (level, cells) = match &self.sources[i] {
            Source::Folder(f) => (large as u8 * ONLY_LARGE, f.get(&(dx / 5 * 5, dy / 5 * 5))?.cells),
            Source::Packed(k) => match k.degree(dx, dy, 1).filter(|_| large) {
                Some(_) => (COPY, COARSE),
                None => (large as u8 * ONLY_LARGE, k.degree(dx, dy, 0)?.1),
            },
            Source::Map(_) => (ALL, PLAIN),
        };
        let level = if level != COPY && cells == 32 {
            level | BY_32
        } else {
            level
        };
        let size = 1_000_000 / cells;
        Some((i as u16, level, p.x / size, p.y / size))
    }

    fn cells_of(k: Key) -> i32 {
        if k.1 == COPY || k.1 & BY_32 != 0 {
            COARSE
        } else {
            80
        }
    }

    /// Reads a cell. Works beside others on several threads.
    fn read(&self, k: Key) -> Result<Option<Cell>> {
        let cells = Self::cells_of(k);
        let (dx, dy) = (k.2 / cells, k.3 / cells);
        let block = match &self.sources[k.0 as usize] {
            Source::Folder(f) => f.get(&(dx / 5 * 5, dy / 5 * 5)).map(|f| f.degree(dx, dy)),
            Source::Packed(p) => p.degree(dx, dy, (k.1 == COPY) as u8).map(|d| d.0),
            Source::Map(m) => return Ok(super::plain::cell(m.as_ref(), k.2, k.3)),
        };
        let Some(b) = block.map(|b| cell_in(b, cells, k.2, k.3)).transpose()?.flatten() else {
            return Ok(None);
        };
        let size = 1_000_000 / cells;
        decode(unseal(b)?, k.2 * size, k.3 * size).map(Some)
    }

    fn add(&mut self, k: Key, cell: Result<Option<Cell>>) -> bool {
        let cell = cell.unwrap_or_else(|e| {
            log::warn!("a cell of streets is damaged: {e}");
            self.damage = Some(e.to_string());
            None
        });
        let some = cell.is_some();
        self.seen.insert(k, some);
        if let Some(c) = cell {
            self.push(c, k.1 & !BY_32);
        }
        some
    }

    /// Makes sure that the streets around a point are here.
    pub fn need(&mut self, p: Spot, large: bool) {
        for i in 0..self.sources.len() {
            let Some(k) = self.cell_at(i, p, large) else { continue };
            let there = match self.seen.get(&k) {
                Some(&there) => there,
                None if k.1 & ONLY_LARGE != 0 && self.seen.contains_key(&(k.0, k.1 & BY_32, k.2, k.3)) => {
                    self.seen.get(&(k.0, k.1 & BY_32, k.2, k.3)) == Some(&true)
                }
                None if k.1 & ONLY_LARGE != 0 => {
                    // Large streets out of fine cells: several cells at once, on all processors.
                    let n = if k.1 & BY_32 != 0 { 10 } else { 25 };
                    let (x, y) = (k.2 / n * n, k.3 / n * n);
                    let block = (0..n * n).map(|i| (k.0, k.1, x + i % n, y + i / n));
                    self.load(block.collect());
                    self.seen.get(&k) == Some(&true)
                }
                None => {
                    let c = self.read(k);
                    self.add(k, c)
                }
            };
            if there {
                return;
            }
        }
    }

    /// Reads several cells on all processors.
    fn load(&mut self, mut keys: Vec<Key>) {
        keys.retain(|k| !self.seen.contains_key(k));
        keys.sort_unstable();
        keys.dedup();
        for part in keys.chunks(512) {
            let n = super::pack::threads().min(part.len().div_ceil(4)).max(1);
            if n == 1 {
                for &k in part {
                    let c = self.read(k);
                    self.add(k, c);
                }
                continue;
            }
            let me = &*self;
            let next = std::sync::atomic::AtomicUsize::new(0);
            let work = || {
                let mut out = vec![];
                loop {
                    let i = next.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                    let Some(&k) = part.get(i) else { return out };
                    out.push((i, me.read(k)));
                }
            };
            let mut all: Vec<(usize, Result<Option<Cell>>)> = std::thread::scope(|s| {
                let l: Vec<_> = (1..n).map(|_| s.spawn(work)).collect();
                let mut out = work();
                l.into_iter().for_each(|t| out.extend(t.join().unwrap_or_default()));
                out
            });
            // Always in the same order, so that the same question gives the same answer.
            all.sort_by_key(|a| a.0);
            for (i, c) in all {
                self.add(part[i], c);
            }
        }
    }

    /// Loads all cells whose middle passes a test, inside a box of millionths of a degree. For short ways, before a search.
    pub fn need_all(&mut self, low: Spot, high: Spot, test: impl Fn(Spot) -> bool) {
        let step = 1_000_000 / 80;
        let mut spots = vec![];
        let wide = low.east_to(high).max(0);
        for y in low.y / step..=high.y / step {
            for x in 0..=wide / step + 1 {
                let p = Spot {
                    x: low.x - low.x % step + x * step + step / 2,
                    y: y * step + step / 2,
                }
                .tidy();
                if test(p) {
                    spots.push(p);
                }
            }
        }
        self.need_spots(&spots);
    }

    /// Loads the cells of some points with all their streets.
    pub fn need_spots(&mut self, spots: &[Spot]) {
        let mut spots = spots.to_vec();
        for i in 0..self.sources.len() {
            let keys: Vec<Key> = spots.iter().filter_map(|&p| self.cell_at(i, p, false)).collect();
            self.load(keys);
            // The next source is asked only for what this one does not have.
            let me = &*self;
            spots.retain(|&p| me.cell_at(i, p, false).is_none_or(|k| me.seen.get(&k) != Some(&true)));
        }
    }

    fn node(&mut self, at: Spot) -> u32 {
        if let Some(&n) = self.by_spot.get(&at.key()) {
            return n;
        }
        let n = self.nodes.len() as u32;
        self.by_spot.insert(at.key(), n);
        self.nodes.push(Node {
            at,
            ball: ball(at),
            height: NO_HEIGHT,
            facts: 0,
            link: NONE,
            degree: 0,
            here: 0,
            turns: false,
        });
        n
    }

    pub fn node_at(&self, at: Spot) -> Option<u32> {
        self.by_spot.get(&at.key()).copied()
    }

    fn link(&mut self, n: u32, street: u32) {
        let node = &mut self.nodes[n as usize];
        self.links.push((street, node.link));
        node.link = self.links.len() as u32 - 1;
        node.degree = node.degree.saturating_add(1);
    }

    fn push(&mut self, c: Cell, level: u8) {
        let mut large = vec![];
        let tags: Vec<u32> = c
            .tags
            .into_iter()
            .map(|t| {
                large.push(is_large(&t));
                match self.tag_ids.get(&t) {
                    Some(&i) => i,
                    None => {
                        let i = self.tags.len() as u32;
                        self.facts.push(Facts::of(&t));
                        self.tag_ids.insert(t.clone(), i);
                        self.tags.push(t);
                        i
                    }
                }
            })
            .collect();
        let node_tags: Vec<u32> = c
            .node_tags
            .into_iter()
            .map(|t| match self.node_ids.get(&t) {
                Some(&i) => i,
                None => {
                    let i = self.node_facts.len() as u32;
                    self.node_facts.push(NodeFacts::of(&t));
                    self.node_ids.insert(t, i);
                    i
                }
            })
            .collect();
        for x in &c.crossings {
            let n = match self.by_spot.get(&x.at.key()) {
                Some(&n) => n,
                None if level != ALL => continue,
                None => self.node(x.at),
            };
            let node = &mut self.nodes[n as usize];
            node.height = x.height;
            node.facts = node_tags.get(x.tags as usize).copied().unwrap_or(0);
        }
        let heights: QuickMap<u64, (i16, u32)> = if level == ALL {
            QuickMap::default()
        } else {
            c.crossings.iter().map(|x| (x.at.key(), (x.height, x.tags))).collect()
        };
        for s in &c.streets {
            let bends = c.bends.get(s.bends.clone()).unwrap_or_default();
            let is_big = large.get(s.tags as usize).copied().unwrap_or(false);
            if level == ONLY_LARGE && !is_big {
                continue;
            }
            let mut long = 0.0;
            let mut p = s.a;
            for &(q, _) in bends {
                long += p.metres_to(q);
                p = q;
            }
            long += p.metres_to(s.b);
            if is_big {
                let mut h = Quick::default();
                h.write_u64(s.a.key());
                h.write_u64(s.b.key());
                h.write_u32((long as f32).to_bits());
                if !self.twins.insert(h.finish()) {
                    continue;
                }
            }
            let (a, b) = (self.node(s.a), self.node(s.b));
            for n in [a, b] {
                let node = &mut self.nodes[n as usize];
                if node.height == NO_HEIGHT {
                    if let Some(&(h, t)) = heights.get(&node.at.key()) {
                        node.height = h;
                        node.facts = node_tags.get(t as usize).copied().unwrap_or(0);
                    }
                }
            }
            let (first, last) = (bends.first().map_or(s.b, |b| b.0), bends.last().map_or(s.a, |b| b.0));
            let ends = [self.nodes[a as usize].height, self.nodes[b as usize].height];
            let (up, down) = climb(
                std::iter::once(ends[0])
                    .chain(bends.iter().map(|b| b.1))
                    .chain([ends[1]]),
                long,
            );
            let i = self.streets.len() as u32;
            self.streets.push(St {
                a,
                b,
                tags: tags.get(s.tags as usize).copied().unwrap_or(0),
                first: self.bends.len() as u32,
                bends: bends.len() as u32,
                long: long as f32,
                leave: s.a.way_to(first) as i16,
                come: last.way_to(s.b) as i16,
                up,
                down,
            });
            self.bends.extend(bends);
            self.link(a, i);
            if a != b {
                self.link(b, i);
            }
        }
        for (p, t) in c.turns {
            let n = match self.by_spot.get(&p.key()) {
                Some(&n) => n,
                None => continue,
            };
            let l = self.turns.entry(n).or_default();
            if !l.contains(&t) {
                l.push(t);
                self.nodes[n as usize].turns = true;
            }
        }
        for (p, q) in c.elsewhere {
            let n = match self.by_spot.get(&p.key()) {
                Some(&n) => n,
                None if level != ALL => continue,
                None => self.node(p),
            };
            self.elsewhere.entry(n).or_default().push(q);
            self.waiting.push(n);
        }
    }

    /// All streets at a crossing are here after this, also those kept in another cell.
    #[inline]
    pub fn arrive(&mut self, n: u32, large: bool) {
        let have = self.nodes[n as usize].here;
        if have & FULL != 0 || (large && have & LARGE != 0) {
            return;
        }
        self.nodes[n as usize].here |= if large { LARGE } else { FULL };
        self.need(self.nodes[n as usize].at, large);
        if let Some(l) = self.elsewhere.get(&n) {
            for q in l.clone() {
                self.need(q, large);
            }
        }
    }

    /// Loads the streets that come to the crossings around a point from other cells, such as a long one that starts far away.
    pub fn need_far(&mut self, p: Spot, metres: f64) {
        let (near, rest): (Vec<u32>, Vec<u32>) = std::mem::take(&mut self.waiting)
            .into_iter()
            .partition(|&n| self.nodes[n as usize].at.metres_to(p) < metres);
        self.waiting = rest;
        let spots: Vec<Spot> = near
            .iter()
            .flat_map(|n| self.elsewhere.get(n).into_iter().flatten().copied())
            .collect();
        self.need_spots(&spots);
    }

    /// The streets at a crossing.
    pub fn at(&self, n: u32) -> Around<'_> {
        Around {
            links: &self.links,
            next: self.nodes[n as usize].link,
        }
    }

    /// The crossing where a way along a street ends.
    #[inline]
    pub fn end(&self, way: u32) -> u32 {
        let s = &self.streets[(way >> 1) as usize];
        if way & 1 == 0 {
            s.b
        } else {
            s.a
        }
    }

    #[inline]
    pub fn start(&self, way: u32) -> u32 {
        self.end(way ^ 1)
    }

    pub fn facts(&self, way: u32) -> &Facts {
        &self.facts[self.streets[(way >> 1) as usize].tags as usize]
    }

    /// The direction in which a way comes to its end, and in which it leaves its start.
    #[inline]
    pub fn heading_in(&self, way: u32) -> i32 {
        let s = &self.streets[(way >> 1) as usize];
        if way & 1 == 0 {
            s.come as i32
        } else {
            s.leave as i32 + 180
        }
    }

    #[inline]
    pub fn heading_out(&self, way: u32) -> i32 {
        self.heading_in(way ^ 1) + 180
    }

    /// The point next to the end of a way.
    pub fn beside_end(&self, way: u32) -> Spot {
        let s = &self.streets[(way >> 1) as usize];
        let b = self.bends_of(way >> 1);
        if way & 1 == 0 {
            b.last().map_or(self.nodes[s.a as usize].at, |b| b.0)
        } else {
            b.first().map_or(self.nodes[s.b as usize].at, |b| b.0)
        }
    }

    pub fn bends_of(&self, street: u32) -> &[(Spot, i16)] {
        let s = &self.streets[street as usize];
        &self.bends[s.first as usize..(s.first + s.bends) as usize]
    }

    /// All points of a way with their heights, from its start to its end.
    pub fn line(&self, way: u32) -> Vec<(Spot, i16)> {
        let s = &self.streets[(way >> 1) as usize];
        let end = |n: u32| (self.nodes[n as usize].at, self.nodes[n as usize].height);
        let mut l = Vec::with_capacity(s.bends as usize + 2);
        l.push(end(s.a));
        l.extend(self.bends_of(way >> 1));
        l.push(end(s.b));
        if way & 1 == 1 {
            l.reverse();
        }
        l
    }

    pub fn points(&self, way: u32) -> Vec<Point> {
        self.line(way).iter().map(|p| p.0.point()).collect()
    }

    /// Whether a sign forbids to go from one way into another.
    pub fn may_turn(&self, from: u32, into: u32, by: crate::By) -> bool {
        let n = self.end(from);
        if !self.nodes[n as usize].turns || by.is_foot() || by == crate::By::Transit {
            return true;
        }
        let Some(l) = self.turns.get(&n) else { return true };
        let (p, q) = (self.beside_end(from), self.beside_end(into ^ 1));
        let (mut must, mut this) = (false, false);
        for t in l
            .iter()
            .filter(|t| t.from == p && !(by.is_bike() && t.not_for_bikes) && !(!by.is_bike() && t.not_for_cars))
        {
            if t.only {
                must = true;
                this |= t.to == q;
            } else if t.to == q {
                return false;
            }
        }
        this || !must
    }

    fn squares(l: &[(Spot, i16)], mut on: impl FnMut((i32, i32))) {
        for w in l.windows(2) {
            let (a, b) = (w[0].0, w[1].0);
            let (dx, dy) = (a.east_to(b), b.y - a.y);
            let n = (dx.abs().max(dy.abs()) / SQUARE + 1) as i64;
            let mut last = None;
            for i in 0..=n {
                let p = Spot {
                    x: a.x + (dx as i64 * i / n) as i32,
                    y: a.y + (dy as i64 * i / n) as i32,
                }
                .tidy();
                let k = (p.x / SQUARE, p.y / SQUARE);
                if last != Some(k) {
                    last = Some(k);
                    on(k);
                }
            }
        }
    }

    /// The streets that come within some metres of a point, among those that are here.
    pub fn close(&mut self, p: Spot, metres: f64) -> Vec<u32> {
        for i in self.in_grid..self.streets.len() {
            let l = self.line(i as u32 * 2);
            let grid = &mut self.grid;
            Self::squares(&l, |k| {
                let v = grid.entry(k).or_default();
                if v.last() != Some(&(i as u32)) {
                    v.push(i as u32);
                }
            });
        }
        self.in_grid = self.streets.len();
        let dy = (metres / 0.110_574) as i32 / SQUARE + 1;
        let dx = ((metres / 0.111_320 / p.lat().to_radians().cos().max(0.02)) as i32 / SQUARE + 1).min(2000);
        let (x, y) = (p.x / SQUARE, p.y / SQUARE);
        let round = super::file::ROUND / SQUARE;
        let mut out = vec![];
        for j in y - dy..=y + dy {
            for i in x - dx..=x + dx {
                if let Some(l) = self.grid.get(&(i.rem_euclid(round), j)) {
                    out.extend(l);
                }
            }
        }
        out.sort_unstable();
        out.dedup();
        out
    }
}

pub struct Around<'a> {
    links: &'a [(u32, u32)],
    next: u32,
}

impl Iterator for Around<'_> {
    type Item = u32;
    #[inline]
    fn next(&mut self) -> Option<u32> {
        let (street, next) = *self.links.get(self.next as usize)?;
        self.next = next;
        Some(street)
    }
}

fn ball(at: Spot) -> [f32; 3] {
    // The smallest radius with which no straight line is longer than `Spot::metres_to` says.
    const R: f64 = 6_334_000.0;
    let (x, y) = (at.lon().to_radians(), at.lat().to_radians());
    [
        (R * y.cos() * x.cos()) as f32,
        (R * y.cos() * x.sin()) as f32,
        (R * y.sin()) as f32,
    ]
}

#[inline]
pub fn straight(a: &[f32; 3], b: &[f32; 3]) -> f32 {
    let (x, y, z) = (a[0] - b[0], a[1] - b[1], a[2] - b[2]);
    (x * x + y * y + z * z).sqrt()
}

/// How much a line of heights in quarter metres goes up and down, in decimetres. The heights shake a little, so only what is
/// more than a slope of 1 in 100 counts.
fn climb(heights: impl Iterator<Item = i16>, long: f64) -> (u16, u16) {
    let mut last: Option<i32> = None;
    let (mut up, mut down, mut end) = (0i32, 0i32, 0i32);
    for h in heights.filter(|&h| h != NO_HEIGHT).map(|h| h as i32) {
        match last {
            Some(l) if h > l + 12 => up += h - l,
            Some(l) if h < l - 12 => down += l - h,
            Some(_) => {
                end = h;
                continue;
            }
            None => {}
        }
        last = Some(h);
        end = h;
    }
    // What is left at the end counts too, so that a long slope of many short streets is not lost.
    let rest = end - last.unwrap_or(end);
    up += rest.max(0);
    down += (-rest).max(0);
    let less = |v: i32| (v as f64 * 2.5 - if v > 0 { long * 0.1 } else { 0.0 }).clamp(0.0, 65_000.0) as u16;
    (less(up), less(down))
}
