//! Ways with no internet, on BRouter's open route files, and on the map's own streets where there is none.
pub mod bike;
pub mod bits;
pub mod charge;
pub mod cost;
pub mod facts;
pub mod far;
pub mod file;
pub mod find;
pub mod finish;
pub mod learn;
pub mod limits;
pub mod map;
pub mod net;
pub mod order;
pub mod pack;
pub mod plain;
pub mod reach;
pub mod shady;
pub mod tags;
pub mod walk;

pub use bike::{hardness, profile, Hard, Hardness};
pub use charge::{Charger, Charging, Weather};
pub use cost::{price, Avoid, Cost, Fuel, Learnt, Prices, Share, Sign, SignKind, Signs, Toll, Trodden};
pub use cost::{Vehicle, VehicleKind, Wish};
pub use facts::{Kind, Surface};
pub use finish::{Act, Arrow, Found, Has, Lane, Leg, Names, Piece, Step, StreetFacts, Thing, Why};
pub use learn::learnt;
pub use limits::{Known, Limited, Limits};
pub use map::FromMap;
pub use pack::{pack_routes, Bytes, Packing, Part};
pub use plain::{MapStreet, MapStreets};
pub use reach::{Reach, Reached};

use crate::{By, Error, Point, Result, Stop};
use cost::{Block, Profile};
use file::Spot;
use find::{Ask, Raw, Room, Snap};
use net::{Net, QuickSet};
use std::path::PathBuf;
use std::sync::Arc;

/// A question for ways.
#[derive(Clone, Default)]
pub struct Trip {
    pub stops: Vec<Point>,
    pub by: Option<By>,
    pub wish: Wish,
    pub vehicle: Option<Vehicle>,
    pub avoid: Avoid,
    /// Areas that must not be entered.
    pub blocked: Vec<Vec<Point>>,
    /// When it starts, in Unix seconds. The shade depends on it.
    pub when: i64,
    pub extra: Extra,
}

impl Trip {
    pub fn new(stops: &[Point], by: By, wish: Wish) -> Self {
        Self {
            stops: stops.to_vec(),
            by: Some(by),
            wish,
            ..Default::default()
        }
    }
    pub fn by(&self) -> By {
        self.by.unwrap_or(By::Walk)
    }
}

/// What is seldom set.
#[derive(Clone, Default)]
pub struct Extra {
    /// Which stops only bend the line and are not told, such as the point under a finger that pulls the line.
    pub silent: Vec<bool>,
    /// The direction in degrees in which the person moves at the start.
    pub heading: Option<f32>,
    /// How many ways at most, 0 for the usual three.
    pub most: usize,
    /// How much of a street is in the shade.
    pub shade: Option<Share>,
    /// How many people and open shops there are along a street at that hour.
    pub lively: Option<Share>,
    /// Where the person has been.
    pub visited: Vec<Vec<Point>>,
    pub learnt: Vec<Learnt>,
    /// The steepest climb in percent for wheels, 0 for the usual 8.
    pub steepest: f32,
    /// For metro, bus and train.
    pub ride: crate::transit::RideWish,
}

/// The streets of all saved regions, and everything that can be asked about them.
pub struct Roads {
    net: Net,
    room: Room,
    names: Option<Arc<dyn Names>>,
    signs: Option<Arc<dyn Signs>>,
}

/// So many streets are kept between two questions. More are let go, so that memory stays small.
const KEEP: usize = 600_000;

impl Roads {
    /// Opens the streets of regions: folders with `.rd5` or `.rd5s` files, or the files themselves. The first that has a place
    /// wins, so the newest goes first.
    pub fn open(folders: &[PathBuf]) -> Result<Self> {
        Ok(Self {
            net: Net::open(folders)?,
            room: Room::default(),
            names: None,
            signs: None,
        })
    }

    /// Who knows the names of streets, and what stands beside them.
    pub fn know(&mut self, names: Option<Arc<dyn Names>>, signs: Option<Arc<dyn Signs>>) {
        self.names = names;
        self.signs = signs;
    }

    /// Streets drawn on the map, for where no route file is saved.
    pub fn use_map(&mut self, map: Arc<dyn MapStreets>) {
        self.net.use_map(map);
    }

