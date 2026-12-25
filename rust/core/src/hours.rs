//! Opening hours as OpenStreetMap writes them: is it open, until when, and will it be when I get there.
//!
//! The rules are read by the `opening-hours` crate. Here are the holidays, the prayer times, a reader for texts that people
//! wrote in their own way, and the answers that the app shows.
use crate::sky::pray::{prayers, Method};
use crate::{Error, Point, Result};
use chrono::{DateTime, NaiveDate, TimeZone, Utc};
use chrono_tz::Tz;
use opening_hours::localization::{Coordinates, TzLocation};
use opening_hours::{Context, OpeningHours};
use opening_hours_syntax::rules::RuleKind;

type Rules = OpeningHours<TzLocation<Tz>>;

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
    /// A public holiday: `Some(true)` for sure, `Some(false)` maybe. The hours may differ even when the text is silent.
    pub holiday: Option<bool>,
}

/// One day for the list on the card of a place.
#[derive(Clone, Debug, PartialEq)]
pub struct Day {
    /// Days since 1 January 1970, by the clock of the place.
    pub date: i64,
    /// From, to (Unix seconds, `to` may be on the next day), how it is then, and a note. Closed times are left out.
    pub spans: Vec<(i64, i64, Open, String)>,
    pub holiday: Option<bool>,
}

/// What to say to somebody who will be there at a moment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Advice {
    /// Open, and for a good while.
    Fine,
    /// Open on arrival, and closes so many minutes later, less than an hour.
    Tight { closes: i64, minutes: i64 },
    /// It closed so many minutes before the arrival. `opens`: when it opens again.
    Late {
        closed: i64,
        minutes: i64,
        opens: Option<i64>,
    },
    /// Closed on arrival, and opens so many minutes later, less than two hours.
    Early { opens: i64, minutes: i64 },
    /// Closed then, and for longer. `opens`: when it opens again.
    Closed { opens: Option<i64> },
    /// It depends, and the text says no more.
    Unknown,
}

#[derive(Clone)]
enum How {
    Rules(Box<Rules>),
    /// With prayer times, which are others every day: `{fajr}` and so on stand in the text.
    /// The rules beside it are those of any day.
    Prayers(String, Box<Rules>),
}

#[derive(Clone)]
pub struct Hours {
    how: How,
    context: Context<TzLocation<Tz>>,
    at: Point,
    tz: Tz,
}

/// Words in a note that mean: only when you ask before.
const ASK: &[&str] = &[
    "appoint",
    "vereinbarung",
    "termin",
    "rendez",
    "cita",
    "appuntamento",
    "reserv",
    "regist",
    "anmeld",
    "request",
    "call",
    "afspraak",
    "записи",
    "umówien",
    "randevu",
];

fn open_of(k: RuleKind, note: &str) -> Open {
    match k {
        RuleKind::Open => {
            let low = note.to_lowercase();
            if ASK.iter().any(|w| low.contains(w)) {
                Open::Maybe
            } else {
                Open::Yes
            }
        }
        RuleKind::Closed => Open::No,
        RuleKind::Unknown => Open::Maybe,
    }
}

const PRAYERS: [&str; 5] = ["{fajr}", "{dhuhr}", "{asr}", "{maghrib}", "{isha}"];

/// A moment of the years 1 to 9998: a clock that is far off is no reason to stop.
fn sensible(when: i64) -> i64 {
    when.clamp(-62_135_000_000, 253_370_000_000)
}

/// When it opens or closes next, within some days. A place that never closes would be followed to the year 10000, and that
/// takes a second.
fn changes(rules: &Rules, from: DateTime<Tz>, days: i64) -> Option<i64> {
    let to = from + chrono::TimeDelta::days(days);
    let end = rules.iter_range(from, to).next()?.range.end;
    (end < to).then(|| end.timestamp())
}

