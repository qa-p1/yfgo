//! Small made up worlds, where the right answer is known.
use super::town::{Folder, Town};
use crate::route::cost::{Profile, VehicleKind};
use crate::route::find::{self, Ask};
use crate::route::*;
use crate::{go, metres, Bounds, By, Error, Point, Stop};
use std::sync::Arc;

const ROAD: &[(&str, &str)] = &[("highway", "residential")];

struct Dice(u64);
impl Dice {
    fn roll(&mut self, n: u64) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) % n
    }
}

/// A net of streets, `n` by `n` crossings, with some one way streets, some missing, and some forbidden turns.
fn grid(seed: u64, n: usize, corner: Point, step: f64) -> (Town, Vec<Point>) {
    let mut d = Dice(seed);
    let mut t = Town::default();
    let mut p = vec![];
    for y in 0..n {
        for x in 0..n {
            let shake = |r: u64| (r as f64 / 100.0 - 0.5) * step * 0.4;
            let q = (
                corner.0 + x as f64 * step + shake(d.roll(100)),
                corner.1 + y as f64 * step + shake(d.roll(100)),
            );
            let at = (crate::lon((q.0 * 1e6).round() / 1e6), (q.1 * 1e6).round() / 1e6);
            t.node(
                at,
                100.0 + d.roll(40) as f64,
                if d.roll(9) == 0 {
                    &[("highway", "traffic_signals")]
                } else {
                    &[]
                },
            );
            p.push(at);
        }
    }
    let kinds = [
        "residential",
        "tertiary",
        "secondary",
        "primary",
        "service",
        "unclassified",
    ];
    for y in 0..n {
        for x in 0..n {
            for (i, j) in [(1, 0), (0, 1)] {
                if x + i >= n || y + j >= n || d.roll(12) == 0 {
                    continue;
                }
                let (a, b) = (p[y * n + x], p[(y + j) * n + x + i]);
                let mut words = vec![("highway", kinds[d.roll(6) as usize])];
                match d.roll(6) {
                    0 => words.push(("oneway", "yes")),
                    1 => words.push(("oneway", "-1")),
                    _ => {}
                }
                let mid = (
                    crate::lon(a.0 + crate::lon(b.0 - a.0) / 2.0),
                    (a.1 + b.1) / 2.0 + step * 0.05,
                );
                let line = if d.roll(2) == 0 { vec![a, mid, b] } else { vec![a, b] };
                t.street(&line, &words);
            }
        }
    }
    for _ in 0..n * n / 6 {
        let (x, y) = (1 + d.roll(n as u64 - 2) as usize, 1 + d.roll(n as u64 - 2) as usize);
        let c = y * n + x;
        t.no_turn(p[c], p[c - 1], p[c + n]);
        t.no_turn(p[c], p[c + 1], p[c - n]);
    }
    (t, p)
}

fn best(r: &mut Roads, stops: &[Point], by: By, wish: Wish) -> crate::Result<Found> {
    let mut t = Trip::new(stops, by, wish);
    t.extra.most = 1;
    r.ways(&t, &Stop::new()).map(|mut l| l.remove(0))
}

/// What the cheapest way costs, found by looking at every street from the start on.
fn oracle(r: &mut Roads, a: Point, b: Point, by: By, wish: Wish) -> Option<f32> {
    let mut p = Profile::new(by, wish);
    let (s, t) = (r.snaps(&mut p, a).ok()?, r.snaps(&mut p, b).ok()?);
    let mut cheapest = f32::INFINITY;
    let stop = Stop::new();
    for x in &s {
        for y in t.iter().filter(|y| y.street == x.street) {
            let w = x.street * 2 + (x.part > y.part) as u32;
            let foot = if by == By::Walk { 1.3 } else { 1.5 };
            cheapest = cheapest.min(p.cost(&r.net, w) * (x.part - y.part).abs() + (x.off + y.off) * foot);
        }
    }
    let ask = Ask {
        stop: &stop,
        heading: None,
    };
    let mut done = vec![];
    find::spread(
        &mut r.net,
        &mut p,
        &mut r.room,
        &s,
        f32::MAX,
        false,
        &ask,
        &mut |_, w, c| {
            done.push((w, c));
            true
        },
    )
    .unwrap();
    // The last street is entered from each one that comes to its start.
    for y in &t {
        for back in [0, 1] {
            let w = y.street * 2 + back;
            let own = p.cost(&r.net, w);
            if !own.is_finite() {
                continue;
            }
            let part = if back == 0 { y.part } else { 1.0 - y.part };
            let foot = if by == By::Walk { 1.3 } else { 1.5 };
            for &(v, c) in done.iter().filter(|(v, _)| r.net.end(*v) == r.net.start(w)) {
                let turn = p.turn(&r.net, v, w);
                cheapest = cheapest.min(c + turn + own * part + y.off * foot);
            }
        }
    }
    cheapest.is_finite().then_some(cheapest)
}

