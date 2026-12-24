//! The search for the best way: from both ends, over streets and not crossings, so that forbidden turns and the time that a
//! turn takes are right. A straight line gives the lower bound. On a long way, small streets are looked at only near the ends.
use super::cost::Profile;
use super::file::Spot;
use super::net::{straight, Net, QuickMap, NONE};
use crate::{By, Error, Point, Result, Stop};
use std::cmp::Reverse;
use std::collections::BinaryHeap;

/// A place in the middle of a street.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Snap {
    pub street: u32,
    /// How far along the street, from 0 at `a` to 1 at `b`.
    pub part: f32,
    pub at: Point,
    /// Metres from the asked point.
    pub off: f32,
    /// The direction of the street here, from `a` to `b`, in degrees.
    pub heading: f32,
}

/// A way over streets, with where it begins on the first and ends on the last.
#[derive(Clone, Debug)]
pub struct Raw {
    pub ways: Vec<u32>,
    pub from: Snap,
    pub to: Snap,
    pub cost: f32,
}

#[derive(Clone, Copy, Default)]
struct Label {
    cost: f32,
    from: u32,
    turn: u32,
}

/// The memory of a search, kept so that the next one does not ask for it again.
#[derive(Default)]
pub struct Room {
    sides: [Vec<Label>; 2],
    turn: u32,
    /// How many streets the last search looked at.
    pub looked: usize,
}

impl Room {
    fn start(&mut self) {
        self.turn = self.turn.wrapping_add(1);
        if self.turn == 0 {
            self.sides = Default::default();
            self.turn = 1;
        }
        self.looked = 0;
    }
    #[inline]
    fn cost(&self, side: usize, way: u32) -> f32 {
        match self.sides[side].get(way as usize) {
            Some(l) if l.turn == self.turn => l.cost,
            _ => f32::INFINITY,
        }
    }
    #[inline]
    fn set(&mut self, side: usize, way: u32, cost: f32, from: u32) {
        let v = &mut self.sides[side];
        if v.len() <= way as usize {
            v.resize((way as usize + 1).next_power_of_two(), Label::default());
        }
        v[way as usize] = Label {
            cost,
            from,
            turn: self.turn,
        };
    }
}

/// Seconds that it takes to walk a metre from the asked point to the street. More than it really takes, so that the near
/// street is better.
fn foot(by: By) -> f32 {
    match by {
        By::Walk | By::Wheels | By::Transit => 1.3,
        _ => 1.5,
    }
}

/// How far from the ends streets of each size are looked at on a long way, in metres.
#[derive(Clone, Copy)]
struct Levels {
    /// All streets, from tertiary up, from secondary up. Beyond, only from primary up.
    reach: [f32; 3],
}

impl Levels {
    const ALL: Levels = Levels {
        reach: [f32::INFINITY; 3],
    };
    fn of(far: f64, wider: f32) -> Self {
        if far < 60_000.0 {
            Self::ALL
        } else {
            Levels {
                reach: [
                    9_000.0 * wider,
                    28_000.0 * wider,
                    if far > 500_000.0 {
                        90_000.0 * wider
                    } else {
                        f32::INFINITY
                    },
                ],
            }
        }
    }
    #[inline]
    fn least(&self, d: f32) -> u8 {
        self.reach.iter().take_while(|&&r| d > r).count() as u8
    }
    /// Beyond this only large streets are loaded.
    fn large(&self, d: f32) -> bool {
        d > self.reach[1]
    }
}

/// What the search may do.
pub struct Ask<'a> {
    pub stop: &'a Stop,
    /// The heading of the person in degrees, when they move.
    pub heading: Option<f32>,
}

