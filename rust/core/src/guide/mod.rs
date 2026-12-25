//! Where somebody is on their way, what comes next, and what to say when. It has no clock and no voice: positions go in, and
//! what to show and to say comes out, so a drive can be played at any speed in a test.
mod laws;
mod talk;

pub use laws::{cameras_allowed, miles, usual_limit};
pub use talk::{plural, How, Landmark, Talk, Units, DISTANCES, WORDS};

use crate::matching::On;
use crate::route::{along, seconds_along, Act, Finder, Found, Lane, SignKind, Step};
use crate::{bearing, metres, By, Error, Fix, Point, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// How much the voice says.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Serialize, Deserialize)]
pub enum Level {
    #[default]
    All,
    /// Each turn once, shortly before it.
    Less,
    /// Only cameras, crossings and the like, and a wrong turn.
    Alerts,
    Nothing,
}

/// What does not change during a trip.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Ways {
    pub units: Units,
    pub level: Level,
    /// Two letters, such as `IN`. Empty when not known.
    pub country: String,
    /// Say a word before cameras, bumps, schools and crossings.
    pub alerts: bool,
}

impl Default for Ways {
    fn default() -> Self {
        Self {
            units: Units::Metres,
            level: Level::All,
            country: String::new(),
            alerts: true,
        }
    }
}

/// The next thing to do.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Turn {
    /// Which of the way's steps.
    pub index: usize,
    pub step: Step,
    /// Metres and seconds until then.
    pub metres: f64,
    pub seconds: f64,
    /// "Turn left onto Janpath", for the screen.
    pub text: String,
    pub landmark: Option<Landmark>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub enum AlertKind {
    Camera,
    Bump,
    School,
    Railway,
    Zebra,
    BendLeft,
    BendRight,
}

/// Something that somebody should know of before they are there.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Alert {
    pub kind: AlertKind,
    pub at: Point,
    /// Metres until then.
    pub metres: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum SayKind {
    Start,
    /// A turn that comes, said early.
    Early,
    /// The same, shortly before it.
    Soon,
    /// Right at the turn.
    Now,
    Stop,
    Arrive,
    Alert,
    OffWay,
}

/// A knock in the pocket: once for left, twice for right.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Knock {
    Left,
    Right,
    Long,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Say {
    pub text: String,
    pub kind: SayKind,
    pub knock: Option<Knock>,
}

/// Everything that the screen and the voice need at this moment.
#[derive(Clone, Debug, PartialEq)]
pub struct Now {
    /// Where the person is on the way.
    pub on: Point,
    /// The direction of the way here, in degrees.
    pub heading: f32,
    /// Metres that are done and that are left.
    pub gone: f64,
    pub left: f64,
    pub seconds_left: f64,
    /// Unix seconds.
    pub arrive: i64,
    pub turn: Turn,
    pub then: Option<Turn>,
    pub lanes: Vec<Lane>,
    /// km/h. `limit_is_usual` says that it is the country's usual one and no sign.
    pub limit: Option<u8>,
    pub limit_is_usual: bool,
    /// km/h.
    pub speed: f32,
    pub too_fast: bool,
    pub ahead: Vec<Alert>,
    pub say: Option<Say>,
    /// The person left the way. A new one is needed: `Roads::again_at`, then `new_way`.
    pub off_way: bool,
    /// There is no position, and this is worked out from the last speed.
    pub guessed: bool,
    /// Which part between stops this is.
    pub leg: usize,
    pub arrived: bool,
}

/// What guidance has to remember. It is small and is written down every few seconds, so that a phone that ends the app does
/// not end the trip.
#[derive(Clone, Debug, PartialEq, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct State {
    pub gone: f64,
    pub speed: f64,
    pub when: f64,
    pub last_real: f64,
    started: bool,
    /// (step, how often it was said): 1 early, 2 soon, 3 now, as bits.
    said: Vec<(usize, u8)>,
    alerts: BTreeSet<usize>,
    said_at: f64,
    off_since: Option<f64>,
    off_count: u32,
    told_off: bool,
    told_limit: Option<f64>,
    /// The real time against the planned one, slowly learnt.
    pace: f64,
    arrived: bool,
    /// A position that jumped away, until others agree with it.
    jump: Option<(Point, f64, u32)>,
    pub ways: Ways,
}

impl State {
    pub fn save(&self) -> Result<String> {
        serde_json::to_string(self).map_err(|e| Error::Broken(e.to_string()))
    }

    pub fn load(text: &str) -> Result<Self> {
        serde_json::from_str(text).map_err(|e| Error::Broken(e.to_string()))
    }
}

/// Something with a name that is seen from the street, from `Index::near`.
#[derive(Clone, Debug, PartialEq)]
pub struct Mark {
    pub name: String,
    pub at: Point,
    /// How known it is, from 0 to 1.
    pub known: f32,
}

