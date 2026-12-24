use super::*;
use crate::route::tests::town::Folder;
use crate::route::{Trip, Wish};
use crate::{metres, By};
use std::collections::BTreeMap;
use std::io::Write;

/// Makes a GTFS file. Every second list is packed, the others lie in it as they are.
fn zip(files: &[(&str, String)]) -> Vec<u8> {
    let mut out: Vec<u8> = vec![];
    let mut list: Vec<u8> = vec![];
    for (i, (name, text)) in files.iter().enumerate() {
        let packed = if i % 2 == 0 {
            let mut e = flate2::write::DeflateEncoder::new(vec![], flate2::Compression::default());
            e.write_all(text.as_bytes()).unwrap();
            e.finish().unwrap()
        } else {
            text.as_bytes().to_vec()
        };
        let method: u16 = if i % 2 == 0 { 8 } else { 0 };
        let at = out.len() as u32;
        let mut common = vec![20, 0, 0, 0];
        common.extend(method.to_le_bytes());
        common.extend([0; 8]);
        common.extend((packed.len() as u32).to_le_bytes());
        common.extend((text.len() as u32).to_le_bytes());
        common.extend((name.len() as u16).to_le_bytes());
        common.extend([0; 2]);
        out.extend(b"PK\x03\x04");
        out.extend(&common);
        out.extend(name.as_bytes());
        out.extend(packed);
        list.extend(b"PK\x01\x02\x14\x00");
        list.extend(&common);
        list.extend([0; 10]);
        list.extend(at.to_le_bytes());
        list.extend(name.as_bytes());
    }
    let at = out.len() as u32;
    out.extend(&list);
    out.extend(b"PK\x05\x06\0\0\0\0");
    out.extend((files.len() as u16).to_le_bytes());
    out.extend((files.len() as u16).to_le_bytes());
    out.extend((list.len() as u32).to_le_bytes());
    out.extend(at.to_le_bytes());
    out.extend([0, 0]);
    out
}

/// The middle of the metro of Delhi, with the real order of its stations, as the prototype has it. The times are made up:
/// a train every 6 minutes from 5:30 to 23:00, two minutes between stations.
const STATIONS: &[(&str, f64, f64)] = &[
    ("Karol Bagh", 77.1885, 28.644),
    ("Jhandewalan", 77.1999, 28.6443),
    ("RK Ashram Marg", 77.2083, 28.6392),
    ("Rajiv Chowk", 77.21931, 28.63271),
    ("Barakhamba Road", 77.2249, 28.6298),
    ("Mandi House", 77.2342, 28.6259),
    ("Supreme Court", 77.2425, 28.6234),
    ("Indraprastha", 77.24955, 28.6206),
    ("Kashmere Gate", 77.22805, 28.66667),
    ("Chandni Chowk", 77.2302, 28.6583),
    ("Chawri Bazar", 77.2263, 28.6494),
    ("New Delhi", 77.22175, 28.6425),
    ("Patel Chowk", 77.21449, 28.62337),
    ("Central Secretariat", 77.2118, 28.6152),
    ("Udyog Bhawan", 77.2119, 28.6113),
    ("Lok Kalyan Marg", 77.2111, 28.59735),
    ("Jor Bagh", 77.21253, 28.58651),
    ("Lal Quila", 77.2366, 28.6567),
    ("Jama Masjid", 77.2375, 28.6503),
    ("Delhi Gate", 77.2404, 28.6401),
    ("ITO", 77.2406, 28.6284),
    ("Janpath", 77.2196, 28.6259),
    ("Khan Market", 77.2285, 28.6027),
    ("JLN Stadium", 77.2334, 28.5906),
    ("Jangpura", 77.23932, 28.58304),
    ("Lajpat Nagar", 77.24404, 28.57928),
];
const LINES: &[(&str, &str, &[usize])] = &[
    ("Yellow", "E8B900", &[8, 9, 10, 11, 3, 12, 13, 14, 15, 16]),
    ("Blue", "2F6FED", &[0, 1, 2, 3, 4, 5, 6, 7]),
    ("Violet", "8A5BC8", &[8, 17, 18, 19, 20, 5, 21, 13, 22, 23, 24, 25]),
];

