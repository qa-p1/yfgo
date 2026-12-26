//! The metro lines of the world from OpenStreetMap, as one timetable of its own. Many cities publish none, and there the map
//! still knows every line with its stations in order. How often a train comes and how long it takes is worked out, not known:
//! the app says so wherever it shows them.
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::io::Write;
use yfgo_core::{metres, zones, Error, Point, Result};

const SQL: &str = "rel[type=route][route~\"^(subway|light_rail|monorail)$\"]";

/// What to ask of an Overpass server for a box: south, west, north, east.
pub fn question(b: [f64; 4]) -> String {
    let [s, w, n, e] = b;
    format!("[out:json][timeout:400][maxsize:1000000000];{SQL}({s},{w},{n},{e})->.r;.r out body;node(r.r);out body qt;")
}

struct Stop {
    name: String,
    at: Point,
}

struct Line {
    id: i64,
    kind: String,
    short: String,
    long: String,
    colour: String,
    who: String,
    stops: Vec<i64>,
    every: u32,
    hours: (u32, u32),
}

fn text<'a>(t: &'a Value, k: &str) -> &'a str {
    t.get(k).and_then(Value::as_str).unwrap_or("")
}

/// Six digits of a colour, from `#0af`, `#00aaff` or one of the names that mappers use.
fn colour(s: &str) -> String {
    let named = match s.to_lowercase().as_str() {
        "red" => "E53935",
        "blue" => "1E66D0",
        "green" => "2E9E4F",
        "yellow" => "F2C200",
        "orange" => "F2811D",
        "purple" | "violet" => "7E3FA8",
        "brown" => "8A5A2B",
        "pink" => "E77FB3",
        "gray" | "grey" => "8A8F98",
        "aqua" | "cyan" => "19B5C8",
        "magenta" => "C2358C",
        "black" => "202124",
        "gold" => "C9A227",
        "silver" => "A6ABB3",
        "lime" => "8BC34A",
        "maroon" => "8E2434",
        "navy" => "1F3A7A",
        "teal" => "12877F",
        _ => "",
    };
    if !named.is_empty() {
        return named.into();
    }
    let h = s.trim().trim_start_matches('#');
    if !h.bytes().all(|b| b.is_ascii_hexdigit()) {
        return String::new();
    }
    match h.len() {
        6 => h.to_uppercase(),
        3 => h.chars().flat_map(|c| [c, c]).collect::<String>().to_uppercase(),
        _ => String::new(),
    }
}

/// Seconds between two trains, from `5`, `00:05` or `00:05:00`.
fn every(s: &str) -> Option<u32> {
    let p: Vec<u32> = s.trim().split(':').map(|x| x.parse().ok()).collect::<Option<_>>()?;
    let v = match p[..] {
        [m] => m.checked_mul(60)?,
        [h, m] => h.checked_mul(3600)? + m.checked_mul(60)?,
        [h, m, s] => h.checked_mul(3600)? + m.checked_mul(60)? + s,
        _ => return None,
    };
    (60..=7200).contains(&v).then_some(v)
}

/// The first and the last train of a day, when the line has plain hours such as `05:15-23:30`.
fn hours(s: &str) -> Option<(u32, u32)> {
    let at = s.find('-').filter(|&i| i >= 5)?;
    let clock = |t: &str| -> Option<u32> {
        let (h, m) = t.trim().split_once(':')?;
        let (h, m): (u32, u32) = (h.parse().ok()?, m.parse().ok()?);
        (h < 30 && m < 60).then_some(h * 3600 + m * 60)
    };
    let (a, b) = (clock(s.get(at - 5..at)?)?, clock(s.get(at + 1..at + 6)?)?);
    let b = if b <= a { b + 86_400 } else { b };
    (b - a > 6 * 3600).then_some((a, b))
}

/// How long a train takes to the next station, the stop there included. A metro makes about 33 km/h with stations a kilometre
/// apart, and more where they are far from each other.
fn ride(m: f64) -> u32 {
    let track = m * 1.08;
    (40.0 + track.min(3_000.0) / 14.5 + (track - 3_000.0).max(0.0) / 24.0).round() as u32
}

