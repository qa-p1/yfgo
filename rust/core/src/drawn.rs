//! The map as plain shapes, for posters, wallpapers and paper: what is water, what is green, how the streets run, and the
//! names with where they belong. Without a style, so that whoever draws it chooses every colour.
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
    /// The most important first.
    pub names: Vec<Name>,
}

/// A name and where it goes: the middle of a stretch of its street, or the place itself.
#[derive(Clone, Debug, PartialEq)]
pub struct Name {
    pub text: String,
    pub x: f32,
    pub y: f32,
    /// Radians, so that it reads along the street and never upside down.
    pub turn: f32,
    /// The straight room it has, 1 for the width. 0 for a place.
    pub room: f32,
    /// 0 is a city, then towns and quarters, big, middle and small streets.
    pub rank: u8,
}

/// The name in one of the languages asked for, else the one of the map.
fn name_of<'a>(l: &'a Layer, f: &mvt::Feature, languages: &[String]) -> Option<&'a str> {
    languages
        .iter()
        .find_map(|x| l.text(f, &format!("name:{x}")))
        .or_else(|| l.text(f, "name"))
        .filter(|n| !n.trim().is_empty())
}

/// The longest nearly straight stretch: its middle, its direction and its length.
fn stretch(l: &[(f64, f64)]) -> Option<(f64, f64, f64, f64)> {
    let mut best: Option<(f64, f64, f64, f64)> = None;
    let mut from = 0;
    for i in 1..l.len() {
        let (Some(&a), Some(&b)) = (l.get(from), l.get(i)) else {
            break;
        };
        let (dx, dy) = (b.0 - a.0, b.1 - a.1);
        let long = dx.hypot(dy);
        if best.is_none_or(|x| long > x.3) {
            best = Some(((a.0 + b.0) / 2.0, (a.1 + b.1) / 2.0, dy.atan2(dx), long));
        }
        // Where the next piece bends more than 20 degrees, a new stretch begins.
        if let Some(&c) = l.get(i + 1) {
            let turn = ((c.1 - b.1).atan2(c.0 - b.0) - dy.atan2(dx)).abs();
            if turn.min(std::f64::consts::TAU - turn) > 0.35 {
                from = i;
            }
        }
    }
    best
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
pub fn drawing(pieces: &[Piece], b: &Bounds, off: f64, languages: &[String]) -> Result<Drawing> {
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
    let mut names: Vec<Name> = Vec::new();
    for &(z, x, y, bytes) in pieces {
        for l in mvt::read(bytes, z, x, y, &["water", "landuse", "buildings", "roads", "places"])? {
            for f in &l.features {
                if l.name == "places" {
                    if let (Some(text), Some(&at)) =
                        (name_of(&l, f, languages), f.parts.first().and_then(|p| p.first()))
                    {
                        let (x, y) = to(at);
                        if (0.0..=1.0).contains(&x) && (0.0..=high).contains(&y) {
                            let kind = l.text(f, "kind_detail").or_else(|| l.text(f, "kind")).unwrap_or("");
                            let rank = match kind {
                                "city" | "locality" => 0,
                                "town" => 1,
                                _ => 2,
                            };
                            names.push(Name {
                                text: text.into(),
                                x: x as f32,
                                y: y as f32,
                                turn: 0.0,
                                room: 0.0,
                                rank,
                            });
                        }
                    }
                    continue;
                }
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
                        for part_line in crate::geo::clip_line(&line, &frame) {
                            g.put(&thin(&part_line, off), 2);
                            let rank = match part {
                                Part::Big => 3,
                                Part::Middle => 4,
                                Part::Small => 5,
                                _ => continue,
                            };
                            let (Some(text), Some((x, y, turn, room))) =
                                (name_of(&l, f, languages), stretch(&part_line))
                            else {
                                continue;
                            };
                            // Left to right, whichever way the street was drawn.
                            let half = std::f64::consts::PI;
                            let turn = if turn > half / 2.0 {
                                turn - half
                            } else if turn <= -half / 2.0 {
                                turn + half
                            } else {
                                turn
                            };
                            names.push(Name {
                                text: text.into(),
                                x: x as f32,
                                y: y as f32,
                                turn: turn as f32,
                                room: room as f32,
                                rank,
                            });
                        }
                    }
                }
            }
        }
    }
    // The stretch with the most room carries the name of a street first.
    names.sort_by(|a, b| a.rank.cmp(&b.rank).then(b.room.total_cmp(&a.room)));
    names.truncate(3000);
    Ok(Drawing { high, groups, names })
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
            &[
                ("kind", text("major_road")),
                ("kind_detail", text("primary")),
                ("name", text("Janpath")),
                ("name:hi", text("जनपथ")),
            ],
            at,
        );
        m.put(
            "roads",
            2,
            Kind::Line,
            &[vec![a, b]],
            &[("kind", text("minor_road")), ("kind_detail", text("residential"))],
            at,
        );
        m.put("roads", 3, Kind::Line, &[vec![a, b]], &[("kind", text("rail"))], at);
        m.put(
            "water",
            4,
            Kind::Area,
            &[vec![a, (b.0, a.1), b]],
            &[("kind", text("lake"))],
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
        let d = drawing(&[(14, 11711, 6835, &b)], &whole(), 0.0001, &[]).unwrap();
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
    fn a_street_carries_its_name_along_itself() {
        let b = piece();
        let d = drawing(&[(14, 11711, 6835, &b)], &whole(), 0.0001, &[]).unwrap();
        assert_eq!(d.names.len(), 1);
        let n = &d.names[0];
        assert_eq!((n.text.as_str(), n.rank), ("Janpath", 3));
        assert!((n.x - 0.5).abs() < 0.001 && (n.y - 0.4).abs() < 0.001, "{n:?}");
        assert!((n.turn - (0.4f32).atan2(0.6)).abs() < 0.01 && n.room > 0.7);
        let d = drawing(&[(14, 11711, 6835, &b)], &whole(), 0.0001, &["hi".into()]).unwrap();
        assert_eq!(d.names[0].text, "जनपथ");
    }

    #[test]
    fn a_name_goes_where_the_street_is_straight() {
        // Up, then a long way to the left.
        let (x, y, turn, long) = stretch(&[(0.9, 0.9), (0.9, 0.8), (0.5, 0.8), (0.1, 0.8)]).unwrap();
        assert!((x - 0.5).abs() < 1e-9 && (y - 0.8).abs() < 1e-9 && (long - 0.8).abs() < 1e-9);
        assert!((turn.abs() - std::f64::consts::PI).abs() < 1e-9);
        assert!(stretch(&[(0.0, 0.0)]).is_none());
    }

    #[test]
    fn what_is_outside_is_cut_off() {
        let b = piece();
        let mut w = whole();
        w.east = (w.west + w.east) / 2.0;
        let d = drawing(&[(14, 11711, 6835, &b)], &w, 0.0001, &[]).unwrap();
        assert!((d.high - 2.0).abs() < 1e-6);
        for g in &d.groups {
            assert!(g.points.chunks(2).all(|p| p[0] <= 1.021 && p[0] >= -0.021));
        }
        assert!(drawing(&[(14, 0, 0, &[1, 2, 3])], &w, 0.0, &[]).is_err());
        assert!(drawing(&[], &w, 0.0, &[])
            .unwrap()
            .groups
            .iter()
            .all(|g| g.ends.is_empty()));
    }
}
