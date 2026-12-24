//! Reads the timetables of a city as they are published: GTFS, a zip with lists.
use super::times::{Class, Fare, Feed, Line, Pattern, Stop, Trip, Walk, NONE};
use super::zip::Zip;
use super::zone::{day_of, Zone};
use crate::{metres, Error, Point, Result};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::io::{BufRead, BufReader, Read};

/// One list, line by line.
struct Table<R: Read> {
    from: BufReader<R>,
    columns: HashMap<String, usize>,
    cells: Vec<String>,
}

impl<R: Read> Table<R> {
    fn new(from: R) -> Result<Self> {
        let mut t = Self {
            from: BufReader::with_capacity(1 << 16, from),
            columns: HashMap::new(),
            cells: vec![],
        };
        if t.next()? {
            let names = std::mem::take(&mut t.cells);
            t.columns = names
                .iter()
                .enumerate()
                .map(|(i, n)| (n.trim().trim_start_matches('\u{feff}').to_string(), i))
                .collect();
        }
        Ok(t)
    }

    /// Reads the next line, with cells in quotes that may go over several lines.
    fn next(&mut self) -> Result<bool> {
        let mut raw = vec![];
        loop {
            raw.clear();
            if self.from.read_until(b'\n', &mut raw)? == 0 {
                return Ok(false);
            }
            while raw.iter().filter(|&&b| b == b'"').count() % 2 == 1 && raw.len() < 1 << 20 {
                if self.from.read_until(b'\n', &mut raw)? == 0 {
                    break;
                }
            }
            if raw.iter().any(|b| !b.is_ascii_whitespace()) {
                break;
            }
        }
        let text = String::from_utf8_lossy(&raw);
        let mut n = 0;
        let mut cell = std::mem::take(self.cells.get_mut(0).unwrap_or(&mut String::new()));
        cell.clear();
        let mut quoted = false;
        let mut c = text.trim_end_matches(['\r', '\n']).chars().peekable();
        loop {
            let next = c.next();
            match next {
                Some('"') if quoted && c.peek() == Some(&'"') => {
                    cell.push('"');
                    c.next();
                }
                Some('"') => quoted = !quoted,
                Some(',') | None if !quoted || next.is_none() => {
                    if self.cells.len() <= n {
                        self.cells.push(String::new());
                    }
                    std::mem::swap(&mut self.cells[n], &mut cell);
                    cell.clear();
                    n += 1;
                    if next.is_none() {
                        break;
                    }
                }
                Some(x) => cell.push(x),
                None => break,
            }
        }
        self.cells.truncate(n);
        Ok(true)
    }

    fn get(&self, name: &str) -> &str {
        self.columns
            .get(name)
            .and_then(|&i| self.cells.get(i))
            .map(|s| s.trim())
            .unwrap_or("")
    }

    fn has(&self, name: &str) -> bool {
        self.columns.contains_key(name)
    }
}

/// `25:10:00` is ten past one of the next day.
fn time(t: &str) -> Option<u32> {
    let mut p = t.split(':').map(|n| n.trim().parse::<u32>().ok());
    let (h, m, s) = (p.next()??, p.next()??, p.next().flatten().unwrap_or(0));
    (h < 200 && m < 60 && s < 60).then_some(h * 3600 + m * 60 + s)
}

fn day(t: &str) -> Option<i64> {
    if t.len() != 8 || !t.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let n = |r: std::ops::Range<usize>| t[r].parse::<i64>().ok();
    let (y, m, d) = (n(0..4)?, n(4..6)?, n(6..8)?);
    ((1..=12).contains(&m) && (1..=31).contains(&d)).then(|| day_of(y, m, d))
}

/// How people walk between stops: a little longer than a straight line, in metres a second.
pub const SPEED: f64 = 1.25;
pub const DETOUR: f64 = 1.3;
/// Stops that are closer than this are joined by a walk.
const NEAR: f64 = 450.0;

