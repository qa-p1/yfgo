//! What the pieces of the map know that can be searched for: places with a name, streets with their houses, quarters and
//! towns, and how large parks and lakes are.
use crate::area::format::{first, number, piece_of, unpack, Entry};
use crate::geo;
use crate::mvt::{self, unworld, Feature, Kind as Form, Layer};
use crate::search::kinds::kinds;
use crate::search::{Builder, Place, Street};
use crate::tiles::File;
use crate::{metres, Bounds, Error, Point, Result, Stop};
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;

/// Metres that a line may move when points are left out.
const FINE: f64 = 2.5;
/// A house belongs to a street that is not further away.
const HOUSE: f64 = 150.0;
/// A point is on a street, or at a house, that is not further away. The index has the same.
const STREET: f64 = 200.0;
const DOOR: f64 = 40.0;
/// Pieces that are read at once.
const ROUND: usize = 512;
/// Streets are written when the reading leaves a square of this zoom, about 40 km.
const BLOCK: u8 = 10;

/// Quarters, towns and cities, to say where a place is.
#[derive(Default)]
pub struct Areas {
    list: Vec<Area>,
    squares: HashMap<(i32, i32), Vec<u32>>,
    /// What was looked up already, by hundredths of a degree.
    near: Mutex<HashMap<(i32, i32), Vec<u32>>>,
}

#[derive(Clone)]
struct Area {
    at: Point,
    name: String,
    /// So far it reaches: a place 2 km from a village is in it, one 20 km from a city too.
    reach: f64,
    /// A city or town, not a part of one.
    whole: bool,
}

fn square(at: Point) -> (i32, i32) {
    ((at.0 * 4.0).floor() as i32, (at.1 * 4.0).floor() as i32)
}

/// Each core gets one of its own, so that they need not wait for each other.
impl Clone for Areas {
    fn clone(&self) -> Self {
        Self {
            list: self.list.clone(),
            squares: self.squares.clone(),
            near: Mutex::default(),
        }
    }
}

impl Areas {
    /// Whether a place of this kind can be an area.
    pub fn takes(kind: crate::search::Kind) -> bool {
        matches!(kinds().about(kind).id.as_str(), "city" | "town" | "village" | "suburb")
    }

    pub fn put(&mut self, p: &Place) {
        let people = p.more("population").and_then(|n| n.parse::<f64>().ok()).unwrap_or(0.0);
        let (reach, whole) = match kinds().about(p.kind).id.as_str() {
            "city" => ((people.sqrt() * 14.0).clamp(9_000.0, 45_000.0), true),
            "town" => ((people.sqrt() * 18.0).clamp(4_000.0, 12_000.0), true),
            "village" => (2_500.0, true),
            "suburb" => (2_000.0, false),
            _ => return,
        };
        if p.name.is_empty() {
            return;
        }
        if let Ok(n) = self.near.get_mut() {
            n.clear();
        }
        self.squares
            .entry(square(p.at))
            .or_default()
            .push(self.list.len() as u32);
        self.list.push(Area {
            at: p.at,
            name: p.name.clone(),
            reach,
            whole,
        });
    }

    /// "Paharganj, New Delhi". Empty where nothing is known.
    pub fn of(&self, at: Point, but: &str) -> String {
        match self.both(at, but) {
            (Some(p), Some(w)) if p != w => format!("{p}, {w}"),
            (Some(p), _) => p.into(),
            (None, w) => w.unwrap_or("").into(),
        }
    }

    /// Only the town or city.
    pub fn whole(&self, at: Point, but: &str) -> String {
        self.both(at, but).1.unwrap_or("").into()
    }

