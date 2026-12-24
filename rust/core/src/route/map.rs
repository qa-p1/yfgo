//! What the saved map knows about streets: their names and numbers, the lines themselves where no route file is saved, and
//! schools beside them. The map has no arrows on lanes, no towns on signs and no limits of height or weight.
use super::cost::{Sign, SignKind, Signs};
use super::finish::{Names, StreetFacts};
use super::plain::{MapStreet, MapStreets};
use crate::{mvt, Bounds, Point, Tiles};
use std::collections::HashMap;
use std::f64::consts::PI;
use std::sync::{Arc, Mutex};

/// So many pieces stay in memory, at most about 30 MB in the middle of a city.
const KEEP: usize = 200;
const NEAR: f64 = 12.0;
const TURNED: f64 = 20.0;
const SCHOOL: f64 = 20.0;

struct Line {
    street: MapStreet,
    name: String,
    number: String,
    /// Nobody may go there.
    closed: bool,
}

#[derive(Default)]
struct Piece {
    lines: Vec<Line>,
    schools: Vec<Vec<Point>>,
}

/// Reads [`Names`], [`MapStreets`] and [`Signs`] from the pieces of saved regions.
pub struct FromMap {
    tiles: Tiles,
    zoom: u8,
    /// Two letters, for streets that have a name in more than one language.
    language: String,
    kept: Mutex<Kept>,
}

#[derive(Default)]
struct Kept {
    clock: u64,
    pieces: HashMap<(u32, u32), (u64, Arc<Piece>)>,
}

impl FromMap {
    pub fn new(tiles: Tiles, language: &str) -> Self {
        Self {
            zoom: tiles.zoom().map_or(15, |z| z.1.min(22)),
            tiles,
            language: language.to_string(),
            kept: Mutex::default(),
        }
    }

    fn at(&self, p: Point) -> (u32, u32) {
        let n = (1u32 << self.zoom) as f64;
        let y = p.1.clamp(-85.05, 85.05).to_radians();
        let y = (1.0 - (y.tan() + 1.0 / y.cos()).ln() / PI) / 2.0;
        let to = |v: f64| (v * n).floor().clamp(0.0, n - 1.0) as u32;
        (to((crate::lon(p.0) + 180.0) / 360.0), to(y))
    }

    fn bounds(&self, (x, y): (u32, u32)) -> Bounds {
        let n = (1u32 << self.zoom) as f64;
        let lat = |y: f64| (PI * (1.0 - 2.0 * y / n)).sinh().atan().to_degrees();
        Bounds {
            west: x as f64 / n * 360.0 - 180.0,
            south: lat(y as f64 + 1.0),
            east: (x as f64 + 1.0) / n * 360.0 - 180.0,
            north: lat(y as f64),
        }
    }

    fn piece(&self, at: (u32, u32)) -> Arc<Piece> {
        {
            let mut k = self.kept.lock().unwrap_or_else(|e| e.into_inner());
            k.clock += 1;
            let now = k.clock;
            if let Some(p) = k.pieces.get_mut(&at) {
                p.0 = now;
                return p.1.clone();
            }
        }
        let p = Arc::new(self.read(at));
        let mut k = self.kept.lock().unwrap_or_else(|e| e.into_inner());
        if k.pieces.len() >= KEEP {
            // Half of them go at once, so that this is seldom done.
            let mut l: Vec<u64> = k.pieces.values().map(|p| p.0).collect();
            l.sort_unstable();
            let old = l[l.len() / 2];
            k.pieces.retain(|_, p| p.0 > old);
        }
        let now = k.clock;
        k.pieces.insert(at, (now, p.clone()));
        p
    }

    fn read(&self, (x, y): (u32, u32)) -> Piece {
        let mut out = Piece::default();
        let Some(b) = self.tiles.get(self.zoom, x, y) else {
            return out;
        };
        // A damaged piece is a piece without streets.
        for l in mvt::read(&b, self.zoom, x, y, &["roads", "landuse"]).unwrap_or_default() {
            for f in &l.features {
                let kind = l.text(f, "kind").unwrap_or("");
                if l.name == "landuse" {
                    if matches!(kind, "school" | "kindergarten") {
                        out.schools.extend(f.parts.iter().filter(|r| r.len() > 2).map(|r| {
                            let mut r = r.clone();
                            r.push(r[0]);
                            r
                        }));
                    }
                    continue;
                }
                let Some(word) = word(kind, l.text(f, "kind_detail").unwrap_or(""), l.yes(f, "is_link")) else {
                    continue;
                };
                let one_way = match l.text(f, "oneway") {
                    Some("yes" | "1" | "true") => 1,
                    Some("-1" | "reverse") => -1,
                    _ => 0,
                };
                let name = self.name(&l, f);
                let number = number(&l, f);
                let closed = matches!(l.text(f, "access"), Some("no" | "private"));
                for line in f.parts.iter().filter(|p| p.len() > 1) {
                    out.lines.push(Line {
                        street: MapStreet {
                            line: line.clone(),
                            kind: word.to_string(),
                            one_way,
                            bridge: l.yes(f, "is_bridge"),
                            tunnel: l.yes(f, "is_tunnel"),
                            surface: l.text(f, "surface").unwrap_or("").to_string(),
                        },
                        name: name.clone(),
                        number: number.clone(),
                        closed,
                    });
                }
            }
        }
        out
    }