struct Row {
    seq: u32,
    stop: u32,
    come: Option<u32>,
    go: Option<u32>,
    dist: f32,
    /// 1 when nobody may get on, 2 when nobody may get off.
    no: u8,
}

/// Reads one GTFS file.
pub fn read(data: &[u8]) -> Result<Feed> {
    let zip = Zip::open(data)?;
    let table = |name: &str| -> Result<Option<Table<Box<dyn Read + '_>>>> {
        zip.read(name).transpose()?.map(Table::new).transpose()
    };
    let need = |name: &str| -> Result<Table<Box<dyn Read + '_>>> {
        table(name)?.ok_or_else(|| Error::Broken(format!("timetable without {name}")))
    };
    let mut f = Feed::default();
    let mut agencies: HashMap<String, u32> = HashMap::new();
    if let Some(mut t) = table("agency.txt")? {
        while t.next()? {
            if f.zone.is_empty() {
                f.zone = t.get("agency_timezone").to_string();
            }
            agencies.insert(t.get("agency_id").into(), f.agencies.len() as u32);
            f.agencies.push(t.get("agency_name").into());
        }
    }
    if Zone::named(&f.zone).is_none() {
        return Err(Error::Broken("timetable without a time zone that is known".into()));
    }

    // Stops. Entrances are kept for "which exit", stations are what stops belong to.
    let mut t = need("stops.txt")?;
    let mut ids: HashMap<String, u32> = HashMap::new();
    let mut parents = vec![];
    while t.next()? {
        let kind: u8 = t.get("location_type").parse().unwrap_or(0);
        let at: Point = (
            t.get("stop_lon").parse().unwrap_or(f64::NAN),
            t.get("stop_lat").parse().unwrap_or(f64::NAN),
        );
        let whole = at.0.abs() <= 180.0 && at.1.abs() <= 90.0 && at != (0.0, 0.0);
        if kind > 2 || (!whole && kind == 2) || f.stops.len() > 5_000_000 {
            continue;
        }
        ids.insert(t.get("stop_id").into(), f.stops.len() as u32);
        parents.push(t.get("parent_station").to_string());
        f.stops.push(Stop {
            id: t.get("stop_id").into(),
            name: t.get("stop_name").into(),
            code: match t.get("platform_code") {
                "" if kind == 2 => t.get("stop_code"),
                c => c,
            }
            .into(),
            at: if whole { at } else { (f64::NAN, f64::NAN) },
            parent: NONE,
            kind,
            zone: t.get("zone_id").into(),
            wheels: t.get("wheelchair_boarding").parse().unwrap_or(0),
        });
    }
    for (i, p) in parents.iter().enumerate() {
        if let Some(&p) = ids.get(p.as_str()).filter(|&&p| p != i as u32) {
            f.stops[i].parent = p;
            // A stop without a place is where its station is.
            if f.stops[i].at.0.is_nan() {
                f.stops[i].at = f.stops[p as usize].at;
            }
        }
    }

    let mut t = need("routes.txt")?;
    let mut lines: HashMap<String, u32> = HashMap::new();
    while t.next()? {
        let kind: u16 = t.get("route_type").parse().unwrap_or(3);
        lines.insert(t.get("route_id").into(), f.lines.len() as u32);
        let colour = |c: &str| {
            u32::from_str_radix(c.trim_start_matches('#'), 16)
                .ok()
                .filter(|_| c.len() >= 6)
        };
        f.lines.push(Line {
            id: t.get("route_id").into(),
            short: t.get("route_short_name").into(),
            long: t.get("route_long_name").into(),
            colour: colour(t.get("route_color")).unwrap_or(u32::MAX),
            class: Class::of(kind),
            agency: agencies
                .get(t.get("agency_id"))
                .copied()
                .unwrap_or(if agencies.len() == 1 { 0 } else { NONE }),
        });
    }

    // On which days a timetable is valid.
    let mut services: HashMap<String, u32> = HashMap::new();
    let mut rules: Vec<(i64, i64, u8)> = vec![];
    let mut changes: Vec<(u32, i64, bool)> = vec![];
    if let Some(mut t) = table("calendar.txt")? {
        while t.next()? {
            let (Some(a), Some(b)) = (day(t.get("start_date")), day(t.get("end_date"))) else {
                continue;
            };
            let names = [
                "monday",
                "tuesday",
                "wednesday",
                "thursday",
                "friday",
                "saturday",
                "sunday",
            ];
            let bits = names
                .iter()
                .enumerate()
                .fold(0, |v, (i, n)| v | ((t.get(n) == "1") as u8) << i);
            services.insert(t.get("service_id").into(), rules.len() as u32);
            rules.push((a, b, bits));
        }
    }
    if let Some(mut t) = table("calendar_dates.txt")? {
        while t.next()? {
            let Some(d) = day(t.get("date")) else { continue };
            let id = t.get("service_id");
            let n = match services.get(id) {
                Some(&n) => n,
                None => {
                    services.insert(id.into(), rules.len() as u32);
                    rules.push((0, -1, 0));
                    rules.len() as u32 - 1
                }
            };
            changes.push((n, d, t.get("exception_type") == "1"));
        }
    }
    let first = rules
        .iter()
        .filter(|r| r.0 <= r.1)
        .map(|r| r.0)
        .chain(changes.iter().map(|c| c.1))
        .min();
    let last = rules
        .iter()
        .filter(|r| r.0 <= r.1)
        .map(|r| r.1)
        .chain(changes.iter().map(|c| c.1))
        .max();
    let (Some(first), Some(last)) = (first, last) else {
        return Err(Error::Broken("timetable without days".into()));
    };
    // Some end in the year 2099. Twenty years after the start are enough for anybody.
    let last = last.min(first + 20 * 366);
    f.first_day = first as i32;
    let long = (last - first + 1) as usize;
    f.days = rules
        .iter()
        .map(|&(a, b, bits)| {
            let mut v = vec![0u8; long.div_ceil(8)];
            for d in a.max(first)..=b.min(last) {
                // 1 January 1970 was a Thursday.
                if bits >> (d + 3).rem_euclid(7) & 1 == 1 {
                    let i = (d - first) as usize;
                    v[i / 8] |= 1 << (i % 8);
                }
            }
            v
        })
        .collect();
    for (s, d, on) in changes {
        if (first..=last).contains(&d) {
            let i = (d - first) as usize;
            let b = &mut f.days[s as usize][i / 8];
            *b = if on { *b | 1 << (i % 8) } else { *b & !(1 << (i % 8)) };
        }
    }

    // Trips.
    struct Head {
        line: u32,
        service: u32,
        sign: u32,
        shape: u32,
        way: u8,
        wheels: u8,
    }
    let mut signs: HashMap<String, u32> = HashMap::new();
    let mut shapes: HashMap<String, u32> = HashMap::new();
    let mut trips: HashMap<String, u32> = HashMap::new();
    let mut heads: Vec<Head> = vec![];
    let mut t = need("trips.txt")?;
    while t.next()? {
        let (Some(&line), Some(&service)) = (lines.get(t.get("route_id")), services.get(t.get("service_id"))) else {
            continue;
        };
        let sign = t.get("trip_headsign").to_string();
        let next = signs.len() as u32;
        let sign = *signs.entry(sign.clone()).or_insert_with(|| {
            f.signs.push(sign);
            next
        });
        let shape = match t.get("shape_id") {
            "" => NONE,
            s => {
                let next = shapes.len() as u32;
                *shapes.entry(s.into()).or_insert(next)
            }
        };
        trips.insert(t.get("trip_id").into(), heads.len() as u32);
        heads.push(Head {
            line,
            service,
            sign,
            shape,
            way: (t.get("direction_id") == "1") as u8,
            wheels: t.get("wheelchair_accessible").parse().unwrap_or(0),
        });
    }
    let mut rows: Vec<Vec<Row>> = (0..heads.len()).map(|_| vec![]).collect();
    let mut t = need("stop_times.txt")?;
    let with_dist = t.has("shape_dist_traveled");
    while t.next()? {
        let (Some(&trip), Some(&stop)) = (trips.get(t.get("trip_id")), ids.get(t.get("stop_id"))) else {
            continue;
        };
        let (come, go) = (time(t.get("arrival_time")), time(t.get("departure_time")));
        rows[trip as usize].push(Row {
            seq: t.get("stop_sequence").parse().unwrap_or(0),
            stop,
            come: come.or(go),
            go: go.or(come),
            dist: if with_dist {
                t.get("shape_dist_traveled").parse().unwrap_or(-1.0)
            } else {
                -1.0
            },
            no: (t.get("pickup_type") == "1") as u8 | ((t.get("drop_off_type") == "1") as u8) << 1,
        });
    }
    // Trips that come every so many minutes.
    let mut often: HashMap<u32, Vec<(u32, u32, u32, bool)>> = HashMap::new();
    if let Some(mut t) = table("frequencies.txt")? {
        while t.next()? {
            let trip = trips.get(t.get("trip_id"));
            let (a, b) = (time(t.get("start_time")), time(t.get("end_time")));
            let every = t.get("headway_secs").parse::<u32>().ok().filter(|&e| e >= 20);
            if let (Some(&trip), Some(a), Some(b), Some(every)) = (trip, a, b, every) {
                often
                    .entry(trip)
                    .or_default()
                    .push((a, b, every, t.get("exact_times") == "1"));
            }
        }
    }

    // The points of the lines on the map.
    let mut points: Vec<Vec<(u32, Point, f32)>> = vec![vec![]; shapes.len()];
    if let Some(mut t) = table("shapes.txt")? {
        while t.next()? {
            let Some(&s) = shapes.get(t.get("shape_id")) else {
                continue;
            };
            let p = (
                t.get("shape_pt_lon").parse().unwrap_or(f64::NAN),
                t.get("shape_pt_lat").parse().unwrap_or(f64::NAN),
            );
            if (p.0 + p.1).is_finite() {
                let dist = t.get("shape_dist_traveled").parse().unwrap_or(-1.0);
                points[s as usize].push((t.get("shape_pt_sequence").parse().unwrap_or(0), p, dist));
            }
        }
    }
    for p in &mut points {
        p.sort_by_key(|x| x.0);
    }

    // Trips with the same stops make a pattern. In one pattern no trip overtakes another.
    type Same = (u32, u8, u32, Vec<(u32, u8)>);
    // The number of a trip, and when it comes to each stop and goes.
    type Timed = (u32, Vec<(u32, u32)>);
    let mut same: BTreeMap<Same, Vec<Timed>> = BTreeMap::new();
    let mut dists: HashMap<Same, Vec<f32>> = HashMap::new();
    for (i, l) in rows.iter_mut().enumerate() {
        l.sort_by_key(|r| r.seq);
        if !fill(l, &f.stops) {
            continue;
        }
        let h = &heads[i];
        let k: Same = (h.line, h.way, h.shape, l.iter().map(|r| (r.stop, r.no)).collect());
        let times: Vec<(u32, u32)> = l.iter().map(|r| (r.come.unwrap_or(0), r.go.unwrap_or(0))).collect();
        dists
            .entry(k.clone())
            .or_insert_with(|| l.iter().map(|r| r.dist).collect());
        same.entry(k).or_default().push((i as u32, times));
        l.clear();
        l.shrink_to_fit();
    }
    let mut profiles: HashMap<Vec<(u32, u32)>, u32> = HashMap::new();
    for (k, mut list) in same {
        // Every trip as (start, times from the start, head, about how often).
        type One = (u32, u32, u32, u16);
        let mut all: Vec<One> = vec![];
        for (trip, times) in list.drain(..) {
            let start = times[0].1;
            let from: Vec<(u32, u32)> = times
                .iter()
                .map(|t| (t.0.saturating_sub(start), t.1.saturating_sub(start)))
                .collect();
            let next = f.profiles.len() as u32;
            let p = *profiles.entry(from.clone()).or_insert_with(|| {
                f.profiles.push(from);
                next
            });
            match often.get(&trip) {
                None => all.push((start, p, trip, 0)),
                Some(l) => {
                    for &(a, b, every, exact) in l {
                        let mut s = a;
                        while s < b && all.len() < 3_000_000 {
                            all.push((s, p, trip, if exact { 0 } else { (every / 60).clamp(1, 600) as u16 }));
                            s += every;
                        }
                    }
                }
            }
        }
        all.sort_unstable();
        // Those that overtake go to a pattern of their own.
        let mut groups: Vec<Vec<One>> = vec![];
        for one in all {
            let times = |o: &One| -> Vec<(u32, u32)> {
                f.profiles[o.1 as usize]
                    .iter()
                    .map(|t| (o.0 + t.0, o.0 + t.1))
                    .collect()
            };
            let mine = times(&one);
            let fits = |g: &Vec<One>| {
                g.last()
                    .is_none_or(|l| times(l).iter().zip(&mine).all(|(a, b)| a.0 <= b.0 && a.1 <= b.1))
            };
            match groups.iter_mut().find(|g| fits(g)) {
                Some(g) => g.push(one),
                None => groups.push(vec![one]),
            }
        }
        let stops: Vec<u32> = k.3.iter().map(|s| s.0).collect();
        let shape = points.get(k.2 as usize).filter(|p| p.len() > 1);
        let (shape, at) = match shape {
            Some(p) => along_shape(
                p,
                &stops,
                &f.stops,
                dists.get(&k).map(Vec::as_slice).unwrap_or_default(),
            ),
            None => (vec![], vec![]),
        };
        for g in groups {
            f.patterns.push(Pattern {
                line: k.0,
                stops: stops.clone(),
                no: k.3.iter().map(|s| s.1).collect(),
                shape: shape.clone(),
                shape_at: at.clone(),
                trips: g
                    .into_iter()
                    .map(|(start, profile, trip, about)| {
                        let h = &heads[trip as usize];
                        Trip {
                            start,
                            profile,
                            service: h.service,
                            sign: h.sign,
                            about,
                            wheels: h.wheels,
                        }
                    })
                    .collect(),
            });
        }
    }
    if f.patterns.is_empty() {
        return Err(Error::Broken("timetable without trips".into()));
    }

    walks(&mut f, table("transfers.txt")?.as_mut(), &ids)?;
    fares(
        &mut f,
        table("fare_attributes.txt")?.as_mut(),
        table("fare_rules.txt")?.as_mut(),
        &lines,
    )?;
    Ok(f)
}

