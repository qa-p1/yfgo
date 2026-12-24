//! How far somebody gets: every street with the minute it is reached, and an edge around them all.
use super::charge::{Car, Drain, Weather};
use super::cost::{Profile, Vehicle, Wish};
use super::file::Spot;
use super::find::{self, Ask, Snap};
use super::net::QuickMap;
use super::Roads;
use crate::{By, Point, Result, Stop};
use std::sync::Arc;

/// A street that is reached, or the part of it that is.
#[derive(Clone, Debug, PartialEq)]
pub struct Reached {
    pub line: Vec<Point>,
    /// What it takes to its first and to its last point: seconds, or units of energy.
    pub from: f32,
    pub to: f32,
}

#[derive(Clone, Debug, Default)]
pub struct Reach {
    pub limit: f32,
    pub streets: Vec<Reached>,
    /// Metres of all streets that are reached.
    pub metres: f64,
    /// Points of the streets by small squares, for asking about one place.
    near: QuickMap<(i32, i32), Vec<(Point, f32)>>,
    walk: f32,
}

/// About 110 m.
const SQUARE: f64 = 0.001;

impl Reach {
    /// What it takes to a place beside the reached streets. Nothing when it is not reached.
    pub fn at(&self, p: Point) -> Option<f32> {
        let (x, y) = ((p.0 / SQUARE).floor() as i32, (p.1 / SQUARE).floor() as i32);
        let wide = (1.0 / p.1.to_radians().cos().max(0.1)).ceil() as i32;
        let mut best: Option<f32> = None;
        for i in x - wide..=x + wide {
            for j in y - 1..=y + 1 {
                for &(q, c) in self.near.get(&(i, j)).map(Vec::as_slice).unwrap_or_default() {
                    let c = c + crate::metres(p, q) as f32 * self.walk;
                    if c <= self.limit && best.is_none_or(|b| c < b) {
                        best = Some(c);
                    }
                }
            }
        }
        best
    }

    /// The edge of what is reached within a limit, as closed lines: outer ones, and holes where nothing is reached. `steps` is
    /// how many squares the longer side is cut into.
    pub fn edge(&self, limit: f32, steps: usize) -> Vec<Vec<Point>> {
        let mut pts: Vec<Point> = vec![];
        for s in self.streets.iter().filter(|s| s.from.min(s.to) <= limit) {
            let along = super::along(&s.line);
            let all = along.last().copied().unwrap_or(0.0).max(1e-9);
            let mut m = 0.0;
            super::cost::walk(&s.line, 40.0, |p| {
                // Even steps are near enough to tell the part.
                let t = (m / all).min(1.0) as f32;
                if s.from + (s.to - s.from) * t <= limit {
                    pts.push(p);
                }
                m += 40.0;
            });
        }
        let Some(b) = crate::Bounds::of(&pts) else {
            return vec![];
        };
        let k = b.middle().1.to_radians().cos().max(0.05);
        let (w, h) = ((b.east - b.west) * k, b.north - b.south);
        let step = (w.max(h) / steps.clamp(8, 400) as f64).max(0.0006);
        // Each point fills the squares around it, so that streets grow together to one area.
        let (nx, ny) = ((w / step) as usize + 7, (h / step) as usize + 7);
        let mut on = vec![false; nx * ny];
        for p in &pts {
            let (x, y) = (
                ((p.0 - b.west) * k / step + 3.0) as usize,
                ((p.1 - b.south) / step + 3.0) as usize,
            );
            for (i, j) in [(0, 0), (1, 0), (0, 1), (2, 1), (1, 2), (1, 1)] {
                let c = (y + j - 1) * nx + x + i - 1;
                if let Some(o) = on.get_mut(c) {
                    *o = true;
                }
            }
        }
        let at = |x: usize, y: usize| x < nx && y < ny && on[y * nx + x];
        // The edges between full and empty squares, each with the full one on its left, joined end to end.
        let mut next: QuickMap<(i32, i32), Vec<(i32, i32)>> = QuickMap::default();
        for y in 0..ny {
            for x in 0..nx {
                if !at(x, y) {
                    continue;
                }
                let (i, j) = (x as i32, y as i32);
                let empty = |dx: i32, dy: i32| {
                    let (a, b) = (i + dx, j + dy);
                    a < 0 || b < 0 || !at(a as usize, b as usize)
                };
                if empty(0, -1) {
                    next.entry((i, j)).or_default().push((i + 1, j));
                }
                if empty(1, 0) {
                    next.entry((i + 1, j)).or_default().push((i + 1, j + 1));
                }
                if empty(0, 1) {
                    next.entry((i + 1, j + 1)).or_default().push((i, j + 1));
                }
                if empty(-1, 0) {
                    next.entry((i, j + 1)).or_default().push((i, j));
                }
            }
        }
        let mut starts: Vec<(i32, i32)> = next.keys().copied().collect();
        starts.sort_unstable();
        let mut out = vec![];
        for s in starts {
            while next.get(&s).is_some_and(|l| !l.is_empty()) {
                let mut ring = vec![];
                let mut p = s;
                while let Some(q) = next.get_mut(&p).and_then(Vec::pop) {
                    ring.push(p);
                    p = q;
                    if p == s {
                        break;
                    }
                }
                if ring.len() < 8 {
                    continue; // a hole of one or two squares is nothing
                }
                // The middle of each edge makes it softer.
                let n = ring.len();
                let origin = (b.west, b.south);
                let mut l: Vec<Point> = (0..n)
                    .map(|i| {
                        let (a, c) = (ring[i], ring[(i + 1) % n]);
                        let (x, y) = ((a.0 + c.0) as f64 / 2.0 - 3.0, (a.1 + c.1) as f64 / 2.0 - 3.0);
                        (origin.0 + x * step / k, origin.1 + y * step)
                    })
                    .collect();
                l.push(l[0]);
                out.push(l);
            }
        }
        out
    }
}

