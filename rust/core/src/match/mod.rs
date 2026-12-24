//! On which street somebody is, from positions that shake, jump and stop in tunnels. A hidden Markov model over the streets
//! close to each position: a street fits when it is near and goes the same way, and when it can be reached from the last one
//! in about the distance that was moved.
use crate::route::cost::Profile;
use crate::route::facts::Kind;
use crate::route::file::Spot;
use crate::route::find::{apart, on_street};
use crate::route::net::{Net, QuickMap};
use crate::route::{Roads, Wish};
use crate::{metres, By, Fix, Point};
use std::cmp::Reverse;
use std::collections::BinaryHeap;

/// Streets further than this from a position are not looked at, in metres.
const WIDE: f64 = 50.0;
/// So many streets are kept for each position.
const MOST: usize = 10;
/// Metres that the way over streets and the straight line may usually differ.
const SHAKE: f64 = 9.0;
/// Positions stay away at most so long in a tunnel, in seconds.
pub const TUNNEL: f64 = 180.0;

/// Where a position lies on the streets.
#[derive(Clone, Debug, PartialEq)]
pub struct On {
    pub at: Point,
    /// Metres between the position and the street.
    pub off: f32,
    /// The direction of the street in the way that somebody goes, in degrees.
    pub heading: f32,
    pub kind: Kind,
    pub limit: u8,
    pub bridge: bool,
    pub tunnel: bool,
    /// The two ends of the street, and which way along it.
    pub from: Point,
    pub to: Point,
}

/// A track laid on the streets.
#[derive(Clone, Debug, Default)]
pub struct Matched {
    /// One for each position. Nothing where no street fits or where the position was wrong.
    pub on: Vec<Option<On>>,
    /// The way that was gone, also through tunnels. Several lines when the track has holes.
    pub lines: Vec<Vec<Point>>,
    pub metres: f64,
}

#[derive(Clone, Debug)]
struct State {
    way: u32,
    /// Metres along the way.
    gone: f64,
    at: Point,
    off: f64,
    heading: f32,
    cost: f64,
    /// Which state of the position before, and the streets between them.
    from: Option<usize>,
    between: Vec<u32>,
}

/// How a person moved, from the speeds of the track.
fn guess(track: &[Fix]) -> By {
    let mut speeds: Vec<f64> = track
        .windows(2)
        .filter(|w| w[1].when > w[0].when)
        .map(|w| {
            if w[1].speed >= 0.0 {
                w[1].speed as f64
            } else {
                metres(w[0].at, w[1].at) / (w[1].when - w[0].when)
            }
        })
        .collect();
    speeds.sort_by(f64::total_cmp);
    // The quick parts tell: a car at lights is as slow as somebody who walks.
    match speeds.get(speeds.len() * 17 / 20).copied().unwrap_or(0.0) {
        v if v < 2.6 => By::Walk,
        v if v < 7.5 => By::Bike,
        _ => By::Car,
    }
}

/// Leaves out positions that cannot be true: a jump that nobody drives, unless the next ones agree with it.
fn believable(track: &[Fix]) -> Vec<bool> {
    let mut ok = vec![false; track.len()];
    let mut last: Option<usize> = None;
    for i in 0..track.len() {
        let f = &track[i];
        if !(f.at.0.is_finite() && f.at.1.is_finite() && f.when.is_finite()) || f.off > 250.0 {
            continue;
        }
        let good = |a: &Fix, b: &Fix| {
            let t = (b.when - a.when).max(0.5);
            let top = (a.speed.max(b.speed).max(0.0) as f64 * 1.8 + 14.0).min(95.0);
            metres(a.at, b.at) <= top * t + (a.off + b.off).clamp(10.0, 120.0) as f64
        };
        match last {
            Some(l) if !good(&track[l], f) => {
                // Three in a row that fit each other are where the person really is.
                let next = [track.get(i + 1), track.get(i + 2)];
                let agree = matches!(next, [Some(a), Some(b)] if good(f, a) && good(a, b) && !good(&track[l], b));
                if !agree {
                    continue;
                }
            }
            _ => {}
        }
        ok[i] = true;
        last = Some(i);
    }
    ok
}

