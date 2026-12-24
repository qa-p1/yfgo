//! The diary: from the fixes of a day, where somebody was and how they moved, and the fog that walks take from the map.
use crate::area::format::{broken, put_varint, varint};
use crate::area::Shape;
use crate::mvt::{piece, unworld};
use crate::{geo, metres, By, Fix, Point, Result};
use std::collections::{BTreeMap, HashSet};

/// Somebody is at a place when they stay in a circle of this many metres...
const ROOM: f64 = 90.0;
/// ...for at least this many seconds.
const STAY: f64 = 300.0;
/// Two stays at one place with less than this between them are one: the phone lost its way for a moment.
const AWAY: f64 = 240.0;
/// After so long without a fix nothing is said about what was between.
const SILENT: f64 = 3.0 * 3600.0;
/// Fixes that are further off than this say too little.
const OFF: f32 = 250.0;

#[derive(Clone, Debug, PartialEq)]
pub struct Visit {
    pub at: Point,
    /// Unix seconds.
    pub from: i64,
    pub to: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Move {
    pub from: i64,
    pub to: i64,
    pub line: Vec<Point>,
    pub metres: f64,
    /// A guess by the speed. It can be put right by hand.
    pub by: By,
    /// How sure the guess is, 0 to 1.
    pub sure: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Part {
    Visit(Visit),
    Move(Move),
}

impl Part {
    pub fn from(&self) -> i64 {
        match self {
            Part::Visit(v) => v.from,
            Part::Move(m) => m.from,
        }
    }
    pub fn to(&self) -> i64 {
        match self {
            Part::Visit(v) => v.to,
            Part::Move(m) => m.to,
        }
    }
}

/// Throws out fixes that cannot be: unsure ones, those out of order, and jumps to somewhere and back.
fn clean(fixes: &[Fix]) -> Vec<Fix> {
    let mut l: Vec<Fix> = vec![];
    for f in fixes {
        let good = f.at.0.is_finite()
            && f.at.1.is_finite()
            && f.at.1.abs() <= 90.0
            && f.when.is_finite()
            && f.off.is_finite()
            && f.off <= OFF;
        if good && l.last().is_none_or(|p| f.when > p.when) {
            l.push(*f);
        }
    }
    let fast = |a: &Fix, b: &Fix| metres(a.at, b.at) / (b.when - a.when).max(1.0);
    let mut keep = vec![true; l.len()];
    for i in 1..l.len().saturating_sub(1) {
        let (a, b, c) = (&l[i - 1], &l[i], &l[i + 1]);
        let out = metres(a.at, b.at).min(metres(b.at, c.at));
        // Out and back at once, faster than any train, while the two around it are close together.
        if out > 200.0 && fast(a, b) > 90.0 && fast(b, c) > 90.0 && metres(a.at, c.at) < out / 2.0 {
            keep[i] = false;
        }
    }
    let mut k = keep.into_iter();
    l.retain(|_| k.next().unwrap_or(true));
    l
}

/// The middle of fixes that come one after the other.
struct Middle {
    first: Point,
    sum: (f64, f64, f64),
    last: Option<Fix>,
}

impl Middle {
    fn new(f: &Fix) -> Self {
        Self {
            first: f.at,
            sum: (0.0, 0.0, 0.0),
            last: Some(*f),
        }
    }

    fn with(&self, f: &Fix, seconds: f64) -> (f64, f64, f64) {
        // Sure fixes count more, and each for the time until the next one, or many quick ones at the door would weigh more
        // than an hour. Steps from the first one, so that 180 degrees are no edge.
        let w = seconds.clamp(1.0, 120.0) / (f.off.max(10.0) as f64).powi(2);
        (
            self.sum.0 + crate::lon(f.at.0 - self.first.0) * w,
            self.sum.1 + (f.at.1 - self.first.1) * w,
            self.sum.2 + w,
        )
    }

    fn put(&mut self, f: &Fix) {
        if let Some(l) = self.last {
            self.sum = self.with(&l, f.when - l.when);
        }
        self.last = Some(*f);
    }

    fn at(&self) -> Point {
        let s = self.last.map_or(self.sum, |l| self.with(&l, 30.0));
        (crate::lon(self.first.0 + s.0 / s.2), self.first.1 + s.1 / s.2)
    }
}

fn middle(l: &[Fix]) -> Point {
    let mut m = Middle::new(&l[0]);
    l[1..].iter().for_each(|f| m.put(f));
    m.at()
}

/// Visits and moves of some fixes, in order. Days without fixes give nothing.
pub fn day(fixes: &[Fix]) -> Vec<Part> {
    let l = clean(fixes);
    // Stays: from, to (indexes, both in it).
    let mut stays: Vec<(usize, usize, Point)> = vec![];
    let mut i = 0;
    while i < l.len() {
        let mut j = i;
        let mut c = l[i].at;
        let mut m = Middle::new(&l[i]);
        while j + 1 < l.len() {
            let next = &l[j + 1];
            let room = ROOM + (next.off as f64 / 2.0).min(60.0);
            if metres(c, next.at) > room {
                // One stray fix while the rest stays.
                let back = l
                    .get(j + 2)
                    .is_some_and(|n| metres(c, n.at) <= room && n.when - l[j].when < AWAY);
                if !back {
                    break;
                }
            }
            j += 1;
            m.put(&l[j]);
            c = m.at();
        }
        if l[j].when - l[i].when >= STAY {
            // The first and last steps out of the door belong to the way.
            let near = |f: &Fix| metres(c, f.at) <= 40.0 + (f.off as f64 / 2.0).min(60.0);
            let (mut a, mut b) = (i, j);
            while b > a && !near(&l[b]) {
                b -= 1;
            }
            while a < b && !near(&l[a]) {
                a += 1;
            }
            let inside: Vec<Fix> = l[a..=b].iter().filter(|f| near(f)).copied().collect();
            let c = if inside.is_empty() { c } else { middle(&inside) };
            stays.push((a, b, c));
            i = j + 1;
        } else {
            i += 1;
        }
    }
    // The same place twice in a row.
    let mut joined: Vec<(usize, usize, Point)> = vec![];
    for s in stays {
        match joined.last_mut() {
            Some(p) if metres(p.2, s.2) < ROOM * 1.3 && l[s.0].when - l[p.1].when < AWAY.max(STAY) => {
                p.1 = s.1;
                p.2 = middle(&l[p.0..=p.1]);
            }
            _ => joined.push(s),
        }
    }
    let mut out = vec![];
    let mut at = 0;
    for (a, b, c) in &joined {
        moves(&l[at.min(*a)..=*a], &mut out);
        out.push(Part::Visit(Visit {
            at: *c,
            from: l[*a].when as i64,
            to: l[*b].when as i64,
        }));
        at = *b;
    }
    if let Some(rest) = l.get(at..) {
        moves(rest, &mut out);
    }
    out
}

/// A way between two stays, in parts where nothing was known for hours.
fn moves(l: &[Fix], out: &mut Vec<Part>) {
    let mut from = 0;
    for i in 1..=l.len() {
        if i < l.len() && l[i].when - l[i - 1].when < SILENT {
            continue;
        }
        let p = &l[from..i];
        from = i;
        let line: Vec<Point> = p.iter().map(|f| f.at).collect();
        let long: f64 = line.windows(2).map(|w| metres(w[0], w[1])).sum();
        let (Some(a), Some(b)) = (p.first(), p.last()) else {
            continue;
        };
        if p.len() < 2 || long < 60.0 {
            continue;
        }
        let (by, sure) = guess(p);
        out.push(Part::Move(Move {
            from: a.when as i64,
            to: b.when as i64,
            line: geo::simplify(&line, 5.0),
            metres: long,
            by,
            sure,
        }));
    }
}

/// How somebody moved, by the speed that they reach often and by how often they stop.
fn guess(p: &[Fix]) -> (By, f32) {
    let mut fast: Vec<f64> = vec![];
    for w in p.windows(2) {
        let t = w[1].when - w[0].when;
        let v = if w[1].speed >= 0.0 {
            w[1].speed as f64
        } else {
            metres(w[0].at, w[1].at) / t.max(1.0)
        };
        // Standing at a light says nothing.
        if v > 0.4 {
            fast.push(v);
        }
    }
    if fast.is_empty() {
        return (By::Walk, 0.3);
    }
    fast.sort_by(f64::total_cmp);
    let of = |q: f64| fast[((fast.len() - 1) as f64 * q) as usize];
    let (mid, high) = (of(0.5), of(0.9));
    let few = if fast.len() < 5 { 0.6 } else { 1.0 };
    let (by, sure) = match (mid, high) {
        (m, h) if h < 2.4 && m < 2.0 => (By::Walk, 0.95),
        // On foot too, but running.
        (m, h) if h < 4.5 && m < 3.6 => (By::Walk, 0.6),
        (m, h) if h < 9.0 && m < 7.0 => (By::Bike, 0.7),
        // Faster than any street allows.
        (_, h) if h > 45.0 => (By::Transit, 0.8),
        _ => (By::Car, 0.65),
    };
    (by, sure * few)
}

// The fog.

/// Squares of the map at this zoom are 38 m wide at the equator and 27 m in Paris.
pub const FOG: u8 = 20;

/// Squares where somebody was. It only grows, and it knows nothing about when.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Fog {
    /// By row: columns.
    rows: BTreeMap<u32, std::collections::BTreeSet<u32>>,
}

impl Fog {
    /// Clears a way with `wide` metres to both sides. Steps longer than 300 m are no way: nobody knows what was between.
    pub fn clear(&mut self, line: &[Point], wide: f64) {
        let mut before: Option<Point> = None;
        for &p in line {
            let steps = match before {
                Some(b) if metres(b, p) <= 300.0 => (metres(b, p) / 15.0).ceil().max(1.0) as usize,
                _ => 1,
            };
            for i in 1..=steps {
                let t = i as f64 / steps as f64;
                let q = match before {
                    Some(b) if steps > 1 => (b.0 + (p.0 - b.0) * t, b.1 + (p.1 - b.1) * t),
                    _ => p,
                };
                self.spot(q, wide);
            }
            before = Some(p);
        }
    }

