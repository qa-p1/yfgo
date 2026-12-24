//! Trips from door to door with a timetable: round by round, one more ride in each (Delling, Pajor, Werneck: RAPTOR).
use super::gtfs::{DETOUR, SPEED};
use super::times::{Class, NONE};
use super::Times;
use crate::route::Trip;
use crate::{metres, By, Point};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// What matters most to somebody who rides.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Serialize, Deserialize)]
pub enum Care {
    #[default]
    Time,
    Changes,
    Walking,
    Price,
}

/// Wishes for metro, bus and train.
#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct RideWish {
    /// `Trip::when` is when somebody must be there, not when they leave.
    pub arrive_by: bool,
    pub care: Care,
    /// Ride a bicycle to the first stop, or from the last one.
    pub first_by_bike: bool,
    pub last_by_bike: bool,
    /// Kinds that are not taken.
    pub without: Vec<Class>,
    /// Only stops and vehicles that are not known to be closed for wheels.
    pub wheels: bool,
}

#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
pub struct Vehicle {
    /// What stands on it: `2A`, `Yellow Line`.
    pub line: String,
    pub long: String,
    /// Red, green and blue in one number.
    pub colour: Option<u32>,
    pub class: Class,
    pub agency: String,
}

#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
pub struct RideStop {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub at: Point,
    /// Unix seconds.
    pub come: i64,
    pub go: i64,
}

/// One part of a ride: a walk, a bicycle, or a vehicle.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Part {
    /// How somebody moves. `Transit` for a vehicle.
    pub by: By,
    pub leave: i64,
    pub arrive: i64,
    pub from: Point,
    pub to: Point,
    /// Metres of a walk, guessed from the straight line until a way is asked for.
    pub metres: f64,
    pub line: Vec<Point>,
    pub vehicle: Option<Vehicle>,
    /// What stands on its front.
    pub sign: String,
    /// All stops of the ride, with the first and the last.
    pub stops: Vec<RideStop>,
    /// It has no real minutes and comes about every so many. 0 for a real timetable.
    pub about: u16,
    /// No later one of this line goes there today.
    pub last: bool,
    /// The entrance that is nearest: its number or name. For the walk to and from a station.
    pub door: String,
}

/// One way to get there.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Ride {
    pub parts: Vec<Part>,
    pub leave: i64,
    pub arrive: i64,
    pub changes: u32,
    pub walk_metres: f64,
    /// Where the fare is public.
    pub price: Option<f64>,
    pub currency: String,
}

/// Something that leaves a stop.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Leave {
    pub vehicle: Vehicle,
    pub sign: String,
    pub when: i64,
    pub stop: String,
    pub platform: String,
    pub about: u16,
    pub first: bool,
    pub last: bool,
}

/// The first and the last one of a day in one direction.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Runs {
    pub vehicle: Vehicle,
    pub sign: String,
    pub first: i64,
    pub last: i64,
}

/// A station or a stop with everything that stops there.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Station {
    pub id: String,
    pub name: String,
    pub at: Point,
    pub metres: f64,
    pub vehicles: Vec<Vehicle>,
}

const FAR: i64 = i64::MAX / 4;
/// Vehicles that are taken in one ride.
const ROUNDS: usize = 6;
/// The least time to change at the same stop, when the timetable does not say.
const CHANGE: i64 = 75;

#[derive(Clone, Copy, Debug)]
enum Came {
    Not,
    Start,
    Ride {
        pattern: u32,
        trip: u32,
        day: u8,
        on: u32,
        off: u32,
    },
    Walk {
        from: u32,
    },
}

/// The days that matter around a moment, for each time zone: their numbers and when they start.
struct Days(Vec<[(i64, i64); 3]>);

#[derive(Clone, Copy)]
struct Step {
    pattern: u32,
    trip: u32,
    day: u8,
    on: u32,
    off: u32,
}

struct Config {
    /// How far somebody walks to a stop, in metres.
    reach: f64,
    without: Vec<Class>,
    rounds: usize,
}

impl Times {
    fn days(&self, when: i64) -> Days {
        Days(
            self.zones
                .iter()
                .map(|z| {
                    let d = z.day(when);
                    [d - 1, d, d + 1].map(|d| (d, z.start(d)))
                })
                .collect(),
        )
    }