fn clock(s: u32) -> String {
    format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
}

fn metro() -> Vec<(&'static str, String)> {
    let mut stops = String::from(
        "\u{feff}stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station,platform_code,zone_id,stop_code\r\n",
    );
    for (i, s) in STATIONS.iter().enumerate() {
        stops += &format!("S{i},\"{}\",{},{},1,,,,\r\n", s.0, s.2, s.1);
        for l in LINES.iter().filter(|l| l.2.contains(&i)) {
            for d in 0..2 {
                stops += &format!(
                    "S{i}{}{d},\"{}\",{},{},0,S{i},{},Z{},\r\n",
                    l.0,
                    s.0,
                    s.2,
                    s.1,
                    d + 1,
                    i % 3
                );
            }
        }
        stops += &format!(
            "G{i}a,Gate 1,{},{},2,S{i},,,1\r\nG{i}b,Gate 2,{},{},2,S{i},,,2\r\n",
            s.2 + 0.001,
            s.1,
            s.2 - 0.001,
            s.1
        );
    }
    let mut routes = String::from("route_id,agency_id,route_short_name,route_long_name,route_type,route_color\n");
    let mut trips = String::from("route_id,service_id,trip_id,trip_headsign,direction_id\n");
    let mut times = String::from("trip_id,arrival_time,departure_time,stop_id,stop_sequence\n");
    for (name, colour, list) in LINES {
        routes += &format!("{name},DMRC,{name},\"{name} Line, metro\",1,{colour}\n");
        for d in 0..2 {
            let mut l = list.to_vec();
            if d == 1 {
                l.reverse();
            }
            let sign = STATIONS[l[l.len() - 1]].0;
            for (service, from, to, every) in [("week", 19_800, 82_800, 360), ("sunday", 28_800, 79_200, 720)] {
                let mut start = from + d * 60;
                while start <= to {
                    let id = format!("{name}{d}{service}{start}");
                    trips += &format!("{name},{service},{id},{sign},{d}\n");
                    for (k, s) in l.iter().enumerate() {
                        let t = start + k as u32 * 120;
                        // Some times are left out, as many cities do. They lie evenly between.
                        let (a, b) = (clock(t), clock(t + 20));
                        times += &format!("{id},{a},{b},S{s}{name}{d},{}\n", k + 1);
                    }
                    start += every;
                }
            }
        }
    }
    vec![
        ("agency.txt", "agency_id,agency_name,agency_url,agency_timezone\nDMRC,Delhi Metro,https://example.org,Asia/Kolkata\n".into()),
        ("google/stops.txt", stops),
        ("routes.txt", routes),
        ("trips.txt", trips),
        ("stop_times.txt", times),
        (
            "calendar.txt",
            "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nweek,1,1,1,1,1,1,0,20261201,20270331\nsunday,0,0,0,0,0,0,1,20261201,20270331\n".into(),
        ),
        // Christmas runs like a Sunday.
        ("calendar_dates.txt", "service_id,date,exception_type\nweek,20261225,2\nsunday,20261225,1\n".into()),
        ("fare_attributes.txt", "fare_id,price,currency_type,payment_method,transfers\nshort,11,INR,1,\nlong,21,INR,1,\n".into()),
        (
            "fare_rules.txt",
            (0..3).flat_map(|a| (0..3).map(move |b| (a, b))).fold("fare_id,origin_id,destination_id\n".into(), |t, (a, b)| {
                t + &format!("{},Z{a},Z{b}\n", if a == b { "short" } else { "long" })
            }),
        ),
    ]
}

/// Unix seconds of a time in Delhi.
fn delhi(day: (i64, i64, i64), h: i64, m: i64) -> i64 {
    zone::day_of(day.0, day.1, day.2) * 86_400 + h * 3600 + m * 60 - 19_800
}

const THURSDAY: (i64, i64, i64) = (2026, 12, 24);

fn ask(a: Point, b: Point, when: i64) -> Trip {
    let mut t = Trip::new(&[a, b], By::Transit, Wish::Fast);
    t.when = when;
    t
}