fn read(files: &[Value]) -> (HashMap<i64, Stop>, Vec<Line>) {
    let all = || files.iter().filter_map(|f| f["elements"].as_array()).flatten();
    let mut stops = HashMap::new();
    for e in all().filter(|e| e["type"] == "node") {
        let (Some(id), Some(lon), Some(lat)) = (e["id"].as_i64(), e["lon"].as_f64(), e["lat"].as_f64()) else {
            continue;
        };
        let name = text(&e["tags"], "name").trim().replace(['"', '\n', '\r'], "");
        stops.insert(id, Stop { name, at: (lon, lat) });
    }
    let mut seen = HashSet::new();
    let mut lines = vec![];
    for e in all().filter(|e| e["type"] == "relation") {
        let t = &e["tags"];
        let Some(id) = e["id"].as_i64().filter(|i| seen.insert(*i)) else {
            continue;
        };
        let gone = ["state", "proposed", "construction", "disused", "abandoned"];
        if gone
            .iter()
            .any(|k| !matches!(text(t, k), "" | "no" | "alternate" | "connection"))
        {
            continue;
        }
        let members = e["members"].as_array().map(Vec::as_slice).unwrap_or(&[]);
        let with = |role: &str| -> Vec<i64> {
            let mut l: Vec<i64> = members
                .iter()
                .filter(|m| m["type"] == "node" && text(m, "role").starts_with(role))
                .filter_map(|m| m["ref"].as_i64())
                .filter(|r| stops.get(r).is_some_and(|s: &Stop| !s.name.is_empty()))
                .collect();
            l.dedup();
            l
        };
        let own = Some(with("stop"))
            .filter(|l| l.len() > 1)
            .unwrap_or_else(|| with("platform"));
        // Stations in no order, or with a hole of half a country, are no line that anybody can ride by.
        let far = own
            .windows(2)
            .any(|w| metres(stops[&w[0]].at, stops[&w[1]].at) > 60_000.0);
        if own.len() < 2 || far {
            continue;
        }
        let kind = text(t, "route").to_string();
        let clean = |s: &str| s.trim().replace(['"', '\n', '\r'], "");
        let who = Some(text(t, "network"))
            .filter(|s| !s.is_empty())
            .unwrap_or(text(t, "operator"));
        lines.push(Line {
            id,
            short: clean(text(t, "ref")),
            long: line_name(&clean(text(t, "name"))),
            colour: colour(text(t, "colour")),
            who: clean(who),
            every: every(text(t, "interval")).unwrap_or(if kind == "subway" { 360 } else { 600 }),
            hours: hours(text(t, "opening_hours")).unwrap_or((19_800, 84_600)),
            kind,
            stops: own,
        });
    }
    (stops, lines)
}

/// "Yellow Line (Samaypur Badli → Millennium City Centre)" is the Yellow Line: where it goes stands on the sign.
fn line_name(s: &str) -> String {
    let end = s
        .find([':', '('])
        .or_else(|| s.find(['→', '⇒']))
        .or_else(|| s.find("=>"));
    match end.map(|i| s[..i].trim()) {
        Some(x) if x.chars().count() > 1 => x.into(),
        _ => s.into(),
    }
}

fn zip(files: &[(&str, String)]) -> std::io::Result<Vec<u8>> {
    let (mut out, mut list) = (vec![], vec![]);
    for (name, text) in files {
        let at = out.len() as u32;
        let mut e = flate2::write::DeflateEncoder::new(vec![], flate2::Compression::fast());
        e.write_all(text.as_bytes())?;
        let packed = e.finish()?;
        let mut crc = flate2::Crc::new();
        crc.update(text.as_bytes());
        let mut head = vec![20, 0, 0, 0, 8, 0, 0, 0, 0, 0];
        head.extend(crc.sum().to_le_bytes());
        head.extend((packed.len() as u32).to_le_bytes());
        head.extend((text.len() as u32).to_le_bytes());
        head.extend((name.len() as u16).to_le_bytes());
        head.extend([0; 2]);
        out.extend(b"PK\x03\x04");
        out.extend(&head);
        out.extend(name.as_bytes());
        out.extend(packed);
        list.extend(b"PK\x01\x02\x14\x00");
        list.extend(&head);
        list.extend([0; 10]);
        list.extend(at.to_le_bytes());
        list.extend(name.as_bytes());
    }
    let (at, n) = (out.len() as u32, files.len() as u16);
    out.extend(&list);
    out.extend(b"PK\x05\x06\0\0\0\0");
    out.extend(n.to_le_bytes());
    out.extend(n.to_le_bytes());
    out.extend((list.len() as u32).to_le_bytes());
    out.extend(at.to_le_bytes());
    out.extend([0; 2]);
    Ok(out)
}