    fn times(&self, p: u32, trip: u32, k: u32) -> (i64, i64) {
        let t = &self.feed.patterns[p as usize].trips[trip as usize];
        let x = self.feed.profiles[t.profile as usize][k as usize];
        ((t.start + x.0) as i64, (t.start + x.1) as i64)
    }

    /// The first trip of a pattern that leaves a stop at a moment or later: (trip, which day, when).
    fn next(&self, days: &Days, p: u32, k: u32, from: i64, wheels: bool) -> Option<(u32, u8, i64)> {
        let pattern = &self.feed.patterns[p as usize];
        let mut best: Option<(u32, u8, i64)> = None;
        for (d, &(day, start)) in days.0[self.zone_of(pattern.line)].iter().enumerate() {
            let want = from - start;
            let mut i = pattern.trips.partition_point(|t| {
                let x = self.feed.profiles[t.profile as usize][k as usize];
                ((t.start + x.1) as i64) < want
            });
            while let Some(t) = pattern.trips.get(i) {
                let go = start + self.times(p, i as u32, k).1;
                if best.is_some_and(|b| go >= b.2) {
                    break;
                }
                if self.runs(t.service, day) && !(wheels && t.wheels == 2) {
                    best = Some((i as u32, d as u8, go));
                    break;
                }
                i += 1;
            }
        }
        best
    }

    /// The last trip of a pattern that comes to a stop at a moment or before.
    fn before(&self, days: &Days, p: u32, k: u32, until: i64, wheels: bool) -> Option<(u32, u8)> {
        let pattern = &self.feed.patterns[p as usize];
        let mut best: Option<(u32, u8, i64)> = None;
        for (d, &(day, start)) in days.0[self.zone_of(pattern.line)].iter().enumerate() {
            let want = until - start;
            let i = pattern.trips.partition_point(|t| {
                let x = self.feed.profiles[t.profile as usize][k as usize];
                ((t.start + x.0) as i64) <= want
            });
            for i in (0..i).rev() {
                let come = start + self.times(p, i as u32, k).0;
                if best.is_some_and(|b| come <= b.2) {
                    break;
                }
                let t = &pattern.trips[i];
                if self.runs(t.service, day) && !(wheels && t.wheels == 2) {
                    best = Some((i as u32, d as u8, come));
                    break;
                }
            }
        }
        best.map(|b| (b.0, b.1))
    }

    /// Stops that somebody gets to from a place: (stop, metres, seconds).
    fn access(&self, at: Point, reach: f64, bike: bool, wheels: bool) -> Vec<(u32, f64, i64)> {
        let (reach, speed, more) = if bike {
            (reach * 5.0, 3.9, 120.0)
        } else {
            (reach, SPEED, 0.0)
        };
        let mut l = self.near(at, reach);
        // In the country the next stop can be far.
        if l.is_empty() {
            l = self.near(at, (reach * 2.5).max(3_000.0));
        }
        l.truncate(400);
        l.into_iter()
            .filter(|s| !(wheels && self.feed.stops[s.1 as usize].wheels == 2))
            .map(|(d, s)| (s, d * DETOUR, (d * DETOUR / speed + more) as i64))
            .collect()
    }