    fn spot(&mut self, p: Point, wide: f64) {
        if !p.0.is_finite() || !p.1.is_finite() || p.1.abs() > 85.0 {
            return;
        }
        let (x, y) = crate::mvt::world(p);
        let n = 2f64.powi(FOG as i32);
        let (x, y) = (x * n, y * n);
        let side = 40_075_016.7 / n * p.1.to_radians().cos();
        let r = (wide / side).clamp(0.0, 40.0);
        for j in (y - r).floor() as i64..=(y + r).floor() as i64 {
            for i in (x - r).floor() as i64..=(x + r).floor() as i64 {
                // The nearest point of the square to where somebody was.
                let dx = (i as f64 - x).max(x - i as f64 - 1.0).max(0.0);
                let dy = (j as f64 - y).max(y - j as f64 - 1.0).max(0.0);
                if dx.hypot(dy) <= r && (0..1 << FOG).contains(&j) {
                    let i = i.rem_euclid(1 << FOG) as u32;
                    self.rows.entry(j as u32).or_default().insert(i);
                }
            }
        }
    }

    pub fn has(&self, p: Point) -> bool {
        let (x, y) = piece(FOG, p);
        self.rows.get(&y).is_some_and(|r| r.contains(&x))
    }

    pub fn len(&self) -> usize {
        self.rows.values().map(|r| r.len()).sum()
    }

