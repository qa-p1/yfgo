//! The timetable of a region in one small file, `times.yft`, and what is read from it.
//!
//! The file: `YFTIMES1`, then one block of zstd with all lists, one after the other. Numbers take as many bytes as they need.
use crate::{Error, Point, Result};
use serde::{Deserialize, Serialize};
use std::io::{Read, Write};
use std::path::Path;

pub const NONE: u32 = u32::MAX;
const MAGIC: &[u8; 8] = b"YFTIMES1";

/// What somebody rides in.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Class {
    Tram,
    Metro,
    Train,
    #[default]
    Bus,
    Ferry,
    Cable,
    Other,
}

impl Class {
    /// From the numbers of GTFS, also the long ones.
    pub fn of(kind: u16) -> Self {
        match kind {
            0 | 900..=999 => Class::Tram,
            1 | 400..=499 => Class::Metro,
            2 | 12 | 100..=199 | 300..=399 => Class::Train,
            3 | 11 | 200..=299 | 700..=899 => Class::Bus,
            4 | 1000..=1099 | 1200..=1299 => Class::Ferry,
            5..=7 | 1300..=1499 => Class::Cable,
            _ => Class::Other,
        }
    }
    fn from(n: u32) -> Self {
        [
            Class::Tram,
            Class::Metro,
            Class::Train,
            Class::Bus,
            Class::Ferry,
            Class::Cable,
        ]
        .get(n as usize)
        .copied()
        .unwrap_or(Class::Other)
    }
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct Stop {
    pub id: String,
    pub name: String,
    /// The platform, or the number of an exit.
    pub code: String,
    pub at: Point,
    /// The station that it belongs to.
    pub parent: u32,
    /// 0 a place to get on, 1 a station, 2 an entrance.
    pub kind: u8,
    pub zone: String,
    /// 0 not known, 1 wheels can get on, 2 they cannot.
    pub wheels: u8,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct Line {
    pub id: String,
    pub short: String,
    pub long: String,
    /// Red, green, blue, or [`NONE`].
    pub colour: u32,
    pub class: Class,
    pub agency: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Trip {
    /// Seconds of the day when it leaves the first stop. Can be more than a day.
    pub start: u32,
    pub profile: u32,
    pub service: u32,
    pub sign: u32,
    /// Not a real minute: it comes about every so many minutes. 0 for a real timetable.
    pub about: u16,
    pub wheels: u8,
}

/// Trips that stop at the same places, in the order of time. None overtakes another.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct Pattern {
    pub line: u32,
    pub stops: Vec<u32>,
    /// For each stop: 1 when nobody may get on, 2 when nobody may get off.
    pub no: Vec<u8>,
    pub trips: Vec<Trip>,
    pub shape: Vec<Point>,
    /// At which point of the shape each stop is.
    pub shape_at: Vec<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Walk {
    pub to: u32,
    pub seconds: u32,
    pub metres: u32,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct Fare {
    pub price: f64,
    pub currency: String,
    pub changes: u8,
    pub seconds: u32,
    /// (line, zone where it starts, zone where it ends, zone that is passed), each empty for any.
    pub rules: Vec<(u32, String, String, String)>,
}

/// One published timetable.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct Feed {
    pub zone: String,
    pub agencies: Vec<String>,
    pub stops: Vec<Stop>,
    pub lines: Vec<Line>,
    pub signs: Vec<String>,
    /// Days since 1970 of the first bit in `days`.
    pub first_day: i32,
    /// For each service one bit for each day.
    pub days: Vec<Vec<u8>>,
    /// Seconds from the start: when it comes to each stop and when it goes.
    pub profiles: Vec<Vec<(u32, u32)>>,
    pub patterns: Vec<Pattern>,
    pub walks: Vec<Vec<Walk>>,
    /// Seconds that a change needs at the same stop.
    pub changes: Vec<u32>,
    pub fares: Vec<Fare>,
}

impl Feed {
    /// The last day that the timetable knows.
    pub fn last_day(&self) -> i64 {
        let one = |d: &Vec<u8>| (0..d.len() * 8).rev().find(|i| d[i / 8] >> (i % 8) & 1 == 1);
        self.first_day as i64 + self.days.iter().filter_map(one).max().unwrap_or(0) as i64
    }
}

#[derive(Default)]
struct Pen(Vec<u8>);

impl Pen {
    fn n(&mut self, v: impl Into<u64>) {
        let mut v = v.into();
        while v > 127 {
            self.0.push(v as u8 | 128);
            v >>= 7;
        }
        self.0.push(v as u8);
    }
    /// A number that can be less than 0.
    fn d(&mut self, v: i64) {
        self.n(((v << 1) ^ (v >> 63)) as u64);
    }
    fn s(&mut self, t: &str) {
        self.n(t.len() as u64);
        self.0.extend(t.as_bytes());
    }
    fn f(&mut self, v: f64) {
        self.0.extend(v.to_le_bytes());
    }
    fn line(&mut self, l: &[Point]) {
        self.n(l.len() as u64);
        let (mut x, mut y) = (0, 0);
        for p in l {
            let (a, b) = ((p.0 * 1e5).round() as i64, (p.1 * 1e5).round() as i64);
            self.d(a - x);
            self.d(b - y);
            (x, y) = (a, b);
        }
    }
}

struct Eye<'a>(&'a [u8]);

fn short() -> Error {
    Error::Broken("a timetable is cut off".into())
}

impl Eye<'_> {
    fn n(&mut self) -> Result<u64> {
        let mut v = 0u64;
        for i in 0..10 {
            let (&b, rest) = self.0.split_first().ok_or_else(short)?;
            self.0 = rest;
            v |= ((b & 127) as u64) << (7 * i);
            if b < 128 {
                return Ok(v);
            }
        }
        Err(short())
    }
    fn u(&mut self) -> Result<u32> {
        u32::try_from(self.n()?).map_err(|_| short())
    }
    fn d(&mut self) -> Result<i64> {
        let v = self.n()?;
        Ok((v >> 1) as i64 ^ -((v & 1) as i64))
    }
    fn bytes(&mut self, n: usize) -> Result<&[u8]> {
        if n > self.0.len() {
            return Err(short());
        }
        let (a, b) = self.0.split_at(n);
        self.0 = b;
        Ok(a)
    }
    fn s(&mut self) -> Result<String> {
        let n = self.n()? as usize;
        Ok(String::from_utf8_lossy(self.bytes(n)?).into_owned())
    }
    fn f(&mut self) -> Result<f64> {
        let b = self.bytes(8)?;
        Ok(f64::from_le_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]]))
    }
    /// A list. Each entry takes at least one byte, so a wrong count cannot ask for all the memory.
    fn list<T>(&mut self, mut one: impl FnMut(&mut Self) -> Result<T>) -> Result<Vec<T>> {
        let n = self.n()? as usize;
        if n > self.0.len() {
            return Err(short());
        }
        let mut out = Vec::with_capacity(n.min(1 << 16));
        for _ in 0..n {
            out.push(one(self)?);
        }
        Ok(out)
    }
    fn line(&mut self) -> Result<Vec<Point>> {
        let (mut x, mut y) = (0i64, 0i64);
        self.list(|e| {
            x = x.wrapping_add(e.d()?);
            y = y.wrapping_add(e.d()?);
            Ok((x as f64 / 1e5, y as f64 / 1e5))
        })
    }
}

