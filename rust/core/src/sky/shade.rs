//! The shade of buildings: as shapes for the map, and as a share of a street for the shady way.
use crate::area::Shape;
use crate::sky::Angles;
use crate::{go, Point, EARTH};
use i_overlay::core::fill_rule::FillRule;
use i_overlay::float::simplify::SimplifyShape;
use std::collections::HashMap;

/// A shadow is not drawn further than this: with the sun on the horizon it would go around the world.
const FAR: f64 = 1500.0;
/// Side of the squares in which buildings are found, in metres.
const SIDE: f64 = 100.0;

/// The outer line of a building, and from where to where it goes up, in metres above the ground.
#[derive(Clone, Debug, PartialEq)]
pub struct Building {
    pub ring: Vec<Point>,
    pub base: f64,
    pub height: f64,
}

struct Flat {
    ring: Vec<[f64; 2]>,
    base: f64,
    height: f64,
}

/// Buildings of a part of a town, ready to be asked for shade many times.
pub struct Buildings {
    middle: Point,
    /// Metres in one degree here.
    k: (f64, f64),
    list: Vec<Flat>,
    squares: HashMap<(i32, i32), Vec<u32>>,
    highest: f64,
}

/// Square metres in the plane, more than zero when it turns to the left.
fn area(r: &[[f64; 2]]) -> f64 {
    r.iter()
        .zip(r.iter().cycle().skip(1))
        .map(|(a, b)| a[0] * b[1] - b[0] * a[1])
        .sum::<f64>()
        / 2.0
}

fn square(p: [f64; 2]) -> (i32, i32) {
    ((p[0] / SIDE).floor() as i32, (p[1] / SIDE).floor() as i32)
}

fn inside(r: &[[f64; 2]], p: [f64; 2]) -> bool {
    let mut is = false;
    for (a, b) in r.iter().zip(r.iter().cycle().skip(1)) {
        if (a[1] > p[1]) != (b[1] > p[1]) && p[0] < a[0] + (p[1] - a[1]) / (b[1] - a[1]) * (b[0] - a[0]) {
            is = !is;
        }
    }
    is
}

impl Buildings {
    /// Lines and points that somebody called a building are left out, and those without a height.
    pub fn new(list: &[Building]) -> Self {
        let middle = list.iter().find_map(|b| b.ring.first()).copied().unwrap_or_default();
        let ky = EARTH.to_radians();
        let k = (ky * middle.1.to_radians().cos().max(0.01), ky);
        let mut out = Self {
            middle,
            k,
            list: Vec::with_capacity(list.len()),
            squares: HashMap::new(),
            highest: 0.0,
        };
        for b in list {
            let mut ring: Vec<[f64; 2]> = b.ring.iter().map(|p| out.flat(*p)).collect();
            ring.dedup();
            while ring.len() > 1 && ring.first() == ring.last() {
                ring.pop();
            }
            let good = ring.iter().flatten().all(|v| v.is_finite())
                && b.height.is_finite()
                && b.base.is_finite()
                && b.height > b.base.max(0.0);
            let a = area(&ring);
            if !good || ring.len() < 3 || a.abs() < 0.5 {
                continue;
            }
            if a < 0.0 {
                ring.reverse();
            }
            let i = out.list.len() as u32;
            let lo = ring.iter().fold([f64::MAX; 2], |m, p| [m[0].min(p[0]), m[1].min(p[1])]);
            let hi = ring.iter().fold([f64::MIN; 2], |m, p| [m[0].max(p[0]), m[1].max(p[1])]);
            let (a, b2) = (square(lo), square(hi));
            // A building of many kilometres is a mistake in the data.
            if (b2.0 - a.0).max(b2.1 - a.1) > 40 {
                continue;
            }
            for x in a.0..=b2.0 {
                for y in a.1..=b2.1 {
                    out.squares.entry((x, y)).or_default().push(i);
                }
            }
            out.highest = out.highest.max(b.height);
            out.list.push(Flat {
                ring,
                base: b.base.max(0.0),
                height: b.height,
            });
        }
        out
    }