#[test]
fn the_search_from_both_ends_finds_what_looking_everywhere_finds() {
    let dir = Folder::new("oracle");
    let mut compared = 0;
    for seed in 1..=12u64 {
        let (t, p) = grid(seed, 14, (77.05, 28.05), 0.002);
        t.write(&dir.0);
        let mut r = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
        let mut d = Dice(seed * 77);
        for by in [By::Car, By::Bike, By::Walk] {
            for wish in [Wish::Fast, Wish::Short, Wish::Quiet] {
                let mut near = || {
                    let q = p[d.roll(196) as usize];
                    go(q, d.roll(360) as f64, d.roll(120) as f64)
                };
                let (a, b) = (near(), near());
                let want = oracle(&mut r, a, b, by, wish);
                let got = best(&mut r, &[a, b], by, wish);
                match want {
                    Some(c) => {
                        let f = got.unwrap();
                        assert!(
                            (f.cost - c as f64).abs() < 0.05 + c as f64 * 1e-4,
                            "{seed} {by:?} {wish:?} {} {c}",
                            f.cost
                        );
                        compared += 1;
                    }
                    None => assert!(matches!(got, Err(Error::Nothing(_)) | Ok(_))),
                }
            }
        }
    }
    assert!(compared > 95, "{compared}");
}

/// A straight street of so many pieces to the east.
fn row(t: &mut Town, from: Point, pieces: usize, step: f64, words: &[(&str, &str)]) -> Vec<Point> {
    let p: Vec<Point> = (0..=pieces)
        .map(|i| (crate::lon(((from.0 + i as f64 * step) * 1e6).round() / 1e6), from.1))
        .collect();
    p.windows(2).for_each(|w| t.street(&[w[0], w[1]], words));
    p
}

fn open(t: &Town, dir: &Folder) -> Roads {
    t.write(&dir.0);
    Roads::open(std::slice::from_ref(&dir.0)).unwrap()
}

#[test]
fn over_the_edge_of_two_files_two_folders_and_the_line_of_180_degrees() {
    let dir = Folder::new("edge");
    let mut t = Town::default();
    let l = row(&mut t, (79.94, 27.0), 12, 0.01, ROAD);
    let f = best(&mut open(&t, &dir), &[l[0], l[12]], By::Car, Wish::Fast).unwrap();
    assert!((f.metres - metres(l[0], l[12])).abs() < 30.0);
    // Each half in a folder of its own.
    let (a, b) = (Folder::new("west"), Folder::new("east"));
    std::fs::rename(dir.0.join("E75_N25.rd5"), a.0.join("E75_N25.rd5")).unwrap();
    std::fs::rename(dir.0.join("E80_N25.rd5"), b.0.join("E80_N25.rd5")).unwrap();
    let mut r = Roads::open(&[a.0.clone(), b.0.clone()]).unwrap();
    assert!(best(&mut r, &[l[0], l[12]], By::Walk, Wish::Fast).is_ok());
    let mut half = Roads::open(std::slice::from_ref(&a.0)).unwrap();
    assert!(best(&mut half, &[l[0], l[12]], By::Walk, Wish::Fast).is_err());

    let dir = Folder::new("fiji");
    let mut t = Town::default();
    let l = row(&mut t, (179.97, -17.0), 12, 0.005, ROAD);
    assert!(l[0].0 > 0.0 && l[12].0 < 0.0);
    for (x, y) in [(0, 12), (12, 0), (5, 7)] {
        let f = best(&mut open(&t, &dir), &[l[x], l[y]], By::Bike, Wish::Fast).unwrap();
        assert!((f.metres - metres(l[x], l[y])).abs() < 30.0, "{}", f.metres);
        assert!((along(&f.line).last().unwrap() - f.metres).abs() < 30.0);
    }
}

#[test]
fn a_way_starts_and_ends_in_the_middle_of_a_street_on_both_sides() {
    let dir = Folder::new("middle");
    let mut t = Town::default();
    let l = row(&mut t, (77.0, 28.0), 3, 0.01, ROAD);
    let mut r = open(&t, &dir);
    let (a, b) = ((77.004, 28.000_2), (77.024, 27.999_8));
    let f = best(&mut r, &[a, b], By::Car, Wish::Fast).unwrap();
    assert!(
        (f.metres - metres((77.004, 28.0), (77.024, 28.0))).abs() < 5.0,
        "{}",
        f.metres
    );
    // On one street alone, in both directions, and the side of the street at the end.
    for (x, y, side) in [
        ((77.002, 28.0), (77.006, 28.000_2), -1),
        ((77.006, 28.0), (77.002, 28.000_2), 1),
    ] {
        let f = best(&mut r, &[x, y], By::Walk, Wish::Fast).unwrap();
        assert!((f.metres - metres(x, (y.0, 28.0))).abs() < 3.0, "{}", f.metres);
        assert_eq!(f.steps.last().unwrap().side, side);
    }
    // The same place twice is a way of nothing, and no crash.
    let f = best(&mut r, &[l[1], l[1]], By::Walk, Wish::Fast).unwrap();
    assert!(f.metres < 1.0 && f.line.len() > 1);
}