/// The nearest streets that this way of moving can use, within about 3 km, the nearest first. Several, because the very
/// nearest one may lead nowhere for a car or a bicycle.
pub fn snaps(net: &mut Net, p: &mut Profile, at: Point, most: usize) -> Vec<Snap> {
    let s = Spot::of(at);
    let near = |net: &mut Net, metres: f64| {
        let dy = (metres / 0.110_574) as i32;
        let dx = ((metres / 0.111_320 / s.lat().to_radians().cos().max(0.02)) as i32).min(20_000_000);
        let low = Spot {
            x: s.x - dx,
            y: s.y - dy,
        }
        .tidy();
        let high = Spot {
            x: s.x + dx,
            y: s.y + dy,
        }
        .tidy();
        net.need_all(low, high, |_| true);
        net.need_far(s, metres);
    };
    let mut out: Vec<Snap> = vec![];
    // First what is here, then further out, until something close enough was found.
    for (load, look) in [(300.0, 60.0), (1_400.0, 400.0), (6_000.0, 3_000.0)] {
        near(net, load);
        out.clear();
        for i in net.close(s, look) {
            let ways = [p.cost(net, i * 2), p.cost(net, i * 2 + 1)];
            if !ways[0].is_finite() && !ways[1].is_finite() {
                continue;
            }
            if let Some(x) = on_street(net, i, at) {
                if x.off as f64 <= look {
                    out.push(x);
                }
            }
        }
        if !out.is_empty() {
            break;
        }
    }
    let hidden = |net: &Net, x: &Snap| {
        // A tunnel under the asked place is hardly ever meant, a bridge over it seldom.
        let f = net.facts(x.street * 2);
        x.off
            + if f.tunnel {
                40.0
            } else if f.bridge {
                12.0
            } else {
                0.0
            }
    };
    out.sort_by(|a, b| hidden(net, a).total_cmp(&hidden(net, b)).then(a.street.cmp(&b.street)));
    let first = out.first().map_or(0.0, |x| x.off);
    let limit = first * 1.6 + 60.0;
    let close = out.iter().filter(|x| x.off <= limit).count().max(1);
    out.truncate(close.min(most));
    out
}

/// The nearest point of a street.
pub fn on_street(net: &Net, street: u32, at: Point) -> Option<Snap> {
    let line = net.points(street * 2);
    // The line of a street over 180 degrees is moved beside the point.
    let line: Vec<Point> = line.iter().map(|q| (at.0 + crate::lon(q.0 - at.0), q.1)).collect();
    let (off, q, i, t) = crate::nearest_on(&line, at)?;
    let mut before = 0.0;
    let mut all = 0.0;
    for (n, w) in line.windows(2).enumerate() {
        let m = crate::metres(w[0], w[1]);
        if n < i {
            before += m;
        } else if n == i {
            before += m * t;
        }
        all += m;
    }
    let (a, b) = (line[i], line[(i + 1).min(line.len() - 1)]);
    Some(Snap {
        street,
        part: if all > 0.0 { (before / all) as f32 } else { 0.0 },
        at: (crate::lon(q.0), q.1),
        off: off as f32,
        heading: crate::bearing(a, b) as f32,
    })
}

/// How different two directions are, from 0 to 180.
pub fn apart(a: f32, b: f32) -> f32 {
    ((a - b + 540.0).rem_euclid(360.0) - 180.0).abs()
}

/// What it costs to start in a direction that the person does not look at.
fn wrong_way(p: &Profile, heading: Option<f32>, street: f32) -> f32 {
    match heading {
        Some(h) if !p.by().is_foot() && apart(h, street) > 100.0 => 90.0,
        _ => 0.0,
    }
}

type Heap = BinaryHeap<(Reverse<u32>, u32)>;

#[inline]
fn key(v: f32) -> Reverse<u32> {
    // Costs are never less than 0, and the bits of such numbers sort like the numbers.
    Reverse(v.max(0.0).to_bits())
}

/// The best way between two places, or nothing.
pub fn find(
    net: &mut Net,
    p: &mut Profile,
    room: &mut Room,
    from: &[Snap],
    to: &[Snap],
    ask: &Ask,
) -> Result<Option<Raw>> {
    let (Some(a), Some(b)) = (from.first(), to.first()) else {
        return Ok(None);
    };
    let far = crate::metres(a.at, b.at);
    let motor = matches!(p.by(), By::Car | By::Motorbike);
    if motor && far >= 60_000.0 {
        for wider in [1.0, 3.0] {
            let l = Levels::of(far, wider);
            if let Some(r) = search(net, p, room, from, to, ask, l)? {
                return Ok(Some(r));
            }
        }
    }
    search(net, p, room, from, to, ask, Levels::ALL)
}

/// The same with every street, however long the way is.
#[cfg(test)]
pub fn find_all(
    net: &mut Net,
    p: &mut Profile,
    room: &mut Room,
    from: &[Snap],
    to: &[Snap],
    ask: &Ask,
) -> Result<Option<Raw>> {
    search(net, p, room, from, to, ask, Levels::ALL)
}

/// The place of a snap on the ball, for the lower bound.
fn ball_of(net: &Net, s: &[Snap]) -> ([f32; 3], f32) {
    let st = &net.streets[s[0].street as usize];
    // Any point of the first street will do, with the distance to the furthest start as a margin.
    let base = net.nodes[st.a as usize].ball;
    let slack = s
        .iter()
        .map(|x| {
            let t = &net.streets[x.street as usize];
            let d = straight(&base, &net.nodes[t.a as usize].ball).min(straight(&base, &net.nodes[t.b as usize].ball));
            d + t.long
        })
        .fold(0.0, f32::max);
    (base, slack)
}

