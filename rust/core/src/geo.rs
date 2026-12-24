//! Shapes and dates: small sums that several parts need.
use crate::{Bounds, Point, EARTH};

/// Days since 1 January 1970 of a date.
pub fn days(year: i64, month: u32, day: u32) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * ((month as i64 + 9) % 12) + 2) / 5 + day as i64 - 1;
    era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
}

/// The date of a day since 1 January 1970: year, month, day.
pub fn date(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (
        yoe + era * 400 + (m <= 2) as i64,
        m,
        (doy - (153 * mp + 2) / 5 + 1) as u32,
    )
}

/// Square metres inside a ring, on the globe. The first point may be repeated at the end or not.
pub fn area(ring: &[Point]) -> f64 {
    let Some(&a) = ring.first() else { return 0.0 };
    let mut sum = 0.0;
    for (i, p) in ring.iter().enumerate() {
        let q = ring.get(i + 1).copied().unwrap_or(a);
        // Over the line of 180 degrees the step is the short one.
        let dx = (q.0 - p.0 + 540.0).rem_euclid(360.0) - 180.0;
        sum += dx.to_radians() * (2.0 + p.1.to_radians().sin() + q.1.to_radians().sin());
    }
    let whole = 4.0 * std::f64::consts::PI * EARTH * EARTH;
    let a = (sum * EARTH * EARTH / 2.0).abs();
    // A ring around a pole counts the other side of the globe.
    a.min((whole - a).abs())
}

/// The parts of a line inside a box that does not go over the line of 180 degrees.
pub fn clip_line(line: &[Point], b: &Bounds) -> Vec<Vec<Point>> {
    let mut out: Vec<Vec<Point>> = vec![];
    let mut open = false;
    for w in line.windows(2) {
        let (p, q) = (w[0], w[1]);
        let (dx, dy) = (q.0 - p.0, q.1 - p.1);
        let (mut from, mut to) = (0.0f64, 1.0f64);
        for (d, room) in [
            (-dx, p.0 - b.west),
            (dx, b.east - p.0),
            (-dy, p.1 - b.south),
            (dy, b.north - p.1),
        ] {
            if d == 0.0 {
                if room < 0.0 {
                    to = -1.0;
                }
            } else if d < 0.0 {
                from = from.max(room / d);
            } else {
                to = to.min(room / d);
            }
        }
        if from > to {
            open = false;
            continue;
        }
        let at = |t: f64| {
            if t <= 0.0 {
                p
            } else if t >= 1.0 {
                q
            } else {
                (p.0 + dx * t, p.1 + dy * t)
            }
        };
        match out.last_mut() {
            Some(l) if open && from <= 0.0 => l.push(at(to)),
            _ => out.push(vec![at(from), at(to)]),
        }
        open = to >= 1.0;
    }
    out.retain(|l| l.iter().any(|p| *p != l[0]));
    out
}

/// The part of an area inside a box. A shape that is cut into several pieces stays one ring with edges on the box, which is
/// right for sums.
pub fn clip_ring(ring: &[Point], b: &Bounds) -> Vec<Point> {
    let mut l = ring.to_vec();
    for side in 0..4 {
        let inside = |p: Point| match side {
            0 => p.0 >= b.west,
            1 => p.0 <= b.east,
            2 => p.1 >= b.south,
            _ => p.1 <= b.north,
        };
        let cut = |p: Point, q: Point| match side {
            0 | 1 => {
                let x = if side == 0 { b.west } else { b.east };
                (x, p.1 + (q.1 - p.1) * (x - p.0) / (q.0 - p.0))
            }
            _ => {
                let y = if side == 2 { b.south } else { b.north };
                (p.0 + (q.0 - p.0) * (y - p.1) / (q.1 - p.1), y)
            }
        };
        let mut out = Vec::with_capacity(l.len() + 4);
        for i in 0..l.len() {
            let (p, q) = (l[(i + l.len() - 1) % l.len()], l[i]);
            match (inside(p), inside(q)) {
                (true, true) => out.push(q),
                (true, false) => out.push(cut(p, q)),
                (false, true) => out.extend([cut(p, q), q]),
                _ => {}
            }
        }
        l = out;
    }
    l
}

/// The same line with fewer points: none that is left out is further than so many metres from it.
pub fn simplify(line: &[Point], off: f64) -> Vec<Point> {
    if line.len() < 3 {
        return line.to_vec();
    }
    let mut keep = vec![false; line.len()];
    keep[0] = true;
    keep[line.len() - 1] = true;
    let mut todo = vec![(0, line.len() - 1)];
    while let Some((a, b)) = todo.pop() {
        let (mut far, mut at) = (off, 0);
        for i in a + 1..b {
            let d = beside(line[i], line[a], line[b]);
            if d > far {
                (far, at) = (d, i);
            }
        }
        if at > 0 {
            keep[at] = true;
            todo.extend([(a, at), (at, b)]);
        }
    }
    line.iter().zip(keep).filter(|k| k.1).map(|k| *k.0).collect()
}