/// Writes timetables into one file.
pub fn write(feeds: &[Feed], to: &Path) -> Result<u64> {
    let mut p = Pen::default();
    p.n(feeds.len() as u64);
    for f in feeds {
        p.s(&f.zone);
        p.n(f.agencies.len() as u64);
        f.agencies.iter().for_each(|a| p.s(a));
        p.n(f.stops.len() as u64);
        for s in &f.stops {
            p.s(&s.id);
            p.s(&s.name);
            p.s(&s.code);
            let at = if s.at.0.is_finite() && s.at.1.is_finite() {
                s.at
            } else {
                (999.0, 0.0)
            };
            p.d((at.0 * 1e6).round() as i64);
            p.d((at.1 * 1e6).round() as i64);
            p.n(s.parent.wrapping_add(1));
            p.n(s.kind);
            p.s(&s.zone);
            p.n(s.wheels);
        }
        p.n(f.lines.len() as u64);
        for l in &f.lines {
            p.s(&l.id);
            p.s(&l.short);
            p.s(&l.long);
            p.n(l.colour.wrapping_add(1));
            p.n(l.class as u32);
            p.n(l.agency.wrapping_add(1));
        }
        p.n(f.signs.len() as u64);
        f.signs.iter().for_each(|s| p.s(s));
        p.d(f.first_day as i64);
        p.n(f.days.len() as u64);
        for d in &f.days {
            p.n(d.len() as u64);
            p.0.extend(d);
        }
        p.n(f.profiles.len() as u64);
        for l in &f.profiles {
            p.n(l.len() as u64);
            let mut last = 0;
            for &(a, b) in l {
                p.n(a.saturating_sub(last));
                p.n(b.saturating_sub(a));
                last = b;
            }
        }
        p.n(f.patterns.len() as u64);
        for t in &f.patterns {
            p.n(t.line);
            p.n(t.stops.len() as u64);
            for (s, no) in t.stops.iter().zip(&t.no) {
                p.n(*s);
                p.n(*no);
            }
            p.n(t.trips.len() as u64);
            let mut last = 0;
            for x in &t.trips {
                p.n(x.start - last);
                last = x.start;
                p.n(x.profile);
                p.n(x.service);
                p.n(x.sign);
                p.n(x.about);
                p.n(x.wheels);
            }
            p.line(&t.shape);
            p.n(t.shape_at.len() as u64);
            t.shape_at.iter().for_each(|&i| p.n(i));
        }
        p.n(f.walks.len() as u64);
        for l in &f.walks {
            p.n(l.len() as u64);
            for w in l {
                p.n(w.to);
                p.n(w.seconds);
                p.n(w.metres);
            }
        }
        p.n(f.changes.len() as u64);
        f.changes.iter().for_each(|&c| p.n(c));
        p.n(f.fares.len() as u64);
        for x in &f.fares {
            p.f(x.price);
            p.s(&x.currency);
            p.n(x.changes);
            p.n(x.seconds);
            p.n(x.rules.len() as u64);
            for (l, a, b, c) in &x.rules {
                p.n(l.wrapping_add(1));
                p.s(a);
                p.s(b);
                p.s(c);
            }
        }
    }
    let packed = zstd::encode_all(p.0.as_slice(), 12)?;
    let part = to.with_extension("part");
    let mut file = std::fs::File::create(&part)?;
    file.write_all(MAGIC)?;
    file.write_all(&packed)?;
    file.sync_all()?;
    std::fs::rename(&part, to)?;
    Ok(packed.len() as u64 + 8)
}

