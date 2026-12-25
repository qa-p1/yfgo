//! From a list of streets to everything that the app shows of a way: its line, what each piece is like, and the turns.
use super::cost::{bend, Profile, Wish};
use super::facts::{Kind, Surface};
use super::file::{Spot, NO_HEIGHT};
use super::find::{Raw, Snap};
use super::net::Net;
use crate::{By, Point};
use serde::{Deserialize, Serialize};

/// What the map knows of a street and the route files do not.
#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct StreetFacts {
    pub name: String,
    /// The number of the road, such as `NH 44`.
    pub number: String,
    /// The arrows on the lanes as OpenStreetMap writes them, in the direction that was asked: `left|through;right`.
    pub lanes: String,
    /// The town on the sign.
    pub toward: String,
}

/// Somebody who can match a piece of a street with the streets of the map: within 12 m and 20 degrees.
pub trait Names: Send + Sync {
    fn street(&self, a: Point, b: Point) -> Option<StreetFacts>;
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Serialize, Deserialize)]
pub enum Arrow {
    None,
    SharpLeft,
    Left,
    SlightLeft,
    Through,
    SlightRight,
    Right,
    SharpRight,
    Reverse,
}

#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Lane {
    pub arrows: Vec<Arrow>,
    /// Whether it goes your way.
    pub good: bool,
}

/// What to do at one place of the way.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Serialize, Deserialize)]
pub enum Act {
    Start,
    Straight,
    SlightLeft,
    Left,
    SharpLeft,
    SlightRight,
    Right,
    SharpRight,
    UTurn,
    KeepLeft,
    KeepRight,
    /// Leave the large road.
    ExitLeft,
    ExitRight,
    Merge,
    Roundabout,
    Ferry,
    StairsUp,
    StairsDown,
    /// One of the stops on the way.
    Stop,
    Arrive,
}

impl Act {
    pub fn is_left(self) -> bool {
        matches!(
            self,
            Act::SlightLeft | Act::Left | Act::SharpLeft | Act::KeepLeft | Act::ExitLeft
        )
    }
    pub fn is_right(self) -> bool {
        matches!(
            self,
            Act::SlightRight | Act::Right | Act::SharpRight | Act::KeepRight | Act::ExitRight
        )
    }
}

#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Step {
    pub act: Act,
    /// Which point of the line.
    pub at: u32,
    /// Metres and seconds from the start.
    pub metres: f64,
    pub seconds: f64,
    /// Degrees, right is more than 0.
    pub angle: f32,
    /// The street after it.
    pub name: String,
    pub number: String,
    pub toward: String,
    /// Which exit of a roundabout, 0 for anything else.
    pub exit: u8,
    pub lanes: Vec<Lane>,
    /// For a stop and the arrival: the side of the street where it is, -1 left, 1 right, 0 not sure.
    pub side: i8,
}

/// A piece of the way that is the same from its start to its end.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Piece {
    /// From which point of the line to which.
    pub from: u32,
    pub to: u32,
    pub metres: f64,
    pub seconds: f64,
    pub kind: Kind,
    pub link: bool,
    pub surface: Surface,
    /// km/h, 0 when no sign is known.
    pub limit: u8,
    pub lit: Option<bool>,
    pub toll: bool,
    pub bridge: bool,
    pub tunnel: bool,
    pub roundabout: bool,
    /// Classes from 0, nothing known, to 6.
    pub noise: u8,
    pub traffic: u8,
    pub green: u8,
    pub town: u8,
    pub lanes: u8,
    /// Percent from its start to its end.
    pub slope: f32,
}

/// Things on the way that somebody may want to know before choosing it.
#[derive(Clone, Copy, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Has {
    pub toll: bool,
    pub toll_metres: f64,
    pub motorway: bool,
    pub ferry: bool,
    pub tunnel: bool,
    pub unpaved_metres: f64,
    pub steps: bool,
    pub signals: u32,
    /// Metres on streets with lamps, and where nobody wrote whether there are some.
    pub lit_metres: f64,
    pub unknown_light_metres: f64,
    /// For wheels: crossings of which the kerb is not known.
    pub unknown_kerbs: u32,
}

/// A thing beside or on the way that is worth a word in guidance.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Thing {
    pub kind: super::cost::SignKind,
    /// Metres from the start.
    pub metres: f64,
    pub at: Point,
}

/// One street of the way, so that it is found again after the app was closed.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Track {
    pub a: (i32, i32),
    pub b: (i32, i32),
    pub long: f32,
}

/// One part of a trip, between two stops.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Leg {
    /// The points of the line where it begins and ends.
    pub from: u32,
    pub to: u32,
    pub metres: f64,
    pub seconds: f64,
    /// Whether the stop at its end is only there to bend the line.
    pub silent: bool,
    /// Which of the `track` are its streets.
    pub track: (u32, u32),
    /// How far along the first and the last street it begins and ends.
    pub parts: (f32, f32),
}