    fn name(&self, l: &mvt::Layer, f: &mvt::Feature) -> String {
        if let Some(n) = l.text(f, &format!("name:{}", self.language)) {
            return first(n);
        }
        let own = l.text(f, "name").unwrap_or("");
        // A voice that knows only Latin letters cannot say the others.
        if latin(&self.language) && !own.chars().any(|c| c.is_alphabetic() && c < '\u{250}') {
            if let Some(n) = l.text(f, "name:en") {
                return first(n);
            }
        }
        first(own)
    }
}

/// `NH 44`: the map often has the letters and the digits apart.
fn number(l: &mvt::Layer, f: &mvt::Feature) -> String {
    let own = l.text(f, "ref").map(first).unwrap_or_default();
    if own.chars().any(char::is_alphabetic) {
        return own;
    }
    let shield = l.text(f, "shield_text").map(first).unwrap_or_default();
    let letters = l.text(f, "network").and_then(|n| n.split_once(':')).map_or("", |n| n.1);
    let letters = letters.split(':').next().unwrap_or("");
    let short = letters.len() <= 3 && letters.chars().all(|c| c.is_ascii_uppercase());
    match (shield.is_empty(), short && !letters.is_empty()) {
        (true, _) => own,
        (_, true) if shield.chars().all(|c| c.is_ascii_digit()) => format!("{letters} {shield}"),
        _ => shield,
    }
}

/// `A;B` stands for two names of one street.
fn first(names: &str) -> String {
    names.split(';').next().unwrap_or("").trim().to_string()
}

fn latin(language: &str) -> bool {
    !matches!(
        language,
        "ar" | "bn"
            | "el"
            | "fa"
            | "gu"
            | "he"
            | "hi"
            | "ja"
            | "kn"
            | "ko"
            | "ml"
            | "mr"
            | "ne"
            | "pa"
            | "ru"
            | "ta"
            | "te"
            | "th"
            | "uk"
            | "ur"
            | "zh"
    )
}

/// The word of OpenStreetMap's `highway` for a line of the map. `None` for rails, piers and the like.
fn word(kind: &str, detail: &str, link: bool) -> Option<&'static str> {
    Some(match (kind, detail) {
        ("ferry", _) => "ferry",
        (_, "motorway") if link => "motorway_link",
        (_, "trunk") if link => "trunk_link",
        (_, "primary") if link => "primary_link",
        (_, "secondary") if link => "secondary_link",
        (_, "tertiary") if link => "tertiary_link",
        (_, "motorway") => "motorway",
        (_, "motorway_link") => "motorway_link",
        (_, "trunk") => "trunk",
        (_, "trunk_link") => "trunk_link",
        (_, "primary") => "primary",
        (_, "primary_link") => "primary_link",
        (_, "secondary") => "secondary",
        (_, "secondary_link") => "secondary_link",
        (_, "tertiary") => "tertiary",
        (_, "tertiary_link") => "tertiary_link",
        ("minor_road", "unclassified" | "road") => "unclassified",
        ("minor_road", "living_street") => "living_street",
        ("minor_road", "residential") => "residential",
        ("minor_road" | "major_road", "service" | "alley" | "driveway" | "parking_aisle" | "drive-through") => {
            "service"
        }
        ("minor_road" | "path", "track") => "track",
        ("minor_road" | "path", "pedestrian") => "pedestrian",
        ("path", "cycleway") => "cycleway",
        ("path", "bridleway") => "bridleway",
        ("path", "steps") => "steps",
        ("path", "footway" | "crossing" | "sidewalk" | "corridor") => "footway",
        ("path", "path" | "") => "path",
        ("highway", _) => "motorway",
        ("major_road", "") => "secondary",
        ("minor_road", "") => "residential",
        // A lane for buses alone, a platform, a rail, a runway.
        _ => return None,
    })
}

fn turned(a: f64, b: f64) -> f64 {
    let d = (a - b).abs() % 180.0;
    d.min(180.0 - d)
}

impl Names for FromMap {
    fn street(&self, a: Point, b: Point) -> Option<StreetFacts> {
        let middle = (a.0 + crate::lon(b.0 - a.0) / 2.0, (a.1 + b.1) / 2.0);
        let way = crate::bearing(a, b);
        let piece = self.piece(self.at(middle));
        let box_ = Bounds::around(middle, NEAR * 2.0);
        let mut best: Option<(f64, &Line)> = None;
        for l in &piece.lines {
            for w in l.street.line.windows(2) {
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
                let t = turned(way, crate::bearing(w[0], w[1]));
                let score = off + t / 10.0;
                if off <= NEAR && t <= TURNED && best.as_ref().is_none_or(|b| score < b.0) {
                    best = Some((score, l));
                }
            }
        }
        best.map(|(_, l)| StreetFacts {
            name: l.name.clone(),
            number: l.number.clone(),
            ..Default::default()
        })
    }
}

