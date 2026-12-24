//! The sun over one day: when it rises and sets, and the good light.
use crate::sky::{crossings, sun_true};
use crate::Point;

/// A morning or evening time from and to. Empty where it does not come that day.
pub type Span = Option<(i64, i64)>;

/// One day of the clock at a place. All moments in Unix seconds, and `None` for what does not happen that day.
#[derive(Clone, Debug, PartialEq)]
pub struct SunDay {
    pub rise: Option<i64>,
    pub set: Option<i64>,
    /// Azimuth in degrees where it rises and sets: the line on the map.
    pub rise_at: Option<f64>,
    pub set_at: Option<f64>,
    /// When it stands highest, and how high.
    pub noon: i64,
    pub highest: f64,
    /// First and last light: the sun 6, 12 and 18 degrees below the horizon.
    pub civil: (Option<i64>, Option<i64>),
    pub nautical: (Option<i64>, Option<i64>),
    pub astronomical: (Option<i64>, Option<i64>),
    /// Warm light, from 4 degrees below to 6 above the horizon.
    pub golden_morning: Span,
    pub golden_evening: Span,
    /// Blue light, from 6 to 4 degrees below.
    pub blue_morning: Span,
    pub blue_evening: Span,
    /// Seconds of daylight.
    pub light: i64,
    /// The sun is up, or down, all day.
    pub always_up: bool,
    pub always_down: bool,
}

/// The upper edge of the sun touches the horizon when its middle is so far below: the air and half its size.
pub const EDGE: f64 = -0.8333;

/// `date` is the day by the clock of the place, in days since 1 January 1970.
pub fn day(at: Point, date: i64) -> SunDay {
    let start = crate::zones::midnight(at, date) as f64;
    let end = crate::zones::midnight(at, date + 1) as f64;
    let f = |t: f64| sun_true(at, t).height;
    // Highest: by thirds around the best of every quarter of an hour.
    let n = ((end - start) / 900.0) as usize;
    let best = (0..=n)
        .map(|i| start + i as f64 * 900.0)
        .max_by(|a, b| f(*a).total_cmp(&f(*b)))
        .unwrap_or(start);
    let (mut a, mut b) = (best - 900.0, best + 900.0);
    for _ in 0..40 {
        let (p, q) = (a + (b - a) / 3.0, b - (b - a) / 3.0);
        if f(p) > f(q) {
            b = q;
        } else {
            a = p;
        }
    }
    let noon = (a + b) / 2.0;
    // The light of one day lies around its noon, also when it goes over midnight.
    let (from, to) = (noon - 43_200.0, noon + 43_200.0);
    let at_height = |h: f64| -> (Option<f64>, Option<f64>) {
        let l = crossings(from, to, &|t| f(t) - h);
        let up = l.iter().rev().find(|c| c.1 && c.0 <= noon).map(|c| c.0);
        let down = l.iter().find(|c| !c.1 && c.0 >= noon).map(|c| c.0);
        (up, down)
    };
    let whole = |s: (Option<f64>, Option<f64>)| (s.0.map(|t| t.round() as i64), s.1.map(|t| t.round() as i64));
    let (rise, set) = at_height(EDGE);
    let (low, high, blue) = (at_height(-4.0), at_height(6.0), at_height(-6.0));
    // When the sun does not get to 6 degrees, its light is golden from morning to evening.
    let middle = (noon, noon);
    let pair = |a: Option<f64>, b: Option<f64>| Some((a?.round() as i64, b?.round() as i64));
    let highest = f(noon);
    let lowest = f(from).min(f(to));
    SunDay {
        rise: rise.map(|t| t.round() as i64),
        set: set.map(|t| t.round() as i64),
        rise_at: rise.map(|t| sun_true(at, t).azimuth),
        set_at: set.map(|t| sun_true(at, t).azimuth),
        noon: noon.round() as i64,
        highest: highest + crate::sky::lifted(highest),
        civil: whole(blue),
        nautical: whole(at_height(-12.0)),
        astronomical: whole(at_height(-18.0)),
        golden_morning: pair(low.0, high.0.or(low.0.map(|_| middle.0))),
        golden_evening: pair(high.1.or(low.1.map(|_| middle.1)), low.1),
        blue_morning: pair(blue.0, low.0),
        blue_evening: pair(low.1, blue.1),
        light: match (rise, set) {
            (Some(a), Some(b)) => b.round() as i64 - a.round() as i64,
            _ if highest > EDGE => 86_400,
            _ => 0,
        },
        always_up: rise.is_none() && set.is_none() && lowest > EDGE,
        always_down: highest <= EDGE,
    }
}
