//! The best order for many stops.
use super::find::{self, Ask};
use super::net::{QuickMap, QuickSet};
use super::{Profile, Roads, Wish};
use crate::{By, Error, Point, Result, Stop};

/// So many stops at most.
pub const MOST: usize = 25;
/// Up to so many stops that may move, every order is counted.
const EXACT: usize = 12;

/// The seconds from each place to each other one. Places that no street joins are a day apart.
pub fn table(r: &mut Roads, stops: &[Point], by: By, stop: &Stop) -> Result<Vec<Vec<f32>>> {
    if stops.len() > MOST {
        return Err(Error::Nothing(format!("at most {MOST} stops")));
    }
    r.fresh();
    let mut p = Profile::new(by, Wish::Fast);
    let mut snaps = vec![];
    for &s in stops {
        snaps.push(r.snaps(&mut p, s)?);
    }
    // Everything between them at once, when they are in one town.
    let far = stops
        .iter()
        .flat_map(|&a| stops.iter().map(move |&b| crate::metres(a, b)))
        .fold(0.0, f64::max);
    if far < 40_000.0 {
        if let Some(b) = crate::Bounds::of(stops) {
            let edge = 0.012;
            let low = super::Spot::new(b.west - edge, b.south - edge);
            let high = super::Spot::new(b.east + edge, b.north + edge);
            if b.east - b.west < 1.0 {
                r.net.need_all(low, high, |_| true);
            }
        }
    }
    const DAY: f32 = 86_400.0;
    let mut out = vec![vec![DAY; stops.len()]; stops.len()];
    let long = far >= 60_000.0;
    for i in 0..stops.len() {
        out[i][i] = 0.0;
        if long {
            // Far apart: one search for each pair looks at much less than all streets in the circle.
            for j in 0..stops.len() {
                if i != j {
                    let ask = Ask { stop, heading: None };
                    r.ahead(stops[i], stops[j], by);
                    let w = find::find(&mut r.net, &mut p, &mut r.room, &snaps[i], &snaps[j], &ask)?;
                    out[i][j] = w.map_or(DAY, |w| w.cost);
                }
            }
            continue;
        }
        // One search from here until all others are reached.
        let mut wants: QuickMap<u32, Vec<(usize, f32, f32)>> = QuickMap::default();
        for (j, l) in snaps.iter().enumerate().filter(|(j, _)| *j != i) {
            for s in l {
                for back in [0u32, 1] {
                    let w = s.street * 2 + back;
                    let c = p.cost(&r.net, w);
                    if c.is_finite() {
                        let rest = if back == 0 { 1.0 - s.part } else { s.part };
                        wants.entry(w).or_default().push((j, c * rest, s.off * 1.5));
                    }
                }
                // On the same street there is no need to go to its end.
                for a in snaps[i].iter().filter(|a| a.street == s.street) {
                    let w = s.street * 2 + (a.part > s.part) as u32;
                    let c = p.cost(&r.net, w) * (a.part - s.part).abs() + (a.off + s.off) * 1.5;
                    out[i][j] = out[i][j].min(c);
                }
            }
        }
        let first: QuickSet<u32> = snaps[i].iter().map(|s| s.street).collect();
        let row = &mut out[i];
        let mut left = stops.len() - 1;
        let mut seen = vec![false; stops.len()];
        let ask = Ask { stop, heading: None };
        let mut last = f32::INFINITY;
        find::spread(
            &mut r.net,
            &mut p,
            &mut r.room,
            &snaps[i],
            f32::MAX,
            false,
            &ask,
            &mut |_, w, c| {
                for &(j, rest, off) in wants.get(&w).map(Vec::as_slice).unwrap_or_default() {
                    // The first street of the way was only gone from its middle.
                    if !first.contains(&(w >> 1)) || c >= rest {
                        row[j] = row[j].min((c - rest).max(0.0) + off);
                    }
                    if !seen[j] {
                        seen[j] = true;
                        left -= 1;
                        if left == 0 {
                            // The other street of the last stop may still be better, but not by much.
                            last = c + 60.0;
                        }
                    }
                }
                c < last
            },
        )?;
    }
    Ok(out)
}

fn sum(t: &[Vec<f32>], l: &[usize], back: bool) -> f64 {
    let s: f64 = l.windows(2).map(|w| t[w[0]][w[1]] as f64).sum();
    s + if back && l.len() > 1 {
        t[l[l.len() - 1]][l[0]] as f64
    } else {
        0.0
    }
}

/// The best order from a table. The first place stays first, and every `fixed` one keeps its number.
pub fn best(t: &[Vec<f32>], fixed: &[bool], back: bool) -> Vec<usize> {
    let n = t.len();
    let held = |i: usize| i == 0 || fixed.get(i).copied().unwrap_or(false);
    let free: Vec<usize> = (0..n).filter(|&i| !held(i)).collect();
    let start: Vec<usize> = (0..n).collect();
    if free.len() < 2 {
        return start;
    }
    if free.len() <= EXACT {
        return exact(t, &free, n, back);
    }
    improve(t, &free, n, back)
}