impl MapStreets for FromMap {
    fn streets(&self, within: Bounds) -> Vec<MapStreet> {
        let (x0, y0) = self.at((within.west, within.north));
        let (x1, y1) = self.at((within.east, within.south));
        let n = 1u32 << self.zoom;
        let wide = (x1 + n - x0) % n;
        let mut out = vec![];
        for y in y0..=y1 {
            for dx in 0..=wide {
                let at = ((x0 + dx) % n, y);
                let edge = self.bounds(at);
                for l in self.piece(at).lines.iter().filter(|l| !l.closed) {
                    for line in cut(&l.street.line, &edge) {
                        out.push(MapStreet {
                            line,
                            ..l.street.clone()
                        });
                    }
                }
            }
        }
        out
    }
}

impl Signs for FromMap {
    fn along(&self, line: &[Point]) -> Vec<Sign> {
        let mut out = vec![];
        let mut seen = vec![];
        for p in line {
            let at = self.at(*p);
            if seen.contains(&at) {
                continue;
            }
            seen.push(at);
            for school in &self.piece(at).schools {
                // The place on the street that is nearest to a corner of the school, or the other way round.
                let corners = school
                    .iter()
                    .filter_map(|&c| crate::nearest_on(line, c).map(|n| (n.0, n.1)));
                let bends = line
                    .iter()
                    .filter_map(|&b| crate::nearest_on(school, b).map(|n| (n.0, b)));
                let near = corners.chain(bends).min_by(|a, b| a.0.total_cmp(&b.0));
                if let Some((off, at)) = near {
                    if off < SCHOOL {
                        out.push(Sign {
                            at,
                            kind: SignKind::School,
                        });
                    }
                }
            }
        }
        out
    }

    fn limits(&self) -> bool {
        false
    }
}

/// The parts of a line inside a box.
fn cut(line: &[Point], b: &Bounds) -> Vec<Vec<Point>> {
    let mut out: Vec<Vec<Point>> = vec![];
    let mut open = false;
    for w in line.windows(2) {
        let (p, q) = (w[0], w[1]);
        let d = (q.0 - p.0, q.1 - p.1);
        let (mut from, mut to) = (0.0f64, 1.0f64);
        for (dir, room) in [
            (-d.0, p.0 - b.west),
            (d.0, b.east - p.0),
            (-d.1, p.1 - b.south),
            (d.1, b.north - p.1),
        ] {
            if dir == 0.0 {
                if room < 0.0 {
                    to = -1.0;
                }
            } else if dir < 0.0 {
                from = from.max(room / dir);
            } else {
                to = to.min(room / dir);
            }
        }
        if from >= to {
            open = false;
            continue;
        }
        let at = |t: f64| (p.0 + d.0 * t, p.1 + d.1 * t);
        if !open || from > 0.0 {
            out.push(vec![if from > 0.0 { at(from) } else { p }]);
        }
        if let Some(l) = out.last_mut() {
            l.push(if to < 1.0 { at(to) } else { q });
        }
        open = to >= 1.0;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Prints how long a piece in the middle of a city takes to read: `cargo test -p yfgo-core a_piece -- --ignored --nocapture`
    #[test]
    #[ignore = "measures"]
    fn a_piece_is_read_quickly() {
        let f = std::path::PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/files/cp.pmtiles"));
        let m = FromMap::new(Tiles::open(&[f]).unwrap(), "en");
        let (x, y) = m.at((77.21795, 28.63165));
        let (mut n, mut lines) = (0, 0);
        let start = std::time::Instant::now();
        for dx in 0..5 {
            for dy in 0..5 {
                let p = m.read((x + dx - 2, y + dy - 2));
                n += (!p.lines.is_empty()) as u32;
                lines += p.lines.len();
            }
        }
        println!("{n} pieces with {lines} lines in {:?}", start.elapsed());
    }

    #[test]
    fn lines_are_cut_at_the_edge() {
        let b = Bounds {
            west: 0.0,
            south: 0.0,
            east: 1.0,
            north: 1.0,
        };
        let l = cut(
            &[(-1.0, 0.5), (0.5, 0.5), (0.6, 0.5), (0.6, 2.0), (0.8, 2.0), (0.8, 0.2)],
            &b,
        );
        assert_eq!(l.len(), 2);
        assert!((l[0][0].0).abs() < 1e-12 && l[0].len() == 4 && (l[0][3].1 - 1.0).abs() < 1e-12);
        assert!((l[1][0].1 - 1.0).abs() < 1e-12 && l[1][1] == (0.8, 0.2));
        assert!(cut(&[(2.0, 2.0), (3.0, 3.0)], &b).is_empty());
        assert_eq!(cut(&[(0.1, 0.1), (0.2, 0.2)], &b), vec![vec![(0.1, 0.1), (0.2, 0.2)]]);
    }
}