#[test]
fn a_one_way_street_that_only_lets_you_leave() {
    // A ring that goes around in one direction. The target lies 200 m behind on the same street.
    let dir = Folder::new("ring");
    let mut t = Town::default();
    let c = [(77.0, 28.0), (77.01, 28.0), (77.01, 28.01), (77.0, 28.01)];
    for i in 0..4 {
        t.street(
            &[c[i], c[(i + 1) % 4]],
            &[("highway", "residential"), ("oneway", "yes")],
        );
    }
    let mut r = open(&t, &dir);
    let (a, b) = ((77.006, 28.0), (77.004, 28.0));
    let car = best(&mut r, &[a, b], By::Car, Wish::Fast).unwrap();
    assert!((3_900.0..4_300.0).contains(&car.metres), "{}", car.metres);
    let walk = best(&mut r, &[a, b], By::Walk, Wish::Fast).unwrap();
    assert!(walk.metres < 250.0);
}

/// Two ways from left to right: a short one with something on it, and a long one around.
fn two(words: &[(&'static str, &'static str)], node: &[(&'static str, &'static str)]) -> (Town, [Point; 2], Point) {
    let mut t = Town::default();
    let (a, b) = ((77.0, 28.0), (77.02, 28.0));
    let m = (77.01, 28.0);
    t.node(m, 200.0, node);
    t.street(&[(76.995, 28.0), a], ROAD);
    t.street(&[b, (77.025, 28.0)], ROAD);
    t.street(&[a, m], words);
    t.street(&[m, b], words);
    t.street(&[a, (77.0, 28.01), (77.02, 28.01), b], ROAD);
    (t, [(76.996, 28.0), (77.024, 28.0)], m)
}

#[test]
fn what_is_avoided_is_not_on_the_way() {
    let no = Avoid::default();
    let all: [(&[(&str, &str)], Avoid); 6] = [
        (&[("highway", "primary"), ("toll", "yes")], Avoid { tolls: true, ..no }),
        (
            &[("highway", "motorway"), ("oneway", "no")],
            Avoid { motorways: true, ..no },
        ),
        (
            &[("route", "ferry"), ("motor_vehicle", "yes")],
            Avoid { ferries: true, ..no },
        ),
        (
            &[("highway", "primary"), ("tunnel", "yes")],
            Avoid { tunnels: true, ..no },
        ),
        (
            &[("highway", "residential"), ("surface", "gravel")],
            Avoid { unpaved: true, ..no },
        ),
        (
            &[("highway", "residential"), ("surface", "asphalt")],
            Avoid { u_turns: true, ..no },
        ),
    ];
    for (i, (words, avoid)) in all.iter().enumerate() {
        let dir = Folder::new(&format!("avoid{i}"));
        let (t, ends, _) = two(words, &[]);
        let mut r = open(&t, &dir);
        let mut trip = Trip::new(&ends, By::Car, Wish::Fast);
        trip.extra.most = 1;
        let free = r.ways(&trip, &Stop::new()).unwrap().remove(0);
        trip.avoid = *avoid;
        let kept = r.ways(&trip, &Stop::new()).unwrap().remove(0);
        let short = 3_000.0;
        if i != 2 {
            assert!(free.metres < short, "{words:?} {}", free.metres);
        }
        if i == 5 {
            assert!(kept.metres < short);
        } else {
            assert!(kept.metres > short, "{words:?} {}", kept.metres);
            assert!(!kept.has.toll && !kept.has.motorway && !kept.has.ferry && !kept.has.tunnel);
            assert_eq!(kept.has.unpaved_metres, 0.0);
        }
    }
}

struct Posts(Vec<Sign>);
impl Signs for Posts {
    fn along(&self, line: &[Point]) -> Vec<Sign> {
        let near = |s: &&Sign| crate::nearest_on(line, s.at).is_some_and(|n| n.0 < 12.0);
        self.0.iter().filter(near).copied().collect()
    }
}

