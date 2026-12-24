//! The moon: where it stands, how much of it is lit, and when it is full.
use crate::sky::{crossings, even_days, from_ecliptic, lifted, seen, sun_way, Angles};
use crate::Point;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    New,
    /// Growing, less than half.
    Young,
    FirstHalf,
    Growing,
    Full,
    Shrinking,
    LastHalf,
    Old,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Moon {
    pub angles: Angles,
    /// 0 to 1.
    pub lit: f64,
    /// 0 new, 0.25 first half, 0.5 full, 0.75 last half.
    pub age: f64,
    pub phase: Phase,
    pub km: f64,
    /// How the lit side is turned for this person, degrees from straight up over the right.
    pub lit_side: f64,
}

/// Longitude, latitude (degrees) and distance (km) of the moon from the middle of the earth.
pub(crate) fn way(t: f64) -> (f64, f64, f64) {
    let l = 218.316_447_7 + 481_267.881_234_21 * t - 0.001_578_6 * t * t;
    let d = 297.850_192_1 + 445_267.111_403_4 * t - 0.001_881_9 * t * t;
    let m = 357.529_109_2 + 35_999.050_290_9 * t;
    let n = 134.963_396_4 + 477_198.867_505_5 * t + 0.008_741_4 * t * t;
    let f = 93.272_095 + 483_202.017_523_3 * t - 0.003_653_9 * t * t;
    let e = 1.0 - 0.002_516 * t;
    // Times of d, m, n, f, then a millionth of a degree for the longitude and a thousandth of a km for the distance.
    #[rustfmt::skip]
    const LON: [[f64; 6]; 34] = [
        [0., 0., 1., 0., 6288774., -20905355.], [2., 0., -1., 0., 1274027., -3699111.],
        [2., 0., 0., 0., 658314., -2955968.], [0., 0., 2., 0., 213618., -569925.],
        [0., 1., 0., 0., -185116., 48888.], [0., 0., 0., 2., -114332., -3149.],
        [2., 0., -2., 0., 58793., 246158.], [2., -1., -1., 0., 57066., -152138.],
        [2., 0., 1., 0., 53322., -170733.], [2., -1., 0., 0., 45758., -204586.],
        [0., 1., -1., 0., -40923., -129620.], [1., 0., 0., 0., -34720., 108743.],
        [0., 1., 1., 0., -30383., 104755.], [2., 0., 0., -2., 15327., 10321.],
        [0., 0., 1., 2., -12528., 0.], [0., 0., 1., -2., 10980., 79661.],
        [4., 0., -1., 0., 10675., -34782.], [0., 0., 3., 0., 10034., -23210.],
        [4., 0., -2., 0., 8548., -21636.], [2., 1., -1., 0., -7888., 24208.],
        [2., 1., 0., 0., -6766., 30824.], [1., 0., -1., 0., -5163., -8379.],
        [1., 1., 0., 0., 4987., -16675.], [2., -1., 1., 0., 4036., -12831.],
        [2., 0., 2., 0., 3994., -10445.], [4., 0., 0., 0., 3861., -11650.],
        [2., 0., -3., 0., 3665., 14403.], [0., 1., -2., 0., -2689., -7003.],
        [2., 0., -1., 2., -2602., 0.], [2., -1., -2., 0., 2390., 10056.],
        [1., 0., 1., 0., -2348., 6322.], [2., -2., 0., 0., 2236., -9884.],
        [0., 1., 2., 0., -2120., 5751.], [0., 2., 0., 0., -2069., 0.],
    ];
    #[rustfmt::skip]
    const LAT: [[f64; 5]; 20] = [
        [0., 0., 0., 1., 5128122.], [0., 0., 1., 1., 280602.], [0., 0., 1., -1., 277693.], [2., 0., 0., -1., 173237.],
        [2., 0., -1., 1., 55413.], [2., 0., -1., -1., 46271.], [2., 0., 0., 1., 32573.], [0., 0., 2., 1., 17198.],
        [2., 0., 1., -1., 9266.], [0., 0., 2., -1., 8822.], [2., -1., 0., -1., 8216.], [2., 0., -2., -1., 4324.],
        [2., 0., 1., 1., 4200.], [2., 1., 0., -1., -3359.], [2., -1., -1., 1., 2463.], [2., -1., 0., 1., 2211.],
        [2., -1., -1., -1., 2065.], [0., 1., -1., -1., -1870.], [4., 0., -1., -1., 1828.], [0., 1., 0., 1., -1794.],
    ];
    let angle = |a: &[f64]| (a[0] * d + a[1] * m + a[2] * n + a[3] * f).to_radians();
    let less = |a: &[f64]| e.powi(a[1].abs() as i32);
    let (mut lon, mut km) = (0.0, 0.0);
    for a in &LON {
        lon += a[4] * less(a) * angle(a).sin();
        km += a[5] * less(a) * angle(a).cos();
    }
    lon += 3958.0 * (119.75 + 131.849 * t).to_radians().sin() + 1962.0 * (l - f).to_radians().sin();
    let mut lat: f64 = LAT.iter().map(|a| a[4] * less(a) * angle(a).sin()).sum();
    lat += -2235.0 * l.to_radians().sin() + 382.0 * (313.45 + 481_266.484 * t).to_radians().sin();
    let o = (125.04 - 1934.136 * t).to_radians();
    (l + lon / 1e6 - 0.004_78 * o.sin(), lat / 1e6, 385_000.56 + km / 1000.0)
}

