//! What nobody would type and where nobody stands: the search, the codes, the links and the hours answer it, and never crash.
mod delhi;
use delhi::{index, view, ME};
use yfgo_core::search::{Ask, Filter};
use yfgo_core::{codes, geo, hours::Hours, sky, Bounds, Point, Stop};

struct Dice(u64);
impl Dice {
    fn below(&mut self, n: usize) -> usize {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) as usize % n
    }
}

const PARTS: &[&str] = &[
    "park",
    "atm",
    "near me",
    "open now",
    "24",
    "kfc",
    "cheap",
    "between",
    "and",
    "to",
    "from",
    "home",
    "\"",
    "'",
    "(",
    ")",
    "-",
    "--",
    "/",
    "\\",
    "%",
    "%s",
    "{0}",
    "\0",
    "\u{200d}",
    "\u{202e}",
    "👨‍👩‍👧",
    "é",
    "e\u{301}\u{301}\u{301}",
    "ß",
    "İ",
    "ı",
    "ﷺ",
    "मंदिर",
    "寿司",
    "北京",
    "한국",
    "ไทย",
    "עברית",
    "مقهى",
    "28.6139",
    "77,2090",
    "°",
    "′",
    "N",
    "W",
    "-0",
    "1e999",
    "NaN",
    "99999999999999999999",
    "²",
    "½",
    "٣",
    "7JWV",
    "+",
    "ttnf",
    "geo:",
    "https://",
    "www.",
    "?q=",
    "@",
    ",,",
    "..",
    ";",
    "&",
    "=",
    "#",
    "Mo-Fr",
    "08:00",
    "26:00",
    "off",
    "PH",
    "sunrise",
    "||",
    "week 1-53",
    "2026",
    "\n",
    "\t",
    " ",
    "MCD",
    "110001",
    "3/4",
    "A",
    "x",
    "sushi without fish",
    "31T",
    "FHX",
];

fn words(d: &mut Dice) -> String {
    let mut s = String::new();
    for _ in 0..1 + d.below(9) {
        s += PARTS[d.below(PARTS.len())];
        if d.below(3) > 0 {
            s.push(' ');
        }
    }
    // Now and then one letter is another one.
    if d.below(3) == 0 {
        let mut c: Vec<char> = s.chars().collect();
        let i = d.below(c.len());
        c[i] = char::from_u32(d.below(0x11_0000) as u32).unwrap_or('\u{fffd}');
        s = c.into_iter().collect();
    }
    s
}

const PLACES: [Point; 12] = [
    ME,
    (0.0, 0.0),
    (180.0, 0.0),
    (-180.0, 85.06),
    (12.0, 90.0),
    (12.0, -90.0),
    (179.999_999, -16.5),
    (540.0, 100.0),
    (f64::NAN, 1.0),
    (1.0, f64::INFINITY),
    (-0.0, -0.0),
    (1e300, -1e300),
];

#[test]
fn a_search_answers_whatever_is_typed() {
    let (x, mut d) = (index(), Dice(3));
    for i in 0..1500 {
        let at = PLACES[if d.below(4) == 0 { d.below(PLACES.len()) } else { 0 }];
        let ask = Ask {
            words: words(&mut d),
            me: (d.below(5) > 0).then_some(at),
            view: view(at, [0.0, 0.01, 3.0, 9000.0][d.below(4)]),
            when: [0, 1_798_000_000, -9_000_000_000, i64::MAX / 4][d.below(4)],
            only: Filter::default(),
            most: [0, 1, 20][d.below(3)],
            without: vec![words(&mut d)],
            pages: vec![(words(&mut d), words(&mut d))],
            language: ["en", "", "zz", "hi"][d.below(4)].into(),
            ..Ask::default()
        };
        let said = format!("{i} {ask:?}");
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| x.find(&ask, &Stop::new())));
        let a = r.unwrap_or_else(|_| panic!("{said}"));
        assert!(a.near.len() + a.far.len() <= 200, "{said}");
        assert!(a.near.iter().all(|h| !h.metres.is_nan()), "{said}");
    }
    let long = "sushi ".repeat(20_000);
    x.find(
        &Ask {
            words: long,
            me: Some(ME),
            ..Ask::default()
        },
        &Stop::new(),
    );
}

#[test]
fn a_place_nobody_stands_at_is_no_crash() {
    let x = index();
    for at in PLACES {
        for within in [0.0, 500.0, 1e9, f64::NAN] {
            let _ = (x.near(at, &[], within, 5), x.at(at), x.house("Main Road", "7", at));
        }
        for zoom in [-3.0, 0.0, 14.0, 22.0, 99.0, f64::NAN] {
            let _ = x.on_map(view(at, 2.0), zoom, &[], 50);
        }
        let _ = (x.known_in(view(at, 5.0), 0.0, 9), yfgo_core::zones::country(at));
    }
    let turned = Bounds {
        west: 170.0,
        south: 60.0,
        east: -170.0,
        north: -60.0,
    };
    let _ = (x.on_map(turned, 3.0, &[], 50), x.known_in(turned, 0.0, 9));
    let _ = (
        geo::simplify(&PLACES, 5.0),
        geo::area(&PLACES),
        geo::clip_ring(&PLACES, &turned),
        geo::clip_line(&PLACES, &turned),
    );
    for at in PLACES {
        for when in [0, i64::MAX, i64::MIN, 1_798_000_000] {
            let _ = (sky::sun(at, when), geo::antipode(at));
        }
    }
}