#[test]
fn a_truck_of_four_metres_does_not_go_under_a_bridge_of_3_80() {
    let dir = Folder::new("truck");
    let (t, ends, m) = two(&[("highway", "primary")], &[]);
    let mut r = open(&t, &dir);
    let sign = |kind| Some(Arc::new(Posts(vec![Sign { at: m, kind }])) as Arc<dyn Signs>);
    r.know(None, sign(SignKind::MaxHeight(3.8)));
    let mut trip = Trip::new(&ends, By::Car, Wish::Fast);
    trip.extra.most = 1;
    let mut go = |r: &mut Roads, v: Vehicle| {
        trip.vehicle = Some(v);
        r.ways(&trip, &Stop::new()).unwrap().remove(0).metres
    };
    let truck = |height: f32| Vehicle {
        kind: VehicleKind::Truck,
        height,
        weight: 12.0,
        width: 2.5,
        length: 9.0,
        ..Default::default()
    };
    assert!(go(&mut r, truck(4.0)) > 3_000.0);
    assert!(go(&mut r, truck(3.5)) < 3_000.0);
    assert!(
        go(&mut r, truck(0.0)) < 3_000.0,
        "a height that nobody told forbids nothing"
    );
    for (kind, big) in [
        (SignKind::MaxWeight(7.5), true),
        (SignKind::MaxWidth(2.3), true),
        (SignKind::MaxLength(12.0), false),
        (SignKind::School, false),
    ] {
        r.know(None, sign(kind));
        assert_eq!(go(&mut r, truck(3.0)) > 3_000.0, big, "{kind:?}");
    }
    // A street that is closed for trucks by its own tags.
    let dir = Folder::new("hgv");
    let (t, _, _) = two(&[("highway", "primary"), ("hgv", "no")], &[]);
    let mut r = open(&t, &dir);
    assert!(go(&mut r, truck(3.0)) > 3_000.0);
    assert!(go(&mut r, Vehicle::default()) < 3_000.0);
}

#[test]
fn a_slow_vehicle_takes_longer_and_a_rickshaw_keeps_off_motorways() {
    let dir = Folder::new("rickshaw");
    let (t, ends, _) = two(&[("highway", "motorway"), ("oneway", "no")], &[]);
    let mut r = open(&t, &dir);
    let mut trip = Trip::new(&ends, By::Car, Wish::Fast);
    trip.extra.most = 1;
    let car = r.ways(&trip, &Stop::new()).unwrap().remove(0);
    trip.vehicle = Some(Vehicle {
        top: 30.0,
        ..Default::default()
    });
    let slow = r.ways(&trip, &Stop::new()).unwrap().remove(0);
    assert!(slow.seconds > car.seconds * 1.4);
    trip.vehicle = Some(Vehicle {
        kind: VehicleKind::Rickshaw,
        ..Default::default()
    });
    assert!(!r.ways(&trip, &Stop::new()).unwrap().remove(0).has.motorway);
}

#[test]
fn posts_gates_and_stairs() {
    // Something at the crossing in the middle of the short way: who has to go around?
    let far = |words: &[(&'static str, &'static str)], node: &[(&'static str, &'static str)], by: By, wish: Wish| {
        let dir = Folder::new(&format!("posts{by:?}{wish:?}"));
        let (t, ends, _) = two(words, node);
        best(&mut open(&t, &dir), &ends, by, wish).unwrap().metres > 3_000.0
    };
    let post: &[(&str, &str)] = &[("barrier", "bollard")];
    assert!(far(ROAD, post, By::Car, Wish::Fast));
    assert!(!far(ROAD, post, By::Bike, Wish::Fast) && !far(ROAD, post, By::Walk, Wish::Fast));
    assert!(!far(ROAD, &[("barrier", "gate")], By::Walk, Wish::Fast));
    let stairs: &[(&str, &str)] = &[("highway", "steps")];
    assert!(!far(stairs, &[], By::Walk, Wish::Fast));
    assert!(far(stairs, &[], By::Walk, Wish::NoSteps));
    assert!(far(stairs, &[], By::Wheels, Wish::Fast));
    assert!(far(stairs, &[], By::Bike, Wish::Fast));
    assert!(far(
        &[("highway", "footway")],
        &[("kerb", "raised")],
        By::Wheels,
        Wish::Fast
    ));
}

#[test]
fn a_forbidden_turn_is_not_taken() {
    let dir = Folder::new("turn");
    let mut t = Town::default();
    let (a, m, b) = ((77.0, 28.0), (77.005, 28.0), (77.005, 28.005));
    t.street(&[a, m], ROAD);
    t.street(&[m, b], ROAD);
    t.street(&[m, (77.01, 28.0)], ROAD);
    t.street(&[(77.01, 28.0), (77.01, 28.005), b], ROAD);
    t.no_turn(m, a, b);
    let mut r = open(&t, &dir);
    let ends = [(77.001, 28.0), (77.005, 28.004)];
    assert!(best(&mut r, &ends, By::Car, Wish::Fast).unwrap().metres > 1_500.0);
    assert!(best(&mut r, &ends, By::Walk, Wish::Fast).unwrap().metres < 1_000.0);
}