    /// Lets go of the streets that were read, when memory is short.
    pub fn forget(&mut self) {
        self.net.forget();
        self.room = Room::default();
    }

    /// Streets that the last search looked at.
    pub fn looked(&self) -> usize {
        self.room.looked
    }

    /// The streets themselves, for the other parts of this crate that look at them.
    pub(crate) fn parts(&mut self) -> (&mut Net, &mut Room) {
        self.fresh();
        (&mut self.net, &mut self.room)
    }

    fn fresh(&mut self) {
        if self.net.streets.len() > KEEP {
            self.forget();
        }
    }

    fn profile(&self, t: &Trip) -> Profile {
        let mut p = Profile::new(t.by(), t.wish);
        p.avoid = t.avoid;
        p.vehicle = t.vehicle.clone().filter(|_| matches!(t.by(), By::Car | By::Motorbike));
        p.when = t.when;
        p.shade = t.extra.shade.clone();
        p.lively = t.extra.lively.clone();
        p.signs = self.signs.clone();
        if t.wish == Wish::NewStreets {
            p.visited = Trodden::new(&t.extra.visited);
        }
        p.learnt = t
            .extra
            .learnt
            .iter()
            .map(|l| ((Spot::of(l.from).key(), Spot::of(l.to).key()), l.factor))
            .collect();
        p.blocked = t.blocked.iter().filter_map(|r| Block::new(r)).collect();
        if t.extra.steepest > 0.0 {
            p.steepest = t.extra.steepest;
        }
        p
    }

    /// Nothing was found. If a file was damaged on the way, that is the reason to tell.
    fn nothing(&mut self, why: &str) -> Error {
        match self.net.damage.take() {
            Some(d) => Error::Broken(d),
            None => Error::Nothing(why.into()),
        }
    }

    fn snaps(&mut self, p: &mut Profile, at: Point) -> Result<Vec<Snap>> {
        if !(at.0.is_finite() && at.1.is_finite() && at.1.abs() <= 90.0) {
            return Err(Error::Nothing("not a place on earth".into()));
        }
        let l = find::snaps(&mut self.net, p, at, 6);
        if l.is_empty() {
            return Err(self.nothing("no street near a stop"));
        }
        Ok(l)
    }

    /// Reads the streets between two places at once, on all processors.
    fn ahead(&mut self, a: Point, b: Point, by: By) {
        let far = crate::metres(a, b);
        let motor = matches!(by, By::Car | By::Motorbike);
        let (s, t) = (Spot::of(a), Spot::of(b));
        if far > if motor { 60_000.0 } else { 45_000.0 } {
            for m in [s, t] {
                let (dx, dy) = (
                    (8_000.0 / 0.111_32 / m.lat().to_radians().cos().max(0.05)) as i32,
                    72_000,
                );
                let low = Spot {
                    x: m.x - dx,
                    y: m.y - dy,
                }
                .tidy();
                let high = Spot {
                    x: m.x + dx,
                    y: m.y + dy,
                }
                .tidy();
                self.net.need_all(low, high, |p| p.metres_to(m) < 8_000.0);
            }
            return;
        }
        let most = far * if by.is_foot() { 1.12 } else { 1.2 } + 1_600.0;
        let wide = most / 2.0;
        let mid = Spot {
            x: s.x + s.east_to(t) / 2,
            y: (s.y + t.y) / 2,
        };
        let dx = ((wide / 0.111_32 / mid.lat().to_radians().cos().max(0.05)) as i32).min(20_000_000);
        let dy = (wide / 0.110_574) as i32;
        let low = Spot {
            x: mid.x - dx,
            y: mid.y - dy,
        }
        .tidy();
        let high = Spot {
            x: mid.x + dx,
            y: mid.y + dy,
        }
        .tidy();
        self.net.need_all(low, high, |p| p.metres_to(s) + p.metres_to(t) < most);
    }