    /// The best arrivals with one ride, with two, and so on. Each as the steps of its rides with the walks between.
    fn rounds(
        &self,
        days: &Days,
        from: &[(u32, f64, i64)],
        to: &BTreeMap<u32, (f64, i64)>,
        when: i64,
        c: &Config,
        wheels: bool,
    ) -> Vec<(i64, Vec<Step>)> {
        let n = self.feed.stops.len();
        let mut best = vec![FAR; n];
        let mut time = vec![vec![FAR; n]];
        let mut came = vec![vec![Came::Not; n]];
        let mut marked: Vec<u32> = vec![];
        for &(s, _, t) in from {
            if when + t < best[s as usize] {
                best[s as usize] = when + t;
                time[0][s as usize] = when + t;
                came[0][s as usize] = Came::Start;
                marked.push(s);
            }
        }
        let mut goal = FAR;
        let mut out = vec![];
        for round in 1..=c.rounds {
            let mut queue: BTreeMap<u32, u32> = BTreeMap::new();
            for &s in &marked {
                for &(p, k) in &self.at[s as usize] {
                    let line = &self.feed.lines[self.feed.patterns[p as usize].line as usize];
                    if !c.without.contains(&line.class) {
                        let e = queue.entry(p).or_insert(k);
                        *e = (*e).min(k);
                    }
                }
            }
            marked.clear();
            let mut now = vec![FAR; n];
            let mut how = vec![Came::Not; n];
            let last = &time[round - 1];
            for (p, first) in queue {
                let pattern = &self.feed.patterns[p as usize];
                let starts = &days.0[self.zone_of(pattern.line)];
                let mut on: Option<(u32, u8, u32)> = None;
                for k in first..pattern.stops.len() as u32 {
                    let s = pattern.stops[k as usize] as usize;
                    if let Some((trip, day, board)) = on {
                        let come = starts[day as usize].1 + self.times(p, trip, k).0;
                        if pattern.no[k as usize] & 2 == 0 && come < best[s].min(goal) {
                            best[s] = come;
                            now[s] = come;
                            how[s] = Came::Ride {
                                pattern: p,
                                trip,
                                day,
                                on: board,
                                off: k,
                            };
                            marked.push(s as u32);
                        }
                    }
                    // Perhaps an earlier one can be caught here.
                    if last[s] < FAR && pattern.no[k as usize] & 1 == 0 {
                        let slack = match came[round - 1][s] {
                            Came::Ride { .. } => (self.feed.changes[s] as i64).max(CHANGE),
                            _ => 0,
                        };
                        let ready = last[s] + slack;
                        let better = on.is_none_or(|(t, d, _)| starts[d as usize].1 + self.times(p, t, k).1 > ready);
                        if better {
                            if let Some((t, d, _)) = self.next(days, p, k, ready, wheels) {
                                let new = starts[d as usize].1 + self.times(p, t, k).1;
                                if on.is_none_or(|(t, d, _)| new < starts[d as usize].1 + self.times(p, t, k).1) {
                                    on = Some((t, d, k));
                                }
                            }
                        }
                    }
                }
            }
            // On foot to other stops.
            let ridden: Vec<u32> = marked.clone();
            for &s in &ridden {
                let Came::Ride { .. } = how[s as usize] else { continue };
                let t = now[s as usize];
                for w in &self.feed.walks[s as usize] {
                    let come = t + w.seconds as i64;
                    let o = w.to as usize;
                    if come < best[o].min(goal) && !(wheels && self.feed.stops[o].wheels == 2) {
                        best[o] = come;
                        now[o] = come;
                        how[o] = Came::Walk { from: s };
                        marked.push(w.to);
                    }
                }
            }
            marked.sort_unstable();
            marked.dedup();
            time.push(now);
            came.push(how);
            let mut end: Option<u32> = None;
            for (&s, &(_, t)) in to {
                // The last walk starts where somebody got off, not after another walk.
                if let Came::Ride { .. } = came[round][s as usize] {
                    let a = time[round][s as usize] + t;
                    if a < goal {
                        goal = a;
                        end = Some(s);
                    }
                }
            }
            if let Some(mut s) = end {
                let mut steps = vec![];
                let mut r = round;
                loop {
                    match came[r][s as usize] {
                        Came::Ride {
                            pattern,
                            trip,
                            day,
                            on,
                            off,
                        } => {
                            steps.push(Step {
                                pattern,
                                trip,
                                day,
                                on,
                                off,
                            });
                            s = self.feed.patterns[pattern as usize].stops[on as usize];
                            r -= 1;
                        }
                        Came::Walk { from } => s = from,
                        Came::Start | Came::Not => break,
                    }
                }
                steps.reverse();
                out.push((goal, steps));
            }
            if marked.is_empty() {
                break;
            }
        }
        out
    }

    /// The walk between two stops, when it is one.
    fn walk(&self, a: u32, b: u32) -> Option<(f64, i64)> {
        if a == b {
            return Some((0.0, (self.feed.changes[a as usize] as i64).max(CHANGE)));
        }
        let w = self.feed.walks[a as usize]
            .iter()
            .filter(|w| w.to == b)
            .min_by_key(|w| w.seconds)?;
        Some((w.metres as f64, w.seconds as i64))
    }

    /// Takes the latest trips that still work, so that nobody leaves earlier than they must.
    fn tighten(&self, days: &Days, steps: &mut [Step], wheels: bool) {
        for i in (0..steps.len().saturating_sub(1)).rev() {
            let (s, next) = (steps[i], steps[i + 1]);
            let stop = |x: &Step, k: u32| self.feed.patterns[x.pattern as usize].stops[k as usize];
            let Some((_, t)) = self.walk(stop(&s, s.off), stop(&next, next.on)) else {
                continue;
            };
            let until = self.when(days, &next, next.on).1 - t;
            if let Some((trip, day)) = self.before(days, s.pattern, s.off, until, wheels) {
                let new = Step { trip, day, ..s };
                if self.when(days, &new, s.on).1 >= self.when(days, &s, s.on).1 {
                    steps[i] = new;
                }
            }
        }
    }

