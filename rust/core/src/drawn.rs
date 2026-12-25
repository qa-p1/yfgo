//! The map as plain shapes, for posters, wallpapers and pages: what is water, what is green, how the streets run. Without
//! names and without a style, so that whoever draws it chooses every colour.
use crate::mvt::{self, Kind, Layer};
use crate::types::{Bounds, Point};
use crate::Result;

/// What a shape is. The order is the one in which they are drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Part {
    Green,
    Water,
    River,
    Building,
    Path,
    Rail,
    Small,
    Middle,
    Big,
}
pub const PARTS: usize = 9;

/// All shapes of one part. A point is `x, y` with 1 for the width of the picture, y down.
#[derive(Clone, Debug, Default)]
pub struct Group {
    pub points: Vec<f32>,
    /// Where each line or ring ends, counted in points.
    pub ends: Vec<u32>,
}

#[derive(Clone, Debug)]
pub struct Drawing {
    /// Height of the picture for a width of 1.
    pub high: f64,
    pub groups: Vec<Group>,
}

/// One piece of the map: zoom, x, y and its bytes, unpacked.
pub type Piece<'a> = (u8, u32, u32, &'a [u8]);

fn part_of(l: &Layer, f: &mvt::Feature) -> Option<Part> {
    let kind = l.text(f, "kind_detail").or_else(|| l.text(f, "kind")).unwrap_or("");
    let wide = l.text(f, "kind").unwrap_or("");
    Some(match (l.name.as_str(), f.kind) {
        ("water", Kind::Area) => Part::Water,
        ("water", Kind::Line) => Part::River,
        ("landuse", Kind::Area) => match wide {
            "park" | "forest" | "wood" | "nature_reserve" | "national_park" | "protected_area" | "garden" | "grass"
            | "golf_course" | "recreation_ground" | "village_green" | "cemetery" | "meadow" | "scrub"
            | "playground" => Part::Green,
            _ => return None,
        },
        ("buildings", Kind::Area) if wide != "address" => Part::Building,
        ("roads", Kind::Line) => {
            if l.yes(f, "is_tunnel") && wide == "rail" {
                return None;
            }
            match (kind, wide) {
                (_, "rail") => Part::Rail,
                (k, _) if k.starts_with("motorway") || k.starts_with("trunk") || k.starts_with("primary") => Part::Big,
                (_, "highway") => Part::Big,
                (k, _) if k.starts_with("secondary") || k.starts_with("tertiary") => Part::Middle,
                (_, "major_road") => Part::Middle,
                (_, "path") => Part::Path,
                ("footway" | "path" | "steps" | "cycleway" | "track" | "pedestrian" | "corridor", _) => Part::Path,
                (_, "ferry" | "aerialway") => return None,
                _ => Part::Small,
            }
        }
        _ => return None,
    })
}

/// Everything of the pieces that lies in the box. `off`: how far a line may be from the real one, 1 for the width.
pub fn drawing(pieces: &[Piece], b: &Bounds, off: f64) -> Result<Drawing> {
    let (left, top) = mvt::world((b.west, b.north));
    let (right, low) = mvt::world((b.east, b.south));
    let wide = (right - left).max(1e-12);
    let to = |p: Point| -> (f64, f64) {
        let w = mvt::world(p);
        ((w.0 - left) / wide, (w.1 - top) / wide)
    };
    let high = (low - top) / wide;
    // A little more than the picture, so that the edge of a shape is never seen.
    let frame = Bounds {
        west: -0.02,
        south: -0.02,
        east: 1.02,
        north: high + 0.02,
    };
    let mut groups = vec![Group::default(); PARTS];
    for &(z, x, y, bytes) in pieces {
        for l in mvt::read(bytes, z, x, y, &["water", "landuse", "buildings", "roads"])? {
            for f in &l.features {
                let Some(part) = part_of(&l, f) else { continue };
                let Some(g) = groups.get_mut(part as usize) else {
                    continue;
                };
                for p in &f.parts {
                    let line: Vec<Point> = p.iter().map(|&p| to(p)).collect();
                    if f.kind == Kind::Area {
                        let ring = crate::geo::clip_ring(&line, &frame);
                        g.put(&thin(&ring, off), 3);
                    } else {
                        for l in crate::geo::clip_line(&line, &frame) {
                            g.put(&thin(&l, off), 2);
                        }
                    }
                }
            }
        }
    }
    Ok(Drawing { high, groups })
}

