//! Walks that are more than a way from here to there: rounds, shapes laid on the streets, the longest straight line, and
//! counting in steps.
use super::cost::{Profile, Trodden};
use super::file::Spot;
use super::find::{self, Ask, Raw, Snap};
use super::net::QuickMap;
use super::{Extra, Found, Roads, Trip, Wish};
use crate::{bearing, go, metres, By, Error, Point, Result, Stop};

/// A small generator, so that the same seed always gives the same walk.
struct Dice(u64);

impl Dice {
    fn new(seed: u64) -> Self {
        Self(seed.wrapping_add(1).wrapping_mul(0x9e37_79b9_7f4a_7c15) | 1)
    }
    /// From 0 to 1.
    fn roll(&mut self) -> f64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
}

/// Joins the parts of a way to one, and takes out every bit that is only gone in and out again.
fn join(raws: Vec<Raw>) -> Option<Raw> {
    let mut l = raws.into_iter();
    let mut one = l.next()?;
    for r in l {
        let mut next = r.ways.as_slice();
        if let (Some(&a), Some(&b)) = (one.ways.last(), next.first()) {
            if a >> 1 != b >> 1 {
                return None;
            }
            if a == b {
                next = &next[1..];
            } else {
                // In and out: both are taken away, and so is everything before that mirrors.
                while let (Some(&a), Some(&b)) = (one.ways.last(), next.first()) {
                    if a ^ 1 != b || one.ways.len() == 1 || next.len() == 1 {
                        break;
                    }
                    one.ways.pop();
                    next = &next[1..];
                }
            }
        }
        one.ways.extend(next);
        one.to = r.to;
        one.cost += r.cost;
    }
    Some(one)
}

impl Roads {
    /// A round that starts and ends here and takes about so many seconds, another one for each seed.
    pub fn round(&mut self, from: Point, seconds: f32, by: By, seed: u64) -> Result<Found> {
        self.round_with(from, seconds, by, Wish::Quiet, 0, seed, &Extra::default(), &Stop::new())
    }