    fn when(&self, days: &Days, s: &Step, k: u32) -> (i64, i64) {
        let line = self.feed.patterns[s.pattern as usize].line;
        let start = days.0[self.zone_of(line)][s.day as usize].1;
        let t = self.times(s.pattern, s.trip, k);
        (start + t.0, start + t.1)
    }

    /// Ways to get there with metro, bus and train, the best first by what somebody cares for. Each of them is better than all
    /// others in something: it leaves later, comes earlier, has fewer changes, less walking or a lower price.
    pub fn plan(&self, trip: &Trip) -> Vec<Ride> {
        let (Some(&a), Some(&b)) = (trip.stops.first(), trip.stops.last()) else {
            return vec![];
        };
        let w = &trip.extra.ride;
        if self.is_empty() || trip.stops.len() < 2 {
            return vec![];
        }
        let normal = Config {
            reach: 1_100.0,
            without: w.without.clone(),
            rounds: ROUNDS,
        };
        let near = Config {
            reach: 450.0,
            ..Config {
                reach: 0.0,
                without: w.without.clone(),
                rounds: ROUNDS,
            }
        };
        let mut slow = w.without.clone();
        slow.extend([Class::Metro, Class::Train]);
        let bus = Config {
            reach: 900.0,
            without: slow,
            rounds: 3,
        };
        let mut all: Vec<Ride> = vec![];
        for (c, times) in [(&normal, 3), (&near, 1), (&bus, 1)] {
            let from = self.access(a, c.reach, w.first_by_bike, w.wheels);
            let to: BTreeMap<u32, (f64, i64)> = self
                .access(b, c.reach, w.last_by_bike, w.wheels)
                .into_iter()
                .map(|(s, m, t)| (s, (m, t)))
                .collect();
            if from.is_empty() || to.is_empty() {
                continue;
            }
            let go = |when: i64| {
                let days = self.days(when);
                let l = self.rounds(&days, &from, &to, when, c, w.wheels);
                (days, l)
            };
            let mut when = trip.when;
            if w.arrive_by {
                // The later somebody leaves, the later they come: so the latest start is found by halving.
                let comes = |when: i64| go(when).1.iter().map(|r| r.0).min().is_some_and(|t| t <= trip.when);
                let mut step = 3_600;
                let mut low = trip.when - step;
                while !comes(low) && step < 40 * 3_600 {
                    step *= 2;
                    low = trip.when - step;
                }
                if !comes(low) {
                    continue;
                }
                let mut high = trip.when;
                while high - low > 20 {
                    let mid = (low + high) / 2;
                    if comes(mid) {
                        low = mid;
                    } else {
                        high = mid;
                    }
                }
                when = low;
            }
            for n in 0..times {
                let (days, found) = go(when);
                let mut first = FAR;
                for (_, mut steps) in found {
                    self.tighten(&days, &mut steps, w.wheels);
                    if let Some(r) = self.ride(&days, &steps, &from, &to, (a, b), w) {
                        first = first.min(r.leave);
                        if !w.arrive_by || r.arrive <= trip.when {
                            all.push(r);
                        }
                    }
                }
                if first >= FAR {
                    break;
                }
                // The next ones: later, or earlier when the arrival is what counts.
                if w.arrive_by {
                    let back = [0, 600, 1500][n.min(2)];
                    when -= 600 + back;
                } else {
                    when = first + 60;
                }
            }
        }
        choose(all, w)
    }

