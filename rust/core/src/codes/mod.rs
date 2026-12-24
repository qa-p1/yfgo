//! Every way to write a place as a code: degrees, UTM, MGRS, Plus Codes, geohash and DIGIPIN, read and written. And links.
pub mod links;
mod utm;

use crate::{lon, Point};
pub use links::{link, Link};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Form {
    /// `28.61290, 77.22950`
    Degrees,
    /// `28° 36′ 46.4″ N, 77° 13′ 46.2″ E`
    Seconds,
    /// `28° 36.774′ N, 77° 13.770′ E`, as at sea and in the air
    Minutes,
    /// `43R 717907 3167147`
    Utm,
    /// `43R GM 17907 67147`
    Mgrs,
    /// `7JWVJ66H+5R`
    Plus,
    /// `ttnfv2u0m`
    Geohash,
    /// `39J-49L-L8T4`, India Post, squares of 4 m
    Digipin,
}

impl Form {
    pub const ALL: [Form; 8] = [
        Form::Degrees,
        Form::Seconds,
        Form::Minutes,
        Form::Utm,
        Form::Mgrs,
        Form::Plus,
        Form::Geohash,
        Form::Digipin,
    ];
}

/// A point as a code. Empty where the form does not reach: UTM ends at 84 north and 80 south, DIGIPIN at India's box.
pub fn write(at: Point, form: Form) -> String {
    let at = (lon(at.0), at.1.clamp(-90.0, 90.0));
    let side = |s: &dyn Fn(f64) -> String| {
        let (n, e) = (if at.1 < 0.0 { 'S' } else { 'N' }, if at.0 < 0.0 { 'W' } else { 'E' });
        format!("{} {n}, {} {e}", s(at.1.abs()), s(at.0.abs()))
    };
    match form {
        Form::Degrees => format!("{:.5}, {:.5}", at.1, at.0),
        Form::Seconds => side(&|v| {
            let t = (v * 36_000.0).round() as u64;
            format!("{}° {}′ {}.{}″", t / 36_000, t / 600 % 60, t / 10 % 60, t % 10)
        }),
        Form::Minutes => side(&|v| {
            let t = (v * 60_000.0).round() as u64;
            format!("{}° {}.{:03}′", t / 60_000, t / 1000 % 60, t % 1000)
        }),
        Form::Utm => utm::write(at).unwrap_or_default(),
        Form::Mgrs => utm::write_mgrs(at).unwrap_or_default(),
        Form::Plus => plus(at),
        Form::Geohash => geohash(at, 9),
        Form::Digipin => digipin(at).unwrap_or_default(),
    }
}

/// Reads any code. `near` completes a short Plus Code. `None` when the text is something else.
pub fn read(text: &str, near: Point) -> Option<Point> {
    let t = text
        .trim()
        .trim_matches(|c: char| matches!(c, '(' | ')' | '[' | ']' | '"' | '.' | ','));
    if t.is_empty() || t.len() > 120 {
        return None;
    }
    let named = without_name(t);
    if named.len() < t.len() && t.to_ascii_lowercase().starts_with("geohash") {
        return decode_geohash(&named.to_ascii_lowercase());
    }
    let t = named;
    read_degrees(t)
        .or_else(|| read_digipin(t))
        .or_else(|| read_plus(t, near))
        .or_else(|| utm::read_mgrs(t))
        .or_else(|| utm::read(t))
        .or_else(|| read_geohash(t))
        .filter(|p| p.1.abs() <= 90.0 && p.0.abs() <= 180.0)
}

/// Goes over a word in front, such as "DIGIPIN:" or "GPS".
fn without_name(t: &str) -> &str {
    let lower = t.to_ascii_lowercase();
    for n in [
        "digipin",
        "plus code",
        "pluscode",
        "geohash",
        "mgrs",
        "utm",
        "gps",
        "coordinates",
        "coords",
        "location",
        "latlng",
    ] {
        if lower.starts_with(n) {
            return t[n.len()..].trim_start_matches([' ', ':', '=', '-']);
        }
    }
    t
}