#[test]
fn turns_are_told_as_somebody_would_say_them() {
    let dir = Folder::new("told");
    let mut t = Town::default();
    // East, then left into another street, then through a roundabout by its second exit, then steps.
    let p = [(77.0, 28.0), (77.005, 28.0), (77.005, 28.005)];
    t.street(&[p[0], p[1]], ROAD);
    t.street(&[p[1], (77.01, 28.0)], ROAD);
    t.street(&[p[1], p[2]], ROAD);
    let r = 0.0003;
    let c = (77.005, 28.005 + r);
    let q = |a: f64| {
        let a = a.to_radians();
        let k = 28f64.to_radians().cos();
        (
            ((c.0 + a.sin() * r / k) * 1e6).round() / 1e6,
            ((c.1 + a.cos() * r) * 1e6).round() / 1e6,
        )
    };
    // Driving on the left, so around it goes with the clock: from the south over west and north to the east.
    let ring = [p[2], q(270.0), q(0.0), q(90.0)];
    for i in 0..4 {
        let (a, b) = (ring[i], ring[(i + 1) % 4]);
        let mid = q([225.0, 315.0, 45.0, 135.0][i]);
        t.street(&[a, mid, b], &[("highway", "residential"), ("junction", "roundabout")]);
    }
    t.street(&[ring[1], (77.0, ring[1].1)], ROAD);
    let north = (77.005, 28.01);
    t.street(&[ring[2], north], ROAD);
    t.street(&[ring[3], (77.01, ring[3].1)], ROAD);
    t.street(&[north, (77.005, 28.0105)], &[("highway", "steps")]);
    t.street(&[(77.005, 28.0105), (77.005, 28.012)], &[("highway", "footway")]);
    let mut r = open(&t, &dir);
    let f = best(&mut r, &[(77.001, 28.0), (77.005, 28.0095)], By::Car, Wish::Fast).unwrap();
    let acts: Vec<Act> = f.steps.iter().map(|s| s.act).collect();
    assert_eq!(acts, [Act::Start, Act::Left, Act::Roundabout, Act::Arrive]);
    assert_eq!(f.steps[2].exit, 2);
    assert!(f.steps[2].angle.abs() < 40.0);
    let w = best(&mut r, &[(77.0052, 28.0), (77.005, 28.0119)], By::Walk, Wish::Fast).unwrap();
    assert!(
        w.steps.iter().any(|s| matches!(s.act, Act::StairsUp | Act::StairsDown)),
        "{:?}",
        w.steps
    );
    assert!(w.has.steps);
}

struct Book;
impl Names for Book {
    fn street(&self, a: Point, b: Point) -> Option<StreetFacts> {
        let east = (a.1 - b.1).abs() < 1e-6;
        Some(StreetFacts {
            name: if east { "Long Row" } else { "Hill Lane" }.into(),
            number: if east { "NH 9" } else { "" }.into(),
            lanes: if east { "left|through|through" } else { "" }.into(),
            toward: String::new(),
        })
    }
}

#[test]
fn names_and_lanes_come_from_the_map() {
    let dir = Folder::new("names");
    let mut t = Town::default();
    let m = (77.005, 28.0);
    t.street(&[(77.0, 28.0), m], ROAD);
    t.street(&[m, (77.01, 28.0)], ROAD);
    t.street(&[m, (77.005, 28.005)], ROAD);
    let mut r = open(&t, &dir);
    r.know(Some(Arc::new(Book)), None);
    let f = best(&mut r, &[(77.001, 28.0), (77.005, 28.004)], By::Car, Wish::Fast).unwrap();
    assert_eq!(
        (f.steps[0].name.as_str(), f.steps[0].number.as_str()),
        ("Long Row", "NH 9")
    );
    assert_eq!((f.steps[1].act, f.steps[1].name.as_str()), (Act::Left, "Hill Lane"));
    assert_eq!(
        f.steps[1].lanes.iter().map(|l| l.good).collect::<Vec<_>>(),
        [true, false, false]
    );
}

#[test]
fn shade_light_and_new_streets_decide() {
    let dir = Folder::new("shade");
    let mut t = Town::default();
    let (a, b) = ((77.0, 28.0), (77.01, 28.0));
    t.street(&[(76.998, 28.0), a], ROAD);
    t.street(&[b, (77.012, 28.0)], ROAD);
    t.street(&[a, b], &[("highway", "residential"), ("lit", "no")]);
    t.street(
        &[a, (77.0, 28.001), (77.01, 28.001), b],
        &[("highway", "residential"), ("lit", "yes")],
    );
    let mut r = open(&t, &dir);
    let mut trip = Trip::new(&[(76.999, 28.0), (77.011, 28.0)], By::Walk, Wish::Shade);
    let north = |l: &[Point]| l.iter().any(|p| p.1 > 28.000_5);
    trip.extra.shade = Some(Arc::new(move |l: &[Point], _| if north(l) { 0.9 } else { 0.1 }));
    let l = r.ways(&trip, &Stop::new()).unwrap();
    assert!(north(&l[0].line) && l[0].shade.unwrap() > 0.6);
    assert!(matches!(l[0].why, Why::MoreShade(p) if p > 10.0), "{:?}", l[0].why);
    trip.wish = Wish::Lit;
    trip.extra.shade = None;
    let l = r.ways(&trip, &Stop::new()).unwrap();
    assert!(north(&l[0].line) && matches!(l[0].why, Why::MoreLight(_)));
    trip.wish = Wish::NewStreets;
    trip.extra.visited = vec![vec![(76.998, 28.0), (77.012, 28.0)]];
    let l = r.ways(&trip, &Stop::new()).unwrap();
    assert!(
        north(&l[0].line) && matches!(l[0].why, Why::New(p) if p > 50.0),
        "{:?}",
        l[0].why
    );
    trip.wish = Wish::Fast;
    assert!(!north(&r.ways(&trip, &Stop::new()).unwrap()[0].line));
}