/// A rule with a note and no time, such as `"30 minutes before the first film"`, says that it depends, not that it is always
/// open: it gets the word `unknown`.
fn only_notes(text: &str) -> std::borrow::Cow<'_, str> {
    if !text.contains('"') {
        return text.into();
    }
    const SAID: [&str; 12] = [
        ":", "24/7", "{", "open", "closed", "off", "unknown", "sunrise", "sunset", "dawn", "dusk", "week",
    ];
    let (mut out, mut rule) = (String::with_capacity(text.len() + 16), String::new());
    let mut inside = false;
    for c in text.chars() {
        if c == '"' {
            if !inside && !SAID.iter().any(|w| rule.to_lowercase().contains(w)) {
                out.push_str("unknown ");
                rule.push_str("unknown");
            }
            inside = !inside;
        } else if !inside {
            rule = if matches!(c, ';' | '|') {
                String::new()
            } else {
                rule + c.encode_utf8(&mut [0; 4])
            };
        }
        out.push(c);
    }
    out.into()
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
        let h = crate::holidays::of(crate::zones::country(at));
        let context = Context::default()
            .with_locale(where_)
            .with_holidays(h.sure)
            .with_holidays_unknown(h.maybe);
        let parse = |t: &str| t.parse::<OpeningHours>().map_err(|e| Error::Broken(e.to_string()));
        let said = only_notes(text);
        let text = if parse(&said).is_ok() { &*said } else { text };
        let how = match parse(text) {
            Ok(r) => How::Rules(Box::new(r.with_context(context.clone()))),
            Err(e) => {
                let tidy = tidy(text).ok_or(e)?;
                if PRAYERS.iter().any(|p| tidy.contains(p)) {
                    // Any day shows whether the rest can be read.
                    let any = parse(&fill(&tidy, at, 20_000, tz))?;
                    How::Prayers(tidy, Box::new(any.with_context(context.clone())))
                } else {
                    How::Rules(Box::new(parse(&tidy)?.with_context(context.clone())))
                }
            }
        };
        Ok(Self { how, context, at, tz })
    }

    fn local(&self, when: i64) -> DateTime<Tz> {
        Utc.timestamp_opt(when, 0)
            .single()
            .unwrap_or_default()
            .with_timezone(&self.tz)
    }

    fn date(&self, when: i64) -> i64 {
        (when + crate::zones::offset(self.at, when) as i64).div_euclid(86_400)
    }

    /// The rules that hold on a day.
    fn on(&self, date: i64) -> std::borrow::Cow<'_, Rules> {
        match &self.how {
            How::Rules(r) => std::borrow::Cow::Borrowed(r),
            How::Prayers(t, any) => match fill(t, self.at, date, self.tz).parse::<OpeningHours>() {
                Ok(r) => std::borrow::Cow::Owned(r.with_context(self.context.clone())),
                Err(_) => std::borrow::Cow::Borrowed(any),
            },
        }
    }

    fn holiday(&self, date: i64) -> Option<bool> {
        crate::holidays::is(crate::zones::country(self.at), date)
    }

    pub fn is_open(&self, when: i64) -> Open {
        let when = sensible(when);
        let (kind, note) = self.on(self.date(when)).state(self.local(when));
        open_of(kind, &note)
    }

    pub fn now(&self, when: i64) -> Now {
        let when = sensible(when);
        let date = self.date(when);
        let rules = self.on(date);
        let t = self.local(when);
        let (kind, note) = rules.state(t);
        let until = match &self.how {
            How::Rules(_) => changes(&rules, t, 367),
            How::Prayers(..) => (0..14).find_map(|i| {
                let from = when.max(crate::zones::midnight(self.at, date + i));
                let r = self.on(date + i);
                if i > 0 && r.state(self.local(from)).0 != kind {
                    return Some(from);
                }
                let end = crate::zones::midnight(self.at, date + i + 1);
                changes(&r, self.local(from), 2).filter(|c| *c < end)
            }),
        };
        Now {
            open: open_of(kind, &note),
            until: until.filter(|c| *c - when < 366 * 86_400),
            note: note.to_string(),
            holiday: self.holiday(date),
        }
    }

    /// The hours of some days, from a day on (days since 1970).
    pub fn days(&self, from: i64, many: u32) -> Vec<Day> {
        let from = from.clamp(sensible(i64::MIN) / 86_400, sensible(i64::MAX) / 86_400);
        (from..from + many.min(400) as i64)
            .map(|date| {
                let (y, m, d) = crate::geo::date(date);
                let start = crate::zones::midnight(self.at, date);
                let day = NaiveDate::from_ymd_opt(y as i32, m, d);
                let moment = |t: opening_hours_syntax::ExtendedTime| {
                    // By the clock: on the night when it changes, 09:00 is still 09:00.
                    let s = date * 86_400 + t.mins_from_midnight() as i64 * 60;
                    let first = s - crate::zones::offset(self.at, start) as i64;
                    s - crate::zones::offset(self.at, first) as i64
                };
                let spans = day.map_or(vec![], |day| {
                    self.on(date)
                        .schedule_at(day)
                        .into_iter()
                        .filter(|r| r.kind != RuleKind::Closed)
                        .map(|r| {
                            (
                                moment(r.range.start),
                                moment(r.range.end),
                                open_of(r.kind, &r.comment),
                                r.comment.to_string(),
                            )
                        })
                        .collect()
                });
                Day {
                    date,
                    spans,
                    holiday: self.holiday(date),
                }
            })
            .collect()
    }

    /// What to say to somebody who leaves now and is there later. Both moments are in Unix seconds, so it does not matter
    /// that the place may have another time zone.
    pub fn advice(&self, leave: i64, arrive: i64) -> Advice {
        let (leave, arrive) = (sensible(leave), sensible(arrive));
        let there = self.now(arrive);
        let minutes = |a: i64, b: i64| (b - a).max(0) / 60;
        match there.open {
            Open::Maybe => Advice::Unknown,
            Open::Yes => match there.until {
                Some(u) if u - arrive < 3600 => Advice::Tight {
                    closes: u,
                    minutes: minutes(arrive, u),
                },
                _ => Advice::Fine,
            },
            Open::No => {
                if let Some(o) = there.until.filter(|o| o - arrive < 2 * 3600) {
                    return Advice::Early {
                        opens: o,
                        minutes: minutes(arrive, o),
                    };
                }
                // Open when they leave, or later on the way, and closed when they come.
                let mut t = leave;
                let mut closed = None;
                for _ in 0..20 {
                    let n = self.now(t);
                    match n.until {
                        Some(u) if u <= arrive && u > t => {
                            closed = if n.open == Open::Yes { Some(u) } else { closed };
                            t = u;
                        }
                        _ => break,
                    }
                }
                match closed {
                    Some(closed) => Advice::Late {
                        closed,
                        minutes: minutes(closed, arrive),
                        opens: there.until,
                    },
                    None => Advice::Closed { opens: there.until },
                }
            }
        }
    }
}