struct Ahead {
    kind: AlertKind,
    metres: f64,
    at: Point,
}

pub struct Guide {
    way: Found,
    talk: Talk,
    along: Vec<f64>,
    time: Vec<f64>,
    things: Vec<Ahead>,
    marks: Vec<Option<Landmark>>,
    streets: BTreeSet<((i32, i32), (i32, i32))>,
    finder: Finder,
    state: State,
}

/// So many metres ahead things are told.
const VIEW: f64 = 800.0;

impl Guide {
    pub fn new(way: Found, words: &Talk) -> Self {
        Self::resume(way, words, State::default())
    }

    /// Goes on with a trip after the app was closed.
    pub fn resume(way: Found, words: &Talk, state: State) -> Self {
        // The metres of the line are used everywhere here, so that they always fit the points.
        let along = along(&way.line);
        let mut time = seconds_along(&way);
        if time.len() != along.len() {
            time = along.iter().map(|m| m / 10.0).collect();
        }
        let factor = along.last().copied().unwrap_or(0.0) / way.metres.max(0.1);
        let mut things: Vec<Ahead> = vec![];
        for t in &way.things {
            let kind = match t.kind {
                SignKind::Camera => AlertKind::Camera,
                SignKind::Bump => AlertKind::Bump,
                SignKind::School => AlertKind::School,
                SignKind::Railway => AlertKind::Railway,
                SignKind::Zebra => AlertKind::Zebra,
                _ => continue,
            };
            let metres = t.metres * factor;
            // Two of a kind within a few steps are one.
            if !things
                .iter()
                .any(|x| x.kind == kind && (x.metres - metres).abs() < 60.0)
            {
                things.push(Ahead { kind, metres, at: t.at });
            }
        }
        things.extend(bends(&way, &along, &time));
        things.sort_by(|a, b| a.metres.total_cmp(&b.metres));
        let streets = way.track.iter().map(|t| (t.a, t.b)).collect();
        let finder = Finder::new(&way.line, 5_000.0);
        let marks = vec![None; way.steps.len()];
        let mut state = state;
        if state.pace <= 0.0 {
            state.pace = 1.0;
        }
        state.gone = state.gone.clamp(0.0, along.last().copied().unwrap_or(0.0));
        Self {
            way,
            talk: words.clone(),
            along,
            time,
            things,
            marks,
            streets,
            finder,
            state,
        }
    }

    pub fn way(&self) -> &Found {
        &self.way
    }

    /// What has to be kept to go on after the app was closed, together with the way itself.
    pub fn state(&self) -> &State {
        &self.state
    }

    /// The way and the state in one text.
    pub fn save(&self) -> Result<String> {
        serde_json::to_string(&(&self.way, &self.state)).map_err(|e| Error::Broken(e.to_string()))
    }

    pub fn load(text: &str, words: &Talk) -> Result<Self> {
        let (way, state): (Found, State) = serde_json::from_str(text).map_err(|e| Error::Broken(e.to_string()))?;
        if !way.is_whole() {
            return Err(Error::Broken("the saved trip is damaged".into()));
        }
        Ok(Self::resume(way, words, state))
    }

    pub fn set(&mut self, ways: Ways) {
        self.state.ways = ways;
    }

    pub fn words(&mut self, words: &Talk) {
        self.talk = words.clone();
    }

    /// A new way after a wrong turn. What was learnt about the speed stays.
    pub fn new_way(&mut self, way: Found) {
        let old = std::mem::take(&mut self.state);
        let state = State {
            speed: old.speed,
            when: old.when,
            last_real: old.last_real,
            pace: old.pace,
            said_at: old.said_at,
            ways: old.ways,
            started: true,
            ..Default::default()
        };
        let words = self.talk.clone();
        *self = Self::resume(way, &words, state);
    }

