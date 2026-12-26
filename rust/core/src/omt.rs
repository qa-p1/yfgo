//! OpenFreeMap speaks OpenMapTiles, and our own map speaks Protomaps. This turns a piece of the first into one of the second,
//! so that one style, one tap and one list of kinds do for both. <https://openmaptiles.org/schema/>
//!
//! Their pieces end at zoom 14 and ours at 15: a piece of zoom 15 is cut out of the one above it.
use crate::mvt::{self, unworld, world, Feature, Kind, Layer, Maker, Value};
use crate::{Error, Point, Result};
use std::borrow::Cow;

/// Their deepest zoom.
pub const DEEPEST: u8 = 14;

/// The piece that has to be loaded for a piece of ours.
pub fn from(z: u8, x: u32, y: u32) -> (u8, u32, u32) {
    let d = z.saturating_sub(DEEPEST);
    (z - d, x >> d, y >> d)
}

/// The edge around a piece, as a part of it: what is drawn there is not cut.
const EDGE: f64 = 1.0 / 32.0;

/// A box in the flat world.
struct Cut {
    west: f64,
    north: f64,
    east: f64,
    south: f64,
}

impl Cut {
    fn of(z: u8, x: u32, y: u32) -> Self {
        let n = 2f64.powi(z as i32);
        Self {
            west: (x as f64 - EDGE) / n,
            north: (y as f64 - EDGE) / n,
            east: (x as f64 + 1.0 + EDGE) / n,
            south: (y as f64 + 1.0 + EDGE) / n,
        }
    }

    fn has(&self, p: (f64, f64)) -> bool {
        (self.west..=self.east).contains(&p.0) && (self.north..=self.south).contains(&p.1)
    }

    /// The part of a stretch that is inside, by how far along it begins and ends.
    fn stretch(&self, a: (f64, f64), b: (f64, f64)) -> Option<(f64, f64)> {
        let (mut from, mut to) = (0f64, 1f64);
        let d = (b.0 - a.0, b.1 - a.1);
        for (p, q) in [
            (-d.0, a.0 - self.west),
            (d.0, self.east - a.0),
            (-d.1, a.1 - self.north),
            (d.1, self.south - a.1),
        ] {
            if p == 0.0 {
                if q < 0.0 {
                    return None;
                }
            } else if p < 0.0 {
                from = from.max(q / p);
            } else {
                to = to.min(q / p);
            }
        }
        (from <= to).then_some((from, to))
    }

    fn line(&self, l: &[Point]) -> Vec<Vec<Point>> {
        let l: Vec<_> = l.iter().map(|p| world(*p)).collect();
        let mix = |a: (f64, f64), b: (f64, f64), k: f64| (a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k);
        let (mut out, mut now): (Vec<Vec<Point>>, Vec<Point>) = (vec![], vec![]);
        for w in l.windows(2) {
            let Some((a, b)) = self.stretch(w[0], w[1]) else {
                if now.len() > 1 {
                    out.push(std::mem::take(&mut now));
                }
                now.clear();
                continue;
            };
            if now.is_empty() {
                now.push(unworld(mix(w[0], w[1], a)));
            }
            now.push(unworld(mix(w[0], w[1], b)));
            if b < 1.0 {
                out.push(std::mem::take(&mut now));
            }
        }
        if now.len() > 1 {
            out.push(now);
        }
        out
    }