    pub fn len(&self) -> usize {
        self.list.len()
    }

    pub fn is_empty(&self) -> bool {
        self.list.is_empty()
    }

    fn flat(&self, p: Point) -> [f64; 2] {
        [
            crate::lon(p.0 - self.middle.0) * self.k.0,
            (p.1 - self.middle.1) * self.k.1,
        ]
    }

    fn back(&self, p: [f64; 2]) -> Point {
        (
            crate::lon(self.middle.0 + p[0] / self.k.0),
            self.middle.1 + p[1] / self.k.1,
        )
    }

    /// Where the shade falls, joined into shapes that do not lie over each other. Each is an outer line, then its holes.
    /// Empty when the sun is down, because then there is no shade and no light.
    pub fn shapes(&self, sun: Angles) -> Vec<Vec<Vec<Point>>> {
        if sun.height <= 0.0 {
            return vec![];
        }
        let long = 1.0 / sun.height.to_radians().tan().max(1e-6);
        let away = (sun.azimuth + 180.0).to_radians();
        let all: Vec<Vec<[f64; 2]>> = self
            .list
            .iter()
            .flat_map(|b| {
                let to = |h: f64| {
                    let m = (h * long).min(FAR);
                    [away.sin() * m, away.cos() * m]
                };
                swept(&b.ring, to(b.base), to(b.height))
            })
            .collect();
        if all.is_empty() {
            return vec![];
        }
        all.simplify_shape(FillRule::NonZero)
            .into_iter()
            .map(|s| {
                s.into_iter()
                    .map(|r: Vec<[f64; 2]>| r.into_iter().map(|p| self.back(p)).collect())
                    .collect()
            })
            .collect()
    }

    /// Whether the sun reaches a point on the ground: looks from there towards the sun for a building that is high enough.
    pub fn in_shade(&self, p: Point, sun: Angles) -> bool {
        if sun.height <= 0.0 {
            return true;
        }
        self.blocked(self.flat(p), sun.azimuth, sun.height, 0.0)
    }

    fn blocked(&self, p: [f64; 2], azimuth: f64, height: f64, eye: f64) -> bool {
        let tan = height.to_radians().tan();
        let far = ((self.highest - eye) / tan.max(1e-6)).clamp(0.0, FAR);
        let a = azimuth.to_radians();
        let mut hit = false;
        self.along(p, [a.sin(), a.cos()], far, &mut |b, from, to| {
            // The ray goes over the building from its near side to its far side, higher and higher.
            let (low, high) = (eye + from * tan, eye + to * tan);
            hit = low < b.height && high >= b.base;
            hit
        });
        hit
    }

    /// Goes from a point in one direction and shows each building on the way with where the ray goes in and out. Ends when
    /// `on` says so.
    fn along(&self, p: [f64; 2], d: [f64; 2], far: f64, on: &mut dyn FnMut(&Flat, f64, f64) -> bool) {
        let mut seen: Vec<u32> = vec![];
        let mut at = square(p);
        let end = square([p[0] + d[0] * far, p[1] + d[1] * far]);
        let step = [d[0].signum() as i32, d[1].signum() as i32];
        // How far it is to the next edge of a square, to the side and up.
        let next = |i: usize, at: i32| {
            if d[i].abs() < 1e-12 {
                return f64::MAX;
            }
            ((at + (d[i] > 0.0) as i32) as f64 * SIDE - p[i]) / d[i]
        };
        for _ in 0..200 {
            for &i in self.squares.get(&at).into_iter().flatten() {
                if seen.contains(&i) {
                    continue;
                }
                seen.push(i);
                let b = &self.list[i as usize];
                let mut cuts: Vec<f64> = vec![];
                for (q, r) in b.ring.iter().zip(b.ring.iter().cycle().skip(1)) {
                    let (e, f) = ([r[0] - q[0], r[1] - q[1]], [q[0] - p[0], q[1] - p[1]]);
                    let n = d[0] * e[1] - d[1] * e[0];
                    if n.abs() < 1e-12 {
                        continue;
                    }
                    let t = (f[0] * e[1] - f[1] * e[0]) / n;
                    let u = (f[0] * d[1] - f[1] * d[0]) / n;
                    if t >= 0.0 && (0.0..1.0).contains(&u) {
                        cuts.push(t);
                    }
                }
                if inside(&b.ring, p) {
                    cuts.push(0.0);
                }
                cuts.sort_by(f64::total_cmp);
                for c in cuts.chunks(2) {
                    let (from, to) = (c[0], *c.last().unwrap_or(&c[0]));
                    if from <= far && on(b, from, to.min(far)) {
                        return;
                    }
                }
            }
            if at == end {
                return;
            }
            let (x, y) = (next(0, at.0), next(1, at.1));
            if x.min(y) > far {
                return;
            }
            if x < y {
                at.0 += step[0];
            } else {
                at.1 += step[1];
            }
        }
    }

