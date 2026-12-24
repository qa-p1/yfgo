use super::*;
use crate::route::tests::delhi::{one, roads, HERE, TOMB};
use crate::route::tests::town::{Folder, Town};
use crate::route::{along, seconds_along, Found};
use crate::{bearing, go};

pub struct Dice(pub u64);
impl Dice {
    pub fn roll(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) as f64 / (1u64 << 31) as f64
    }
    /// A number that is mostly small, with a spread of 1.
    pub fn shake(&mut self) -> f64 {
        (0..6).map(|_| self.roll()).sum::<f64>() * 1.41 - 4.24
    }
}

/// Drives along a way and writes down positions that shake by some metres.
pub fn drive(f: &Found, every: f64, noise: f64, seed: u64) -> (Vec<Fix>, Vec<Point>) {
    let (at, time) = (along(&f.line), seconds_along(f));
    let mut d = Dice(seed);
    let (mut fixes, mut truth) = (vec![], vec![]);
    let mut t = 0.0;
    let mut i = 1;
    let (mut e, mut n) = (0.0, 0.0);
    while t < time[time.len() - 1] {
        while i + 1 < time.len() && time[i] < t {
            i += 1;
        }
        let part = ((t - time[i - 1]) / (time[i] - time[i - 1]).max(1e-6)).clamp(0.0, 1.0);
        let (a, b) = (f.line[i - 1], f.line[i]);
        let p = (a.0 + (b.0 - a.0) * part, a.1 + (b.1 - a.1) * part);
        // The error of a sensor drifts: it is like the one before.
        e = e * 0.85 + d.shake() * noise * 0.53;
        n = n * 0.85 + d.shake() * noise * 0.53;
        let speed = (at[i] - at[i - 1]) / (time[i] - time[i - 1]).max(1e-6);
        fixes.push(Fix {
            at: go(go(p, 90.0, e), 0.0, n),
            when: 1_766_500_000.0 + t,
            off: noise as f32,
            speed: speed as f32,
            heading: ((bearing(a, b) + d.shake() * 8.0).rem_euclid(360.0)) as f32,
        });
        truth.push(p);
        t += every;
    }
    (fixes, truth)
}

/// The share of positions that lie on the right street: the street that was found passes the true place.
fn right(m: &Matched, truth: &[Point], skip: impl Fn(usize) -> bool) -> (usize, usize) {
    let mut good = 0;
    let mut all = 0;
    for (i, p) in truth.iter().enumerate().filter(|(i, _)| !skip(*i)) {
        all += 1;
        // A street beside the right one is at least some metres away.
        good += m.on[i].as_ref().is_some_and(|o| {
            let along = metres(o.at, *p);
            let side = (bearing(o.at, *p) - o.heading as f64).to_radians().sin().abs() * along;
            side < 4.0 && along < 45.0
        }) as usize;
    }
    (good, all)
}

#[test]
fn twenty_tracks_with_noise_are_on_the_right_street() {
    let mut r = roads();
    let ends = [
        (HERE, TOMB),
        (TOMB, HERE),
        (HERE, (77.2295, 28.6129)),
        ((77.241, 28.612), (77.205, 28.612)),
        ((77.215, 28.600), (77.237, 28.632)),
    ];
    let (mut good, mut all) = (0, 0);
    let mut n = 0;
    for (k, &(a, b)) in ends.iter().enumerate() {
        for (by, noise, every) in [
            (By::Car, 5.0, 1.0),
            (By::Car, 9.0, 2.0),
            (By::Bike, 5.0, 3.0),
            (By::Walk, 4.0, 5.0),
        ] {
            let f = one(&mut r, a, b, by, Wish::Fast);
            let (fixes, truth) = drive(&f, every, noise, k as u64 * 17 + noise as u64 + 1);
            let m = r.matched_as(&fixes, by);
            let (g, n_all) = right(&m, &truth, |_| false);
            println!(
                "{by:?} noise {noise}: {g} of {n_all}, {:.0} m for {:.0} m",
                m.metres, f.metres
            );
            assert!(
                (m.metres / f.metres - 1.0).abs() < 0.06,
                "{by:?} {k} {} {}",
                m.metres,
                f.metres
            );
            good += g;
            all += n_all;
            n += 1;
        }
    }
    assert_eq!(n, 20);
    assert!(good as f64 >= all as f64 * 0.98, "{good} of {all}");
}