impl Roads {
    /// Every street that is reached within so many seconds.
    pub fn reach(&mut self, from: Point, by: By, limit: f32) -> Result<Reach> {
        self.reach_with(from, by, Wish::Fast, limit, &Stop::new())
    }

    pub fn reach_with(&mut self, from: Point, by: By, wish: Wish, limit: f32, stop: &Stop) -> Result<Reach> {
        let mut p = Profile::new(by, wish);
        // Seconds are counted, not what they feel like.
        p.wish = if wish == Wish::NoSteps { wish } else { Wish::Fast };
        let top = match by {
            By::Car | By::Motorbike => 17.0,
            b if b.is_foot() || b == By::Transit => 1.4,
            _ => 5.5,
        };
        self.spread(from, p, limit, limit as f64 * top, stop)
    }

    /// Every street that today's charge or tank reaches, there and back when that is asked for. `units` is what may be used.
    pub fn range(
        &mut self,
        from: Point,
        vehicle: &Vehicle,
        units: f32,
        weather: Weather,
        there_and_back: bool,
        stop: &Stop,
    ) -> Result<Reach> {
        let by = if vehicle.kind == super::VehicleKind::Motorbike {
            By::Motorbike
        } else {
            By::Car
        };
        let mut p = Profile::new(by, Wish::Fast);
        p.vehicle = Some(vehicle.clone());
        p.energy = Some(Arc::new(Drain {
            car: Car::of(vehicle),
            weather,
            there_and_back,
        }));
        self.spread(from, p, units, 0.0, stop)
    }