/// Not more than this is unpacked.
const MOST: u64 = 2 << 30;

pub fn read(path: &Path) -> Result<Vec<Feed>> {
    let raw = std::fs::read(path)?;
    let body = raw
        .strip_prefix(MAGIC)
        .ok_or_else(|| Error::Broken("not a timetable of yfgo".into()))?;
    let mut data = vec![];
    zstd::stream::read::Decoder::new(body)?
        .take(MOST)
        .read_to_end(&mut data)?;
    let mut e = Eye(&data);
    e.list(|e| {
        let f = feed(e)?;
        check(&f)?;
        Ok(f)
    })
}

fn feed(e: &mut Eye) -> Result<Feed> {
    Ok(Feed {
        zone: e.s()?,
        agencies: e.list(Eye::s)?,
        stops: e.list(|e| {
            Ok(Stop {
                id: e.s()?,
                name: e.s()?,
                code: e.s()?,
                at: {
                    let at = (e.d()? as f64 / 1e6, e.d()? as f64 / 1e6);
                    if at.0.abs() <= 180.0 && at.1.abs() <= 90.0 {
                        at
                    } else {
                        (f64::NAN, f64::NAN)
                    }
                },
                parent: e.u()?.wrapping_sub(1),
                kind: e.u()? as u8,
                zone: e.s()?,
                wheels: e.u()? as u8,
            })
        })?,
        lines: e.list(|e| {
            Ok(Line {
                id: e.s()?,
                short: e.s()?,
                long: e.s()?,
                colour: e.u()?.wrapping_sub(1),
                class: Class::from(e.u()?),
                agency: e.u()?.wrapping_sub(1),
            })
        })?,
        signs: e.list(Eye::s)?,
        first_day: e.d()? as i32,
        days: e.list(|e| {
            let n = e.n()? as usize;
            Ok(e.bytes(n)?.to_vec())
        })?,
        profiles: e.list(|e| {
            let mut last = 0u32;
            e.list(|e| {
                let a = last.saturating_add(e.u()?);
                last = a.saturating_add(e.u()?);
                Ok((a, last))
            })
        })?,
        patterns: e.list(|e| {
            let line = e.u()?;
            let (stops, no) = e.list(|e| Ok((e.u()?, e.u()? as u8)))?.into_iter().unzip();
            let mut last = 0u32;
            Ok(Pattern {
                line,
                stops,
                no,
                trips: e.list(|e| {
                    last = last.saturating_add(e.u()?);
                    Ok(Trip {
                        start: last,
                        profile: e.u()?,
                        service: e.u()?,
                        sign: e.u()?,
                        about: e.u()? as u16,
                        wheels: e.u()? as u8,
                    })
                })?,
                shape: e.line()?,
                shape_at: e.list(Eye::u)?,
            })
        })?,
        walks: e.list(|e| {
            e.list(|e| {
                Ok(Walk {
                    to: e.u()?,
                    seconds: e.u()?,
                    metres: e.u()?,
                })
            })
        })?,
        changes: e.list(Eye::u)?,
        fares: e.list(|e| {
            Ok(Fare {
                price: e.f()?,
                currency: e.s()?,
                changes: e.u()? as u8,
                seconds: e.u()?,
                rules: e.list(|e| Ok((e.u()?.wrapping_sub(1), e.s()?, e.s()?, e.s()?)))?,
            })
        })?,
    })
}