fn at(i: usize) -> Point {
    (STATIONS[i].1, STATIONS[i].2)
}

/// Every connection tried in order of time, the simplest thing that is right: the earliest arrival at a place.
fn slowly(t: &Times, a: Point, b: Point, when: i64) -> Option<i64> {
    let n = t.feed.stops.len();
    let mut ready = vec![i64::MAX; n];
    for (d, s) in t.near(a, 1_100.0) {
        ready[s as usize] = when + (d * gtfs::DETOUR / gtfs::SPEED) as i64;
    }
    let ends: BTreeMap<u32, i64> = t
        .near(b, 1_100.0)
        .into_iter()
        .map(|(d, s)| (s, (d * gtfs::DETOUR / gtfs::SPEED) as i64))
        .collect();
    // (leaves, comes, from, to, which trip, first piece)
    let mut l = vec![];
    for (p, x) in t.feed.patterns.iter().enumerate() {
        let z = &t.zones[t.zone_of(x.line)];
        for day in [z.day(when) - 1, z.day(when), z.day(when) + 1] {
            for (i, trip) in x.trips.iter().enumerate().filter(|(_, x)| t.runs(x.service, day)) {
                let times = &t.feed.profiles[trip.profile as usize];
                let start = z.start(day) + trip.start as i64;
                for k in 0..x.stops.len() - 1 {
                    l.push((
                        start + times[k].1 as i64,
                        start + times[k + 1].0 as i64,
                        x.stops[k],
                        x.stops[k + 1],
                        (p, i, day),
                    ));
                }
            }
        }
    }
    l.sort_unstable();
    let mut on = std::collections::HashSet::new();
    let mut best = i64::MAX;
    for (go, come, from, to, trip) in l {
        if go < when || !(on.contains(&trip) || ready[from as usize] <= go) {
            continue;
        }
        on.insert(trip);
        if let Some(e) = ends.get(&to) {
            best = best.min(come + e);
        }
        ready[to as usize] = ready[to as usize].min(come + (t.feed.changes[to as usize] as i64).max(75));
        for w in &t.feed.walks[to as usize] {
            ready[w.to as usize] = ready[w.to as usize].min(come + w.seconds as i64);
        }
    }
    (best < i64::MAX).then_some(best)
}

fn whole(r: &Ride) {
    assert!(r.parts.windows(2).all(|w| w[0].arrive <= w[1].leave), "{r:#?}");
    assert_eq!(
        (r.parts[0].leave, r.parts[r.parts.len() - 1].arrive),
        (r.leave, r.arrive)
    );
    let rides = r.parts.iter().filter(|p| p.vehicle.is_some()).count();
    assert_eq!(rides as u32, r.changes + 1);
    for p in r.parts.iter().filter(|p| p.vehicle.is_some()) {
        assert!(p.stops.len() > 1 && p.line.len() > 1);
        assert!(p.stops.windows(2).all(|w| w[0].go <= w[1].come));
    }
}

#[test]
fn a_hundred_trips_arrive_when_the_slow_way_says() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let mut seed = 11u64;
    let mut roll = |n: u64| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) % n
    };
    let mut n = 0;
    while n < 100 {
        let place = |r: &mut dyn FnMut(u64) -> u64| {
            let s = at(r(26) as usize);
            crate::go(s, r(360) as f64, r(700) as f64)
        };
        let (a, b) = (place(&mut roll), place(&mut roll));
        if metres(a, b) < 1_500.0 {
            continue;
        }
        let when = delhi((2026, 12, 21 + roll(7) as i64), 5 + roll(17) as i64, roll(60) as i64);
        let want = slowly(&t, a, b, when);
        let got = t.plan(&ask(a, b, when));
        got.iter().for_each(whole);
        assert_eq!(
            got.iter().map(|r| r.arrive).min(),
            want,
            "from {a:?} to {b:?} at {when}"
        );
        n += 1;
    }
}