    fn legs(&mut self, p: &mut Profile, stops: &[Point], heading: Option<f32>, stop: &Stop) -> Result<Vec<Raw>> {
        let mut out: Vec<Raw> = vec![];
        for w in stops.windows(2) {
            if stop.stopped() {
                return Err(Error::Stopped);
            }
            self.ahead(w[0], w[1], p.by());
            let from = match out.last() {
                // Go on from the very street where the last part ended.
                Some(r) => vec![r.to],
                None => self.snaps(p, w[0])?,
            };
            let to = self.snaps(p, w[1])?;
            let ask = Ask {
                stop,
                heading: heading.filter(|_| out.is_empty()),
            };
            let mut r = find::find(&mut self.net, p, &mut self.room, &from, &to, &ask)?;
            if r.is_none() {
                // The nearest streets may be an island. Look at more of them.
                let from = find::snaps(&mut self.net, p, w[0], 40);
                let to = self.wider(p, w[1])?;
                let from = if out.is_empty() {
                    [from, self.wider(p, w[0])?].concat()
                } else {
                    from
                };
                r = find::find(&mut self.net, p, &mut self.room, &from, &to, &ask)?;
            }
            out.push(r.ok_or_else(|| self.nothing("no way between two stops"))?);
        }
        Ok(out)
    }

    /// Streets further from a point, when the nearest ones lead nowhere.
    fn wider(&mut self, p: &mut Profile, at: Point) -> Result<Vec<Snap>> {
        let mut l: Vec<Snap> = vec![];
        for s in self.net.close(Spot::of(at), 1_500.0) {
            if p.cost(&self.net, s * 2).is_finite() || p.cost(&self.net, s * 2 + 1).is_finite() {
                l.extend(find::on_street(&self.net, s, at));
            }
        }
        l.sort_by(|a, b| a.off.total_cmp(&b.off));
        l.truncate(120);
        Ok(l)
    }

    fn make(&mut self, p: &mut Profile, raws: &[Raw], silent: &[bool], asked: &[Point]) -> Found {
        finish::Maker {
            net: &mut self.net,
            profile: p,
            names: self.names.as_deref(),
        }
        .make(raws, silent, asked)
    }

    /// Up to three ways, the best first, and only those that really differ.
    pub fn ways(&mut self, trip: &Trip, stop: &Stop) -> Result<Vec<Found>> {
        self.fresh();
        if trip.stops.len() < 2 {
            return Err(Error::Nothing("a way needs two ends".into()));
        }
        let most = if trip.extra.most == 0 {
            3
        } else {
            trip.extra.most.min(3)
        };
        let mut p = self.profile(trip);
        let first = self.legs(&mut p, &trip.stops, trip.extra.heading, stop)?;
        let mut kept: Vec<(Vec<Raw>, Wish)> = vec![(first, trip.wish)];
        if most > 1 {
            self.others(trip, &mut p, &mut kept, most, stop)?;
        }
        let mut out = vec![];
        for (raws, wish) in &kept {
            if stop.stopped() {
                return Err(Error::Stopped);
            }
            p.dearer.clear();
            let mut f = self.make(&mut p, raws, &trip.extra.silent, &trip.stops);
            f.wish = *wish;
            out.push(f);
        }
        reasons(&mut out, &p.visited);
        Ok(out)
    }