#[test]
fn a_steep_street_takes_longer_and_can_be_avoided() {
    let dir = Folder::new("steep");
    let mut t = Town::default();
    let (a, m, b) = ((77.0, 28.0), (77.005, 28.0), (77.01, 28.0));
    t.node(a, 200.0, &[]);
    t.node(m, 260.0, &[]);
    t.node(b, 200.0, &[]);
    for (x, h) in [
        ((76.998, 28.0), 200.0),
        ((77.012, 28.0), 200.0),
        ((77.005, 28.0035), 200.0),
    ] {
        t.node(x, h, &[]);
    }
    t.street(&[(76.998, 28.0), a], ROAD);
    t.street(&[b, (77.012, 28.0)], ROAD);
    t.street(&[a, m], ROAD);
    t.street(&[m, b], ROAD);
    t.street(&[a, (77.0, 28.0035), (77.005, 28.0035)], ROAD);
    t.street(&[(77.005, 28.0035), (77.01, 28.0035), b], ROAD);
    let mut r = open(&t, &dir);
    let ends = [(76.999, 28.0), (77.011, 28.0)];
    let up = |f: &Found| f.climb > 50.0;
    assert!(up(&best(&mut r, &ends, By::Car, Wish::Fast).unwrap()));
    let bike = best(&mut r, &ends, By::Bike, Wish::Fast).unwrap();
    assert!(!up(&bike), "60 m up cost a rider more than 780 m around");
    assert!(!up(&best(&mut r, &ends, By::Wheels, Wish::Fast).unwrap()));
    let mut trip = Trip::new(&ends, By::Car, Wish::Fast);
    trip.avoid.steep = true;
    trip.extra.most = 1;
    assert!(!up(&r.ways(&trip, &Stop::new()).unwrap()[0]));
    // How hard it is: 12 percent up.
    let over = best(&mut r, &[(76.999, 28.0), m], By::Bike, Wish::Short).unwrap();
    let h = hardness(&over);
    assert!((over.climb - 60.0).abs() < 5.0, "{}", over.climb);
    assert!(h.iter().any(|x| x.climb >= Hard::Hard && x.slope > 9.0), "{h:?}");
}

struct Drawn(Vec<MapStreet>);
impl MapStreets for Drawn {
    fn streets(&self, b: Bounds) -> Vec<MapStreet> {
        let hit = |s: &&MapStreet| {
            let l = Bounds::of(&s.line).unwrap();
            l.west <= b.east && l.east >= b.west && l.south <= b.north && l.north >= b.south
        };
        self.0.iter().filter(hit).cloned().collect()
    }
}

#[test]
fn without_a_route_file_the_streets_of_the_map_are_used() {
    // Real streets of Delhi, as the prototype cut them out of the map.
    let text = std::fs::read_to_string(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../prototype/source/data/roads.json"
    ));
    let v: serde_json::Value = serde_json::from_str(&text.unwrap()).unwrap();
    let o = (v["origin"][0].as_f64().unwrap(), v["origin"][1].as_f64().unwrap());
    let mut l = vec![];
    for r in v["roads"].as_array().unwrap() {
        let kind = v["kinds"][r[2].as_u64().unwrap() as usize].as_str().unwrap();
        let (mut x, mut y) = (0, 0);
        let flat: Vec<i64> = r[5].as_array().unwrap().iter().map(|n| n.as_i64().unwrap()).collect();
        let line = flat
            .chunks(2)
            .map(|c| {
                x += c[0];
                y += c[1];
                (o.0 + x as f64 / 1e5, o.1 + y as f64 / 1e5)
            })
            .collect();
        l.push(MapStreet {
            line,
            kind: match kind {
                "sidewalk" | "crossing" => "footway",
                "alley" => "service",
                k => k,
            }
            .into(),
            one_way: (r[4].as_i64().unwrap() & 1) as i8,
            ..Default::default()
        });
    }
    let empty = Folder::new("map");
    let mut r = Roads::open(std::slice::from_ref(&empty.0)).unwrap();
    r.use_map(Arc::new(Drawn(l)));
    let mut real = super::delhi::roads();
    for by in [By::Car, By::Bike, By::Walk] {
        let a = best(&mut r, &[super::delhi::HERE, super::delhi::TOMB], by, Wish::Fast).unwrap();
        let b = best(&mut real, &[super::delhi::HERE, super::delhi::TOMB], by, Wish::Fast).unwrap();
        assert!(
            (a.metres / b.metres - 1.0).abs() < 0.15,
            "{by:?} {} {}",
            a.metres,
            b.metres
        );
        assert!(a.heights.is_empty() && a.climb == 0.0);
    }
}