#[test]
fn a_ride_has_all_that_the_card_shows() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    // Karol Bagh to Khan Market: blue, then violet at Mandi House or yellow and violet.
    let l = t.plan(&ask(at(0), at(22), delhi(THURSDAY, 10, 0)));
    l.iter().for_each(whole);
    // With two changes it is a little quicker, and the one with a single change is there too.
    let r = l.iter().find(|r| r.changes == 1).unwrap();
    let v: Vec<&Part> = r.parts.iter().filter(|p| p.vehicle.is_some()).collect();
    assert_eq!(v[0].vehicle.as_ref().unwrap().line, "Blue");
    assert_eq!(
        (v[0].sign.as_str(), v[0].vehicle.as_ref().unwrap().colour),
        ("Indraprastha", Some(0x2f6fed))
    );
    assert_eq!(v[0].vehicle.as_ref().unwrap().agency, "Delhi Metro");
    assert_eq!(
        (v[1].stops[0].name.as_str(), v[1].stops[0].platform.as_str()),
        ("Mandi House", "1")
    );
    assert_eq!(v[1].stops.last().unwrap().name, "Khan Market");
    // 16 minutes past the half hour are a multiple of six after 5:30.
    assert!((r.price.unwrap(), r.currency.as_str()) == (21.0, "INR") || r.price == Some(11.0));
    assert!(r.leave >= delhi(THURSDAY, 10, 0) && r.arrive - r.leave < 45 * 60);
    // The exit on the right side.
    let north = t.plan(&ask(at(0), crate::go(at(22), 0.0, 300.0), delhi(THURSDAY, 10, 0)));
    let south = t.plan(&ask(at(0), crate::go(at(22), 180.0, 300.0), delhi(THURSDAY, 10, 0)));
    assert_eq!(
        (
            north[0].parts.last().unwrap().door.as_str(),
            south[0].parts.last().unwrap().door.as_str()
        ),
        ("1", "2")
    );
}

#[test]
fn a_file_of_ours_says_the_same_and_is_small() {
    let dir = Folder::new("times");
    let raw = zip(&metro());
    let to = dir.0.join("times.yft");
    assert!(make_times(&[&raw, b"no zip"], &[], &to).unwrap().len() == 1);
    let (a, b) = (
        Times::read(&[&raw]).unwrap(),
        Times::open(std::slice::from_ref(&to)).unwrap(),
    );
    let q = ask(at(8), at(25), delhi(THURSDAY, 18, 7));
    let (x, y) = (a.plan(&q), b.plan(&q));
    assert_eq!(x.len(), y.len());
    assert!(
        !x.is_empty()
            && x.iter()
                .zip(&y)
                .all(|(x, y)| (x.leave, x.arrive, x.price) == (y.leave, y.arrive, y.price))
    );
    let size = std::fs::metadata(&to).unwrap().len();
    assert!(size < raw.len() as u64 / 5, "{size} of {}", raw.len());
    // Only what stops in the shape.
    let ring = vec![(77.23, 28.57), (77.25, 28.57), (77.25, 28.60), (77.23, 28.60)];
    make_times(&[&raw], &[ring], &to).unwrap();
    let c = Times::open(std::slice::from_ref(&to)).unwrap();
    assert!(c.plan(&ask(at(0), at(7), delhi(THURSDAY, 10, 0))).is_empty());
    assert!(!c.plan(&ask(at(8), at(25), delhi(THURSDAY, 10, 0))).is_empty());
    // Any damage is an error and never a crash.
    let good = std::fs::read(&to).unwrap();
    for i in 0..300 {
        let mut b = good.clone();
        if i % 2 == 0 {
            b.truncate(good.len() * i / 300);
        } else {
            let n = (i * 7919) % b.len();
            b[n] ^= 1 << (i % 8);
        }
        std::fs::write(&to, b).unwrap();
        if let Ok(t) = Times::open(std::slice::from_ref(&to)) {
            let _ = t.plan(&q);
        }
    }
}

