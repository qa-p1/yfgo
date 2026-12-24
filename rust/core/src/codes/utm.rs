//! UTM and MGRS on the WGS 84 ellipsoid, with Krüger's series: exact to less than a millimetre inside a zone.
use crate::Point;

const A: f64 = 6_378_137.0;
const F: f64 = 1.0 / 298.257_223_563;
const N: f64 = F / (2.0 - F);
const K: f64 = 0.9996;
const BANDS: &[u8; 20] = b"CDEFGHJKLMNPQRSTUVWX";

/// The radius of the meridian circle.
fn radius() -> f64 {
    A / (1.0 + N) * (1.0 + N * N / 4.0 + N.powi(4) / 64.0)
}

/// The zone of a point, with the exceptions of Norway and Svalbard.
fn zone(p: Point) -> i32 {
    let (x, y) = p;
    if (56.0..64.0).contains(&y) && (3.0..12.0).contains(&x) {
        return 32;
    }
    if (72.0..=84.0).contains(&y) && (0.0..42.0).contains(&x) {
        return match x {
            x if x < 9.0 => 31,
            x if x < 21.0 => 33,
            x if x < 33.0 => 35,
            _ => 37,
        };
    }
    (((x + 180.0) / 6.0).floor() as i32 + 1).clamp(1, 60)
}

fn band(y: f64) -> Option<char> {
    (-80.0..=84.0)
        .contains(&y)
        .then(|| BANDS[(((y + 80.0) / 8.0) as usize).min(19)] as char)
}

/// East and north in metres.
fn forward(p: Point, zone: i32) -> (f64, f64) {
    let (la, dl) = (p.1.to_radians(), (p.0 - (zone * 6 - 183) as f64).to_radians());
    let s = 2.0 * N.sqrt() / (1.0 + N);
    let t = (la.sin().atanh() - s * (s * la.sin()).atanh()).sinh();
    let (xi, eta) = (t.atan2(dl.cos()), (dl.sin() / t.hypot(dl.cos())).asinh());
    let a = [
        N / 2.0 - 2.0 / 3.0 * N * N + 5.0 / 16.0 * N.powi(3),
        13.0 / 48.0 * N * N - 3.0 / 5.0 * N.powi(3),
        61.0 / 240.0 * N.powi(3),
    ];
    let (mut e, mut n) = (eta, xi);
    for (j, a) in a.iter().enumerate() {
        let j = 2.0 * (j + 1) as f64;
        e += a * (j * xi).cos() * (j * eta).sinh();
        n += a * (j * xi).sin() * (j * eta).cosh();
    }
    (
        500_000.0 + K * radius() * e,
        K * radius() * n + if p.1 < 0.0 { 1e7 } else { 0.0 },
    )
}

fn back(zone: i32, south: bool, e: f64, n: f64) -> Point {
    let xi = (n - if south { 1e7 } else { 0.0 }) / (K * radius());
    let eta = (e - 500_000.0) / (K * radius());
    let b = [
        N / 2.0 - 2.0 / 3.0 * N * N + 37.0 / 96.0 * N.powi(3),
        N * N / 48.0 + N.powi(3) / 15.0,
        17.0 / 480.0 * N.powi(3),
    ];
    let (mut x, mut y) = (xi, eta);
    for (j, b) in b.iter().enumerate() {
        let j = 2.0 * (j + 1) as f64;
        x -= b * (j * xi).sin() * (j * eta).cosh();
        y -= b * (j * xi).cos() * (j * eta).sinh();
    }
    let chi = (x.sin() / y.cosh()).asin();
    let d = [
        2.0 * N - 2.0 / 3.0 * N * N - 2.0 * N.powi(3),
        7.0 / 3.0 * N * N - 8.0 / 5.0 * N.powi(3),
        56.0 / 15.0 * N.powi(3),
    ];
    let la = d
        .iter()
        .enumerate()
        .fold(chi, |s, (j, d)| s + d * (2.0 * (j + 1) as f64 * chi).sin());
    let lo = y.sinh().atan2(x.cos()).to_degrees() + (zone * 6 - 183) as f64;
    (crate::lon(lo), la.to_degrees())
}