    /// The same with a wish: quiet, in the shade, lit, or through streets where the person has never been.
    #[allow(clippy::too_many_arguments)]
    pub fn round_with(
        &mut self,
        from: Point,
        seconds: f32,
        by: By,
        wish: Wish,
        when: i64,
        seed: u64,
        extra: &Extra,
        stop: &Stop,
    ) -> Result<Found> {
        self.fresh();
        if !(60.0..=14.0 * 3600.0).contains(&seconds) {
            return Err(Error::Nothing("a round takes from a minute to a day".into()));
        }
        let trip = Trip {
            stops: vec![from],
            by: Some(by),
            wish,
            when,
            extra: extra.clone(),
            ..Default::default()
        };
        let mut p = self.profile(&trip);
        let near = self.snaps(&mut p, from)?;
        let mut dice = Dice::new(seed);
        let speed = match by {
            By::Car => 7.0,
            By::Motorbike => 8.0,
            b if b.is_bike() => 4.2,
            _ => 1.28,
        };
        let want = seconds as f64;
        let first = dice.roll() * 360.0;
        let mut best: Option<(f64, Found)> = None;
        // Several directions. Each is made larger or smaller until its time is right.
        for n in 0..6 {
            let turn = first + n as f64 * 137.5;
            let corners = if dice.roll() < 0.5 { 3 } else { 4 };
            let hand = if dice.roll() < 0.5 { 1.0 } else { -1.0 };
            let bends: Vec<f64> = (0..corners).map(|_| dice.roll() * 0.3 + 0.85).collect();
            let mut r = want * speed / 1.3 / std::f64::consts::TAU;
            let mut known: Vec<(f64, f64)> = vec![];
            for _ in 0..7 {
                if stop.stopped() {
                    return Err(Error::Stopped);
                }
                let middle = go(from, turn, r);
                let points: Vec<Point> = (0..corners)
                    .map(|i| {
                        let a = turn + 180.0 + hand * 360.0 * (i + 1) as f64 / (corners + 1) as f64;
                        go(middle, a, r * bends[i])
                    })
                    .collect();
                let Some(f) = self.circle(&mut p, &near, from, &points, stop)? else {
                    r *= 0.8;
                    continue;
                };
                let took = f.seconds;
                let off = (took / want - 1.0).abs();
                // Going twice along the same street is dull, green and quiet is nice.
                let green: f64 =
                    f.pieces.iter().map(|p| p.metres * p.green as f64 / 6.0).sum::<f64>() / f.metres.max(1.0);
                let dull = twice(&f) * 1.5 + f.loud() * 0.6 - green * 0.3
                    + if wish == Wish::NewStreets {
                        p.visited.share(&f.line) as f64 * 1.5
                    } else {
                        0.0
                    }
                    - f.shade
                        .map_or(0.0, |s| if wish == Wish::Shade { s as f64 } else { 0.0 });
                let score = if off > 0.08 { 10.0 + off * 10.0 } else { off } + dull;
                if best.as_ref().is_none_or(|b| score < b.0) {
                    best = Some((score, f));
                }
                if off < 0.05 {
                    break;
                }
                known.push((r, took));
                known.sort_by(|a, b| a.0.total_cmp(&b.0));
                // Between two sizes of which one is too short and one too long, else in proportion.
                let low = known.iter().rfind(|k| k.1 < want);
                let high = known.iter().find(|k| k.1 > want);
                r = match (low, high) {
                    (Some(a), Some(b)) if b.0 > a.0 => {
                        a.0 + (b.0 - a.0) * ((want - a.1) / (b.1 - a.1).max(1.0)).clamp(0.15, 0.85)
                    }
                    _ => r * (want / took.max(1.0)).clamp(0.4, 2.2),
                };
            }
            if n >= 2 && best.as_ref().is_some_and(|b| b.0 < 1.0) {
                break;
            }
        }
        match best {
            Some((_, f)) if (f.seconds / want - 1.0).abs() < 0.35 => Ok(f),
            _ => Err(self.nothing("no round fits here")),
        }
    }

    fn circle(
        &mut self,
        p: &mut Profile,
        near: &[Snap],
        from: Point,
        points: &[Point],
        stop: &Stop,
    ) -> Result<Option<Found>> {
        let mut raws: Vec<Raw> = vec![];
        p.dearer.clear();
        let mut home = None;
        for (i, &q) in points.iter().chain([&from]).enumerate() {
            let last = i == points.len();
            let start = match raws.last() {
                Some(r) => vec![r.to],
                None => near.to_vec(),
            };
            let to = match (last, home) {
                (true, Some(h)) => vec![h],
                _ => {
                    self.ahead(start[0].at, q, p.by());
                    // A corner that is too far from any street is moved to the nearest one, if there is one.
                    find::snaps(&mut self.net, p, q, 4)
                }
            };
            if to.is_empty() {
                return Ok(None);
            }
            let ask = Ask { stop, heading: None };
            let Some(r) = find::find(&mut self.net, p, &mut self.room, &start, &to, &ask)? else {
                p.dearer.clear();
                return Ok(None);
            };
            home = home.or(Some(r.from));
            // What was walked is not taken again if it can be helped.
            for &w in &r.ways {
                p.dearer.insert(w >> 1, 4.0);
            }
            raws.push(r);
        }
        p.dearer.clear();
        let Some(one) = join(raws) else { return Ok(None) };
        Ok(Some(self.make(p, &[one], &[], &[from, from])))
    }

    /// A way along a line that somebody drew, as close to it as the streets allow.
    pub fn shaped(&mut self, line: &[Point], by: By) -> Result<Found> {
        self.shaped_with(line, by, &Stop::new())
    }