/// Every number points to something that is there, so that nothing has to be asked later.
fn check(f: &Feed) -> Result<()> {
    let n = f.stops.len();
    let far = |s: u32| s as usize >= n;
    let long = |t: &Trip| f.profiles.get(t.profile as usize).map(Vec::len);
    let bad = f.patterns.iter().any(|p| {
        p.line as usize >= f.lines.len()
            || p.stops.len() < 2
            || p.stops.iter().any(|&s| far(s) || !f.stops[s as usize].at.0.is_finite())
            || p.trips.iter().any(|t| {
                long(t) != Some(p.stops.len())
                    || t.service as usize >= f.days.len()
                    || t.sign as usize >= f.signs.len()
                    || t.start > 40_000_000
            })
            || !(p.shape_at.is_empty() || p.shape_at.len() == p.stops.len())
            || p.shape_at.iter().any(|&i| i as usize >= p.shape.len())
            || p.shape_at.windows(2).any(|w| w[0] > w[1])
    }) || f.stops.iter().any(|s| s.parent != NONE && far(s.parent))
        || f.walks.len() != n
        || f.changes.len() != n
        || f.walks.iter().flatten().any(|w| far(w.to))
        || f.profiles.iter().flatten().any(|t| t.1 > 40_000_000)
        || super::zone::Zone::named(&f.zone).is_none();
    if bad {
        return Err(Error::Broken(
            "a timetable points to something that is not in it".into(),
        ));
    }
    Ok(())
}