/// Why somebody would take this way. The number belongs to the word: seconds, metres or percent.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub enum Why {
    /// No other one that was found takes less time.
    Fastest,
    /// So many metres shorter than the fastest.
    Shorter(f64),
    Shortest,
    /// So many percent less of it on loud roads.
    Calmer(f64),
    /// So many percent more shade.
    MoreShade(f64),
    /// So many percent more lit streets.
    MoreLight(f64),
    NoToll,
    /// So many metres less to climb.
    LessClimb(f64),
    FewerTurns(u32),
    NoSteps,
    /// So many percent of it on streets where the person never was.
    New(f64),
    /// So many seconds slower than the fastest, and that is all there is to say.
    Slower(f64),
}

/// A way that was found, with everything that the app shows of it.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Found {
    pub by: By,
    pub wish: Wish,
    pub line: Vec<Point>,
    /// Metres above the sea at each point of the line. Empty when no height is known.
    pub heights: Vec<f32>,
    pub metres: f64,
    pub seconds: f64,
    pub climb: f64,
    pub descent: f64,
    pub pieces: Vec<Piece>,
    pub steps: Vec<Step>,
    pub things: Vec<Thing>,
    pub legs: Vec<Leg>,
    pub has: Has,
    pub why: Why,
    /// The share of the way in the shade, from 0 to 1, when somebody could tell.
    pub shade: Option<f32>,
    /// Metres between the asked places and the street.
    pub off_start: f64,
    pub off_end: f64,
    /// What the search compared.
    pub cost: f64,
    pub track: Vec<Track>,
    /// What the trip avoids and what it is driven with, so that a new way after a wrong turn keeps to it.
    pub avoid: super::cost::Avoid,
    pub vehicle: Option<super::cost::Vehicle>,
    pub blocked: Vec<Vec<Point>>,
}

impl Found {
    /// The share of the way on loud roads, from 0 to 1.
    pub fn loud(&self) -> f64 {
        let l = |p: &Piece| {
            if p.kind <= Kind::Primary {
                1.0
            } else {
                p.noise.max(p.traffic) as f64 / 12.0
            }
        };
        self.pieces.iter().map(|p| p.metres * l(p)).sum::<f64>() / self.metres.max(1.0)
    }
    /// The way as bytes, to keep it or to send it to another device.
    pub fn save(&self) -> crate::Result<Vec<u8>> {
        let text = serde_json::to_vec(self).map_err(|e| crate::Error::Broken(e.to_string()))?;
        Ok(zstd::encode_all(text.as_slice(), 3)?)
    }

    pub fn load(data: &[u8]) -> crate::Result<Self> {
        use std::io::Read;
        let mut text = vec![];
        zstd::stream::read::Decoder::new(data)?
            .take(256 << 20)
            .read_to_end(&mut text)?;
        let f: Found = serde_json::from_slice(&text).map_err(|e| crate::Error::Broken(e.to_string()))?;
        f.is_whole()
            .then_some(f)
            .ok_or_else(|| crate::Error::Broken("the saved way is damaged".into()))
    }

    /// Whether all its numbers point to something that is there.
    pub fn is_whole(&self) -> bool {
        let n = self.line.len();
        let fits = |i: u32| (i as usize) < n;
        n > 1
            && !self.steps.is_empty()
            && (self.heights.is_empty() || self.heights.len() == n)
            && self.steps.iter().all(|s| fits(s.at))
            && self.pieces.iter().all(|p| fits(p.from) && fits(p.to) && p.from < p.to)
            && self
                .legs
                .iter()
                .all(|l| fits(l.from) && fits(l.to) && l.track.0 <= l.track.1 && l.track.1 as usize <= self.track.len())
            && self.line.iter().all(|p| p.0.is_finite() && p.1.is_finite())
    }

    /// The turns that a person has to make.
    pub fn turns(&self) -> usize {
        let no = |a: Act| matches!(a, Act::Start | Act::Stop | Act::Arrive | Act::Straight | Act::Merge);
        self.steps.iter().filter(|s| !no(s.act)).count()
    }
}