/// Times that are missing between two known ones are filled by distance. Says no when a trip is of no use.
fn fill(l: &mut Vec<Row>, stops: &[Stop]) -> bool {
    l.retain(|r| stops[r.stop as usize].at.0.is_finite());
    let known: Vec<usize> = (0..l.len()).filter(|&i| l[i].go.is_some()).collect();
    let (Some(&a), Some(&b)) = (known.first(), known.last()) else {
        return false;
    };
    l.truncate(b + 1);
    l.drain(..a);
    if l.len() < 2 {
        return false;
    }
    let mut last = 0;
    for i in 1..l.len() {
        if l[i].go.is_none() {
            continue;
        }
        if i > last + 1 {
            let at = |i: usize| stops[l[i].stop as usize].at;
            let mut m = vec![0.0];
            for k in last + 1..=i {
                m.push(m[m.len() - 1] + metres(at(k - 1), at(k)).max(1.0));
            }
            let (from, to) = (l[last].go.unwrap_or(0) as f64, l[i].come.unwrap_or(0) as f64);
            let whole = m[m.len() - 1];
            for k in last + 1..i {
                let t = (from + (to - from).max(0.0) * m[k - last] / whole) as u32;
                (l[k].come, l[k].go) = (Some(t), Some(t));
            }
        }
        last = i;
    }
    // Time never goes back.
    let mut t = 0;
    for r in l.iter_mut() {
        let come = r.come.unwrap_or(t).max(t);
        let go = r.go.unwrap_or(come).max(come);
        (r.come, r.go) = (Some(come), Some(go));
        t = go;
    }
    true
}

