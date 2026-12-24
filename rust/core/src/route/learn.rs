//! How long the streets of a way really took, for "learns your roads".
use super::cost::Learnt;
use super::file::Spot;
use super::finish::Found;

/// Streets are short, and one red light is not a slow street. So many metres are looked at together.
const PART: f64 = 250.0;

/// `drive`: metres along the way that were done, and the moment, in their order.
pub fn learnt(f: &Found, drive: &[(f64, f64)]) -> Vec<Learnt> {
    let (Some(first), Some(last)) = (drive.first(), drive.last()) else {
        return vec![];
    };
    let along = super::along(&f.line);
    let should = super::seconds_along(f);
    let plan: Vec<(f64, f64)> = along.into_iter().zip(should).collect();
    let mut out = vec![];
    let mut metres = 0.0;
    // Streets that wait until enough metres are together.
    let mut wait: Vec<(super::finish::Track, f64, f64)> = vec![];
    let mut done = |wait: &mut Vec<(super::finish::Track, f64, f64)>| {
        let (Some(a), Some(b)) = (wait.first().map(|w| w.1), wait.last().map(|w| w.2)) else {
            return;
        };
        if a >= first.0 - 1.0 && b <= last.0 + 1.0 {
            let (took, thought) = (at(drive, b) - at(drive, a), at(&plan, b) - at(&plan, a));
            if thought > 3.0 && took > 1.0 {
                let factor = (took / thought).clamp(0.4, 4.0) as f32;
                out.extend(wait.iter().map(|w| Learnt {
                    from: point(w.0.a),
                    to: point(w.0.b),
                    factor,
                }));
            }
        }
        wait.clear();
    };
    for l in &f.legs {
        let end = metres + l.metres;
        let tracks = f.track.get(l.track.0 as usize..l.track.1 as usize).unwrap_or_default();
        for (i, t) in tracks.iter().enumerate() {
            let from = if i == 0 { l.parts.0 } else { 0.0 };
            let to = if i + 1 == tracks.len() { l.parts.1 } else { 1.0 };
            let long = t.long as f64 * (to - from).max(0.0) as f64;
            // Only streets that were gone from end to end.
            if from <= 0.01 && to >= 0.99 {
                wait.push((*t, metres, metres + long));
                if wait.last().map_or(0.0, |w| w.2) - wait[0].1 >= PART {
                    done(&mut wait);
                }
            } else {
                done(&mut wait);
            }
            metres += long;
        }
        done(&mut wait);
        metres = end;
    }
    out
}

fn point(p: (i32, i32)) -> crate::Point {
    Spot { x: p.0, y: p.1 }.point()
}

/// The value at so many metres, between the two around it.
fn at(l: &[(f64, f64)], metres: f64) -> f64 {
    let i = l.partition_point(|p| p.0 < metres).clamp(1, l.len().max(2) - 1);
    let (Some(a), Some(b)) = (l.get(i - 1), l.get(i)) else {
        return l.first().map_or(0.0, |p| p.1);
    };
    if b.0 <= a.0 {
        return b.1;
    }
    a.1 + (b.1 - a.1) * ((metres - a.0) / (b.0 - a.0)).clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::route::{Roads, Trip, Wish};
    use crate::{By, Stop};

    #[test]
    fn a_slow_half_is_learnt_and_used() {
        let f = std::path::PathBuf::from(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../test/region/delhi/routes.rd5s"
        ));
        let mut r = Roads::open(&[f]).unwrap();
        let mut t = Trip::new(&[(77.2167, 28.6315), (77.2295, 28.6129)], By::Car, Wish::Fast);
        t.extra.most = 1;
        let f = r.ways(&t, &Stop::new()).unwrap().remove(0);
        // The second half took twice as long.
        let plan: Vec<(f64, f64)> = super::super::along(&f.line)
            .into_iter()
            .zip(super::super::seconds_along(&f))
            .collect();
        let half = at(&plan, f.metres / 2.0);
        let drive: Vec<(f64, f64)> = (0..=200)
            .map(|i| f.metres * i as f64 / 200.0)
            .map(|m| (m, at(&plan, m)))
            .map(|(m, s)| (m, 1000.0 + s + (s - half).max(0.0)))
            .collect();
        let l = learnt(&f, &drive);
        assert!(l.len() > 10, "{}", l.len());
        assert!((l[2].factor - 1.0).abs() < 0.15, "{}", l[2].factor);
        assert!((l[l.len() - 3].factor - 2.0).abs() < 0.3, "{}", l[l.len() - 3].factor);
        // The same way again is told with the time it really takes, or another one is quicker now.
        t.extra.learnt = l;
        let again = r.ways(&t, &Stop::new()).unwrap().remove(0);
        assert!(again.seconds > f.seconds * 1.1, "{} and {}", again.seconds, f.seconds);
        assert!(learnt(&f, &[]).is_empty());
        assert!(learnt(&f, &drive[..2]).is_empty());
    }
}