    /// The areas that may reach into a hundredth of a degree. Many places lie in each, so this is looked up once.
    fn reaching(&self, spot: (i32, i32)) -> Vec<u32> {
        let at = ((spot.0 as f64 + 0.5) / 100.0, (spot.1 as f64 + 0.5) / 100.0);
        let wide = (45_000.0 / 111_000.0 / at.1.to_radians().cos().max(0.05) * 4.0).ceil() as i32 + 1;
        let (x, y) = square(at);
        let mut out = vec![];
        for j in y - 3..=y + 3 {
            for i in x - wide..=x + wide {
                let i = (i + 720).rem_euclid(1440) - 720;
                // From the middle of the spot to its corner it is less than 800 m.
                out.extend(self.squares.get(&(i, j)).into_iter().flatten().copied().filter(|&a| {
                    let a = &self.list[a as usize];
                    metres(at, a.at) < a.reach + 800.0
                }));
            }
        }
        out
    }

    fn both(&self, at: Point, but: &str) -> (Option<&str>, Option<&str>) {
        // Part, whole: how far compared with how far it reaches.
        let mut best: [Option<(f64, &str)>; 2] = [None, None];
        let spot = ((at.0 * 100.0).floor() as i32, (at.1 * 100.0).floor() as i32);
        let mut near = self.near.lock().unwrap_or_else(|e| e.into_inner());
        for &a in near.entry(spot).or_insert_with(|| self.reaching(spot)).iter() {
            let a = &self.list[a as usize];
            let d = metres(at, a.at) / a.reach;
            let b = &mut best[a.whole as usize];
            if d < 1.0 && a.name != but && b.is_none_or(|b| d < b.0) {
                *b = Some((d, &a.name));
            }
        }
        (best[0].map(|b| b.1), best[1].map(|b| b.1))
    }
}

/// Places in few bytes: they wait here until the places of the world are read.
#[derive(Default)]
pub struct Shelf {
    raw: Vec<u8>,
    at: HashMap<u64, u32>,
}

impl Shelf {
    pub fn has(&self, id: u64) -> bool {
        self.at.contains_key(&id)
    }
    pub fn put(&mut self, p: &Place) {
        // A shelf of 4 GB is more than any device has.
        if let (Ok(at), false) = (u32::try_from(self.raw.len()), self.has(p.id)) {
            self.at.insert(p.id, at);
            p.write(p.kind.0 as u64, &mut self.raw);
        }
    }
    pub fn get(&self, id: u64) -> Option<Place> {
        let list: Vec<_> = kinds().all().map(|k| k.0).collect();
        Place::read(&self.raw, &mut (*self.at.get(&id)? as usize), &list).ok()
    }
    pub fn ids(&self) -> Vec<u64> {
        let mut l: Vec<(u32, u64)> = self.at.iter().map(|(i, a)| (*a, *i)).collect();
        l.sort_unstable();
        l.into_iter().map(|l| l.1).collect()
    }
    pub fn len(&self) -> usize {
        self.at.len()
    }
    pub fn is_empty(&self) -> bool {
        self.at.is_empty()
    }
}

/// Everything from the map of a region, but the streets, which go straight into the index.
#[derive(Default)]
pub struct Found {
    pub places: Shelf,
    pub areas: Areas,
    /// Square metres of parks, lakes and so on, by the number of the thing.
    pub sizes: HashMap<u64, f32>,
}

/// From one piece.
#[derive(Default)]
struct One {
    places: Vec<Place>,
    roads: Vec<Road>,
    houses: Vec<(String, Point, usize)>,
    sizes: Vec<(u64, f32)>,
}

struct Road {
    name: String,
    names: Vec<(String, String)>,
    lines: Vec<Vec<Point>>,
}

fn box_of(z: u8, x: u32, y: u32) -> Bounds {
    let n = 2f64.powi(z as i32);
    let a = unworld((x as f64 / n, (y + 1) as f64 / n));
    let b = unworld(((x + 1) as f64 / n, y as f64 / n));
    Bounds {
        west: a.0,
        south: a.1,
        east: b.0,
        north: b.1,
    }
}

/// `name:hi` and so on. `pgf:name:hi` is a list of drawn letters and no name.
fn names(l: &Layer, f: &Feature, name: &str) -> Vec<(String, String)> {
    l.tags(f)
        .filter_map(|(k, v)| Some((k.strip_prefix("name:")?, v.text()?)))
        .filter(|(k, v)| k.len() <= 7 && !v.is_empty() && *v != name)
        .map(|(k, v)| (k.into(), v.into()))
        .collect()
}