#[test]
fn a_region_is_cut_out_and_gives_the_same_ways() {
    let dir = Folder::new("pack");
    // Two files, one after the other as in the world file, with other bytes before them.
    let (t, _) = grid(3, 30, (79.98, 28.5), 0.002);
    t.write(&dir.0);
    let mut world = vec![7u8; 1000];
    let mut parts = vec![];
    for (name, path) in [
        ("E75_N25.rd5", dir.0.join("E75_N25.rd5")),
        ("E80_N25.rd5", dir.0.join("E80_N25.rd5")),
        ("E0_N0.rd5", dir.0.join("E80_N25.rd5")),
    ] {
        let b = std::fs::read(path).unwrap();
        parts.push(Part {
            name: name.into(),
            from: world.len() as u64,
            size: b.len() as u64,
        });
        world.extend(b);
    }
    let to = dir.0.join("region").join("routes.rd5s");
    std::fs::create_dir_all(to.parent().unwrap()).unwrap();
    let ring = vec![(79.97, 28.49), (80.05, 28.49), (80.05, 28.57), (79.97, 28.57)];
    let mut last = (0, 0);
    let size = pack_routes(
        &mut world.as_slice(),
        &parts,
        &[ring],
        &to,
        &Stop::new(),
        &mut |a, b| last = (a, b),
    )
    .unwrap();
    assert_eq!(size, std::fs::metadata(&to).unwrap().len());
    assert!(last.0 > 0 && last.0 == last.1);
    assert_eq!(
        std::fs::read_dir(to.parent().unwrap()).unwrap().count(),
        1,
        "nothing is left beside the file"
    );
    let mut packed = Roads::open(std::slice::from_ref(&to)).unwrap();
    let mut whole = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
    for (a, b) in [((79.985, 28.505), (80.03, 28.55)), ((80.03, 28.505), (79.985, 28.55))] {
        for by in [By::Car, By::Walk] {
            let x = best(&mut packed, &[a, b], by, Wish::Fast).unwrap();
            let y = best(&mut whole, &[a, b], by, Wish::Fast).unwrap();
            assert_eq!((x.line, x.seconds), (y.line, y.seconds));
        }
    }
    // A broken copy says so and does not crash.
    let good = std::fs::read(&to).unwrap();
    for i in 0..60 {
        let mut b = good.clone();
        match i % 3 {
            0 => b.truncate(good.len() * i / 60),
            1 => b[i / 3] ^= 0x40,
            _ => {
                let n = good.len() / 61 * i;
                b[n..n + 40].fill(0xff);
            }
        }
        std::fs::write(&to, b).unwrap();
        if let Ok(mut r) = Roads::open(std::slice::from_ref(&to)) {
            let _ = best(&mut r, &[(79.985, 28.505), (80.03, 28.55)], By::Car, Wish::Fast);
        }
    }
}

#[test]
fn only_the_cells_of_a_shape_are_kept() {
    let dir = Folder::new("shape");
    let f = super::delhi::files().join("E75_N25.rd5");
    let b = std::fs::read(&f).unwrap();
    let parts = [Part {
        name: "E75_N25.rd5".into(),
        from: 0,
        size: b.len() as u64,
    }];
    let to = dir.0.join("routes.rd5s");
    let stop = Stop::new();
    let ring = |x: f64, y: f64| vec![(x, y), (x + 0.01, y), (x + 0.01, y + 0.01), (x, y + 0.01)];
    let cut = |r: Vec<Point>| pack_routes(&mut b.as_slice(), &parts, &[r], &to, &stop, &mut |_, _| {});
    let all = cut(ring(77.21, 28.61)).unwrap();
    assert!(all > 300_000, "{all}");
    // 12 km west of the streets only the edge is in the margin, 60 km away nothing.
    let some = cut(ring(77.07, 28.61)).unwrap();
    assert!(some < all, "{some} {all}");
    let none = cut(ring(76.5, 28.61)).unwrap();
    assert!(none < 100, "{none}");
    let mut r = Roads::open(std::slice::from_ref(&to)).unwrap();
    assert!(best(&mut r, &[super::delhi::HERE, super::delhi::TOMB], By::Walk, Wish::Fast).is_err());
    stop.stop();
    assert_eq!(cut(ring(77.21, 28.61)).unwrap_err(), Error::Stopped);
}

