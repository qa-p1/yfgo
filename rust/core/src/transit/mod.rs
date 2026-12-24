//! Metro, bus and train without internet: the timetables of a city in one small file, and trips from door to door with it.
mod door;
mod gtfs;
mod lines;
mod plan;
mod times;
mod zip;
mod zone;

pub use lines::{NetLine, NetStop};
pub use plan::{Care, Leave, Part, Ride, RideStop, RideWish, Runs, Station, Vehicle};
pub use times::Class;
pub use zone::Zone;

use crate::{Error, Point, Result};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use times::{Feed, NONE};

/// Reads published timetables (GTFS files) and writes one `times.yft`. With `within`, only lines that stop inside one of the
/// shapes are kept. A file that is damaged is told by its number and does not stop the others.
pub fn make_times(files: &[&[u8]], within: &[Vec<Point>], to: &Path) -> Result<Vec<(usize, Error)>> {
    let mut feeds = vec![];
    let mut bad = vec![];
    for (i, f) in files.iter().enumerate() {
        match gtfs::read(f) {
            Ok(mut f) => {
                if !within.is_empty() {
                    keep(&mut f, within);
                }
                if !f.patterns.is_empty() {
                    feeds.push(f);
                }
            }
            Err(e) => bad.push((i, e)),
        }
    }
    if feeds.is_empty() {
        return Err(bad
            .pop()
            .map_or_else(|| Error::Nothing("no timetable for this region".into()), |b| b.1));
    }
    times::write(&feeds, to)?;
    Ok(bad)
}

fn keep(f: &mut Feed, within: &[Vec<Point>]) {
    let blocks: Vec<_> = within
        .iter()
        .filter_map(|r| crate::route::cost::Block::new(r))
        .collect();
    let inside: Vec<bool> = f.stops.iter().map(|s| blocks.iter().any(|b| b.has(s.at))).collect();
    f.patterns.retain(|p| p.stops.iter().any(|&s| inside[s as usize]));
}

/// The timetables of all saved regions, joined to one net: a bus of one file waits near the metro of another.
#[derive(Default)]
pub struct Times {
    feed: Feed,
    zones: Vec<Zone>,
    /// For each line the file it is from.
    line_feed: Vec<u32>,
    /// For each service the day of its first bit.
    first_day: Vec<i32>,
    /// For each fare the file it is from.
    fare_feed: Vec<u32>,
    /// For each stop: the patterns that stop there, and the number of the stop in them.
    at: Vec<Vec<(u32, u32)>>,
    /// Stops that are used, by small squares.
    squares: HashMap<(i32, i32), Vec<u32>>,
    /// The entrances of each station.
    doors: HashMap<u32, Vec<u32>>,
    /// The platforms of each station.
    platforms: HashMap<u32, Vec<u32>>,
    last_day: Vec<i64>,
}

const SQUARE: f64 = 0.01;

fn square(p: Point) -> (i32, i32) {
    ((p.0 / SQUARE).floor() as i32, (p.1 / SQUARE).floor() as i32)
}

impl Times {
    /// Opens `times.yft` files.
    pub fn open(files: &[PathBuf]) -> Result<Self> {
        let mut feeds = vec![];
        for f in files {
            feeds.extend(times::read(f)?);
        }
        Self::join(feeds)
    }

    /// Published timetables without making a file first.
    pub fn read(files: &[&[u8]]) -> Result<Self> {
        Self::join(files.iter().map(|f| gtfs::read(f)).collect::<Result<Vec<_>>>()?)
    }