    /// Looks for a landmark at each turn. `near` gives places with a name within some metres of a corner.
    pub fn landmarks(&mut self, near: &dyn Fn(Point, f64) -> Vec<Mark>) {
        for (i, s) in self.way.steps.iter().enumerate() {
            let turn = s.act.is_left() || s.act.is_right();
            if !turn {
                continue;
            }
            let corner = self.way.line[s.at as usize];
            let m = self.along[s.at as usize];
            let mut best: Option<(f32, Landmark)> = None;
            for x in near(corner, 90.0) {
                let words = x.name.split_whitespace().count();
                if words == 0 || words > 3 || x.known < 0.25 || x.name.chars().count() > 28 {
                    continue;
                }
                // Where it lies beside the last metres before the turn.
                let from = self.along.partition_point(|&a| a < m - 140.0).saturating_sub(1);
                let part = &self.way.line[from..=(s.at as usize).max(from + 1).min(self.way.line.len() - 1)];
                let Some((off, _, k, t)) = crate::nearest_on(part, x.at) else {
                    continue;
                };
                let k = from + k;
                let next = self.along[(k + 1).min(self.along.len() - 1)];
                let before = m - (self.along[k] + (next - self.along[k]) * t);
                let away = metres(corner, x.at);
                let how = if away < 32.0 {
                    How::At
                } else if off < 45.0 && (12.0..110.0).contains(&before) {
                    How::After
                } else if before < 3.0 && away < 85.0 {
                    // Straight on behind the corner, not in the street that is taken.
                    let come = bearing(part[part.len() - 2], corner);
                    let there = bearing(corner, x.at);
                    if ((there - come + 540.0).rem_euclid(360.0) - 180.0).abs() > 40.0 {
                        continue;
                    }
                    How::Before
                } else {
                    continue;
                };
                let score = x.known - (away / 200.0) as f32;
                if best.as_ref().is_none_or(|b| score > b.0) {
                    best = Some((score, Landmark { name: x.name, how }));
                }
            }
            self.marks[i] = best.map(|b| b.1);
        }
    }

    /// A new position.
    pub fn at(&mut self, fix: Fix) -> Now {
        self.at_with(fix, None)
    }

    /// A new position, with the street that matching found for it. A street that is not on the way tells of a wrong turn long
    /// before the distance does, also when it runs beside the way.
    pub fn at_with(&mut self, fix: Fix, street: Option<&On>) -> Now {
        if !(fix.at.0.is_finite() && fix.at.1.is_finite() && fix.when.is_finite()) {
            return self.tick(self.state.when);
        }
        let first = self.state.when == 0.0;
        let gap = if first {
            0.0
        } else {
            (fix.when - self.state.when).max(0.0)
        };
        let since = if first {
            0.0
        } else {
            (fix.when - self.state.last_real).max(0.0)
        };
        // A jump that nobody can drive is not believed until the next ones agree with it.
        if !first {
            let here = self.point(self.state.gone);
            let can = (self.state.speed.max(fix.speed.max(0.0) as f64) * 1.8 + 14.0) * since.max(1.0)
                + fix.off.clamp(5.0, 80.0) as f64;
            let away = metres(here, fix.at);
            if away > can.max(60.0) && self.state.off_since.is_none() {
                let count = match self.state.jump {
                    Some((p, w, n)) if metres(p, fix.at) < 14.0 + 40.0 * (fix.when - w).clamp(0.5, 10.0) => n + 1,
                    _ => 1,
                };
                self.state.jump = Some((fix.at, fix.when, count));
                if count < 4 {
                    return self.tick(fix.when);
                }
            }
        }
        self.state.jump = None;
        let (gone, off) = self.follow(&fix, since, first);
        let moving = fix.speed > 1.0 || (fix.speed < 0.0 && self.state.speed > 1.0);
        let motor = matches!(self.way.by, By::Car | By::Motorbike);
        // The way starts and ends beside the street, and nobody is off it there.
        let end = self.whole() - gone;
        let edge = gone < 40.0 || end < 40.0;
        let wide = if motor { 32.0 } else { 22.0 } + (fix.off as f64).clamp(0.0, 60.0) * 0.9;
        let wide = if edge { wide.max(120.0) } else { wide };
        let way_heading = self.heading(gone) as f64;
        let wrong = (fix.heading >= 0.0 && fix.speed > if motor { 3.0 } else { 1.5 })
            .then(|| ((fix.heading as f64 - way_heading + 540.0).rem_euclid(360.0) - 180.0).abs());
        let other = street.is_some_and(|o| !self.has_street(o) && o.off < 15.0) && off > 9.0;
        let away = off > wide
            || (other && !edge && moving)
            || (off > 14.0 + fix.off as f64 * 0.5 && wrong.is_some_and(|w| w > 50.0) && !edge)
            || (wrong.is_some_and(|w| w > 130.0) && motor && !edge);
        if away && (moving || off > wide * 2.0) {
            self.state.off_count += 1;
            self.state.off_since.get_or_insert(fix.when);
        } else if !away {
            self.state.off_count = 0;
            self.state.off_since = None;
            self.state.told_off = false;
        }
        let long = self.state.off_since.map_or(0.0, |s| fix.when - s);
        let off_way = self.state.off_count >= 3 && (long >= 2.0 || off > wide * 2.5);
        let speed = if fix.speed >= 0.0 {
            fix.speed as f64
        } else if since > 0.2 {
            ((gone - self.state.gone) / since).clamp(0.0, 70.0)
        } else {
            self.state.speed
        };
        // How much slower than planned it really goes, learnt over some minutes.
        if !first && gap > 0.0 && gap < 30.0 && !away {
            let planned = self.time_at(gone) - self.time_at(self.state.gone);
            if planned > 0.0 || speed < 0.5 {
                let k = (gap / 400.0).min(0.1);
                let ratio = if planned > 0.05 {
                    (gap / planned).clamp(0.3, 4.0)
                } else {
                    2.0
                };
                self.state.pace += (ratio - self.state.pace) * k;
                self.state.pace = self.state.pace.clamp(0.6, 2.2);
            }
        }
        // Going back a little is the sensor, going back far is the person.
        self.state.gone = gone;
        self.state.speed = if first {
            speed
        } else {
            self.state.speed * 0.4 + speed * 0.6
        };
        self.state.when = fix.when;
        self.state.last_real = fix.when;
        let mut now = self.now(fix.when, off_way, false);
        now.speed = (speed * 3.6) as f32;
        now.too_fast = now.limit.is_some_and(|l| speed * 3.6 > l as f64 * 1.05 + 3.0);
        now
    }