/// Leaves out points that nobody sees.
fn thin(l: &[Point], off: f64) -> Vec<Point> {
    let mut out: Vec<Point> = Vec::with_capacity(l.len());
    for (i, &p) in l.iter().enumerate() {
        let far = out.last().is_none_or(|q| (p.0 - q.0).abs() + (p.1 - q.1).abs() >= off);
        if far || i + 1 == l.len() {
            out.push(p);
        }
    }
    out
}

impl Group {
    fn put(&mut self, l: &[Point], least: usize) {
        if l.len() < least {
            return;
        }
        for p in l {
            self.points.push(p.0 as f32);
            self.points.push(p.1 as f32);
        }
        self.ends.push((self.points.len() / 2) as u32);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mvt::{Maker, Value};

    fn piece() -> Vec<u8> {
        let mut m = Maker::new();
        let at = (14, 11711, 6835);
        let (a, b) = (
            mvt::unworld((11711.2 / 16384.0, 6835.2 / 16384.0)),
            mvt::unworld((11711.8 / 16384.0, 6835.6 / 16384.0)),
        );
        let text = |s: &str| Value::Text(s.into());
        m.put(
            "roads",
            1,
            Kind::Line,
            &[vec![a, b]],
            &vec![("kind", text("major_road")), ("kind_detail", text("primary"))],
            at,
        );
        m.put(
            "roads",
            2,
            Kind::Line,
            &[vec![a, b]],
            &vec![("kind", text("minor_road")), ("kind_detail", text("residential"))],
            at,
        );
        m.put("roads", 3, Kind::Line, &[vec![a, b]], &vec![("kind", text("rail"))], at);
        m.put(
            "water",
            4,
            Kind::Area,
            &[vec![a, (b.0, a.1), b]],
            &vec![("kind", text("lake"))],
            at,
        );
        m.finish()
    }

    fn whole() -> Bounds {
        let (n, s) = (
            mvt::unworld((11711.0 / 16384.0, 6835.0 / 16384.0)),
            mvt::unworld((11712.0 / 16384.0, 6836.0 / 16384.0)),
        );
        Bounds {
            west: n.0,
            north: n.1,
            east: s.0,
            south: s.1,
        }
    }

    #[test]
    fn a_piece_becomes_shapes_from_0_to_1() {
        let b = piece();
        let d = drawing(&[(14, 11711, 6835, &b)], &whole(), 0.0001).unwrap();
        assert!((d.high - 1.0).abs() < 1e-6);
        let g = |p: Part| &d.groups[p as usize];
        assert_eq!(g(Part::Big).ends, [2]);
        assert_eq!(g(Part::Small).ends, [2]);
        assert_eq!(g(Part::Rail).ends, [2]);
        assert_eq!(g(Part::Water).ends.len(), 1);
        assert!(g(Part::Building).ends.is_empty());
        let l = &g(Part::Big).points;
        for (is, want) in l.iter().zip([0.2, 0.2, 0.8, 0.6]) {
            assert!((is - want).abs() < 0.001, "{l:?}");
        }
    }

    #[test]
    fn what_is_outside_is_cut_off() {
        let b = piece();
        let mut w = whole();
        w.east = (w.west + w.east) / 2.0;
        let d = drawing(&[(14, 11711, 6835, &b)], &w, 0.0001).unwrap();
        assert!((d.high - 2.0).abs() < 1e-6);
        for g in &d.groups {
            assert!(g.points.chunks(2).all(|p| p[0] <= 1.021 && p[0] >= -0.021));
        }
        assert!(drawing(&[(14, 0, 0, &[1, 2, 3])], &w, 0.0).is_err());
        assert!(drawing(&[], &w, 0.0).unwrap().groups.iter().all(|g| g.ends.is_empty()));
    }
}
