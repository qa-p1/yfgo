//! Public holidays: for 122 countries from the lists of the `opening-hours` crate, and here for those that it lacks or
//! where the moon decides. A day that the moon or a state decides is a "maybe": the app then says that hours may differ,
//! and does not say "closed".
use crate::geo::{date, days};
use crate::sky::moon::ahead;
use chrono::{Datelike, NaiveDate};
use compact_calendar::CompactCalendar;
use opening_hours::localization::Country;
use opening_hours::ContextHolidays;
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

/// Years for which the days that move are worked out.
const YEARS: std::ops::RangeInclusive<i64> = 2024..=2045;

/// Which feasts a country keeps beside its fixed days.
#[derive(Clone, Copy, PartialEq)]
enum Feast {
    /// End of Ramadan, the feast of sacrifice, and the days around.
    Eids,
    /// New year, Ashura and the birthday of the prophet.
    Islamic,
    Hindu,
    /// Full moon days of Buddhists.
    Buddhist,
    ChineseNewYear,
    Jewish,
    /// Friday and Monday around Easter.
    GoodFriday,
}
use Feast::*;

type Dates = &'static [(u32, u32)];

/// Country, days that are the same each year and sure, others that not everybody has, and feasts.
#[rustfmt::skip]
const OWN: &[(&str, Dates, Dates, &[Feast])] = &[
    ("IN", &[(1, 26), (8, 15), (10, 2)], &[(1, 1), (1, 14), (4, 14), (5, 1), (12, 25)], &[Hindu, Eids, Islamic, GoodFriday]),
    ("PK", &[(2, 5), (3, 23), (5, 1), (8, 14), (12, 25)], &[(5, 28), (11, 9)], &[Eids, Islamic]),
    ("NP", &[(5, 1), (5, 29), (9, 19)], &[(1, 11), (1, 30), (2, 19), (3, 8), (4, 14)], &[Hindu, Buddhist]),
    ("LK", &[(2, 4), (4, 13), (4, 14), (5, 1), (12, 25)], &[(1, 15)], &[Buddhist, GoodFriday, Eids, Hindu]),
    ("AE", &[(1, 1), (12, 2), (12, 3)], &[(12, 1)], &[Eids, Islamic]),
    ("SA", &[(2, 22), (9, 23)], &[], &[Eids]),
    ("QA", &[(12, 18)], &[], &[Eids]),
    ("KW", &[(1, 1), (2, 25), (2, 26)], &[], &[Eids, Islamic]),
    ("BH", &[(1, 1), (5, 1), (12, 16), (12, 17)], &[], &[Eids, Islamic]),
    ("OM", &[(1, 11), (11, 20)], &[(11, 18), (11, 21)], &[Eids, Islamic]),
    ("JO", &[(1, 1), (5, 1), (5, 25), (12, 25)], &[], &[Eids, Islamic]),
    ("IQ", &[(1, 1), (1, 6), (3, 21), (5, 1), (7, 14), (10, 3)], &[(3, 16), (12, 25)], &[Eids, Islamic]),
    ("LB", &[(1, 1), (1, 6), (2, 9), (5, 1), (8, 15), (11, 22), (12, 25)], &[(3, 25)], &[Eids, Islamic, GoodFriday]),
    ("IR", &[(2, 11), (3, 20), (3, 21), (3, 22), (3, 23), (3, 24), (4, 1), (4, 2), (6, 4), (6, 5)], &[], &[Eids, Islamic]),
    ("DZ", &[(1, 1), (1, 12), (5, 1), (7, 5), (11, 1)], &[], &[Eids, Islamic]),
    ("LY", &[(2, 17), (5, 1), (9, 16), (10, 23), (12, 24)], &[], &[Eids, Islamic]),
    ("SN", &[(1, 1), (4, 4), (5, 1), (8, 15), (11, 1), (12, 25)], &[], &[Eids, Islamic, GoodFriday]),
    ("CI", &[(1, 1), (5, 1), (8, 7), (8, 15), (11, 1), (11, 15), (12, 25)], &[], &[Eids, GoodFriday]),
    ("CM", &[(1, 1), (2, 11), (5, 1), (5, 20), (8, 15), (12, 25)], &[], &[Eids, GoodFriday]),
    ("ET", &[(1, 7), (1, 19), (3, 2), (4, 6), (5, 1), (5, 5), (5, 28), (9, 11), (9, 27)], &[(1, 20), (9, 12), (9, 28)], &[Eids]),
    ("TZ", &[(1, 1), (1, 12), (4, 7), (4, 26), (5, 1), (7, 7), (8, 8), (10, 14), (12, 9), (12, 25), (12, 26)], &[], &[Eids, GoodFriday]),
    ("RW", &[(1, 1), (1, 2), (2, 1), (4, 7), (5, 1), (7, 1), (7, 4), (8, 15), (12, 25), (12, 26)], &[], &[Eids, GoodFriday]),
    ("UZ", &[(1, 1), (3, 8), (3, 21), (5, 9), (9, 1), (10, 1), (12, 8)], &[], &[Eids]),
    ("AZ", &[(1, 1), (1, 2), (1, 20), (3, 8), (3, 20), (3, 21), (3, 22), (5, 9), (5, 28), (6, 15), (6, 26), (11, 8), (11, 9), (12, 31)], &[(3, 23), (3, 24)], &[Eids]),
    ("KG", &[(1, 1), (1, 7), (2, 23), (3, 8), (3, 21), (5, 1), (5, 5), (5, 9), (8, 31), (11, 7), (11, 8)], &[], &[Eids]),
    ("TH", &[(1, 1), (4, 6), (4, 13), (4, 14), (4, 15), (5, 4), (6, 3), (7, 28), (8, 12), (10, 13), (10, 23), (12, 5), (12, 10), (12, 31)], &[(5, 1)], &[Buddhist]),
    ("MY", &[(5, 1), (8, 31), (9, 16), (12, 25)], &[(1, 1), (2, 1), (6, 1)], &[Eids, Islamic, ChineseNewYear, Buddhist, Hindu]),
    ("BN", &[(1, 1), (2, 23), (5, 31), (7, 15), (12, 25)], &[], &[Eids, Islamic, ChineseNewYear]),
    ("MM", &[(1, 4), (2, 12), (3, 2), (3, 27), (4, 13), (4, 14), (4, 15), (4, 16), (5, 1), (7, 19), (12, 25)], &[(4, 17)], &[Buddhist]),
    ("KH", &[(1, 1), (1, 7), (3, 8), (4, 14), (4, 15), (4, 16), (5, 1), (5, 14), (6, 18), (9, 24), (10, 15), (11, 9)], &[(10, 29)], &[Buddhist]),
    ("LA", &[(1, 1), (3, 8), (4, 14), (4, 15), (4, 16), (5, 1), (12, 2)], &[], &[Buddhist]),
    ("TW", &[(1, 1), (2, 28), (4, 4), (4, 5), (5, 1), (10, 10)], &[(9, 28), (10, 25), (12, 25)], &[ChineseNewYear]),
    ("MO", &[(1, 1), (4, 5), (5, 1), (10, 1), (10, 2), (11, 2), (12, 8), (12, 20), (12, 24), (12, 25)], &[], &[ChineseNewYear, GoodFriday, Buddhist]),
    ("IL", &[], &[], &[Jewish]),
    ("XK", &[(1, 1), (1, 2), (1, 7), (2, 17), (4, 9), (5, 1), (5, 9), (12, 25)], &[], &[Eids, GoodFriday]),
    ("MU", &[(1, 1), (1, 2), (2, 1), (3, 12), (5, 1), (11, 2), (12, 25)], &[], &[ChineseNewYear, Hindu, Eids]),
    ("FJ", &[(1, 1), (10, 10), (12, 25), (12, 26)], &[], &[GoodFriday, Hindu, Islamic]),
    ("TT", &[(1, 1), (3, 30), (5, 30), (6, 19), (8, 1), (8, 31), (9, 24), (12, 25), (12, 26)], &[], &[GoodFriday, Hindu, Eids]),
    ("AO", &[(1, 1), (2, 4), (3, 8), (4, 4), (5, 1), (9, 17), (11, 2), (11, 11), (12, 25)], &[(3, 23)], &[GoodFriday]),
    ("ZM", &[(1, 1), (3, 8), (3, 12), (4, 28), (5, 1), (5, 25), (10, 18), (10, 24), (12, 25)], &[], &[GoodFriday]),
    ("MW", &[(1, 1), (1, 15), (3, 3), (5, 1), (5, 14), (7, 6), (10, 15), (12, 25), (12, 26)], &[], &[GoodFriday, Eids]),
    // The crate has the fixed days of these, and here are those that follow the moon.
    ("ID", &[], &[], &[Eids, Islamic, ChineseNewYear, Buddhist]),
    ("TR", &[], &[], &[Eids]),
    ("EG", &[], &[], &[Eids, Islamic]),
    ("BD", &[], &[], &[Eids, Islamic, Hindu, Buddhist]),
    ("MA", &[], &[], &[Eids, Islamic]),
    ("TN", &[], &[], &[Eids, Islamic]),
    ("SG", &[], &[], &[Eids, ChineseNewYear, Hindu, Buddhist]),
    ("PH", &[], &[], &[Eids, ChineseNewYear]),
    ("NG", &[], &[], &[Eids, Islamic]),
    ("KE", &[], &[], &[Eids]),
    ("UG", &[], &[], &[Eids]),
    ("GH", &[], &[], &[Eids]),
    ("NE", &[], &[], &[Eids, Islamic]),
    ("GM", &[], &[], &[Eids, Islamic]),
    ("BJ", &[], &[], &[Eids]),
    ("KZ", &[], &[], &[Eids]),
    ("AL", &[], &[], &[Eids]),
    ("BA", &[], &[], &[Eids]),
    ("GY", &[], &[], &[Eids, Hindu]),
    ("SR", &[], &[], &[Eids, Hindu]),
    ("VN", &[], &[], &[ChineseNewYear]),
    ("KR", &[], &[], &[ChineseNewYear]),
];