/// A part of a line of points with heights, by shares of its length.
fn cut(line: &[(Spot, i16)], from: f32, to: f32) -> Vec<(Point, i16)> {
    let mut at = vec![0.0];
    for w in line.windows(2) {
        at.push(at[at.len() - 1] + w[0].0.metres_to(w[1].0));
    }
    let all = at[at.len() - 1];
    let (a, b) = (all * from as f64, all * to as f64);
    if from <= 0.0 && to >= 1.0 {
        return line.iter().map(|p| (p.0.point(), p.1)).collect();
    }
    let spot = |m: f64| -> (Point, i16) {
        let i = at.partition_point(|&x| x < m).clamp(1, at.len() - 1);
        let t = ((m - at[i - 1]) / (at[i] - at[i - 1]).max(1e-9)).clamp(0.0, 1.0);
        let (p, q) = (line[i - 1].0, line[i].0);
        let x = Spot {
            x: p.x + (p.east_to(q) as f64 * t).round() as i32,
            y: p.y + ((q.y - p.y) as f64 * t).round() as i32,
        };
        let h = match (line[i - 1].1, line[i].1) {
            (NO_HEIGHT, h) | (h, NO_HEIGHT) => h,
            (g, h) => (g as f64 + (h as f64 - g as f64) * t).round() as i16,
        };
        (x.tidy().point(), h)
    };
    let mut out = vec![spot(a)];
    out.extend(
        (0..line.len())
            .filter(|&i| at[i] > a + 0.05 && at[i] < b - 0.05)
            .map(|i| (line[i].0.point(), line[i].1)),
    );
    out.push(spot(b));
    out
}

/// Puts the legs together.
pub struct Maker<'a> {
    pub net: &'a mut Net,
    pub profile: &'a mut Profile,
    pub names: Option<&'a dyn Names>,
}

struct Draft {
    line: Vec<Point>,
    heights: Vec<i16>,
}

