//! The small types that every part shares.
use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

/// (longitude, latitude) in degrees.
pub type Point = (f64, f64);

/// The mean radius of the earth in metres.
pub const EARTH: f64 = 6_371_008.8;

/// What went wrong. The code is stable, the text is for the log and never for the screen.
#[derive(Debug, Clone, PartialEq)]
pub enum Error {
    /// The file is missing or cannot be read.
    File(String),
    /// The file is damaged or of a kind that is not known.
    Broken(String),
    /// There is nothing to work with here, such as no streets near a point.
    Nothing(String),
    /// The disk has no room left.
    Full,
    /// A newer request came.
    Stopped,
}

impl Error {
    pub fn code(&self) -> &'static str {
        match self {
            Error::File(_) => "file",
            Error::Broken(_) => "broken",
            Error::Nothing(_) => "nothing",
            Error::Full => "full",
            Error::Stopped => "stopped",
        }
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::File(t) | Error::Broken(t) | Error::Nothing(t) => write!(f, "{}: {t}", self.code()),
            Error::Full | Error::Stopped => write!(f, "{}", self.code()),
        }
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        match e.kind() {
            std::io::ErrorKind::InvalidData | std::io::ErrorKind::UnexpectedEof => Error::Broken(e.to_string()),
            std::io::ErrorKind::StorageFull | std::io::ErrorKind::QuotaExceeded => Error::Full,
            _ => Error::File(e.to_string()),
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;

/// A flag that a newer request sets. Long loops look at it every 256 steps.
#[derive(Clone, Debug, Default)]
pub struct Stop(Arc<AtomicBool>);

impl Stop {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn stop(&self) {
        self.0.store(true, Ordering::Relaxed);
    }
    pub fn stopped(&self) -> bool {
        self.0.load(Ordering::Relaxed)
    }
}

/// A box. When it goes over the line of 180 degrees, `west` is more than `east`.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Bounds {
    pub west: f64,
    pub south: f64,
    pub east: f64,
    pub north: f64,
}

impl Bounds {
    pub fn around(at: Point, metres: f64) -> Self {
        let dy = (metres / EARTH).to_degrees();
        let dx = dy / at.1.to_radians().cos().max(0.01);
        Self {
            west: lon(at.0 - dx),
            south: (at.1 - dy).max(-90.0),
            east: lon(at.0 + dx),
            north: (at.1 + dy).min(90.0),
        }
    }
    pub fn of(points: &[Point]) -> Option<Self> {
        let first = points.first()?;
        let mut b = Self {
            west: first.0,
            south: first.1,
            east: first.0,
            north: first.1,
        };
        for p in points {
            b.west = b.west.min(p.0);
            b.east = b.east.max(p.0);
            b.south = b.south.min(p.1);
            b.north = b.north.max(p.1);
        }
        Some(b)
    }
    pub fn has(&self, p: Point) -> bool {
        let x = if self.west <= self.east {
            p.0 >= self.west && p.0 <= self.east
        } else {
            p.0 >= self.west || p.0 <= self.east
        };
        x && p.1 >= self.south && p.1 <= self.north
    }
    pub fn middle(&self) -> Point {
        let e = if self.west <= self.east {
            self.east
        } else {
            self.east + 360.0
        };
        (lon((self.west + e) / 2.0), (self.south + self.north) / 2.0)
    }
}

/// A longitude from -180 to 180.
pub fn lon(x: f64) -> f64 {
    if (-180.0..=180.0).contains(&x) {
        x
    } else {
        (x + 180.0).rem_euclid(360.0) - 180.0
    }
}

/// Metres between two points over the globe.
pub fn metres(a: Point, b: Point) -> f64 {
    let (la, lb) = (a.1.to_radians(), b.1.to_radians());
    let (dy, dx) = ((lb - la) / 2.0, (b.0 - a.0).to_radians() / 2.0);
    let h = dy.sin().powi(2) + la.cos() * lb.cos() * dx.sin().powi(2);
    2.0 * EARTH * h.sqrt().min(1.0).asin()
}