/// A point of the layers `pois`, `places` and `water` with the tags that OpenStreetMap would have.
fn place(l: &Layer, f: &Feature, at: Point) -> Option<Place> {
    let kind = l.text(f, "kind")?;
    let detail = l.text(f, "kind_detail").unwrap_or("");
    let mut tags: Vec<(String, String)> = vec![];
    let mut put = |k: &str, v: &str| tags.push((k.into(), v.into()));
    match (l.name.as_str(), kind) {
        ("places", "country") => put("place", "country"),
        ("places", "region") => put("place", "state"),
        ("places", k) => put("place", if detail.is_empty() { k } else { detail }),
        ("water", k) => put("natural", if detail.is_empty() { k } else { detail }),
        // Houses with a name, parts of railways and things on the street: nobody looks for them by name.
        (
            _,
            "residential" | "commercial" | "retail" | "industrial" | "construction" | "building" | "yes"
            | "administrative",
        ) => {
            put("office", "yes");
        }
        (
            _,
            "tree" | "crossing" | "traffic_signals" | "waste_basket" | "street_lamp" | "switch" | "signal"
            | "buffer_stop" | "railway_crossing" | "level_crossing" | "stop" | "corridor" | "room" | "fixme"
            | "tertiary" | "secondary" | "primary" | "mini_roundabout" | "ticket_validator" | "vending_machine"
            | "turning_circle" | "motorway_junction",
        ) => return None,
        (_, "station") => {
            put("railway", "station");
            put("station", detail);
        }
        (_, "bus_stop") => put("highway", "bus_stop"),
        (_, "place_of_worship") => {
            put("amenity", "place_of_worship");
            put("religion", detail);
        }
        (_, k) => {
            // "clothes;bag;shoes" is mostly the first.
            put("amenity", k.split(';').next().unwrap_or(k));
            put("cuisine", detail);
        }
    }
    let name = l.text(f, "name").unwrap_or("");
    put("name", name);
    for k in ["wikidata", "population", "iata"] {
        match l.get(f, k) {
            Some(mvt::Value::Text(t)) => put(k, t),
            Some(mvt::Value::Number(n)) if *n > 0.0 => put(k, &format!("{n}")),
            _ => {}
        }
    }
    if let Some(e) = l.number(f, "elevation") {
        put("ele", &format!("{e}"));
    }
    let id = if f.id > 0 {
        f.id
    } else {
        crate::search::other_id(&format!("{name} {:.5} {:.5}", at.0, at.1))
    };
    let tags: Vec<(&str, &str)> = tags.iter().map(|t| (t.0.as_str(), t.1.as_str())).collect();
    let mut p = Place::from_tags(id, at, &tags)?;
    p.names.extend(names(l, f, name));
    p.known = p.completeness();
    if l.name == "places" {
        let rank = l.number(f, "population_rank").unwrap_or(0.0) as f32;
        p.known += match kinds().about(p.kind).id.as_str() {
            "country" => 0.8,
            "state" => 0.6,
            "city" => 0.2 + rank * 0.035,
            "town" => 0.15 + rank * 0.03,
            _ => 0.1 + rank * 0.02,
        };
    } else if let Some(z) = l.number(f, "min_zoom") {
        // What the map shows early is large or important.
        p.known += (15.0 - z as f32).clamp(0.0, 5.0) * 0.04;
    }
    p.known = p.known.min(1.0);
    Some(p)
}

fn read_one(file: &File, e: Entry, raw: &[u8]) -> Result<One> {
    let (z, x, y) = piece_of(e.id);
    one_of(&unpack(raw, file.head.tiles, 64 << 20)?, z, x, y)
}