fn clock(s: u32) -> String {
    format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
}

/// One GTFS file for all lines of one time zone.
fn gtfs(zone: &str, lines: &[(&Line, Vec<i64>)], stops: &HashMap<i64, Stop>) -> std::io::Result<Vec<u8>> {
    let mut agencies = vec![];
    let mut agency = String::from("agency_id,agency_name,agency_url,agency_timezone\n");
    let mut stop = String::from("stop_id,stop_name,stop_lat,stop_lon\n");
    let mut route = String::from("route_id,agency_id,route_short_name,route_long_name,route_type,route_color\n");
    let mut trip = String::from("route_id,service_id,trip_id,trip_headsign,direction_id\n");
    let mut time = String::from("trip_id,arrival_time,departure_time,stop_id,stop_sequence\n");
    let mut often = String::from("trip_id,start_time,end_time,headway_secs,exact_times\n");
    let mut seen = HashSet::new();
    let mut routes: HashMap<(String, String, usize), usize> = HashMap::new();
    for (n, (l, ids)) in lines.iter().enumerate() {
        let a = agencies.iter().position(|a| *a == l.who).unwrap_or_else(|| {
            agency += &format!(
                "a{},\"{}\",https://www.openstreetmap.org,{zone}\n",
                agencies.len(),
                l.who
            );
            agencies.push(l.who.clone());
            agencies.len() - 1
        });
        // Both ways and all branches of a line are one line.
        // "Yellow Line" is what people say and what stands on the train, not its number 2 in the map.
        let long = l.long.chars().count();
        let name = if long > 1 && (long <= 28 || l.short.is_empty()) {
            &l.long
        } else {
            &l.short
        };
        let next = routes.len();
        let r = *routes.entry((name.clone(), l.colour.clone(), a)).or_insert_with(|| {
            let kind = match l.kind.as_str() {
                "subway" => 1,
                "monorail" => 12,
                _ => 0,
            };
            route += &format!("r{next},a{a},\"{name}\",\"{}\",{kind},{}\n", l.long, l.colour);
            next
        });
        let sign = ids.last().map_or("", |i| stops[i].name.as_str());
        trip += &format!("r{r},all,t{n},\"{sign}\",0\n");
        let mut at = 0;
        for (k, id) in ids.iter().enumerate() {
            let s = &stops[id];
            if seen.insert(*id) {
                stop += &format!("n{id},\"{}\",{:.5},{:.5}\n", s.name, s.at.1, s.at.0);
            }
            if k > 0 {
                at += ride(metres(stops[&ids[k - 1]].at, s.at));
            }
            let go = clock(at);
            time += &format!("t{n},{go},{go},n{id},{k}\n");
        }
        often += &format!("t{n},{},{},{},0\n", clock(l.hours.0), clock(l.hours.1), l.every);
    }
    let days = "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n\
                all,1,1,1,1,1,1,1,20260101,20451231\n";
    zip(&[
        ("agency.txt", agency),
        ("stops.txt", stop),
        ("routes.txt", route),
        ("trips.txt", trip),
        ("stop_times.txt", time),
        ("frequencies.txt", often),
        ("calendar.txt", days.into()),
    ])
}

