//! The streets around, loaded cell by cell while the search looks at them.
use crate::file::{Point, RouteFile, Street, Turn};
use crate::tags::Words;
use crate::travel::{way, By, Way, Wish};
use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashMap};
use std::io::Result;
use std::path::{Path, PathBuf};

type Cell = (i32, i32, i32);

pub struct Network {
    folder: PathBuf,
    files: HashMap<String, Option<RouteFile>>,
    pub words: Words,
    pub streets: Vec<Street>,
    /// The streets that start or end at a crossing.
    at: HashMap<Point, Vec<u32>>,
    turns: HashMap<Point, Vec<Turn>>,
    elsewhere: HashMap<Point, Vec<Point>>,
    read: HashMap<Cell, ()>,
    ways: HashMap<(usize, By, Wish), Way>,
}

/// One street of a found way.
#[derive(Clone, Copy, Debug)]
pub struct Step {
    pub street: u32,
    pub back: bool,
}

#[derive(Debug)]
pub struct Found {
    pub steps: Vec<Step>,
    pub metres: f64,
    pub seconds: f64,
    pub climb: f64,
    pub line: Vec<(f64, f64)>,
    pub looked_at: usize,
}

impl Network {
    pub fn new(folder: &Path) -> Self {
        Self {
            folder: folder.into(),
            files: HashMap::new(),
            words: Words::streets(),
            streets: vec![],
            at: HashMap::new(),
            turns: HashMap::new(),
            elsewhere: HashMap::new(),
            read: HashMap::new(),
            ways: HashMap::new(),
        }
    }

    /// Makes sure that the streets around a point are here. A file that is not saved is simply empty country.
    fn need(&mut self, p: Point) -> Result<()> {
        let name = RouteFile::name(p);
        if !self.files.contains_key(&name) {
            let path = self.folder.join(&name);
            let f = if path.exists() {
                Some(RouteFile::open(&path)?)
            } else {
                None
            };
            self.files.insert(name.clone(), f);
        }
        let Some(Some(f)) = self.files.get_mut(&name) else {
            return Ok(());
        };
        let c = f.cell_of(p);
        if self.read.insert((f.cells, c.0, c.1), ()).is_some() {
            return Ok(());
        }
        let cell = f.cell(c)?;
        for s in cell.streets {
            let i = self.streets.len() as u32;
            self.at.entry(s.a).or_default().push(i);
            if s.a != s.b {
                self.at.entry(s.b).or_default().push(i);
            }
            self.streets.push(s);
        }
        for (p, t) in cell.turns {
            self.turns.entry(p).or_default().push(t);
        }
        for (p, q) in cell.elsewhere {
            self.elsewhere.entry(p).or_default().push(q);
        }
        Ok(())
    }

    /// All streets at a crossing, also those kept in the next cell.
    fn arrive(&mut self, p: Point) -> Result<()> {
        self.need(p)?;
        if let Some(l) = self.elsewhere.remove(&p) {
            for q in l {
                self.need(q)?;
            }
        }
        Ok(())
    }

    fn way(&mut self, street: u32, by: By, wish: Wish) -> Way {
        let tags = &self.streets[street as usize].tags;
        let key = (std::rc::Rc::as_ptr(tags) as usize, by, wish);
        *self
            .ways
            .entry(key)
            .or_insert_with(|| way(&self.words, tags, by, wish))
    }

    /// The nearest crossings that this way of moving can use, within about 3 km. Several, because the very nearest
    /// one may be on a street that leads nowhere for a car or a bicycle.
    pub fn nearest(&mut self, p: Point, by: By) -> Result<Vec<Point>> {
        let mut out = vec![];
        for dx in -1..=1 {
            for dy in -1..=1 {
                self.need(Point {
                    x: p.x + dx * 31_250,
                    y: p.y + dy * 31_250,
                })?;
            }
        }
        let mut near: Vec<(u64, Point)> = self
            .at
            .keys()
            .map(|&q| (p.metres_to(q) as u64, q))
            .filter(|d| d.0 < 3000)
            .collect();
        near.sort_unstable();
        for (_, q) in near {
            for s in self.at[&q].clone() {
                let w = self.way(s, by, Wish::Fast);
                let x = &self.streets[s as usize];
                if (x.a == q && w.along > 0.0) || (x.b == q && w.against > 0.0) {
                    out.push(q);
                    break;
                }
            }
            if out.len() == 12 {
                break;
            }
        }
        Ok(out)
    }

    fn metres(&self, s: u32) -> f64 {
        let s = &self.streets[s as usize];
        let mut d = 0.0;
        let mut p = s.a;
        for &(q, _) in &s.bends {
            d += p.metres_to(q);
            p = q;
        }
        d + p.metres_to(s.b)
    }