/// The street and the number of the house at a point, and the metres to the street, out of the one piece of the map that the
/// point lies in. For where no map is saved: the lists of places of the whole world have no streets.
pub fn street_at(plain: &[u8], z: u8, x: u32, y: u32, at: Point) -> Result<Option<(String, String, f64)>> {
    let one = one_of(plain, z, x, y)?;
    let mut best: Option<(f64, usize)> = None;
    for (i, r) in one.roads.iter().enumerate() {
        for w in r.lines.iter().flat_map(|l| l.windows(2)) {
            let d = geo::beside(at, w[0], w[1]);
            if d < STREET && best.is_none_or(|b| d < b.0) {
                best = Some((d, i));
            }
        }
    }
    let mut house: Option<(f64, usize)> = None;
    for (i, h) in one.houses.iter().enumerate() {
        let d = metres(h.1, at);
        if d < DOOR && house.is_none_or(|b| d < b.0) {
            house = Some((d, i));
        }
    }
    // The street of the house, which at a corner is not always the nearest one.
    Ok(match (house, best) {
        (Some((_, h)), _) => {
            let (number, _, road) = &one.houses[h];
            let far = best.map_or(0.0, |b| b.0);
            Some((one.roads[*road].name.clone(), number.clone(), far))
        }
        (None, Some((d, i))) => Some((one.roads[i].name.clone(), String::new(), d)),
        (None, None) => None,
    })
}

fn one_of(plain: &[u8], z: u8, x: u32, y: u32) -> Result<One> {
    let only = ["pois", "places", "roads", "buildings", "landuse", "water"];
    let layers = mvt::read(plain, z, x, y, &only)?;
    let b = box_of(z, x, y);
    // What lies on the edge between two pieces is in both, and taken from one.
    let mine = |p: Point| p.0 >= b.west && p.0 < b.east && p.1 > b.south && p.1 <= b.north;
    let mut one = One::default();
    // Which tracks lie so near: the map says "station" for the metro and for trains.
    let tracks = |at: Point, detail: &[&str], within: f64| {
        layers.iter().filter(|l| l.name == "roads").any(|l| {
            l.features.iter().any(|f| {
                l.text(f, "kind") == Some("rail")
                    && l.text(f, "kind_detail").is_some_and(|d| detail.contains(&d))
                    && f.parts
                        .iter()
                        .flat_map(|p| p.windows(2))
                        .any(|w| geo::beside(at, w[0], w[1]) < within)
            })
        })
    };
    let mut full: Vec<(usize, Vec<Vec<Point>>)> = vec![];
    for l in &layers {
        let l_name = l.name.as_str();
        for f in &l.features {
            match (l_name, f.kind) {
                ("pois" | "places" | "water", Form::Point) => {
                    if let Some(p) = f.parts.first().and_then(|p| p.first()).filter(|p| mine(**p)) {
                        let mut found = place(l, f, *p);
                        if let Some(q) = found.as_mut().filter(|_| l.text(f, "kind") == Some("station")) {
                            let metro = tracks(*p, &["subway", "light_rail", "monorail"], 120.0);
                            if metro && !tracks(*p, &["rail"], 60.0) {
                                q.kind = kinds().named("metro").unwrap_or(q.kind);
                            }
                        }
                        one.places.extend(found);
                    }
                }
                ("roads", Form::Line)
                    if !matches!(l.text(f, "kind"), Some("rail" | "ferry" | "aeroway" | "aerialway")) =>
                {
                    let name = l.text(f, "name").or_else(|| l.text(f, "ref")).unwrap_or("").trim();
                    if name.is_empty() {
                        continue;
                    }
                    let mut other = names(l, f, name);
                    if let Some(r) = l.text(f, "ref").filter(|r| *r != name && !r.is_empty()) {
                        other.push(("alt".into(), r.into()));
                    }
                    full.push((one.roads.len(), f.parts.clone()));
                    one.roads.push(Road {
                        name: name.into(),
                        names: other,
                        lines: f.parts.iter().flat_map(|p| geo::clip_line(p, &b)).collect(),
                    });
                }
                ("landuse" | "water", Form::Area) if f.id > 0 => {
                    let kind = l.text(f, "kind").unwrap_or("");
                    let ours = l_name == "water"
                        || matches!(
                            kind,
                            "park"
                                | "garden"
                                | "nature_reserve"
                                | "playground"
                                | "forest"
                                | "wood"
                                | "beach"
                                | "golf_course"
                                | "cemetery"
                                | "zoo"
                                | "recreation_ground"
                                | "national_park"
                                | "common"
                                | "dog_park"
                        );
                    if ours {
                        // The first ring is the outer one, and holes turn the other way. Their sum is close enough.
                        let m: f64 = f.parts.iter().map(|r| turned(&geo::clip_ring(r, &b))).sum();
                        one.sizes.push((f.id, m.abs() as f32));
                    }
                }
                _ => {}
            }
        }
    }
    // Houses last: they look for their street among all of this piece.
    for l in layers.iter().filter(|l| l.name == "buildings") {
        for f in l.features.iter().filter(|f| f.kind == Form::Point) {
            let (Some(n), Some(&at)) = (
                l.text(f, "addr_housenumber").filter(|n| !n.is_empty()),
                f.parts.first().and_then(|p| p.first()).filter(|p| mine(**p)),
            ) else {
                continue;
            };
            let street = l.text(f, "addr_street").unwrap_or("");
            let mut best: Option<(f64, usize)> = None;
            for (i, lines) in &full {
                let named = !street.is_empty() && one.roads[*i].name == street;
                for w in lines.iter().flat_map(|l| l.windows(2)) {
                    let d = geo::beside(at, w[0], w[1]) - if named { 1000.0 } else { 0.0 };
                    if best.is_none_or(|b| d < b.0) {
                        best = Some((d, *i));
                    }
                }
            }
            if let Some((_, i)) = best.filter(|b| b.0 <= HOUSE) {
                one.houses.push((n.into(), at, i));
            }
        }
    }
    Ok(one)
}