    fn ride(
        &self,
        days: &Days,
        steps: &[Step],
        from: &[(u32, f64, i64)],
        to: &BTreeMap<u32, (f64, i64)>,
        ends: (Point, Point),
        w: &RideWish,
    ) -> Option<Ride> {
        let (first, last) = (steps.first()?, steps.last()?);
        let stop = |s: &Step, k: u32| self.feed.patterns[s.pattern as usize].stops[k as usize];
        let on = stop(first, first.on);
        let &(_, m, t) = from.iter().find(|f| f.0 == on)?;
        let leaves = self.when(days, first, first.on).1;
        let foot = |by, leave, arrive, a: Point, b: Point, metres, door| Part {
            by,
            leave,
            arrive,
            from: a,
            to: b,
            metres,
            line: vec![a, b],
            vehicle: None,
            sign: String::new(),
            stops: vec![],
            about: 0,
            last: false,
            door,
        };
        let at = |s: u32| self.feed.stops[s as usize].at;
        let by = |bike| if bike { By::Bike } else { By::Walk };
        let mut parts = vec![foot(
            by(w.first_by_bike),
            leaves - t,
            leaves,
            ends.0,
            at(on),
            m,
            self.door(on, ends.0),
        )];
        let mut walked = if w.first_by_bike { 0.0 } else { m };
        for (i, s) in steps.iter().enumerate() {
            if i > 0 {
                let (a, b) = (stop(&steps[i - 1], steps[i - 1].off), stop(s, s.on));
                let (m, t) = self.walk(a, b)?;
                let come = self.when(days, &steps[i - 1], steps[i - 1].off).0;
                if come + t > self.when(days, s, s.on).1 {
                    return None;
                }
                if a != b {
                    parts.push(foot(By::Walk, come, come + t, at(a), at(b), m, String::new()));
                    walked += m;
                }
            }
            parts.push(self.part(days, s));
        }
        let off = stop(last, last.off);
        let &(m, t) = to.get(&off)?;
        let come = self.when(days, last, last.off).0;
        parts.push(foot(
            by(w.last_by_bike),
            come,
            come + t,
            at(off),
            ends.1,
            m,
            self.door(off, ends.1),
        ));
        if !w.last_by_bike {
            walked += m;
        }
        let (price, currency) = self.price(steps).unzip();
        Some(Ride {
            leave: leaves - parts.first().map_or(0, |p| p.arrive - p.leave),
            arrive: come + t,
            changes: steps.len() as u32 - 1,
            walk_metres: walked,
            price,
            currency: currency.unwrap_or_default(),
            parts,
        })
    }

    fn part(&self, days: &Days, s: &Step) -> Part {
        let p = &self.feed.patterns[s.pattern as usize];
        let t = &p.trips[s.trip as usize];
        let stops: Vec<RideStop> = (s.on..=s.off)
            .map(|k| {
                let x = &self.feed.stops[p.stops[k as usize] as usize];
                let (come, go) = self.when(days, s, k);
                RideStop {
                    id: x.id.clone(),
                    name: x.name.clone(),
                    platform: x.code.clone(),
                    at: x.at,
                    come,
                    go,
                }
            })
            .collect();
        let shape = match (p.shape_at.get(s.on as usize), p.shape_at.get(s.off as usize)) {
            (Some(&a), Some(&b)) if b > a => p.shape[a as usize..=b as usize].to_vec(),
            _ => stops.iter().map(|s| s.at).collect(),
        };
        let long = shape.windows(2).map(|w| metres(w[0], w[1])).sum();
        let (leave, arrive) = (stops[0].go, stops[stops.len() - 1].come);
        Part {
            by: By::Transit,
            leave,
            arrive,
            from: stops[0].at,
            to: stops[stops.len() - 1].at,
            metres: long,
            line: shape,
            vehicle: Some(self.vehicle(p.line)),
            sign: self.sign(s.pattern, t.sign),
            about: t.about,
            last: self.is_last(days, s),
            door: String::new(),
            stops,
        }
    }

    pub(super) fn vehicle(&self, line: u32) -> Vehicle {
        let l = &self.feed.lines[line as usize];
        Vehicle {
            line: if l.short.is_empty() {
                l.long.clone()
            } else {
                l.short.clone()
            },
            long: l.long.clone(),
            colour: (l.colour != NONE).then_some(l.colour),
            class: l.class,
            agency: self.feed.agencies.get(l.agency as usize).cloned().unwrap_or_default(),
        }
    }

    /// What stands on the front, or the name of the last stop.
    fn sign(&self, pattern: u32, sign: u32) -> String {
        let s = &self.feed.signs[sign as usize];
        if !s.is_empty() {
            return s.clone();
        }
        let p = &self.feed.patterns[pattern as usize];
        p.stops
            .last()
            .map(|&s| self.feed.stops[s as usize].name.clone())
            .unwrap_or_default()
    }