    /// The point of a street next to its end `back` ? a : b, seen from inside.
    fn beside(&self, s: Step, end: bool) -> Point {
        let x = &self.streets[s.street as usize];
        if s.back != end {
            x.bends.last().map(|b| b.0).unwrap_or(x.a)
        } else {
            x.bends.first().map(|b| b.0).unwrap_or(x.b)
        }
    }

    fn may_turn(&self, at: Point, from: Point, to: Point, by: By) -> bool {
        let Some(l) = self.turns.get(&at) else {
            return true;
        };
        let (mut must, mut this, mut not) = (false, false, false);
        for t in l.iter().filter(|t| {
            t.from == from
                && !(by == By::Bike && t.not_for_bikes)
                && !(by == By::Car && t.not_for_cars)
        }) {
            must |= t.only;
            if t.to == to {
                if t.only {
                    this = true
                } else {
                    not = true
                }
            }
        }
        by == By::Walk || this || !(must || not)
    }

    /// The best way from one point to another, or nothing. The search runs over streets, not crossings, so that
    /// forbidden turns and the time that a turn takes are right.
    pub fn find(&mut self, from: Point, to: Point, by: By, wish: Wish) -> Result<Option<Found>> {
        let (starts, goals) = (self.nearest(from, by)?, self.nearest(to, by)?);
        if starts.is_empty() || goals.is_empty() {
            return Ok(None);
        }
        // The few metres to the street are walked, slowly, so that a nearer one is better.
        let foot = |p: Point, q: Point| p.metres_to(q) as f32 * 1.5;
        // The least cost for a metre, so that the search never misses the best way.
        let least = match (by, wish) {
            (By::Car, Wish::Fast) => 3.6 / 104.0,
            (By::Bike, Wish::Fast) => 3.6 / 19.0,
            (By::Walk, Wish::Fast) => 3.6 / 8.0,
            (_, Wish::Short) => 3.6 / 20.0,
            (By::Car, _) => 3.6 / 104.0,
            (By::Bike, _) => 0.6 * 3.6 / 19.0,
            _ => 0.6 * 3.6 / 8.0,
        };
        let mut best: HashMap<u32, (f32, u32)> = HashMap::new();
        let mut open = BinaryHeap::new();
        let mut looked = 0;
        // On a long way the search leans towards the goal. The way may then be a little longer than the very best.
        let far = from.metres_to(to);
        let least = least
            * if far > 20_000.0 {
                1.0 + ((far - 20_000.0) / 100_000.0).min(1.0) as f32 * 0.55
            } else {
                1.0
            };
        // The first states are the starting points: from FIRST up.
        const FIRST: u32 = u32::MAX - 16;
        for (i, &s) in starts.iter().enumerate() {
            let c = foot(from, s);
            open.push((
                Reverse(((c + s.metres_to(to) as f32 * least) * 100.0) as u64),
                FIRST + i as u32,
                c.to_bits(),
            )); // the cost as bits: they sort like the number
        }
        let mut last: Option<(f32, u32)> = None;
        if starts[0] == goals[0] {
            return Ok(Some(Found {
                steps: vec![],
                metres: 0.0,
                seconds: 0.0,
                climb: 0.0,
                line: vec![],
                looked_at: 0,
            }));
        }
        while let Some((_, state, cost)) = open.pop() {
            let cost = f32::from_bits(cost);
            if last.map(|l| cost >= l.0).unwrap_or(false) {
                break;
            }
            let here = if state >= FIRST {
                starts[(state - FIRST) as usize]
            } else {
                if best.get(&state).map(|b| cost > b.0 + 1e-3).unwrap_or(false) {
                    continue;
                }
                let s = &self.streets[(state >> 1) as usize];
                if state & 1 == 1 {
                    s.a
                } else {
                    s.b
                }
            };
            looked += 1;
            if state < FIRST && goals.contains(&here) {
                let c = cost + foot(here, to);
                if last.map(|l| c < l.0).unwrap_or(true) {
                    last = Some((c, state));
                }
            }
            self.arrive(here)?;
            let came = (state < FIRST).then_some(Step {
                street: state >> 1,
                back: state & 1 == 1,
            });
            for n in 0..self.at.get(&here).map(Vec::len).unwrap_or(0) {
                let i = self.at[&here][n];
                let (a, b) = {
                    let s = &self.streets[i as usize];
                    (s.a, s.b)
                };
                let w = self.way(i, by, wish);
                for back in [false, true] {
                    let pace = if back { w.against } else { w.along };
                    if pace <= 0.0 || (if back { b } else { a }) != here {
                        continue;
                    }
                    let step = Step { street: i, back };
                    let mut c = cost + self.metres(i) as f32 * pace * w.along_feels;
                    if let Some(came) = came {
                        if came.street == i && by != By::Walk {
                            continue; // no turning around in the street
                        }
                        let (p, q) = (self.beside(came, true), self.beside(step, false));
                        if !self.may_turn(here, p, q, by) {
                            continue;
                        }
                        if by != By::Walk && self.at[&here].len() > 2 {
                            let bend = turn(p, here, q).abs();
                            c += if bend > 50.0 {
                                6.0
                            } else if bend > 20.0 {
                                2.0
                            } else {
                                0.0
                            } + if w.big && by == By::Car { 1.5 } else { 0.0 };
                        }
                    }
                    let next = i << 1 | back as u32;
                    if best.get(&next).map(|b| c < b.0).unwrap_or(true) {
                        best.insert(next, (c, state));
                        let end = if back { a } else { b };
                        let guess = c + end.metres_to(to) as f32 * least;
                        if last.map(|l| guess >= l.0).unwrap_or(false) {
                            continue;
                        }
                        open.push((Reverse((guess * 100.0) as u64), next, c.to_bits()));
                    }
                }
            }
        }
        let Some((_, mut s)) = last else {
            return Ok(None);
        };
        let mut steps = vec![];
        loop {
            steps.push(Step {
                street: s >> 1,
                back: s & 1 == 1,
            });
            match best.get(&s) {
                Some(&(_, p)) if p < FIRST => s = p,
                _ => break,
            }
        }
        steps.reverse();
        Ok(Some(self.finish(steps, by, looked)))
    }

