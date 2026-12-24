//! Opening hours of a place, holidays and time zones.
use crate::api::stop::YfError;
use flutter_rust_bridge::frb;
use yfgo_core::hours::{Advice, Hours, Open};

pub enum YfOpen {
    Yes,
    No,
    /// It depends: by appointment, or perhaps a holiday.
    Maybe,
}

/// Whether a day is a public holiday.
pub enum YfHoliday {
    No,
    Yes,
    /// The moon or the state decides, so the hours may differ.
    Maybe,
}

fn open(o: Open) -> YfOpen {
    match o {
        Open::Yes => YfOpen::Yes,
        Open::No => YfOpen::No,
        Open::Maybe => YfOpen::Maybe,
    }
}

fn holiday(h: Option<bool>) -> YfHoliday {
    match h {
        None => YfHoliday::No,
        Some(true) => YfHoliday::Yes,
        Some(false) => YfHoliday::Maybe,
    }
}

pub struct YfOpenNow {
    pub open: YfOpen,
    /// When that changes, Unix seconds. Null: not in the next year.
    pub until: Option<i64>,
    pub note: String,
    pub holiday: YfHoliday,
}

pub struct YfSpan {
    pub from: i64,
    /// May be on the next day.
    pub to: i64,
    pub open: YfOpen,
    pub note: String,
}

pub struct YfDayHours {
    /// Days since 1 January 1970, by the clock of the place.
    pub date: i64,
    /// Empty: closed that day.
    pub spans: Vec<YfSpan>,
    pub holiday: YfHoliday,
}

pub enum YfAdviceKind {
    /// Open on arrival, and for a good while.
    Fine,
    /// Open on arrival, and closes `minutes` later, at `at`.
    Tight,
    /// Closed `minutes` before the arrival, at `at`. `opens` is when it opens again.
    Late,
    /// Opens `minutes` after the arrival, at `opens`.
    Early,
    /// Closed then and for longer. `opens` is when it opens again.
    Closed,
    Unknown,
}

pub struct YfAdvice {
    pub kind: YfAdviceKind,
    pub at: Option<i64>,
    pub minutes: i64,
    pub opens: Option<i64>,
}

/// The hours of one place, read once.
#[frb(opaque)]
pub struct YfHours {
    inner: Hours,
}

impl YfHours {
    /// `text` as in `YfPlace.hours`. An error when it cannot be read: then show the text as it is.
    #[frb(sync)]
    pub fn read(text: String, lon: f64, lat: f64) -> Result<YfHours, YfError> {
        Ok(Self {
            inner: Hours::read(&text, (lon, lat))?,
        })
    }

    /// How it is at a moment, Unix seconds.
    #[frb(sync)]
    pub fn now(&self, when: i64) -> YfOpenNow {
        let n = self.inner.now(when);
        YfOpenNow {
            open: open(n.open),
            until: n.until,
            note: n.note,
            holiday: holiday(n.holiday),
        }
    }

    /// The hours of `many` days from `from` on, days since 1970 by the clock of the place.
    #[frb(sync)]
    pub fn days(&self, from: i64, many: u32) -> Vec<YfDayHours> {
        self.inner
            .days(from, many)
            .into_iter()
            .map(|d| YfDayHours {
                date: d.date,
                spans: d
                    .spans
                    .into_iter()
                    .map(|s| YfSpan {
                        from: s.0,
                        to: s.1,
                        open: open(s.2),
                        note: s.3,
                    })
                    .collect(),
                holiday: holiday(d.holiday),
            })
            .collect()
    }

    /// What to say to somebody who leaves at `leave` and is there at `arrive`.
    #[frb(sync)]
    pub fn advice(&self, leave: i64, arrive: i64) -> YfAdvice {
        let (kind, at, minutes, opens) = match self.inner.advice(leave, arrive) {
            Advice::Fine => (YfAdviceKind::Fine, None, 0, None),
            Advice::Tight { closes, minutes } => (YfAdviceKind::Tight, Some(closes), minutes, None),
            Advice::Late { closed, minutes, opens } => (YfAdviceKind::Late, Some(closed), minutes, opens),
            Advice::Early { opens, minutes } => (YfAdviceKind::Early, None, minutes, Some(opens)),
            Advice::Closed { opens } => (YfAdviceKind::Closed, None, 0, opens),
            Advice::Unknown => (YfAdviceKind::Unknown, None, 0, None),
        };
        YfAdvice {
            kind,
            at,
            minutes,
            opens,
        }
    }
}

/// Whether a day (days since 1970) is a public holiday at a place.
#[frb(sync)]
pub fn yf_holiday(lon: f64, lat: f64, date: i64) -> YfHoliday {
    holiday(yfgo_core::holidays::is(yfgo_core::zones::country((lon, lat)), date))
}

/// The day by the clock of a place at a moment, in days since 1970.
#[frb(sync)]
pub fn yf_date_at(lon: f64, lat: f64, when: i64) -> i64 {
    (when + yfgo_core::zones::offset((lon, lat), when) as i64).div_euclid(86_400)
}