#[test]
fn scrambled_lists_never_crash() {
    let files = metro();
    let raw = zip(&files);
    let mut seed = 3u64;
    let mut roll = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for i in 0..40 {
        // Wrong bytes in the lists themselves, and in the zip around them.
        let mut f = files.clone();
        for _ in 0..30 {
            let k = roll(f.len());
            let mut b = std::mem::take(&mut f[k].1).into_bytes();
            let n = roll(b.len().min(3_000));
            b[n] = b",\"\n09:x-"[roll(8)];
            f[k].1 = String::from_utf8_lossy(&b).into_owned();
        }
        let mut z = if i % 2 == 0 { zip(&f) } else { raw.clone() };
        if i % 2 == 1 {
            for _ in 0..20 {
                let n = roll(z.len());
                z[n] = roll(256) as u8;
            }
            z.truncate(z.len() - roll(400));
        }
        if let Ok(t) = Times::read(&[&z]) {
            let _ = t.plan(&ask(at(0), at(25), delhi(THURSDAY, 10, 0)));
            let _ = t.board("S3", delhi(THURSDAY, 10, 0));
        }
    }
    assert!(Times::read(&[b""]).is_err());
}

#[test]
fn the_last_train_and_the_first_one() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let night = delhi(THURSDAY, 22, 40);
    let l = t.board("S3", night);
    assert!(l.windows(2).all(|w| w[0].when <= w[1].when) && l[0].when >= night);
    let last: Vec<&Leave> = l.iter().filter(|x| x.last).collect();
    // Yellow and blue, each in two directions.
    assert_eq!(last.len(), 4, "{l:#?}");
    let runs = t.first_last("S3", night);
    assert_eq!(runs.len(), 4);
    let blue = runs
        .iter()
        .find(|r| r.vehicle.line == "Blue" && r.sign == "Indraprastha")
        .unwrap();
    assert_eq!(
        (blue.first, blue.last),
        (delhi(THURSDAY, 5, 36) + 20, delhi(THURSDAY, 23, 6) + 20)
    );
    // The ride that takes the last one says so, and after it there is nothing before the morning.
    let q = ask(at(2), at(7), delhi(THURSDAY, 23, 3));
    let r = t.plan(&q);
    assert!(r[0].parts.iter().any(|p| p.last), "{r:#?}");
    let late = t.plan(&ask(at(2), at(7), delhi(THURSDAY, 23, 40)));
    assert!(late.is_empty() || late[0].parts[1].leave > delhi(THURSDAY, 26, 0));
    // The board in the middle of the night shows the first trains.
    assert!(t.board("S3", delhi(THURSDAY, 2, 0))[0].first);
}

#[test]
fn a_day_with_another_timetable() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let every = |day| {
        let l = t.board("S0Blue0", delhi(day, 10, 0));
        l[1].when - l[0].when
    };
    assert_eq!(every(THURSDAY), 360);
    assert_eq!(every((2026, 12, 27)), 720, "a Sunday");
    assert_eq!(every((2026, 12, 25)), 720, "a holiday on a Friday");
    assert!(
        t.board("S0Blue0", delhi((2027, 5, 1), 10, 0)).is_empty(),
        "after the timetable ends"
    );
    let (a, b) = t.valid().unwrap();
    assert_eq!((a, b), (delhi((2026, 12, 1), 0, 0), delhi((2027, 4, 1), 0, 0)));
    assert!(t.plan(&ask(at(0), at(7), b + 86_400)).is_empty());
}

#[test]
fn be_there_at_a_time() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let target = delhi(THURSDAY, 9, 0);
    let mut q = ask(at(0), at(25), target);
    q.extra.ride.arrive_by = true;
    let l = t.plan(&q);
    assert!(!l.is_empty());
    l.iter().for_each(whole);
    assert!(l.iter().all(|r| r.arrive <= target));
    // Nobody could leave later: the next start comes too late.
    let latest = l.iter().map(|r| r.leave).max().unwrap();
    let next = t.plan(&ask(at(0), at(25), latest + 61));
    assert!(next.iter().all(|r| r.arrive > target), "{latest}");
    // Over midnight: there at 5 in the morning is only possible with the trains of the evening before.
    let mut early = ask(at(0), at(7), delhi((2026, 12, 25), 5, 0));
    early.extra.ride.arrive_by = true;
    let l = t.plan(&early);
    assert!(l
        .iter()
        .all(|r| r.arrive <= early.when && r.leave < delhi((2026, 12, 25), 0, 0)));
    assert!(!l.is_empty());
}