    /// Keeps the direction of the ring, so a hole stays a hole.
    fn ring(&self, r: &[Point]) -> Vec<Point> {
        let mut l: Vec<_> = r.iter().map(|p| world(*p)).collect();
        for side in 0..4 {
            let inside = |p: (f64, f64)| match side {
                0 => p.0 >= self.west,
                1 => p.0 <= self.east,
                2 => p.1 >= self.north,
                _ => p.1 <= self.south,
            };
            let cross = |a: (f64, f64), b: (f64, f64)| match side {
                0 | 1 => {
                    let x = if side == 0 { self.west } else { self.east };
                    (x, a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0))
                }
                _ => {
                    let y = if side == 2 { self.north } else { self.south };
                    (a.0 + (b.0 - a.0) * (y - a.1) / (b.1 - a.1), y)
                }
            };
            let mut next = Vec::with_capacity(l.len() + 4);
            for (i, &b) in l.iter().enumerate() {
                let a = l[(i + l.len() - 1) % l.len()];
                if inside(a) != inside(b) {
                    next.push(cross(a, b));
                }
                if inside(b) {
                    next.push(b);
                }
            }
            l = next;
            if l.len() < 3 {
                return vec![];
            }
        }
        l.into_iter().map(unworld).collect()
    }

    fn parts<'a>(&self, f: &'a Feature) -> Cow<'a, [Vec<Point>]> {
        let whole = f.parts.iter().flatten().all(|p| self.has(world(*p)));
        if whole {
            return Cow::Borrowed(&f.parts);
        }
        let l: Vec<Vec<Point>> = match f.kind {
            Kind::Point => vec![f
                .parts
                .iter()
                .flatten()
                .copied()
                .filter(|p| self.has(world(*p)))
                .collect()],
            Kind::Line => f.parts.iter().flat_map(|p| self.line(p)).collect(),
            Kind::Area => f.parts.iter().map(|p| self.ring(p)).collect(),
        };
        Cow::Owned(l.into_iter().filter(|p| !p.is_empty()).collect())
    }
}

/// Their numbers end with the kind of the thing, ours begin with it.
fn id(theirs: u64) -> u64 {
    match theirs % 10 {
        k @ 1..=3 => k << 44 | (theirs / 10),
        _ => 0,
    }
}

type Tags<'a> = Vec<(&'a str, Value)>;

fn put<'a>(t: &mut Tags<'a>, key: &'a str, v: &str) {
    if !v.is_empty() {
        t.push((key, Value::Text(v.into())));
    }
}

/// `name`, and `name:xx` for each language.
fn names<'a>(l: &'a Layer, f: &'a Feature, t: &mut Tags<'a>) {
    for (k, v) in l.tags(f) {
        let own = k == "name" || k.strip_prefix("name:").is_some_and(|c| (2..=3).contains(&c.len()));
        if own && v.text().is_some_and(|v| !v.is_empty()) {
            t.push((k, v.clone()));
        }
    }
}

/// Something that lies in the piece, or runs through it.
struct Work<'a> {
    to: Maker,
    cut: Cut,
    at: (u8, u32, u32),
    layer: &'a Layer,
}

impl<'a> Work<'a> {
    fn put(&mut self, layer: &str, f: &Feature, tags: &Tags) {
        let parts = self.cut.parts(f);
        if parts.iter().any(|p| !p.is_empty()) {
            self.to.put(layer, id(f.id), f.kind, &parts, tags, self.at);
        }
    }

    /// Only a point of it, for a name.
    fn point(&mut self, layer: &str, f: &Feature, tags: &Tags) {
        let long = f.parts.iter().max_by_key(|p| p.len());
        let Some(p) = long.and_then(|p| p.get(p.len() / 2)).copied() else {
            return;
        };
        if self.cut.has(world(p)) {
            self.to.put(layer, id(f.id), Kind::Point, &[vec![p]], tags, self.at);
        }
    }