    /// Time went on without a position. In a tunnel the last speed carries on, for up to three minutes.
    pub fn tick(&mut self, when: f64) -> Now {
        let s = &self.state;
        if s.when == 0.0 || !when.is_finite() || when <= s.when {
            return self.now(s.when, false, true);
        }
        let gap = when - s.when;
        let silent = when - s.last_real;
        let tunnel = self.tunnel_near(s.gone);
        let go = match tunnel {
            Some(end) if silent <= crate::matching::TUNNEL => {
                // Nobody is taken further than the end of the tunnel and a little.
                (s.gone + s.speed.max(2.0) * gap).min(end + 60.0).max(s.gone)
            }
            // Elsewhere only for some seconds.
            _ if silent <= 5.0 => s.gone + s.speed * gap,
            _ => s.gone,
        };
        self.state.gone = go.min(self.whole());
        self.state.when = when;
        self.now(when, false, true)
    }

    /// The end of a tunnel that somebody is in or comes to within 150 m.
    fn tunnel_near(&self, gone: f64) -> Option<f64> {
        let l = self.way.pieces.iter().filter(|p| p.tunnel);
        l.map(|p| (self.along[p.from as usize], self.along[p.to as usize]))
            .find(|(a, b)| gone > a - 150.0 && gone < b + 30.0)
            .map(|t| t.1)
    }

    fn has_street(&self, o: &On) -> bool {
        let k = |p: Point| {
            let s = crate::route::file::Spot::of(p);
            (s.x, s.y)
        };
        self.streets.contains(&(k(o.from), k(o.to)))
    }

    fn whole(&self) -> f64 {
        self.along.last().copied().unwrap_or(0.0)
    }

    /// Which piece of the line, and how far along it.
    fn piece(&self, gone: f64) -> (usize, f64) {
        let i = self
            .along
            .partition_point(|&m| m <= gone)
            .clamp(1, self.along.len() - 1);
        let long = self.along[i] - self.along[i - 1];
        (
            i - 1,
            if long > 0.0 {
                ((gone - self.along[i - 1]) / long).clamp(0.0, 1.0)
            } else {
                0.0
            },
        )
    }

    fn point(&self, gone: f64) -> Point {
        let (i, t) = self.piece(gone);
        let (a, b) = (self.way.line[i], self.way.line[i + 1]);
        (crate::lon(a.0 + crate::lon(b.0 - a.0) * t), a.1 + (b.1 - a.1) * t)
    }

    fn heading(&self, gone: f64) -> f32 {
        let (mut i, _) = self.piece(gone);
        // Very short pieces do not tell a direction.
        while i + 2 < self.along.len() && self.along[i + 1] - self.along[i] < 1.0 {
            i += 1;
        }
        bearing(self.way.line[i], self.way.line[i + 1]) as f32
    }

    fn time_at(&self, gone: f64) -> f64 {
        let (i, t) = self.piece(gone);
        self.time[i] + (self.time[i + 1] - self.time[i]) * t
    }

