//! Streets taken from the pieces of the map, for a region that has no route file. They know less: no heights, no forbidden
//! turns, but the kind, one way signs, bridges and tunnels are there.
use super::file::{Cell, Crossing, Spot, Street, NO_HEIGHT, NO_TAGS};
use super::tags::{Tags, Words};
use crate::{Bounds, Point};
use std::collections::{HashMap, HashSet};

/// One line of the street layer of a map piece, cut at the edge of the piece.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct MapStreet {
    pub line: Vec<Point>,
    /// The word of OpenStreetMap's `highway`, such as `residential`, or `ferry`.
    pub kind: String,
    /// 1 along the line, -1 against it, 0 both.
    pub one_way: i8,
    pub bridge: bool,
    pub tunnel: bool,
    /// The word of `surface`, empty when not known.
    pub surface: String,
}

/// Somebody who can read streets from the map: [`crate::Tiles`] in the app, a list in a test.
pub trait MapStreets: Send + Sync {
    /// All street lines that touch a box, from the deepest pieces there are.
    fn streets(&self, within: Bounds) -> Vec<MapStreet>;
}

/// Cells per degree.
pub const PLAIN: i32 = 80;
const SIZE: i32 = 1_000_000 / PLAIN;
/// Ends of lines closer than about a metre are the same crossing.
const GRID: i32 = 10;

fn snap(p: Point) -> Spot {
    let s = Spot::of(p);
    Spot {
        x: (s.x + GRID / 2) / GRID * GRID,
        y: (s.y + GRID / 2) / GRID * GRID,
    }
    .tidy()
}

fn home(s: Spot) -> (i32, i32) {
    (s.x / SIZE, s.y / SIZE)
}

fn middle(a: Spot, b: Spot) -> Spot {
    Spot {
        x: a.x + a.east_to(b) / 2,
        y: (a.y + b.y) / 2,
    }
    .tidy()
}

/// The streets of one cell. A piece of a line belongs to the cell where its middle is.
pub fn cell(map: &dyn MapStreets, cx: i32, cy: i32) -> Option<Cell> {
    let corner = Spot {
        x: cx * SIZE,
        y: cy * SIZE,
    };
    let far = Spot {
        x: corner.x + SIZE,
        y: corner.y + SIZE,
    };
    // A little more than the cell, so that both sides of an edge see the same crossings.
    let edge = 0.0004;
    let within = Bounds {
        west: crate::lon(corner.lon() - edge),
        south: (corner.lat() - edge).max(-90.0),
        east: crate::lon(far.lon() + edge),
        north: (far.lat() + edge).min(90.0),
    };
    let words = Words::streets();
    let mut lines: Vec<(Vec<Spot>, Tags)> = vec![];
    for s in map.streets(within) {
        let mut l: Vec<Spot> = s.line.iter().map(|&p| snap(p)).collect();
        l.dedup();
        let kind = if s.kind == "ferry" {
            ("route", "ferry")
        } else {
            ("highway", s.kind.as_str())
        };
        let yes = |on: bool| if on { "yes" } else { "" };
        let one = match s.one_way {
            1 => "yes",
            -1 => "-1",
            _ => "",
        };
        let tags = words.tags(&[
            kind,
            ("oneway", one),
            ("bridge", yes(s.bridge)),
            ("tunnel", yes(s.tunnel)),
            ("surface", &s.surface),
        ]);
        if l.len() > 1 && !tags.is_empty() {
            lines.push((l, tags));
        }
    }
    if lines.is_empty() {
        return None;
    }
    lines.sort();
    lines.dedup();
    touch(&mut lines);
    // A point is a crossing when two lines have it, or one ends there.
    let mut used: HashMap<Spot, u32> = HashMap::new();
    for (l, _) in &lines {
        for (i, p) in l.iter().enumerate() {
            *used.entry(*p).or_default() += if i == 0 || i == l.len() - 1 { 2 } else { 1 };
        }
    }
    let mut c = Cell::default();
    let mut ids: HashMap<Tags, u32> = HashMap::new();
    let mut nodes: HashSet<Spot> = HashSet::new();
    let mut away: HashSet<(Spot, Spot)> = HashSet::new();
    for (l, t) in &lines {
        let owner: Vec<(i32, i32)> = l.windows(2).map(|w| home(middle(w[0], w[1]))).collect();
        let cut = |i: usize| used[&l[i]] > 1 || i == 0 || i == owner.len() || owner[i - 1] != owner[i];
        let mut from = 0;
        for (i, &who) in owner.iter().enumerate() {
            if who != (cx, cy) {
                // Another cell has this piece. Its crossings that lie here must know where to look.
                for j in [i, i + 1] {
                    if home(l[j]) == (cx, cy) && cut(j) {
                        away.insert((l[j], middle(l[i], l[i + 1])));
                    }
                }
                continue;
            }
            if cut(i) {
                from = i;
            }
            if cut(i + 1) {
                let id = *ids.entry(t.clone()).or_insert_with(|| {
                    c.tags.push(t.clone());
                    c.tags.len() as u32 - 1
                });
                let first = c.bends.len();
                c.bends.extend(l[from + 1..=i].iter().map(|&p| (p, NO_HEIGHT)));
                nodes.extend([l[from], l[i + 1]]);
                c.streets.push(Street {
                    a: l[from],
                    b: l[i + 1],
                    tags: id,
                    bends: first..c.bends.len(),
                });
            }
        }
    }
    nodes.extend(away.iter().map(|a| a.0));
    let mut nodes: Vec<Spot> = nodes.into_iter().collect();
    nodes.sort_unstable();
    c.crossings = nodes
        .into_iter()
        .map(|at| Crossing {
            at,
            height: NO_HEIGHT,
            tags: NO_TAGS,
        })
        .collect();
    c.elsewhere = away.into_iter().collect();
    c.elsewhere.sort_unstable();
    Some(c)
}