    pub fn is_empty(&self) -> bool {
        self.rows.is_empty()
    }

    /// Square kilometres that are free.
    pub fn km2(&self) -> f64 {
        let n = 2f64.powi(FOG as i32);
        self.rows
            .iter()
            .map(|(y, r)| {
                let la = unworld((0.0, (*y as f64 + 0.5) / n)).1.to_radians();
                let side = 40_075.016_7 / n * la.cos();
                side * side * r.len() as f64
            })
            .sum()
    }

    /// Joins the fog of another device.
    pub fn join(&mut self, o: &Fog) {
        for (y, r) in &o.rows {
            self.rows.entry(*y).or_default().extend(r);
        }
    }

    /// Few bytes: 10 km of a way are about 1 KB.
    pub fn write(&self) -> Vec<u8> {
        let mut b = b"YFFG\x01".to_vec();
        put_varint(&mut b, self.rows.len() as u64);
        let mut last = 0;
        for (y, r) in &self.rows {
            put_varint(&mut b, (y - last) as u64);
            last = *y;
            let runs = runs(r);
            put_varint(&mut b, runs.len() as u64);
            let mut at = 0;
            for (from, to) in runs {
                put_varint(&mut b, (from - at) as u64);
                put_varint(&mut b, (to - from) as u64);
                at = to;
            }
        }
        let mut c = flate2::Crc::new();
        c.update(&b);
        b.extend(c.sum().to_le_bytes());
        b
    }