fn bus() -> Vec<(&'static str, String)> {
    // A bus that is near at both ends, and a night bus over midnight that comes about every 20 minutes.
    let p = |i: usize, dx: f64| (STATIONS[i].1 + dx, STATIONS[i].2);
    let stops = [
        ("B1", p(0, 0.003)),
        ("B2", p(3, 0.001)),
        ("B3", p(22, -0.0025)),
        ("B4", p(25, 0.002)),
    ];
    let mut s = String::from("stop_id,stop_name,stop_lat,stop_lon\n");
    for (id, at) in stops {
        s += &format!("{id},Bus {id},{},{}\n", at.1, at.0);
    }
    let mut trips = String::from("route_id,service_id,trip_id\n");
    let mut times = String::from("trip_id,arrival_time,departure_time,stop_id,stop_sequence\n");
    for h in 6..22 {
        for q in 0..4 {
            let id = format!("b{h}{q}");
            trips += &format!("413,all,{id}\n");
            let t = |m: u32| clock(h * 3600 + q * 900 + m * 60);
            times += &format!(
                "{id},{0},{0},B1,1\n{id},,,B2,2\n{id},,,B3,3\n{id},{1},{1},B4,4\n",
                t(0),
                t(55)
            );
        }
    }
    trips += "N1,all,night\n";
    times += "night,00:00:00,00:00:00,B1,1\nnight,00:40:00,00:40:00,B4,2\n";
    vec![
        (
            "agency.txt",
            "agency_id,agency_name,agency_timezone\nDTC,\"Delhi \"\"DTC\"\" Bus\",Asia/Kolkata\n".into(),
        ),
        ("stops.txt", s),
        (
            "routes.txt",
            "route_id,route_short_name,route_type\n413,413,3\nN1,N1,3\n".into(),
        ),
        ("trips.txt", trips),
        ("stop_times.txt", times),
        (
            "calendar_dates.txt",
            (20..=31).fold("service_id,date,exception_type\n".into(), |t, d| {
                t + &format!("all,202612{d},1\n")
            }),
        ),
        (
            "frequencies.txt",
            "trip_id,start_time,end_time,headway_secs,exact_times\nnight,23:00:00,28:00:00,1200,0\n".into(),
        ),
        (
            "fare_attributes.txt",
            "fare_id,price,currency_type,payment_method,transfers\nb,10,INR,0,0\n".into(),
        ),
    ]
}

/// Lines, minutes, changes, walk and price in a few words.
fn brief(r: &Ride) -> String {
    let l: Vec<&str> = r
        .parts
        .iter()
        .filter_map(|p| Some(p.vehicle.as_ref()?.line.as_str()))
        .collect();
    let when = |t: i64| (t + 19_800) % 86_400 / 60;
    format!(
        "{l:?} {}-{} {} {:.0} m {:?}",
        when(r.leave),
        when(r.arrive),
        r.changes,
        r.walk_metres,
        r.price
    )
}