/// Where a line ends on another one, that other gets a point there. Map pieces are drawn in whole steps, so it can be missing.
fn touch(lines: &mut [(Vec<Spot>, Tags)]) {
    const SQUARE: i32 = 2_000;
    let mut ends: HashMap<(i32, i32), Vec<Spot>> = HashMap::new();
    for (l, _) in lines.iter() {
        for p in [l[0], l[l.len() - 1]] {
            ends.entry((p.x / SQUARE, p.y / SQUARE)).or_default().push(p);
        }
    }
    for (l, _) in lines.iter_mut() {
        let mut out = vec![l[0]];
        for w in l.windows(2) {
            let (a, b) = (w[0], w[1]);
            let (dx, dy) = (a.east_to(b) as f64, (b.y - a.y) as f64);
            let k = a.lat().to_radians().cos();
            let size = (dx * k).powi(2) + dy * dy;
            let mut on: Vec<(i64, Spot)> = vec![];
            let x = (
                a.x.min(a.x + a.east_to(b)) / SQUARE - 1,
                a.x.max(a.x + a.east_to(b)) / SQUARE + 1,
            );
            let y = (a.y.min(b.y) / SQUARE - 1, a.y.max(b.y) / SQUARE + 1);
            if (x.1 - x.0) as i64 * (y.1 - y.0) as i64 <= 10_000 {
                for i in x.0..=x.1 {
                    for j in y.0..=y.1 {
                        for &p in ends.get(&(i, j)).map(Vec::as_slice).unwrap_or_default() {
                            let (px, py) = (a.east_to(p) as f64, (p.y - a.y) as f64);
                            let t = (px * k * dx * k + py * dy) / size;
                            let off = ((px - dx * t) * k).hypot(py - dy * t);
                            if p != a && p != b && t > 0.0 && t < 1.0 && off < 14.0 {
                                on.push(((t * 1e9) as i64, p));
                            }
                        }
                    }
                }
            }
            on.sort_unstable();
            on.dedup_by_key(|o| o.1);
            out.extend(on.iter().map(|o| o.1));
            out.push(b);
        }
        out.dedup();
        *l = out;
    }
}
