//! What a person wants to keep: a finger line, a circle, a band along a way, countries. And which pieces of the map touch it.
use crate::area::format::{first, number};
use crate::mvt::world;
use crate::{bearing, go, metres, Point, EARTH};
use serde::{Deserialize, Serialize};
use std::f64::consts::PI;
use std::ops::Range;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase", tag = "is")]
pub enum Shape {
    /// A line drawn with a finger, closed by itself. Everything it goes around is inside, also where it crosses itself.
    Line {
        points: Vec<Point>,
    },
    /// Borders of a country or a state: outer lines and holes in any order.
    Borders {
        rings: Vec<Vec<Point>>,
    },
    Circle {
        at: Point,
        metres: f64,
    },
    /// So many metres to both sides of a way, and wider at each stop.
    Band {
        line: Vec<Point>,
        metres: f64,
        stops: Vec<(Point, f64)>,
    },
    /// All of these together.
    List {
        shapes: Vec<Shape>,
    },
    /// The same shape, but with less detail than the rest.
    Shallow {
        shape: Box<Shape>,
        deepest: u8,
    },
}

/// A closed line in the flat world, from 0 to 1. It may go a little over both sides, for shapes over 180 degrees.
struct Flat {
    edges: Vec<[(f64, f64); 2]>,
    /// The edges that a level line at this height may cross, by strips of the height.
    strips: Vec<Vec<u32>>,
    top: f64,
    strip: f64,
    /// Everything that the line goes around counts, not only what it goes around an odd number of times.
    round: bool,
}

/// A part of a shape that is ready for asking.
enum Part {
    Flat(Flat),
    /// Pieces of a line with a distance around each, all in the flat world.
    Tubes(Vec<([(f64, f64); 2], f64)>),
}

impl Shape {
    pub fn square(west: f64, south: f64, east: f64, north: f64) -> Self {
        // Steps are short, because of two ways between two points the shorter one is taken.
        let wide = if west <= east { east - west } else { east - west + 360.0 };
        let n = (wide / 90.0).ceil().max(1.0) as usize;
        let x = |i: usize| west + wide * i as f64 / n as f64;
        Shape::Line {
            points: (0..=n)
                .map(|i| (x(i), south))
                .chain((0..=n).rev().map(|i| (x(i), north)))
                .collect(),
        }
    }

    pub fn has(&self, p: Point) -> bool {
        match self {
            Shape::Circle { at, metres: m } => metres(*at, p) <= *m,
            Shape::Band { line, metres: m, stops } => {
                crate::nearest_on(line, p).is_some_and(|n| n.0 <= *m)
                    || stops.iter().any(|s| metres(s.0, p) <= s.1.max(*m))
            }
            Shape::List { shapes } => shapes.iter().any(|s| s.has(p)),
            Shape::Shallow { shape, .. } => shape.has(p),
            Shape::Line { .. } | Shape::Borders { .. } => {
                let w = world(p);
                self.parts(1).iter().any(|(p, _)| match p {
                    Part::Flat(f) => [-1.0, 0.0, 1.0].iter().any(|d| f.inside((w.0 + d, w.1))),
                    Part::Tubes(_) => false,
                })
            }
        }
    }

    /// Closed lines around it, for parts that only know lines, such as the route files. A circle has 96 corners, a band is
    /// a row of circles and boxes.
    pub fn rings(&self) -> Vec<Vec<Point>> {
        let circle = |at: Point, r: f64| (0..32).map(|i| go(at, i as f64 * 11.25, r)).collect::<Vec<_>>();
        match self {
            Shape::Line { points } => vec![points.clone()],
            Shape::Borders { rings } => rings.clone(),
            Shape::Circle { at, metres } => {
                vec![(0..96)
                    .map(|i| go(*at, i as f64 * 3.75, metres / (PI / 96.0).cos()))
                    .collect()]
            }
            Shape::Band { line, metres: m, stops } => {
                let mut out: Vec<Vec<Point>> = line
                    .windows(2)
                    .filter(|w| w[0] != w[1])
                    .map(|w| {
                        let b = bearing(w[0], w[1]);
                        [(w[0], -90.0), (w[1], -90.0), (w[1], 90.0), (w[0], 90.0)]
                            .iter()
                            .map(|(p, t)| go(*p, b + t, *m))
                            .collect()
                    })
                    .collect();
                out.extend(line.iter().map(|&p| circle(p, *m)));
                out.extend(stops.iter().map(|s| circle(s.0, s.1.max(*m))));
                out
            }
            Shape::List { shapes } => shapes.iter().flat_map(Shape::rings).collect(),
            Shape::Shallow { shape, .. } => shape.rings(),
        }
    }