#[test]
fn several_best_answers_and_two_timetables_together() {
    let (m, b) = (zip(&metro()), zip(&bus()));
    let t = Times::read(&[&m, &b]).unwrap();
    let mut q = ask(at(0), at(25), delhi(THURSDAY, 10, 0));
    let l = t.plan(&q);
    l.iter().for_each(whole);
    // The metro is quicker, the bus has no change and is cheaper.
    let has = |r: &Ride, c: Class| r.parts.iter().any(|p| p.vehicle.as_ref().is_some_and(|v| v.class == c));
    assert!(
        l.iter().any(|r| has(r, Class::Metro)) && l.iter().any(|r| r.changes == 0 && has(r, Class::Bus)),
        "{:?}",
        l.iter().map(brief).collect::<Vec<_>>()
    );
    assert!(has(&l[0], Class::Metro));
    q.extra.ride.care = Care::Changes;
    assert_eq!(t.plan(&q)[0].changes, 0);
    q.extra.ride.care = Care::Price;
    let cheap = &t.plan(&q)[0];
    assert_eq!(cheap.price, Some(10.0));
    assert_eq!(cheap.parts[1].vehicle.as_ref().unwrap().agency, "Delhi \"DTC\" Bus");
    q.extra.ride.without = vec![Class::Bus];
    assert!(t.plan(&q).iter().all(|r| !has(r, Class::Bus)));
    // No one of them beats another in everything.
    q.extra.ride = RideWish::default();
    let l = t.plan(&q);
    for (i, a) in l.iter().enumerate() {
        for b in l.iter().skip(i + 1) {
            let all =
                a.arrive <= b.arrive && a.leave >= b.leave && a.changes <= b.changes && a.walk_metres <= b.walk_metres;
            assert!(!(all && a.price <= b.price && a.price.is_some()), "{a:#?} {b:#?}");
        }
    }
}

#[test]
fn a_night_bus_that_comes_about_every_twenty_minutes() {
    let t = Times::read(&[&zip(&bus())]).unwrap();
    // A quarter past one on Friday is still the timetable of Thursday.
    let when = delhi((2026, 12, 25), 1, 15);
    let r = &t.plan(&ask(at(0), at(25), when))[0];
    let p = r.parts.iter().find(|p| p.vehicle.is_some()).unwrap();
    assert_eq!((p.vehicle.as_ref().unwrap().line.as_str(), p.about), ("N1", 20));
    assert_eq!(p.sign, "Bus B4", "without a sign it is the last stop");
    assert!(r.leave >= when && p.leave - when < 1_800);
    // Times that were left out lie between the others.
    let day = t.plan(&ask(at(0), at(22), delhi(THURSDAY, 10, 0)));
    let p = day[0].parts.iter().find(|p| p.vehicle.is_some()).unwrap();
    let last = p.stops.last().unwrap();
    assert_eq!(last.id, "B3");
    assert!(last.come > p.leave + 1_200 && last.come < p.leave + 55 * 60);
}

#[test]
fn with_a_bicycle_to_the_metro() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let far = crate::go(at(0), 270.0, 3_500.0);
    let mut q = ask(far, at(7), delhi(THURSDAY, 10, 0));
    q.extra.ride.first_by_bike = true;
    let l = t.plan(&q);
    let r = &l[0];
    assert_eq!((r.parts[0].by, r.parts.last().unwrap().by), (By::Bike, By::Walk));
    let ride = r.parts[0].arrive - r.parts[0].leave;
    assert!((900..1_800).contains(&ride), "{ride}");
    assert!(r.walk_metres < 1_000.0);
}

#[test]
fn stations_around() {
    let t = Times::read(&[&zip(&metro()), &zip(&bus())]).unwrap();
    let l = t.around(at(3), 900.0);
    assert_eq!((l[0].id.as_str(), l[0].name.as_str()), ("S3", "Rajiv Chowk"));
    assert_eq!(
        l[0].vehicles.iter().map(|v| v.line.as_str()).collect::<Vec<_>>(),
        ["Blue", "Yellow"]
    );
    assert!(l.iter().any(|s| s.id == "B2") && l.windows(2).all(|w| w[0].metres <= w[1].metres));
    assert!(t.around((f64::NAN, 0.0), 500.0).is_empty());
    assert!(t.board("nothing", 0).is_empty());
    assert!(Times::default().plan(&ask(at(0), at(1), 0)).is_empty());
}