    fn finish(&mut self, steps: Vec<Step>, by: By, looked_at: usize) -> Found {
        let (mut metres, mut seconds, mut climb, mut line, mut h) = (0.0, 0.0, 0.0, vec![], None);
        for &st in &steps {
            let w = self.way(st.street, by, Wish::Fast);
            let m = self.metres(st.street);
            metres += m;
            seconds += m * if st.back { w.against } else { w.along } as f64;
            let s = &self.streets[st.street as usize];
            let mut l: Vec<(Point, i32)> = std::iter::once((s.a, s.height_a))
                .chain(s.bends.iter().copied())
                .collect();
            l.push((s.b, crate::file::NO_HEIGHT));
            if st.back {
                l.reverse();
            }
            for (p, e) in l {
                // Heights shake a little; only a real rise counts.
                let known = (e != crate::file::NO_HEIGHT).then_some(e as f64 / 4.0);
                if let Some(e) = known {
                    match h {
                        Some(o) if e > o + 3.0 => {
                            climb += e - o;
                            h = Some(e)
                        }
                        Some(o) if e < o => h = Some(e),
                        None => h = Some(e),
                        _ => {}
                    }
                }
                if line.last() != Some(&(p.lon(), p.lat())) {
                    line.push((p.lon(), p.lat()));
                }
            }
        }
        Found {
            steps,
            metres,
            seconds,
            climb,
            line,
            looked_at,
        }
    }

    /// Seconds to every crossing within a limit: how far can I get?
    pub fn reach(&mut self, from: Point, by: By, limit: f32) -> Result<HashMap<Point, f32>> {
        let mut best = HashMap::new();
        let Some(&start) = self.nearest(from, by)?.first() else {
            return Ok(best);
        };
        let mut open = BinaryHeap::from([(Reverse(0u64), start, 0u32)]);
        while let Some((_, p, c)) = open.pop() {
            let c = f32::from_bits(c);
            if best.get(&p).map(|&b| b < c).unwrap_or(false) {
                continue;
            }
            best.entry(p).or_insert(c);
            self.arrive(p)?;
            for i in self.at.get(&p).cloned().unwrap_or_default() {
                let w = self.way(i, by, Wish::Fast);
                let (a, b) = {
                    let s = &self.streets[i as usize];
                    (s.a, s.b)
                };
                for (pace, end) in [(w.along, b), (w.against, a)] {
                    if pace <= 0.0 || end == p {
                        continue;
                    }
                    let d = c + self.metres(i) as f32 * pace;
                    if d <= limit && best.get(&end).map(|&o| d < o).unwrap_or(true) {
                        best.insert(end, d);
                        open.push((Reverse((d * 100.0) as u64), end, d.to_bits()));
                    }
                }
            }
        }
        Ok(best)
    }
}

/// How far the way bends at `b`, in degrees. Right is more than 0.
pub fn turn(a: Point, b: Point, c: Point) -> f64 {
    let k = b.lat().to_radians().cos();
    let dir = |p: Point, q: Point| {
        ((q.x - p.x) as f64 * k)
            .atan2((q.y - p.y) as f64)
            .to_degrees()
    };
    (dir(b, c) - dir(a, b) + 540.0).rem_euclid(360.0) - 180.0
}