/// A day of the Islamic calendar by its table, which is one day off at most. Days since 1 January 1970.
fn islamic(year: i64, month: i64, day: i64) -> i64 {
    day + (59 * (month - 1) + 1) / 2 + (year - 1) * 354 + (3 + 11 * year) / 30 + 1_948_439 - 2_440_588
}

/// The first day of a Hebrew year.
fn hebrew(year: i64) -> i64 {
    let months = |y: i64| (235 * y - 234) / 19;
    let first = |y: i64| {
        let m = months(y);
        let parts = 12_084 + 13_753 * m;
        let d = m * 29 + parts / 25_920;
        if 3 * (d + 1) % 7 < 3 {
            d + 1
        } else {
            d
        }
    };
    let (a, b, c) = (first(year - 1), first(year), first(year + 1));
    let move_ = if c - b == 356 {
        2
    } else if b - a == 382 {
        1
    } else {
        0
    };
    // The calendar begins 2,092,590 days before 1970.
    b + move_ - 2_092_590
}

fn easter(y: i64) -> i64 {
    let (a, b, c) = (y % 19, y / 100, y % 100);
    let (d, e) = (b / 4, b % 4);
    let g = (8 * b + 13) / 25;
    let h = (19 * a + b - d - g + 15) % 30;
    let (i, k) = (c / 4, c % 4);
    let l = (32 + 2 * e + 2 * i - h - k) % 7;
    let m = (a + 11 * h + 22 * l) / 451;
    let n = h + l - 7 * m + 114;
    days(y, (n / 31) as u32, (n % 31 + 1) as u32)
}

