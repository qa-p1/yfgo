//! Prayer times by the sun, and the way to Mecca.
use crate::sky::{crossings, day, sun_true};
use crate::Point;

/// Degrees of the sun below the horizon for the first and the last prayer. Each region has its own custom.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Method {
    pub fajr: f64,
    pub isha: f64,
    /// Minutes after sunset, where the last prayer goes by the clock.
    pub isha_minutes: f64,
    /// Degrees after sunset for the fourth prayer, 0 for sunset itself.
    pub maghrib: f64,
    /// The later afternoon prayer: a shadow twice as long as the thing, as Hanafis have it.
    pub late_asr: bool,
}

impl Method {
    const fn of(fajr: f64, isha: f64, isha_minutes: f64, maghrib: f64, late_asr: bool) -> Self {
        Self {
            fajr,
            isha,
            isha_minutes,
            maghrib,
            late_asr,
        }
    }

    /// The custom of a country, by its two letters.
    pub fn of_country(c: &str) -> Self {
        match c {
            "IN" | "PK" | "BD" | "AF" | "NP" | "LK" => Self::of(18.0, 18.0, 0.0, 0.0, true),
            "SA" | "YE" => Self::of(18.5, 0.0, 90.0, 0.0, false),
            "QA" => Self::of(18.0, 0.0, 90.0, 0.0, false),
            "AE" => Self::of(18.2, 18.2, 0.0, 0.0, false),
            "KW" => Self::of(18.0, 17.5, 0.0, 0.0, false),
            "EG" | "SD" | "LY" | "SY" | "LB" => Self::of(19.5, 17.5, 0.0, 0.0, false),
            "IR" => Self::of(17.7, 14.0, 0.0, 4.5, false),
            "US" | "CA" => Self::of(15.0, 15.0, 0.0, 0.0, false),
            "SG" | "MY" | "ID" | "BN" => Self::of(20.0, 18.0, 0.0, 0.0, false),
            "FR" => Self::of(12.0, 12.0, 0.0, 0.0, false),
            "TR" | "KZ" | "UZ" | "KG" | "TJ" | "TM" => Self::of(18.0, 17.0, 0.0, 0.0, c != "TR"),
            "MA" => Self::of(19.0, 17.0, 0.0, 0.0, false),
            "DZ" | "TN" => Self::of(18.0, 17.0, 0.0, 0.0, false),
            "RU" => Self::of(16.0, 15.0, 0.0, 0.0, true),
            _ => Self::of(18.0, 17.0, 0.0, 0.0, false),
        }
    }
}

/// Unix seconds. `None` only where the sun does not rise or set that day.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Prayers {
    pub fajr: Option<i64>,
    pub sunrise: Option<i64>,
    pub dhuhr: Option<i64>,
    pub asr: Option<i64>,
    pub maghrib: Option<i64>,
    pub isha: Option<i64>,
}

/// The five times of a day by the clock of the place, and the sunrise.
pub fn prayers(at: Point, date: i64, m: Method) -> Prayers {
    let d = day(at, date);
    let noon = d.noon as f64;
    let below = |deg: f64, evening: bool| {
        let (a, b) = if evening {
            (noon, noon + 43_200.0)
        } else {
            (noon - 43_200.0, noon)
        };
        let l = crossings(a, b, &|t| sun_true(at, t).height + deg);
        let c = if evening { l.first() } else { l.last() };
        c.map(|c| c.0)
    };
    let mut p = Prayers {
        sunrise: d.rise,
        // One minute after the highest point, so that it is surely past.
        dhuhr: Some(d.noon + 60),
        ..Prayers::default()
    };
    // The shadow at noon and once or twice the thing itself.
    let high = sun_true(at, noon).height;
    if high > 0.0 {
        let times = if m.late_asr { 2.0 } else { 1.0 };
        let want = (1.0 / (times + (90.0 - high).to_radians().tan())).atan().to_degrees();
        p.asr = below(-want, true).map(|t| t.round() as i64);
    }
    let (Some(rise), Some(set)) = (d.rise, d.set) else {
        return p;
    };
    // In high summer far north it does not get dark. Then the night is cut by the angle: 18 of 60 is three tenths.
    let night = 86_400.0 - (set - rise) as f64;
    let share = |t: Option<f64>, deg: f64, from: i64, sign: f64| {
        let most = from as f64 + sign * night * deg / 60.0;
        match t {
            Some(t) if (t - from as f64).abs() <= (most - from as f64).abs() => t,
            _ => most,
        }
        .round() as i64
    };
    p.fajr = Some(share(below(m.fajr, false), m.fajr, rise, -1.0));
    p.maghrib = Some(if m.maghrib > 0.0 {
        share(below(m.maghrib, true), m.maghrib, set, 1.0)
    } else {
        set
    });
    p.isha = Some(if m.isha_minutes > 0.0 {
        set + (m.isha_minutes * 60.0) as i64
    } else {
        share(below(m.isha, true), m.isha, set, 1.0)
    });
    p
}

/// The direction to pray, in degrees from north over east: the shortest way to the Kaaba.
pub fn qibla(at: Point) -> f64 {
    crate::bearing(at, (39.826_18, 21.422_52))
}