    /// Whether no later trip of the same line goes from here to there on this day.
    fn is_last(&self, days: &Days, s: &Step) -> bool {
        let p = &self.feed.patterns[s.pattern as usize];
        let (a, b) = (p.stops[s.on as usize], p.stops[s.off as usize]);
        let same = |x: u32, y: u32| {
            let (p, q) = (&self.feed.stops[x as usize], &self.feed.stops[y as usize]);
            x == y || (p.parent != NONE && p.parent == q.parent)
        };
        let leaves = self.when(days, s, s.on).1;
        let (day, start) = days.0[self.zone_of(p.line)][s.day as usize];
        let here = match self.feed.stops[a as usize].parent {
            NONE => vec![a],
            p => self.platforms.get(&p).cloned().unwrap_or_else(|| vec![a]),
        };
        !here.iter().flat_map(|&s| &self.at[s as usize]).any(|&(q, k)| {
            let o = &self.feed.patterns[q as usize];
            o.line == p.line
                && o.stops[k as usize + 1..].iter().any(|&s| same(s, b))
                && o.trips
                    .iter()
                    .enumerate()
                    .any(|(i, t)| start + self.times(q, i as u32, k).1 > leaves && self.runs(t.service, day))
        })
    }

    /// The entrance of a station that is nearest to a place.
    fn door(&self, stop: u32, to: Point) -> String {
        let parent = self.feed.stops[stop as usize].parent;
        let l = self.doors.get(&parent).map(Vec::as_slice).unwrap_or_default();
        let best = l
            .iter()
            .map(|&d| &self.feed.stops[d as usize])
            .min_by(|a, b| metres(a.at, to).total_cmp(&metres(b.at, to)));
        best.map(|d| {
            if d.code.is_empty() {
                d.name.clone()
            } else {
                d.code.clone()
            }
        })
        .unwrap_or_default()
    }

    /// The price of the tickets, when it is public for every ride.
    fn price(&self, steps: &[Step]) -> Option<(f64, String)> {
        let leg = |s: &Step| {
            let p = &self.feed.patterns[s.pattern as usize];
            let zone = |k: u32| self.feed.stops[p.stops[k as usize] as usize].zone.as_str();
            (p.line, zone(s.on), zone(s.off))
        };
        let fits = |i: usize, line: u32, a: &str, b: &str| {
            let f = &self.feed.fares[i];
            self.fare_feed[i] == self.line_feed[line as usize]
                && (f.rules.is_empty()
                    || f.rules.iter().any(|(l, x, y, z)| {
                        (*l == NONE || *l == line)
                            && (x.is_empty() || x == a)
                            && (y.is_empty() || y == b)
                            && (z.is_empty() || z == a || z == b)
                    }))
        };
        let cheapest = |l: &mut dyn Iterator<Item = usize>| {
            l.min_by(|&a, &b| self.feed.fares[a].price.total_cmp(&self.feed.fares[b].price))
        };
        // One ticket for all of it, if there is one.
        let legs: Vec<_> = steps.iter().map(leg).collect();
        let (start, end) = (legs.first()?.1, legs.last()?.2);
        let whole = cheapest(&mut (0..self.feed.fares.len()).filter(|&i| {
            self.feed.fares[i].changes as usize + 1 >= legs.len() && legs.iter().all(|l| fits(i, l.0, start, end))
        }));
        let mut sum = 0.0;
        let mut currency = String::new();
        let mut each = Some(());
        for l in &legs {
            match cheapest(&mut (0..self.feed.fares.len()).filter(|&i| fits(i, l.0, l.1, l.2))) {
                Some(i) if currency.is_empty() || currency == self.feed.fares[i].currency => {
                    sum += self.feed.fares[i].price;
                    currency = self.feed.fares[i].currency.clone();
                }
                _ => each = None,
            }
        }
        match (whole, each) {
            (Some(i), Some(())) if sum < self.feed.fares[i].price => Some((sum, currency)),
            (Some(i), _) => Some((self.feed.fares[i].price, self.feed.fares[i].currency.clone())),
            (None, Some(())) => Some((sum, currency)),
            _ => None,
        }
    }

    /// The stop itself, or all platforms of a station.
    fn stops_of(&self, id: &str) -> Vec<u32> {
        let mut out = vec![];
        for (i, _) in self.feed.stops.iter().enumerate().filter(|(_, s)| s.id == id) {
            let i = i as u32;
            if !self.at[i as usize].is_empty() {
                out.push(i);
            }
            out.extend(self.platforms.get(&i).into_iter().flatten());
        }
        out
    }