#[test]
fn how_far_a_charge_goes() {
    let dir = Folder::new("range");
    let mut t = Town::default();
    row(&mut t, (77.0, 28.0), 60, 0.05, &[("highway", "primary")]);
    let mut r = open(&t, &dir);
    let v = Vehicle {
        fuel: Fuel::Electric,
        per_100: 16.0,
        holds: 40.0,
        ..Default::default()
    };
    let s = Stop::new();
    let mild = Weather::default();
    let go = |r: &mut Roads, units, w, back| {
        let x = r.range((77.0, 28.0), &v, units, w, back, &s).unwrap();
        x.streets
            .iter()
            .flat_map(|s| s.line.iter().map(|p| metres((77.0, 28.0), *p)))
            .fold(0.0, f64::max)
    };
    let one = go(&mut r, 16.0, mild, false);
    assert!((75_000.0..150_000.0).contains(&one), "{one}");
    let back = go(&mut r, 16.0, mild, true);
    assert!((back / one - 0.5).abs() < 0.06, "{back} {one}");
    let cold = Weather {
        celsius: -10.0,
        wind: 0.0,
    };
    assert!(go(&mut r, 16.0, cold, false) < one * 0.9);
}

#[test]
fn six_hundred_kilometres_never_go_under_the_lowest_charge() {
    let dir = Folder::new("charge");
    let mut t = Town::default();
    // Hills of 300 m, and one long pass.
    let height = |i: usize| match i {
        30..=40 => 300.0 + (i - 30) as f64 * 100.0,
        41..=50 => 1300.0 - (i - 40) as f64 * 100.0,
        i => 200.0 + (i % 4) as f64 * 50.0,
    };
    for i in 0..=60 {
        t.node((77.0 + i as f64 * 0.1, 28.0), height(i), &[]);
    }
    let l = row(&mut t, (77.0, 28.0), 60, 0.1, &[("highway", "trunk")]);
    // A side street to each charger.
    let mut chargers = vec![];
    for i in (3..60).step_by(6) {
        let at = (l[i].0, 28.004);
        t.street(&[l[i], at], ROAD);
        chargers.push(Charger {
            at,
            kw: if i % 4 == 1 { 50.0 } else { 120.0 },
            plugs: vec!["ccs".into()],
            price: Some(18.0),
        });
    }
    let mut r = open(&t, &dir);
    let mut trip = Trip::new(&[l[0], l[60]], By::Car, Wish::Fast);
    trip.vehicle = Some(Vehicle {
        fuel: Fuel::Electric,
        per_100: 17.0,
        holds: 55.0,
        weight: 1.9,
        plugs: vec!["ccs".into(), "type2".into()],
        ..Default::default()
    });
    let s = Stop::new();
    let mut hours = vec![];
    for celsius in [20.0, -10.0] {
        for (start, lowest) in [(0.9, 0.1), (0.6, 0.2)] {
            let c = Charging {
                start,
                lowest,
                arrive: 0.25,
                weather: Weather { celsius, wind: 0.0 },
                ..Default::default()
            };
            let (f, p) = r.charged(&trip, &chargers, &c, &s).unwrap();
            assert!(f.metres > 580_000.0 && !p.stops.is_empty());
            // Drive it again, metre by metre.
            let car = charge::Car::of(trip.vehicle.as_ref().unwrap());
            let (used, along) = (charge::use_along(&f, &car, &c.weather), along(&f.line));
            let holds = car.usable(&c.weather);
            let (mut have, mut last, mut stops) = (start, 0.0, p.stops.iter().peekable());
            for i in 0..used.len() {
                have -= (used[i] - last) / holds;
                last = used[i];
                assert!(have >= lowest - 1e-6, "{have} at {} km", along[i] / 1e3);
                if let Some(s) = stops.next_if(|s| (s.metres - along[i]).abs() < 0.5) {
                    assert!((s.come - have).abs() < 0.02);
                    have = s.leave;
                }
            }
            assert!(stops.next().is_none() && have >= 0.25 - 1e-6 && (have - p.arrive).abs() < 0.02);
            hours.push(p.seconds / 3600.0);
        }
    }
    assert!(hours[2] > hours[0], "cold makes it longer: {hours:?}");
    // One charger alone is not enough, and it says so.
    assert!(r.charged(&trip, &chargers[..1], &Charging::default(), &s).is_err());
}

#[test]
fn what_a_trip_costs() {
    let dir = Folder::new("price");
    let (t, ends, _) = two(&[("highway", "primary"), ("toll", "yes")], &[]);
    let f = best(&mut open(&t, &dir), &ends, By::Car, Wish::Fast).unwrap();
    let v = Vehicle {
        per_100: 7.0,
        ..Default::default()
    };
    let c = price(&f, &v, &Prices::default());
    assert!(
        (0.1..0.3).contains(&c.fuel) && c.toll == Toll::Unknown && !c.whole,
        "{c:?}"
    );
    let known = Prices {
        fuel: Some(100.0),
        toll_km: Some(2.0),
        parking: Some(40.0),
    };
    let c = price(&f, &v, &known);
    assert!(
        c.whole && matches!(c.toll, Toll::Known(t) if (t - 3.9).abs() < 0.2),
        "{c:?}"
    );
    assert!((c.sum - (c.fuel * 100.0 + 40.0 + f.has.toll_metres * 0.002)).abs() < 1e-6);
    // A vehicle whose use nobody told has no price.
    assert!(price(&f, &Vehicle::default(), &known).fuel < 0.0);
}