    fn spread(&mut self, from: Point, mut p: Profile, limit: f32, near: f64, stop: &Stop) -> Result<Reach> {
        self.fresh();
        let snaps = self.snaps(&mut p, from)?;
        // Everything inside the circle at once.
        let near = near.min(12_000.0);
        if near > 0.0 {
            let m = Spot::of(from);
            let (dx, dy) = (
                (near / 0.111_32 / m.lat().to_radians().cos().max(0.05)) as i32,
                (near / 0.110_574) as i32,
            );
            let low = Spot {
                x: m.x - dx,
                y: m.y - dy,
            }
            .tidy();
            let high = Spot {
                x: m.x + dx,
                y: m.y + dy,
            }
            .tidy();
            self.net.need_all(low, high, |q| q.metres_to(m) < near);
        }
        let ask = Ask { stop, heading: None };
        let mut done: Vec<(u32, f32)> = vec![];
        let long = limit > 0.0 && p.energy.is_some();
        // A long range is told by its large streets, or it would read a whole country.
        find::spread(
            &mut self.net,
            &mut p,
            &mut self.room,
            &snaps,
            limit,
            long,
            &ask,
            &mut |_, w, c| {
                done.push((w, c));
                true
            },
        )?;
        let mut r = Reach {
            limit,
            walk: if p.energy.is_some() { 0.0 } else { 1.3 },
            ..Default::default()
        };
        // Both directions of a street are one, with the better number at each end.
        let mut both: QuickMap<u32, [f32; 2]> = QuickMap::default();
        for &(w, c) in &done {
            let own = p.cost(&self.net, w);
            let first = snaps.iter().find(|s| s.street == w >> 1);
            let begin = match first {
                Some(s) => {
                    let rest = if w & 1 == 0 { 1.0 - s.part } else { s.part };
                    (c - own * rest).max(0.0)
                }
                None => (c - own).max(0.0),
            };
            let e = both.entry(w >> 1).or_insert([f32::INFINITY; 2]);
            let (a, b) = if w & 1 == 0 { (0, 1) } else { (1, 0) };
            if first.is_none() {
                e[a] = e[a].min(begin);
            }
            e[b] = e[b].min(c);
        }
        let mut list: Vec<(u32, [f32; 2])> = both.into_iter().collect();
        list.sort_unstable_by_key(|x| x.0);
        for (s, e) in list {
            let line = self.net.points(s * 2);
            let long = self.net.streets[s as usize].long as f64;
            if let Some(x) = snaps.iter().find(|x| x.street == s) {
                self.part(&mut r, &line, x, e, limit, long);
                continue;
            }
            let (a, b) = (e[0], e[1]);
            if a.min(b) > limit {
                continue;
            }
            if a.max(b) <= limit {
                r.metres += long;
                r.add(line, a, b);
                continue;
            }
            // Only the part from the near end.
            let own = p.cost(&self.net, s * 2 + (b < a) as u32);
            if !own.is_finite() || own <= 0.0 {
                continue;
            }
            let part = ((limit - a.min(b)) / own).clamp(0.0, 1.0);
            let mut l = line;
            if b < a {
                l.reverse();
            }
            let l = first_part(&l, part as f64);
            r.metres += long * part as f64;
            r.add(l, a.min(b), limit);
        }
        Ok(r)
    }

    /// The street where somebody stands is reached from its middle.
    fn part(&self, r: &mut Reach, line: &[Point], x: &Snap, e: [f32; 2], limit: f32, long: f64) {
        let off = if r.walk > 0.0 { x.off * 1.3 } else { 0.0 };
        for (side, c) in e.into_iter().enumerate() {
            if !c.is_finite() || c <= off {
                continue;
            }
            let mut l = line.to_vec();
            let part = if side == 0 { x.part } else { 1.0 - x.part } as f64;
            // From the end to the middle, then turned around, so that it begins where the person is.
            if side == 1 {
                l.reverse();
            }
            let mut l = first_part(&l, part);
            l.reverse();
            let all = c - off;
            let share = ((limit - off) / all).clamp(0.0, 1.0);
            let l = first_part(&l, share as f64);
            r.metres += long * part * share as f64;
            r.add(l, off, off + all * share);
        }
    }
}

impl Reach {
    fn add(&mut self, line: Vec<Point>, from: f32, to: f32) {
        if line.len() < 2 {
            return;
        }
        let all: f64 = line
            .windows(2)
            .map(|w| crate::metres(w[0], w[1]))
            .sum::<f64>()
            .max(1e-9);
        let mut m = 0.0;
        let near = &mut self.near;
        super::cost::walk(&line, 30.0, |q| {
            let t = (m / all).min(1.0) as f32;
            m += 30.0;
            let k = ((q.0 / SQUARE).floor() as i32, (q.1 / SQUARE).floor() as i32);
            near.entry(k).or_default().push((q, from + (to - from) * t));
        });
        self.streets.push(Reached { line, from, to });
    }
}

/// The first part of a line, by its share from 0 to 1.
fn first_part(l: &[Point], part: f64) -> Vec<Point> {
    let all: f64 = l.windows(2).map(|w| crate::metres(w[0], w[1])).sum();
    let want = all * part.clamp(0.0, 1.0);
    let mut out = vec![l[0]];
    let mut m = 0.0;
    for w in l.windows(2) {
        let d = crate::metres(w[0], w[1]);
        if m + d >= want {
            let t = if d > 0.0 { (want - m) / d } else { 0.0 };
            out.push((w[0].0 + crate::lon(w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t));
            break;
        }
        out.push(w[1]);
        m += d;
    }
    out
}