    pub fn shaped_with(&mut self, line: &[Point], by: By, stop: &Stop) -> Result<Found> {
        self.fresh();
        let all: f64 = line.windows(2).map(|w| metres(w[0], w[1])).sum();
        if line.len() < 2 || all < 20.0 {
            return Err(Error::Nothing("the line is too short".into()));
        }
        let mut p = Profile::new(by, Wish::Short);
        let raw = self.trace(&mut p, line, stop)?;
        let raw = raw.ok_or_else(|| self.nothing("no streets along this line"))?;
        let ends = [line[0], line[line.len() - 1]];
        Ok(self.make(&mut p, &[raw], &[], &ends))
    }

    /// The streets along a line. Streets away from it are dear.
    fn trace(&mut self, p: &mut Profile, line: &[Point], stop: &Stop) -> Result<Option<Raw>> {
        let all: f64 = line.windows(2).map(|w| metres(w[0], w[1])).sum();
        let every = (all / 60.0).clamp(90.0, 900.0);
        // Corners are always asked for, and points between them.
        let mut points = vec![line[0]];
        for (i, w) in line.windows(2).enumerate() {
            let long = metres(w[0], w[1]);
            let n = (long / every).ceil().max(1.0) as usize;
            for k in 1..=n {
                let t = k as f64 / n as f64;
                let q = (w[0].0 + crate::lon(w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t);
                let end = i + 2 == line.len() && k == n;
                if end || metres(points[points.len() - 1], q) > every * 0.6 {
                    points.push(q);
                }
            }
        }
        let b = crate::Bounds::of(line).ok_or_else(|| Error::Nothing("no line".into()))?;
        if b.east - b.west < 0.6 && b.north - b.south < 0.6 {
            let low = Spot::new(b.west - 0.01, b.south - 0.01);
            let high = Spot::new(b.east + 0.01, b.north + 0.01);
            self.net.need_all(low, high, |_| true);
        }
        let finder = super::Finder::new(line, 2_000.0);
        p.dearer.clear();
        let mut raws: Vec<Raw> = vec![];
        for w in points.windows(2) {
            // How far each street near this part is from the line, as a factor of its cost.
            let mid = ((w[0].0 + w[1].0) / 2.0, (w[0].1 + w[1].1) / 2.0);
            for s in self.net.close(Spot::of(mid), metres(w[0], w[1]) + 250.0) {
                if p.dearer.contains_key(&s) {
                    continue;
                }
                let l = self.net.points(s * 2);
                let (mut sum, mut n) = (0.0, 0);
                super::cost::walk(&l, 25.0, |q| {
                    sum += finder.nearest(line, q).map_or(2_000.0, |x| x.0);
                    n += 1;
                });
                p.dearer
                    .insert(s, (1.0 + (sum / n as f64 / 28.0).powf(1.4)).min(30.0) as f32);
            }
            let start = match raws.last() {
                Some(r) => vec![r.to],
                None => find::snaps(&mut self.net, p, w[0], 5),
            };
            let to = find::snaps(&mut self.net, p, w[1], 5);
            if start.is_empty() || to.is_empty() {
                continue;
            }
            let ask = Ask { stop, heading: None };
            if let Some(r) = find::find(&mut self.net, p, &mut self.room, &start, &to, &ask)? {
                raws.push(r);
            }
        }
        p.dearer.clear();
        Ok(join(raws))
    }

    /// Lays a shape on the streets around a place: turned, moved and scaled until it fits best. `metres` is how long the run
    /// should be.
    pub fn draw(&mut self, middle: Point, form: &Form, metres: f64, by: By, stop: &Stop) -> Result<Drawn> {
        self.fresh();
        let shape = form.line().ok_or_else(|| Error::Nothing("nothing to draw".into()))?;
        let round: f64 = shape.windows(2).map(|w| (w[1].0 - w[0].0).hypot(w[1].1 - w[0].1)).sum();
        if !(200.0..=300_000.0).contains(&metres) || round <= 0.0 {
            return Err(Error::Nothing("this length cannot be drawn".into()));
        }
        let mut p = Profile::new(by, Wish::Short);
        struct Try {
            turn: f64,
            size: f64,
            east: f64,
            north: f64,
        }
        let lay = |t: &Try| -> Vec<Point> {
            let (s, c) = t.turn.to_radians().sin_cos();
            let k = middle.1.to_radians().cos().max(0.05);
            shape
                .iter()
                .map(|(x, y)| {
                    let (e, n) = ((x * c - y * s) * t.size + t.east, (x * s + y * c) * t.size + t.north);
                    (
                        crate::lon(middle.0 + (e / super::super::EARTH).to_degrees() / k),
                        middle.1 + (n / super::super::EARTH).to_degrees(),
                    )
                })
                .collect()
        };
        let mut best: Option<(f64, Try, Raw, Vec<Point>, f64)> = None;
        let mut ask = |me: &mut Self, t: Try, best: &mut Option<(f64, Try, Raw, Vec<Point>, f64)>| -> Result<()> {
            let line = lay(&t);
            let Some(raw) = me.trace(&mut p, &line, stop)? else {
                return Ok(());
            };
            let mut l: Vec<Point> = vec![];
            let mut long = 0.0;
            for &w in &raw.ways {
                l.extend(me.net.points(w));
                long += me.net.streets[(w >> 1) as usize].long as f64;
            }
            let off = unlike(&line, &l);
            let score = off + (long / metres - 1.0).abs() * 0.12;
            if best.as_ref().is_none_or(|b| score < b.0) {
                *best = Some((score, t, raw, line, long));
            }
            Ok(())
        };
        // Streets are never as straight as the shape: the shape is a little smaller than the run.
        let size = metres / round / 1.18;
        for turn in [0.0, -7.0, 7.0, -14.0, 14.0] {
            ask(
                self,
                Try {
                    turn,
                    size,
                    east: 0.0,
                    north: 0.0,
                },
                &mut best,
            )?;
        }
        for scale in [0.92, 1.08, 0.0] {
            let Some((_, t, _, _, long)) = &best else { break };
            // The last one sets the length right.
            let scale = if scale == 0.0 {
                (metres / long).clamp(0.6, 1.5)
            } else {
                scale
            };
            let t = Try {
                size: t.size * scale,
                ..*t
            };
            ask(self, t, &mut best)?;
        }
        let step = size * 0.12;
        for (e, n) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
            let Some((_, t, ..)) = &best else { break };
            let t = Try {
                east: t.east + e * step,
                north: t.north + n * step,
                ..*t
            };
            ask(self, t, &mut best)?;
        }
        let Some((_, _, raw, wanted, _)) = best else {
            return Err(self.nothing("no streets for this shape here"));
        };
        let ends = [wanted[0], wanted[wanted.len() - 1]];
        let found = self.make(&mut p, &[raw], &[], &ends);
        let off = unlike(&wanted, &found.line);
        Ok(Drawn { found, wanted, off })
    }