    fn others(
        &mut self,
        trip: &Trip,
        p: &mut Profile,
        kept: &mut Vec<(Vec<Raw>, Wish)>,
        most: usize,
        stop: &Stop,
    ) -> Result<()> {
        let whole: f64 = trip.stops.windows(2).map(|w| crate::metres(w[0], w[1])).sum();
        // Other wishes give the ways with the clearest reasons. On long trips they cost too much time.
        let mut wishes = vec![];
        if whole < 120_000.0 {
            if trip.wish != Wish::Fast {
                wishes.push(Wish::Fast);
            } else {
                wishes.extend([Wish::Quiet, Wish::Short]);
            }
        }
        let mut plain = Trip {
            wish: trip.wish,
            ..trip.clone()
        };
        let judge = |me: &Self, base: &mut Profile, raws: &[Raw]| -> (f32, f64) {
            base.dearer.clear();
            let mut c = 0.0;
            let mut m = 0.0;
            for r in raws {
                for &w in &r.ways {
                    c += base.seconds(&me.net, w);
                    m += me.net.streets[(w >> 1) as usize].long as f64;
                }
            }
            (c, m)
        };
        let base = judge(self, p, &kept[0].0);
        let mut tries: Vec<Option<Wish>> = wishes.into_iter().map(Some).collect();
        tries.extend([None, None]);
        let streets =
            |raws: &[Raw]| -> QuickSet<u32> { raws.iter().flat_map(|r| r.ways.iter().map(|w| w >> 1)).collect() };
        for t in tries {
            if kept.len() >= most {
                break;
            }
            let (raws, wish) = match t {
                Some(w) => {
                    plain.wish = w;
                    let mut q = self.profile(&plain);
                    (self.legs(&mut q, &trip.stops, trip.extra.heading, stop), w)
                }
                None => {
                    p.dearer.clear();
                    for (raws, _) in kept.iter() {
                        for s in streets(raws) {
                            *p.dearer.entry(s).or_insert(1.0) *= 1.4;
                        }
                    }
                    let r = self.legs(p, &trip.stops, trip.extra.heading, stop);
                    p.dearer.clear();
                    (r, trip.wish)
                }
            };
            let raws = match raws {
                Ok(r) => r,
                Err(Error::Stopped) => return Err(Error::Stopped),
                Err(_) => continue,
            };
            let (seconds, metres) = judge(self, p, &raws);
            let new = streets(&raws);
            let differs = kept.iter().all(|(k, _)| {
                let old = streets(k);
                let same: f64 = new
                    .intersection(&old)
                    .map(|&s| self.net.streets[s as usize].long as f64)
                    .sum();
                let all = |l: &QuickSet<u32>| l.iter().map(|&s| self.net.streets[s as usize].long as f64).sum::<f64>();
                same < 0.6 * all(&new).min(all(&old))
            });
            // At most a quarter longer in time, and never a wild detour.
            let fair = seconds <= base.0 * 1.25 + 30.0 && (metres <= base.1 * 1.6 + 200.0);
            if differs && fair {
                kept.push((raws, wish));
            }
        }
        Ok(())
    }

    /// The parts of a way that was found before, as the search needs them.
    fn raws_of(&mut self, old: &Found) -> Option<Vec<Raw>> {
        let ways = finish::ways_of(&mut self.net, &old.track)?;
        old.legs
            .iter()
            .map(|l| {
                let ways = ways.get(l.track.0 as usize..l.track.1 as usize)?.to_vec();
                let (first, last) = (*ways.first()?, *ways.last()?);
                let snap = |w: u32, part: f32, at: u32, off: f64| {
                    let at = *old.line.get(at as usize)?;
                    let mut s = find::on_street(&self.net, w >> 1, at)?;
                    s.part = if w & 1 == 0 { part } else { 1.0 - part };
                    s.off = off as f32;
                    s.at = at;
                    Some(s)
                };
                Some(Raw {
                    from: snap(first, l.parts.0, l.from, 0.0)?,
                    to: snap(last, l.parts.1, l.to, old.off_end)?,
                    ways,
                    cost: 0.0,
                })
            })
            .collect()
    }

    /// A new way after a missed turn, from where the person is now and in the direction they go. The old way is joined again
    /// where that is quickest, so its far end is not searched for a second time.
    pub fn again(&mut self, from: Point, heading: f32, old: &Found) -> Result<Found> {
        let gone = gone_on(old, from);
        self.again_at(from, heading, old, gone, &Stop::new())
    }

    /// The same, when it is known how many metres of the old way are done. Only stops after that are still visited.
    pub fn again_at(&mut self, from: Point, heading: f32, old: &Found, gone: f64, stop: &Stop) -> Result<Found> {
        self.fresh();
        let trip = Trip {
            stops: vec![],
            by: Some(old.by),
            wish: old.wish,
            vehicle: old.vehicle.clone(),
            avoid: old.avoid,
            blocked: old.blocked.clone(),
            ..Default::default()
        };
        let mut p = self.profile(&trip);
        let mut before = 0.0;
        let mut now = old.legs.len().saturating_sub(1);
        for (i, l) in old.legs.iter().enumerate() {
            before += l.metres;
            if gone < before {
                now = i;
                break;
            }
        }
        let rest = old.legs.get(now..).unwrap_or_default();
        let (Some(first), Some(_)) = (rest.first(), old.line.first()) else {
            return Err(Error::Nothing("the old way is empty".into()));
        };
        let end = |l: &Leg| old.line.get(l.to as usize).copied().unwrap_or(from);
        let mut asked = vec![from];
        asked.extend(rest.iter().map(end));
        let mut silent = vec![false];
        silent.extend(rest.iter().map(|l| l.silent));
        let heading = (heading >= 0.0).then_some(heading);
        let ask = Ask { stop, heading };
        let near = self.snaps(&mut p, from)?;
        let mut raws = None;
        if let Some(mut l) = self.raws_of(old) {
            let mut l = l.split_off(now);
            let got = find::rejoin(&mut self.net, &mut p, &mut self.room, &near, &l[0].ways, &l[0].to, &ask)?;
            if let Some((r, _)) = got {
                l[0] = r;
                raws = Some(l);
            }
        }
        let raws = match raws {
            Some(r) => r,
            None => {
                let _ = first;
                self.legs(&mut p, &asked, heading, stop)?
            }
        };
        Ok(self.make(&mut p, &raws, &silent, &asked))
    }