/// Every order, by the set of the stops that are done and the last one of them.
fn exact(t: &[Vec<f32>], free: &[usize], n: usize, back: bool) -> Vec<usize> {
    let k = free.len();
    let is_free: Vec<bool> = (0..n).map(|i| free.contains(&i)).collect();
    // For each place in the order: the best sums by (set, last), where last is a number among the free ones, or k when the
    // place before was a held one.
    type Row = Vec<(f64, usize)>;
    let wide = k + 1;
    let empty = || vec![(f64::INFINITY, 0usize); (1 << k) * wide];
    let mut rows: Vec<Row> = vec![];
    let mut now = empty();
    now[k] = (0.0, 0);
    let mut held = 0;
    rows.push(now);
    for place in 1..n {
        let last = &rows[place - 1];
        let mut next = empty();
        for set in 0..1usize << k {
            for l in 0..wide {
                let (c, _) = last[set * wide + l];
                if !c.is_finite() {
                    continue;
                }
                let from = if l == k { held } else { free[l] };
                if !is_free[place] {
                    let d = c + t[from][place] as f64;
                    let slot = &mut next[set * wide + k];
                    if d < slot.0 {
                        *slot = (d, l);
                    }
                    continue;
                }
                for (j, &to) in free.iter().enumerate().filter(|(j, _)| set >> j & 1 == 0) {
                    let d = c + t[from][to] as f64;
                    let slot = &mut next[(set | 1 << j) * wide + j];
                    if d < slot.0 {
                        *slot = (d, l);
                    }
                }
            }
        }
        if !is_free[place] {
            held = place;
        }
        rows.push(next);
    }
    let all = (1 << k) - 1;
    let home = |l: usize| {
        if back {
            t[if l == k { held } else { free[l] }][0] as f64
        } else {
            0.0
        }
    };
    let cost = |l: usize| rows[n - 1][all * wide + l].0 + home(l);
    let mut l = (0..wide).min_by(|&a, &b| cost(a).total_cmp(&cost(b))).unwrap_or(k);
    let mut set = all;
    let mut out = vec![0; n];
    for place in (1..n).rev() {
        let (_, before) = rows[place][set * wide + l];
        if l == k {
            out[place] = place;
        } else {
            out[place] = free[l];
            set &= !(1 << l);
        }
        l = before;
    }
    out
}

/// A good start, then moves and turns until none helps, from several starts.
fn improve(t: &[Vec<f32>], free: &[usize], n: usize, back: bool) -> Vec<usize> {
    let mut slots: Vec<usize> = free.to_vec();
    slots.sort_unstable();
    let mut seed = 0x9e37_79b9_7f4a_7c15u64;
    let mut rnd = |m: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % m as u64) as usize
    };
    // The nearest one next.
    let mut l: Vec<usize> = (0..n).collect();
    let mut left = free.to_vec();
    for i in 1..n {
        if slots.contains(&i) {
            let from = l[i - 1];
            if let Some(b) = (0..left.len()).min_by(|&a, &b| t[from][left[a]].total_cmp(&t[from][left[b]])) {
                l[i] = left.swap_remove(b);
            }
        }
    }
    let better = |l: &mut Vec<usize>| {
        let mut now = sum(t, l, back);
        loop {
            let mut best = (now - 1e-3, None);
            for a in 0..slots.len() {
                for b in a + 1..slots.len() {
                    // Turn a part around, move one stop, or swap two. Held stops keep their place in all of them.
                    for kind in 0..4 {
                        let c = sum(t, &changed(l, &slots, a, b, kind), back);
                        if c < best.0 {
                            best = (c, Some((a, b, kind)));
                        }
                    }
                }
            }
            let Some((a, b, kind)) = best.1 else { return now };
            *l = changed(l, &slots, a, b, kind);
            now = best.0;
        }
    };
    let mut cost = better(&mut l);
    let mut best = (cost, l.clone());
    let mut idle = 0;
    for _ in 0..160 {
        if idle > 60 {
            break;
        }
        // A kick: three parts change places. Then again until nothing helps.
        let mut m = best.1.clone();
        let mut cut: Vec<usize> = (0..3).map(|_| rnd(slots.len())).collect();
        cut.sort_unstable();
        let values: Vec<usize> = slots.iter().map(|&s| m[s]).collect();
        let (a, b, c) = (cut[0], cut[1], cut[2]);
        let turned = [&values[..a], &values[b..c], &values[a..b], &values[c..]].concat();
        slots.iter().zip(turned).for_each(|(&s, v)| m[s] = v);
        cost = better(&mut m);
        if cost < best.0 - 1e-3 {
            best = (cost, m);
            idle = 0;
        } else {
            idle += 1;
        }
    }
    best.1
}