fn states(net: &mut Net, p: &mut Profile, f: &Fix, walk: bool) -> Vec<State> {
    let s = Spot::of(f.at);
    let d = ((WIDE + 250.0) / 0.110_574) as i32;
    let dx = ((d as f64 / s.lat().to_radians().cos().max(0.05)) as i32).min(1_000_000);
    net.need_all(
        Spot {
            x: s.x - dx,
            y: s.y - d,
        }
        .tidy(),
        Spot {
            x: s.x + dx,
            y: s.y + d,
        }
        .tidy(),
        |_| true,
    );
    net.need_far(s, 400.0);
    let sure = (f.off as f64).clamp(6.0, 30.0);
    let mut out = vec![];
    for street in net.close(s, WIDE) {
        let ok = [
            p.cost(net, street * 2).is_finite(),
            p.cost(net, street * 2 + 1).is_finite(),
        ];
        if !ok[0] && !ok[1] {
            continue;
        }
        let Some(x) = on_street(net, street, f.at).filter(|x| x.off as f64 <= WIDE) else {
            continue;
        };
        let long = net.streets[street as usize].long as f64;
        for (back, ok) in ok.into_iter().enumerate() {
            if !ok {
                continue;
            }
            let heading = (x.heading + 180.0 * back as f32).rem_euclid(360.0);
            let mut cost = (x.off as f64 / sure).powi(2) / 2.0;
            if f.speed > 2.0 && f.heading >= 0.0 {
                let d = apart(f.heading, heading) as f64;
                cost += ((d / 28.0).powi(2) / 2.0).min(if walk { 2.0 } else { 9.0 });
            }
            // Under a roof there are hardly any positions, so a position is seldom in a tunnel.
            if net.facts(street * 2).tunnel {
                cost += 2.5;
            }
            out.push(State {
                way: street * 2 + back as u32,
                gone: long * if back == 0 { x.part as f64 } else { 1.0 - x.part as f64 },
                at: x.at,
                off: x.off as f64,
                heading,
                cost,
                from: None,
                between: vec![],
            });
        }
    }
    out.sort_by(|a, b| a.cost.total_cmp(&b.cost).then(a.way.cmp(&b.way)));
    out.truncate(MOST);
    out
}

/// Metres over streets from one state to the ways of others, with the streets between. Only up to a limit.
fn over(net: &mut Net, p: &mut Profile, from: &State, targets: &[State], limit: f64) -> Vec<Option<(f64, Vec<u32>)>> {
    let long = |net: &Net, w: u32| net.streets[(w >> 1) as usize].long as f64;
    let mut out: Vec<Option<(f64, Vec<u32>)>> = targets
        .iter()
        .map(|t| {
            // Ahead on the same street, or a little behind because positions shake.
            (t.way == from.way && t.gone >= from.gone - 12.0).then(|| ((t.gone - from.gone).max(0.0), vec![]))
        })
        .collect();
    let mut best: QuickMap<u32, (f64, u32)> = QuickMap::default();
    let mut open = BinaryHeap::new();
    let start = long(net, from.way) - from.gone;
    best.insert(from.way, (start, u32::MAX));
    open.push((Reverse((start * 100.0) as u64), from.way));
    let mut left = targets.iter().filter(|t| t.way != from.way).count();
    while let Some((Reverse(k), way)) = open.pop() {
        let d = best[&way].0;
        if (d * 100.0) as u64 != k {
            continue;
        }
        if d > limit || left == 0 {
            break;
        }
        let n = net.end(way);
        net.arrive(n, false);
        for street in net.at(n).collect::<Vec<_>>() {
            for next in [street * 2, street * 2 + 1] {
                if net.start(next) != n || !p.cost(net, next).is_finite() {
                    continue;
                }
                let turn = if next == way ^ 1 {
                    35.0 // somebody turned around in the street
                } else if p.turn(net, way, next).is_finite() {
                    0.0
                } else {
                    continue;
                };
                let e = d + turn + long(net, next);
                if best.get(&next).is_none_or(|b| e < b.0 - 0.01) {
                    for (i, t) in targets.iter().enumerate().filter(|(_, t)| t.way == next) {
                        let m = d + turn + t.gone;
                        if m <= limit && out[i].as_ref().is_none_or(|o| m < o.0) {
                            left -= out[i].is_none() as usize;
                            let mut ways = vec![];
                            let mut w = way;
                            while w != from.way && w != u32::MAX && ways.len() < 4000 {
                                ways.push(w);
                                w = best[&w].1;
                            }
                            ways.reverse();
                            out[i] = Some((m, ways));
                        }
                    }
                    best.insert(next, (e, way));
                    open.push((Reverse((e * 100.0) as u64), next));
                }
            }
        }
    }
    out
}

impl Roads {
    /// The streets that a track was on. The kind of travel is guessed from the speeds.
    pub fn matched(&mut self, track: &[Fix]) -> Matched {
        self.matched_as(track, guess(track))
    }