    /// Finds the place on the way that fits a position: near it, in the right direction, and not far from where the person
    /// should be by now. A way that crosses itself or comes back on the same street is followed in the right order.
    fn follow(&self, fix: &Fix, since: f64, first: bool) -> (f64, f64) {
        let expect = self.state.gone + self.state.speed * since.min(20.0);
        let ahead = self.state.speed.max(fix.speed.max(0.0) as f64).max(3.0) * since.min(180.0) * 1.6 + 120.0;
        let (low, high) = if first {
            (0.0, 400.0f64.max(self.whole() * 0.02))
        } else {
            (self.state.gone - 60.0, self.state.gone + ahead)
        };
        let from = self.along.partition_point(|&m| m < low).saturating_sub(1);
        let to = self.along.partition_point(|&m| m <= high).min(self.along.len() - 1);
        let mut best = (f64::INFINITY, self.state.gone, f64::INFINITY);
        for i in from..to.max(from + 1) {
            let Some((d, _, _, t)) = crate::nearest_on(&self.way.line[i..=i + 1], fix.at) else {
                continue;
            };
            let m = self.along[i] + (self.along[i + 1] - self.along[i]) * t;
            if m < low - 1.0 || m > high + 1.0 {
                continue;
            }
            let mut cost = d;
            if fix.heading >= 0.0 && fix.speed > 1.5 {
                let b = bearing(self.way.line[i], self.way.line[i + 1]);
                let w = ((fix.heading as f64 - b + 540.0).rem_euclid(360.0) - 180.0).abs();
                cost += (w - 25.0).max(0.0) * 0.35;
            }
            if !first {
                cost += (m - expect).abs() * if m < self.state.gone { 0.12 } else { 0.03 };
            }
            if cost < best.0 {
                best = (cost, m, d);
            }
        }
        // Nothing near: perhaps the person took a short cut and is on a later part of the way.
        if best.2 > 60.0 {
            if let Some((d, _, i, t)) = self.finder.nearest(&self.way.line, fix.at) {
                let m = self.along[i] + (self.along[i + 1] - self.along[i]) * t;
                let b = bearing(self.way.line[i], self.way.line[i + 1]);
                let same = fix.heading < 0.0
                    || fix.speed < 1.5
                    || ((fix.heading as f64 - b + 540.0).rem_euclid(360.0) - 180.0).abs() < 60.0;
                if d < 25.0 && same && (m > self.state.gone || first) && !self.skips_a_stop(m) {
                    return (m, d);
                }
            }
        }
        // Standing still, the place on the way stands too.
        if !first && fix.speed >= 0.0 && fix.speed < 0.7 && best.2 < 40.0 && (best.1 - self.state.gone).abs() < 25.0 {
            return (self.state.gone, best.2);
        }
        (best.1, best.2)
    }

    fn skips_a_stop(&self, to: f64) -> bool {
        let stops = self.way.steps.iter().filter(|s| s.act == Act::Stop);
        stops
            .map(|s| self.along[s.at as usize])
            .any(|m| m > self.state.gone + 30.0 && m < to - 5.0)
    }

    fn turn(&self, i: usize, gone: f64) -> Turn {
        let step = self.way.steps[i].clone();
        let m = self.along[step.at as usize];
        let landmark = self.marks.get(i).cloned().flatten();
        Turn {
            index: i,
            metres: (m - gone).max(0.0),
            seconds: ((self.time_at(m) - self.time_at(gone)) * self.state.pace).max(0.0),
            text: self.talk_act(&step, None),
            landmark,
            step,
        }
    }

    fn talk_act(&self, s: &Step, mark: Option<&Landmark>) -> String {
        let t = self.talk.act(s, mark, false);
        let mut c = t.chars();
        c.next()
            .map(|f| f.to_uppercase().chain(c).collect())
            .unwrap_or_default()
    }

    fn now(&mut self, when: f64, off_way: bool, guessed: bool) -> Now {
        let gone = self.state.gone;
        let motor = matches!(self.way.by, By::Car | By::Motorbike);
        let passed = |s: &Step| self.along[s.at as usize] + if motor { 4.0 } else { 2.0 };
        let last = self.way.steps.len() - 1;
        let next = (0..=last)
            .find(|&i| self.way.steps[i].act != Act::Start && passed(&self.way.steps[i]) > gone)
            .unwrap_or(last);
        let turn = self.turn(next, gone);
        let after = (next + 1..=last).find(|&i| self.way.steps[i].act != Act::Start);
        let then = after
            .map(|i| self.turn(i, gone))
            .filter(|t| t.metres - turn.metres < 400.0);
        let left = (self.whole() - gone).max(0.0);
        let seconds_left = ((self.time[self.time.len() - 1] - self.time_at(gone)) * self.state.pace).max(0.0);
        let (i, _) = self.piece(gone);
        let piece = self
            .way
            .pieces
            .iter()
            .find(|p| (p.from as usize) <= i && (p.to as usize) > i);
        let sign = piece.map(|p| p.limit).filter(|&l| l > 0);
        let usual = piece.and_then(|p| usual_limit(&self.state.ways.country, p.kind, p.town >= 2));
        let limit = if motor { sign.or(usual) } else { None };
        let ahead: Vec<Alert> = self
            .things
            .iter()
            .filter(|t| t.metres > gone && t.metres < gone + VIEW && self.may_tell(t.kind))
            .map(|t| Alert {
                kind: t.kind,
                at: t.at,
                metres: t.metres - gone,
            })
            .collect();
        let leg = self
            .way
            .legs
            .iter()
            .position(|l| self.along[l.to as usize] > gone + 1.0)
            .unwrap_or(self.way.legs.len().max(1) - 1);
        let near = if motor { 22.0 } else { 12.0 };
        let arrived_now = left < near && !off_way && !self.state.arrived && when > 0.0;
        let say = if off_way {
            self.say_off(when)
        } else if arrived_now {
            self.state.arrived = true;
            self.say_arrived(last, when)
        } else if self.state.arrived || when == 0.0 {
            None
        } else {
            self.say(next, &turn, then.as_ref(), limit, when)
        };
        let near_turn = turn.metres < 700.0 && (turn.seconds < 45.0 || turn.metres < 250.0);
        Now {
            on: self.point(gone),
            heading: self.heading(gone),
            gone,
            left,
            seconds_left,
            arrive: (when + seconds_left).round() as i64,
            lanes: if near_turn { turn.step.lanes.clone() } else { vec![] },
            turn,
            then,
            limit,
            limit_is_usual: limit.is_some() && sign.is_none(),
            speed: (self.state.speed * 3.6) as f32,
            too_fast: false,
            ahead,
            say,
            off_way,
            guessed,
            leg,
            arrived: self.state.arrived,
        }
    }

