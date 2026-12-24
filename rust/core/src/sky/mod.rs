//! Sun, moon, stars and shade, worked out on the device from a place and a moment.
//!
//! After Jean Meeus, "Astronomical Algorithms", with as many terms as a map needs: the sun is right to 0.01 degrees, the
//! moon to 0.05, planets to 0.2.
pub mod day;
pub mod moon;
pub mod pray;
pub mod shade;
pub mod stars;

pub use day::{day, SunDay};
pub use moon::{moon, moon_day, next_phase, Moon, Phase};
pub use pray::{prayers, qibla, Method, Prayers};
pub use shade::{shade, Building, Buildings};
pub use stars::{tonight, Light};

use crate::Point;

/// Where something stands in the sky, in degrees. The azimuth goes from north over east, the height from the horizon up.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Angles {
    pub azimuth: f64,
    pub height: f64,
}

/// Days since noon of 1 January 2000, in the even time that planets keep. The clock on earth is 69 s behind it by now.
pub(crate) fn even_days(when: f64) -> f64 {
    (when + 69.2 - 946_728_000.0) / 86_400.0
}

/// How far the earth has turned, in degrees at Greenwich.
fn turned(when: f64) -> f64 {
    let d = (when - 946_728_000.0) / 86_400.0;
    let t = d / 36_525.0;
    280.460_618_37 + 360.985_647_366_29 * d + 0.000_387_933 * t * t
}

/// Right ascension and declination in degrees from the longitude and latitude along the way of the sun.
pub(crate) fn from_ecliptic(lon: f64, lat: f64, t: f64) -> (f64, f64) {
    let e = (23.439_291 - 0.013_004_2 * t + 0.002_56 * (125.04 - 1934.136 * t).to_radians().cos()).to_radians();
    let (l, b) = (lon.to_radians(), lat.to_radians());
    let ra = (l.sin() * e.cos() - b.tan() * e.sin()).atan2(l.cos());
    let de = (b.sin() * e.cos() + b.cos() * e.sin() * l.sin()).asin();
    (ra.to_degrees(), de.to_degrees())
}

/// Where a point of the sky stands for somebody on the earth, without the air.
pub(crate) fn seen((ra, de): (f64, f64), at: Point, when: f64) -> Angles {
    let h = (turned(when) + at.0 - ra).to_radians();
    let (la, de) = (at.1.to_radians(), de.to_radians());
    let height = (la.sin() * de.sin() + la.cos() * de.cos() * h.cos())
        .clamp(-1.0, 1.0)
        .asin();
    let azimuth = (-de.cos() * h.sin()).atan2(de.sin() * la.cos() - de.cos() * h.cos() * la.sin());
    Angles {
        azimuth: azimuth.to_degrees().rem_euclid(360.0),
        height: height.to_degrees(),
    }
}

/// So much higher does the air lift what stands at this true height, in degrees.
pub fn lifted(height: f64) -> f64 {
    if height < -1.0 {
        return 0.0;
    }
    1.02 / (height + 10.3 / (height + 5.11)).to_radians().tan() / 60.0
}

/// Longitude of the sun along its way and its distance in units of the earth's.
pub(crate) fn sun_way(t: f64) -> (f64, f64) {
    let m = (357.529_11 + 35_999.050_29 * t - 0.000_153_7 * t * t).to_radians();
    let l = 280.466_46 + 36_000.769_83 * t + 0.000_303_2 * t * t;
    let c = (1.914_602 - 0.004_817 * t) * m.sin()
        + (0.019_993 - 0.000_101 * t) * (2.0 * m).sin()
        + 0.000_289 * (3.0 * m).sin();
    let e = 0.016_708_634 - 0.000_042_037 * t;
    let r = 1.000_001_018 * (1.0 - e * e) / (1.0 + e * (m + c.to_radians()).cos());
    let o = (125.04 - 1934.136 * t).to_radians();
    (l + c - 0.005_69 - 0.004_78 * o.sin(), r)
}

/// The middle of the sun without the air.
pub(crate) fn sun_true(at: Point, when: f64) -> Angles {
    let t = even_days(when) / 36_525.0;
    let mut a = seen(from_ecliptic(sun_way(t).0, 0.0, t), at, when);
    a.height -= 0.002_44 * a.height.to_radians().cos();
    a
}

/// Where the sun is seen, with the air.
pub fn sun(at: Point, when: i64) -> Angles {
    let mut a = sun_true(at, when as f64);
    a.height += lifted(a.height);
    a
}

/// The moments between two others when `f` goes through zero, and whether it goes up.
pub(crate) fn crossings(from: f64, to: f64, f: &dyn Fn(f64) -> f64) -> Vec<(f64, bool)> {
    const STEP: f64 = 900.0;
    let mut out = vec![];
    let zero = |mut a: f64, mut b: f64| {
        let up = f(b) > 0.0;
        for _ in 0..24 {
            let m = (a + b) / 2.0;
            if (f(m) > 0.0) == up {
                b = m;
            } else {
                a = m;
            }
        }
        ((a + b) / 2.0, up)
    };
    let (mut t, mut last, mut before) = (from, f(from), None::<f64>);
    while t < to {
        let next = (t + STEP).min(to);
        let v = f(next);
        if (v > 0.0) != (last > 0.0) {
            out.push(zero(t, next));
        } else if let Some(b) = before.filter(|b| (last - b) * (v - last) < 0.0 && last.abs() < 0.5) {
            // A turning point close to zero: near the poles the sun comes up for some minutes only.
            let _ = b;
            let (mut a, mut e) = (t - STEP, next);
            let sign = if last > 0.0 { 1.0 } else { -1.0 };
            for _ in 0..40 {
                let (p, q) = (a + (e - a) / 3.0, e - (e - a) / 3.0);
                if f(p) * sign < f(q) * sign {
                    e = q;
                } else {
                    a = p;
                }
            }
            let m = (a + e) / 2.0;
            if (f(m) > 0.0) != (last > 0.0) {
                let l = [zero((t - STEP).max(from), m), zero(m, next)];
                if out.last().is_none_or(|o: &(f64, bool)| o.0 < l[0].0) {
                    out.extend(l);
                }
            }
        }
        before = Some(last);
        last = v;
        t = next;
    }
    out
}

#[cfg(test)]
mod tests;