impl Maker<'_> {
    pub fn make(&mut self, raws: &[Raw], silent: &[bool], asked: &[Point]) -> Found {
        let mut d = Draft {
            line: vec![],
            heights: vec![],
        };
        // All small streets at the crossings of the way are needed now, to tell which turn is meant.
        let spots: Vec<Spot> = raws
            .iter()
            .flat_map(|r| r.ways.iter().map(|&w| self.net.end(w)))
            .map(|n| self.net.nodes[n as usize].at)
            .collect();
        self.net.need_spots(&spots);
        let mut f = Found {
            by: self.profile.by(),
            wish: self.profile.wish,
            line: vec![],
            heights: vec![],
            metres: 0.0,
            seconds: 0.0,
            climb: 0.0,
            descent: 0.0,
            pieces: vec![],
            steps: vec![],
            things: vec![],
            legs: vec![],
            has: Has::default(),
            why: Why::Fastest,
            shade: None,
            off_start: raws.first().map_or(0.0, |r| r.from.off as f64),
            off_end: raws.last().map_or(0.0, |r| r.to.off as f64),
            cost: raws.iter().map(|r| r.cost as f64).sum(),
            track: vec![],
            avoid: self.profile.avoid,
            vehicle: self.profile.vehicle.clone(),
            blocked: self.profile.blocked.iter().map(|b| b.ring().to_vec()).collect(),
        };
        for (i, r) in raws.iter().enumerate() {
            let quiet = silent.get(i + 1).copied().unwrap_or(false) && i + 1 < raws.len();
            let before = silent.get(i).copied().unwrap_or(false) && i > 0;
            self.leg(
                r,
                &mut d,
                &mut f,
                (before, quiet),
                asked.get(i + 1).copied(),
                i + 1 == raws.len(),
            );
        }
        tidy_steps(&mut f.steps);
        self.steps_names(&mut f.steps, raws);
        if d.heights.iter().any(|&h| h != NO_HEIGHT) {
            f.heights = fill(&d.heights);
            (f.climb, f.descent) = climb(&f.heights);
        }
        f.line = d.line;
        let along = super::along(&f.line);
        for p in &mut f.pieces {
            if let (Some(a), Some(b)) = (f.heights.get(p.from as usize), f.heights.get(p.to as usize)) {
                let m = along[p.to as usize] - along[p.from as usize];
                p.slope = if m > 30.0 {
                    ((b - a) as f64 / m * 100.0) as f32
                } else {
                    0.0
                };
            }
        }
        if let Some(s) = &self.profile.shade {
            let (mut sum, mut all) = (0.0, 0.0);
            for p in &f.pieces {
                let line = &f.line[p.from as usize..=p.to as usize];
                sum += p.metres * s(line, self.profile.when).clamp(0.0, 1.0) as f64;
                all += p.metres;
            }
            f.shade = (all > 0.0).then_some((sum / all) as f32);
        }
        f
    }

    fn leg(&mut self, r: &Raw, d: &mut Draft, f: &mut Found, silent: (bool, bool), goal: Option<Point>, last: bool) {
        let by = self.profile.by();
        let part_of = |s: &Snap, w: u32| if w & 1 == 0 { s.part } else { 1.0 - s.part };
        let first_point = d.line.len().saturating_sub(1) as u32;
        let (metres, seconds) = (f.metres, f.seconds);
        let track = f.track.len() as u32;
        if !silent.0 {
            f.steps.push(Step {
                act: Act::Start,
                at: first_point,
                metres,
                seconds,
                angle: 0.0,
                name: String::new(),
                number: String::new(),
                toward: String::new(),
                exit: 0,
                lanes: vec![],
                side: 0,
            });
        }
        let count = r.ways.len();
        // The number of the exit and the step, while the way goes around.
        let mut round: Option<(usize, u8, i32)> = None;
        for (i, &w) in r.ways.iter().enumerate() {
            let from = if i == 0 { part_of(&r.from, w) } else { 0.0 };
            let to = if i + 1 == count { part_of(&r.to, w) } else { 1.0 };
            let line = cut(&self.net.line(w), from, to.max(from));
            let begin = d.line.len().saturating_sub(1);
            let begin = if d.line.is_empty() { 0 } else { begin };
            for (p, h) in line {
                if d.line.last() != Some(&p) {
                    d.line.push(p);
                    d.heights.push(h);
                }
            }
            if d.line.len() == 1 {
                // A way of no length still is a line.
                d.line.push(d.line[0]);
                d.heights.push(d.heights[0]);
            }
            let end = d.line.len() - 1;
            let st = self.net.streets[(w >> 1) as usize];
            let part = (to - from).max(0.0) as f64;
            let m = st.long as f64 * part;
            let own = self.profile.seconds(self.net, w);
            let t = if own.is_finite() { own as f64 * part } else { m / 1.3 };
            f.metres += m;
            f.seconds += t;
            let x = *self.net.facts(w);
            let limit = if w & 1 == 0 { x.limits.0 } else { x.limits.1 };
            f.has.toll |= x.toll;
            f.has.toll_metres += if x.toll { m } else { 0.0 };
            f.has.motorway |= x.kind == Kind::Motorway;
            f.has.ferry |= x.kind == Kind::Ferry;
            f.has.tunnel |= x.tunnel;
            f.has.unpaved_metres += if x.surface.unpaved() { m } else { 0.0 };
            f.has.steps |= x.kind == Kind::Steps;
            match x.lit {
                Some(true) => f.has.lit_metres += m,
                None => f.has.unknown_light_metres += m,
                _ => {}
            }
            if end > begin {
                let p = Piece {
                    from: begin as u32,
                    to: end as u32,
                    metres: m,
                    seconds: t,
                    kind: x.kind,
                    link: x.link,
                    surface: x.surface,
                    limit,
                    lit: x.lit,
                    toll: x.toll,
                    bridge: x.bridge,
                    tunnel: x.tunnel,
                    roundabout: x.roundabout,
                    noise: x.noise,
                    traffic: x.traffic,
                    green: x.green,
                    town: x.town,
                    lanes: x.lanes,
                    slope: 0.0,
                };
                match f.pieces.last_mut() {
                    Some(l) if same(l, &p) && l.to == p.from => {
                        l.to = p.to;
                        l.metres += p.metres;
                        l.seconds += p.seconds;
                    }
                    _ => f.pieces.push(p),
                }
            }
            let (a, b) = (
                self.net.nodes[self.net.start(w) as usize].at,
                self.net.nodes[self.net.end(w) as usize].at,
            );
            f.track.push(Track {
                a: (a.x, a.y),
                b: (b.x, b.y),
                long: st.long,
            });
            self.signs(w, d, f, begin, end);
            let Some(&next) = r.ways.get(i + 1) else { break };
            let n = self.net.end(w);
            self.net.arrive(n, false);
            let node = self.net.node_facts[self.net.nodes[n as usize].facts as usize];
            f.has.signals += node.signal as u32;
            if by == By::Wheels && node.zebra && !node.no_wheels {
                f.has.unknown_kerbs += 1;
            }
            // What stands at the crossing.
            use super::cost::SignKind as S;
            for (is, kind) in [
                (node.camera, S::Camera),
                (node.bump, S::Bump),
                (node.railway, S::Railway),
                (node.zebra && !node.signal, S::Zebra),
            ] {
                if is {
                    f.things.push(Thing {
                        kind,
                        metres: f.metres,
                        at: d.line[end],
                    });
                }
            }
            let y = *self.net.facts(next);
            if let Some((step, exits, heading)) = &mut round {
                if y.roundabout {
                    *exits += self.exits(n, w, next).min(1) as u8;
                } else {
                    let angle = bend(*heading, self.net.heading_out(next)) as f32;
                    if let Some(s) = f.steps.get_mut(*step) {
                        s.exit = *exits + 1;
                        s.angle = angle;
                        s.lanes = vec![];
                    }
                    round = None;
                }
            } else if y.roundabout && !by.is_foot() {
                round = Some((f.steps.len(), 0, self.net.heading_in(w)));
                f.steps.push(self.step(Act::Roundabout, end, f, 0.0));
            } else if let Some((act, angle)) = self.act(n, w, next) {
                f.steps.push(self.step(act, end, f, angle));
            }
            let turn = self.profile.turn(self.net, w, next);
            f.seconds += if turn.is_finite() { turn as f64 } else { 0.0 };
        }
        // A way that ends inside a roundabout has no exit to count.
        if let Some((step, exits, _)) = round {
            if let Some(s) = f.steps.get_mut(step) {
                s.exit = exits + 1;
            }
        }
        let end = d.line.len() as u32 - 1;
        if !silent.1 {
            let mut s = self.step(if last { Act::Arrive } else { Act::Stop }, end as usize, f, 0.0);
            if let (Some(g), Some(&w)) = (goal.filter(|_| r.to.off > 4.0), r.ways.last()) {
                let heading = r.to.heading + if w & 1 == 1 { 180.0 } else { 0.0 };
                let a = (crate::bearing(r.to.at, g) as f32 - heading).rem_euclid(360.0);
                s.side = if a > 180.0 { -1 } else { 1 };
            }
            f.steps.push(s);
        }
        f.legs.push(Leg {
            from: first_point,
            to: end,
            metres: f.metres - metres,
            seconds: f.seconds - seconds,
            silent: silent.1,
            track: (track, f.track.len() as u32),
            parts: (part_of(&r.from, r.ways[0]), part_of(&r.to, r.ways[count - 1])),
        });
    }

    fn signs(&self, w: u32, d: &Draft, f: &mut Found, begin: usize, end: usize) {
        let Some(s) = &self.profile.signs else { return };
        let line = &d.line[begin..=end];
        let long = self.net.streets[(w >> 1) as usize].long as f64;
        let before = f.metres - long.min(f.metres);
        let along = super::along(line);
        for sign in s.along(line) {
            if let Some((off, _, i, t)) = crate::nearest_on(line, sign.at) {
                if off < 25.0 {
                    let next = along[(i + 1).min(along.len() - 1)];
                    let metres = before + along[i] + (next - along[i]) * t;
                    // A long school lies beside many streets, and one word about it is enough.
                    let school = super::cost::SignKind::School;
                    let again = |o: &Thing| o.kind == school && (metres - o.metres).abs() < 300.0;
                    if sign.kind == school && f.things.iter().rev().take(50).any(again) {
                        continue;
                    }
                    f.things.push(Thing {
                        kind: sign.kind,
                        metres,
                        at: sign.at,
                    });
                }
            }
        }
    }

    fn step(&self, act: Act, at: usize, f: &Found, angle: f32) -> Step {
        Step {
            act,
            at: at as u32,
            metres: f.metres,
            seconds: f.seconds,
            angle,
            name: String::new(),
            number: String::new(),
            toward: String::new(),
            exit: 0,
            lanes: vec![],
            side: 0,
        }
    }

    /// The other ways out of a crossing that somebody could take by mistake: (way, bend).
    fn others(&mut self, n: u32, from: u32, into: u32) -> Vec<(u32, i32)> {
        let come = self.net.heading_in(from);
        let mut out: Vec<(u32, i32)> = vec![];
        for street in self.net.at(n).collect::<Vec<_>>() {
            for w in [street * 2, street * 2 + 1] {
                if self.net.start(w) != n
                    || w == into
                    || w == from ^ 1
                    || !self.profile.seconds(self.net, w).is_finite()
                {
                    continue;
                }
                let b = bend(come, self.net.heading_out(w));
                // The same street kept twice, or the one that was just used.
                let beside = self.net.beside_end(w ^ 1);
                if beside == self.net.beside_end(into ^ 1) || beside == self.net.beside_end(from) {
                    continue;
                }
                out.push((w, b));
            }
        }
        out
    }

    fn exits(&mut self, n: u32, from: u32, into: u32) -> usize {
        let l = self.others(n, from, into);
        // Drives and footways are nothing that somebody counts.
        let counts = |f: &super::facts::Facts| !f.roundabout && f.kind <= Kind::Living;
        l.iter().filter(|(w, _)| counts(self.net.facts(*w))).count()
    }

    /// What somebody has to do at a crossing, or nothing when the way simply goes on.
    fn act(&mut self, n: u32, from: u32, into: u32) -> Option<(Act, f32)> {
        let (x, y) = (*self.net.facts(from), *self.net.facts(into));
        let angle = bend(self.net.heading_in(from), self.net.heading_out(into));
        let out = |a| Some((a, angle as f32));
        if y.kind == Kind::Ferry && x.kind != Kind::Ferry {
            return out(Act::Ferry);
        }
        if y.kind == Kind::Steps && x.kind != Kind::Steps {
            let s = &self.net.streets[(into >> 1) as usize];
            let up = if into & 1 == 0 { s.up >= s.down } else { s.down >= s.up };
            return out(if up { Act::StairsUp } else { Act::StairsDown });
        }
        let foot = self.profile.by().is_foot();
        if from ^ 1 == into || (angle.abs() > 165 && !foot) {
            return out(Act::UTurn);
        }
        let others = self.others(n, from, into);
        if others.is_empty() {
            return None;
        }
        // Lanes to a yard or a car park are nothing that a driver takes for the way.
        let weight = |k: Kind| match k {
            Kind::Motorway | Kind::Trunk => 6,
            Kind::Primary => 5,
            Kind::Secondary => 4,
            Kind::Tertiary => 3,
            Kind::Road | Kind::Residential | Kind::Living | Kind::Cycleway | Kind::Pedestrian => 2,
            _ => 1,
        };
        let mine = weight(y.kind);
        let real: Vec<(u32, i32)> = others
            .iter()
            .copied()
            .filter(|(w, _)| {
                let k = weight(self.net.facts(*w).kind);
                foot || k > 1 || mine <= 1
            })
            .collect();
        let large = x.kind <= Kind::Trunk && !x.link;
        if y.link && !x.link && large && angle.abs() < 60 && !real.is_empty() {
            // An exit is on the side away from the road that goes on.
            let main = real
                .iter()
                .filter(|(w, _)| !self.net.facts(*w).link)
                .map(|o| o.1)
                .next();
            let left = main.map_or(angle < 0, |m| angle < m);
            return out(if left { Act::ExitLeft } else { Act::ExitRight });
        }
        if x.link && !y.link && y.kind <= Kind::Trunk && angle.abs() < 45 {
            return out(Act::Merge);
        }
        let forward: Vec<i32> = real.iter().map(|o| o.1).filter(|b| b.abs() < 50).collect();
        if angle.abs() < 50 && !forward.is_empty() {
            // Two ways go on. The one nearer to straight needs no word, if it is clearly so and no smaller.
            let nearest = forward.iter().map(|b| b.abs()).min().unwrap_or(180);
            let bigger = real
                .iter()
                .any(|(w, b)| b.abs() < 50 && weight(self.net.facts(*w).kind) > mine);
            // The road itself goes on, and only slip roads or much smaller streets leave it: nobody has to be told.
            let leaves = |w: u32| {
                let o = self.net.facts(w);
                (o.link && !y.link) || weight(o.kind) + 1 < mine
            };
            let goes_on = x.kind == y.kind && x.link == y.link && angle.abs() < 28;
            let alone = goes_on && real.iter().all(|&(w, b)| b.abs() >= 50 || leaves(w));
            let clear = alone || (angle.abs() + 20 < nearest && angle.abs() < 25 && !bigger);
            if !clear {
                let left = forward.iter().filter(|&&b| b < angle).count();
                let right = forward.iter().filter(|&&b| b > angle).count();
                if left == 0 && right > 0 {
                    return out(if angle < -28 { Act::SlightLeft } else { Act::KeepLeft });
                }
                if right == 0 && left > 0 {
                    return out(if angle > 28 { Act::SlightRight } else { Act::KeepRight });
                }
                return out(Act::Straight);
            }
            return None;
        }
        if angle.abs() < 28 {
            return None;
        }
        // The road bends and only small ones leave it: it is still the same road.
        let same = x.kind == y.kind && x.link == y.link;
        let biggest = real
            .iter()
            .map(|(w, _)| weight(self.net.facts(*w).kind))
            .max()
            .unwrap_or(0);
        if same && angle.abs() < 60 && (real.is_empty() || (mine >= 3 && biggest + 1 < mine)) {
            return None;
        }
        if real.is_empty() && same {
            return None;
        }
        out(match angle {
            a if a <= -120 => Act::SharpLeft,
            a if a <= -50 => Act::Left,
            a if a < 0 => Act::SlightLeft,
            a if a < 50 => Act::SlightRight,
            a if a < 120 => Act::Right,
            _ => Act::SharpRight,
        })
    }

    /// Asks for the name of the street after each step and for the lanes before it.
    fn steps_names(&mut self, steps: &mut [Step], raws: &[Raw]) {
        let Some(names) = self.names else { return };
        // Where each street of the way begins, in metres.
        let mut ways: Vec<(f64, u32)> = vec![];
        let mut m = 0.0;
        for r in raws {
            for (i, &w) in r.ways.iter().enumerate() {
                let from = if i > 0 {
                    0.0
                } else if w & 1 == 0 {
                    r.from.part
                } else {
                    1.0 - r.from.part
                };
                let to = if i + 1 < r.ways.len() {
                    1.0
                } else if w & 1 == 0 {
                    r.to.part
                } else {
                    1.0 - r.to.part
                };
                ways.push((m, w));
                m += self.net.streets[(w >> 1) as usize].long as f64 * (to - from).max(0.0) as f64;
            }
        }
        let ask = |net: &Net, w: u32, end: bool| {
            // The longest piece says best which street it is, at a crossing the last one.
            let l = net.points(w);
            let long = |i: &usize| crate::metres(l[*i], l[*i + 1]);
            let last = (0..l.len() - 1).rev().find(|i| long(i) > 12.0).filter(|_| end);
            let i = last.or_else(|| (0..l.len() - 1).max_by(|a, b| long(a).total_cmp(&long(b))))?;
            names.street(l[i], l[i + 1])
        };
        let mut known: Vec<(u32, Option<StreetFacts>)> = vec![];
        let next: Vec<f64> = steps.iter().skip(1).map(|s| s.metres).chain([f64::MAX]).collect();
        for (s, next) in steps.iter_mut().zip(next) {
            if matches!(s.act, Act::Arrive | Act::Stop) {
                continue;
            }
            let i = ways.partition_point(|w| w.0 < s.metres - 0.5);
            // A roundabout and a ramp have no name of their own: the street behind them has.
            let behind = ways[i.min(ways.len())..]
                .iter()
                .filter(|w| !self.net.facts(w.1).roundabout);
            let mut ramp = false;
            for &(from, w) in behind.take(12) {
                // What comes after the next turn is not this street, except at the end of a ramp.
                if from > next - 0.5 && !ramp {
                    break;
                }
                let f = self.net.facts(w);
                ramp = f.link;
                let got = match known.iter().find(|k| k.0 == w) {
                    Some(k) => k.1.clone(),
                    None => {
                        let g = ask(self.net, w, false);
                        known.push((w, g.clone()));
                        g
                    }
                };
                if let Some(g) = got.filter(|g| !(g.name.is_empty() && g.number.is_empty() && g.toward.is_empty())) {
                    (s.name, s.number, s.toward) = (g.name, g.number, g.toward);
                    break;
                }
                let link = f.link;
                if !link && self.net.streets[(w >> 1) as usize].long > 60.0 {
                    break; // a street without a name is said to be one
                }
            }
            let before = i.checked_sub(1).and_then(|i| ways.get(i));
            if let Some(&(_, w)) = before.filter(|_| s.act != Act::Start) {
                if let Some(g) = ask(self.net, w, true) {
                    s.lanes = lanes(&g.lanes, s.act);
                }
            }
        }
    }
}