    /// The share of a line that lies in the shade, 0 to 1. Without sun it is 1.
    pub fn share(&self, line: &[Point], sun: Angles) -> f64 {
        if sun.height <= 0.0 {
            return 1.0;
        }
        let (mut all, mut dark) = (0.0, 0.0);
        for w in line.windows(2) {
            let (a, b) = (self.flat(w[0]), self.flat(w[1]));
            let long = (b[0] - a[0]).hypot(b[1] - a[1]);
            if !long.is_finite() || long <= 0.0 {
                continue;
            }
            // Every four metres, and not more than a street can need.
            let n = (long / 4.0).ceil().clamp(1.0, 500.0);
            for i in 0..n as usize {
                let t = (i as f64 + 0.5) / n;
                let p = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
                if self.blocked(p, sun.azimuth, sun.height, 0.0) {
                    dark += long / n;
                }
            }
            all += long;
        }
        if all > 0.0 {
            dark / all
        } else {
            0.0
        }
    }

    /// How high buildings cover the sky in one direction, in degrees, for somebody whose eyes are `eye` metres above the
    /// ground. 0 is a free view to the horizon.
    pub fn covered(&self, p: Point, azimuth: f64, eye: f64) -> f64 {
        let a = azimuth.to_radians();
        let at = self.flat(p);
        let mut most = 0.0f64;
        self.along(at, [a.sin(), a.cos()], 5000.0, &mut |b, from, _| {
            // The one that somebody stands on or in does not count: they are on its roof or in front of it.
            if b.height > eye && from > 0.0 {
                most = most.max(((b.height - eye) / from.max(0.5)).atan().to_degrees());
            }
            false
        });
        most
    }
}

/// What a ring covers while it moves from one place to another, as rings that all turn to the left. Together they are the
/// whole shadow.
fn swept(ring: &[[f64; 2]], from: [f64; 2], to: [f64; 2]) -> Vec<Vec<[f64; 2]>> {
    let put = |p: &[f64; 2], m: [f64; 2]| [p[0] + m[0], p[1] + m[1]];
    let d = [to[0] - from[0], to[1] - from[1]];
    let start: Vec<[f64; 2]> = ring.iter().map(|p| put(p, from)).collect();
    let convex = (0..ring.len()).all(|i| {
        let (a, b, c) = (ring[i], ring[(i + 1) % ring.len()], ring[(i + 2) % ring.len()]);
        (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]) >= -1e-9
    });
    if convex {
        // One ring: sides that look along the way go to its end, the others stay.
        let mut out = Vec::with_capacity(ring.len() + 2);
        let ahead = |i: usize| {
            let (a, b) = (ring[i], ring[(i + 1) % ring.len()]);
            (b[1] - a[1]) * d[0] - (b[0] - a[0]) * d[1] > 0.0
        };
        for i in 0..ring.len() {
            let (before, after) = (ahead((i + ring.len() - 1) % ring.len()), ahead(i));
            match (before, after) {
                (true, true) => out.push(put(&ring[i], to)),
                (false, false) => out.push(start[i]),
                (true, false) => out.extend([put(&ring[i], to), start[i]]),
                (false, true) => out.extend([start[i], put(&ring[i], to)]),
            }
        }
        return vec![out];
    }
    let mut out = vec![ring.iter().map(|p| put(p, to)).collect(), start.clone()];
    for (a, b) in start.iter().zip(start.iter().cycle().skip(1)) {
        // Only sides that look along the way leave a trace that is not covered by the two ends.
        if (b[1] - a[1]) * d[0] - (b[0] - a[0]) * d[1] > 0.0 {
            out.push(vec![*a, put(a, d), put(b, d), *b]);
        }
    }
    for r in &mut out {
        if area(r) < 0.0 {
            r.reverse();
        }
    }
    out
}