    fn text(&self, f: &Feature, k: &str) -> &'a str {
        self.layer.text(f, k).unwrap_or("")
    }

    fn feature(&mut self, f: &'a Feature) {
        let l = self.layer;
        let (class, sub) = (self.text(f, "class"), self.text(f, "subclass"));
        let mut t: Tags = vec![];
        match l.name.as_str() {
            "water" | "waterway" => {
                put(&mut t, "kind", if class.is_empty() { "water" } else { class });
                if f.kind == Kind::Line && l.text(f, "brunnel") == Some("tunnel") {
                    return;
                }
                names(l, f, &mut t);
                self.put("water", f, &t);
            }
            "water_name" => {
                put(&mut t, "kind", if class.is_empty() { "water" } else { class });
                names(l, f, &mut t);
                self.point("water", f, &t);
            }
            "landcover" | "landuse" => {
                put(&mut t, "kind", ground(class, sub));
                self.put("landuse", f, &t);
            }
            "park" => {
                let kind = if class.is_empty() { "park" } else { class };
                put(&mut t, "kind", kind);
                if f.kind == Kind::Area {
                    self.put("landuse", f, &t);
                } else {
                    names(l, f, &mut t);
                    t.push(("min_zoom", Value::Number(11.0 + rank(l, f).min(4.0))));
                    self.point("pois", f, &t);
                }
            }
            "aeroway" => {
                if f.kind == Kind::Line {
                    put(&mut t, "kind", "aeroway");
                    put(&mut t, "kind_detail", class);
                    self.put("roads", f, &t);
                } else {
                    put(&mut t, "kind", class);
                    self.put("landuse", f, &t);
                }
            }
            "transportation" => self.road(f, class, sub),
            "transportation_name" => {
                // Their names are lines of their own, so no street may be drawn along them.
                put(&mut t, "kind", "name");
                put(&mut t, "ref", self.text(f, "ref"));
                names(l, f, &mut t);
                if t.len() > 1 {
                    self.put("roads", f, &t);
                }
            }
            "boundary" => {
                if l.yes(f, "maritime") {
                    return;
                }
                let level = l.number(f, "admin_level").unwrap_or(0.0);
                let kind = match level as u8 {
                    2 => "country",
                    3 | 4 => "region",
                    5 | 6 => "county",
                    _ => return,
                };
                put(&mut t, "kind", kind);
                t.push(("kind_detail", Value::Number(level)));
                if l.yes(f, "disputed") {
                    t.push(("disputed", Value::Bool(true)));
                }
                self.put("boundaries", f, &t);
            }
            "building" => {
                put(&mut t, "kind", "building");
                for (theirs, ours) in [("render_height", "height"), ("render_min_height", "min_height")] {
                    if let Some(h) = l.number(f, theirs).filter(|h| *h > 0.0) {
                        t.push((ours, Value::Number(h)));
                    }
                }
                if !l.yes(f, "hide_3d") {
                    self.put("buildings", f, &t);
                }
            }
            "housenumber" => {
                put(&mut t, "kind", "address");
                put(&mut t, "addr_housenumber", self.text(f, "housenumber"));
                self.put("buildings", f, &t);
            }
            "place" => {
                let (kind, detail, from) = town(class, rank(l, f));
                put(&mut t, "kind", kind);
                put(&mut t, "kind_detail", detail);
                names(l, f, &mut t);
                t.push(("min_zoom", Value::Number(from)));
                self.put("places", f, &t);
            }
            "mountain_peak" => {
                put(&mut t, "kind", if class.is_empty() { "peak" } else { class });
                names(l, f, &mut t);
                if let Some(h) = l.number(f, "ele") {
                    t.push(("elevation", Value::Number(h)));
                }
                t.push(("min_zoom", Value::Number(9.0 + rank(l, f).min(5.0))));
                self.put("pois", f, &t);
            }
            "aerodrome_label" => {
                put(&mut t, "kind", "aerodrome");
                put(&mut t, "iata", self.text(f, "iata"));
                names(l, f, &mut t);
                let from = if class == "international" { 8.0 } else { 11.0 };
                t.push(("min_zoom", Value::Number(from)));
                self.put("pois", f, &t);
            }
            "poi" => {
                put(&mut t, "kind", poi(class, sub));
                match class {
                    "place_of_worship" if sub != class => put(&mut t, "religion", sub),
                    "pitch" | "stadium" if sub != class => put(&mut t, "sport", sub),
                    _ => {}
                }
                names(l, f, &mut t);
                let known = matches!(
                    class,
                    "hospital" | "college" | "stadium" | "museum" | "attraction" | "zoo" | "castle" | "railway"
                );
                let from = match rank(l, f) {
                    r if r <= 3.0 => 13.0,
                    r if r <= 10.0 => 14.0,
                    r if r <= 30.0 => 15.0,
                    _ => 16.0,
                };
                t.push(("min_zoom", Value::Number(from - known as u8 as f64)));
                self.put("pois", f, &t);
            }
            _ => {}
        }
    }

    fn road(&mut self, f: &Feature, class: &str, sub: &str) {
        let l = self.layer;
        let mut t: Tags = vec![];
        let ramp = l.yes(f, "ramp");
        let (kind, detail): (&str, Cow<str>) = match class {
            "motorway" => ("highway", if ramp { "motorway_link".into() } else { class.into() }),
            "trunk" | "primary" | "secondary" | "tertiary" => (
                "major_road",
                if ramp {
                    format!("{class}_link").into()
                } else {
                    class.into()
                },
            ),
            "minor" => ("minor_road", if sub.is_empty() { "residential" } else { sub }.into()),
            "service" => ("minor_road", "service".into()),
            "busway" | "bus_guideway" => ("minor_road", "busway".into()),
            "track" => ("path", "track".into()),
            "path" => ("path", if sub.is_empty() { "path" } else { sub }.into()),
            "raceway" => ("other", "raceway".into()),
            "pier" => ("path", "pier".into()),
            "rail" | "transit" => ("rail", if sub.is_empty() { class } else { sub }.into()),
            "ferry" => ("ferry", "ferry".into()),
            "aerialway" | "cable_car" | "gondola" => ("aerialway", if sub.is_empty() { class } else { sub }.into()),
            _ => return, // what is being built, and bridges as areas
        };
        put(&mut t, "kind", kind);
        put(&mut t, "kind_detail", &detail);
        match l.text(f, "brunnel") {
            Some("bridge") => t.push(("is_bridge", Value::Bool(true))),
            Some("tunnel") => t.push(("is_tunnel", Value::Bool(true))),
            _ => {}
        }
        if ramp {
            t.push(("is_link", Value::Bool(true)));
        }
        if l.number(f, "oneway").is_some_and(|n| n != 0.0) {
            t.push(("oneway", Value::Text("yes".into())));
        }
        for k in ["service", "surface", "access", "network"] {
            put(&mut t, k, self.text(f, k));
        }
        if f.kind != Kind::Point {
            self.put("roads", f, &t);
        }
    }
}