    /// The box around it, `west` more than `east` where it goes over 180 degrees.
    pub fn bounds(&self) -> Option<crate::Bounds> {
        let (mut x, mut y) = ((f64::MAX, f64::MIN), (f64::MAX, f64::MIN));
        let mut put = |p: (f64, f64), r: f64| {
            x = (x.0.min(p.0 - r), x.1.max(p.0 + r));
            y = (y.0.min(p.1 - r), y.1.max(p.1 + r));
        };
        for (p, _) in self.parts(30) {
            match p {
                Part::Flat(f) => f.edges.iter().flatten().for_each(|&p| put(p, 0.0)),
                Part::Tubes(t) => t.iter().for_each(|(e, r)| e.iter().for_each(|&p| put(p, *r))),
            }
        }
        if x.0 > x.1 {
            return None;
        }
        let north = crate::mvt::unworld((0.0, y.0.max(0.0))).1;
        let south = crate::mvt::unworld((0.0, y.1.min(1.0))).1;
        let (west, east) = if x.1 - x.0 >= 1.0 {
            (-180.0, 180.0)
        } else {
            (crate::lon(x.0 * 360.0 - 180.0), crate::lon(x.1 * 360.0 - 180.0))
        };
        Some(crate::Bounds {
            west,
            south,
            east,
            north,
        })
    }

    /// Square kilometres, from the pieces that it touches, good to about one percent.
    pub fn km2(&self) -> f64 {
        let Some(b) = self.bounds() else { return 0.0 };
        // The zoom where the shape is about 200 pieces wide.
        let wide = metres((b.west, b.middle().1), b.middle()).max(metres((b.middle().0, b.south), b.middle())) * 2.0;
        let z = (2.0 * PI * EARTH / wide.max(1.0) * 200.0).log2().clamp(6.0, 22.0) as u8;
        // Pieces on the edge count half.
        let (mut sum, parts) = (0.0, self.parts(z));
        for (id, half) in edges_and_insides(&parts, z) {
            let mut n = id.start;
            while n < id.end {
                // A square that is fully inside is one block of numbers. Take blocks at one height together.
                let (_, _, y) = crate::area::format::piece_of(n);
                let side = 2f64.powi(z as i32);
                let la = crate::mvt::unworld((0.0, (y as f64 + 0.5) / side)).1.to_radians();
                let s = 2.0 * PI * EARTH / 1000.0 * la.cos() / side;
                sum += s * s * if half { 0.5 } else { 1.0 };
                n += 1;
            }
        }
        sum
    }

    /// The numbers of all pieces that touch it, as sorted ranges that do not touch each other. A square that lies fully
    /// inside is one range for every deeper zoom, so a whole country takes only some thousand steps.
    pub fn cover(&self, zoom: (u8, u8)) -> Vec<Range<u64>> {
        let mut out = vec![];
        for (p, deepest) in self.parts(zoom.1) {
            let zoom = (zoom.0, zoom.1.min(deepest));
            if zoom.0 <= zoom.1 {
                match &p {
                    Part::Flat(f) => {
                        for shift in [-1.0, 0.0, 1.0] {
                            let all = numbers(f.edges.iter());
                            f.walk(&all, shift, (0, 0, 0), zoom, &mut |r, _| out.push(r));
                        }
                    }
                    Part::Tubes(t) => {
                        for shift in [-1.0, 0.0, 1.0] {
                            let all = numbers(t.iter().map(|(e, _)| e));
                            tubes(t, &all, shift, (0, 0, 0), zoom, &mut |r, _| out.push(r));
                        }
                    }
                }
            }
        }
        join(out)
    }

