//! How somebody moves, what they wish, what they avoid, and what a street costs them. All times are in seconds.
use super::facts::{Facts, Kind, NodeFacts, Surface};
use super::net::{Net, QuickMap, QuickSet};
use super::tags::{Tags, Words};
use crate::{By, Point};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Default, Serialize, Deserialize)]
pub enum Wish {
    #[default]
    Fast,
    Short,
    /// Away from loud roads.
    Quiet,
    /// On the shady side, at this hour.
    Shade,
    /// Lit streets with people at night.
    Lit,
    NoSteps,
    /// Where the person has never been.
    NewStreets,
    CleanAir,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Avoid {
    pub tolls: bool,
    pub motorways: bool,
    pub ferries: bool,
    pub tunnels: bool,
    pub unpaved: bool,
    pub u_turns: bool,
    pub steep: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Default, Serialize, Deserialize)]
pub enum VehicleKind {
    #[default]
    Car,
    Van,
    Truck,
    Bus,
    /// An auto rickshaw: slow, and not on motorways.
    Rickshaw,
    /// A car with a caravan or a trailer.
    Caravan,
    Motorbike,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash, Default, Serialize, Deserialize)]
pub enum Fuel {
    #[default]
    Petrol,
    Diesel,
    /// CNG or LPG, in kilograms.
    Gas,
    Electric,
}

/// A vehicle of the garage. A size of 0 is not known and forbids nothing.
#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Vehicle {
    pub kind: VehicleKind,
    /// Metres.
    pub height: f32,
    pub width: f32,
    pub length: f32,
    /// Tonnes, with load.
    pub weight: f32,
    /// The highest speed in km/h, 0 for no limit of its own.
    pub top: f32,
    pub fuel: Fuel,
    /// Litres, kilograms or kWh for 100 km. 0 when not known.
    pub per_100: f32,
    /// How much the tank or the battery holds.
    pub holds: f32,
    /// Words of the plugs that fit, such as `type2` and `ccs`.
    pub plugs: Vec<String>,
}

impl Vehicle {
    /// The highest speed in km/h that this vehicle goes on an open road.
    fn speed(&self) -> f32 {
        let usual = match self.kind {
            VehicleKind::Truck => 80.0,
            VehicleKind::Bus | VehicleKind::Caravan => 90.0,
            VehicleKind::Rickshaw => 45.0,
            _ => FASTEST,
        };
        if self.top > 0.0 {
            usual.min(self.top)
        } else {
            usual
        }
    }
}

/// A sign or a thing on a street that the route files do not have.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub enum SignKind {
    Camera,
    Bump,
    School,
    /// A crossing for people.
    Zebra,
    Railway,
    /// Metres, and tonnes for the weight.
    MaxHeight(f32),
    MaxWidth(f32),
    MaxLength(f32),
    MaxWeight(f32),
}

#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Sign {
    pub at: Point,
    pub kind: SignKind,
}

/// Somebody who knows what stands along a street: the search index in the app, a list in a test.
pub trait Signs: Send + Sync {
    fn along(&self, line: &[Point]) -> Vec<Sign>;

    /// Only limits of height, width, length and weight, for the search, which asks for many streets.
    fn tight(&self, line: &[Point]) -> Vec<Sign> {
        self.along(line)
    }

    /// Whether it knows limits of height, width, length or weight. A search asks nothing when it does not.
    fn limits(&self) -> bool {
        true
    }
}

/// Gives a share from 0 to 1 for the line of a street at a moment: how much of it is in the shade, or how lively it is.
pub type Share = Arc<dyn Fn(&[Point], i64) -> f32 + Send + Sync>;

/// How long a street really takes the person, against what is worked out: 1.3 is a third longer.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Learnt {
    pub from: Point,
    pub to: Point,
    pub factor: f32,
}

/// Nothing is counted faster than this, in km/h. The lower bound of the search rests on it.
pub const FASTEST: f32 = 120.0;

/// What matters of a street's tags for one kind of travel. Made once for each set of tags and kept.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Way {
    /// Seconds per metre along the street, and against it. 0 is not allowed.
    pub along: f32,
    pub against: f32,
    /// How much longer it feels, 1 is no difference.
    pub feels: f32,
    pub big: bool,
}