/// All moments when the moon is new between two days, Unix seconds.
fn new_moons(from: i64, to: i64) -> Vec<i64> {
    let mut out = vec![];
    let mut t = from * 86_400;
    while t < to * 86_400 {
        t = crate::sky::next_phase(t, 0);
        out.push(t);
        t += 86_400;
    }
    out
}

/// Degrees of the sun in the signs of the Hindu calendar, which begin 24 degrees after the first point of spring.
fn sign(when: i64) -> i64 {
    let t = crate::sky::even_days(when as f64) / 36_525.0;
    let year = 2000.0 + t * 100.0;
    let l = crate::sky::sun_way(t).0 - (23.857 + (year - 2000.0) * 0.013_97);
    (l.rem_euclid(360.0) / 30.0) as i64
}

/// Feasts that follow the moon, for all years at once: Hindu ones, full moons of Buddhists, and the Chinese new year.
fn by_moon() -> &'static HashMap<u8, Vec<i64>> {
    static M: OnceLock<HashMap<u8, Vec<i64>>> = OnceLock::new();
    M.get_or_init(|| {
        let (from, to) = (days(*YEARS.start(), 1, 1) - 40, days(*YEARS.end(), 12, 31));
        let moons = new_moons(from, to);
        let (mut hindu, mut full, mut china) = (vec![], vec![], vec![]);
        // The first day from the new moon on when at this hour (UTC) the moon is so many degrees ahead.
        let day_when = |new: i64, hour: i64, a: f64, b: f64| {
            (0..32).map(|i| new.div_euclid(86_400) + i).find(|d| {
                let t = d * 86_400 + hour * 1800;
                t >= new && (a..b).contains(&ahead(t as f64))
            })
        };
        for w in moons.windows(2) {
            let (s, next) = (sign(w[0]), sign(w[1]));
            // Two new moons in one sign make a month that does not count.
            if s != next {
                let mut put = |d: Option<i64>| hindu.extend(d);
                match (s + 1) % 12 {
                    // Ram Navami, by noon in India.
                    0 => put(day_when(w[0], 13, 96.0, 108.0)),
                    // Dussehra in the afternoon, and Diwali when the last evening of the month is dark.
                    6 => {
                        put(day_when(w[0], 18, 108.0, 120.0));
                        put(Some((w[1] - 45_000).div_euclid(86_400)));
                    }
                    // Raksha Bandhan and Guru Nanak, on days that begin with the full moon.
                    4 | 7 => put(day_when(w[0], 1, 168.0, 180.0)),
                    // Holi: the full moon and the day after it.
                    11 => {
                        let d = crate::sky::next_phase(w[0], 2).div_euclid(86_400);
                        hindu.extend([d, d + 1]);
                    }
                    _ => {}
                }
            }
            // Vesak, Asalha and Magha. Countries put their extra month in different places, so in such a year the feast may
            // be one month later.
            let month = (s + 1) % 12;
            if s != next && matches!(month, 1 | 3 | 10 | 11) || s == next && matches!(month, 2 | 4) {
                full.push((crate::sky::next_phase(w[0], 2) + 7 * 3600).div_euclid(86_400));
            }
            // The Chinese year begins with the new moon between 21 January and 20 February, by the clock of Beijing.
            let d = (w[0] + 8 * 3600).div_euclid(86_400);
            let (_, m, a) = date(d);
            if (m == 1 && a >= 21) || (m == 2 && a <= 20) {
                china.extend([d - 1, d, d + 1, d + 2]);
            }
        }
        HashMap::from([(0, hindu), (1, full), (2, china)])
    })
}