fn search(
    net: &mut Net,
    p: &mut Profile,
    room: &mut Room,
    from: &[Snap],
    to: &[Snap],
    ask: &Ask,
    levels: Levels,
) -> Result<Option<Raw>> {
    room.start();
    let by = p.by();
    let foot = foot(by);
    let mut best = f32::INFINITY;
    let mut meet: Option<(u32, u32)> = None;
    let mut direct: Option<Raw> = None;
    for s in from {
        for t in to.iter().filter(|t| t.street == s.street) {
            for back in [0, 1] {
                let part = if back == 0 { t.part - s.part } else { s.part - t.part };
                if part < 0.0 {
                    continue;
                }
                let way = s.street * 2 + back;
                let turn = wrong_way(p, ask.heading, s.heading + 180.0 * back as f32);
                let c = p.cost(net, way) * part + (s.off + t.off) * foot + turn;
                if c < best {
                    best = c;
                    direct = Some(Raw {
                        ways: vec![way],
                        from: *s,
                        to: *t,
                        cost: c,
                    });
                }
            }
        }
    }
    let ((sa, slack_a), (sb, slack_b)) = (ball_of(net, from), ball_of(net, to));
    let far = straight(&sa, &sb);
    let least = p.least() * 0.5;
    // Half the difference of the distances to both ends keeps both searches in step.
    let base = (far + slack_a + slack_b) * least;
    let bound = |ball: &[f32; 3]| (straight(ball, &sb) - straight(ball, &sa)) * least;
    let mut open: [Heap; 2] = [Heap::new(), Heap::new()];
    for (side, list) in [from, to].into_iter().enumerate() {
        for s in list {
            for back in [0u32, 1] {
                let way = s.street * 2 + back;
                let cost = p.cost(net, way);
                if !cost.is_finite() {
                    continue;
                }
                let rest = if (back == 0) == (side == 0) {
                    1.0 - s.part
                } else {
                    s.part
                };
                let mut c = cost * rest + s.off * foot;
                if side == 0 {
                    c += wrong_way(p, ask.heading, s.heading + 180.0 * back as f32);
                }
                if c < room.cost(side, way) {
                    room.set(side, way, c, NONE);
                    let n = if side == 0 { net.end(way) } else { net.start(way) };
                    let h = bound(&net.nodes[n as usize].ball);
                    open[side].push((key(c + base + if side == 0 { h } else { -h }), way));
                }
            }
        }
    }
    let mut around: Vec<u32> = vec![];
    let top = |h: &Heap| h.peek().map(|t| f32::from_bits(t.0 .0));
    while let (Some(f), Some(b)) = (top(&open[0]), top(&open[1])) {
        if f + b - 2.0 * base >= best {
            break;
        }
        room.looked += 1;
        if room.looked & 255 == 0 && ask.stop.stopped() {
            return Err(Error::Stopped);
        }
        let side = (open[0].len() > open[1].len()) as usize;
        let Some((Reverse(k), way)) = open[side].pop() else {
            break;
        };
        let cost = room.cost(side, way);
        let n = if side == 0 { net.end(way) } else { net.start(way) };
        let ball = net.nodes[n as usize].ball;
        let h = bound(&ball);
        let h = if side == 0 { h } else { -h };
        if f32::from_bits(k) > (cost + base + h).max(0.0) {
            continue; // a better one came first
        }
        let d = straight(&ball, &sa).min(straight(&ball, &sb));
        let rank = levels.least(d);
        net.arrive(n, levels.large(d));
        around.clear();
        around.extend(net.at(n));
        for &street in &around {
            let (a, b) = {
                let s = &net.streets[street as usize];
                (s.a, s.b)
            };
            if rank > 0 && net.facts(street * 2).rank() < rank {
                continue;
            }
            for back in [0u32, 1] {
                // For the search from the end, a street is one that comes to this crossing.
                let starts = if (back == 0) == (side == 0) { a } else { b };
                if starts != n {
                    continue;
                }
                let next = street * 2 + back;
                let other = room.cost(1 - side, next);
                let own = p.cost(net, next);
                if !own.is_finite() && !other.is_finite() {
                    continue;
                }
                let turn = if side == 0 {
                    p.turn(net, way, next)
                } else {
                    p.turn(net, next, way)
                };
                if !turn.is_finite() {
                    continue;
                }
                if cost + turn + other < best {
                    best = cost + turn + other;
                    meet = Some(if side == 0 { (way, next) } else { (next, way) });
                }
                let c = cost + turn + own;
                if c < room.cost(side, next) && c < best {
                    room.set(side, next, c, way);
                    let end = if side == 0 { net.end(next) } else { net.start(next) };
                    let h = bound(&net.nodes[end as usize].ball);
                    open[side].push((key(c + base + if side == 0 { h } else { -h }), next));
                }
            }
        }
    }
    let Some((x, y)) = meet else { return Ok(direct) };
    let mut ways = vec![x];
    while let Some(l) = room.sides[0]
        .get(ways[ways.len() - 1] as usize)
        .filter(|l| l.from != NONE)
    {
        ways.push(l.from);
    }
    ways.reverse();
    ways.push(y);
    while let Some(l) = room.sides[1]
        .get(ways[ways.len() - 1] as usize)
        .filter(|l| l.from != NONE)
    {
        ways.push(l.from);
    }
    let on = |l: &[Snap], way: u32| l.iter().find(|s| s.street == way >> 1).copied();
    match (on(from, ways[0]), on(to, ways[ways.len() - 1])) {
        (Some(from), Some(to)) => Ok(Some(Raw {
            ways,
            from,
            to,
            cost: best,
        })),
        _ => Ok(direct),
    }
}