fn rank(l: &Layer, f: &Feature) -> f64 {
    l.number(f, "rank").unwrap_or(40.0).max(1.0)
}

fn ground<'a>(class: &'a str, sub: &'a str) -> &'a str {
    match (class, sub) {
        ("ice", _) => "glacier",
        ("rock", "") => "bare_rock",
        ("wood", "") => "wood",
        ("", s) => s,
        (c, "") => c,
        (_, s) => s,
    }
}

fn town(class: &str, rank: f64) -> (&'static str, &'static str, f64) {
    match class {
        "continent" => ("continent", "continent", 0.0),
        "country" => ("country", "country", (rank / 2.0).clamp(1.0, 5.0)),
        "state" | "province" => ("region", "state", 4.0 + (rank / 2.0).min(3.0)),
        "city" => ("locality", "city", (rank * 0.7).clamp(2.0, 9.0)),
        "town" => ("locality", "town", (rank * 0.7).clamp(7.0, 11.0)),
        "village" => ("locality", "village", 11.0),
        "hamlet" | "isolated_dwelling" => ("locality", "hamlet", 13.0),
        "suburb" | "borough" => ("neighbourhood", "suburb", 11.0),
        "quarter" => ("neighbourhood", "quarter", 13.0),
        "island" => ("island", "island", 10.0),
        _ => ("neighbourhood", "neighbourhood", 14.0),
    }
}

fn poi<'a>(class: &'a str, sub: &'a str) -> &'a str {
    match (class, sub) {
        // Here the second word is a belief, a sport or a kind of sign.
        ("place_of_worship" | "pitch" | "stadium" | "information", _) => class,
        ("railway", "subway" | "light_rail" | "monorail" | "") => "station",
        ("bus", "" | "bus") => "bus_stop",
        (c, "") => c,
        (_, s) => s,
    }
}