/// What a street is worth for somebody. A pace of 0 means that it must not be used.
pub fn way(t: &Tags, f: &Facts, by: By, wish: Wish, avoid: &Avoid, vehicle: Option<&Vehicle>) -> Way {
    let w = Words::streets();
    let is = |k: &str| w.get(t, k);
    let what = vehicle.map(|v| v.kind).unwrap_or_default();
    let motor = matches!(by, By::Car | By::Motorbike);
    let foot = by.is_foot() || by == By::Transit;
    // Speeds in km/h when nothing is known.
    let mut v: f32 = if motor {
        match f.kind {
            Kind::Motorway => 100.0,
            Kind::Trunk => 72.0,
            Kind::Primary => 50.0,
            Kind::Secondary => 43.0,
            Kind::Tertiary => 36.0,
            Kind::Road => 28.0,
            Kind::Residential => 22.0,
            Kind::Living | Kind::Track => 10.0,
            Kind::Service | Kind::Ferry => 12.0,
            _ => 0.0,
        }
    } else if foot {
        match f.kind {
            Kind::Motorway | Kind::Other => 0.0,
            Kind::Steps => 2.6,
            Kind::Ferry => 8.0,
            _ if by == By::Wheels => 4.0,
            _ => 4.8,
        }
    } else {
        super::bike::speed(by, f)
    };
    if matches!(is("highway"), Some("raceway" | "rest_area" | "services" | "busway")) {
        v = 0.0;
    }
    if motor {
        if f.link {
            v *= 0.7;
        }
        let m = f.limits.0.max(f.limits.1) as f32;
        if m > 0.0 && v > 0.0 {
            v = v.min(m * 0.92).max((m * 0.62).min(v * 1.35));
        }
        // Towns are slower than their signs: crossings, lights, people.
        let small = by == By::Motorbike || what == VehicleKind::Rickshaw;
        v *= 1.0 - if small { 0.05 } else { 0.075 } * f.town as f32;
    }
    v *= match (f.surface, by) {
        (Surface::Smooth | Surface::Stones | Surface::Unknown, _) => 1.0,
        (Surface::Cobbles, By::Wheels) => 0.6,
        (Surface::Gravel | Surface::Ground, By::Wheels) => 0.5,
        (Surface::Soft, By::Wheels) => 0.2,
        (Surface::Soft, By::Walk | By::Transit) => 0.8,
        (_, By::Walk | By::Transit) => 0.95,
        (Surface::Cobbles, By::Car | By::Motorbike) => 0.8,
        (Surface::Soft, By::Car | By::Motorbike) => 0.4,
        (_, By::Car | By::Motorbike) => 0.6,
        (s, _) => super::bike::on(by, s),
    };
    if motor
        && matches!(
            is("smoothness"),
            Some("very_bad" | "horrible" | "very_horrible" | "impassable")
        )
    {
        v *= 0.4;
    }
    // Who may use it: the word for the one who moves wins over the word for all.
    let own: &[&str] = match by {
        By::Motorbike => &["motorcycle", "motor_vehicle", "vehicle", "access"],
        By::Car => match what {
            VehicleKind::Truck => &["hgv", "motor_vehicle", "vehicle", "access"],
            VehicleKind::Bus => &["bus", "psv", "motor_vehicle", "vehicle", "access"],
            _ => &["motorcar", "motor_vehicle", "vehicle", "access"],
        },
        By::Walk | By::Wheels | By::Transit => &["foot", "access"],
        _ => &["bicycle", "vehicle", "access"],
    };
    match own.iter().find_map(|k| is(k)) {
        Some(
            "no" | "private" | "agricultural" | "forestry" | "psv" | "hov" | "military" | "delivery" | "permit"
            | "emergency" | "restricted" | "unsuitable" | "use_sidepath" | "local",
        ) => v = 0.0,
        Some("dismount") => v = v.min(5.0),
        Some("yes" | "designated" | "permissive") if v == 0.0 && !matches!(f.kind, Kind::Motorway | Kind::Other) => {
            v = if by.is_bike() {
                14.0
            } else if foot {
                4.8
            } else {
                10.0
            }
        }
        Some("destination" | "customers") => v *= 0.5,
        _ => {}
    }
    if by == By::Car && what == VehicleKind::Truck {
        // Lanes and yards are no short cut for a truck.
        v *= match f.kind {
            Kind::Residential | Kind::Living | Kind::Track => 0.5,
            _ => 1.0,
        };
    }
    if by == By::Car && what == VehicleKind::Rickshaw && f.kind == Kind::Motorway {
        v = 0.0;
    }
    if by == By::Wheels {
        let ramp = is("ramp:wheelchair") == Some("yes") || is("ramp:stroller") == Some("yes");
        if (f.kind == Kind::Steps && !ramp)
            || is("wheelchair") == Some("no")
            || matches!(
                is("smoothness"),
                Some("very_bad" | "horrible" | "very_horrible" | "impassable")
            )
        {
            v = 0.0;
        }
        if matches!(is("smoothness"), Some("bad")) || is("wheelchair") == Some("limited") {
            v *= 0.6;
        }
        if f.kind == Kind::Steps && ramp {
            v = 1.5;
        }
    }
    if wish == Wish::NoSteps && f.kind == Kind::Steps {
        v = 0.0;
    }
    let paid = f.toll && !(by == By::Motorbike && is("toll:motorcycle") == Some("no"));
    if (avoid.tolls && motor && paid)
        || (avoid.motorways && f.kind == Kind::Motorway)
        || (avoid.ferries && f.kind == Kind::Ferry)
        || (avoid.tunnels && f.tunnel)
    {
        v = 0.0;
    }
    if v <= 0.0 {
        return Way::default();
    }
    if motor {
        let most = vehicle.map_or(FASTEST, Vehicle::speed).min(FASTEST);
        v = v.min(most);
    }
    let (mut fore, mut back) = (f.one_way >= 0, f.one_way <= 0);
    let both = |k: &str| matches!(is(k), Some("opposite" | "opposite_lane" | "opposite_track"));
    if foot
        || (by.is_bike()
            && (is("oneway:bicycle") == Some("no")
                || both("cycleway")
                || both("cycleway:left")
                || both("cycleway:right")
                || is("cycleway:left:oneway") == Some("no")
                || is("cycleway:right:oneway") == Some("no")))
    {
        (fore, back) = (true, true);
    }
    match is("conveying") {
        Some("forward") if foot => back = false,
        Some("backward") if foot => fore = false,
        _ => {}
    }
    let s = 3.6 / v;
    let feels = feels(f, by, wish, v) * if avoid.unpaved && f.surface.unpaved() { 12.0 } else { 1.0 }
        * if by.is_bike() { super::bike::feels(by, f, t) } else { 1.0 }
        // A motorbike or a car would not choose a ferry or a track for a minute less.
        * if motor && matches!(f.kind, Kind::Track) { 1.6 } else { 1.0 };
    Way {
        along: if fore { s } else { 0.0 },
        against: if back { s } else { 0.0 },
        feels,
        big: f.big(),
    }
}