#[test]
fn codes_and_links_read_anything() {
    let mut d = Dice(5);
    for i in 0..60_000 {
        let t = words(&mut d);
        let r = std::panic::catch_unwind(|| (codes::read(&t, ME), codes::links::link(&t)));
        let Ok((p, _)) = r else { panic!("{i} {t:?}") };
        if let Some(p) = p {
            assert!(p.0.abs() <= 180.0 && p.1.abs() <= 90.0, "{t:?} {p:?}");
        }
    }
    // A link that is nearly one.
    let good = [
        "https://www.google.com/maps/place/India+Gate/@28.6129,77.2295,17z/data=!3m1!4b1!4m6!3m5!8m2!3d28.6129!4d77.2295",
        "https://maps.apple.com/?ll=28.6,77.2&q=India%20Gate&z=15",
        "https://www.openstreetmap.org/?mlat=28.6&mlon=77.2#map=17/28.6/77.2",
        "geo:28.6,77.2;u=35?q=28.6,77.2(India%20Gate)",
        "7JWVJ67H+5V Delhi",
        "28°36'46.4\"N 77°13'46.2\"E",
        "43R FM 1234 5678",
        "4P3-JK8-52C9",
    ];
    for _ in 0..40_000 {
        let mut c: Vec<char> = good[d.below(good.len())].chars().collect();
        for _ in 0..1 + d.below(4) {
            let i = d.below(c.len());
            match d.below(3) {
                0 => c[i] = char::from_u32(32 + d.below(300) as u32).unwrap_or('?'),
                1 => c.truncate(i.max(1)),
                _ => c.insert(i, ['%', '/', '9', '-', '+', '.', 'é', '&'][d.below(8)]),
            }
        }
        let t: String = c.into_iter().collect();
        let r = std::panic::catch_unwind(|| (codes::read(&t, ME), codes::links::link(&t)));
        assert!(r.is_ok(), "{t:?}");
    }
    for at in PLACES {
        for f in codes::Form::ALL {
            let _ = codes::write(at, f);
        }
    }
}

#[test]
fn hours_of_any_kind_are_read_or_refused() {
    let good = [
        "Mo-Fr 08:00-18:00; Sa 10:00-14:00; PH off",
        "24/7",
        "sunrise-sunset",
        "Mo-Su 18:00-02:00",
        "Jan-Mar Mo[1] 09:00+; week 2-52/2 Tu 10:00-12:00 || \"by call\"",
        "{fajr}-{isha}",
    ];
    let mut d = Dice(9);
    for _ in 0..1500 {
        let mut c: Vec<char> = good[d.below(good.len())].chars().collect();
        for _ in 0..d.below(4) {
            let i = d.below(c.len());
            c[i] = ['9', '0', '-', ':', ';', 'M', '{', '[', '/', '+', ' ', 'é'][d.below(12)];
        }
        let t: String = c.into_iter().collect();
        let at = PLACES[d.below(PLACES.len())];
        let when = [0, 1_798_000_000, -9_000_000_000, 253_402_300_800, i64::MAX, i64::MIN][d.below(6)];
        let start = std::time::Instant::now();
        let r = std::panic::catch_unwind(|| {
            if let Ok(h) = Hours::read(&t, at) {
                let _ = (
                    h.now(when),
                    h.is_open(when),
                    h.days(when, 7),
                    h.advice(when, when.saturating_add(1800)),
                );
            }
        });
        assert!(start.elapsed().as_millis() < 500, "slow: {t:?} {at:?} {when}");
        assert!(r.is_ok(), "{t:?} {at:?} {when}");
    }
}

#[test]
fn places_that_never_close_answer_at_once() {
    for t in [
        "24/7",
        "Mo-Su 00:00-24:00",
        "Mo-Su 12:00-12:00",
        "00:00-24:00",
        "Mo-Fr 00:00-24:00; Sa,Su 00:00-24:00",
        "off",
        "2019 Mo-Su 08:00-18:00",
        "week 1-53 Mo-Su 00:00-24:00",
        "Feb 30 10:00-12:00",
        "{fajr}-{isha}",
    ] {
        for at in [ME, (12.0, 90.0)] {
            let _ = Hours::read("24/7", at); // the zones and holidays are read once
            let start = std::time::Instant::now();
            if let Ok(h) = Hours::read(t, at) {
                let _ = h.now(1_798_000_000);
            }
            let took = start.elapsed().as_millis();
            assert!(took < 100, "{t} took {took} ms");
        }
    }
}