/// Square metres, less than zero when the ring turns the other way.
fn turned(ring: &[Point]) -> f64 {
    let sum: f64 = ring
        .iter()
        .zip(ring.iter().cycle().skip(1))
        .map(|(a, b)| a.0 * b.1 - b.0 * a.1)
        .sum();
    geo::area(ring).copysign(sum)
}

/// Joins short lines whose ends meet into long ones, and leaves out points that say nothing.
pub fn join_lines(lines: Vec<Vec<Point>>) -> Vec<Vec<Point>> {
    let key = |p: Point| ((p.0 * 5e4).round() as i64, (p.1 * 5e4).round() as i64);
    let mut ends: HashMap<(i64, i64), Vec<usize>> = HashMap::new();
    for (i, l) in lines.iter().enumerate() {
        if let (Some(a), Some(b)) = (l.first(), l.last()) {
            ends.entry(key(*a)).or_default().push(i);
            ends.entry(key(*b)).or_default().push(i);
        }
    }
    let mut used = vec![false; lines.len()];
    let mut out = vec![];
    for i in 0..lines.len() {
        if used[i] || lines[i].len() < 2 {
            continue;
        }
        used[i] = true;
        let mut l = lines[i].clone();
        for _ in 0..2 {
            // At the end of the line, then turned around at the other one.
            while let Some(&end) = l.last() {
                let next = ends
                    .get(&key(end))
                    .into_iter()
                    .flatten()
                    .copied()
                    .find(|j| !used[*j] && lines[*j].len() > 1);
                let Some(j) = next else { break };
                used[j] = true;
                let n = &lines[j];
                if key(n[0]) == key(end) {
                    l.extend(&n[1..]);
                } else {
                    l.extend(n[..n.len() - 1].iter().rev());
                }
            }
            l.reverse();
        }
        out.push(geo::simplify(&l, FINE));
    }
    out
}

/// One street while its pieces come.
#[derive(Default)]
struct Open {
    street: Street,
    /// It touches a square of the map that is not read yet, or was read before.
    edge: bool,
}