/// Puts the prayer times of one day into a text.
fn fill(text: &str, at: Point, date: i64, tz: Tz) -> String {
    let p = prayers(at, date, Method::of_country(crate::zones::country(at)));
    let mut out = text.to_owned();
    for (word, t) in PRAYERS.iter().zip([p.fajr, p.dhuhr, p.asr, p.maghrib, p.isha]) {
        let clock = t
            .and_then(|t| Utc.timestamp_opt(t, 0).single())
            .map_or("12:00".into(), |t| t.with_timezone(&tz).format("%H:%M").to_string());
        out = out.replace(word, &clock);
    }
    out
}

/// Names of days as people write them, with the way OpenStreetMap does.
#[rustfmt::skip]
const DAYS: &[(&str, &str)] = &[
    ("Mo", "mo mon monday montag lun lundi lunes lunedi lunedì segunda seg maandag ma pon poniedzialek poniedziałek pzt pazartesi пн понедельник الاثنين senin 月 月曜 月曜日 周一 星期一 월 월요일 सोमवार सोम somvar"),
    ("Tu", "tu tue tues tuesday dienstag di mar mardi martes martedi martedì terça terca ter dinsdag wt wtorek sal salı вт вторник الثلاثاء selasa 火 火曜 火曜日 周二 星期二 화 화요일 मंगलवार मंगल mangalvar"),
    ("We", "we wed weds wednesday mittwoch mi mer mercredi miercoles miércoles mie mié mercoledi mercoledì quarta qua woensdag wo sr sroda środa śr çar çarşamba ср среда الأربعاء rabu 水 水曜 水曜日 周三 星期三 수 수요일 बुधवार बुध budhvar"),
    ("Th", "th thu thur thurs thursday donnerstag do jeu jeudi jueves jue giovedi giovedì gio quinta qui donderdag czw czwartek per perşembe чт четверг الخميس kamis 木 木曜 木曜日 周四 星期四 목 목요일 गुरुवार गुरु guruvar"),
    ("Fr", "fr fri friday freitag ven vendredi viernes vie venerdi venerdì sexta sex vrijdag vr pt piatek piątek cum cuma пт пятница الجمعة jumat 金 金曜 金曜日 周五 星期五 금 금요일 शुक्रवार शुक्र shukravar"),
    ("Sa", "sa sat saturday samstag sonnabend sam samedi sabado sábado sab sáb sabato zaterdag za sob sobota cmt cumartesi сб суббота السبت sabtu 土 土曜 土曜日 周六 星期六 토 토요일 शनिवार शनि shanivar"),
    ("Su", "su sun sunday sonntag so dim dimanche domingo dom domenica zondag zo niedz niedziela nd paz pazar вс воскресенье الأحد minggu ahad 日 日曜 日曜日 周日 星期日 일 일요일 रविवार रवि ravivar itvar"),
    ("Mo-Su", "daily everyday täglich taeglich dagelijks ежедневно diariamente codziennie 每天 毎日 매일 प्रतिदिन rozana quotidien"),
    ("Mo-Fr", "weekday weekdays werktags wochentags werkdagen weekdagen будни 평일 平日 工作日"),
    ("Sa-Su", "weekend weekends wochenende weekenden выходные 주말 周末 週末"),
    ("PH", "ph holiday holidays feiertag feiertage feiertags fériés ferie festivos feriados праздники"),
];

#[rustfmt::skip]
const MONTHS: &[(&str, &str)] = &[
    ("Jan", "jan january januar janvier enero gennaio"), ("Feb", "feb february februar février febrero febbraio"),
    ("Mar", "march märz mars marzo"), ("Apr", "apr april avril abril aprile"), ("May", "may mai mayo maggio"),
    ("Jun", "jun june juni juin junio giugno"), ("Jul", "jul july juli juillet julio luglio"),
    ("Aug", "aug august août agosto"), ("Sep", "sep sept september septembre septiembre settembre"),
    ("Oct", "oct october oktober octobre octubre ottobre"), ("Nov", "nov november novembre noviembre"),
    ("Dec", "dec december dezember décembre diciembre dicembre"),
];