/// The least that [`feels`] gives.
const LEAST_FEEL: f32 = 0.6;

fn feels(f: &Facts, by: By, wish: Wish, v: f32) -> f32 {
    let green = f.green as f32;
    let quiet = |big: f32, mid: f32| {
        (1.0 + f.noise as f32 * 0.16 + f.traffic as f32 * 0.14 - green * 0.05).max(LEAST_FEEL)
            * match f.kind {
                _ if f.loud() => big,
                Kind::Secondary => mid,
                _ => 1.0,
            }
    };
    match wish {
        Wish::Fast | Wish::NoSteps | Wish::NewStreets => 1.0,
        // The shade itself is counted for each street. Without anybody who knows it, trees and small streets help.
        Wish::Shade => (1.15 - green * 0.05).max(0.85) * if f.loud() { 1.25 } else { 1.0 },
        Wish::Short => v / SHORT,
        Wish::Quiet => quiet(2.4, 1.5),
        Wish::CleanAir => {
            (1.0 + f.traffic as f32 * 0.3 - green * 0.05).max(LEAST_FEEL) * if f.loud() { 2.0 } else { 1.0 }
        }
        Wish::Lit => {
            let known = match f.lit {
                Some(true) => 0.8,
                Some(false) => 2.6,
                // Not known: large streets in a town nearly always have lamps, paths hardly ever.
                None if f.big() || f.kind == Kind::Tertiary => 1.0,
                None => match f.kind {
                    Kind::Residential | Kind::Living | Kind::Pedestrian | Kind::Road => 1.3,
                    Kind::Service => 1.6,
                    _ => 2.2,
                },
            };
            known * if f.tunnel && by.is_foot() { 1.8 } else { 1.0 }
        }
    }
}