    fn join(feeds: Vec<Feed>) -> Result<Self> {
        let mut me = Self::default();
        let many = feeds.len() > 1;
        for (n, f) in feeds.into_iter().enumerate() {
            let zone = Zone::named(&f.zone).ok_or_else(|| Error::Broken("a time zone that is not known".into()))?;
            me.zones.push(zone);
            me.last_day.push(f.last_day());
            let a = &mut me.feed;
            let plus = |v: u32, by: usize| if v == NONE { NONE } else { v + by as u32 };
            let (stops, lines, signs, services, profiles, agencies) = (
                a.stops.len(),
                a.lines.len(),
                a.signs.len(),
                a.days.len(),
                a.profiles.len(),
                a.agencies.len(),
            );
            me.line_feed.extend(f.lines.iter().map(|_| n as u32));
            me.first_day.extend(f.days.iter().map(|_| f.first_day));
            me.fare_feed.extend(f.fares.iter().map(|_| n as u32));
            a.agencies.extend(f.agencies);
            a.stops.extend(f.stops.into_iter().map(|mut s| {
                s.parent = plus(s.parent, stops);
                s
            }));
            a.lines.extend(f.lines.into_iter().map(|mut l| {
                l.agency = plus(l.agency, agencies);
                l
            }));
            a.signs.extend(f.signs);
            a.days.extend(f.days);
            a.profiles.extend(f.profiles);
            a.patterns.extend(f.patterns.into_iter().map(|mut p| {
                p.line = plus(p.line, lines);
                p.stops.iter_mut().for_each(|s| *s = plus(*s, stops));
                for t in &mut p.trips {
                    t.profile = plus(t.profile, profiles);
                    t.service = plus(t.service, services);
                    t.sign = plus(t.sign, signs);
                }
                p
            }));
            a.walks.extend(f.walks.into_iter().map(|mut l| {
                l.iter_mut().for_each(|w| w.to = plus(w.to, stops));
                l
            }));
            a.changes.extend(f.changes);
            a.fares.extend(f.fares.into_iter().map(|mut x| {
                x.rules.iter_mut().for_each(|r| r.0 = plus(r.0, lines));
                x
            }));
        }
        me.at = vec![vec![]; me.feed.stops.len()];
        for (i, p) in me.feed.patterns.iter().enumerate() {
            for (k, &s) in p.stops.iter().enumerate() {
                me.at[s as usize].push((i as u32, k as u32));
            }
        }
        for (i, s) in me.feed.stops.iter().enumerate() {
            if !me.at[i].is_empty() {
                me.squares.entry(square(s.at)).or_default().push(i as u32);
                if s.parent != NONE {
                    me.platforms.entry(s.parent).or_default().push(i as u32);
                }
            } else if s.kind == 2 && s.parent != NONE {
                me.doors.entry(s.parent).or_default().push(i as u32);
            }
        }
        if many {
            me.walks_between();
        }
        Ok(me)
    }

    /// Walks between the stops of different files.
    fn walks_between(&mut self) {
        let feed_of = |me: &Self, s: u32| {
            me.at[s as usize]
                .first()
                .map(|p| me.line_feed[me.feed.patterns[p.0 as usize].line as usize])
        };
        for i in 0..self.feed.stops.len() as u32 {
            if self.at[i as usize].is_empty() {
                continue;
            }
            let mine = feed_of(self, i);
            let near = self.near(self.feed.stops[i as usize].at, 400.0);
            for (d, j) in near.into_iter().filter(|n| n.1 != i).take(40) {
                if feed_of(self, j) != mine {
                    let far = d * gtfs::DETOUR;
                    self.feed.walks[i as usize].push(times::Walk {
                        to: j,
                        seconds: (far / gtfs::SPEED + 60.0) as u32,
                        metres: far as u32,
                    });
                }
            }
        }
    }

    /// Stops within some metres of a point: (metres, stop).
    fn near(&self, p: Point, metres: f64) -> Vec<(f64, u32)> {
        if !(p.0.is_finite() && p.1.is_finite()) {
            return vec![];
        }
        let (x, y) = square(p);
        let dy = (metres / 111_000.0 / SQUARE).ceil() as i32;
        let dx = (metres / 111_000.0 / p.1.to_radians().cos().max(0.05) / SQUARE).ceil() as i32;
        let mut out = vec![];
        for i in x - dx..=x + dx {
            for j in y - dy..=y + dy {
                for &s in self.squares.get(&(i, j)).map(Vec::as_slice).unwrap_or_default() {
                    let d = crate::metres(p, self.feed.stops[s as usize].at);
                    if d <= metres {
                        out.push((d, s));
                    }
                }
            }
        }
        out.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        out
    }

    fn zone_of(&self, line: u32) -> usize {
        self.line_feed[line as usize] as usize
    }

    fn runs(&self, service: u32, day: i64) -> bool {
        let i = day - self.first_day[service as usize] as i64;
        let d = &self.feed.days[service as usize];
        i >= 0 && d.get(i as usize / 8).is_some_and(|b| b >> (i % 8) & 1 == 1)
    }

    pub fn is_empty(&self) -> bool {
        self.feed.patterns.is_empty()
    }

    /// The first moment that any timetable here knows, and the one at which the first of them ends. A page must say when one is
    /// old.
    pub fn valid(&self) -> Option<(i64, i64)> {
        let first = self
            .first_day
            .iter()
            .zip(&self.feed.days)
            .filter(|d| !d.1.is_empty())
            .map(|d| *d.0)
            .min()?;
        let last = self
            .last_day
            .iter()
            .zip(&self.zones)
            .map(|(d, z)| z.start(d + 1))
            .min()?;
        Some((self.zones.first()?.start(first as i64), last))
    }
}

#[cfg(test)]
mod tests;