/// The shade of buildings as shapes for the map.
pub fn shade(buildings: &[Building], sun: Angles) -> Vec<Shape> {
    Buildings::new(buildings)
        .shapes(sun)
        .into_iter()
        .map(|rings| Shape::Borders { rings })
        .collect()
}

/// The line to where the sun goes down or comes up, to draw it over the map.
pub fn line_to(at: Point, azimuth: f64, far: f64) -> Vec<Point> {
    let n = 32;
    (0..=n).map(|i| go(at, azimuth, far * i as f64 / n as f64)).collect()
}

/// The building that a point is in, or the nearest one within so many metres.
pub fn building_at(list: &[Building], at: Point, within: f64) -> Option<&Building> {
    let far = |b: &Building| {
        let ring: Vec<[f64; 2]> = b.ring.iter().map(|p| [p.0, p.1]).collect();
        if inside(&ring, [at.0, at.1]) {
            0.0
        } else {
            crate::types::nearest_on(&b.ring, at).map_or(f64::MAX, |n| n.0)
        }
    };
    list.iter()
        .map(|b| (far(b), b))
        .filter(|(d, _)| *d <= within)
        .min_by(|a, b| a.0.total_cmp(&b.0).then(b.1.height.total_cmp(&a.1.height)))
        .map(|(_, b)| b)
}

/// The buildings of one piece of the map (unpacked). Buildings on the edge of a piece are cut there, so give also the pieces
/// around. One without a height gets that of a low house.
pub fn of_piece(plain: &[u8], z: u8, x: u32, y: u32) -> crate::Result<Vec<Building>> {
    let mut out = vec![];
    for l in crate::mvt::read(plain, z, x, y, &["buildings"])? {
        for f in l.features.iter().filter(|f| f.kind == crate::mvt::Kind::Area) {
            let height = l.number(f, "height").unwrap_or(3.2);
            let base = l.number(f, "min_height").unwrap_or(0.0);
            // Below the ground there is no shade.
            if l.number(f, "layer").is_some_and(|n| n < 0.0) {
                continue;
            }
            let first = f.parts.first().map_or(0.0, |r| turn(r));
            for ring in &f.parts {
                // Rings that turn the other way are holes. A yard is so small that its light is not worth a hole.
                if turn(ring) * first > 0.0 {
                    out.push(Building {
                        ring: ring.clone(),
                        base,
                        height,
                    });
                }
            }
        }
    }
    Ok(out)
}

fn turn(r: &[Point]) -> f64 {
    r.iter()
        .zip(r.iter().cycle().skip(1))
        .map(|(a, b)| a.0 * b.1 - b.0 * a.1)
        .sum()
}

/// The shade as one GeoJSON feature for the map.
pub fn json(shapes: &[Vec<Vec<Point>>]) -> String {
    use std::fmt::Write;
    let mut s = String::from(
        "{\"type\":\"Feature\",\"properties\":{},\"geometry\":{\"type\":\"MultiPolygon\",\"coordinates\":[",
    );
    for (i, p) in shapes.iter().enumerate() {
        s.push_str(if i > 0 { ",[" } else { "[" });
        for (j, r) in p.iter().enumerate() {
            s.push_str(if j > 0 { ",[" } else { "[" });
            for q in r.iter().chain(r.first()) {
                let _ = write!(s, "[{:.6},{:.6}],", q.0, q.1);
            }
            s.pop();
            s.push(']');
        }
        s.push(']');
    }
    s.push_str("]}}");
    s
}