    fn may_tell(&self, k: AlertKind) -> bool {
        match k {
            AlertKind::Camera => cameras_allowed(&self.state.ways.country) && !self.way.by.is_foot(),
            AlertKind::Railway => true,
            _ => !self.way.by.is_foot(),
        }
    }

    fn say_off(&mut self, when: f64) -> Option<Say> {
        if self.state.told_off || self.state.ways.level == Level::Nothing {
            return None;
        }
        self.state.told_off = true;
        self.state.said_at = when;
        Some(Say {
            text: self.talk.plain("new_way"),
            kind: SayKind::OffWay,
            knock: Some(Knock::Long),
        })
    }

    fn say_arrived(&mut self, last: usize, when: f64) -> Option<Say> {
        self.state.said_at = when;
        if matches!(self.state.ways.level, Level::Nothing | Level::Alerts) {
            return None;
        }
        Some(Say {
            text: self.talk_act(&self.way.steps[last], None),
            kind: SayKind::Arrive,
            knock: Some(Knock::Long),
        })
    }

    fn said(&self, i: usize) -> u8 {
        self.state.said.iter().find(|s| s.0 == i).map_or(0, |s| s.1)
    }

    fn note(&mut self, i: usize, bits: u8, when: f64) {
        match self.state.said.iter_mut().find(|s| s.0 == i) {
            Some(s) => s.1 |= bits,
            None => self.state.said.push((i, bits)),
        }
        // Only the last ones matter.
        let old = self.state.said.len().saturating_sub(12);
        self.state.said.drain(..old);
        self.state.said_at = when;
    }

    /// The right words at the right moment.
    fn say(&mut self, i: usize, turn: &Turn, then: Option<&Turn>, limit: Option<u8>, when: f64) -> Option<Say> {
        let level = self.state.ways.level;
        if level == Level::Nothing {
            return None;
        }
        let quiet = when - self.state.said_at;
        let speak = matches!(level, Level::All | Level::Less);
        if !self.state.started {
            self.state.started = true;
            if speak {
                self.state.said_at = when;
                let s = &self.way.steps[0];
                let street = if s.name.is_empty() { &s.number } else { &s.name };
                // The first 30 m tell the direction better than the first piece.
                let to = self.point((self.state.gone + 30.0).min(self.whole()));
                let mut text = self.talk.start(bearing(self.point(self.state.gone), to), street);
                if turn.metres < 60.0 {
                    text = self.talk.with("then", &[("act", &text), ("next", &self.short(turn))]);
                    self.note(i, 3, when);
                }
                return Some(Say {
                    text,
                    kind: SayKind::Start,
                    knock: None,
                });
            }
        }
        if speak {
            if let Some(s) = self.say_turn(i, turn, then, when, quiet) {
                return Some(s);
            }
        }
        // Alerts wait while a turn is close or was just said.
        let speed = self.state.speed.max(1.0);
        let busy = speak && turn.metres / speed < 5.0;
        if !self.state.ways.alerts || busy || quiet < 4.0 {
            return None;
        }
        let gone = self.state.gone;
        for n in 0..self.things.len() {
            let (kind, m) = (self.things[n].kind, self.things[n].metres);
            // Early enough to slow down gently, and never for something that is nearly passed.
            let early = (speed * 11.0).clamp(60.0, 500.0);
            if m < gone + speed * 2.0 || m > gone + early || self.state.alerts.contains(&n) || !self.may_tell(kind) {
                continue;
            }
            self.state.alerts.insert(n);
            let shown_only = matches!(kind, AlertKind::Zebra);
            if shown_only {
                continue; // seen on the screen, not said
            }
            self.state.said_at = when;
            let key = match kind {
                AlertKind::Camera if limit.is_some() => "camera_limit",
                AlertKind::Camera => "camera",
                AlertKind::Bump => "bump",
                AlertKind::School => "school",
                AlertKind::Railway => "railway",
                AlertKind::BendLeft => "bend_left",
                AlertKind::BendRight => "bend_right",
                AlertKind::Zebra => "zebra",
            };
            let n = limit.map(|l| self.shown_speed(l)).unwrap_or_default();
            return Some(Say {
                text: self.talk.with(key, &[("n", &n)]),
                kind: SayKind::Alert,
                knock: None,
            });
        }
        None
    }

