use super::*;
use crate::geo::days;
use crate::testing::Dice;

const DELHI: Point = (77.2167, 28.6315);

fn off(a: f64, b: f64) -> f64 {
    ((a - b + 540.0).rem_euclid(360.0) - 180.0).abs()
}

/// Place, moment, azimuth and height of the sun with the air, of the moon without it, how much of the moon is lit, and its
/// distance. From PyEphem 4.2, which has the full theory of the planets (VSOP87) and is within 0.01 degrees of the
/// calculator of NOAA.
type Known = (&'static str, Point, i64, f64, f64, f64, f64, f64, f64);
#[rustfmt::skip]
const SKY: &[Known] = &[
    ("Delhi", (77.2167, 28.6315), 1798093800, 174.031, 37.737, 350.805, -34.584, 0.998, 360251.),
    ("Tromso", (18.955, 69.649), 1782079200, 349.421, 3.656, 259.305, 0.368, 0.502, 388341.),
    ("Quito", (-78.4678, -0.1807), 1805551200, 89.987, 39.673, 287.756, -62.370, 0.954, 373172.),
    ("Sydney", (151.2093, -33.8688), 1797818400, 351.221, 79.458, 93.343, -47.511, 0.872, 371233.),
    ("New York", (-74.006, 40.7128), 1814725800, 233.293, 64.054, 214.587, 69.542, 0.007, 352312.),
    ("Tokyo", (139.6917, 35.6895), 1790132400, 191.148, 53.754, 77.868, -45.237, 0.867, 399479.),
    ("Cape Town", (18.4241, -33.9249), 1800007200, 47.369, 72.273, 81.937, -10.258, 0.455, 385688.),
    ("London", (-0.1276, 51.5072), 1786555800, 272.530, 17.082, 272.943, 16.896, 0.000, 365040.),
    ("Ushuaia", (-68.303, -54.8019), 1829505600, 287.769, 40.576, 239.932, -0.784, 0.245, 382048.),
    ("Honolulu", (-157.8583, 21.3069), 1835470800, 135.789, 51.554, 81.372, 23.806, 0.173, 395202.),
    ("Reykjavik", (-21.9426, 64.1466), 1903867200, 153.333, 38.915, 169.529, 39.602, 0.012, 399929.),
    ("Singapore", (103.8198, 1.3521), 2075605200, 194.393, 81.819, 107.840, -10.161, 0.577, 404086.),
];

#[test]
fn sun_and_moon_at_twelve_places_and_dates() {
    for (name, at, when, az, h, maz, mh, lit, km) in SKY.iter().copied() {
        let s = sun(at, when);
        assert!(
            off(s.azimuth, az) < 0.1 && (s.height - h).abs() < 0.05,
            "{name} {s:?} {az} {h}"
        );
        let m = moon(at, when);
        let raw = m.angles.height - lifted_from(m.angles.height);
        assert!(
            off(m.angles.azimuth, maz) < 0.15 && (raw - mh).abs() < 0.1,
            "{name} {m:?} {maz} {mh}"
        );
        assert!(
            (m.lit - lit).abs() < 0.005 && (m.km / km - 1.0).abs() < 0.018,
            "{name} {m:?} {lit} {km}"
        );
    }
}

/// The lift of the air for a height that has it already.
fn lifted_from(seen: f64) -> f64 {
    let mut raw = seen;
    for _ in 0..20 {
        raw = seen - lifted(raw);
    }
    seen - raw
}

#[test]
fn rising_setting_and_the_light_before() {
    // Rise, set, noon, then 6, 12 and 18 degrees below the horizon, then the moon. 0: it does not happen.
    #[rustfmt::skip]
    let known: [(&str, Point, i64, [i64; 11]); 5] = [
        ("Delhi", DELHI, days(2026, 12, 24), [1798076455, 1798113615, 1798095034, 1798074898, 1798115172, 1798073129, 1798116940, 1798071395, 1798118675, 1798114640, 1798077390]),
        ("London", (-0.1276, 51.5072), days(2026, 6, 21), [1782013388, 1782073291, 1782043339, 1782010519, 1782076159, 1782006040, 1782080637, 0, 0, 1782042029, 1781998469]),
        ("Sydney", (151.2093, -33.8688), days(2027, 3, 10), [1804621795, 1804666841, 1804644334, 1804620287, 1804668345, 1804618516, 1804670112, 1804616710, 1804671912, 1804627254, 1804669200]),
        ("Quito", (-78.4678, -0.1807), days(2026, 9, 23), [1790161376, 1790204964, 1790183170, 1790160136, 1790206204, 1790158696, 1790207643, 1790157256, 1790209083, 1790197141, 1790152563]),
        ("Reykjavik", (-21.9426, 64.1466), days(2026, 12, 21), [1797852136, 1797866967, 1797859551, 1797847380, 1797871722, 1797843232, 1797875870, 1797839631, 1797879471, 1797856331, 1797842494]),
    ];
    for (name, at, date, want) in known {
        let d = day(at, date);
        let got = [
            d.rise,
            d.set,
            Some(d.noon),
            d.civil.0,
            d.civil.1,
            d.nautical.0,
            d.nautical.1,
            d.astronomical.0,
            d.astronomical.1,
        ];
        for (g, w) in got.iter().zip(want) {
            assert!((g.unwrap_or(0) - w).abs() <= 45, "{name} {got:?} {want:?}");
        }
        let (up, down) = moon_day(at, date);
        // The list takes the middle of the disc for a flat edge of 34 minutes, so allow two minutes.
        for (g, w) in [up, down].into_iter().zip([want[9], want[10]]) {
            assert!((g.unwrap_or(0) - w).abs() <= 200, "{name} {up:?} {down:?} {want:?}");
        }
        assert!(!d.always_up && !d.always_down);
        let (g, e) = (d.golden_morning.unwrap(), d.golden_evening.unwrap());
        assert!(g.0 < d.rise.unwrap() && g.1 > d.rise.unwrap() && e.0 < d.set.unwrap() && e.1 > d.set.unwrap());
        assert_eq!(d.blue_morning.unwrap().1, g.0);
    }
}

#[test]
fn days_without_night_and_nights_without_day() {
    let tromso = (18.955, 69.649);
    let d = day(tromso, days(2026, 6, 21));
    assert!(d.always_up && d.rise.is_none() && d.light == 86_400 && !d.always_down);
    let d = day(tromso, days(2026, 12, 21));
    assert!(d.always_down && d.light == 0 && d.civil.0.is_some());
    // Every day of a year at many heights has times in order, also at the poles.
    for la in [-90.0, -78.0, -66.5, -30.0, 0.0, 47.0, 66.0, 71.0, 90.0] {
        let mut before = None::<i64>;
        for i in (0..365).step_by(5) {
            let d = day((25.0, la), days(2027, 1, 1) + i);
            if let (Some(a), Some(b)) = (d.rise, d.set) {
                assert!(a <= d.noon && d.noon <= b && b - a == d.light, "{la} {i} {d:?}");
            }
            assert!(!(d.always_up && d.always_down));
            assert!(before.is_none_or(|b| d.noon > b));
            before = Some(d.noon);
        }
    }
}

#[test]
fn when_the_moon_is_new_and_full() {
    let from = days(2026, 12, 24) * 86_400;
    for (q, w) in [1799353458, 1800045267, 1798075689, 1798657165].into_iter().enumerate() {
        let got = next_phase(from, q as u8);
        assert!((got - w).abs() < 900, "{q} {got} {w}");
    }
    assert_eq!(moon(DELHI, next_phase(from, 2)).phase, Phase::Full);
    let after = next_phase(next_phase(from, 2) + 1, 2);
    assert!((29.0..30.1).contains(&((after - next_phase(from, 2)) as f64 / 86_400.0)));
}

#[test]
fn planets_and_stars() {
    #[rustfmt::skip]
    let known = [
        ("Mercury", 1798126200, 264.9, -49.64), ("Mercury", 1967400000, 47.53, -39.79),
        ("Venus", 1798126200, 352.68, -74.86), ("Venus", 1967400000, 33.33, -41.6),
        ("Mars", 1798126200, 65.42, -18.69), ("Mars", 1967400000, 358.45, -39.74),
        ("Jupiter", 1798126200, 70.21, -7.5), ("Jupiter", 1967400000, 121.24, 12.39),
        ("Saturn", 1798126200, 236.07, 46.99), ("Saturn", 1967400000, 337.96, -36.08),
        ("Sirius", 1798126200, 120.99, 17.37), ("Capella", 1798126200, 48.71, 56.4), ("Vega", 1798126200, 319.29, -4.39),
    ];
    for (name, when, az, h) in known {
        let a = stars::light(name, DELHI, when).unwrap().angles;
        let far = (off(a.azimuth, az) * f64::to_radians(h).cos()).hypot(a.height - h);
        assert!(far < 0.25, "{name} {a:?} {az} {h}");
    }
    let night = tonight(DELHI, 1798126200);
    assert_eq!(night[0].name, "Moon");
    assert!(night.iter().any(|l| l.name == "Sirius") && night.iter().any(|l| l.name == "Saturn"));
    assert!(night.iter().all(|l| l.name != "Vega" && l.name != "Mars"));
    assert!(night.windows(2).all(|w| w[0].magnitude <= w[1].magnitude));
    // By day there is nothing but the moon.
    assert!(tonight(DELHI, 1798093800)
        .iter()
        .all(|l| l.name == "Moon" || l.name == "Venus"));
}

#[test]
fn prayers_in_order_everywhere() {
    let d = days(2026, 12, 24);
    let p = prayers(DELHI, d, Method::of_country("IN"));
    let clock = |t: Option<i64>| {
        let s = t.unwrap() + 19_800 - d * 86_400;
        (s / 3600, s % 3600 / 60)
    };
    assert_eq!(clock(p.sunrise), (7, 10));
    assert_eq!(clock(p.fajr).0, 5);
    assert_eq!(clock(p.dhuhr), (12, 21));
    assert_eq!(clock(p.asr).0, 15);
    assert_eq!(clock(p.maghrib), (17, 30));
    assert_eq!(clock(p.isha).0, 18);
    for la in [-54.0, -20.0, 0.0, 21.4, 51.5, 60.0, 65.0] {
        for i in (0..365).step_by(9) {
            for c in ["IN", "SA", "IR", "FR", "XX"] {
                let p = prayers((10.0, la), d + i, Method::of_country(c));
                let l: Vec<i64> = [p.fajr, p.sunrise, p.dhuhr, p.asr, p.maghrib, p.isha]
                    .into_iter()
                    .map(|t| t.unwrap_or_else(|| panic!("{la} {i} {c} {p:?}")))
                    .collect();
                assert!(l.windows(2).all(|w| w[0] < w[1]), "{la} {i} {c} {p:?}");
            }
        }
    }
    // From tables of mosques: Delhi 266, London 119, New York 58, Jakarta 295.
    for (at, q) in [
        (DELHI, 266.0),
        ((-0.1276, 51.5072), 119.0),
        ((-74.006, 40.7128), 58.5),
        ((106.827, -6.175), 295.0),
    ] {
        assert!(off(qibla(at), q) < 1.0, "{at:?} {}", qibla(at));
    }
}

fn block(at: Point, wide: f64, height: f64) -> Building {
    let (dx, dy) = (wide / 97_700.0, wide / 111_195.0);
    Building {
        ring: vec![at, (at.0 + dx, at.1), (at.0 + dx, at.1 + dy), (at.0, at.1 + dy)],
        base: 0.0,
        height,
    }
}

#[test]
fn a_shadow_has_the_right_size() {
    let sun = Angles {
        azimuth: 180.0,
        height: 45.0,
    };
    // 20 m wide and high, sun in the south at 45 degrees: the shade is 20 m more to the north.
    let b = Buildings::new(&[block(DELHI, 20.0, 20.0)]);
    let s = b.shapes(sun);
    assert_eq!((s.len(), s[0].len()), (1, 1));
    let a = crate::geo::area(&s[0][0]);
    assert!((a / 800.0 - 1.0).abs() < 0.01, "{a}");
    let north = |m: f64| (DELHI.0 + 0.0001, DELHI.1 + m / 111_195.0);
    assert!(b.in_shade(north(39.0), sun) && !b.in_shade(north(41.0), sun) && !b.in_shade(north(-1.0), sun));
    let line = [north(20.0), north(60.0)];
    assert!((b.share(&line, sun) - 0.5).abs() < 0.06);
    assert_eq!(b.share(&line, Angles::default()), 1.0);
    assert!(b.shapes(Angles::default()).is_empty());
    assert!((b.covered(north(-20.0), 0.0, 0.0) - 45.0).abs() < 1.0);
    assert_eq!(b.covered(north(-20.0), 90.0, 0.0), 0.0);
    // A roof in the air: its shade does not touch its feet.
    let mut roof = block(DELHI, 20.0, 40.0);
    roof.base = 30.0;
    let b = Buildings::new(&[roof]);
    assert!(!b.in_shade(north(10.0), sun) && b.in_shade(north(45.0), sun) && !b.in_shade(north(62.0), sun));
}

#[test]
fn shapes_and_points_say_the_same() {
    let mut d = Dice(4);
    for round in 0..40 {
        let list: Vec<Building> = (0..30)
            .map(|_| {
                let at = (DELHI.0 + d.between(0.0, 0.002), DELHI.1 + d.between(0.0, 0.002));
                // Rings with corners to the inside too.
                let n = 5 + d.below(6) as usize;
                let ring = (0..n)
                    .map(|i| go_metres(at, i as f64 * 360.0 / n as f64, d.between(5.0, 25.0)))
                    .collect();
                Building {
                    ring,
                    base: if d.below(5) == 0 { 6.0 } else { 0.0 },
                    height: d.between(8.0, 40.0),
                }
            })
            .collect();
        let b = Buildings::new(&list);
        let sun = Angles {
            azimuth: d.between(0.0, 360.0),
            height: d.between(8.0, 80.0),
        };
        let shapes = b.shapes(sun);
        let mut differ = 0;
        for _ in 0..500 {
            let p = (DELHI.0 + d.between(-0.001, 0.003), DELHI.1 + d.between(-0.001, 0.003));
            let drawn = shapes.iter().any(|s| s.iter().filter(|r| has(r, p)).count() % 2 == 1);
            differ += (drawn != b.in_shade(p, sun)) as usize;
        }
        assert!(differ <= 2, "{round} {differ}");
    }
}

fn go_metres(p: Point, az: f64, m: f64) -> Point {
    crate::go(p, az, m)
}

fn has(r: &[Point], p: Point) -> bool {
    let mut is = false;
    for (a, b) in r.iter().zip(r.iter().cycle().skip(1)) {
        if (a.1 > p.1) != (b.1 > p.1) && p.0 < a.0 + (p.1 - a.1) / (b.1 - a.1) * (b.0 - a.0) {
            is = !is;
        }
    }
    is
}

#[test]
fn what_is_no_building_is_left_out() {
    let sun = Angles {
        azimuth: 200.0,
        height: 30.0,
    };
    let odd = |ring: Vec<Point>, height: f64| Building {
        ring,
        base: 0.0,
        height,
    };
    let (a, b) = (DELHI, (77.218, 28.632));
    let list = [
        odd(vec![], 10.0),
        odd(vec![a], 10.0),
        odd(vec![a, b], 10.0),
        odd(vec![a, b, a], 10.0),
        odd(vec![a, a, a, a], 10.0),
        odd(vec![a, b, (77.219, f64::NAN)], 10.0),
        odd(block(a, 10.0, 1.0).ring, 0.0),
        odd(block(a, 10.0, 1.0).ring, f64::INFINITY),
        odd(vec![(0.0, 0.0), (50.0, 0.0), (50.0, 50.0)], 10.0),
    ];
    let b = Buildings::new(&list);
    assert!(b.is_empty() && b.shapes(sun).is_empty() && b.share(&[a, (77.218, 28.632)], sun) == 0.0);
    assert!(shade(&[], sun).is_empty());
}

#[test]
fn buildings_of_a_real_piece() {
    let f = crate::tiles::File::open(&crate::testing::file("cp.pmtiles")).unwrap();
    let at = (77.2195, 28.6315);
    let (x, y) = crate::mvt::piece(15, at);
    let plain = crate::area::format::unpack(f.raw(15, x, y).unwrap(), f.head.tiles, 1 << 24).unwrap();
    let l = shade::of_piece(&plain, 15, x, y).unwrap();
    assert!(l.len() > 50 && l.iter().any(|b| b.height > 20.0), "{}", l.len());
    let shapes = Buildings::new(&l).shapes(sun(at, 1798093800));
    let v: serde_json::Value = serde_json::from_str(&shade::json(&shapes)).unwrap();
    assert_eq!(v["geometry"]["coordinates"].as_array().unwrap().len(), shapes.len());
    let ring = v["geometry"]["coordinates"][0][0].as_array().unwrap();
    assert_eq!(ring.first(), ring.last());
    assert!(serde_json::from_str::<serde_json::Value>(&shade::json(&[])).is_ok());
}

#[test]
fn three_thousand_buildings_quickly() {
    let mut d = Dice(9);
    let list: Vec<Building> = (0..3000)
        .map(|_| {
            let at = (DELHI.0 + d.between(0.0, 0.02), DELHI.1 + d.between(0.0, 0.02));
            block(at, d.between(8.0, 40.0), d.between(5.0, 30.0))
        })
        .collect();
    let sun = sun(DELHI, 1798093800);
    let start = std::time::Instant::now();
    let shapes = Buildings::new(&list).shapes(sun);
    let ms = start.elapsed().as_millis();
    assert!(shapes.len() > 100);
    println!("3,000 buildings in {ms} ms");
    // Slow only where nothing is optimised.
    assert!(ms < if cfg!(debug_assertions) { 2000 } else { 60 }, "{ms}");
}