#[derive(Clone, Debug, PartialEq)]
enum Part {
    Day(&'static str),
    Month(&'static str),
    /// Minutes, and whether "am" or "pm" stood behind.
    Time(u32, Option<bool>),
    /// A word of the format: `sunrise`, `off`, `{fajr}`.
    Word(&'static str),
    Note(String),
    Dash,
    Comma,
    End,
}

/// Writes a text of a person as OpenStreetMap would: "Mon - Sat: 9.30am to 5pm" as "Mo-Sa 09:30-17:00". `None` when there
/// is a word in it that is not known, because a guess would be worse than nothing.
fn tidy(text: &str) -> Option<String> {
    use Part::*;
    let c: Vec<char> = text.chars().collect();
    let mut l: Vec<Part> = vec![];
    let mut i = 0;
    while i < c.len() {
        let ch = c[i];
        match ch {
            '"' | '\u{201c}' | '\u{201e}' => {
                let end = (i + 1..c.len()).find(|&j| matches!(c[j], '"' | '\u{201d}' | '\u{201c}'))?;
                l.push(Note(c[i + 1..end].iter().collect()));
                i = end + 1;
            }
            '-' | '\u{2010}'..='\u{2015}' | '~' | '\u{301c}' | '\u{ff5e}' => {
                l.push(Dash);
                i += 1;
            }
            ',' | '&' | '+' | '\u{3001}' | '\u{ff0c}' => {
                l.push(Comma);
                i += 1;
            }
            ';' | '/' | '|' | '\n' => {
                l.push(End);
                i += 1;
            }
            _ if ch.is_ascii_digit() => {
                let number = |i: &mut usize| {
                    let from = *i;
                    while *i < c.len() && c[*i].is_ascii_digit() {
                        *i += 1;
                    }
                    (c[from..*i].iter().collect::<String>().parse::<u32>().ok(), *i - from)
                };
                let (n, long) = number(&mut i);
                let n = n?;
                let rest: String = c[i..(i + 4).min(c.len())].iter().collect::<String>().to_lowercase();
                if n == 24 && rest.starts_with("/7") {
                    l.push(Word("24/7"));
                    i += 2;
                    continue;
                }
                let (mut h, mut m) = if long == 4 { (n / 100, n % 100) } else { (n, 0) };
                if long == 3 || long > 4 {
                    return None;
                }
                let two = |i: usize| {
                    c.get(i).is_some_and(char::is_ascii_digit) && c.get(i + 1).is_some_and(char::is_ascii_digit)
                };
                match c.get(i) {
                    Some(':' | '.' | '\u{ff1a}' | 'h' | 'H') if two(i + 1) => {
                        i += 1;
                        m = number(&mut i).0?;
                    }
                    Some('h' | 'H') => i += 1,
                    Some('\u{6642}' | '\u{70b9}' | '\u{c2dc}') => {
                        i += 1;
                        if two(i) {
                            m = number(&mut i).0?;
                            i += c.get(i).is_some_and(|c| matches!(c, '\u{5206}' | '\u{bd84}')) as usize;
                        }
                    }
                    _ => {}
                }
                // "24 hours", "24h".
                if h == 24 && m == 0 {
                    let after: String = c[i..].iter().collect::<String>().to_lowercase();
                    let word = after.trim_start();
                    if ["hour", "hrs", "stunden", "heures", "horas", "\u{9593}"]
                        .iter()
                        .any(|w| word.starts_with(w))
                        || l.is_empty() && word.is_empty()
                    {
                        l.push(Word("24/7"));
                        i = c.len() - word.chars().skip_while(|c| c.is_alphabetic()).count();
                        continue;
                    }
                }
                let mut j = i;
                while c.get(j).is_some_and(|c| *c == ' ') {
                    j += 1;
                }
                let half: String = c[j..(j + 4).min(c.len())]
                    .iter()
                    .filter(|c| **c != '.' && **c != ' ')
                    .collect::<String>()
                    .to_lowercase();
                let mut pm = None;
                if half.starts_with("am") || half.starts_with("pm") {
                    pm = Some(half.starts_with('p'));
                    let mut letters = 0;
                    while letters < 2 {
                        letters += c[j].is_alphabetic() as u32;
                        j += 1;
                    }
                    i = j + c.get(j).is_some_and(|c| *c == '.') as usize;
                    if h > 12 {
                        // "15:00 pm" is what it is.
                        pm = None;
                    } else {
                        h = h % 12 + if pm == Some(true) { 12 } else { 0 };
                    }
                }
                if h > 28 || m > 59 {
                    return None;
                }
                l.push(Time(h * 60 + m, pm));
            }
            _ if ch.is_alphabetic() || matches!(ch, '\u{900}'..='\u{97f}') => {
                let from = i;
                while i < c.len() && (c[i].is_alphabetic() || c[i] == '\'' || matches!(c[i], '\u{900}'..='\u{97f}')) {
                    i += 1;
                }
                let w: String = c[from..i].iter().collect::<String>().to_lowercase();
                i += c.get(i).is_some_and(|c| *c == '.') as usize;
                let of = |list: &'static [(&'static str, &'static str)]| {
                    list.iter().find(|d| d.1.split(' ').any(|x| x == w)).map(|d| d.0)
                };
                if let Some(d) = of(DAYS) {
                    l.push(Day(d));
                    continue;
                }
                // "mar" is Tuesday in three languages, and March where a month stands.
                if let Some(m) = of(MONTHS) {
                    l.push(Month(m));
                    continue;
                }
                let part = match w.as_str() {
                    "to"
                    | "till"
                    | "til"
                    | "until"
                    | "bis"
                    | "a"
                    | "\u{e0}"
                    | "ate"
                    | "at\u{e9}"
                    | "al"
                    | "do"
                    | "tot"
                    | "\u{434}\u{43e}"
                    | "\u{43f}\u{43e}"
                    | "se"
                    | "through"
                    | "\u{627}\u{644}\u{649}"
                    | "\u{627}\u{644}\u{6cc}" => Dash,
                    "and" | "und" | "et" | "y" | "e" | "\u{438}" | "en" | "i" => Comma,
                    "noon" | "midday" | "mittag" | "midi" | "mediod\u{ed}a" => {
                        // "12 noon" is one time.
                        if matches!(l.last(), Some(Time(720, _))) {
                            l.pop();
                        }
                        Time(720, Some(true))
                    }
                    "midnight" | "mitternacht" | "minuit" | "medianoche" => {
                        if matches!(l.last(), Some(Time(0 | 720 | 1440, _))) {
                            l.pop();
                        }
                        Time(1440, Some(true))
                    }
                    "closed"
                    | "close"
                    | "off"
                    | "geschlossen"
                    | "ferm\u{e9}"
                    | "cerrado"
                    | "chiuso"
                    | "fechado"
                    | "fechada"
                    | "gesloten"
                    | "ruhetag"
                    | "\u{4f11}"
                    | "nieczynne"
                    | "\u{432}\u{44b}\u{445}\u{43e}\u{434}\u{43d}\u{43e}\u{439}"
                    | "\u{43c}\u{435}\u{434}\u{435}"
                    | "band"
                    | "\u{92c}\u{902}\u{926}" => Word("off"),
                    "sunrise" | "sunset" | "dawn" | "dusk" => {
                        Word(["sunrise", "sunset", "dawn", "dusk"].into_iter().find(|x| *x == w)?)
                    }
                    "fajr" | "subuh" => Word(PRAYERS[0]),
                    "dhuhr" | "zuhr" | "zohar" | "dhuhur" => Word(PRAYERS[1]),
                    "asr" => Word(PRAYERS[2]),
                    "maghrib" | "magrib" => Word(PRAYERS[3]),
                    "isha" | "isha'a" | "esha" => Word(PRAYERS[4]),
                    "always" | "nonstop" => Word("24/7"),
                    "open" | "opens" | "hours" | "hrs" | "h" | "uhr" | "o'clock" | "from" | "von" | "de" | "du"
                    | "des" | "das" | "ab" | "\u{441}" | "every" | "each" | "day" | "days" | "all" | "public"
                    | "bank" | "only" | "nur" | "horas" | "heures" | "\u{447}" | "clock" | "ore" | "am" | "le"
                    | "on" | "feira" | "between" => continue,
                    _ => return None,
                };
                l.push(part);
            }
            // Dots, colons, brackets and spaces only part the words.
            _ => i += 1,
        }
    }
    // "9-5pm", "9am-5": the half of the day that is missing.
    for k in 0..l.len().saturating_sub(2) {
        if let (Time(a, x), Dash, Time(b, y)) = (l[k].clone(), l[k + 1].clone(), l[k + 2].clone()) {
            match (x, y) {
                (None, Some(true)) if a < 720 && a + 720 < b && a < 6 * 60 => l[k] = Time(a + 720, y),
                (Some(_), None) if b <= 720 && b <= a => l[k + 2] = Time(b + 720, Some(true)),
                _ => {}
            }
        }
    }
    let mut out = String::new();
    let mut before: Option<Part> = None;
    let mut k = 0;
    let clock = |t: u32| format!("{:02}:{:02}", t / 60, t % 60);
    let is_time = |p: &Option<Part>| matches!(p, Some(Time(..) | Word(_) | Note(_)));
    while k < l.len() {
        let p = l[k].clone();
        match &p {
            Dash => {
                // Only between two of one sort.
                let next = l.get(k + 1);
                let fits = matches!(
                    (&before, next),
                    (Some(Day(_)), Some(Day(_))) | (Some(Month(_)), Some(Month(_)))
                ) || matches!(before, Some(Time(..) | Word(_))) && matches!(next, Some(Time(..) | Word(_)));
                if fits {
                    out.push('-');
                } else {
                    k += 1;
                    continue;
                }
            }
            Comma => {
                let next = l[k + 1..].iter().find(|p| !matches!(p, Comma | Dash));
                match (&before, next) {
                    (Some(Day(_)), Some(Day(_))) | (Some(Time(..)), Some(Time(..))) => out.push(','),
                    _ => {
                        k += 1;
                        continue;
                    }
                }
            }
            End => {
                k += 1;
                // "Mo/We/Fr" is a list of days, and "12:00-14:00 / 18:00-22:00" one of times.
                let next = l.get(k);
                match (&before, next) {
                    (Some(Day(_)), Some(Day(_))) | (Some(Time(..)), Some(Time(..))) => {
                        out.push(',');
                        before = Some(Comma);
                    }
                    _ => {}
                }
                continue;
            }
            Day(d) => {
                if is_time(&before) {
                    out.push_str(", ");
                } else if matches!(before, Some(Day(_))) {
                    out.push(',');
                } else if matches!(before, Some(Month(_))) {
                    out.push(' ');
                }
                // A day that stands for several cannot be the end of a span.
                if matches!(before, Some(Dash)) && d.contains('-') {
                    return None;
                }
                out.push_str(d);
            }
            Month(m) => {
                if is_time(&before) {
                    out.push_str("; ");
                }
                out.push_str(m);
            }
            Time(t, _) => {
                match before {
                    Some(Day(_) | Month(_)) => out.push(' '),
                    Some(Time(..) | Word(_)) => out.push(','),
                    _ => {}
                }
                let mut t = *t;
                // A time that ends at 0 ends at the end of the day.
                if t == 0 && matches!(before, Some(Dash)) {
                    t = 1440;
                }
                out.push_str(&clock(t));
            }
            Word(w) => {
                match before {
                    Some(Day(_) | Month(_) | Word(_)) => out.push(' '),
                    Some(Time(..)) => out.push_str(", "),
                    _ => {}
                }
                out.push_str(w);
            }
            Note(n) => {
                if matches!(before, Some(Dash | Comma)) {
                    out.pop();
                }
                out.push_str(&format!(" \"{n}\""));
            }
        }
        before = Some(p);
        k += 1;
    }
    // Only days, or only one time: that says nothing.
    let says = l.iter().any(|p| matches!(p, Word(_) | Note(_)))
        || l.windows(3).any(|w| matches!(w, [Time(..), Dash, Time(..)]));
    says.then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::days;
    use crate::testing::file;

    const DELHI: Point = (77.2167, 28.6315);
    const BERLIN: Point = (13.4, 52.52);

    /// A moment by the clock of a place.
    fn clock(at: Point, (y, m, d): (i64, u32, u32), h: i64, min: i64) -> i64 {
        crate::zones::midnight(at, days(y, m, d)) + h * 3600 + min * 60
    }

    fn delhi(m: u32, d: u32, h: i64, min: i64) -> i64 {
        clock(DELHI, (2026, m, d), h, min)
    }

    #[test]
    fn open_until_and_from() {
        let h = Hours::read("Mo-Sa 10:45-19:45", DELHI).unwrap();
        // 24 December 2026 is a Thursday.
        let n = h.now(delhi(12, 24, 19, 30));
        assert_eq!((n.open, n.until), (Open::Yes, Some(delhi(12, 24, 19, 45))));
        let n = h.now(delhi(12, 26, 20, 0));
        assert_eq!((n.open, n.until), (Open::No, Some(delhi(12, 28, 10, 45))));
        let n = Hours::read("24/7", DELHI).unwrap().now(delhi(12, 24, 3, 0));
        assert_eq!((n.open, n.until, n.holiday), (Open::Yes, None, None));
        assert!(Hours::read("ask the owner please", DELHI).is_err());
    }

    /// Texts from OpenStreetMap, taken from all over the planet file of 14 December 2026.
    #[test]
    fn three_hundred_real_texts() {
        let text = std::fs::read_to_string(file("hours.tsv")).unwrap();
        let mut n = 0;
        for l in text.lines() {
            let c: Vec<&str> = l.splitn(3, '\t').collect();
            let at: Point = (c[0].parse().unwrap(), c[1].parse().unwrap());
            let h = Hours::read(c[2], at).unwrap_or_else(|e| panic!("{l}: {e}"));
            n += 1;
            let day = days(2027, 3, 1) + n * 7 % 365;
            let from = crate::zones::midnight(at, day);
            // What `now` says must agree with itself and with the list of days.
            let list = h.days(day - 1, 3);
            for i in 0..24 {
                let t = from + i * 3600 + 1200;
                let now = h.now(t);
                assert_eq!(h.is_open(t), now.open, "{l}");
                if let Some(u) = now.until {
                    assert!(u > t, "{l}");
                    assert_eq!(h.is_open(u - 1), now.open, "{l} {t} {u}");
                    let after = h.now(u);
                    assert!(after.open != now.open || after.note != now.note, "{l} {t} {u}");
                }
                let mut spans = list.iter().flat_map(|d| &d.spans);
                let listed = spans.any(|s| s.0 <= t && t < s.1);
                assert_eq!(listed, now.open != Open::No, "{l} {i} {list:?}");
            }
        }
        assert_eq!(n, 300);
    }

    #[test]
    fn as_people_write() {
        for (theirs, ours) in [
            ("9am-5pm", "09:00-17:00"),
            ("9-5pm", "09:00-17:00"),
            ("Mon-Fri 9.30am to 6 p.m.", "Mo-Fr 09:30-18:00"),
            ("Monday to Saturday: 10:00 \u{2013} 21:00", "Mo-Sa 10:00-21:00"),
            ("24 hours", "24/7"),
            ("Open 24 hours", "24/7"),
            ("24h", "24/7"),
            ("Daily 6am-midnight", "Mo-Su 06:00-24:00"),
            ("Mo-Fr 08:00-18:00,Sa 10:00-14:00", "Mo-Fr 08:00-18:00, Sa 10:00-14:00"),
            ("Lundi au", ""),
            ("Lun-Ven 8h30-12h30, 14h-18h", "Mo-Fr 08:30-12:30,14:00-18:00"),
            (
                "Mo-Fr 08:00-18:00 ||\"nach Vereinbarung\"",
                "Mo-Fr 08:00-18:00 \"nach Vereinbarung\"",
            ),
            (
                "\u{41f}\u{43d}-\u{41f}\u{442} 9:00-18:00, \u{421}\u{431} 10:00-14:00",
                "Mo-Fr 09:00-18:00, Sa 10:00-14:00",
            ),
            ("Sunday closed, Mon-Sat 10-19", "Su off, Mo-Sa 10:00-19:00"),
            ("fajr-isha", "{fajr}-{isha}"),
            ("call us", ""),
            ("99:99", ""),
            ("Mo-Fr", ""),
        ] {
            assert_eq!(tidy(theirs).unwrap_or_default(), ours, "{theirs}");
        }
        let mut d = crate::testing::Dice(3);
        let letters: Vec<char> = "Mo-Fr 09:30,;pmh24/7\"am \u{6708}\u{915}to{}[]+".chars().collect();
        for _ in 0..20_000 {
            let s: String = (0..d.below(24))
                .map(|_| letters[d.below(letters.len() as u64) as usize])
                .collect();
            if let Some(t) = tidy(&s) {
                assert!(t.len() < 400);
            }
        }
    }

    #[test]
    fn lunch_midnight_weeks_and_the_sun() {
        let h = Hours::read("Mo-Fr 09:00-13:00,14:00-18:00; Fr-Sa 20:00-02:00", BERLIN).unwrap();
        // Friday, 11 December 2026.
        let at = |d, h, m| clock(BERLIN, (2026, 12, d), h, m);
        assert_eq!(h.now(at(10, 13, 20)).until, Some(at(10, 14, 0)));
        assert_eq!(
            h.now(at(12, 1, 30)),
            Now {
                open: Open::Yes,
                until: Some(at(12, 2, 0)),
                note: "".into(),
                holiday: None
            }
        );
        // Even weeks only: 10 December is in week 50.
        let h = Hours::read("week 02-52/2 Th 10:00-12:00", BERLIN).unwrap();
        assert_eq!(
            (h.is_open(at(10, 11, 0)), h.is_open(at(17, 11, 0))),
            (Open::Yes, Open::No)
        );
        let h = Hours::read("sunrise-sunset", DELHI).unwrap();
        let day = h.now(delhi(12, 24, 12, 0));
        // 17:30 in Delhi on that day.
        assert!((day.until.unwrap() - delhi(12, 24, 17, 30)).abs() < 180);
        // The night when the clock goes forward has 23 hours, and nine is still nine.
        let h = Hours::read("Mo-Su 09:00-17:00", BERLIN).unwrap();
        let d = &h.days(days(2027, 3, 28), 1)[0];
        assert_eq!(d.spans[0].0, clock(BERLIN, (2027, 3, 28), 8, 0));
        assert_eq!(h.now(clock(BERLIN, (2027, 3, 27), 20, 0)).until, Some(d.spans[0].0));
    }

    #[test]
    fn holidays_change_the_answer() {
        let h = Hours::read("Mo-Sa 09:00-18:00; PH off", BERLIN).unwrap();
        // The third of October 2028 is a Tuesday.
        let n = h.now(clock(BERLIN, (2028, 10, 3), 12, 0));
        assert_eq!((n.open, n.holiday), (Open::No, Some(true)));
        // Diwali of 2027 is a Friday, and each state has its own list.
        let h = Hours::read("Mo-Sa 09:00-18:00; PH off", DELHI).unwrap();
        let n = h.now(clock(DELHI, (2027, 10, 29), 12, 0));
        assert_eq!((n.open, n.holiday), (Open::Maybe, Some(false)));
        let n = h.now(clock(DELHI, (2027, 1, 26), 12, 0));
        assert_eq!((n.open, n.holiday), (Open::No, Some(true)));
        // Silent about holidays: open by its text, and the app can still say that it is one.
        let h = Hours::read("Mo-Sa 09:00-18:00", DELHI).unwrap();
        let n = h.now(clock(DELHI, (2027, 1, 26), 12, 0));
        assert_eq!((n.open, n.holiday), (Open::Yes, Some(true)));
    }

    #[test]
    fn prayer_times_move_with_the_days() {
        let h = Hours::read("Fajr - Isha", DELHI).unwrap();
        let (noon, night) = (h.now(delhi(12, 24, 12, 0)), h.now(delhi(12, 24, 23, 0)));
        let p = prayers(DELHI, days(2026, 12, 24), Method::of_country("IN"));
        assert_eq!(noon.open, Open::Yes);
        assert!((noon.until.unwrap() - p.isha.unwrap()).abs() < 60);
        let next = prayers(DELHI, days(2026, 12, 25), Method::of_country("IN"));
        assert_eq!(night.open, Open::No);
        assert!((night.until.unwrap() - next.fajr.unwrap()).abs() < 60);
        let summer = h.now(delhi(6, 21, 12, 0)).until.unwrap();
        assert!(summer - delhi(6, 21, 12, 0) > noon.until.unwrap() - delhi(12, 24, 12, 0) + 3600);
    }

    #[test]
    fn what_to_say_before_somebody_goes() {
        let h = Hours::read("Mo-Su 09:30-17:30", DELHI).unwrap();
        let at = |h, m| delhi(12, 24, h, m);
        // "Closes at 17:30, you arrive at 17:41."
        assert_eq!(
            h.advice(at(17, 10), at(17, 41)),
            Advice::Late {
                closed: at(17, 30),
                minutes: 11,
                opens: Some(delhi(12, 25, 9, 30))
            }
        );
        assert_eq!(
            h.advice(at(16, 50), at(17, 10)),
            Advice::Tight {
                closes: at(17, 30),
                minutes: 20
            }
        );
        assert_eq!(h.advice(at(12, 0), at(12, 30)), Advice::Fine);
        assert_eq!(
            h.advice(at(8, 0), at(9, 0)),
            Advice::Early {
                opens: at(9, 30),
                minutes: 30
            }
        );
        assert_eq!(
            h.advice(at(20, 0), at(21, 0)),
            Advice::Closed {
                opens: Some(delhi(12, 25, 9, 30))
            }
        );
        // Closed and open again on the way.
        let lunch = Hours::read("09:00-12:00,14:00-16:00", DELHI).unwrap();
        assert_eq!(
            lunch.advice(at(11, 0), at(16, 30)),
            Advice::Late {
                closed: at(16, 0),
                minutes: 30,
                opens: Some(delhi(12, 25, 9, 0))
            }
        );
        for t in [
            "\"30 minutes before first screening\"",
            "Mo-Fr 17:00-23:00; Sa,Su \"half an hour before the first film\"",
        ] {
            let h = Hours::read(t, DELHI).unwrap();
            assert_eq!(h.is_open(delhi(12, 26, 3, 0)), Open::Maybe, "{t}"); // a Saturday
        }
        let film = Hours::read("Mo-Fr 17:00+; Sa,Su \"before the first film\"", DELHI).unwrap();
        assert_ne!(film.is_open(delhi(12, 25, 11, 0)), Open::Yes);
        assert_eq!(
            Hours::read("24/7 \"ring the bell\"", DELHI).unwrap().is_open(at(3, 0)),
            Open::Yes
        );
        let maybe = Hours::read("\"by appointment\"", DELHI).unwrap();
        assert_eq!(maybe.advice(at(11, 0), at(12, 0)), Advice::Unknown);
    }

    #[test]
    fn arrival_in_another_time_zone() {
        // A flight from Delhi at 18:00 that lands in London at 22:30 there, which is 4:00 in Delhi.
        let london = (-0.1276, 51.5072);
        let h = Hours::read("Mo-Su 07:00-23:00", london).unwrap();
        let land = clock(london, (2026, 12, 24), 22, 30);
        assert_eq!(land, delhi(12, 25, 4, 0));
        assert_eq!(
            h.advice(delhi(12, 24, 18, 0), land),
            Advice::Tight {
                closes: land + 1800,
                minutes: 30
            }
        );
    }
}