/// A made up speed in km/h with which the shortest way is looked for.
const SHORT: f32 = 20.0;

/// Points where somebody was, as squares of about 25 m.
#[derive(Default, Clone, Debug)]
pub struct Trodden(QuickSet<(i32, i32)>);

impl Trodden {
    const STEP: f64 = 0.000_25;

    pub fn new(tracks: &[Vec<Point>]) -> Self {
        let mut s = QuickSet::default();
        for t in tracks {
            walk(t, 12.0, |p| {
                s.insert(Self::key(p));
            });
        }
        Self(s)
    }
    fn key(p: Point) -> (i32, i32) {
        ((p.0 / Self::STEP).floor() as i32, (p.1 / Self::STEP).floor() as i32)
    }
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
    pub fn insert(&mut self, line: &[Point]) {
        walk(line, 12.0, |p| {
            self.0.insert(Self::key(p));
        });
    }
    /// The share of a line that runs where somebody was.
    pub fn share(&self, line: &[Point]) -> f32 {
        let (mut all, mut old) = (0, 0);
        walk(line, 12.0, |p| {
            all += 1;
            let (x, y) = Self::key(p);
            // The next square counts too, as a position is a little off.
            let near = |d: (i32, i32)| self.0.contains(&(x + d.0, y + d.1));
            old += [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)].into_iter().any(near) as u32;
        });
        old as f32 / all.max(1) as f32
    }
}

/// Goes along a line and stops every few metres, also at both ends.
pub fn walk(line: &[Point], every: f64, mut on: impl FnMut(Point)) {
    if let Some(&p) = line.first() {
        on(p);
    }
    for w in line.windows(2) {
        let n = (crate::metres(w[0], w[1]) / every).ceil().clamp(1.0, 100_000.0) as usize;
        let dx = crate::lon(w[1].0 - w[0].0);
        for i in 1..=n {
            let t = i as f64 / n as f64;
            on((crate::lon(w[0].0 + dx * t), w[0].1 + (w[1].1 - w[0].1) * t));
        }
    }
}

/// What a street costs one person on one trip.
#[derive(Default)]
pub struct Profile {
    pub by: Option<By>,
    pub wish: Wish,
    pub avoid: Avoid,
    pub vehicle: Option<Vehicle>,
    pub when: i64,
    pub shade: Option<Share>,
    pub lively: Option<Share>,
    pub signs: Option<Arc<dyn Signs>>,
    pub visited: Trodden,
    pub learnt: QuickMap<(u64, u64), f32>,
    pub blocked: Vec<Block>,
    /// The steepest climb in percent that wheels can take.
    pub steepest: f32,
    /// Streets that are made dearer, for another way.
    pub dearer: QuickMap<u32, f32>,
    /// Ways with this are kept off, for the energy of a vehicle: what a way costs instead of its time.
    pub energy: Option<Arc<super::charge::Drain>>,
    ways: Vec<Option<Way>>,
    /// What is worked out for one street only: the share of shade and so on, as one factor. Infinite is closed.
    own: QuickMap<u32, f32>,
}

/// A closed area.
#[derive(Clone, Debug)]
pub struct Block {
    ring: Vec<Point>,
    around: crate::Bounds,
}

impl Block {
    pub fn new(ring: &[Point]) -> Option<Self> {
        let around = crate::Bounds::of(ring)?;
        Some(Self {
            ring: ring.to_vec(),
            around,
        })
    }

    pub fn ring(&self) -> &[Point] {
        &self.ring
    }