/// From a new place back to a way whose rest is known: what each of its streets still costs to the end. This is how a missed
/// turn is answered at once, because the end of the old way does not have to be found again.
pub fn rejoin(
    net: &mut Net,
    p: &mut Profile,
    room: &mut Room,
    from: &[Snap],
    old: &[u32],
    goal: &Snap,
    ask: &Ask,
) -> Result<Option<(Raw, usize)>> {
    let Some(&last) = old.last() else { return Ok(None) };
    room.start();
    let foot = foot(p.by());
    // The cost from the start of each old street to the goal.
    let mut rest: QuickMap<u32, (f32, usize)> = QuickMap::default();
    let part = if last & 1 == 0 { goal.part } else { 1.0 - goal.part };
    let mut c = p.cost(net, last) * part + goal.off * foot;
    if !c.is_finite() {
        return Ok(None);
    }
    rest.insert(last, (c, old.len() - 1));
    for i in (0..old.len() - 1).rev() {
        let (own, turn) = (p.cost(net, old[i]), p.turn(net, old[i], old[i + 1]));
        if !own.is_finite() || !turn.is_finite() {
            break;
        }
        c += own + turn;
        rest.insert(old[i], (c, i));
    }
    let end = net.nodes[net.end(last) as usize].ball;
    let least = p.least();
    let mut best = f32::INFINITY;
    let mut meet: Option<(u32, usize)> = None;
    let mut first_met = f32::INFINITY;
    let mut open = Heap::new();
    let mut enough = f32::INFINITY;
    for s in from {
        for back in [0u32, 1] {
            let way = s.street * 2 + back;
            let cost = p.cost(net, way);
            if !cost.is_finite() {
                continue;
            }
            let gone = if back == 0 { s.part } else { 1.0 - s.part };
            let turn = wrong_way(p, ask.heading, s.heading + 180.0 * back as f32);
            // Already on the old way, before the goal.
            if let Some(&(r, i)) = rest.get(&way) {
                let c = r - cost * gone + s.off * foot + turn;
                if (way != last || gone <= part) && c < best {
                    best = c;
                    meet = Some((NONE, i));
                    first_met = first_met.min(turn);
                }
            }
            let c = cost * (1.0 - gone) + s.off * foot + turn;
            if c < room.cost(0, way) {
                room.set(0, way, c, NONE);
                open.push((
                    key(c + straight(&net.nodes[net.end(way) as usize].ball, &end) * least),
                    way,
                ));
            }
        }
    }
    let mut around = vec![];
    while let Some((Reverse(k), way)) = open.pop() {
        let k = f32::from_bits(k);
        let cost = room.cost(0, way);
        // Looking on for a while after the first meeting finds a better one, looking everywhere takes too long.
        if k >= best || cost > enough {
            break;
        }
        room.looked += 1;
        if room.looked & 255 == 0 && ask.stop.stopped() {
            return Err(Error::Stopped);
        }
        let n = net.end(way);
        if k > cost + straight(&net.nodes[n as usize].ball, &end) * least + 0.01 {
            continue;
        }
        net.arrive(n, false);
        around.clear();
        around.extend(net.at(n));
        for &street in &around {
            for next in [street * 2, street * 2 + 1] {
                if net.start(next) != n {
                    continue;
                }
                let own = p.cost(net, next);
                if !own.is_finite() {
                    continue;
                }
                let turn = p.turn(net, way, next);
                if !turn.is_finite() {
                    continue;
                }
                if let Some(&(r, i)) = rest.get(&next) {
                    if cost + turn + r < best {
                        best = cost + turn + r;
                        meet = Some((way, i));
                        first_met = first_met.min(cost);
                        enough = first_met * 2.5 + 240.0;
                    }
                }
                let c = cost + turn + own;
                if c < room.cost(0, next) && c < best {
                    room.set(0, next, c, way);
                    let h = straight(&net.nodes[net.end(next) as usize].ball, &end) * least;
                    open.push((key(c + h), next));
                }
            }
        }
    }
    let Some((way, i)) = meet else { return Ok(None) };
    let mut ways = vec![];
    if way != NONE {
        ways.push(way);
        while let Some(l) = room.sides[0]
            .get(ways[ways.len() - 1] as usize)
            .filter(|l| l.from != NONE)
        {
            ways.push(l.from);
        }
        ways.reverse();
    }
    ways.extend(&old[i..]);
    let Some(s) = from.iter().find(|s| s.street == ways[0] >> 1) else {
        return Ok(None);
    };
    let raw = Raw {
        ways,
        from: *s,
        to: *goal,
        cost: best,
    };
    Ok(Some((raw, i)))
}