pub fn write(p: Point) -> Option<String> {
    let (b, z) = (band(p.1)?, zone(p));
    let (e, n) = forward(p, z);
    Some(format!("{z}{b} {:.0} {:.0}", e, n))
}

/// The letter of the column of 100 km, and of the row.
fn square(z: i32, e: f64, n: f64) -> (char, char) {
    const COLUMNS: [&[u8; 8]; 3] = [b"STUVWXYZ", b"ABCDEFGH", b"JKLMNPQR"];
    const ROWS: &[u8; 20] = b"ABCDEFGHJKLMNPQRSTUV";
    let c = COLUMNS[(z % 3) as usize][((e / 100_000.0) as usize).clamp(1, 8) - 1];
    let r = ((n / 100_000.0) as usize + if z % 2 == 0 { 5 } else { 0 }) % 20;
    (c as char, ROWS[r] as char)
}

pub fn write_mgrs(p: Point) -> Option<String> {
    let (b, z) = (band(p.1)?, zone(p));
    let (e, n) = forward(p, z);
    // MGRS cuts and does not round.
    let (e, n) = (e.floor(), n.floor());
    let (c, r) = square(z, e, n);
    Some(format!("{z}{b} {c}{r} {:05.0} {:05.0}", e % 100_000.0, n % 100_000.0))
}

/// "43R" at the start: the zone, the band, and the rest.
fn grid(t: &str) -> Option<(i32, char, &str)> {
    let digits = t.bytes().take_while(|b| b.is_ascii_digit()).count();
    if !(1..=2).contains(&digits) {
        return None;
    }
    let z: i32 = t[..digits].parse().ok()?;
    let rest = t[digits..].trim_start();
    let b = rest.chars().next()?.to_ascii_uppercase();
    (BANDS.contains(&(b as u32).try_into().ok()?) && (1..=60).contains(&z)).then(|| (z, b, &rest[1..]))
}

pub fn read(t: &str) -> Option<Point> {
    let (z, b, rest) = grid(t)?;
    let clean = rest.replace("mE", " ").replace("mN", " ").replace(['E', 'N', ','], " ");
    let mut n = clean.split_whitespace().map(|v| v.trim_end_matches('m').parse::<f64>());
    let (e, n) = match (n.next()?, n.next()?, n.next()) {
        (Ok(e), Ok(n), None) => (e, n),
        _ => return None,
    };
    if !(100_000.0..=900_000.0).contains(&e) || !(0.0..=1e7).contains(&n) {
        return None;
    }
    Some(back(z, b < 'N', e, n))
}

pub fn read_mgrs(t: &str) -> Option<Point> {
    let (z, b, rest) = grid(t)?;
    let rest: String = rest
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect::<String>()
        .to_ascii_uppercase();
    if !rest.is_ascii() || rest.len() < 4 {
        return None;
    }
    let (letters, digits) = rest.split_at(2);
    let half = digits.len() / 2;
    if digits.len() % 2 != 0
        || half > 5
        || !digits.bytes().all(|b| b.is_ascii_digit())
        || !letters.bytes().all(|b| b.is_ascii_alphabetic())
    {
        return None;
    }
    let step = 10f64.powi(5 - half as i32);
    let part = |s: &str| s.parse::<f64>().ok().map(|v| (v + 0.5) * step);
    let (e, n) = (part(&digits[..half])?, part(&digits[half..])?);
    let c = (1..=8).find(|c| square(z, *c as f64 * 100_000.0, 0.0).0 == letters.chars().next().unwrap_or(' '))?;
    let r = (0..20).find(|r| square(z, 100_000.0, *r as f64 * 100_000.0).1 == letters.chars().nth(1).unwrap_or(' '))?;
    let e = c as f64 * 100_000.0 + e;
    // Rows come again every 2000 km: take the one that is in the band.
    let south = b < 'N';
    let from = BANDS.iter().position(|x| *x as char == b)? as f64 * 8.0 - 80.0;
    (0..5)
        .map(|k| back(z, south, e, r as f64 * 100_000.0 + n + k as f64 * 2e6))
        .find(|p| (from - 0.5..=from + if b == 'X' { 12.5 } else { 8.5 }).contains(&p.1))
}