/// The direction from one point to another in degrees, 0 is north, 90 is east.
pub fn bearing(a: Point, b: Point) -> f64 {
    let (la, lb, dx) = (a.1.to_radians(), b.1.to_radians(), (b.0 - a.0).to_radians());
    (dx.sin() * lb.cos())
        .atan2(la.cos() * lb.sin() - la.sin() * lb.cos() * dx.cos())
        .to_degrees()
        .rem_euclid(360.0)
}

/// The point that lies so many metres away in a direction.
pub fn go(from: Point, bearing: f64, metres: f64) -> Point {
    let (d, b) = (metres / EARTH, bearing.to_radians());
    let (la, lo) = (from.1.to_radians(), from.0.to_radians());
    let lb = (la.sin() * d.cos() + la.cos() * d.sin() * b.cos()).asin();
    let l = lo + (b.sin() * d.sin() * la.cos()).atan2(d.cos() - la.sin() * lb.sin());
    (lon(l.to_degrees()), lb.to_degrees())
}

/// The nearest point of a line: (metres to it, the point, the number of the piece, how far along the piece from 0 to 1).
pub fn nearest_on(line: &[Point], p: Point) -> Option<(f64, Point, usize, f64)> {
    let k = p.1.to_radians().cos().max(0.01);
    if line.len() == 1 {
        return Some((metres(line[0], p), line[0], 0, 0.0));
    }
    let mut best: Option<(f64, Point, usize, f64)> = None;
    for (i, w) in line.windows(2).enumerate() {
        let (ax, ay) = ((w[0].0 - p.0) * k, w[0].1 - p.1);
        let (bx, by) = ((w[1].0 - p.0) * k, w[1].1 - p.1);
        let (dx, dy) = (bx - ax, by - ay);
        let l = dx * dx + dy * dy;
        let t = if l > 0.0 {
            (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0)
        } else {
            0.0
        };
        let (x, y) = (ax + dx * t, ay + dy * t);
        let d = x * x + y * y;
        if best.is_none_or(|b| d < b.0) {
            best = Some((
                d,
                (w[0].0 + (w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t),
                i,
                t,
            ));
        }
    }
    best.map(|(d, q, i, t)| (d.sqrt().to_radians() * EARTH, q, i, t))
}

/// How somebody moves.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Serialize, Deserialize)]
pub enum By {
    Car,
    Motorbike,
    /// Metro, bus and train, with the walk to them.
    Transit,
    Bike,
    RoadBike,
    GravelBike,
    MountainBike,
    Walk,
    /// Wheels, prams, suitcases: no steps, low kerbs, gentle climbs.
    Wheels,
}

impl By {
    pub fn is_bike(self) -> bool {
        matches!(self, By::Bike | By::RoadBike | By::GravelBike | By::MountainBike)
    }
    pub fn is_foot(self) -> bool {
        matches!(self, By::Walk | By::Wheels)
    }
}

/// One answer of the location sensor.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Fix {
    pub at: Point,
    /// Unix seconds, with parts of a second.
    pub when: f64,
    /// Metres. How far off it may be.
    pub off: f32,
    /// Metres a second, less than 0 when not known.
    pub speed: f32,
    /// Degrees, less than 0 when not known.
    pub heading: f32,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn distances_and_directions_fit_together() {
        let delhi = (77.2167, 28.6315);
        let agra = (78.0421, 27.1751);
        assert!((metres(delhi, agra) - 181_000.0).abs() < 2_000.0);
        let q = go(delhi, 90.0, 1000.0);
        assert!((metres(delhi, q) - 1000.0).abs() < 0.5);
        assert!((bearing(delhi, q) - 90.0).abs() < 0.1);
    }

    #[test]
    fn a_box_goes_over_the_line_of_180_degrees() {
        let fiji = Bounds::around((179.9, -17.0), 50_000.0);
        assert!(fiji.west > fiji.east);
        assert!(fiji.has((-179.9, -17.0)));
        assert!(!fiji.has((0.0, -17.0)));
        assert!(fiji.middle().0.abs() > 179.8);
    }

    #[test]
    fn the_nearest_point_of_a_line() {
        let l = [(77.0, 28.0), (77.01, 28.0)];
        let (d, q, i, t) = nearest_on(&l, (77.005, 28.001)).unwrap();
        assert!((d - 111.2).abs() < 1.0 && i == 0);
        assert!((q.0 - 77.005).abs() < 1e-6 && (t - 0.5).abs() < 1e-3);
    }
}