    fn parts(&self, deepest: u8) -> Vec<(Part, u8)> {
        match self {
            Shape::Line { points } => Flat::new(std::slice::from_ref(points), true)
                .map(|f| (Part::Flat(f), deepest))
                .into_iter()
                .collect(),
            Shape::Borders { rings } => Flat::new(rings, false)
                .map(|f| (Part::Flat(f), deepest))
                .into_iter()
                .collect(),
            Shape::Circle { at, metres } => {
                // The corners lie a little outside, so that the sides do not cut the circle.
                let n = 96;
                let r = metres.clamp(0.0, PI * EARTH * 0.99) / (PI / n as f64).cos();
                let ring: Vec<Point> = (0..n).map(|i| go(*at, i as f64 * 360.0 / n as f64, r)).collect();
                Flat::new(&[ring], true)
                    .map(|f| (Part::Flat(f), deepest))
                    .into_iter()
                    .collect()
            }
            Shape::Band { line, metres, stops } => {
                let mut t = vec![];
                let far = |p: Point, m: f64| m / (2.0 * PI * EARTH * p.1.clamp(-85.0, 85.0).to_radians().cos());
                let mut last: Option<(f64, f64)> = None;
                let mut before: Option<Point> = None;
                for &p in line {
                    // Long steps are cut, because a straight way over the globe is bent on the map.
                    let steps = before.map_or(1, |b| {
                        (crate::metres(b, p) / 100_000.0).ceil().clamp(1.0, 500.0) as usize
                    });
                    for i in 1..=steps {
                        let q = match before {
                            Some(b) if i < steps => go(b, bearing(b, p), crate::metres(b, p) * i as f64 / steps as f64),
                            _ => p,
                        };
                        let mut w = world(q);
                        if let Some(l) = last {
                            w.0 -= (w.0 - l.0).round();
                        }
                        t.push(([last.unwrap_or(w), w], far(q, metres.max(0.0))));
                        last = Some(w);
                    }
                    before = Some(p);
                }
                for (p, m) in stops {
                    let w = world(*p);
                    t.push(([w, w], far(*p, m.max(*metres))));
                }
                vec![(Part::Tubes(t), deepest)]
            }
            Shape::List { shapes } => shapes.iter().flat_map(|s| s.parts(deepest)).collect(),
            Shape::Shallow { shape, deepest: d } => shape.parts(deepest.min(*d)),
        }
    }
}

/// Sorts ranges and joins those that touch.
pub fn join(mut l: Vec<Range<u64>>) -> Vec<Range<u64>> {
    l.sort_unstable_by_key(|r| r.start);
    let mut out: Vec<Range<u64>> = vec![];
    for r in l {
        match out.last_mut() {
            Some(l) if l.end >= r.start => l.end = l.end.max(r.end),
            _ => out.push(r),
        }
    }
    out
}

/// All pieces of one zoom, once each: those fully inside, and those on the edge.
fn edges_and_insides(parts: &[(Part, u8)], z: u8) -> Vec<(Range<u64>, bool)> {
    let (mut full, mut edge) = (vec![], vec![]);
    for (p, _) in parts {
        for shift in [-1.0, 0.0, 1.0] {
            let mut put = |r: Range<u64>, whole: bool| if whole { full.push(r) } else { edge.push(r) };
            match p {
                Part::Flat(f) => {
                    let all: Vec<u32> = (0..f.edges.len() as u32).collect();
                    f.walk(&all, shift, (0, 0, 0), (z, z), &mut put);
                }
                Part::Tubes(t) => {
                    let all: Vec<u32> = (0..t.len() as u32).collect();
                    tubes(t, &all, shift, (0, 0, 0), (z, z), &mut put);
                }
            }
        }
    }
    let full = join(full);
    let has = |n: u64| {
        let i = full.partition_point(|r| r.end <= n);
        full.get(i).is_some_and(|r| r.start <= n)
    };
    let mut out: Vec<(Range<u64>, bool)> = join(edge)
        .into_iter()
        .flatten()
        .filter(|&n| !has(n))
        .map(|n| (n..n + 1, true))
        .collect();
    out.extend(full.into_iter().map(|r| (r, false)));
    out
}