/// Turns a piece of OpenMapTiles, not packed any more, into the piece `z/x/y` of our own kind. `plain` is the piece that
/// [`from`] names.
pub fn convert(plain: &[u8], z: u8, x: u32, y: u32) -> Result<Vec<u8>> {
    if z > 22 || x >> z != 0 || y >> z != 0 {
        return Err(Error::Nothing("there is no such piece".into()));
    }
    let (sz, sx, sy) = from(z, x, y);
    let layers = mvt::read(plain, sz, sx, sy, &[])?;
    let cut = Cut::of(z, x, y);
    let mut to = Maker::new();
    // They draw land by leaving it out, we draw it.
    let land: Vec<Point> = [
        (cut.west, cut.north),
        (cut.east, cut.north),
        (cut.east, cut.south),
        (cut.west, cut.south),
    ]
    .map(unworld)
    .to_vec();
    if !layers.is_empty() {
        let t = [("kind", Value::Text("earth".into()))];
        to.put("earth", 0, Kind::Area, &[land], &t, (z, x, y));
    }
    let mut w = Work {
        to,
        cut,
        at: (z, x, y),
        layer: match layers.first() {
            Some(l) => l,
            None => return Ok(vec![]),
        },
    };
    for l in &layers {
        w.layer = l;
        l.features.iter().for_each(|f| w.feature(f));
    }
    Ok(w.to.finish())
}

#[cfg(test)]
mod tests {
    use super::*;

    const AT: (u8, u32, u32) = (14, 11706, 6831);