    pub fn has(&self, p: Point) -> bool {
        if !self.around.has(p) {
            return false;
        }
        let mut c = false;
        let mut b = match self.ring.last() {
            Some(b) => *b,
            None => return false,
        };
        for &a in &self.ring {
            if (a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 {
                c = !c;
            }
            b = a;
        }
        c
    }

    /// Whether a line enters the area, also when it only cuts a corner.
    pub fn cuts(&self, line: &[Point]) -> bool {
        let Some(b) = crate::Bounds::of(line) else { return false };
        let a = &self.around;
        if b.west > a.east || b.east < a.west || b.south > a.north || b.north < a.south {
            return false;
        }
        if line.iter().any(|&p| self.has(p)) {
            return true;
        }
        let side = |a: Point, b: Point, c: Point| (b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0);
        line.windows(2).any(|w| {
            let mut p = self.ring[self.ring.len() - 1];
            self.ring.iter().any(|&q| {
                let hit = side(w[0], w[1], p) * side(w[0], w[1], q) < 0.0 && side(p, q, w[0]) * side(p, q, w[1]) < 0.0;
                p = q;
                hit
            })
        })
    }
}

/// Extra seconds for each metre up.
fn climb(by: By) -> f32 {
    match by {
        By::Walk | By::Transit => 6.0,
        By::Wheels => 12.0,
        By::Car | By::Motorbike => 0.0,
        b => super::bike::climb(b),
    }
}

impl Profile {
    pub fn new(by: By, wish: Wish) -> Self {
        Self {
            by: Some(by),
            wish,
            steepest: 8.0,
            ..Default::default()
        }
    }

    pub fn by(&self) -> By {
        self.by.unwrap_or(By::Walk)
    }

    /// The least cost of a metre, so that the search never misses the best way.
    pub fn least(&self) -> f32 {
        if let Some(e) = &self.energy {
            return e.least();
        }
        let by = self.by();
        let top = match by {
            By::Car | By::Motorbike => self.vehicle.as_ref().map_or(FASTEST, Vehicle::speed).min(FASTEST),
            By::Walk | By::Wheels | By::Transit => 8.0,
            b => super::bike::fastest(b),
        };
        let feel = match self.wish {
            Wish::Short => return 3.6 / SHORT,
            Wish::Fast | Wish::NoSteps | Wish::NewStreets => 1.0,
            Wish::Lit | Wish::Shade => 0.8,
            Wish::Quiet | Wish::CleanAir => LEAST_FEEL,
        };
        feel * 3.6 / top
    }

    pub fn way(&mut self, net: &Net, tags: u32) -> Way {
        let i = tags as usize;
        if let Some(Some(w)) = self.ways.get(i) {
            return *w;
        }
        if self.ways.len() <= i {
            self.ways.resize(net.tags.len().max(i + 1), None);
        }
        let w = way(
            &net.tags[i],
            &net.facts[i],
            self.by(),
            self.wish,
            &self.avoid,
            self.vehicle.as_ref(),
        );
        self.ways[i] = Some(w);
        w
    }

    /// Seconds for a street in one direction, without what it feels like. Infinite when it must not be used.
    pub fn seconds(&mut self, net: &Net, way: u32) -> f32 {
        let s = &net.streets[(way >> 1) as usize];
        let w = self.way(net, s.tags);
        let (pace, up) = if way & 1 == 0 {
            (w.along, s.up)
        } else {
            (w.against, s.down)
        };
        if pace <= 0.0 {
            return f32::INFINITY;
        }
        let mut t = s.long * pace + up as f32 * 0.1 * climb(self.by());
        if !self.learnt.is_empty() {
            let (a, b) = (
                net.nodes[net.start(way) as usize].at,
                net.nodes[net.end(way) as usize].at,
            );
            if let Some(f) = self.learnt.get(&(a.key(), b.key())) {
                t *= f.clamp(0.3, 6.0);
            }
        }
        t
    }

    fn special(&self) -> bool {
        !self.blocked.is_empty()
            || (self.signs.is_some() && self.vehicle.is_some())
            || matches!(self.wish, Wish::Shade | Wish::Lit | Wish::NewStreets)
    }