/// The line of a pattern on the map, with less points, and at which of them each stop is.
fn along_shape(p: &[(u32, Point, f32)], stops: &[u32], all: &[Stop], dists: &[f32]) -> (Vec<Point>, Vec<u32>) {
    let raw: Vec<Point> = p.iter().map(|x| x.1).collect();
    let mut at = vec![];
    let measured = p.iter().all(|x| x.2 >= 0.0) && dists.len() == stops.len() && dists.iter().all(|&d| d >= 0.0);
    let mut from = 0;
    for (i, &s) in stops.iter().enumerate() {
        let k = if measured {
            p.partition_point(|x| x.2 < dists[i]).min(raw.len() - 1)
        } else {
            // The nearest point after the last stop, but not one of a later round.
            let here = all[s as usize].at;
            let mut best = (f64::INFINITY, from);
            let mut m = 0.0;
            for k in from..raw.len() {
                let d = metres(raw[k], here) + m * 0.02;
                if d < best.0 {
                    best = (d, k);
                }
                if k + 1 < raw.len() {
                    m += metres(raw[k], raw[k + 1]);
                }
            }
            best.1
        };
        let k = k.max(from);
        at.push(k);
        from = k;
    }
    // Points that a line of 8 m width does not show are left out, but never those at stops.
    let hold: HashSet<usize> = at.iter().copied().collect();
    let mut keep = vec![false; raw.len()];
    let mut marks: Vec<usize> = hold.iter().copied().chain([0, raw.len() - 1]).collect();
    marks.sort_unstable();
    marks.dedup();
    let mut open: Vec<(usize, usize)> = marks.windows(2).map(|w| (w[0], w[1])).collect();
    marks.iter().for_each(|&m| keep[m] = true);
    while let Some((a, b)) = open.pop() {
        let far = (a + 1..b)
            .map(|i| (crate::nearest_on(&[raw[a], raw[b]], raw[i]).map_or(0.0, |n| n.0), i))
            .max_by(|x, y| x.0.total_cmp(&y.0));
        if let Some((_, i)) = far.filter(|f| f.0 > 8.0) {
            keep[i] = true;
            open.extend([(a, i), (i, b)]);
        }
    }
    let mut number = vec![0u32; raw.len()];
    let mut out = vec![];
    for i in 0..raw.len() {
        if keep[i] {
            number[i] = out.len() as u32;
            out.push(raw[i]);
        }
    }
    (out, at.iter().map(|&k| number[k]).collect())
}