impl Flat {
    fn new(rings: &[Vec<Point>], round: bool) -> Option<Self> {
        let mut edges = vec![];
        for ring in rings.iter().filter(|r| r.len() > 2) {
            let mut l: Vec<(f64, f64)> = Vec::with_capacity(ring.len() + 3);
            for &p in ring.iter().filter(|p| p.0.is_finite() && p.1.is_finite()) {
                let mut w = world(p);
                if let Some(b) = l.last() {
                    // The short way around, so that a line over 180 degrees stays in one piece.
                    w.0 -= (w.0 - b.0).round();
                }
                l.push(w);
            }
            let (Some(&a), Some(&b)) = (l.first(), l.last()) else {
                continue;
            };
            // It went around the whole world: it goes around a pole. Close it along that end of the map.
            let around = (b.0 + (a.0 - b.0 - (a.0 - b.0).round()) - a.0).round();
            if around != 0.0 {
                let end = if l.iter().map(|p| p.1).sum::<f64>() / l.len() as f64 > 0.5 {
                    1.0
                } else {
                    0.0
                };
                l.push((a.0 + around, a.1));
                l.push((a.0 + around, end));
                l.push((a.0, end));
            }
            for (i, &p) in l.iter().enumerate() {
                let q = l[(i + 1) % l.len()];
                if p != q {
                    edges.push([p, q]);
                }
            }
        }
        if edges.is_empty() {
            return None;
        }
        let (mut top, mut end) = (f64::MAX, f64::MIN);
        for p in edges.iter().flatten() {
            top = top.min(p.1);
            end = end.max(p.1);
        }
        let n = (edges.len() / 4).clamp(1, 4096);
        let strip = ((end - top) / n as f64).max(1e-12);
        let mut strips = vec![vec![]; n];
        for (i, e) in edges.iter().enumerate() {
            let (a, b) = (e[0].1.min(e[1].1), e[0].1.max(e[1].1));
            let s = |y: f64| (((y - top) / strip) as usize).min(n - 1);
            (s(a)..=s(b)).for_each(|k| strips[k].push(i as u32));
        }
        Some(Self {
            edges,
            strips,
            top,
            strip,
            round,
        })
    }

    fn inside(&self, p: (f64, f64)) -> bool {
        let k = (p.1 - self.top) / self.strip;
        if k < 0.0 {
            return false;
        }
        let Some(strip) = self.strips.get(k as usize) else {
            return false;
        };
        let (mut around, mut times) = (0i32, 0u32);
        for &i in strip {
            let [a, b] = self.edges[i as usize];
            if (a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 {
                around += if b.1 > a.1 { 1 } else { -1 };
                times += 1;
            }
        }
        if self.round {
            around != 0
        } else {
            times % 2 == 1
        }
    }

    /// `on` gets ranges of numbers, and whether they lie fully inside.
    fn walk(
        &self,
        near: &[u32],
        shift: f64,
        (z, x, y): (u8, u32, u32),
        zoom: (u8, u8),
        on: &mut dyn FnMut(Range<u64>, bool),
    ) {
        let w = 1.0 / (1u64 << z) as f64;
        let (l, t) = (x as f64 * w + shift, y as f64 * w);
        // Only the edges that go through this square matter for the squares in it.
        let crossing: Vec<u32> = near
            .iter()
            .copied()
            .filter(|&i| crosses(self.edges[i as usize], (l, t), w))
            .collect();
        if crossing.is_empty() {
            if self.inside((l + w / 2.0, t + w / 2.0)) {
                full((z, x, y), zoom, on);
            }
            return;
        }
        if z >= zoom.0 {
            let n = number(z, x, y);
            on(n..n + 1, false);
        }
        if z < zoom.1 {
            for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                self.walk(&crossing, shift, (z + 1, 2 * x + i, 2 * y + j), zoom, on);
            }
        }
    }
}

/// The edges that are somewhere. One that is no number would touch every square there is.
fn numbers<'a>(edges: impl Iterator<Item = &'a [(f64, f64); 2]>) -> Vec<u32> {
    edges
        .zip(0..)
        .filter(|(e, _)| e.iter().all(|p| p.0.is_finite() && p.1.is_finite()))
        .map(|(_, i)| i)
        .collect()
}