    /// The seconds from each place to each other one.
    pub fn table(&mut self, stops: &[Point], by: By, stop: &Stop) -> Result<Vec<Vec<f32>>> {
        order::table(self, stops, by, stop)
    }

    /// The order of stops that takes the least time. The first one stays where it is, and so do all that are `fixed`.
    pub fn order(&mut self, stops: &[Point], fixed: &[bool], by: By) -> Result<Vec<usize>> {
        self.order_with(stops, fixed, by, false, &Stop::new())
    }

    /// The same, for a round that comes back to the first one when `back` is set.
    pub fn order_with(
        &mut self,
        stops: &[Point],
        fixed: &[bool],
        by: By,
        back: bool,
        stop: &Stop,
    ) -> Result<Vec<usize>> {
        let t = order::table(self, stops, by, stop)?;
        Ok(order::best(&t, fixed, back))
    }
}

/// Metres along a way to the point of it that is nearest to a place.
pub fn gone_on(f: &Found, at: Point) -> f64 {
    let along = along(&f.line);
    match crate::nearest_on(&f.line, at) {
        Some((_, _, i, t)) => along[i] + (along[(i + 1).min(along.len() - 1)] - along[i]) * t,
        None => 0.0,
    }
}

/// Metres from the start to each point of a line.
pub fn along(line: &[Point]) -> Vec<f64> {
    let mut m = 0.0;
    let mut out = Vec::with_capacity(line.len());
    for (i, p) in line.iter().enumerate() {
        if i > 0 {
            m += crate::metres(line[i - 1], *p);
        }
        out.push(m);
    }
    out
}

/// Seconds from the start to each point of a way. The time at crossings is spread over the piece before them.
pub fn seconds_along(f: &Found) -> Vec<f64> {
    let along = along(&f.line);
    let sum: f64 = f.pieces.iter().map(|p| p.seconds).sum();
    let more = if sum > 0.0 { f.seconds / sum } else { 1.0 };
    let mut out = vec![0.0; f.line.len()];
    let mut t = 0.0;
    for p in &f.pieces {
        let (a, b) = (p.from as usize, p.to as usize);
        let all = along[b] - along[a];
        for i in a + 1..=b {
            let part = if all > 0.0 { (along[i] - along[a]) / all } else { 1.0 };
            out[i] = t + p.seconds * more * part;
        }
        t += p.seconds * more;
    }
    out
}

/// Finds the nearest point of a long line quickly, by boxes over parts of it.
pub struct Finder {
    boxes: Vec<(f64, f64, f64, f64)>,
    wide: f64,
}

impl Finder {
    const PART: usize = 32;

    /// `wide` is how far from the line anybody asks, in metres.
    pub fn new(line: &[Point], wide: f64) -> Self {
        let boxes = (0..line.len().max(1) - 1)
            .step_by(Self::PART)
            .map(|i| {
                let l = &line[i..(i + Self::PART + 1).min(line.len())];
                l.iter().fold((f64::MAX, f64::MAX, f64::MIN, f64::MIN), |b, p| {
                    (b.0.min(p.0), b.1.min(p.1), b.2.max(p.0), b.3.max(p.1))
                })
            })
            .collect();
        Self { boxes, wide }
    }