/// Degrees in all the ways people write them.
fn read_degrees(t: &str) -> Option<Point> {
    #[derive(Debug, Clone, Copy, PartialEq)]
    enum Part {
        Number(f64, usize),
        Side(char),
        Gap,
        Sign,
    }
    let mut l: Vec<Part> = vec![];
    // A comma between two digits is a decimal comma only when another sign parts the two numbers.
    let decimal_comma =
        !t.contains('.') && t.matches(',').count() >= 2 || t.contains(';') && t.contains(',') && !t.contains('.');
    let c: Vec<char> = t.chars().collect();
    let mut i = 0;
    while i < c.len() {
        let x = c[i];
        let number =
            x.is_ascii_digit() || matches!(x, '-' | '+' | '−') && c.get(i + 1).is_some_and(|d| d.is_ascii_digit());
        if number {
            let mut s = String::new();
            let minus = matches!(x, '-' | '−');
            if !x.is_ascii_digit() {
                i += 1;
            }
            let (mut dot, mut after) = (false, 0);
            while i < c.len() {
                let d = c[i];
                let point = d == '.' || d == ',' && decimal_comma;
                if d.is_ascii_digit() {
                    s.push(d);
                    after += dot as usize;
                } else if point && !dot && c.get(i + 1).is_some_and(|n| n.is_ascii_digit()) {
                    s.push('.');
                    dot = true;
                } else {
                    break;
                }
                i += 1;
            }
            let v: f64 = s.parse().ok()?;
            l.push(Part::Number(if minus { -v } else { v }, after));
            continue;
        }
        match x {
            'N' | 'S' | 'E' | 'W' | 'n' | 's' | 'e' | 'w' => {
                // A letter alone, or the first of north, south, east, west.
                let word: String = c[i..]
                    .iter()
                    .take_while(|c| c.is_alphabetic())
                    .collect::<String>()
                    .to_lowercase();
                if !matches!(
                    word.as_str(),
                    "n" | "s" | "e" | "w" | "north" | "south" | "east" | "west"
                ) {
                    return None;
                }
                l.push(Part::Side(x.to_ascii_uppercase()));
                i += word.chars().count();
                continue;
            }
            '°' | 'º' | '˚' | '\'' | '′' | '’' | '"' | '″' | '”' | '“' => l.push(Part::Sign),
            ',' | ';' | '/' | '|' => l.push(Part::Gap),
            c if c.is_whitespace() => {}
            _ => {
                // "lat 28.6 lon 77.2" and "28.6 deg".
                let word: String = c[i..]
                    .iter()
                    .take_while(|c| c.is_alphabetic())
                    .collect::<String>()
                    .to_lowercase();
                if !matches!(
                    word.as_str(),
                    "lat" | "latitude" | "lon" | "lng" | "long" | "longitude" | "deg" | "degrees" | "and"
                ) {
                    return None;
                }
                i += word.chars().count();
                while c.get(i).is_some_and(|c| matches!(c, ':' | '=' | '.')) {
                    i += 1;
                }
                continue;
            }
        }
        i += 1;
    }
    let numbers: Vec<(f64, usize)> = l
        .iter()
        .filter_map(|p| {
            if let Part::Number(v, d) = p {
                Some((*v, *d))
            } else {
                None
            }
        })
        .collect();
    let sides: Vec<char> = l
        .iter()
        .filter_map(|p| if let Part::Side(s) = p { Some(*s) } else { None })
        .collect();
    let each = match numbers.len() {
        2 | 4 | 6 => numbers.len() / 2,
        _ => return None,
    };
    let signs = l.contains(&Part::Sign);
    if sides.len() != 2 && !sides.is_empty() {
        return None;
    }
    if sides.is_empty() {
        // Two whole numbers are a house and a street, not a point on earth.
        let gap = l.contains(&Part::Gap);
        let exact = numbers.iter().all(|n| n.1 >= if gap { 1 } else { 3 });
        if each == 1 && !exact && !signs || each > 1 && !signs {
            return None;
        }
    }
    let value = |p: &[(f64, usize)]| {
        let minus = p[0].0 < 0.0 || p[0].0 == 0.0 && p[0].0.is_sign_negative();
        let bad = p[1..].iter().any(|v| !(0.0..60.0).contains(&v.0));
        let v = p.iter().rev().fold(0.0, |s, v| s / 60.0 + v.0.abs());
        (!bad).then_some(if minus { -v } else { v })
    };
    let (mut a, mut b) = (value(&numbers[..each])?, value(&numbers[each..])?);
    let mut turned = false;
    if let [s, t] = sides[..] {
        let is_lat = |c| matches!(c, 'N' | 'S');
        if is_lat(s) == is_lat(t) {
            return None;
        }
        if matches!(s, 'S' | 'W') {
            a = -a.abs();
        }
        if matches!(t, 'S' | 'W') {
            b = -b.abs();
        }
        turned = !is_lat(s);
    } else if a.abs() > 90.0 && b.abs() <= 90.0 {
        turned = true;
    }
    let (la, lo) = if turned { (b, a) } else { (a, b) };
    (la.abs() <= 90.0 && lo.abs() <= 180.0).then_some((lo, la))
}