    /// What leaves a stop or a station after a moment, for three hours or at least the next few.
    pub fn board(&self, stop: &str, when: i64) -> Vec<Leave> {
        let days = self.days(when);
        let mut out: Vec<(i64, Leave)> = vec![];
        for s in self.stops_of(stop) {
            for &(p, k) in &self.at[s as usize] {
                let pattern = &self.feed.patterns[p as usize];
                // Where a line ends nobody gets on.
                if k as usize + 1 == pattern.stops.len() || pattern.no[k as usize] & 1 == 1 {
                    continue;
                }
                let mut from = when;
                for _ in 0..30 {
                    let Some((trip, day, go)) = self.next(&days, p, k, from, false) else {
                        break;
                    };
                    if go > when + 26 * 3_600 {
                        break;
                    }
                    let t = &pattern.trips[trip as usize];
                    let x = &self.feed.stops[s as usize];
                    let step = Step {
                        pattern: p,
                        trip,
                        day,
                        on: k,
                        off: pattern.stops.len() as u32 - 1,
                    };
                    out.push((
                        go,
                        Leave {
                            vehicle: self.vehicle(pattern.line),
                            sign: self.sign(p, t.sign),
                            when: go,
                            stop: x.id.clone(),
                            platform: x.code.clone(),
                            about: t.about,
                            first: self.is_first(&days, &step),
                            last: self.is_last(&days, &step),
                        },
                    ));
                    from = go + 1;
                }
            }
        }
        out.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| a.1.vehicle.line.cmp(&b.1.vehicle.line))
                .then_with(|| a.1.sign.cmp(&b.1.sign))
        });
        out.dedup_by(|a, b| a.0 == b.0 && a.1.vehicle == b.1.vehicle && a.1.sign == b.1.sign);
        let soon = out.iter().filter(|l| l.0 <= when + 3 * 3_600).count();
        out.truncate(soon.clamp(6, 80));
        out.into_iter().map(|l| l.1).collect()
    }

    fn is_first(&self, days: &Days, s: &Step) -> bool {
        let p = &self.feed.patterns[s.pattern as usize];
        let (day, start) = days.0[self.zone_of(p.line)][s.day as usize];
        let leaves = self.when(days, s, s.on).1;
        let end = p.stops[s.off as usize];
        !self.at[p.stops[s.on as usize] as usize].iter().any(|&(q, k)| {
            let o = &self.feed.patterns[q as usize];
            o.line == p.line
                && o.stops[k as usize + 1..].contains(&end)
                && o.trips
                    .iter()
                    .enumerate()
                    .any(|(i, t)| start + self.times(q, i as u32, k).1 < leaves && self.runs(t.service, day))
        })
    }

    /// The first and the last one of the day in each direction. The night after midnight belongs to the day before.
    pub fn first_last(&self, stop: &str, when: i64) -> Vec<Runs> {
        let mut out: BTreeMap<(String, String), Runs> = BTreeMap::new();
        for s in self.stops_of(stop) {
            for &(p, k) in &self.at[s as usize] {
                let pattern = &self.feed.patterns[p as usize];
                if k as usize + 1 == pattern.stops.len() || pattern.no[k as usize] & 1 == 1 {
                    continue;
                }
                let zone = &self.zones[self.zone_of(pattern.line)];
                // Until three in the morning it is still the day before.
                let day = zone.day(when - 3 * 3_600);
                let start = zone.start(day);
                for (i, t) in pattern
                    .trips
                    .iter()
                    .enumerate()
                    .filter(|(_, t)| self.runs(t.service, day))
                {
                    let go = start + self.times(p, i as u32, k).1;
                    let v = self.vehicle(pattern.line);
                    let sign = self.sign(p, t.sign);
                    let e = out.entry((v.line.clone(), sign.clone())).or_insert(Runs {
                        vehicle: v,
                        sign,
                        first: go,
                        last: go,
                    });
                    e.first = e.first.min(go);
                    e.last = e.last.max(go);
                }
            }
        }
        out.into_values().collect()
    }

    /// Stations and stops around a place, each once, with the lines that stop there.
    pub fn around(&self, at: Point, within: f64) -> Vec<Station> {
        let mut out: Vec<Station> = vec![];
        for (d, s) in self.near(at, within) {
            let x = &self.feed.stops[s as usize];
            let id = if x.parent == NONE {
                &x.id
            } else {
                &self.feed.stops[x.parent as usize].id
            };
            let i = match out.iter().position(|o| o.id == *id) {
                Some(i) => i,
                None => {
                    let y = if x.parent == NONE {
                        x
                    } else {
                        &self.feed.stops[x.parent as usize]
                    };
                    out.push(Station {
                        id: id.clone(),
                        name: if y.name.is_empty() {
                            x.name.clone()
                        } else {
                            y.name.clone()
                        },
                        at: if y.at.0.is_finite() { y.at } else { x.at },
                        metres: d,
                        vehicles: vec![],
                    });
                    out.len() - 1
                }
            };
            for &(p, _) in &self.at[s as usize] {
                let v = self.vehicle(self.feed.patterns[p as usize].line);
                if !out[i].vehicles.contains(&v) {
                    out[i].vehicles.push(v);
                }
            }
        }
        out.iter_mut().for_each(|s| {
            s.vehicles
                .sort_by(|a, b| a.class.cmp(&b.class).then_with(|| a.line.cmp(&b.line)))
        });
        out
    }
}