    /// (metres to it, the point, the number of the piece, how far along the piece)
    pub fn nearest(&self, line: &[Point], p: Point) -> Option<(f64, Point, usize, f64)> {
        let dy = self.wide / 111_000.0;
        let dx = dy / p.1.to_radians().cos().max(0.02);
        let mut best: Option<(f64, Point, usize, f64)> = None;
        for (n, b) in self.boxes.iter().enumerate() {
            if p.0 < b.0 - dx || p.0 > b.2 + dx || p.1 < b.1 - dy || p.1 > b.3 + dy {
                continue;
            }
            let i = n * Self::PART;
            let l = &line[i..(i + Self::PART + 1).min(line.len())];
            if let Some(x) = crate::nearest_on(l, p) {
                if best.is_none_or(|b| x.0 < b.0) {
                    best = Some((x.0, x.1, x.2 + i, x.3));
                }
            }
        }
        best.filter(|b| b.0 <= self.wide)
    }
}

/// Says of each way why somebody would take it. Every reason is counted, and one that is not true is not given.
fn reasons(l: &mut [Found], visited: &Trodden) {
    let quickest = l.iter().map(|f| f.seconds).fold(f64::INFINITY, f64::min);
    let shortest = l.iter().map(|f| f.metres).fold(f64::INFINITY, f64::min);
    let Some(fast) = l.iter().position(|f| f.seconds <= quickest) else {
        return;
    };
    let lit = |f: &Found| f.has.lit_metres / f.metres.max(1.0) * 100.0;
    let new = |f: &Found| (1.0 - visited.share(&f.line) as f64) * 100.0;
    let whys: Vec<Why> = l
        .iter()
        .enumerate()
        .map(|(i, f)| {
            // The way that this one is compared with: the fastest, or for the fastest itself the best of the others.
            let base = if i == fast {
                l.iter().enumerate().find(|(j, _)| *j != i).map(|x| x.1)
            } else {
                Some(&l[fast])
            };
            let Some(b) = base else {
                return if f.wish == Wish::NewStreets {
                    Why::New(new(f))
                } else {
                    Why::Fastest
                };
            };
            let calmer = (b.loud() - f.loud()) * 100.0;
            let shade = match (f.shade, b.shade) {
                (Some(x), Some(y)) => (x - y) as f64 * 100.0,
                _ => 0.0,
            };
            let light = lit(f) - lit(b);
            let wished = match f.wish {
                Wish::Quiet | Wish::CleanAir if calmer >= 4.0 => Some(Why::Calmer(calmer)),
                Wish::Shade if shade >= 4.0 => Some(Why::MoreShade(shade)),
                Wish::Lit if light >= 4.0 => Some(Why::MoreLight(light)),
                Wish::NoSteps if !f.has.steps && b.has.steps => Some(Why::NoSteps),
                Wish::NewStreets if new(f) > new(b) + 4.0 => Some(Why::New(new(f))),
                Wish::Short if f.metres <= shortest => Some(Why::Shortest),
                _ => None,
            };
            if let Some(w) = wished {
                return w;
            }
            if i == fast {
                return Why::Fastest;
            }
            if b.has.toll && !f.has.toll {
                Why::NoToll
            } else if calmer >= 10.0 {
                Why::Calmer(calmer)
            } else if b.metres - f.metres > b.metres * 0.03 {
                Why::Shorter(b.metres - f.metres)
            } else if b.climb - f.climb > 20.0 && f.climb < b.climb * 0.8 {
                Why::LessClimb(b.climb - f.climb)
            } else if b.turns() >= f.turns() + 3 {
                Why::FewerTurns((b.turns() - f.turns()) as u32)
            } else {
                Why::Slower(f.seconds - b.seconds)
            }
        })
        .collect();
    l.iter_mut().zip(whys).for_each(|(f, w)| f.why = w);
}

#[cfg(test)]
impl Roads {
    /// The best way when no street is left out.
    fn exact(&mut self, a: Point, b: Point, by: By) -> Found {
        let mut p = Profile::new(by, Wish::Fast);
        let (s, t) = (
            find::snaps(&mut self.net, &mut p, a, 6),
            find::snaps(&mut self.net, &mut p, b, 6),
        );
        let stop = Stop::new();
        let ask = Ask {
            stop: &stop,
            heading: None,
        };
        let raw = find::find_all(&mut self.net, &mut p, &mut self.room, &s, &t, &ask)
            .unwrap()
            .unwrap();
        self.make(&mut p, &[raw], &[], &[a, b])
    }
}

#[cfg(test)]
pub(crate) mod tests;