const PLUS: &[u8; 20] = b"23456789CFGHJMPQRVWX";

/// Ten digits and one more would be 14 by 14 m and 3 by 3 m. Ten are what people share.
fn plus(at: Point) -> String {
    // In steps of 1/8000 degree, counted in whole numbers so that nothing is lost.
    let whole = |v: f64| (v * 8000.0 + 1e-6).floor() as i64;
    let mut la = whole(at.1 + 90.0).clamp(0, 180 * 8000 - 1);
    let mut lo = whole(at.0 + 180.0).rem_euclid(360 * 8000);
    let mut o = [0u8; 10];
    for i in (0..5).rev() {
        o[i * 2] = PLUS[(la % 20) as usize];
        o[i * 2 + 1] = PLUS[(lo % 20) as usize];
        la /= 20;
        lo /= 20;
    }
    let s = String::from_utf8_lossy(&o);
    format!("{}+{}", &s[..8], &s[8..])
}

fn read_plus(t: &str, near: Point) -> Option<Point> {
    // After the code there may be the name of a town, which `near` stands for.
    let code = t.split([' ', ',']).find(|w| w.contains('+'))?.to_ascii_uppercase();
    let (a, b) = code.split_once('+')?;
    if a.len() > 8 || a.len() % 2 != 0 || a.is_empty() || b.len() == 1 || b.len() > 7 {
        return None;
    }
    let padded = a.trim_end_matches('0');
    let digits: Vec<i64> = padded
        .bytes()
        .chain(b.bytes())
        .map(|c| PLUS.iter().position(|p| *p == c).map(|i| i as i64))
        .collect::<Option<_>>()?;
    if padded.len() < a.len() && (!b.is_empty() || a.len() != 8) || digits.len() < 2 {
        return None;
    }
    let short = 8 - a.len();
    let full = if short == 0 {
        digits
    } else {
        // The first digits come from a point near by.
        let p = plus(near).replace('+', "");
        let mut d: Vec<i64> = p
            .bytes()
            .take(short)
            .filter_map(|c| PLUS.iter().position(|p| *p == c))
            .map(|i| i as i64)
            .collect();
        d.extend(digits);
        d
    };
    let (mut la, mut lo, mut s) = (-90.0, -180.0, 20.0);
    let (mut h, mut w) = (20.0, 20.0);
    for (i, d) in full.iter().enumerate() {
        if i < 10 {
            if i % 2 == 0 {
                la += *d as f64 * s;
                h = s;
            } else {
                lo += *d as f64 * s;
                w = s;
                s /= 20.0;
            }
        } else {
            // Beyond ten digits the square is cut into 4 by 5.
            h /= 5.0;
            w /= 4.0;
            la += (d / 4) as f64 * h;
            lo += (d % 4) as f64 * w;
        }
    }
    let mut p = (lo + w / 2.0, la + h / 2.0);
    if short > 0 {
        // The same digits come again every so many degrees. Take the nearest.
        let step = [20.0, 1.0, 0.05, 0.0025][short / 2 - 1];
        p.1 += ((near.1 - p.1) / step).round() * step;
        p.0 += ((near.0 - p.0) / step).round() * step;
    }
    Some((lon(p.0), p.1))
}