    /// A factor that only this street has.
    fn own(&mut self, net: &Net, street: u32) -> f32 {
        if let Some(&f) = self.own.get(&street) {
            return f;
        }
        let line = net.points(street * 2);
        let mut f = 1.0;
        if self.blocked.iter().any(|b| b.cuts(&line)) || self.too_big(&line) {
            f = f32::INFINITY;
        } else {
            match self.wish {
                Wish::Shade => {
                    if let Some(s) = &self.shade {
                        f = 0.95 + 1.5 * (1.0 - s(&line, self.when).clamp(0.0, 1.0));
                    }
                }
                Wish::Lit => {
                    if let Some(s) = &self.lively {
                        f = 1.35 - 0.35 * s(&line, self.when).clamp(0.0, 1.0);
                    }
                }
                Wish::NewStreets => f = 1.0 + 2.0 * self.visited.share(&line),
                _ => {}
            }
        }
        self.own.insert(street, f);
        f
    }

    fn too_big(&self, line: &[Point]) -> bool {
        let (Some(v), Some(s)) = (&self.vehicle, &self.signs) else {
            return false;
        };
        s.limits()
            && s.tight(line).iter().any(|s| match s.kind {
                SignKind::MaxHeight(m) => v.height > m,
                SignKind::MaxWidth(m) => v.width > m,
                SignKind::MaxLength(m) => v.length > m,
                SignKind::MaxWeight(m) => v.weight > m,
                _ => false,
            })
    }

    /// What going along a street costs. Infinite when it must not be used.
    pub fn cost(&mut self, net: &Net, way: u32) -> f32 {
        let s = net.streets[(way >> 1) as usize];
        let seconds = self.seconds(net, way);
        if !seconds.is_finite() {
            return seconds;
        }
        if let Some(e) = &self.energy {
            return e.clone().cost(net, way, seconds);
        }
        let by = self.by();
        let mut c = seconds * self.way(net, s.tags).feels;
        if self.avoid.steep || by == By::Wheels {
            let up = if way & 1 == 0 { s.up } else { s.down } as f32;
            let slope = up * 10.0 / s.long.max(20.0);
            let most = if by == By::Wheels { self.steepest } else { 5.0 };
            if slope > most {
                if by == By::Wheels && slope > most * 2.0 {
                    return f32::INFINITY;
                }
                c *= 1.0 + (slope - most) * 1.2;
            }
        }
        if self.special() {
            c *= self.own(net, way >> 1);
        }
        if let Some(f) = self.dearer.get(&(way >> 1)) {
            c *= f;
        }
        c.max(s.long * self.least())
    }

    /// What it costs to pass a crossing, without the turn.
    pub fn pass(&self, f: &NodeFacts) -> f32 {
        let by = self.by();
        if f.closed_for(by) || (self.avoid.tolls && f.toll && matches!(by, By::Car | By::Motorbike)) {
            return f32::INFINITY;
        }
        match by {
            By::Car | By::Motorbike => {
                f.signal as u8 as f32 * 14.0
                    + f.stop as u8 as f32 * 3.0
                    + f.bump as u8 as f32 * 2.0
                    + f.toll as u8 as f32 * 25.0
                    + f.railway as u8 as f32 * 12.0
                    + f.gate as u8 as f32 * 20.0
            }
            By::Walk | By::Wheels | By::Transit => f.signal as u8 as f32 * 12.0 + f.gate as u8 as f32 * 4.0,
            _ => f.signal as u8 as f32 * 11.0 + f.gate as u8 as f32 * 10.0 + f.stop as u8 as f32 * 3.0,
        }
    }