/// The middle of the moon for somebody on the ground, without the air, and its distance.
fn stands(at: Point, when: f64) -> (Angles, f64) {
    let t = even_days(when) / 36_525.0;
    let (lon, lat, km) = way(t);
    let mut a = seen(from_ecliptic(lon, lat, t), at, when);
    // From the ground it stands lower than from the middle of the earth, up to one degree.
    let h = a.height.to_radians();
    a.height = (h.sin() - 6378.14 / km).atan2(h.cos()).to_degrees();
    (a, km)
}

/// Degrees that the moon is ahead of the sun: 0 new, 180 full.
pub(crate) fn ahead(when: f64) -> f64 {
    let t = even_days(when) / 36_525.0;
    (way(t).0 - sun_way(t).0).rem_euclid(360.0)
}

pub fn moon(at: Point, when: i64) -> Moon {
    let w = when as f64;
    let t = even_days(w) / 36_525.0;
    let (mut angles, km) = stands(at, w);
    angles.height += lifted(angles.height);
    let ((lon, lat, _), (s, r)) = (way(t), sun_way(t));
    // The angle between sun and moon, then the one at the moon between sun and earth.
    let apart = (lat.to_radians().cos() * (lon - s).to_radians().cos())
        .clamp(-1.0, 1.0)
        .acos();
    let au = r * 149_597_870.7;
    let i = (au * apart.sin()).atan2(km - au * apart.cos());
    let age = ahead(w) / 360.0;
    let sun = crate::sky::sun_true(at, w);
    let (a, b) = (angles, sun);
    let dz = (b.azimuth - a.azimuth).to_radians();
    let (h, g) = (a.height.to_radians(), b.height.to_radians());
    let side = (g.cos() * dz.sin()).atan2(g.sin() * h.cos() - g.cos() * h.sin() * dz.cos());
    Moon {
        angles,
        lit: (1.0 + i.cos()) / 2.0,
        age,
        phase: match (age * 360.0) as u32 {
            0..=6 | 353.. => Phase::New,
            7..=83 => Phase::Young,
            84..=96 => Phase::FirstHalf,
            97..=172 => Phase::Growing,
            173..=187 => Phase::Full,
            188..=263 => Phase::Shrinking,
            264..=276 => Phase::LastHalf,
            _ => Phase::Old,
        },
        km,
        lit_side: side.to_degrees().rem_euclid(360.0),
    }
}

/// When the moon rises and sets on one day of the clock. On some days it does only one of them.
pub fn moon_day(at: Point, date: i64) -> (Option<i64>, Option<i64>) {
    let from = crate::zones::midnight(at, date) as f64;
    let to = crate::zones::midnight(at, date + 1) as f64;
    // Its upper edge, lifted by the air.
    let l = crossings(from, to, &|t| {
        let (a, km) = stands(at, t);
        a.height + 0.5667 + (1737.4 / km).asin().to_degrees()
    });
    let find = |up: bool| l.iter().find(|c| c.1 == up).map(|c| c.0.round() as i64);
    (find(true), find(false))
}

/// The next moment when the moon is `quarter` quarters old: 0 new, 1 first half, 2 full, 3 last half.
pub fn next_phase(when: i64, quarter: u8) -> i64 {
    let want = (quarter % 4) as f64 * 90.0;
    let mut t = when as f64;
    // Days until then at the mean speed, then closer.
    let first = (want - ahead(t)).rem_euclid(360.0) / 360.0 * 29.530_588 * 86_400.0;
    t += first;
    for _ in 0..12 {
        let off = (ahead(t) - want + 540.0).rem_euclid(360.0) - 180.0;
        t -= off / 360.0 * 29.530_588 * 86_400.0;
        if off.abs() < 1e-6 {
            break;
        }
    }
    if t <= when as f64 {
        return next_phase(when + 3 * 86_400, quarter);
    }
    t.round() as i64
}