#[test]
fn a_jump_of_200_metres_is_not_believed() {
    let mut r = roads();
    let f = one(&mut r, HERE, TOMB, By::Car, Wish::Fast);
    let (mut fixes, truth) = drive(&f, 1.0, 4.0, 3);
    let bad: Vec<usize> = (40..fixes.len()).step_by(90).collect();
    for &i in &bad {
        for k in 0..2 {
            if let Some(x) = fixes.get_mut(i + k) {
                x.at = go(x.at, 77.0 + i as f64, 200.0);
            }
        }
    }
    let m = r.matched_as(&fixes, By::Car);
    let hit = |i: usize| bad.iter().any(|&b| i == b || i == b + 1);
    let (g, all) = right(&m, &truth, hit);
    assert!(g as f64 >= all as f64 * 0.98, "{g} of {all}");
    assert!((m.metres / f.metres - 1.0).abs() < 0.04, "{} {}", m.metres, f.metres);
    assert!(bad
        .iter()
        .all(|&i| m.on[i].as_ref().is_none_or(|o| metres(o.at, truth[i]) < 90.0)));
}

#[test]
fn standing_at_lights_does_not_wander() {
    let mut r = roads();
    let f = one(&mut r, HERE, TOMB, By::Car, Wish::Fast);
    let (mut fixes, _) = drive(&f, 1.0, 4.0, 5);
    // Ninety seconds at one place, with positions that shake.
    let stand = fixes[200];
    let mut d = Dice(9);
    let wait: Vec<Fix> = (0..90)
        .map(|i| Fix {
            at: go(stand.at, d.roll() * 360.0, d.roll() * 9.0),
            when: stand.when + i as f64,
            speed: 0.2,
            heading: -1.0,
            ..stand
        })
        .collect();
    for x in &mut fixes[200..] {
        x.when += 90.0;
    }
    fixes.splice(200..200, wait);
    let m = r.matched_as(&fixes, By::Car);
    assert!((m.metres / f.metres - 1.0).abs() < 0.03, "{} {}", m.metres, f.metres);
    let ons: Vec<Point> = m.on[205..285].iter().flatten().map(|o| o.at).collect();
    assert!(ons.len() > 75 && ons.iter().all(|&p| metres(p, ons[0]) < 25.0));
}

const ROAD: &[(&str, &str)] = &[("highway", "primary")];

#[test]
fn a_tunnel_and_a_parallel_street() {
    let dir = Folder::new("match");
    let mut t = Town::default();
    // A road that goes 900 m through a tunnel, with a street above it that lies 12 m beside.
    let (a, b, c, e) = ((77.0, 28.0), (77.005, 28.0), (77.014, 28.0), (77.02, 28.0));
    t.street(&[a, b], ROAD);
    t.street(&[b, c], &[("highway", "primary"), ("tunnel", "yes")]);
    t.street(&[c, e], ROAD);
    let up = 28.000_11;
    t.street(&[(77.0, 28.002), (77.004, up)], ROAD);
    t.street(&[(77.004, up), (77.015, up)], ROAD);
    t.street(&[(77.015, up), (77.02, 28.002)], ROAD);
    t.write(&dir.0);
    let mut r = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
    let mut fixes = vec![];
    let mut d = Dice(4);
    let mut m = 0.0;
    let mut when = 1000.0;
    while m < 1_950.0 {
        let p = go(a, 90.0, m);
        // No position in the tunnel, 45 s long.
        if !(b.0..c.0).contains(&p.0) {
            fixes.push(Fix {
                at: go(p, 0.0, d.shake() * 4.0),
                when,
                off: 5.0,
                speed: 20.0,
                heading: 90.0,
            });
        }
        m += 20.0;
        when += 1.0;
    }
    let m = r.matched(&fixes);
    assert_eq!(m.lines.len(), 1);
    assert!((m.metres - 1_930.0).abs() < 60.0, "{}", m.metres);
    // The line goes through the tunnel and not over the street above.
    assert!(m.lines[0].iter().all(|p| p.1 < 28.000_05), "{:?}", m.lines[0]);
    assert!(m
        .on
        .iter()
        .flatten()
        .all(|o| o.from.1 == 28.0 && o.heading > 80.0 && o.heading < 100.0));
}

#[test]
fn nothing_and_nonsense_give_nothing() {
    let mut r = roads();
    assert!(r.matched(&[]).on.is_empty());
    let f = |x: f64, y: f64, when: f64| Fix {
        at: (x, y),
        when,
        off: 5.0,
        speed: -1.0,
        heading: -1.0,
    };
    let m = r.matched(&[
        f(2.0, 48.0, 0.0),
        f(f64::NAN, 1.0, 1.0),
        f(2.001, 48.0, f64::NAN),
        f(77.22, 28.63, 2.0),
    ]);
    assert_eq!(m.on.len(), 4);
    assert!(m.on[..3].iter().all(Option::is_none) && m.metres == 0.0);
}