    /// The longest line that can be walked from here without turning: it stays within some steps of a straight line.
    pub fn straight(&mut self, from: Point, most: f64, stop: &Stop) -> Result<Found> {
        self.fresh();
        let mut p = Profile::new(By::Walk, Wish::Short);
        self.snaps(&mut p, from)?;
        // It may begin some minutes from here.
        let mut near: Vec<Snap> = vec![];
        for s in self.net.close(Spot::of(from), 250.0) {
            if p.cost(&self.net, s * 2).is_finite() {
                near.extend(find::on_street(&self.net, s, from).filter(|x| x.off < 250.0));
            }
        }
        near.sort_by(|a, b| a.off.total_cmp(&b.off));
        near.truncate(60);
        if near.is_empty() {
            return Err(self.nothing("no street near here"));
        }
        let mut best: Option<(f64, Vec<u32>, Snap)> = None;
        let most = most.clamp(100.0, 30_000.0);
        for s in &near {
            let start = Spot::of(s.at);
            for first in [s.street * 2, s.street * 2 + 1] {
                let begin = if first & 1 == 0 { s.part } else { 1.0 - s.part };
                let long = self.net.streets[s.street as usize].long * (1.0 - begin);
                let end = self.net.nodes[self.net.end(first) as usize].at;
                let ahead = if long > 15.0 {
                    bearing(s.at, end.point())
                } else {
                    (s.heading + if first & 1 == 1 { 180.0 } else { 0.0 }) as f64
                };
                // A little left and right of the first street, because its first metres do not tell the direction well.
                for lean in [-8.0, -4.0, -2.0, 0.0, 2.0, 4.0, 8.0] {
                    if stop.stopped() {
                        return Err(Error::Stopped);
                    }
                    let (sin, cos) = (ahead + lean).to_radians().sin_cos();
                    let k = s.at.1.to_radians().cos();
                    // Metres ahead and aside of the straight line.
                    let place = |q: Spot| {
                        let (e, n) = (
                            start.east_to(q) as f64 * 0.111_320 * k,
                            (q.y - start.y) as f64 * 0.110_574,
                        );
                        (e * sin + n * cos, (e * cos - n * sin).abs())
                    };
                    let mut open = vec![(first, 0usize)];
                    let mut from: QuickMap<u32, u32> = QuickMap::default();
                    let mut far = (0.0, first);
                    while let Some((w, depth)) = open.pop() {
                        let line = self.net.line(w);
                        let skip = if depth == 0 { line.len() - 1 } else { 0 };
                        let mut last = f64::MIN;
                        let fits = line.iter().skip(skip).all(|(q, _)| {
                            let (a, side) = place(*q);
                            let ok = side <= 18.0 + a.max(0.0) * 0.012 && a >= last - 3.0;
                            last = last.max(a);
                            ok
                        });
                        if !fits {
                            continue;
                        }
                        if last > far.0 {
                            far = (last, w);
                        }
                        if last > most {
                            break;
                        }
                        let n = self.net.end(w);
                        self.net.arrive(n, false);
                        for street in self.net.at(n).collect::<Vec<_>>() {
                            for next in [street * 2, street * 2 + 1] {
                                if self.net.start(next) == n
                                    && next != w ^ 1
                                    && next >> 1 != first >> 1
                                    && !from.contains_key(&next)
                                    && p.cost(&self.net, next).is_finite()
                                {
                                    from.insert(next, w);
                                    open.push((next, depth + 1));
                                }
                            }
                        }
                    }
                    if best.as_ref().is_none_or(|b| far.0 > b.0) {
                        let mut ways = vec![far.1];
                        while let Some(&w) = from.get(&ways[ways.len() - 1]) {
                            ways.push(w);
                        }
                        ways.reverse();
                        best = Some((far.0, ways, *s));
                    }
                }
            }
        }
        let Some((_, ways, s)) = best else {
            return Err(self.nothing("no straight line starts here"));
        };
        let last = ways[ways.len() - 1];
        let node = self.net.nodes[self.net.end(last) as usize].at.point();
        let to = Snap {
            street: last >> 1,
            part: if last & 1 == 0 { 1.0 } else { 0.0 },
            at: node,
            off: 0.0,
            heading: 0.0,
        };
        let raw = Raw {
            ways,
            from: s,
            to,
            cost: 0.0,
        };
        Ok(self.make(&mut p, &[raw], &[], &[from, node]))
    }
}