    /// Seconds for going from one way into another, with what stands at the crossing. Infinite when it is forbidden.
    pub fn turn(&mut self, net: &Net, from: u32, into: u32) -> f32 {
        let by = self.by();
        let n = net.end(from) as usize;
        let node = &net.nodes[n];
        let foot = by.is_foot() || by == By::Transit;
        if from ^ 1 == into && !foot {
            return f32::INFINITY; // no turning around in the street
        }
        let mut c = if node.facts == 0 {
            0.0
        } else {
            self.pass(&net.node_facts[node.facts as usize])
        };
        if !c.is_finite() || !net.may_turn(from, into, by) {
            return f32::INFINITY;
        }
        if !foot && node.degree > 2 {
            let bend = bend(net.heading_in(from), net.heading_out(into)).abs();
            c += match by {
                By::Car | By::Motorbike if bend > 150 => {
                    if net.beside_end(from) == net.beside_end(into ^ 1) {
                        return f32::INFINITY; // the same street, kept twice
                    }
                    if self.avoid.u_turns {
                        600.0
                    } else {
                        20.0
                    }
                }
                By::Car | By::Motorbike if bend > 50 => 7.0,
                _ if bend > 50 => 4.0,
                _ if bend > 20 => 2.0,
                _ => 0.0,
            };
            if matches!(by, By::Car) && self.way(net, net.streets[(into >> 1) as usize].tags).big {
                c += 1.5;
            }
        }
        if self.energy.is_some() {
            return if c.is_finite() { 0.0 } else { c };
        }
        c
    }
}

/// How far the way bends, from -180 to 180. Right is more than 0.
#[inline]
pub fn bend(come: i32, leave: i32) -> i32 {
    (leave - come + 540).rem_euclid(360) - 180
}

/// Whether a trip costs something at a toll.
#[derive(Clone, Copy, PartialEq, Debug, Default, Serialize, Deserialize)]
pub enum Toll {
    #[default]
    None,
    /// There is a toll, and nobody told how much.
    Unknown,
    Known(f64),
}

/// What a trip costs. Money is in the currency of the prices that were given.
#[derive(Clone, Copy, PartialEq, Debug, Default, Serialize, Deserialize)]
pub struct Cost {
    /// Litres, kilograms or kWh, less than 0 when the vehicle's use is not known.
    pub fuel: f64,
    pub fuel_money: Option<f64>,
    pub toll: Toll,
    pub parking: Option<f64>,
    /// The sum of everything that is known. `whole` says that nothing is missing in it.
    pub sum: f64,
    pub whole: bool,
}

/// The prices that somebody set, or that are public here.
#[derive(Clone, Copy, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Prices {
    /// For a litre, a kilogram or a kWh.
    pub fuel: Option<f64>,
    /// For a kilometre on a toll road.
    pub toll_km: Option<f64>,
    pub parking: Option<f64>,
}

/// Fuel or charge, toll and parking of a way.
pub fn price(found: &super::Found, vehicle: &Vehicle, prices: &Prices) -> Cost {
    let fuel = if vehicle.fuel == Fuel::Electric {
        super::charge::trip_use(
            found,
            &super::charge::Car::of(vehicle),
            &super::charge::Weather::default(),
        )
    } else if vehicle.per_100 > 0.0 {
        // Towns take more, a climb takes the energy of lifting the car with an engine that uses a third of its fuel.
        let km = found.metres / 1000.0;
        let town: f64 =
            found.pieces.iter().map(|p| p.metres * p.town as f64 / 6.0).sum::<f64>() / found.metres.max(1.0);
        let lift = vehicle.weight.max(1.2) as f64 * 1000.0 * 9.81 * found.climb * 0.6 / 3.6e6;
        let per_kwh = if vehicle.fuel == Fuel::Gas { 0.24 } else { 0.32 };
        vehicle.per_100 as f64 * km / 100.0 * (0.92 + 0.3 * town) + lift * per_kwh
    } else {
        -1.0
    };
    let fuel_money = prices.fuel.filter(|_| fuel >= 0.0).map(|p| p * fuel);
    let toll = match prices.toll_km {
        _ if !found.has.toll => Toll::None,
        Some(p) => Toll::Known(p * found.has.toll_metres / 1000.0),
        None => Toll::Unknown,
    };
    let known = if let Toll::Known(t) = toll { t } else { 0.0 };
    Cost {
        fuel,
        fuel_money,
        toll,
        parking: prices.parking,
        sum: fuel_money.unwrap_or(0.0) + known + prices.parking.unwrap_or(0.0),
        whole: fuel_money.is_some() && toll != Toll::Unknown,
    }
}