/// Walks between stops: those that the timetable tells, all stops of one station, and stops that are close.
fn walks<R: Read>(f: &mut Feed, table: Option<&mut Table<R>>, ids: &HashMap<String, u32>) -> Result<()> {
    let mut used = vec![false; f.stops.len()];
    f.patterns
        .iter()
        .flat_map(|p| &p.stops)
        .for_each(|&s| used[s as usize] = true);
    let mut children: HashMap<u32, Vec<u32>> = HashMap::new();
    for i in (0..f.stops.len()).filter(|&i| used[i]) {
        let p = f.stops[i].parent;
        children
            .entry(if p == NONE { i as u32 } else { p })
            .or_default()
            .push(i as u32);
    }
    let mut told: BTreeMap<(u32, u32), Option<u32>> = BTreeMap::new();
    if let Some(t) = table {
        while t.next()? {
            let (Some(&a), Some(&b)) = (ids.get(t.get("from_stop_id")), ids.get(t.get("to_stop_id"))) else {
                continue;
            };
            let kind = t.get("transfer_type");
            let seconds = t.get("min_transfer_time").parse::<u32>().ok();
            let time = match kind {
                "3" => None,
                "1" => Some(0),
                _ => Some(seconds.unwrap_or(120)),
            };
            // A change that is told for a station is told for all its platforms.
            let l = |s: u32| children.get(&s).cloned().unwrap_or_else(|| vec![s]);
            for x in l(a) {
                for y in l(b) {
                    if used[x as usize] && used[y as usize] && told.len() < 5_000_000 {
                        told.insert((x, y), time);
                    }
                }
            }
        }
    }
    let mut squares: HashMap<(i32, i32), Vec<u32>> = HashMap::new();
    let key = |p: Point| ((p.0 / 0.005).floor() as i32, (p.1 / 0.005).floor() as i32);
    for i in (0..f.stops.len()).filter(|&i| used[i]) {
        squares.entry(key(f.stops[i].at)).or_default().push(i as u32);
    }
    f.walks = vec![vec![]; f.stops.len()];
    for i in (0..f.stops.len()).filter(|&i| used[i]) {
        let a = &f.stops[i];
        let (x, y) = key(a.at);
        let wide = (1.0 / a.at.1.to_radians().cos().max(0.1)).ceil() as i32;
        let mut out: HashMap<u32, Walk> = HashMap::new();
        for dx in -wide..=wide {
            for dy in -1..=1 {
                for &j in squares.get(&(x + dx, y + dy)).map(Vec::as_slice).unwrap_or_default() {
                    let b = &f.stops[j as usize];
                    let d = metres(a.at, b.at);
                    let station = a.parent != NONE && a.parent == b.parent;
                    if j as usize == i || (d > NEAR && !station) {
                        continue;
                    }
                    let far = d * if station { 1.1 } else { DETOUR };
                    let time = far / SPEED + if station { 60.0 } else { 45.0 };
                    out.insert(
                        j,
                        Walk {
                            to: j,
                            seconds: time as u32,
                            metres: far as u32,
                        },
                    );
                }
            }
        }
        let n = i as u32;
        for (&(_, b), t) in told.range((n, 0)..=(n, u32::MAX)).filter(|(k, _)| k.1 != n) {
            match t {
                None => {
                    out.remove(&b);
                }
                Some(s) => {
                    let far = (metres(f.stops[i].at, f.stops[b as usize].at) * DETOUR) as u32;
                    out.insert(
                        b,
                        Walk {
                            to: b,
                            seconds: *s,
                            metres: far,
                        },
                    );
                }
            }
        }
        let mut l: Vec<Walk> = out.into_values().collect();
        l.sort_by_key(|w| (w.seconds, w.to));
        l.truncate(60);
        f.walks[i] = l;
    }
    f.changes = (0..f.stops.len() as u32)
        .map(|i| told.get(&(i, i)).copied().flatten().unwrap_or(0))
        .collect();
    Ok(())
}