fn full((z, x, y): (u8, u32, u32), zoom: (u8, u8), on: &mut dyn FnMut(Range<u64>, bool)) {
    for deep in z.max(zoom.0)..=zoom.1 {
        let many = 1u64 << (2 * (deep - z) as u32);
        let n = number(deep, x << (deep - z), y << (deep - z));
        let start = first(deep) + (n - first(deep)) / many * many;
        on(start..start + many, true);
    }
}

fn tubes(
    t: &[([(f64, f64); 2], f64)],
    near: &[u32],
    shift: f64,
    (z, x, y): (u8, u32, u32),
    zoom: (u8, u8),
    on: &mut dyn FnMut(Range<u64>, bool),
) {
    let w = 1.0 / (1u64 << z) as f64;
    let (l, top) = (x as f64 * w + shift, y as f64 * w);
    let touching: Vec<u32> = near
        .iter()
        .copied()
        .filter(|&i| {
            let (e, r) = t[i as usize];
            // Quick first: the box around the tube.
            e[0].0.min(e[1].0) - r <= l + w
                && e[0].0.max(e[1].0) + r >= l
                && e[0].1.min(e[1].1) - r <= top + w
                && e[0].1.max(e[1].1) + r >= top
                && (crosses(e, (l, top), w) || away(e, (l, top), w) <= r)
        })
        .collect();
    if touching.is_empty() {
        return;
    }
    let corners = [(l, top), (l + w, top), (l, top + w), (l + w, top + w)];
    if touching
        .iter()
        .any(|&i| corners.iter().all(|&c| to_edge(t[i as usize].0, c) <= t[i as usize].1))
    {
        return full((z, x, y), zoom, on);
    }
    if z >= zoom.0 {
        let n = number(z, x, y);
        on(n..n + 1, false);
    }
    if z < zoom.1 {
        for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            tubes(t, &touching, shift, (z + 1, 2 * x + i, 2 * y + j), zoom, on);
        }
    }
}

/// How far a point is from a straight line between two others.
fn to_edge([a, b]: [(f64, f64); 2], p: (f64, f64)) -> f64 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let l = dx * dx + dy * dy;
    let t = if l > 0.0 {
        (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / l).clamp(0.0, 1.0)
    } else {
        0.0
    };
    (a.0 + dx * t - p.0).hypot(a.1 + dy * t - p.1)
}

/// How far a square is from a line that does not go through it.
fn away(e: [(f64, f64); 2], (l, t): (f64, f64), w: f64) -> f64 {
    let to_square = |p: (f64, f64)| (p.0.clamp(l, l + w) - p.0).hypot(p.1.clamp(t, t + w) - p.1);
    [(l, t), (l + w, t), (l, t + w), (l + w, t + w)]
        .iter()
        .map(|&c| to_edge(e, c))
        .fold(to_square(e[0]).min(to_square(e[1])), f64::min)
}

