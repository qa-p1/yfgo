//! Opening hours as OpenStreetMap writes them: is it open, until when, and will it be when I get there.
use crate::{Error, Point, Result};
use chrono::{DateTime, TimeZone, Utc};
use chrono_tz::Tz;
use opening_hours::localization::{Coordinates, Country, TzLocation};
use opening_hours::{Context, OpeningHours};
use opening_hours_syntax::rules::RuleKind;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Open {
    Yes,
    No,
    /// The text says that it depends, such as "on appointment", or it may be a holiday.
    Maybe,
}

/// How it is at a moment.
#[derive(Clone, Debug, PartialEq)]
pub struct Now {
    pub open: Open,
    /// When that changes, Unix seconds. `None`: not in the next year.
    pub until: Option<i64>,
    /// What the text says beside it, such as "by appointment" or "kitchen".
    pub note: String,
}

#[derive(Clone)]
pub struct Hours {
    inner: OpeningHours<TzLocation<Tz>>,
    tz: Tz,
}

fn open_of(k: RuleKind) -> Open {
    match k {
        RuleKind::Open => Open::Yes,
        RuleKind::Closed => Open::No,
        RuleKind::Unknown => Open::Maybe,
    }
}

impl Hours {
    /// Reads the text for a place. The place gives the time zone, the holidays and the sun.
    pub fn read(text: &str, at: Point) -> Result<Self> {
        if text.trim().is_empty() || text.len() > 2000 {
            return Err(Error::Nothing("no hours".into()));
        }
        let tz = crate::zones::tz(at);
        let mut where_ = TzLocation::new(tz);
        if let Some(c) = Coordinates::new(at.1, at.0) {
            where_ = where_.with_coords(c);
        }
        let mut context = Context::default().with_locale(where_);
        if let Ok(c) = crate::zones::country(at).parse::<Country>() {
            context = context
                .with_holidays(c.holidays())
                .with_holidays_unknown(c.holidays_regional());
        }
        let inner = text.parse::<OpeningHours>().map_err(|e| Error::Broken(e.to_string()))?;
        Ok(Self {
            inner: inner.with_context(context),
            tz,
        })
    }

    fn local(&self, when: i64) -> DateTime<Tz> {
        Utc.timestamp_opt(when, 0)
            .single()
            .unwrap_or_default()
            .with_timezone(&self.tz)
    }

    pub fn is_open(&self, when: i64) -> Open {
        open_of(self.inner.state(self.local(when)).0)
    }

    pub fn now(&self, when: i64) -> Now {
        let t = self.local(when);
        let (kind, note) = self.inner.state(t);
        let until = self
            .inner
            .next_change(t)
            .map(|c| c.timestamp())
            .filter(|c| *c - when < 366 * 86_400);
        Now {
            open: open_of(kind),
            until,
            note: note.to_string(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::days;

    const DELHI: Point = (77.2167, 28.6315);

    /// A moment by the clock of Delhi.
    fn delhi(y: i64, m: u32, d: u32, h: i64, min: i64) -> i64 {
        days(y, m, d) * 86_400 + h * 3600 + min * 60 - 19_800
    }

    #[test]
    fn open_until_and_from() {
        let h = Hours::read("Mo-Sa 10:45-19:45", DELHI).unwrap();
        // 24 December 2026 is a Thursday.
        let n = h.now(delhi(2026, 12, 24, 19, 30));
        assert_eq!((n.open, n.until), (Open::Yes, Some(delhi(2026, 12, 24, 19, 45))));
        let n = h.now(delhi(2026, 12, 26, 20, 0));
        assert_eq!((n.open, n.until), (Open::No, Some(delhi(2026, 12, 28, 10, 45))));
        assert_eq!(
            Hours::read("24/7", DELHI).unwrap().now(0),
            Now {
                open: Open::Yes,
                until: None,
                note: "".into()
            }
        );
        assert!(Hours::read("ask the owner please", DELHI).is_err());
    }
}