/// Public holidays of a country that are sure, and those that may be.
#[derive(Clone)]
pub struct Holidays {
    pub sure: ContextHolidays,
    pub maybe: ContextHolidays,
}

fn day_of(d: i64) -> Option<NaiveDate> {
    let (y, m, a) = date(d);
    NaiveDate::from_ymd_opt(y as i32, m, a)
}

/// By the two letters of a country. Empty for one that nobody knows.
pub fn of(country: &str) -> Holidays {
    static KNOWN: OnceLock<Mutex<HashMap<String, Holidays>>> = OnceLock::new();
    let mut known = KNOWN
        .get_or_init(Default::default)
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    if let Some(h) = known.get(country) {
        return h.clone();
    }
    let h = make(country);
    known.insert(country.into(), h.clone());
    h
}

fn make(country: &str) -> Holidays {
    let (mut sure, mut maybe) = match country.parse::<Country>() {
        Ok(c) => (c.holidays(), c.holidays_regional()),
        Err(_) => Default::default(),
    };
    let Some((_, fixed, some, feasts)) = OWN.iter().find(|o| o.0 == country) else {
        return Holidays { sure, maybe };
    };
    let add = |to: &mut ContextHolidays, l: Vec<i64>| {
        let mut c: CompactCalendar = to.get_public().clone();
        for d in l
            .into_iter()
            .filter_map(day_of)
            .filter(|d| YEARS.contains(&(d.year() as i64)))
        {
            c.insert(d);
        }
        *to = ContextHolidays::new(Arc::new(c), Arc::new(to.get_school().clone()));
    };
    let each = |l: &[(u32, u32)]| -> Vec<i64> {
        YEARS
            .flat_map(|y| l.iter().map(move |(m, d)| days(y, *m, *d)))
            .collect()
    };
    add(&mut sure, each(fixed));
    add(&mut maybe, each(some));
    for f in *feasts {
        let l: Vec<i64> = match f {
            Hindu => by_moon()[&0].clone(),
            Buddhist => by_moon()[&1].clone(),
            ChineseNewYear => by_moon()[&2].clone(),
            Eids => (1445..1470)
                .flat_map(|y| [(y, 10, 1), (y, 12, 10)])
                .flat_map(|(y, m, d)| (-1..=2).map(move |i| islamic(y, m, d) + i))
                .collect(),
            Islamic => (1445..1470)
                .flat_map(|y| [(y, 1, 1), (y, 1, 10), (y, 3, 12)])
                .flat_map(|(y, m, d)| (0..=1).map(move |i| islamic(y, m, d) + i))
                .collect(),
            GoodFriday => YEARS.flat_map(|y| [easter(y) - 2, easter(y) + 1]).collect(),
            Jewish => {
                let sure_days = (5784..5807)
                    .flat_map(|y| {
                        let (n, next) = (hebrew(y), hebrew(y + 1));
                        // New year, atonement, tabernacles; then Passover and the feast of weeks, counted from the end.
                        [n, n + 1, n + 9, n + 14, n + 21, next - 163, next - 157, next - 113]
                    })
                    .collect();
                add(&mut sure, sure_days);
                // Independence day moves by a day or two when it would touch a Sabbath.
                (5784..5807)
                    .flat_map(|y| (-2..=1).map(move |i| hebrew(y + 1) - 143 + i))
                    .collect()
            }
        };
        add(&mut maybe, l);
    }
    Holidays { sure, maybe }
}