    /// A point inside the piece, by parts of its side.
    fn p(x: f64, y: f64) -> Point {
        let n = 2f64.powi(14);
        unworld(((AT.1 as f64 + x) / n, (AT.2 as f64 + y) / n))
    }
    fn text(k: &'static str, v: &str) -> (&'static str, Value) {
        (k, Value::Text(v.into()))
    }
    fn made(m: Maker, z: u8, x: u32, y: u32) -> Vec<Layer> {
        mvt::read(&convert(&m.finish(), z, x, y).unwrap(), z, x, y, &[]).unwrap()
    }
    fn of<'a>(l: &'a [Layer], name: &str) -> &'a Layer {
        l.iter().find(|l| l.name == name).unwrap()
    }

    #[test]
    fn a_house_far_away_has_its_street_and_number() {
        let mut m = Maker::new();
        let (near, far) = ([vec![p(0.1, 0.2), p(0.9, 0.2)]], [vec![p(0.1, 0.8), p(0.9, 0.8)]]);
        for (l, name) in [(&near, "Broadway"), (&far, "7th Avenue")] {
            let named = [text("name", name), text("class", "minor")];
            m.put("transportation_name", 0, Kind::Line, l, &named, AT);
        }
        let number = [text("housenumber", "1535")];
        m.put("housenumber", 11, Kind::Point, &[vec![p(0.2, 0.21)]], &number, AT);
        let piece = convert(&m.finish(), 15, AT.1 * 2, AT.2 * 2).unwrap();
        let at = |x, y| crate::pack::pieces::street_at(&piece, 15, AT.1 * 2, AT.2 * 2, p(x, y)).unwrap();
        let (street, house, metres) = at(0.2, 0.212).unwrap();
        assert_eq!((street.as_str(), house.as_str()), ("Broadway", "1535"));
        assert!(metres < 40.0, "{metres}");
        // Along the street, but not at the house.
        let (street, house, _) = at(0.4, 0.21).unwrap();
        assert_eq!((street.as_str(), house.as_str()), ("Broadway", ""));
        assert!(at(0.2, 0.45).is_none(), "nothing is near");
    }

    #[test]
    fn streets_names_and_places_get_our_words() {
        let mut m = Maker::new();
        let line = [vec![p(0.1, 0.1), p(0.4, 0.1)]];
        let ramp = [
            text("class", "trunk"),
            ("ramp", Value::Number(1.0)),
            text("brunnel", "bridge"),
        ];
        m.put("transportation", 0, Kind::Line, &line, &ramp, AT);
        let steps = [text("class", "path"), text("subclass", "steps")];
        m.put("transportation", 0, Kind::Line, &line, &steps, AT);
        let name = [
            text("name", "जनपथ"),
            text("name:en", "Janpath"),
            text("name:latin", "Janpath"),
            text("class", "minor"),
        ];
        m.put("transportation_name", 0, Kind::Line, &line, &name, AT);
        let temple = [
            text("class", "place_of_worship"),
            text("subclass", "hindu"),
            text("name", "Hanuman Mandir"),
            ("rank", Value::Number(2.0)),
        ];
        m.put("poi", 425_431, Kind::Point, &[vec![p(0.5, 0.5)]], &temple, AT);
        let city = [
            text("class", "city"),
            text("name", "New Delhi"),
            ("rank", Value::Number(1.0)),
        ];
        m.put("place", 161, Kind::Point, &[vec![p(0.2, 0.7)]], &city, AT);
        let l = made(m, AT.0, AT.1, AT.2);
        assert_eq!(of(&l, "earth").features.len(), 1);
        let r = of(&l, "roads");
        assert_eq!(r.text(&r.features[0], "kind_detail"), Some("trunk_link"));
        assert!(r.yes(&r.features[0], "is_bridge") && r.yes(&r.features[0], "is_link"));
        assert_eq!(r.text(&r.features[1], "kind_detail"), Some("steps"));
        let n = &r.features[2];
        assert_eq!(
            (r.text(n, "kind"), r.text(n, "name:en"), r.text(n, "name:latin")),
            (Some("name"), Some("Janpath"), None)
        );
        let pois = of(&l, "pois");
        let t = &pois.features[0];
        assert_eq!(t.id, 1 << 44 | 42_543);
        assert_eq!(
            (
                pois.text(t, "kind"),
                pois.text(t, "religion"),
                pois.number(t, "min_zoom")
            ),
            (Some("place_of_worship"), Some("hindu"), Some(13.0))
        );
        let places = of(&l, "places");
        assert_eq!(places.text(&places.features[0], "kind_detail"), Some("city"));
    }

    #[test]
    fn a_piece_of_zoom_15_is_a_quarter_of_theirs() {
        let mut m = Maker::new();
        let hole = vec![p(0.7, 0.7), p(0.7, 0.8), p(0.8, 0.8), p(0.8, 0.7)];
        let lake = [vec![p(0.3, 0.3), p(0.9, 0.3), p(0.9, 0.9), p(0.3, 0.9)], hole];
        m.put("water", 0, Kind::Area, &lake, &[text("class", "lake")], AT);
        let zigzag = [vec![p(0.1, 0.6), p(0.9, 0.6), p(0.9, 0.2), p(0.1, 0.2)]];
        m.put(
            "transportation",
            0,
            Kind::Line,
            &zigzag,
            &[text("class", "primary")],
            AT,
        );
        m.put(
            "housenumber",
            11,
            Kind::Point,
            &[vec![p(0.2, 0.2)]],
            &[text("housenumber", "7")],
            AT,
        );
        assert_eq!(from(15, AT.1 * 2 + 1, AT.2 * 2 + 1), AT);
        let l = made(m, 15, AT.1 * 2 + 1, AT.2 * 2 + 1);
        assert!(
            l.iter().all(|l| l.name != "buildings"),
            "that house is in another quarter"
        );
        let (w, r) = (of(&l, "water"), of(&l, "roads"));
        assert_eq!(w.features[0].parts.len(), 2, "the lake keeps its island");
        // Nothing goes further than the edge.
        let cut = Cut::of(15, AT.1 * 2 + 1, AT.2 * 2 + 1);
        for q in w
            .features
            .iter()
            .chain(&r.features)
            .flat_map(|f| f.parts.iter().flatten())
        {
            let q = world(*q);
            assert!(q.0 > cut.west - 1e-7 && q.0 < cut.east + 1e-7 && q.1 > cut.north - 1e-7);
        }
        assert_eq!(
            r.features[0].parts.len(),
            1,
            "one of the two lines is in this quarter: {:?}",
            r.features[0].parts
        );
    }

    /// Real pieces, from the folder in `YFGO_OMT` or `tests/files/omt`. `.github/workflows/far.yml` records them and runs
    /// these tests on them; where nobody has put them, the tests that need them say so and end.
    fn real(name: &str) -> Option<Vec<u8>> {
        let dir = std::env::var("YFGO_OMT").map_or(crate::testing::file("omt"), std::path::PathBuf::from);
        let Ok(b) = std::fs::read(dir.join(name)) else {
            assert!(std::env::var("YFGO_OMT").is_err(), "{name} was not recorded");
            eprintln!("skipped: {name} is not here");
            return None;
        };
        Some(crate::area::format::unpack(&b, crate::area::Pack::Gzip, 64 << 20).unwrap())
    }

    #[test]
    fn a_real_piece_of_delhi_reads_like_our_own() {
        let Some(theirs) = real("delhi-14-11706-6831.pbf") else {
            return;
        };
        let l = mvt::read(&convert(&theirs, 14, 11706, 6831).unwrap(), 14, 11706, 6831, &[]).unwrap();
        for n in ["earth", "roads", "buildings", "pois", "places", "landuse"] {
            assert!(!of(&l, n).features.is_empty(), "{n}");
        }
        let r = of(&l, "roads");
        let has = |k: &str| r.features.iter().any(|f| r.text(f, "kind_detail") == Some(k));
        let mut all: Vec<_> = r.features.iter().filter_map(|f| r.text(f, "kind_detail")).collect();
        all.sort_unstable();
        all.dedup();
        for k in ["secondary", "residential", "service", "footway"] {
            assert!(has(k), "no {k} in {all:?}");
        }
        // Most streets of Delhi have only their plain name, which is in Latin letters there.
        assert!(
            r.features.iter().any(|f| r.text(f, "name") == Some("Janpath")),
            "no Janpath"
        );
        // Our own map of the same place, from the other maker, has mostly the same signs.
        let own = crate::tiles::Tiles::open(&[crate::testing::file("cp.pmtiles")]).unwrap();
        let mine = mvt::read(&own.get(14, 11706, 6831).unwrap(), 14, 11706, 6831, &["pois"]).unwrap();
        let p = of(&l, "pois");
        let kinds: std::collections::HashMap<u64, &str> = p
            .features
            .iter()
            .filter_map(|f| Some((f.id, p.text(f, "kind")?)))
            .collect();
        let (mut same, mut both) = (0, 0);
        for f in &mine[0].features {
            if let (Some(a), Some(b)) = (kinds.get(&f.id), mine[0].text(f, "kind")) {
                both += 1;
                same += (*a == b) as usize;
            }
        }
        assert!(both > 40 && same * 10 > both * 9, "{same} of {both}");
    }

    #[test]
    fn pieces_from_far_away_have_countries_and_borders() {
        let (Some(far), Some(berlin)) = (real("delhi-5-22-13.pbf"), real("berlin-14-8802-5373.pbf")) else {
            return;
        };
        let l = mvt::read(&convert(&far, 5, 22, 13).unwrap(), 5, 22, 13, &[]).unwrap();
        let p = of(&l, "places");
        let has = |k: &str| p.features.iter().any(|f| p.text(f, "kind_detail") == Some(k));
        assert!(has("country") && has("state") && has("city"));
        assert!(!of(&l, "boundaries").features.is_empty() && !of(&l, "roads").features.is_empty());
        let start = std::time::Instant::now();
        convert(&berlin, 14, 8802, 5373).unwrap();
        let quarter = convert(&berlin, 15, 17605, 10746).unwrap();
        assert!(
            !quarter.is_empty() && start.elapsed().as_secs() < 3,
            "{:?}",
            start.elapsed()
        );
    }

    #[test]
    fn nonsense_is_no_crash() {
        assert!(convert(&[1, 2, 3], 3, 1, 1).is_err());
        assert_eq!(convert(&[], 3, 1, 1).unwrap(), Vec::<u8>::new());
        assert!(convert(&[], 3, 9, 1).is_err());
    }
}