    pub fn read(b: &[u8]) -> Result<Self> {
        if b.get(..5) != Some(b"YFFG\x01") || b.len() < 9 {
            return Err(broken("this is no fog"));
        }
        let (b, sum) = b.split_at(b.len() - 4);
        let mut c = flate2::Crc::new();
        c.update(b);
        if sum != c.sum().to_le_bytes() {
            return Err(broken("the fog is damaged"));
        }
        let mut at = 5;
        let mut out = Self::default();
        let mut y = 0u64;
        let side = 1u64 << FOG;
        let bad = || broken("the fog is damaged");
        for _ in 0..varint(b, &mut at)? {
            y = y
                .checked_add(varint(b, &mut at)?)
                .filter(|y| *y < side)
                .ok_or_else(bad)?;
            let row = out.rows.entry(y as u32).or_default();
            let mut x = 0u64;
            for _ in 0..varint(b, &mut at)? {
                let from = x.checked_add(varint(b, &mut at)?).ok_or_else(bad)?;
                x = from
                    .checked_add(varint(b, &mut at)?)
                    .filter(|x| *x <= side)
                    .ok_or_else(bad)?;
                row.extend(from as u32..x as u32);
            }
        }
        Ok(out)
    }

    /// Free places in a box as rings for the map, each a rectangle or several joined downwards. `zoom`: of the map that is
    /// shown, because from far small squares are one.
    pub fn rings(&self, b: &crate::Bounds, zoom: u8) -> Vec<Vec<Point>> {
        let up = FOG.saturating_sub(zoom.saturating_add(6)).min(10);
        let ((x0, y0), (x1, y1)) = (piece(FOG, (b.west, b.north)), piece(FOG, (b.east, b.south)));
        let mut rows: BTreeMap<u32, std::collections::BTreeSet<u32>> = BTreeMap::new();
        for (y, r) in self.rows.range(y0..=y1) {
            let to = rows.entry(y >> up).or_default();
            if x0 <= x1 {
                to.extend(r.range(x0..=x1).map(|x| x >> up));
            } else {
                to.extend(r.range(x0..).chain(r.range(..=x1)).map(|x| x >> up));
            }
        }
        let n = 2f64.powi((FOG - up) as i32);
        // Runs that are the same in the next row become one rectangle.
        let mut open: BTreeMap<(u32, u32), u32> = BTreeMap::new();
        let mut out = vec![];
        let mut close = |(x, e): (u32, u32), from: u32, to: u32| {
            let p = |x: u32, y: u32| unworld((x as f64 / n, y as f64 / n));
            out.push(vec![p(x, from), p(e, from), p(e, to), p(x, to)]);
        };
        let mut last = None;
        for (y, r) in &rows {
            let here: HashSet<(u32, u32)> = runs(r).into_iter().collect();
            let next = last == Some(y.wrapping_sub(1));
            let end = last.map_or(0, |l: u32| l + 1);
            open.retain(|k, from| {
                let goes_on = next && here.contains(k);
                if !goes_on {
                    close(*k, *from, end);
                }
                goes_on
            });
            for k in here {
                open.entry(k).or_insert(*y);
            }
            last = Some(*y);
        }
        let end = last.map_or(0, |l| l + 1);
        open.into_iter().for_each(|(k, from)| close(k, from, end));
        out
    }