/// Reads the whole map of a region. Streets go into `to`, the rest comes back.
pub fn read(file: &File, to: &mut Builder, stop: &Stop, on: &mut dyn FnMut(f32)) -> Result<Found> {
    let mut found = Found::default();
    let z = file.head.zoom.1;
    // Quarters first, from pieces that show all of them, so that every street can say where it is.
    let near = z.min(14);
    let mut seen = HashSet::new();
    each(
        file,
        near,
        stop,
        &mut |f| on(f * 0.1),
        &|e, raw| {
            let (z, x, y) = piece_of(e.id);
            let b = box_of(z, x, y);
            let plain = unpack(raw, file.head.tiles, 64 << 20)?;
            let mut out = vec![];
            for l in mvt::read(&plain, z, x, y, &["places"])? {
                for f in &l.features {
                    if let Some(&p) = f.parts.first().and_then(|p| p.first()) {
                        if b.has(p) {
                            out.extend(place(&l, f, p));
                        }
                    }
                }
            }
            Ok(out)
        },
        &mut |_, l: Vec<Place>| {
            for p in l.iter().filter(|p| seen.insert(p.id)) {
                found.areas.put(p);
            }
            Ok(())
        },
    )?;
    let mut streets: HashMap<String, Open> = HashMap::new();
    let mut block = None;
    let Found { places, areas, sizes } = &mut found;
    each(
        file,
        z,
        stop,
        &mut |f| on(0.1 + f * 0.9),
        &|e, raw| read_one(file, e, raw),
        &mut |e, one: One| {
            let up = z.saturating_sub(BLOCK);
            let (_, x, y) = piece_of(e.id);
            let here = (x >> up, y >> up);
            if block.is_some_and(|b| b != here) {
                write_streets(&mut streets, areas, to, false)?;
            }
            block = Some(here);
            let side = 1u32 << up;
            let edge = up > 0 && (x % side == 0 || y % side == 0 || x % side == side - 1 || y % side == side - 1);
            let mut names = Vec::with_capacity(one.roads.len());
            for r in one.roads {
                let o = match streets.get_mut(&r.name) {
                    Some(o) => o,
                    None => streets.entry(r.name.clone()).or_insert_with(|| Open {
                        street: Street {
                            name: r.name.clone(),
                            ..Street::default()
                        },
                        edge: false,
                    }),
                };
                for n in r.names {
                    if !o.street.names.contains(&n) {
                        o.street.names.push(n);
                    }
                }
                o.street.lines.extend(r.lines);
                o.edge |= edge;
                names.push(r.name);
            }
            for (n, at, i) in one.houses {
                if let Some(o) = names.get(i).and_then(|n| streets.get_mut(n)) {
                    o.street.houses.push((n, at));
                }
            }
            for p in &one.places {
                places.put(p);
            }
            for (id, m) in one.sizes {
                *sizes.entry(id).or_default() += m;
            }
            Ok(())
        },
    )?;
    write_streets(&mut streets, areas, to, true)?;
    Ok(found)
}

/// Every piece of one zoom, read by several threads and handed on in order.
fn each<T: Send>(
    file: &File,
    z: u8,
    stop: &Stop,
    on: &mut dyn FnMut(f32),
    read: &(dyn Fn(Entry, &[u8]) -> Result<T> + Sync),
    to: &mut dyn FnMut(Entry, T) -> Result<()>,
) -> Result<()> {
    let threads = std::thread::available_parallelism().map_or(2, |n| n.get()).clamp(1, 4);
    let all = file.head.data.1.max(1) as f32;
    let (from, end) = (first(z), first(z + 1));
    let mut round: Vec<(Entry, &[u8])> = vec![];
    let mut work = |round: &mut Vec<(Entry, &[u8])>| -> Result<()> {
        if stop.stopped() {
            return Err(Error::Stopped);
        }
        let part = round.len().div_ceil(threads).max(1);
        let results: Vec<Result<Vec<T>>> = std::thread::scope(|s| {
            let running: Vec<_> = round
                .chunks(part)
                .map(|c| s.spawn(move || c.iter().map(|(e, raw)| read(*e, raw)).collect::<Result<Vec<T>>>()))
                .collect();
            running
                .into_iter()
                .map(|r| {
                    r.join()
                        .unwrap_or_else(|_| Err(Error::Broken("a piece could not be read".into())))
                })
                .collect()
        });
        let mut entries = round.iter();
        for r in results {
            for (t, (e, _)) in r?.into_iter().zip(&mut entries) {
                to(*e, t)?;
            }
        }
        round.clear();
        Ok(())
    };
    file.each(&mut |e, raw| {
        if e.id < from || e.id >= end {
            return Ok(());
        }
        round.push((e, raw));
        if round.len() >= ROUND {
            work(&mut round)?;
            on((e.offset as f32 / all).min(1.0));
        }
        Ok(())
    })?;
    work(&mut round)
}