/// Makes `to` from the answers of Overpass in `files`. Says how many lines and stations are in it.
pub fn metro(files: &[Value], to: &std::path::Path) -> Result<(usize, usize)> {
    let (stops, lines) = read(files);
    // A line that is mapped in one direction runs in the other one too.
    let ends: HashSet<(String, i64, i64)> = lines
        .iter()
        .map(|l| (l.short.clone(), l.stops[0], l.stops[l.stops.len() - 1]))
        .collect();
    let near = |a: i64, b: i64| metres(stops[&a].at, stops[&b].at) < 700.0;
    let mut zones: BTreeMap<&str, Vec<(&Line, Vec<i64>)>> = BTreeMap::new();
    for l in &lines {
        let (a, b) = (l.stops[0], l.stops[l.stops.len() - 1]);
        let back = ends.iter().any(|e| e.0 == l.short && near(e.1, b) && near(e.2, a));
        let zone = match zones::zone(stops[&a].at) {
            "" => continue,
            z => z,
        };
        let own = zones.entry(zone).or_default();
        own.push((l, l.stops.clone()));
        if !back
            || near(a, b)
                && !lines
                    .iter()
                    .any(|o| o.id != l.id && o.short == l.short && near(o.stops[0], a))
        {
            own.push((l, l.stops.iter().rev().copied().collect()));
        }
    }
    let mut packs = vec![];
    for (zone, l) in &zones {
        packs.push(gtfs(zone, l, &stops)?);
    }
    let list: Vec<&[u8]> = packs.iter().map(Vec::as_slice).collect();
    let bad = yfgo_core::transit::make_times(&list, &[], to)?;
    if let Some((i, e)) = bad.first() {
        let zone = zones.keys().nth(*i).copied().unwrap_or("");
        return Err(Error::Broken(format!("{zone}: {e}")));
    }
    let on: HashSet<i64> = lines.iter().flat_map(|l| l.stops.iter().copied()).collect();
    Ok((lines.len(), on.len()))
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used)]
    use super::*;

    #[test]
    fn a_line_in_one_direction_leads_both_ways() {
        let node = |id: i64, name: &str, lat: f64| serde_json::json!({"type": "node", "id": id, "lon": 77.2, "lat": lat, "tags": {"name": name}});
        let stop = |id: i64| serde_json::json!({"type": "node", "ref": id, "role": "stop"});
        let v = serde_json::json!({"elements": [
            {"type": "relation", "id": 7, "tags": {"route": "subway", "ref": "2", "name": "Yellow Line (A → C)", "network": "Metro"},
             "members": [stop(1), stop(2), stop(3)]},
            {"type": "relation", "id": 8, "tags": {"route": "subway", "state": "proposed"}, "members": [stop(1), stop(3)]},
            node(1, "A", 28.60), node(2, "B", 28.61), node(3, "C", 28.62)
        ]});
        let to = std::env::temp_dir().join(format!("yfgo-metro-{}.yft", std::process::id()));
        assert_eq!(metro(&[v], &to).unwrap(), (1, 3));
        let t = yfgo_core::transit::Times::open(std::slice::from_ref(&to)).unwrap();
        std::fs::remove_file(&to).ok();
        let lines = t.network(&[yfgo_core::transit::Class::Metro]);
        assert_eq!(lines.len(), 1, "both ways are one line");
        assert_eq!(lines[0].stops.len(), 3);
    }

    #[test]
    fn small_things() {
        assert_eq!(colour("#4169E1"), "4169E1");
        assert_eq!(colour("#0af"), "00AAFF");
        assert_eq!(colour("aqua"), "19B5C8");
        assert_eq!(colour("url(x)"), "");
        assert_eq!(
            (every("5"), every("00:04:30"), every("x")),
            (Some(300), Some(270), None)
        );
        assert_eq!(hours("Mo-Su 05:15-00:30"), None);
        assert_eq!(hours("05:15-00:30"), Some((18_900, 88_200)));
        assert_eq!(
            line_name("Yellow Line (Samaypur Badli → Millennium City Centre)"),
            "Yellow Line"
        );
        assert_eq!(line_name("U2"), "U2");
        // 1.1 km in about two minutes.
        assert!((110..135).contains(&ride(1_100.0)));
    }
}