    /// The free places as one shape, to search only there or only elsewhere.
    pub fn shape(&self, b: &crate::Bounds) -> Shape {
        Shape::Borders {
            rings: self.rings(b, FOG),
        }
    }
}

/// Numbers that follow each other, as from and to (not included).
fn runs(r: &std::collections::BTreeSet<u32>) -> Vec<(u32, u32)> {
    let mut out: Vec<(u32, u32)> = vec![];
    for &x in r {
        match out.last_mut() {
            Some(l) if l.1 == x => l.1 += 1,
            _ => out.push((x, x + 1)),
        }
    }
    out
}

/// How much of some streets somebody knows: metres walked and metres in all.
pub fn known_streets<'a>(fog: &Fog, streets: impl Iterator<Item = &'a [Point]>) -> (f64, f64) {
    let (mut known, mut all) = (0.0, 0.0);
    for l in streets {
        for w in l.windows(2) {
            let long = metres(w[0], w[1]);
            let n = (long / 10.0).ceil().clamp(1.0, 10_000.0);
            all += long;
            for i in 0..n as usize {
                let t = (i as f64 + 0.5) / n;
                if fog.has((w[0].0 + (w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t)) {
                    known += long / n;
                }
            }
        }
    }
    (known, all)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Dice;
    use crate::{bearing, go, Bounds};

    const HOME: Point = (77.2050, 28.6100);
    const WORK: Point = (77.2450, 28.6350);
    const CAFE: Point = (77.2425, 28.6330);

    struct Maker {
        l: Vec<Fix>,
        t: f64,
        d: Dice,
    }

    impl Maker {
        fn fix(&mut self, p: Point, off: f32) {
            let at = go(p, self.d.between(0.0, 360.0), self.d.between(0.0, off as f64 * 0.8));
            self.l.push(Fix {
                at,
                when: self.t,
                off,
                speed: -1.0,
                heading: -1.0,
            });
        }
        fn stay(&mut self, p: Point, minutes: f64) {
            let end = self.t + minutes * 60.0;
            while self.t < end {
                let off = [8.0, 15.0, 40.0][self.d.below(3) as usize];
                self.fix(p, off);
                self.t += self.d.between(40.0, 100.0);
            }
        }
        fn go(&mut self, to: Point, speed: f64) {
            let from = self.l.last().map_or(HOME, |f| f.at);
            let (b, long) = (bearing(from, to), metres(from, to));
            let mut m = 0.0;
            while m < long {
                self.fix(go(from, b, m), 8.0);
                let dt = self.d.between(4.0, 12.0);
                self.t += dt;
                m += speed * dt * self.d.between(0.85, 1.15);
            }
        }
    }

    #[test]
    fn a_week_of_made_up_days() {
        for w in 0..7u64 {
            let mut m = Maker {
                l: vec![],
                t: 1_798_000_000.0 + w as f64 * 86_400.0,
                d: Dice(w + 1),
            };
            m.stay(HOME, 60.0);
            m.go(WORK, 11.0);
            m.stay(WORK, 180.0);
            m.go(CAFE, 1.3);
            m.stay(CAFE, 40.0);
            m.go(WORK, 1.3);
            m.stay(WORK, 200.0);
            m.go(HOME, 5.0);
            m.stay(HOME, 90.0);
            // A fix from the other side of the town, a very unsure one, and one from the past.
            let mut l = m.l.clone();
            let i = l.len() / 2;
            l[i].at = (77.0, 28.4);
            l[i + 30].off = 3000.0;
            l[i + 31].when -= 5000.0;
            let parts = day(&l);
            let visits: Vec<&Visit> = parts
                .iter()
                .filter_map(|p| match p {
                    Part::Visit(v) => Some(v),
                    _ => None,
                })
                .collect();
            let moves: Vec<&Move> = parts
                .iter()
                .filter_map(|p| match p {
                    Part::Move(m) => Some(m),
                    _ => None,
                })
                .collect();
            let short: Vec<String> = parts
                .iter()
                .map(|p| match p {
                    Part::Visit(v) => format!("visit {} s", v.to - v.from),
                    Part::Move(m) => format!("{:?} {:.0} m {} s", m.by, m.metres, m.to - m.from),
                })
                .collect();
            assert_eq!((visits.len(), moves.len()), (5, 4), "{w} {short:?}");
            for (v, (at, minutes)) in
                visits
                    .iter()
                    .zip([(HOME, 60.0), (WORK, 180.0), (CAFE, 40.0), (WORK, 200.0), (HOME, 90.0)])
            {
                assert!(metres(v.at, at) < 25.0, "{w} {minutes} {}", metres(v.at, at));
                assert!(((v.to - v.from) as f64 / 60.0 - minutes).abs() < 4.0, "{w} {minutes}");
            }
            let by: Vec<By> = moves.iter().map(|m| m.by).collect();
            assert_eq!(by, [By::Car, By::Walk, By::Walk, By::Bike], "{w}");
            assert!((moves[0].metres / metres(HOME, WORK) - 1.0).abs() < 0.1);
            assert!(parts.windows(2).all(|p| p[0].to() <= p[1].from()));
        }
    }

    #[test]
    fn little_or_nothing() {
        assert!(day(&[]).is_empty());
        let f = |t: f64, at| Fix {
            at,
            when: t,
            off: 5.0,
            speed: -1.0,
            heading: -1.0,
        };
        assert!(day(&[f(1.0, HOME)]).is_empty());
        assert!(day(&[f(1.0, (f64::NAN, 1.0)), f(f64::NAN, HOME)]).is_empty());
        // Six hours without a fix between two towns: no move is made up.
        assert!(day(&[f(1.0, HOME), f(21_600.0, WORK)]).is_empty());
        // A phone that lies at home and tells its place twice a day.
        let v = day(&[f(1.0, HOME), f(40_000.0, HOME)]);
        assert!(matches!(v.as_slice(), [Part::Visit(_)]));
    }

    #[test]
    fn walks_clear_the_fog() {
        let mut f = Fog::default();
        assert!(f.is_empty() && f.km2() == 0.0);
        let line = [HOME, go(HOME, 90.0, 250.0), go(HOME, 90.0, 500.0)];
        f.clear(&line, 20.0);
        assert!(f.has(HOME) && f.has(go(HOME, 90.0, 333.0)) && !f.has(go(HOME, 0.0, 90.0)));
        // About 500 m by 40 to 90 m.
        assert!((0.02..0.07).contains(&f.km2()), "{}", f.km2());
        let b = f.write();
        assert!(b.len() < 60);
        assert_eq!(Fog::read(&b).unwrap(), f);
        assert!(Fog::read(b"").is_err() && Fog::read(&b[..b.len() - 1]).is_err());
        let mut d = Dice(3);
        for _ in 0..2000 {
            let mut c = b.clone();
            let i = 5 + d.below(c.len() as u64 - 5) as usize;
            c[i] = d.next() as u8;
            let _ = Fog::read(&c);
        }
        let mut other = Fog::default();
        other.clear(&[WORK], 20.0);
        // Far away is no way: only its two ends are free.
        other.clear(&[WORK, CAFE], 0.0);
        assert!(other.len() < 20);
        f.join(&other);
        assert!(f.has(WORK) && f.has(HOME));
    }

    #[test]
    fn rings_cover_what_is_free() {
        let mut f = Fog::default();
        let mut d = Dice(4);
        for _ in 0..30 {
            let a = go(HOME, d.between(0.0, 360.0), d.between(0.0, 1500.0));
            f.clear(&[a, go(a, d.between(0.0, 360.0), 200.0)], 25.0);
        }
        let b = Bounds::around(HOME, 3000.0);
        let rings = f.rings(&b, 16);
        assert!(rings.len() < f.len());
        let km2: f64 = rings.iter().map(|r| geo::area(r) / 1e6).sum();
        assert!((km2 / f.km2() - 1.0).abs() < 0.01, "{km2} {}", f.km2());
        assert!(f.rings(&b, 8).len() < rings.len());
        assert!(f.rings(&Bounds::around((0.0, 0.0), 1000.0), 16).is_empty());
        for _ in 0..300 {
            let p = go(HOME, d.between(0.0, 360.0), d.between(0.0, 1800.0));
            assert_eq!(f.shape(&b).has(p), f.has(p));
        }
    }

    #[test]
    fn percent_of_the_streets() {
        let mut f = Fog::default();
        let end = go(HOME, 90.0, 1000.0);
        let streets = [vec![HOME, end], vec![go(HOME, 0.0, 500.0), go(end, 0.0, 500.0)]];
        let walk: Vec<Point> = (0..=20).map(|i| go(HOME, 90.0, i as f64 * 25.0)).collect();
        f.clear(&walk, 15.0);
        let (known, all) = known_streets(&f, streets.iter().map(|s| s.as_slice()));
        assert!(
            (all - 2000.0).abs() < 2.0 && (known - 520.0).abs() < 40.0,
            "{known} {all}"
        );
    }
}