fn changed(l: &[usize], slots: &[usize], a: usize, b: usize, kind: u8) -> Vec<usize> {
    let mut v: Vec<usize> = slots[a..=b].iter().map(|&s| l[s]).collect();
    match kind {
        0 => v.reverse(),
        1 => v.rotate_left(1),
        2 => v.rotate_right(1),
        _ => {
            let last = v.len() - 1;
            v.swap(0, last)
        }
    }
    let mut out = l.to_vec();
    slots[a..=b].iter().zip(v).for_each(|(&s, x)| out[s] = x);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn table(n: usize, seed: u64) -> Vec<Vec<f32>> {
        let mut s = seed.wrapping_mul(0x9e37_79b9_7f4a_7c15) | 1;
        let mut r = || {
            s ^= s << 13;
            s ^= s >> 7;
            s ^= s << 17;
            (s % 10_000) as f32 / 10.0
        };
        let p: Vec<(f32, f32)> = (0..n).map(|_| (r(), r())).collect();
        let mut t = vec![vec![0.0; n]; n];
        for i in 0..n {
            for j in 0..n {
                if i != j {
                    // One way streets make it a little different in the other direction.
                    t[i][j] = (p[i].0 - p[j].0).hypot(p[i].1 - p[j].1) + r() * 0.05;
                }
            }
        }
        t
    }

    fn every(t: &[Vec<f32>], fixed: &[bool], back: bool) -> f64 {
        fn go(t: &[Vec<f32>], fixed: &[bool], back: bool, l: &mut Vec<usize>, best: &mut f64) {
            let n = t.len();
            if l.len() == n {
                *best = best.min(sum(t, l, back));
                return;
            }
            let here = l.len();
            for i in 1..n {
                if !l.contains(&i)
                    && (fixed[i] == (i == here)) | (!fixed[i] && !fixed[here])
                    && !(fixed[here] && i != here)
                {
                    l.push(i);
                    go(t, fixed, back, l, best);
                    l.pop();
                }
            }
        }
        let mut best = f64::INFINITY;
        go(t, fixed, back, &mut vec![0], &mut best);
        best
    }

    #[test]
    fn up_to_nine_stops_are_exact_and_held_ones_stay() {
        for seed in 1..25 {
            let n = 3 + seed as usize % 6;
            let t = table(n, seed);
            let fixed: Vec<bool> = (0..n)
                .map(|i| i > 0 && (seed as usize * 7 + i * 5).is_multiple_of(4))
                .collect();
            for back in [false, true] {
                let l = best(&t, &fixed, back);
                let mut sorted = l.clone();
                sorted.sort_unstable();
                assert_eq!(sorted, (0..n).collect::<Vec<_>>());
                assert!(l[0] == 0 && (0..n).all(|i| !fixed[i] || l[i] == i), "{l:?} {fixed:?}");
                assert!((sum(&t, &l, back) - every(&t, &fixed, back)).abs() < 0.01);
            }
        }
    }

    #[test]
    fn twenty_five_stops_are_within_three_percent() {
        // The best known order: a search with many more kicks from many starts would take long here, so each set is a ring
        // or a grid, of which the best order is known.
        for seed in 1..21u64 {
            let n = 25;
            let mut order: Vec<usize> = (1..n).collect();
            let mut s = seed * 7919;
            for i in (1..order.len()).rev() {
                s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
                order.swap(i, (s >> 33) as usize % (i + 1));
            }
            order.insert(0, 0);
            // Stop order[i] lies at place i of a ring.
            let at = |i: usize| {
                let a = i as f64 / n as f64 * std::f64::consts::TAU;
                (a.cos() * 1000.0, a.sin() * 600.0)
            };
            let mut t = vec![vec![0f32; n]; n];
            for i in 0..n {
                for j in 0..n {
                    let (p, q) = (at(i), at(j));
                    t[order[i]][order[j]] = (p.0 - q.0).hypot(p.1 - q.1) as f32;
                }
            }
            let known = sum(&t, &order, true);
            let l = best(&t, &[], true);
            assert!(sum(&t, &l, true) <= known * 1.03, "set {seed}");
        }
    }

    #[test]
    fn random_sets_are_as_good_as_a_much_longer_search() {
        for seed in 1..4 {
            let t = table(16, seed);
            let free: Vec<usize> = (1..16).collect();
            let known = sum(&t, &exact(&t, &free, 16, false), false);
            let got = sum(&t, &improve(&t, &free, 16, false), false);
            assert!(got <= known * 1.03, "{got} {known}");
        }
    }
}