const HASH: &[u8; 32] = b"0123456789bcdefghjkmnpqrstuvwxyz";

pub fn geohash(at: Point, letters: usize) -> String {
    let (mut y, mut x) = ((-90.0, 90.0), (-180.0, 180.0));
    let mut o = String::new();
    let (mut v, mut n) = (0usize, 0);
    while o.len() < letters {
        let (r, p) = if n % 2 == 0 { (&mut x, at.0) } else { (&mut y, at.1) };
        let m: f64 = (r.0 + r.1) / 2.0;
        v = v << 1 | (p >= m) as usize;
        if p >= m {
            r.0 = m
        } else {
            r.1 = m
        }
        n += 1;
        if n % 5 == 0 {
            o.push(HASH[v] as char);
            v = 0;
        }
    }
    o
}

/// Only what looks like nothing else: at least seven letters and digits, both of them. "saravana" is a name.
fn read_geohash(t: &str) -> Option<Point> {
    let t = t.to_ascii_lowercase();
    if !(7..=12).contains(&t.len()) || !t.bytes().any(|b| b.is_ascii_digit()) || t.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    decode_geohash(&t)
}

pub(crate) fn decode_geohash(t: &str) -> Option<Point> {
    let (mut y, mut x, mut n) = ((-90.0f64, 90.0f64), (-180.0f64, 180.0f64), 0);
    for c in t.bytes() {
        let v = HASH.iter().position(|h| *h == c)?;
        for b in (0..5).rev() {
            let r = if n % 2 == 0 { &mut x } else { &mut y };
            let m = (r.0 + r.1) / 2.0;
            if v >> b & 1 == 1 {
                r.0 = m
            } else {
                r.1 = m
            }
            n += 1;
        }
    }
    (n > 0).then_some(((x.0 + x.1) / 2.0, (y.0 + y.1) / 2.0))
}

/// The grid of India Post: 4 by 4 squares, ten times, over a box of 36 degrees.
const PIN: [&[u8; 4]; 4] = [b"FC98", b"J327", b"K456", b"LMPT"];
const PIN_BOX: (f64, f64, f64) = (63.5, 2.5, 36.0);

pub fn digipin(at: Point) -> Option<String> {
    let (x0, y0, size) = PIN_BOX;
    let (x, y) = ((at.0 - x0) / size, (at.1 - y0) / size);
    if !(0.0..=1.0).contains(&x) || !(0.0..=1.0).contains(&y) {
        return None;
    }
    let n = 1u64 << 20;
    let cell = |v: f64| ((v * n as f64).floor() as u64).min(n - 1);
    let (cx, cy) = (cell(x), cell(y));
    let mut o = String::new();
    for i in 0..10 {
        let s = 18 - 2 * i;
        let (c, r) = ((cx >> s & 3) as usize, 3 - (cy >> s & 3) as usize);
        o.push(PIN[r][c] as char);
        if i == 2 || i == 5 {
            o.push('-');
        }
    }
    Some(o)
}

