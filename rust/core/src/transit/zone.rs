//! What a clock on a wall shows, by the time rules of the world as they are now.
use std::collections::HashMap;
use std::sync::OnceLock;

/// Seconds that a zone is ahead of UTC, and when the summer starts and ends.
#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Zone {
    ahead: i32,
    summer: Option<(i32, Change, Change)>,
}

/// "The last Sunday in March at two": month, week from 1 to 5, weekday from Sunday, seconds of the day.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Change {
    month: i64,
    week: i64,
    day: i64,
    time: i64,
}

impl Zone {
    /// `Asia/Kolkata`. Nothing for a name that is not known.
    pub fn named(name: &str) -> Option<Self> {
        static ALL: OnceLock<HashMap<&'static str, Zone>> = OnceLock::new();
        let all = ALL.get_or_init(|| {
            let mut m = HashMap::new();
            for line in include_str!("zones.txt").lines().filter(|l| !l.starts_with('#')) {
                let mut l = line.split(' ');
                if let Some(z) = l.next().and_then(Self::rule) {
                    m.extend(l.map(|n| (n, z)));
                }
            }
            m
        });
        all.get(name.trim()).copied()
    }

    /// Reads a rule such as `CET-1CEST,M3.5.0,M10.5.0/3`.
    fn rule(text: &str) -> Option<Self> {
        let mut parts = text.split(',');
        let head = parts.next()?;
        // Name, hours behind UTC, name of the summer time, and its hours when they are not one more.
        let mut words: Vec<String> = vec![];
        let mut inside = false;
        for c in head.chars() {
            let number = !inside && (c.is_ascii_digit() || matches!(c, '-' | '+' | ':'));
            inside = c == '<' || (inside && c != '>');
            let last_is_number = words.last().is_some_and(|w| w.starts_with('#'));
            if words.is_empty() || number != last_is_number {
                words.push(if number { "#".into() } else { String::new() });
            }
            if let Some(w) = words.last_mut() {
                w.push(c);
            }
        }
        let ahead = -Self::hours(words.get(1)?.strip_prefix('#')?)? as i32;
        let summer = if words.len() > 2 {
            let more = match words.get(3).and_then(|w| w.strip_prefix('#')) {
                Some(w) => -Self::hours(w)? as i32,
                None => ahead + 3600,
            };
            Some((more, Self::change(parts.next()?)?, Self::change(parts.next()?)?))
        } else {
            None
        };
        Some(Self { ahead, summer })
    }

    fn hours(t: &str) -> Option<i64> {
        let (minus, t) = match t.strip_prefix('-') {
            Some(t) => (-1, t),
            None => (1, t.strip_prefix('+').unwrap_or(t)),
        };
        let mut s = 0;
        for (i, p) in t.split(':').enumerate() {
            s += p.parse::<i64>().ok()? * [3600, 60, 1].get(i)?;
        }
        Some(minus * s)
    }

    fn change(t: &str) -> Option<Change> {
        let (day, time) = t.split_once('/').unwrap_or((t, "2"));
        let mut n = day.strip_prefix('M')?.split('.').map(|n| n.parse::<i64>().ok());
        Some(Change {
            month: n.next()??,
            week: n.next()??,
            day: n.next()??,
            time: Self::hours(time)?,
        })
    }

    /// Seconds ahead of UTC at a moment.
    pub fn ahead(&self, when: i64) -> i64 {
        let Some((more, start, end)) = self.summer else {
            return self.ahead as i64;
        };
        let year = date(when.div_euclid(86_400) + (self.ahead as i64 >= 43_200) as i64).0;
        let at = |c: Change, ahead: i32| c.on(year) + c.time - ahead as i64;
        let (a, b) = (at(start, self.ahead), at(end, more));
        let summer = if a < b {
            (a..b).contains(&when)
        } else {
            !(b..a).contains(&when)
        };
        (if summer { more } else { self.ahead }) as i64
    }

    /// The day (days since 1970) at a moment, as the people there count.
    pub fn day(&self, when: i64) -> i64 {
        (when + self.ahead(when)).div_euclid(86_400)
    }

    /// The moment that timetables count a day from: twelve hours before its noon, so that days on which the clock changes are
    /// right too.
    pub fn start(&self, day: i64) -> i64 {
        let noon = day * 86_400 + 43_200;
        let guess = noon - self.ahead as i64;
        noon - self.ahead(guess) - 43_200
    }
}

impl Change {
    /// The start of the day of the change, as if there were no time zones.
    fn on(self, year: i64) -> i64 {
        let first = day_of(year, self.month, 1);
        let weekday = (first + 4).rem_euclid(7);
        let mut d = first + (self.day - weekday).rem_euclid(7) + (self.week - 1) * 7;
        let next = if self.month == 12 {
            day_of(year + 1, 1, 1)
        } else {
            day_of(year, self.month + 1, 1)
        };
        while d >= next {
            d -= 7;
        }
        d * 86_400
    }
}

/// Days since 1970.
pub fn day_of(year: i64, month: i64, day: i64) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
}

/// (year, month, day)
pub fn date(day: i64) -> (i64, i64, i64) {
    let z = day + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    (
        yoe + era * 400 + (month <= 2) as i64,
        month,
        doy - (153 * mp + 2) / 5 + 1,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn days_go_both_ways() {
        assert_eq!(day_of(1970, 1, 1), 0);
        assert_eq!(day_of(2026, 12, 24), 20_811);
        for d in (-200_000..200_000).step_by(37) {
            let (y, m, n) = date(d);
            assert_eq!(day_of(y, m, n), d);
        }
    }

    #[test]
    fn clocks_change_in_summer() {
        let at = |z: &str, y, m, d, h: i64| Zone::named(z).unwrap().ahead(day_of(y, m, d) * 86_400 + h * 3600);
        assert_eq!(at("Asia/Kolkata", 2026, 7, 1, 0), 19_800);
        assert_eq!(at("Asia/Kathmandu", 2026, 7, 1, 0), 20_700);
        assert_eq!(
            (at("Europe/Berlin", 2026, 1, 5, 0), at("Europe/Berlin", 2026, 7, 5, 0)),
            (3600, 7200)
        );
        // 29 March and 25 October 2026, at one in the morning UTC.
        assert_eq!(
            (at("Europe/London", 2026, 3, 29, 0), at("Europe/London", 2026, 3, 29, 1)),
            (0, 3600)
        );
        assert_eq!(
            (
                at("Europe/Berlin", 2026, 10, 25, 0),
                at("Europe/Berlin", 2026, 10, 25, 1)
            ),
            (7200, 3600)
        );
        assert_eq!(
            (
                at("America/New_York", 2026, 3, 8, 6),
                at("America/New_York", 2026, 3, 8, 7)
            ),
            (-18_000, -14_400)
        );
        // Summer over the new year.
        assert_eq!(
            (
                at("Australia/Sydney", 2026, 1, 5, 0),
                at("Australia/Sydney", 2026, 7, 5, 0)
            ),
            (39_600, 36_000)
        );
        assert_eq!(
            (
                at("Pacific/Auckland", 2026, 12, 31, 20),
                at("America/Phoenix", 2026, 7, 1, 0)
            ),
            (46_800, -25_200)
        );
        assert!(Zone::named("Mars/Base").is_none());
    }

    #[test]
    fn every_rule_is_read() {
        let lines = include_str!("zones.txt").lines().filter(|l| !l.starts_with('#'));
        for l in lines {
            assert!(Zone::rule(l.split(' ').next().unwrap()).is_some(), "{l}");
        }
    }
}