/// Does any part of the line go through the square?
fn crosses([a, b]: [(f64, f64); 2], (l, t): (f64, f64), w: f64) -> bool {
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
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_square_may_be_wider_than_half_the_world() {
        let s = Shape::square(-179.0, -60.0, 179.0, 70.0);
        assert!(s.has((0.0, 0.0)) && s.has((-100.0, 40.0)) && s.has((178.0, -50.0)));
        assert!(!s.has((179.9, 0.0)) && !s.has((0.0, 75.0)));
        assert!(s.km2() > 4.2e8 && s.km2() < 5.1e8);
        let over = Shape::square(170.0, -20.0, -170.0, 10.0);
        assert!(over.has((-175.0, 0.0)) && over.has((175.0, 0.0)) && !over.has((0.0, 0.0)));
    }
    use crate::area::format::piece_of;
    use crate::testing::Dice;

    fn many(l: &[Range<u64>]) -> u64 {
        l.iter().map(|r| r.end - r.start).sum()
    }
    fn covers(l: &[Range<u64>], z: u8, p: Point) -> bool {
        let (x, y) = crate::mvt::piece(z, p);
        let n = number(z, x, y);
        l.iter().any(|r| r.contains(&n))
    }

    #[test]
    fn a_triangle_takes_less_than_its_box() {
        let tri = Shape::Line {
            points: vec![(77.0, 28.0), (78.0, 28.0), (77.0, 29.0)],
        }
        .cover((0, 15));
        let all = Shape::square(77.0, 28.0, 78.0, 29.0).cover((0, 15));
        let share = many(&tri) as f64 / many(&all) as f64;
        assert!((0.48..0.56).contains(&share), "{share}");
    }

    #[test]
    fn a_line_that_crosses_itself_keeps_all_it_goes_around() {
        // A figure of eight, then a line that goes twice around the same place.
        let eight = Shape::Line {
            points: vec![(77.0, 28.0), (78.0, 29.0), (78.0, 28.0), (77.0, 29.0)],
        };
        let c = eight.cover((0, 13));
        assert!(covers(&c, 13, (77.1, 28.5)) && covers(&c, 13, (77.9, 28.5)));
        assert!(!covers(&c, 13, (77.5, 28.1)) && !covers(&c, 13, (77.5, 28.9)));
        let a = [(77.0, 28.0), (78.0, 28.0), (78.0, 29.0), (77.0, 29.0)];
        let twice = Shape::Line {
            points: a.iter().chain(&a).copied().collect(),
        };
        assert!(twice.has((77.5, 28.5)) && covers(&twice.cover((0, 13)), 13, (77.5, 28.5)));
    }

    #[test]
    fn a_shape_over_180_degrees_is_small_and_whole() {
        let fiji = Shape::square(178.0, -18.0, -179.0, -16.0);
        let c = fiji.cover((0, 12));
        for x in [178.5, 179.9, -179.9, -179.2] {
            assert!(covers(&c, 12, (x, -17.0)) && fiji.has((x, -17.0)), "{x}");
        }
        assert!(!covers(&c, 12, (0.0, -17.0)) && !fiji.has((0.0, -17.0)) && !fiji.has((177.5, -17.0)));
        let same = Shape::square(10.0, -18.0, 13.0, -16.0).cover((0, 12));
        let share = many(&c) as f64 / many(&same) as f64;
        assert!((0.95..1.05).contains(&share), "{share}");
        let b = fiji.bounds().unwrap();
        assert!((b.west - 178.0).abs() < 1e-6 && (b.east + 179.0).abs() < 1e-6);
    }

    #[test]
    fn the_lines_around_a_shape_hold_all_of_it() {
        let mut r = Dice(5);
        let way = vec![(77.0, 28.0), (77.3, 28.2), (77.3, 28.5)];
        for s in [
            Shape::Circle {
                at: (77.2, 28.6),
                metres: 9_000.0,
            },
            Shape::Band {
                line: way,
                metres: 3_000.0,
                stops: vec![((77.3, 28.5), 9_000.0)],
            },
        ] {
            let l: Vec<Shape> = s.rings().into_iter().map(|points| Shape::Line { points }).collect();
            for _ in 0..500 {
                let p = (r.between(76.8, 77.6), r.between(27.8, 28.8));
                if s.has(p) {
                    // A corner of a circle of 32 sides may cut off a little.
                    assert!(
                        l.iter().any(|l| l.has(p))
                            || !s.has(go(p, 0.0, 60.0))
                            || !s.has(go(p, 90.0, 60.0))
                            || !s.has(go(p, 180.0, 60.0))
                            || !s.has(go(p, 270.0, 60.0))
                    );
                }
            }
        }
    }

    #[test]
    fn a_ring_around_a_pole_keeps_the_pole() {
        let south = Shape::Borders {
            rings: vec![(0..36).map(|i| (i as f64 * 10.0 - 180.0, -70.0)).collect()],
        };
        let c = south.cover((0, 8));
        assert!(covers(&c, 8, (12.0, -80.0)) && covers(&c, 8, (-179.0, -84.0)) && !covers(&c, 8, (12.0, -60.0)));
        let north = Shape::Circle {
            at: (30.0, 89.0),
            metres: 1_000_000.0,
        };
        assert!(covers(&north.cover((0, 8)), 8, (-150.0, 84.0)) && !north.has((30.0, 70.0)));
    }

    #[test]
    fn holes_of_a_country_stay_out() {
        let ring = |x0: f64, x1: f64| vec![(x0, -x1 + 28.0), (x1, -x1 + 28.0), (x1, -x0 + 28.0), (x0, -x0 + 28.0)];
        let africa = Shape::Borders {
            rings: vec![ring(20.0, 30.0), ring(24.0, 26.0)],
        };
        assert!(africa.has((21.0, 1.0)) && !africa.has((25.0, 3.0)));
    }

    #[test]
    fn a_circle_keeps_what_is_near_and_nothing_else() {
        let mut r = Dice(1);
        for at in [(77.2, 28.6), (179.99, 60.0), (-70.0, -52.0)] {
            let s = Shape::Circle { at, metres: 20_000.0 };
            let c = s.cover((0, 14));
            for _ in 0..2_000 {
                let (b, d) = (r.between(0.0, 360.0), r.between(0.0, 60_000.0));
                let p = go(at, b, d);
                if d < 20_000.0 {
                    assert!(covers(&c, 14, p), "{at:?} {b} {d}");
                } else if d > 24_000.0 {
                    assert!(!covers(&c, 14, p), "{at:?} {b} {d}");
                }
            }
            assert!((s.km2() / (PI * 400.0) - 1.0).abs() < 0.02, "{}", s.km2());
        }
    }

    #[test]
    fn a_band_is_wider_at_its_stops() {
        let (delhi, agra) = ((77.2167, 28.6315), (78.0421, 27.1751));
        let s = Shape::Band {
            line: vec![delhi, agra],
            metres: 2_000.0,
            stops: vec![(agra, 8_000.0)],
        };
        let c = s.cover((0, 14));
        let mut r = Dice(2);
        for _ in 0..3_000 {
            let along = go(delhi, bearing(delhi, agra), r.between(20_000.0, 160_000.0));
            let side = r.between(-9_000.0, 9_000.0);
            let p = go(along, bearing(along, agra) + 90.0, side);
            if side.abs() < 1_990.0 {
                assert!(covers(&c, 14, p), "{side}");
            } else if side.abs() > 5_000.0 {
                assert!(!covers(&c, 14, p), "{side}");
            }
        }
        assert!(covers(&c, 14, go(agra, 90.0, 7_500.0)) && s.has(go(agra, 90.0, 7_500.0)));
        let less = Shape::Shallow {
            shape: Box::new(s),
            deepest: 12,
        }
        .cover((0, 14));
        assert!(less.iter().all(|r| piece_of(r.end - 1).0 <= 12) && !less.is_empty());
    }

    #[test]
    fn every_point_inside_any_line_is_covered() {
        let mut r = Dice(8);
        for _ in 0..40 {
            let (cx, cy) = (r.between(-180.0, 180.0), r.between(-60.0, 70.0));
            let points: Vec<Point> = (0..3 + r.below(40))
                .map(|_| (crate::lon(cx + r.between(-2.0, 2.0)), cy + r.between(-2.0, 2.0)))
                .collect();
            let s = Shape::Line { points };
            let c = s.cover((0, 12));
            assert!(c.windows(2).all(|w| w[0].end < w[1].start));
            for _ in 0..200 {
                let p = (crate::lon(cx + r.between(-2.5, 2.5)), cy + r.between(-2.5, 2.5));
                if s.has(p) {
                    assert!(covers(&c, 12, p));
                }
            }
        }
    }

    #[test]
    fn too_little_is_nothing_and_no_crash() {
        assert!(Shape::Line {
            points: vec![(1.0, 1.0)]
        }
        .cover((0, 15))
        .is_empty());
        assert!(Shape::Line {
            points: vec![(f64::NAN, 1.0); 5]
        }
        .cover((0, 15))
        .is_empty());
        assert!(Shape::List { shapes: vec![] }.bounds().is_none());
        let point = Shape::Circle {
            at: (77.0, 28.0),
            metres: 0.0,
        };
        assert!(point.km2() < 0.01);
        Shape::Band {
            line: vec![(77.0, 28.0)],
            metres: 100.0,
            stops: vec![],
        }
        .cover((0, 15));
    }
}