/// Metres from a point to a short line between two others, as on a flat sheet.
pub fn beside(p: Point, a: Point, b: Point) -> f64 {
    let kx = EARTH.to_radians() * p.1.to_radians().cos();
    let ky = EARTH.to_radians();
    let flat = |q: Point| ((q.0 - p.0) * kx, (q.1 - p.1) * ky);
    let (a, b) = (flat(a), flat(b));
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let n = dx * dx + dy * dy;
    let t = if n > 0.0 {
        (-(a.0 * dx + a.1 * dy) / n).clamp(0.0, 1.0)
    } else {
        0.0
    };
    (a.0 + dx * t).hypot(a.1 + dy * t)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Dice;

    const BOX: Bounds = Bounds {
        west: 10.0,
        south: 50.0,
        east: 10.02,
        north: 50.02,
    };

    #[test]
    fn areas_of_known_things() {
        // One degree by one degree at the equator.
        let a = area(&[(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]);
        assert!((a / 1.2364e10 - 1.0).abs() < 0.001, "{a}");
        // The same over the line of 180 degrees, and the other way round.
        let b = area(&[(179.5, 1.0), (-179.5, 1.0), (-179.5, 0.0), (179.5, 0.0), (179.5, 1.0)]);
        assert!((a - b).abs() < 1.0);
        let north: Vec<Point> = (0..360).map(|x| (x as f64 - 180.0, 60.0)).collect();
        let cap = 2.0 * std::f64::consts::PI * EARTH * EARTH * (1.0 - 60f64.to_radians().sin());
        assert!((area(&north) / cap - 1.0).abs() < 0.001);
        assert_eq!(area(&[]), 0.0);
    }

    #[test]
    fn a_line_is_cut_at_the_box() {
        let l = clip_line(&[(9.99, 50.01), (10.01, 50.01), (10.01, 50.03), (10.05, 50.03)], &BOX);
        assert_eq!(l.len(), 1);
        assert!((l[0][0].0 - 10.0).abs() < 1e-12 && (l[0][2].1 - 50.02).abs() < 1e-12);
        assert!(clip_line(&[(9.0, 50.0), (9.0, 50.02)], &BOX).is_empty());
        assert!(clip_line(&[], &BOX).is_empty());
        let mut r = Dice(3);
        for _ in 0..2000 {
            let l: Vec<Point> = (0..6)
                .map(|_| (r.between(9.98, 10.04), r.between(49.98, 50.04)))
                .collect();
            let cut = clip_line(&l, &BOX);
            // Every point is in the box, and as long as what a fine walk along the line finds inside.
            let inside = |p: Point| p.0 > 10.0 - 1e-9 && p.0 < 10.02 + 1e-9 && p.1 > 50.0 - 1e-9 && p.1 < 50.02 + 1e-9;
            assert!(cut.iter().flatten().all(|p| inside(*p)));
            let long = |l: &[Point]| {
                l.windows(2)
                    .map(|w| (w[1].0 - w[0].0).hypot(w[1].1 - w[0].1))
                    .sum::<f64>()
            };
            let walked: f64 = l
                .windows(2)
                .map(|w| {
                    let n = (0..1000)
                        .filter(|i| {
                            let t = (*i as f64 + 0.5) / 1000.0;
                            inside((w[0].0 + (w[1].0 - w[0].0) * t, w[0].1 + (w[1].1 - w[0].1) * t))
                        })
                        .count();
                    long(w) * n as f64 / 1000.0
                })
                .sum();
            assert!((cut.iter().map(|l| long(l)).sum::<f64>() - walked).abs() < 5e-4);
        }
    }

    #[test]
    fn a_ring_is_cut_at_the_box() {
        let all = area(&[(10.0, 50.0), (10.02, 50.0), (10.02, 50.02), (10.0, 50.02)]);
        let big = [(9.0, 49.0), (11.0, 49.0), (11.0, 51.0), (9.0, 51.0)];
        assert!((area(&clip_ring(&big, &BOX)) / all - 1.0).abs() < 1e-9);
        let half = [(9.0, 49.0), (10.01, 49.0), (10.01, 51.0), (9.0, 51.0)];
        assert!((area(&clip_ring(&half, &BOX)) / all - 0.5).abs() < 1e-6);
        assert!(clip_ring(&[(1.0, 1.0), (2.0, 1.0), (2.0, 2.0)], &BOX).is_empty());
        assert!(clip_ring(&[], &BOX).is_empty());
    }

    #[test]
    fn a_simple_line_stays_close() {
        let mut r = Dice(8);
        for _ in 0..200 {
            let mut p = (77.2, 28.6);
            let l: Vec<Point> = (0..150)
                .map(|_| {
                    p = (p.0 + r.between(-0.0001, 0.0003), p.1 + r.between(-0.0002, 0.0002));
                    p
                })
                .collect();
            let s = simplify(&l, 10.0);
            assert!(s.len() < l.len() && s[0] == l[0] && s.last() == l.last());
            for p in &l {
                let d = s.windows(2).map(|w| beside(*p, w[0], w[1])).fold(f64::MAX, f64::min);
                assert!(d < 10.01, "{d}");
            }
        }
        assert_eq!(simplify(&[(1.0, 1.0)], 5.0), [(1.0, 1.0)]);
    }

    #[test]
    fn dates_there_and_back() {
        assert_eq!(days(1970, 1, 1), 0);
        assert_eq!(days(2026, 12, 24), 20_811);
        for d in (-800_000..800_000).step_by(37) {
            let (y, m, a) = date(d);
            assert_eq!(days(y, m, a), d);
        }
    }
}