    fn shown_speed(&self, kmh: u8) -> String {
        if self.state.ways.units == Units::Metres {
            kmh.to_string()
        } else {
            // Signs in miles go in steps of five.
            (((kmh as f64 / 1.609_344) / 5.0).round() * 5.0).to_string()
        }
    }

    fn short(&self, t: &Turn) -> String {
        self.talk.act(&t.step, None, true)
    }

    /// What to say of the turn that comes: early with everything in it, and once more right before it in few words. On a fast
    /// road also a minute before it. Nobody hears the same sentence three times.
    fn say_turn(&mut self, i: usize, turn: &Turn, then: Option<&Turn>, when: f64, quiet: f64) -> Option<Say> {
        /// Told with some time left.
        const EARLY: u8 = 1;
        /// Told some seconds before it, because there was no time for early.
        const SOON: u8 = 2;
        const NOW: u8 = 4;
        /// The street or the landmark was named.
        const NAMED: u8 = 8;
        const FAR: u8 = 16;
        /// It was said how long the street goes on.
        const ON: u8 = 32;
        let act = turn.step.act;
        let foot = self.way.by.is_foot();
        let done = self.said(i);
        let speed = self.state.speed.max(if foot { 1.0 } else { 2.0 });
        let t = turn.metres / speed;
        let less = self.state.ways.level == Level::Less;
        let units = self.state.ways.units;
        let knock = match act {
            a if a.is_left() => Some(Knock::Left),
            a if a.is_right() => Some(Knock::Right),
            Act::UTurn | Act::Stop | Act::Roundabout => Some(Knock::Long),
            _ => None,
        };
        // How long the street goes on, when nothing has to be done for a while.
        let before = i.checked_sub(1).map(|b| &self.way.steps[b]);
        if let Some(b) = before.filter(|b| b.act != Act::Start && done == 0 && !less) {
            let since = self.state.gone - self.along[b.at as usize];
            if turn.metres > if foot { 700.0 } else { 1_500.0 }
                && t > 75.0
                && quiet > 4.0
                && (15.0..400.0).contains(&since)
            {
                let street = if b.name.is_empty() { &b.number } else { &b.name };
                let d = self.talk.distance(turn.metres, units);
                let key = if street.is_empty() { "continue" } else { "continue_on" };
                let text = self.talk.with(key, &[("street", street), ("distance", &d)]);
                self.note(i, ON, when);
                return Some(Say {
                    text,
                    kind: SayKind::Early,
                    knock: None,
                });
            }
        }
        // The end is told once before it, and when it is reached.
        if act == Act::Arrive || act == Act::Stop {
            if act == Act::Stop && turn.metres < if foot { 10.0 } else { 18.0 } && done & NOW == 0 {
                self.note(i, 7, when);
                return Some(Say {
                    text: self.talk_act(&turn.step, None),
                    kind: SayKind::Stop,
                    knock,
                });
            }
            if t < 25.0 && turn.metres > 40.0 && done & EARLY == 0 && quiet > 3.0 {
                self.note(i, 3, when);
                let d = self.talk.distance(turn.metres, units);
                let key = if act == Act::Arrive { "arrive_soon" } else { "stop_soon" };
                return Some(Say {
                    text: self.talk.with(key, &[("distance", &d)]),
                    kind: SayKind::Early,
                    knock: None,
                });
            }
            return None;
        }
        // The one after it, when there is no time to say it on its own.
        let gap = then.map(|n| (n.metres - turn.metres) / speed);
        let chained = then.filter(|n| gap.is_some_and(|g| g < 9.0) && !matches!(n.step.act, Act::Stop));
        let mark = turn.landmark.as_ref();
        let small = matches!(act, Act::Straight | Act::Merge);
        let near = if foot { 7.0 } else { 28.0 };
        let named = |s: &Self| s.talk.act(&turn.step, mark, false);
        let (mut text, kind, bits);
        if done & NOW == 0 && (t <= 4.6 || turn.metres < near) {
            // A sentence that is not over yet comes first.
            if quiet < 2.6 && turn.metres > if foot { 2.0 } else { 9.0 } {
                return None;
            }
            // Just said, or told once as somebody wants it: that is enough.
            if small || (done & SOON != 0 && (less || quiet < 6.0)) {
                self.note(i, NOW, self.state.said_at);
                return None;
            }
            text = if done & NAMED == 0 {
                named(self)
            } else if act == Act::Roundabout {
                self.talk.exit(turn.step.exit)
            } else {
                self.talk.act(&turn.step, None, true)
            };
            (kind, bits) = (SayKind::Now, 7 | NAMED);
        } else if t <= 10.5 && done & (EARLY | SOON | NOW) == 0 && quiet > 2.5 {
            text = named(self);
            if turn.metres > 45.0 && mark.is_none() && !less {
                text = fill_in(&self.talk, &self.talk.distance(turn.metres, units), &text);
            }
            (kind, bits) = (SayKind::Soon, SOON | NAMED);
        } else if (13.0..=25.0).contains(&t) && done & (EARLY | SOON | NOW) == 0 && !less && quiet > 3.5 && !small {
            text = fill_in(&self.talk, &self.talk.distance(turn.metres, units), &named(self));
            (kind, bits) = (SayKind::Early, EARLY | NAMED);
        } else if (45.0..=70.0).contains(&t) && speed > 17.0 && done & !ON == 0 && !less && quiet > 8.0 && !small {
            text = fill_in(&self.talk, &self.talk.distance(turn.metres, units), &named(self));
            (kind, bits) = (SayKind::Early, FAR);
        } else {
            return None;
        }
        self.note(i, bits, when);
        if let Some(n) = chained.filter(|_| kind != SayKind::Early && self.said(i) & 64 == 0) {
            text = self.talk.with("then", &[("act", &text), ("next", &self.short(n))]);
            self.note(n.index, SOON, when);
            self.note(i, 64, when);
        }
        let mut c = text.chars();
        let text = c
            .next()
            .map(|f| f.to_uppercase().chain(c).collect())
            .unwrap_or_default();
        let knock = knock.filter(|_| kind == SayKind::Now);
        Some(Say { text, kind, knock })
    }