/// A city with 6,000 stops and 400 lines: `cargo test --release big_city -- --ignored --nocapture`.
#[test]
#[ignore]
fn big_city() {
    let mut stops = String::from("stop_id,stop_name,stop_lat,stop_lon\n");
    for i in 0..80 {
        for j in 0..75 {
            stops += &format!(
                "{i}_{j},Stop {i} {j},{},{}\n",
                28.4 + j as f64 * 0.004,
                77.0 + i as f64 * 0.0045
            );
        }
    }
    let mut routes = String::from("route_id,route_short_name,route_type\n");
    let mut trips = String::from("route_id,service_id,trip_id\n");
    let mut times = String::from("trip_id,arrival_time,departure_time,stop_id,stop_sequence\n");
    let mut n = 0u32;
    for l in 0..400u32 {
        routes += &format!("{l},{l},3\n");
        let (a, b) = ((l * 37) % 80, (l * 53) % 75);
        for d in 0..2u32 {
            for t in 0..70u32 {
                n += 1;
                trips += &format!("{l},all,t{n}\n");
                for k in 0..35u32 {
                    let x = if d == 0 { k } else { 34 - k };
                    let s = if l % 2 == 0 {
                        ((a + x) % 80, (b + x / 6) % 75)
                    } else {
                        ((a + x / 7) % 80, (b + x) % 75)
                    };
                    let c = clock(18_000 + t * 900 + k * 100 + l % 600);
                    times += &format!("t{n},{c},{c},{}_{},{k}\n", s.0, s.1);
                }
            }
        }
    }
    let files = vec![
        ("agency.txt", "agency_id,agency_name,agency_timezone\nA,A,Asia/Kolkata\n".to_string()),
        ("stops.txt", stops),
        ("routes.txt", routes),
        ("trips.txt", trips),
        ("stop_times.txt", times),
        ("calendar.txt", "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nall,1,1,1,1,1,1,1,20261201,20270331\n".into()),
    ];
    let raw = zip(&files);
    let dir = Folder::new("city");
    let to = dir.0.join("times.yft");
    let s = std::time::Instant::now();
    make_times(&[&raw], &[], &to).unwrap();
    println!(
        "{} stop times, zip {} KB, made in {:.1?}, {} KB",
        n * 35,
        raw.len() / 1000,
        s.elapsed(),
        std::fs::metadata(&to).unwrap().len() / 1000
    );
    let s = std::time::Instant::now();
    let t = Times::open(&[to]).unwrap();
    println!("opened in {:.1?}", s.elapsed());
    for by in [false, true] {
        let mut q = ask((77.02, 28.42), (77.3, 28.65), delhi(THURSDAY, 10, 0));
        q.extra.ride.arrive_by = by;
        let s = std::time::Instant::now();
        let l = t.plan(&q);
        println!(
            "arrive by {by}: {} rides in {:.1?}: {:?}",
            l.len(),
            s.elapsed(),
            l.iter().map(brief).collect::<Vec<_>>()
        );
    }
    let s = std::time::Instant::now();
    println!(
        "{} on the board in {:.1?}",
        t.board("40_40", delhi(THURSDAY, 10, 0)).len(),
        s.elapsed()
    );
}

#[test]
fn the_walks_are_real_ways() {
    let t = Times::read(&[&zip(&metro())]).unwrap();
    let mut r = crate::route::tests::delhi::roads();
    let stop = crate::Stop::new();
    let (a, b) = (crate::route::tests::delhi::HERE, crate::route::tests::delhi::TOMB);
    for by in [false, true] {
        let mut q = ask(a, crate::go(b, 270.0, 900.0), delhi(THURSDAY, 10, 0));
        q.extra.ride.arrive_by = by;
        let l = t.plan_on(&q, &mut r, &stop).unwrap();
        assert!(!l.is_empty());
        for x in &l {
            whole(x);
            assert!(if by { x.arrive <= q.when } else { x.leave >= q.when });
            for p in [&x.parts[0], x.parts.last().unwrap()] {
                let long: f64 = p.line.windows(2).map(|w| metres(w[0], w[1])).sum();
                assert!(
                    p.line.len() > 3 && (long - p.metres).abs() < 30.0,
                    "{long} {}",
                    p.metres
                );
            }
        }
    }
    // Without streets the guess stays.
    let empty = Folder::new("nostreets");
    let mut none = crate::route::Roads::open(std::slice::from_ref(&empty.0)).unwrap();
    let q = ask(a, at(22), delhi(THURSDAY, 10, 0));
    assert_eq!(t.plan_on(&q, &mut none, &stop).unwrap(), t.plan(&q));
}