fn read_digipin(t: &str) -> Option<Point> {
    let code: String = t
        .chars()
        .filter(|c| !matches!(c, '-' | ' '))
        .collect::<String>()
        .to_ascii_uppercase();
    let parted = t.contains('-');
    // Without the signs between, only when it has digits and letters.
    let mixed = code.bytes().any(|b| b.is_ascii_digit()) && code.bytes().any(|b| b.is_ascii_alphabetic());
    if code.len() != 10 || !(parted || mixed) {
        return None;
    }
    let (mut cx, mut cy) = (0u64, 0u64);
    for c in code.bytes() {
        let (r, k) = PIN
            .iter()
            .enumerate()
            .find_map(|(r, row)| Some((r, row.iter().position(|x| *x == c)?)))?;
        cx = cx << 2 | k as u64;
        cy = cy << 2 | (3 - r) as u64;
    }
    let (x0, y0, size) = PIN_BOX;
    let n = (1u64 << 20) as f64;
    Some((x0 + (cx as f64 + 0.5) / n * size, y0 + (cy as f64 + 0.5) / n * size))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::metres;
    use crate::testing::Dice;

    const GATE: Point = (77.2295, 28.6129);

    #[test]
    fn known_codes_of_india_gate() {
        assert_eq!(write(GATE, Form::Degrees), "28.61290, 77.22950");
        assert_eq!(write(GATE, Form::Seconds), "28° 36′ 46.4″ N, 77° 13′ 46.2″ E");
        assert_eq!(write(GATE, Form::Minutes), "28° 36.774′ N, 77° 13.770′ E");
        assert_eq!(write((-73.9857, 40.7484), Form::Plus), "87G8P2X7+9P");
        assert_eq!(write((10.407_44, 57.649_11), Form::Geohash), "u4pruydqq");
        // Known UTM and MGRS of the Eiffel Tower and the Statue of Liberty.
        assert_eq!(write((2.2945, 48.8582), Form::Utm), "31U 448252 5411933");
        // From the documents of the Python library `utm`.
        assert_eq!(write((7.5, 51.2), Form::Utm), "32U 395201 5673135");
        assert!(write((2.2945, 48.8582), Form::Mgrs).starts_with("31U DQ 4825"));
        assert!(write((-74.0445, 40.6892), Form::Mgrs).starts_with("18T WL 807"));
    }

    #[test]
    fn the_digipin_of_dak_bhawan() {
        // India Post's own example: 28.622788, 77.213033.
        assert_eq!(write((77.213033, 28.622788), Form::Digipin), "39J-49L-L8T4");
        let p = read("39J-49L-L8T4", GATE).unwrap();
        assert!(metres(p, (77.213033, 28.622788)) < 4.0, "{p:?}");
        assert_eq!(read("39j49ll8t4", GATE), Some(p));
        assert_eq!(write((2.0, 48.0), Form::Digipin), "");
    }

    #[test]
    fn every_code_there_and_back_at_a_thousand_places() {
        let mut r = Dice(1);
        for i in 0..1000 {
            let p = if i % 2 == 0 {
                (r.between(64.0, 99.0), r.between(3.0, 38.0))
            } else {
                (r.between(-180.0, 180.0), r.between(-79.9, 83.9))
            };
            for (f, off) in [
                (Form::Degrees, 1.0),
                (Form::Seconds, 2.5),
                (Form::Minutes, 1.6),
                (Form::Utm, 1.0),
                (Form::Mgrs, 1.5),
                (Form::Plus, 11.0),
                (Form::Geohash, 4.0),
                (Form::Digipin, 3.0),
            ] {
                let t = write(p, f);
                if t.is_empty() {
                    assert!(f == Form::Digipin && !(63.5..=99.5).contains(&p.0) || !(2.5..=38.5).contains(&p.1));
                    continue;
                }
                if f == Form::Geohash && !t.bytes().any(|b| b.is_ascii_digit()) {
                    // One in fifty has no digit. It could be a name, so it needs the word in front.
                    assert!(read(&t, (0.0, 0.0)).is_none());
                    assert!(metres(decode_geohash(&t).unwrap(), p) < off);
                    continue;
                }
                let q = read(&t, (0.0, 0.0)).unwrap_or_else(|| panic!("{t}"));
                assert!(metres(p, q) < off, "{f:?} {t} {p:?} {q:?} {}", metres(p, q));
            }
        }
    }

    #[test]
    fn degrees_as_people_write_them() {
        for t in [
            "28.6129, 77.2295",
            "28.6129 77.2295",
            "28.6129,77.2295",
            "(28.6129, 77.2295)",
            "77.2295E 28.6129N",
            "N28.6129 E77.2295",
            "28.6129° N, 77.2295° E",
            "28°36'46.4\"N 77°13'46.2\"E",
            "28° 36′ 46.4″ N, 77° 13′ 46.2″ E",
            "28 36 46.4 N, 77 13 46.2 E",
            "28°36.774'N 77°13.770'E",
            "lat: 28.6129, lng: 77.2295",
            "28,6129; 77,2295",
            "28.6129 north 77.2295 east",
            "GPS: 28.6129/77.2295",
        ] {
            let p = read(t, (0.0, 0.0)).unwrap_or_else(|| panic!("{t}"));
            assert!(metres(p, GATE) < 3.0, "{t} {p:?}");
        }
        let sydney = (151.2153, -33.8568);
        for t in [
            "-33.8568, 151.2153",
            "33.8568 S, 151.2153 E",
            "33°51'24.5\"S 151°12'55.1\"E",
            "−33.8568, 151.2153",
            "151.2153, -33.8568",
        ] {
            assert!(metres(read(t, (0.0, 0.0)).unwrap(), sydney) < 5.0, "{t}");
        }
        assert_eq!(read("0°30'0\"S 0°30'0\"W", (0.0, 0.0)), Some((-0.5, -0.5)));
    }

    #[test]
    fn a_short_plus_code_is_near() {
        let full = write(GATE, Form::Plus);
        for cut in [2, 4, 6] {
            let p = read(&full[cut..], (77.21, 28.63)).unwrap();
            assert!(metres(p, GATE) < 11.0, "{}", &full[cut..]);
        }
        assert!(
            metres(
                read(&format!("{} New Delhi, India", &full[4..]), (77.2, 28.6)).unwrap(),
                GATE
            ) < 11.0
        );
        // Across the edge of a square.
        let mut r = Dice(3);
        for _ in 0..500 {
            let p = (r.between(-179.0, 179.0), r.between(-70.0, 70.0));
            let near = crate::go(p, r.between(0.0, 360.0), r.between(0.0, 15_000.0));
            assert!(metres(read(&write(p, Form::Plus)[4..], near).unwrap(), p) < 12.0);
        }
    }

    #[test]
    fn other_words_are_no_code() {
        for t in [
            "",
            "park",
            "12 34",
            "24/7",
            "sector 12",
            "28 77",
            "starbucks",
            "saravana",
            "1600 amphitheatre",
            "B-12, 45",
            "c++",
            "a+b",
            "110001",
            "9876543210",
            "28.6",
            "95.5, 200.1",
            "new york",
            "hotel 42",
            "gate no 2",
            "2+2",
            "restaurant",
            "11 e 24 s x",
        ] {
            assert_eq!(read(t, GATE), None, "{t}");
        }
    }

    #[test]
    fn nonsense_never_crashes() {
        let mut r = Dice(5);
        let signs: Vec<char> = "0123456789.,-+°'\" NSEWabcXF43R;:/नेπ".chars().collect();
        for _ in 0..50_000 {
            let t: String = (0..r.below(24))
                .map(|_| signs[r.below(signs.len() as u64) as usize])
                .collect();
            if let Some(p) = read(&t, (180.0, 89.0)) {
                assert!(p.0.abs() <= 180.0 && p.1.abs() <= 90.0, "{t}");
            }
        }
        for f in Form::ALL {
            for p in [(180.0, 90.0), (-180.0, -90.0), (0.0, 0.0), (99.5, 38.5), (540.0, 95.0)] {
                write(p, f);
            }
        }
    }
}