fn same(a: &Piece, b: &Piece) -> bool {
    let k = |p: &Piece| {
        let flags = (p.toll, p.bridge, p.tunnel, p.roundabout, p.link, p.lit);
        (
            p.kind,
            p.surface,
            p.limit,
            flags,
            (p.noise, p.traffic, p.green, p.town, p.lanes),
        )
    };
    k(a) == k(b)
}

/// Reads `left|through;right` and says which lanes go the way of the act.
pub fn lanes(text: &str, act: Act) -> Vec<Lane> {
    if text.is_empty() {
        return vec![];
    }
    let mut l: Vec<Lane> = text
        .split('|')
        .take(16)
        .map(|lane| Lane {
            arrows: lane
                .split(';')
                .map(|a| match a.trim() {
                    "left" => Arrow::Left,
                    "slight_left" | "merge_to_left" => Arrow::SlightLeft,
                    "sharp_left" => Arrow::SharpLeft,
                    "right" => Arrow::Right,
                    "slight_right" | "merge_to_right" => Arrow::SlightRight,
                    "sharp_right" => Arrow::SharpRight,
                    "through" => Arrow::Through,
                    "reverse" => Arrow::Reverse,
                    _ => Arrow::None,
                })
                .collect(),
            good: false,
        })
        .collect();
    use Arrow as R;
    // The arrows that fit, the best first. The first that any lane has decides.
    let fits: &[&[Arrow]] = match act {
        Act::Left => &[&[R::Left], &[R::SlightLeft, R::SharpLeft]],
        Act::SharpLeft => &[&[R::SharpLeft], &[R::Left], &[R::Reverse]],
        Act::SlightLeft | Act::ExitLeft => &[&[R::SlightLeft], &[R::Left], &[R::Through]],
        Act::KeepLeft => &[&[R::SlightLeft], &[R::Through, R::None], &[R::Left]],
        Act::Right => &[&[R::Right], &[R::SlightRight, R::SharpRight]],
        Act::SharpRight => &[&[R::SharpRight], &[R::Right], &[R::Reverse]],
        Act::SlightRight | Act::ExitRight => &[&[R::SlightRight], &[R::Right], &[R::Through]],
        Act::KeepRight => &[&[R::SlightRight], &[R::Through, R::None], &[R::Right]],
        Act::UTurn => &[&[R::Reverse], &[R::Left, R::Right]],
        _ => &[&[R::Through, R::None]],
    };
    let found = fits
        .iter()
        .find(|f| l.iter().any(|x| x.arrows.iter().any(|a| f.contains(a))));
    if let Some(f) = found {
        l.iter_mut()
            .for_each(|x| x.good = x.arrows.iter().any(|a| f.contains(a)));
        let good = l.iter().filter(|x| x.good).count();
        // With two arrows for one side the outer lane is the turn, the other one goes on.
        if good == l.len() && l.len() > 1 && l.iter().all(|x| x.arrows == [Arrow::None]) {
            return vec![];
        }
    }
    if l.iter().all(|x| !x.good) {
        return vec![]; // nothing fits, so nothing is claimed
    }
    l
}