/// Whether a day is a public holiday: `Some(true)` for sure, `Some(false)` maybe.
pub fn is(country: &str, day: i64) -> Option<bool> {
    let h = of(country);
    let d = day_of(day)?;
    if h.sure.get_public().contains(d) {
        Some(true)
    } else {
        h.maybe.get_public().contains(d).then_some(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn holidays_of_more_than_thirty_countries() {
        // Two days of each that are free every year, by the laws of the countries.
        #[rustfmt::skip]
        let sure = [
            ("IN", (1, 26)), ("IN", (8, 15)), ("PK", (8, 14)), ("AE", (12, 2)), ("SA", (9, 23)), ("TH", (12, 5)), ("MY", (8, 31)),
            ("TW", (10, 10)), ("IR", (3, 21)), ("QA", (12, 18)), ("DE", (10, 3)), ("FR", (7, 14)), ("US", (11, 11)), ("GB", (12, 25)),
            ("ES", (10, 12)), ("IT", (6, 2)), ("PT", (4, 25)), ("NL", (12, 25)), ("BE", (7, 21)), ("AT", (10, 26)), ("CH", (8, 1)),
            ("PL", (11, 11)), ("CZ", (10, 28)), ("SK", (8, 29)), ("HU", (10, 23)), ("RO", (12, 1)), ("BG", (3, 3)), ("GR", (3, 25)),
            ("TR", (10, 29)), ("RU", (6, 12)), ("UA", (8, 24)), ("SE", (6, 6)), ("NO", (5, 17)), ("FI", (12, 6)), ("DK", (12, 25)),
            ("JP", (11, 3)), ("CN", (10, 1)), ("KR", (8, 15)), ("VN", (9, 2)), ("ID", (8, 17)), ("SG", (8, 9)), ("BR", (9, 7)),
            ("MX", (9, 16)), ("AR", (7, 9)), ("ZA", (4, 27)), ("KE", (12, 12)), ("EG", (7, 23)), ("BD", (3, 26)), ("LK", (2, 4)),
        ];
        let mut countries = std::collections::HashSet::new();
        for (c, (m, d)) in sure {
            countries.insert(c);
            // On a weekend some countries move the day, so any year where it holds is enough, and no year may be empty.
            assert!((2026..2033).any(|y| is(c, days(y, m, d)) == Some(true)), "{c} {m} {d}");
            for y in 2026..2036 {
                let n = (days(y, 1, 1)..days(y + 1, 1, 1))
                    .filter(|d| is(c, *d) == Some(true))
                    .count();
                assert!((1..40).contains(&n), "{c} {y} {n}");
            }
        }
        assert!(countries.len() >= 30);
        assert_eq!(is("DE", days(2026, 6, 17)), None);
        assert_eq!(is("??", days(2026, 1, 1)), None);
    }

    #[test]
    fn feasts_that_follow_the_moon() {
        let maybe = |c: &str, y, m, d| assert_eq!(is(c, days(y, m, d)), Some(false), "{c} {y} {m} {d}");
        // Diwali, Holi, Dussehra, Guru Nanak's birthday, as in the lists of the Indian government.
        for (y, m, d) in [
            (2026, 11, 8),
            (2027, 10, 29),
            (2028, 10, 17),
            (2026, 3, 4),
            (2027, 3, 22),
            (2028, 3, 11),
            (2026, 10, 20),
            (2027, 10, 9),
            (2026, 11, 24),
            (2027, 11, 14),
            (2026, 3, 26),
            (2027, 4, 15),
        ] {
            maybe("IN", y, m, d);
        }
        // Eid al-Fitr and al-Adha.
        for (y, m, d) in [
            (2026, 3, 20),
            (2026, 5, 27),
            (2027, 3, 10),
            (2027, 5, 17),
            (2028, 2, 27),
        ] {
            maybe("AE", y, m, d);
            maybe("PK", y, m, d);
        }
        for (y, m, d) in [(2026, 2, 17), (2027, 2, 6), (2028, 1, 26), (2029, 2, 13), (2030, 2, 3)] {
            maybe("TW", y, m, d);
        }
        for (y, m, d) in [(2026, 5, 31), (2027, 5, 20)] {
            maybe("TH", y, m, d);
        }
        // Rosh Hashanah, Yom Kippur, Sukkot, Passover, Shavuot.
        for (y, m, d) in [
            (2026, 9, 12),
            (2026, 9, 21),
            (2026, 9, 26),
            (2027, 4, 22),
            (2027, 6, 11),
            (2027, 10, 2),
            (2028, 9, 21),
        ] {
            assert_eq!(is("IL", days(y, m, d)), Some(true), "{y} {m} {d}");
        }
        assert_eq!(easter(2027), days(2027, 3, 28));
        assert_eq!(easter(2030), days(2030, 4, 21));
        // Not half of the year is a holiday.
        let n = (days(2027, 1, 1)..days(2028, 1, 1))
            .filter(|d| is("IN", *d).is_some())
            .count();
        assert!(n < 45, "{n}");
    }
}