/// The share of a way that goes where the same way already was.
fn twice(f: &Found) -> f64 {
    let mut seen = std::collections::HashMap::new();
    let mut again = 0.0;
    for t in &f.track {
        let k = (t.a.min(t.b), t.a.max(t.b), t.long.to_bits());
        if seen.insert(k, ()).is_some() {
            again += t.long as f64;
        }
    }
    again / f.metres.max(1.0)
}

/// How far two lines lie apart on average, as a share of the size of the first one. 0 is the same line.
pub fn unlike(want: &[Point], got: &[Point]) -> f64 {
    let Some(b) = crate::Bounds::of(want) else { return 1.0 };
    let size = metres((b.west, b.south), (b.east, b.north)).max(1.0);
    let mean = |a: &[Point], b: &[Point]| {
        let finder = super::Finder::new(b, size);
        let (mut sum, mut n) = (0.0, 0);
        super::cost::walk(a, (size / 60.0).max(5.0), |p| {
            sum += finder.nearest(b, p).map_or(size, |x| x.0);
            n += 1;
        });
        sum / n.max(1) as f64
    };
    if got.len() < 2 || want.len() < 2 {
        return 1.0;
    }
    (mean(want, got) + mean(got, want)) / 2.0 / size
}

/// A shape that somebody wants to run.
#[derive(Clone, Debug, PartialEq)]
pub enum Form {
    Heart,
    Star,
    /// Letters and digits, written in one line.
    Words(String),
    /// A line of one's own, on the map.
    Own(Vec<Point>),
}