fn fares<R: Read, S: Read>(
    f: &mut Feed,
    prices: Option<&mut Table<R>>,
    rules: Option<&mut Table<S>>,
    lines: &HashMap<String, u32>,
) -> Result<()> {
    let Some(t) = prices else { return Ok(()) };
    let mut ids: HashMap<String, usize> = HashMap::new();
    while t.next()? {
        let Ok(price) = t.get("price").parse::<f64>() else {
            continue;
        };
        ids.insert(t.get("fare_id").into(), f.fares.len());
        f.fares.push(Fare {
            price,
            currency: t.get("currency_type").into(),
            // Empty means that changing is free without end.
            changes: t.get("transfers").parse().unwrap_or(u8::MAX),
            seconds: t.get("transfer_duration").parse().unwrap_or(0),
            rules: vec![],
        });
    }
    if let Some(t) = rules {
        while t.next()? {
            let Some(&i) = ids.get(t.get("fare_id")) else { continue };
            let line = match t.get("route_id") {
                "" => NONE,
                l => match lines.get(l) {
                    Some(&l) => l,
                    None => continue,
                },
            };
            f.fares[i].rules.push((
                line,
                t.get("origin_id").into(),
                t.get("destination_id").into(),
                t.get("contains_id").into(),
            ));
        }
    }
    Ok(())
}