/// Goes out from a place until a limit. `on` hears each way with its cost in the order of the cost and can end it. With `wide`, only
/// the large streets are looked at far from the start.
#[allow(clippy::too_many_arguments)]
pub fn spread(
    net: &mut Net,
    p: &mut Profile,
    room: &mut Room,
    from: &[Snap],
    limit: f32,
    wide: bool,
    ask: &Ask,
    on: &mut dyn FnMut(&Net, u32, f32) -> bool,
) -> Result<()> {
    room.start();
    let foot = if p.energy.is_some() { 0.0 } else { foot(p.by()) };
    let mut open = Heap::new();
    for s in from {
        for back in [0u32, 1] {
            let way = s.street * 2 + back;
            let cost = p.cost(net, way);
            if !cost.is_finite() {
                continue;
            }
            let rest = if back == 0 { 1.0 - s.part } else { s.part };
            let c = cost * rest + s.off * foot + wrong_way(p, ask.heading, s.heading + 180.0 * back as f32);
            if c < room.cost(0, way) {
                room.set(0, way, c, NONE);
                open.push((key(c), way));
            }
        }
    }
    let mut around = vec![];
    let Some(first) = from.first() else { return Ok(()) };
    let home = net.nodes[net.streets[first.street as usize].a as usize].ball;
    let levels = Levels {
        reach: if wide {
            [12_000.0, 40_000.0, f32::INFINITY]
        } else {
            [f32::INFINITY; 3]
        },
    };
    while let Some((Reverse(k), way)) = open.pop() {
        let cost = room.cost(0, way);
        if f32::from_bits(k) > cost {
            continue;
        }
        room.looked += 1;
        if room.looked & 255 == 0 && ask.stop.stopped() {
            return Err(Error::Stopped);
        }
        if !on(net, way, cost) || cost > limit {
            break;
        }
        let n = net.end(way);
        let d = straight(&net.nodes[n as usize].ball, &home);
        let rank = levels.least(d);
        net.arrive(n, levels.large(d));
        around.clear();
        around.extend(net.at(n));
        for &street in &around {
            if rank > 0 && net.facts(street * 2).rank() < rank {
                continue;
            }
            for next in [street * 2, street * 2 + 1] {
                if net.start(next) != n {
                    continue;
                }
                let own = p.cost(net, next);
                if !own.is_finite() {
                    continue;
                }
                let turn = p.turn(net, way, next);
                let c = cost + turn + own;
                // One street past the limit is kept, so that its reached part is known.
                if cost <= limit && c.is_finite() && c < room.cost(0, next) {
                    room.set(0, next, c, way);
                    open.push((key(c), next));
                }
            }
        }
    }
    Ok(())
}

/// The way that a search with [`spread`] took to the end of a way.
pub fn back_from(room: &Room, way: u32) -> Vec<u32> {
    let mut ways = vec![way];
    while let Some(l) = room.sides[0]
        .get(ways[ways.len() - 1] as usize)
        .filter(|l| l.turn == room.turn && l.from != NONE)
    {
        ways.push(l.from);
    }
    ways.reverse();
    ways
}