/// A shape on the streets.
#[derive(Clone, Debug)]
pub struct Drawn {
    pub found: Found,
    /// Where the shape was laid.
    pub wanted: Vec<Point>,
    /// How far the way is from the shape on average, as a share of its size.
    pub off: f64,
}

impl Form {
    /// The shape as a line around (0, 0), about 1 wide. East and north are positive.
    pub fn line(&self) -> Option<Vec<(f64, f64)>> {
        use std::f64::consts::TAU;
        let l: Vec<(f64, f64)> = match self {
            Form::Heart => (0..=36)
                .map(|i| {
                    // From the point at the bottom around and back.
                    let t = TAU * (i as f64 / 36.0 + 0.5);
                    let x = 16.0 * t.sin().powi(3);
                    let y = 13.0 * t.cos() - 5.0 * (2.0 * t).cos() - 2.0 * (3.0 * t).cos() - (4.0 * t).cos();
                    (x / 32.0, y / 32.0)
                })
                .collect(),
            Form::Star => (0..=10)
                .map(|i| {
                    let r = if i % 2 == 0 { 0.52 } else { 0.21 };
                    let a = TAU * i as f64 / 10.0;
                    (a.sin() * r, a.cos() * r)
                })
                .collect(),
            Form::Words(w) => words(w)?,
            Form::Own(l) => {
                let b = crate::Bounds::of(l)?;
                let m = b.middle();
                let k = m.1.to_radians().cos().max(0.05);
                let size = ((b.east - b.west) * k).max(b.north - b.south);
                if size <= 0.0 || !size.is_finite() {
                    return None;
                }
                l.iter().map(|p| ((p.0 - m.0) * k / size, (p.1 - m.1) / size)).collect()
            }
        };
        (l.len() > 1).then_some(l)
    }
}