    pub fn matched_as(&mut self, track: &[Fix], by: By) -> Matched {
        let (net, _) = self.parts();
        let mut p = Profile::new(by, Wish::Fast);
        let walk = by.is_foot();
        let ok = believable(track);
        // Positions that hardly moved say nothing new.
        let mut used: Vec<usize> = vec![];
        for i in (0..track.len()).filter(|&i| ok[i]) {
            let still = used.last().is_some_and(|&l: &usize| {
                let least = if track[i].speed >= 0.0 && track[i].speed < 1.0 && !walk {
                    18.0
                } else {
                    7.0
                };
                metres(track[l].at, track[i].at) < least
            });
            if !still {
                used.push(i);
            }
        }
        let mut rows: Vec<(usize, Vec<State>)> = vec![];
        let mut starts: Vec<usize> = vec![];
        for &i in &used {
            let mut now = states(net, &mut p, &track[i], walk);
            if now.is_empty() {
                continue;
            }
            let linked = match rows.last() {
                Some((l, last)) => {
                    let (a, b) = (&track[*l], &track[i]);
                    let straight = metres(a.at, b.at);
                    let gap = b.when - a.when;
                    let limit = straight * 1.8 + 220.0;
                    let mut any = false;
                    let mut next: Vec<(f64, Option<usize>, Vec<u32>)> = vec![(f64::INFINITY, None, vec![]); now.len()];
                    if (0.0..=TUNNEL * 1.5).contains(&gap) && straight < 9_000.0 {
                        for (n, s) in last.iter().enumerate() {
                            for (j, r) in over(net, &mut p, s, &now, limit).into_iter().enumerate() {
                                let Some((m, ways)) = r else { continue };
                                // Over a long gap the way bends more, so it may differ more.
                                let c = s.cost + (m - straight).abs() / (SHAKE + straight * 0.06) + now[j].cost;
                                if c < next[j].0 {
                                    next[j] = (c, Some(n), ways);
                                    any = true;
                                }
                            }
                        }
                    }
                    if any {
                        for (s, (c, from, ways)) in now.iter_mut().zip(next) {
                            (s.cost, s.from, s.between) = (c, from, ways);
                        }
                        now.retain(|s| s.from.is_some());
                    }
                    any
                }
                None => false,
            };
            if !linked {
                starts.push(rows.len());
            }
            rows.push((i, now));
        }
        // Back from the best end of each part.
        let mut chosen: Vec<usize> = vec![0; rows.len()];
        for (k, &s) in starts.iter().enumerate() {
            let end = starts.get(k + 1).copied().unwrap_or(rows.len());
            let best = |l: &[State]| {
                (0..l.len())
                    .min_by(|&a, &b| l[a].cost.total_cmp(&l[b].cost))
                    .unwrap_or(0)
            };
            let mut at = best(&rows[end - 1].1);
            for r in (s..end).rev() {
                chosen[r] = at;
                at = rows[r].1[at].from.unwrap_or(0);
            }
        }
        let mut out = Matched {
            on: vec![None; track.len()],
            ..Default::default()
        };
        for (r, (i, l)) in rows.iter().enumerate() {
            let s = &l[chosen[r]];
            out.on[*i] = Some(on(net, s));
            if starts.contains(&r) {
                out.lines.push(vec![s.at]);
                continue;
            }
            let before = &rows[r - 1].1[chosen[r - 1]];
            if let Some(line) = out.lines.last_mut() {
                let new = path(net, before, s);
                out.metres += new.windows(2).map(|w| metres(w[0], w[1])).sum::<f64>();
                line.extend(new.into_iter().skip(1));
            }
        }
        // Positions that stood still are where the one before them is.
        let mut last: Option<On> = None;
        for i in 0..track.len() {
            if out.on[i].is_some() {
                last = out.on[i].clone();
            } else if ok[i] {
                out.on[i] = last
                    .clone()
                    .filter(|o| metres(o.at, track[i].at) < WIDE + 20.0)
                    .map(|mut o| {
                        o.off = metres(o.at, track[i].at) as f32;
                        o
                    });
            }
        }
        out.lines.retain(|l| l.len() > 1);
        out
    }
}

fn on(net: &Net, s: &State) -> On {
    let f = net.facts(s.way);
    let end = |n: u32| net.nodes[n as usize].at.point();
    On {
        at: s.at,
        off: s.off as f32,
        heading: s.heading,
        kind: f.kind,
        limit: if s.way & 1 == 0 { f.limits.0 } else { f.limits.1 },
        bridge: f.bridge,
        tunnel: f.tunnel,
        from: end(net.start(s.way)),
        to: end(net.end(s.way)),
    }
}

/// The points between two states.
fn path(net: &Net, a: &State, b: &State) -> Vec<Point> {
    let part = |way: u32, from: f64, to: f64| -> Vec<Point> {
        let line = net.points(way);
        let mut m = 0.0;
        let mut out = vec![];
        for (i, p) in line.iter().enumerate() {
            if i > 0 {
                m += metres(line[i - 1], *p);
            }
            if m > from + 0.5 && m < to - 0.5 {
                out.push(*p);
            }
        }
        out
    };
    let mut out = vec![a.at];
    if a.way == b.way && b.between.is_empty() && b.gone >= a.gone - 12.0 {
        out.extend(part(a.way, a.gone, b.gone));
    } else {
        out.extend(part(a.way, a.gone, f64::INFINITY));
        for &w in &b.between {
            out.extend(net.points(w));
        }
        out.extend(part(b.way, -1.0, b.gone));
    }
    out.push(b.at);
    out.dedup();
    out
}

#[cfg(test)]
pub(crate) mod tests;