/// Two turns within a few steps are one: a street that is crossed a little to the side, or a U turn over a middle strip.
fn tidy_steps(l: &mut Vec<Step>) {
    let small = |a: Act| {
        matches!(
            a,
            Act::SlightLeft | Act::Left | Act::SharpLeft | Act::SlightRight | Act::Right | Act::SharpRight
        )
    };
    let mut i = 1;
    while i < l.len() {
        let (a, b) = (&l[i - 1], &l[i]);
        let gap = b.metres - a.metres;
        let sum = a.angle + b.angle;
        if small(a.act) && small(b.act) && gap < 14.0 && sum.abs() < 28.0 {
            l.drain(i - 1..=i);
            i = i.saturating_sub(1).max(1);
        } else if small(a.act)
            && small(b.act)
            && gap < 35.0
            && sum.abs() > 160.0
            && a.angle.signum() == b.angle.signum()
        {
            l[i - 1].act = Act::UTurn;
            l[i - 1].angle = sum;
            l.remove(i);
        } else {
            i += 1;
        }
    }
}

/// Fills gaps between known heights evenly.
fn fill(h: &[i16]) -> Vec<f32> {
    let mut out: Vec<f32> = h.iter().map(|&h| h as f32 / 4.0).collect();
    let known: Vec<usize> = (0..h.len()).filter(|&i| h[i] != NO_HEIGHT).collect();
    let (Some(&first), Some(&last)) = (known.first(), known.last()) else {
        return vec![];
    };
    let (a, b) = (out[first], out[last]);
    out[..first].fill(a);
    out[last + 1..].fill(b);
    for w in known.windows(2) {
        let (a, b) = (out[w[0]], out[w[1]]);
        let n = (w[1] - w[0]) as f32;
        for (i, o) in out[w[0] + 1..w[1]].iter_mut().enumerate() {
            *o = a + (b - a) * (i + 1) as f32 / n;
        }
    }
    out
}