/// One line for each sign, from its lower left to its lower right, in a box 4 wide and 6 high. Some parts are gone twice.
fn sign(c: char) -> Option<&'static [(i8, i8)]> {
    Some(match c {
        'A' => &[(0, 0), (1, 3), (3, 3), (1, 3), (2, 6), (4, 0)],
        'B' => &[
            (0, 0),
            (0, 6),
            (3, 6),
            (4, 5),
            (3, 3),
            (0, 3),
            (3, 3),
            (4, 1),
            (3, 0),
            (0, 0),
            (4, 0),
        ],
        'C' => &[(0, 0), (0, 6), (4, 6), (0, 6), (0, 0), (4, 0)],
        'D' => &[(0, 0), (0, 6), (3, 6), (4, 4), (4, 2), (3, 0), (0, 0), (4, 0)],
        'E' => &[(0, 0), (0, 3), (3, 3), (0, 3), (0, 6), (4, 6), (0, 6), (0, 0), (4, 0)],
        'F' => &[(0, 0), (0, 3), (3, 3), (0, 3), (0, 6), (4, 6), (0, 6), (0, 0), (4, 0)],
        'G' => &[
            (0, 0),
            (0, 6),
            (4, 6),
            (0, 6),
            (0, 0),
            (4, 0),
            (4, 3),
            (2, 3),
            (4, 3),
            (4, 0),
        ],
        'H' => &[(0, 0), (0, 6), (0, 3), (4, 3), (4, 6), (4, 0)],
        'I' => &[(0, 0), (2, 0), (2, 6), (2, 0), (4, 0)],
        'J' => &[(0, 0), (0, 2), (0, 0), (3, 0), (3, 6), (4, 6), (3, 6), (3, 0), (4, 0)],
        'K' => &[(0, 0), (0, 6), (0, 3), (4, 6), (0, 3), (4, 0)],
        'L' => &[(0, 0), (0, 6), (0, 0), (4, 0)],
        'M' => &[(0, 0), (0, 6), (2, 3), (4, 6), (4, 0)],
        'N' => &[(0, 0), (0, 6), (4, 0), (4, 6), (4, 0)],
        'O' | '0' => &[(0, 0), (0, 6), (4, 6), (4, 0), (0, 0), (4, 0)],
        'P' => &[(0, 0), (0, 6), (4, 6), (4, 3), (0, 3), (0, 0), (4, 0)],
        'Q' => &[(0, 0), (0, 6), (4, 6), (4, 0), (0, 0), (4, 0), (2, 2), (4, 0)],
        'R' => &[(0, 0), (0, 6), (4, 6), (4, 3), (0, 3), (4, 0)],
        'S' | '5' => &[
            (0, 0),
            (4, 0),
            (4, 3),
            (0, 3),
            (0, 6),
            (4, 6),
            (0, 6),
            (0, 3),
            (4, 3),
            (4, 0),
        ],
        'T' => &[(0, 0), (2, 0), (2, 6), (0, 6), (4, 6), (2, 6), (2, 0), (4, 0)],
        'U' => &[(0, 0), (0, 6), (0, 0), (4, 0), (4, 6), (4, 0)],
        'V' => &[(0, 0), (2, 0), (0, 6), (2, 0), (4, 6), (2, 0), (4, 0)],
        'W' => &[(0, 0), (0, 6), (0, 0), (2, 3), (4, 0), (4, 6), (4, 0)],
        'X' => &[(0, 0), (2, 3), (0, 6), (2, 3), (4, 6), (2, 3), (4, 0)],
        'Y' => &[(0, 0), (2, 0), (2, 3), (0, 6), (2, 3), (4, 6), (2, 3), (2, 0), (4, 0)],
        'Z' => &[(0, 0), (4, 6), (0, 6), (4, 6), (0, 0), (4, 0)],
        '1' => &[(0, 0), (2, 0), (2, 6), (1, 5), (2, 6), (2, 0), (4, 0)],
        '2' => &[(0, 0), (4, 4), (3, 6), (0, 6), (3, 6), (4, 4), (0, 0), (4, 0)],
        '3' => &[(0, 0), (4, 0), (4, 3), (1, 3), (4, 3), (4, 6), (0, 6), (4, 6), (4, 0)],
        '4' => &[(0, 0), (3, 0), (3, 6), (0, 2), (4, 2), (3, 2), (3, 0), (4, 0)],
        '6' => &[(0, 0), (0, 6), (4, 6), (0, 6), (0, 3), (4, 3), (4, 0), (0, 0), (4, 0)],
        '7' => &[(0, 0), (1, 0), (4, 6), (0, 6), (4, 6), (1, 0), (4, 0)],
        '8' => &[(0, 0), (0, 6), (4, 6), (4, 3), (0, 3), (4, 3), (4, 0), (0, 0), (4, 0)],
        '9' => &[(0, 0), (4, 0), (4, 3), (0, 3), (0, 6), (4, 6), (4, 0)],
        ' ' => &[(0, 0), (3, 0)],
        _ => return None,
    })
}