    /// What will be said next, up to `most` sentences within a minute and a half at this speed. A voice that takes time to
    /// speak has them ready then.
    pub fn coming(&mut self, most: usize) -> Vec<String> {
        let kept = self.state.clone();
        let mut out = vec![];
        if kept.when > 0.0 && !kept.arrived && kept.off_since.is_none() {
            let speed = kept.speed.max(if self.way.by.is_foot() { 1.2 } else { 5.0 });
            for s in 1..=90 {
                self.state.gone = (kept.gone + speed * s as f64).min(self.whole());
                self.state.speed = speed;
                if let Some(x) = self.now(kept.when + s as f64, false, false).say {
                    out.push(x.text);
                    if out.len() >= most {
                        break;
                    }
                }
            }
        }
        self.state = kept;
        out
    }
}

fn fill_in(t: &Talk, distance: &str, act: &str) -> String {
    t.with("in", &[("distance", distance), ("act", act)])
}

/// Bends that a car cannot take at the speed that is driven before them.
fn bends(way: &Found, along: &[f64], time: &[f64]) -> Vec<Ahead> {
    let mut out: Vec<Ahead> = vec![];
    if !matches!(way.by, By::Car | By::Motorbike) {
        return out;
    }
    let turns: Vec<f64> = way.steps.iter().map(|s| along[s.at as usize]).collect();
    let n = way.line.len();
    let mut i = 1;
    while i + 1 < n {
        // The direction 25 m before and behind each point gives how tight it is.
        let m = along[i];
        let a = along.partition_point(|&x| x < m - 25.0).min(i - 1);
        let b = along.partition_point(|&x| x < m + 25.0).clamp(i + 1, n - 1);
        let (p, q, r) = (way.line[a], way.line[i], way.line[b]);
        let turn = (bearing(q, r) - bearing(p, q) + 540.0).rem_euclid(360.0) - 180.0;
        let long = (along[b] - along[a]) / 2.0;
        let radius = long / turn.abs().to_radians().max(1e-6);
        // The speed over the 200 m before it.
        let c = along.partition_point(|&x| x < m - 200.0).min(i - 1);
        let speed = (m - along[c]) / (time[i] - time[c]).max(0.1);
        let sharp = turn.abs() > 40.0 && radius < 60.0 && speed > 12.5 && speed * speed / radius > 3.5;
        let at_turn = turns.iter().any(|t| (t - m).abs() < 60.0);
        let again = out.last().is_some_and(|o| m - o.metres < 150.0);
        if sharp && !at_turn && !again && m > 100.0 {
            out.push(Ahead {
                kind: if turn < 0.0 {
                    AlertKind::BendLeft
                } else {
                    AlertKind::BendRight
                },
                metres: m,
                at: q,
            });
        }
        i += 1;
    }
    out
}

#[cfg(test)]
mod tests;