/// Metres up and down. Heights shake a little; only a real rise counts.
fn climb(h: &[f32]) -> (f64, f64) {
    let (mut up, mut down) = (0.0, 0.0);
    let mut at = h.first().copied().unwrap_or(0.0) as f64;
    for &h in h {
        let d = h as f64 - at;
        if d > 3.0 {
            up += d;
            at = h as f64;
        } else if d < -3.0 {
            down -= d;
            at = h as f64;
        }
    }
    (up, down)
}

/// The numbers of the streets of a way that was found before, after they were let go. Nothing when the streets changed.
pub fn ways_of(net: &mut Net, track: &[Track]) -> Option<Vec<u32>> {
    let spots: Vec<Spot> = track.iter().map(|t| Spot { x: t.a.0, y: t.a.1 }).collect();
    net.need_spots(&spots);
    track
        .iter()
        .map(|t| {
            let (a, b) = (Spot { x: t.a.0, y: t.a.1 }, Spot { x: t.b.0, y: t.b.1 });
            net.need(a, false);
            let n = net.node_at(a)?;
            net.arrive(n, false);
            let m = net.node_at(b)?;
            let found = net
                .at(n)
                .flat_map(|s| [s * 2, s * 2 + 1])
                .filter(|&w| net.start(w) == n && net.end(w) == m);
            let best = found
                .map(|w| (((net.streets[(w >> 1) as usize].long - t.long).abs() * 10.0) as u32, w))
                .min()?;
            (best.0 < 20).then_some(best.1)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lanes_that_go_your_way() {
        let good = |t: &str, a| lanes(t, a).iter().map(|l| l.good).collect::<Vec<_>>();
        assert_eq!(good("left|through|through;right", Act::Left), [true, false, false]);
        assert_eq!(good("left|through|through;right", Act::Right), [false, false, true]);
        assert_eq!(good("left|through|through;right", Act::Straight), [false, true, true]);
        assert_eq!(good("||slight_right", Act::ExitRight), [false, false, true]);
        assert_eq!(good("||slight_right", Act::KeepLeft), [true, true, false]);
        assert!(good("left|left", Act::Right).is_empty());
        assert!(good("", Act::Left).is_empty());
    }

    #[test]
    fn heights_are_filled_and_shaking_is_no_climb() {
        assert_eq!(
            fill(&[NO_HEIGHT, 40, NO_HEIGHT, 80, NO_HEIGHT]),
            [10.0, 10.0, 15.0, 20.0, 20.0]
        );
        assert_eq!(climb(&[200.0, 201.0, 200.0, 202.0, 200.5]), (0.0, 0.0));
        let (up, down) = climb(&[200.0, 210.0, 230.0, 229.0, 220.0]);
        assert_eq!((up, down), (30.0, 10.0));
    }
}