fn words(w: &str) -> Option<Vec<(f64, f64)>> {
    let plain: String = w
        .to_uppercase()
        .chars()
        .filter(|&c| sign(c).is_some())
        .take(12)
        .collect();
    let plain = plain.trim();
    let mut out: Vec<(f64, f64)> = vec![];
    let mut x = 0.0;
    for c in plain.chars() {
        let l = sign(c)?;
        out.extend(l.iter().map(|p| (x + p.0 as f64, p.1 as f64)));
        x += l[l.len() - 1].0 as f64 + 1.5;
    }
    out.dedup();
    if out.is_empty() {
        return None;
    }
    let wide = (x - 1.5).max(6.0);
    let half = (x - 1.5) / 2.0;
    Some(out.iter().map(|p| ((p.0 - half) / wide, (p.1 - 3.0) / wide)).collect())
}

/// Walks in steps and songs. The length of a step is learnt from walks.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pace {
    /// Metres.
    pub step: f64,
    /// Steps in a minute.
    pub beat: f64,
}

impl Default for Pace {
    fn default() -> Self {
        Self {
            step: 0.72,
            beat: 108.0,
        }
    }
}

impl Pace {
    /// From the height of a person in metres, before any walk is known.
    pub fn from_height(height: f64) -> Self {
        Self {
            step: (height * 0.414).clamp(0.4, 1.0),
            ..Default::default()
        }
    }

    /// From walks of (metres, steps, seconds). Walks that no person walks are left out.
    pub fn learnt(walks: &[(f64, u32, f64)]) -> Option<Self> {
        let good = |w: &&(f64, u32, f64)| w.1 >= 100 && w.2 > 0.0 && (0.3..1.3).contains(&(w.0 / w.1 as f64));
        let (m, n, s) = walks
            .iter()
            .filter(good)
            .fold((0.0, 0.0, 0.0), |a, w| (a.0 + w.0, a.1 + w.1 as f64, a.2 + w.2));
        (n > 0.0 && s > 0.0).then(|| Self {
            step: m / n,
            beat: (n / s * 60.0).clamp(40.0, 200.0),
        })
    }

    pub fn steps(&self, metres: f64) -> u32 {
        (metres / self.step.max(0.2)).round().max(0.0) as u32
    }

    /// How many songs of three and a half minutes a walk takes, in halves.
    pub fn songs(seconds: f64) -> f64 {
        (seconds / 210.0 * 2.0).round() / 2.0
    }
}

/// The share of a way on streets where somebody never was.
pub fn new_share(f: &Found, visited: &[Vec<Point>]) -> f64 {
    1.0 - Trodden::new(visited).share(&f.line) as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_and_songs() {
        let p = Pace::learnt(&[(1000.0, 1400, 760.0), (500.0, 700, 380.0), (9000.0, 200, 300.0)]).unwrap();
        assert!((p.step - 0.714).abs() < 0.01);
        assert_eq!(p.steps(714.0), 1000);
        assert_eq!(Pace::songs(840.0), 4.0);
        assert!(Pace::learnt(&[]).is_none());
        assert!((Pace::from_height(1.75).step - 0.72).abs() < 0.01);
    }

    #[test]
    fn every_sign_is_one_line_from_left_to_right() {
        for c in ('A'..='Z').chain('0'..='9') {
            let l = sign(c).unwrap();
            assert_eq!(l[0], (0, 0), "{c}");
            assert_eq!(l[l.len() - 1], (4, 0), "{c}");
        }
        assert!(Form::Words("yf go".into()).line().unwrap().len() > 10);
        assert!(Form::Words("!?".into()).line().is_none());
        assert!(Form::Own(vec![(77.0, 28.0)]).line().is_none());
    }

    #[test]
    fn a_line_is_like_itself() {
        let l: Vec<Point> = Form::Heart
            .line()
            .unwrap()
            .iter()
            .map(|p| (77.0 + p.0 * 0.02, 28.0 + p.1 * 0.02))
            .collect();
        assert!(unlike(&l, &l) < 1e-6);
        let moved: Vec<Point> = l.iter().map(|p| (p.0 + 0.004, p.1)).collect();
        assert!(unlike(&l, &moved) > 0.05);
    }
}