/// Streets of one name far apart are different streets.
fn write_streets(all: &mut HashMap<String, Open>, areas: &Areas, to: &mut Builder, last: bool) -> Result<()> {
    let ready: Vec<String> = all
        .iter()
        .filter(|(_, o)| last || !o.edge)
        .map(|(n, _)| n.clone())
        .collect();
    for name in ready {
        let Some(o) = all.remove(&name) else { continue };
        for mut s in apart(o.street) {
            s.lines = join_lines(std::mem::take(&mut s.lines));
            let at = s
                .lines
                .iter()
                .max_by_key(|l| l.len())
                .and_then(|l| l.get(l.len() / 2))
                .copied();
            if let Some(at) = at {
                s.area = areas.of(at, "");
                to.street(&s)?;
            }
        }
    }
    Ok(())
}

/// Splits a name into streets: lines that are less than about 1 km apart belong together.
fn apart(s: Street) -> Vec<Street> {
    let of = |p: Point| ((p.0 * 70.0).floor() as i32, (p.1 * 100.0).floor() as i32);
    let mut square_group: HashMap<(i32, i32), usize> = HashMap::new();
    let mut parent: Vec<usize> = vec![];
    fn root(p: &mut [usize], mut i: usize) -> usize {
        while p[i] != i {
            p[i] = p[p[i]];
            i = p[i];
        }
        i
    }
    for p in s.lines.iter().flatten().copied().chain(s.houses.iter().map(|h| h.1)) {
        square_group.entry(of(p)).or_insert_with(|| {
            parent.push(parent.len());
            parent.len() - 1
        });
    }
    let squares: Vec<((i32, i32), usize)> = square_group.iter().map(|(k, v)| (*k, *v)).collect();
    for ((x, y), i) in squares {
        for (dx, dy) in [(1, 0), (0, 1), (1, 1), (1, -1)] {
            if let Some(&j) = square_group.get(&(x + dx, y + dy)) {
                let (a, b) = (root(&mut parent, i), root(&mut parent, j));
                parent[a] = b;
            }
        }
    }
    // A long straight line has no points on its way, so its ends are joined by hand.
    for l in &s.lines {
        for w in l.windows(2) {
            if let (Some(&i), Some(&j)) = (square_group.get(&of(w[0])), square_group.get(&of(w[1]))) {
                let (a, b) = (root(&mut parent, i), root(&mut parent, j));
                parent[a] = b;
            }
        }
    }
    let mut out: HashMap<usize, Street> = HashMap::new();
    let mut group = |p: Point| square_group.get(&of(p)).map(|&i| root(&mut parent, i)).unwrap_or(0);
    let empty = Street {
        name: s.name,
        names: s.names,
        ..Street::default()
    };
    for l in s.lines {
        if let Some(&p) = l.first() {
            out.entry(group(p)).or_insert_with(|| empty.clone()).lines.push(l);
        }
    }
    for h in s.houses {
        out.entry(group(h.1)).or_insert_with(|| empty.clone()).houses.push(h);
    }
    let mut l: Vec<(usize, Street)> = out.into_iter().collect();
    l.sort_by_key(|l| l.0);
    l.into_iter().map(|l| l.1).collect()
}

/// Whether the map has a piece here at its deepest zoom.
pub fn on_map(file: &File, at: Point) -> bool {
    let z = file.head.zoom.1;
    let (x, y) = mvt::piece(z, at);
    file.entry(number(z, x, y)).is_some()
}