/// Keeps the rides that no other one beats in everything, the best first.
fn choose(mut all: Vec<Ride>, w: &RideWish) -> Vec<Ride> {
    all.sort_by(|a, b| {
        (a.arrive, b.leave, a.changes)
            .cmp(&(b.arrive, a.leave, b.changes))
            .then(a.walk_metres.total_cmp(&b.walk_metres))
    });
    let price = |r: &Ride| r.price.unwrap_or(f64::INFINITY);
    let beats = |a: &Ride, b: &Ride| {
        let good = a.arrive <= b.arrive
            && a.leave >= b.leave
            && a.changes <= b.changes
            && a.walk_metres <= b.walk_metres + 60.0
            && price(a) <= price(b);
        let same = (a.arrive, a.leave, a.changes) == (b.arrive, b.leave, b.changes) && price(a) == price(b);
        good && (!same || a.walk_metres <= b.walk_metres)
    };
    let mut out: Vec<Ride> = vec![];
    for r in all {
        if !out.iter().any(|o| beats(o, &r)) {
            out.retain(|o| !beats(&r, o));
            out.push(r);
        }
    }
    let quickest = out.iter().map(|r| r.arrive - r.leave).min().unwrap_or(0);
    // What takes far longer than the others helps nobody.
    out.retain(|r| (r.arrive - r.leave) as f64 <= quickest as f64 * 2.5 + 1_200.0);
    let time = |r: &Ride| if w.arrive_by { -r.leave } else { r.arrive };
    // A minute is worth so much of the other things, so that the order feels right and not only strict.
    let score = |r: &Ride| {
        let t = time(r) as f64;
        match w.care {
            Care::Time => t + r.changes as f64 * 120.0 + r.walk_metres * 0.15,
            Care::Changes => t + r.changes as f64 * 3_600.0,
            Care::Walking => t + r.walk_metres * 6.0,
            Care::Price => t + r.price.unwrap_or(1e6) * 1e4,
        }
    };
    out.sort_by(|a, b| score(a).total_cmp(&score(b)));
    // First the best one of each kind, then the others, but never three times the same lines at another minute.
    let least = |f: &dyn Fn(&Ride) -> f64| (0..out.len()).min_by(|&a, &b| f(&out[a]).total_cmp(&f(&out[b])));
    let mut kept: Vec<usize> = [
        least(&score),
        least(&|r| time(r) as f64),
        least(&|r| r.changes as f64 * 1e6 + (r.arrive - r.leave) as f64),
        least(&|r| r.walk_metres * 1e3 + (r.arrive - r.leave) as f64),
        least(&|r| price(r) * 1e6 + (r.arrive - r.leave) as f64),
    ]
    .into_iter()
    .flatten()
    .collect();
    kept.sort_unstable();
    kept.dedup();
    let lines = |r: &Ride| -> Vec<String> {
        r.parts
            .iter()
            .filter_map(|p| Some(p.vehicle.as_ref()?.line.clone()))
            .collect()
    };
    for i in 0..out.len() {
        let same = kept.iter().filter(|&&k| lines(&out[k]) == lines(&out[i])).count();
        if kept.len() < 6 && !kept.contains(&i) && same < 2 {
            kept.push(i);
        }
    }
    let mut i = 0;
    out.retain(|_| {
        i += 1;
        kept.contains(&(i - 1))
    });
    out
}
