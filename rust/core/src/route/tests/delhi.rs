//! Real streets: twelve or so cells around central Delhi, cut out of BRouter's file of 24 December 2026.
use crate::route::file::{RouteFile, Spot};
use crate::route::*;
use crate::{metres, By, Error, Point, Stop};
use std::path::PathBuf;

pub const HERE: Point = (77.21795, 28.63165);
pub const TOMB: Point = (77.2506, 28.5933);

pub fn files() -> PathBuf {
    PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/files"))
}

pub fn roads() -> Roads {
    Roads::open(&[files()]).unwrap()
}

pub fn one(r: &mut Roads, a: Point, b: Point, by: By, wish: Wish) -> Found {
    let mut t = Trip::new(&[a, b], by, wish);
    t.extra.most = 1;
    r.ways(&t, &Stop::new()).unwrap().remove(0)
}

#[test]
fn a_file_has_the_name_of_its_corner() {
    assert_eq!(RouteFile::name(Spot::of(HERE)), "E75_N25.rd5");
    assert_eq!(RouteFile::name(Spot::new(-0.12, 51.5)), "W5_N50.rd5");
    assert_eq!(RouteFile::name(Spot::new(-70.6, -33.4)), "W75_S35.rd5");
}

#[test]
fn every_way_of_moving_gets_there() {
    let mut r = roads();
    for (by, wish, km, min) in [
        (By::Car, Wish::Fast, 6.0..9.0, 12.0..30.0),
        (By::Motorbike, Wish::Fast, 6.0..9.0, 10.0..30.0),
        (By::Bike, Wish::Fast, 5.5..9.0, 18.0..45.0),
        (By::RoadBike, Wish::Fast, 5.5..9.0, 14.0..40.0),
        (By::GravelBike, Wish::Fast, 5.5..10.0, 18.0..50.0),
        (By::MountainBike, Wish::Fast, 5.5..10.0, 18.0..55.0),
        (By::Walk, Wish::Fast, 5.0..7.0, 60.0..95.0),
        (By::Wheels, Wish::Fast, 5.0..8.0, 60.0..130.0),
        (By::Bike, Wish::Quiet, 5.5..10.0, 18.0..50.0),
    ] {
        let f = one(&mut r, HERE, TOMB, by, wish);
        assert!(km.contains(&(f.metres / 1000.0)), "{by:?} {wish:?} {} m", f.metres);
        assert!(min.contains(&(f.seconds / 60.0)), "{by:?} {wish:?} {} s", f.seconds);
        assert!(f.climb < 100.0, "Delhi is flat, and this says {} m", f.climb);
        let (a, b) = (f.line[0], f.line[f.line.len() - 1]);
        assert!(metres(a, HERE) < 200.0 && metres(b, TOMB) < 300.0);
        assert_eq!(
            (f.steps[0].act, f.steps[f.steps.len() - 1].act),
            (Act::Start, Act::Arrive)
        );
    }
}

#[test]
fn the_line_has_no_holes_and_the_numbers_fit_it() {
    let mut r = roads();
    for by in [By::Car, By::Walk, By::Bike] {
        let f = one(&mut r, HERE, TOMB, by, Wish::Fast);
        let long = f.line.windows(2).map(|w| metres(w[0], w[1])).fold(0.0, f64::max);
        assert!(long < 600.0, "a jump of {long} m");
        let sum = along(&f.line).last().copied().unwrap();
        assert!((sum - f.metres).abs() < f.metres * 0.01, "{sum} {}", f.metres);
        assert_eq!(f.heights.len(), f.line.len());
        assert!(
            f.heights.iter().all(|h| (180.0..260.0).contains(h)),
            "Delhi is about 215 m high"
        );
        // The pieces cover the line from its start to its end.
        assert_eq!(
            (f.pieces[0].from, f.pieces[f.pieces.len() - 1].to as usize),
            (0, f.line.len() - 1)
        );
        assert!(f.pieces.windows(2).all(|w| w[0].to == w[1].from));
        let t = seconds_along(&f);
        assert!((t[t.len() - 1] - f.seconds).abs() < 1.0 && t.windows(2).all(|w| w[1] >= w[0]));
    }
}

#[test]
fn a_car_keeps_to_the_direction_of_a_street() {
    let mut r = roads();
    for to in [TOMB, (77.24, 28.61), (77.20, 28.60), (77.229, 28.6129)] {
        let f = one(&mut r, HERE, to, By::Car, Wish::Fast);
        let ways = finish::ways_of(&mut r.net, &f.track).unwrap();
        assert!(!ways.is_empty());
        for w in ways {
            let one = r.net.facts(w).one_way;
            assert!(one == 0 || (one == 1) == (w & 1 == 0), "against a one way street");
        }
    }
}

#[test]
fn a_quiet_way_is_quieter() {
    let mut r = roads();
    for by in [By::Bike, By::Walk] {
        let fast = one(&mut r, HERE, TOMB, by, Wish::Fast);
        let quiet = one(&mut r, HERE, TOMB, by, Wish::Quiet);
        assert!(quiet.loud() < fast.loud(), "{by:?} {} {}", quiet.loud(), fast.loud());
    }
}

#[test]
fn reach_grows_with_time_and_with_wheels() {
    let mut r = roads();
    let a = r.reach(HERE, By::Walk, 300.0).unwrap();
    let b = r.reach(HERE, By::Walk, 900.0).unwrap();
    let c = r.reach(HERE, By::Bike, 900.0).unwrap();
    assert!(a.streets.len() > 50 && b.metres > a.metres * 3.0 && c.metres > b.metres);
    assert!(b.streets.iter().all(|s| s.to.max(s.from) <= 900.5));
    // A reached street is really that far: the way there takes about as long.
    let s = b.streets.iter().filter(|s| s.to > 600.0).nth(40).unwrap();
    let end = s.line[s.line.len() - 1];
    let f = one(&mut r, HERE, end, By::Walk, Wish::Fast);
    assert!((f.seconds - s.to as f64).abs() < 120.0, "{} {}", f.seconds, s.to);
    let at = b.at(end).unwrap();
    assert!((at - s.to).abs() < 60.0, "{at} {}", s.to);
    assert!(b.at(TOMB).is_none());
    let edge = b.edge(900.0, 100);
    let biggest = edge.iter().max_by_key(|l| l.len()).unwrap();
    assert!(biggest.len() > 30 && biggest[0] == biggest[biggest.len() - 1]);
    let inside = cost::Block::new(biggest).unwrap();
    assert!(inside.has(HERE) && !inside.has(TOMB));
    assert!(biggest.iter().all(|&p| metres(p, HERE) < 1_700.0));
}

#[test]
fn a_place_with_no_file_is_an_error_and_no_crash() {
    let mut r = roads();
    let t = Trip::new(&[(2.35, 48.85), (2.29, 48.86)], By::Walk, Wish::Fast);
    assert!(matches!(r.ways(&t, &Stop::new()), Err(Error::Nothing(_))));
    for bad in [(f64::NAN, 1.0), (500.0, 95.0), (77.2, f64::INFINITY)] {
        let t = Trip::new(&[HERE, bad], By::Car, Wish::Fast);
        assert!(r.ways(&t, &Stop::new()).is_err());
        let _ = r.reach(bad, By::Walk, 300.0);
    }
    assert!(Roads::open(&[PathBuf::from("/nowhere/at/all")]).is_err());
}

#[test]
fn a_damaged_file_says_so() {
    let dir = super::town::Folder::new("damaged");
    let mut b = std::fs::read(files().join("E75_N25.rd5")).unwrap();
    // Every cell gets a wrong byte, the lists stay as they are.
    for i in (200 + 32 * 32 * 4..b.len() - 12).step_by(97) {
        b[i] ^= 0x55;
    }
    std::fs::write(dir.0.join("E75_N25.rd5"), b).unwrap();
    let mut r = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
    let t = Trip::new(&[HERE, TOMB], By::Walk, Wish::Fast);
    assert!(matches!(r.ways(&t, &Stop::new()), Err(Error::Broken(_))));
}

#[test]
fn cut_and_scrambled_files_never_crash() {
    let whole = std::fs::read(files().join("E75_N25.rd5")).unwrap();
    let dir = super::town::Folder::new("scrambled");
    let mut seed = 5u64;
    let mut rnd = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for round in 0..24 {
        let mut b = whole.clone();
        if round % 3 == 0 {
            b.truncate(rnd(whole.len()));
        } else {
            for _ in 0..1 + rnd(400) {
                let i = if round % 3 == 1 { rnd(b.len()) } else { rnd(60_000) };
                b[i] = rnd(256) as u8;
            }
        }
        std::fs::write(dir.0.join("E75_N25.rd5"), b).unwrap();
        let Ok(mut r) = Roads::open(std::slice::from_ref(&dir.0)) else {
            continue;
        };
        let t = Trip::new(&[HERE, TOMB], By::Car, Wish::Fast);
        let _ = r.ways(&t, &Stop::new());
        let _ = r.reach(HERE, By::Walk, 600.0);
    }
}

#[test]
fn three_ways_differ_and_every_reason_is_true() {
    let mut r = roads();
    for by in [By::Car, By::Bike, By::Walk] {
        let l = r.ways(&Trip::new(&[HERE, TOMB], by, Wish::Fast), &Stop::new()).unwrap();
        assert!((2..=3).contains(&l.len()), "{by:?} {}", l.len());
        assert_eq!(l.iter().filter(|f| f.why == Why::Fastest).count(), 1);
        let fast = l.iter().find(|f| f.why == Why::Fastest).unwrap();
        for f in &l {
            assert!(f.seconds >= fast.seconds && f.seconds <= fast.seconds * 1.3 + 30.0);
            match f.why {
                Why::Fastest => {}
                Why::Calmer(p) => assert!((fast.loud() - f.loud()) * 100.0 >= p - 0.01 && p > 0.0),
                Why::Shorter(m) => assert!((fast.metres - f.metres - m).abs() < 1.0 && m > 0.0),
                Why::Shortest => assert!(l.iter().all(|g| f.metres <= g.metres)),
                Why::NoToll => assert!(fast.has.toll && !f.has.toll),
                Why::LessClimb(m) => assert!((fast.climb - f.climb - m).abs() < 0.1),
                Why::FewerTurns(n) => assert_eq!(fast.turns() - f.turns(), n as usize),
                Why::Slower(s) => assert!((f.seconds - fast.seconds - s).abs() < 0.1),
                w => panic!("{w:?} was not asked for"),
            }
        }
        for (i, a) in l.iter().enumerate() {
            for b in &l[i + 1..] {
                let t = cost::Trodden::new(std::slice::from_ref(&a.line));
                assert!(t.share(&b.line) < 0.8, "two ways that are nearly the same");
            }
        }
    }
}

#[test]
fn a_new_way_after_a_wrong_turn_goes_on_from_the_old_one() {
    let mut r = roads();
    let old = one(&mut r, HERE, TOMB, By::Car, Wish::Fast);
    // 60 m beside the way, a third of it done.
    let at = old.line[old.line.len() / 3];
    let next = old.line[old.line.len() / 3 + 1];
    let heading = crate::bearing(at, next);
    let away = crate::go(at, heading + 90.0, 160.0);
    let new = r.again(away, heading as f32, &old).unwrap();
    assert!(metres(new.line[0], away) < 200.0);
    assert!(metres(new.line[new.line.len() - 1], old.line[old.line.len() - 1]) < 1.0);
    // As good as a search from nothing.
    let fresh = one(&mut r, away, TOMB, By::Car, Wish::Fast);
    assert!(
        new.seconds <= fresh.seconds * 1.15 + 100.0,
        "{} {}",
        new.seconds,
        fresh.seconds
    );
    // The streets were let go in between, as after the app was closed.
    r.forget();
    let later = r.again(away, heading as f32, &old).unwrap();
    assert_eq!(later.line, new.line);
}

#[test]
fn the_way_goes_through_all_stops_in_order() {
    let mut r = roads();
    let mid = (77.2295, 28.6129);
    let mut t = Trip::new(&[HERE, mid, TOMB], By::Car, Wish::Fast);
    let f = r.ways(&t, &Stop::new()).unwrap().remove(0);
    assert_eq!(f.legs.len(), 2);
    assert_eq!(f.steps.iter().filter(|s| s.act == Act::Stop).count(), 1);
    assert!(metres(f.line[f.legs[0].to as usize], mid) < 200.0);
    assert!((f.legs.iter().map(|l| l.seconds).sum::<f64>() - f.seconds).abs() < 1.0);
    t.extra.silent = vec![false, true, false];
    let f = r.ways(&t, &Stop::new()).unwrap().remove(0);
    assert!(f.steps.iter().all(|s| s.act != Act::Stop));
    assert!(f.legs[0].silent);
}

#[test]
fn a_stopped_search_ends() {
    let mut r = roads();
    let s = Stop::new();
    s.stop();
    let t = Trip::new(&[HERE, TOMB], By::Car, Wish::Fast);
    assert_eq!(r.ways(&t, &s).unwrap_err(), Error::Stopped);
}

#[test]
fn an_area_that_is_drawn_is_not_entered() {
    let mut r = roads();
    let free = one(&mut r, HERE, TOMB, By::Car, Wish::Fast);
    let m = free.line[free.line.len() / 2];
    let d = 0.004;
    let ring = vec![
        (m.0 - d, m.1 - d),
        (m.0 + d, m.1 - d),
        (m.0 + d, m.1 + d),
        (m.0 - d, m.1 + d),
    ];
    let mut t = Trip::new(&[HERE, TOMB], By::Car, Wish::Fast);
    t.blocked = vec![ring.clone()];
    let block = cost::Block::new(&ring).unwrap();
    assert!(block.cuts(&free.line));
    for f in r.ways(&t, &Stop::new()).unwrap() {
        assert!(!block.cuts(&f.line));
    }
}

#[test]
fn a_round_takes_the_minutes_asked_for_and_differs_each_time() {
    let mut r = roads();
    let mut seen: Vec<Found> = vec![];
    for (seed, minutes) in [(1, 20.0), (2, 40.0), (3, 40.0), (4, 40.0), (5, 60.0), (6, 90.0)] {
        let f = r.round(HERE, minutes * 60.0, By::Walk, seed).unwrap();
        let took = f.seconds / 60.0;
        assert!((took / minutes as f64 - 1.0).abs() < 0.1, "{took} for {minutes}");
        assert!(
            metres(f.line[0], f.line[f.line.len() - 1]) < 1.0,
            "it does not end where it starts"
        );
        assert!(metres(f.line[0], HERE) < 100.0);
        for o in &seen {
            assert!(cost::Trodden::new(std::slice::from_ref(&o.line)).share(&f.line) < 0.8);
        }
        seen.push(f);
    }
    let same = r.round(HERE, 2400.0, By::Walk, 2).unwrap();
    assert_eq!(same.line, seen[1].line);
}

#[test]
fn a_surprise_goes_where_the_person_never_was() {
    let mut r = roads();
    let known: Vec<Vec<Point>> = (1..4)
        .map(|s| r.round(HERE, 2400.0, By::Walk, s).unwrap().line)
        .collect();
    let extra = Extra {
        visited: known.clone(),
        ..Default::default()
    };
    let s = Stop::new();
    let (mut new, mut old) = (0.0, 0.0);
    for seed in 1..4 {
        let f = r
            .round_with(HERE, 2400.0, By::Walk, Wish::NewStreets, 0, seed, &extra, &s)
            .unwrap();
        new += walk::new_share(&f, &known);
        old += walk::new_share(&r.round(HERE, 2400.0, By::Walk, seed).unwrap(), &known);
    }
    assert!(new > old + 0.5, "{new} {old}");
}

#[test]
fn a_heart_is_a_heart() {
    let mut r = roads();
    let s = Stop::new();
    let mid = (77.2220, 28.6185);
    for form in [walk::Form::Heart, walk::Form::Star, walk::Form::Words("L".into())] {
        let d = r.draw(mid, &form, 9_000.0, By::Walk, &s).unwrap();
        assert!(d.off < 0.12, "{form:?} {}", d.off);
        assert!(
            (d.found.metres / 9_000.0 - 1.0).abs() < 0.2,
            "{form:?} {}",
            d.found.metres
        );
    }
}

#[test]
fn a_short_heart_is_about_as_long_as_asked() {
    let d = roads()
        .draw(HERE, &walk::Form::Heart, 4_000.0, By::Walk, &Stop::new())
        .unwrap();
    println!("{} m, off {}", d.found.metres, d.off);
    assert!(
        (d.found.metres / 4_000.0 - 1.0).abs() < 0.2 && d.off < 0.08,
        "{} {}",
        d.found.metres,
        d.off
    );
}

#[test]
fn a_line_that_is_drawn_becomes_a_way() {
    let mut r = roads();
    let line = [HERE, (77.2270, 28.6215), (77.2295, 28.6129), (77.2180, 28.6140)];
    let f = r.shaped(&line, By::Walk).unwrap();
    assert!(walk::unlike(&line, &f.line) < 0.1, "{}", walk::unlike(&line, &f.line));
    assert!(r.shaped(&[HERE], By::Walk).is_err());
}

#[test]
fn the_longest_straight_walk_is_straight() {
    let mut r = roads();
    let f = r.straight((77.2295, 28.6129), 5_000.0, &Stop::new()).unwrap();
    let (a, b) = (f.line[0], f.line[f.line.len() - 1]);
    assert!(metres(a, b) > 500.0, "{}", metres(a, b));
    assert!(f.metres < metres(a, b) * 1.04, "{} {}", f.metres, metres(a, b));
}

#[test]
fn stops_come_in_the_best_order() {
    let mut r = roads();
    let l = [
        HERE,
        (77.241, 28.612),
        (77.222, 28.622),
        (77.233, 28.605),
        (77.2295, 28.6129),
    ];
    let s = Stop::new();
    let t = r.table(&l, By::Car, &s).unwrap();
    // The table says what single searches say.
    for (i, j) in [(0, 1), (3, 2), (4, 0)] {
        let f = one(&mut r, l[i], l[j], By::Car, Wish::Fast);
        assert!((f.cost - t[i][j] as f64).abs() < 1.0, "{i} {j} {} {}", f.cost, t[i][j]);
    }
    let o = r.order(&l, &[false; 5], By::Car).unwrap();
    let cost = |o: &[usize]| o.windows(2).map(|w| t[w[0]][w[1]]).sum::<f32>();
    assert_eq!(o[0], 0);
    assert!(cost(&o) <= cost(&[0, 1, 2, 3, 4]));
    let held = r.order(&l, &[false, false, false, true, false], By::Car).unwrap();
    assert_eq!(held[3], 3);
}

#[test]
fn heights_and_hardness_of_a_ride() {
    let mut r = roads();
    let f = one(&mut r, HERE, TOMB, By::Bike, Wish::Fast);
    let p = profile(&f, 60);
    assert_eq!(p.len(), 60);
    assert!((p[59].0 - along(&f.line).last().unwrap()).abs() < 1.0);
    let h = hardness(&f);
    assert!(!h.is_empty() && h.windows(2).all(|w| (w[0].to - w[1].from).abs() < 0.01));
    assert!(h.iter().all(|x| x.slope.abs() < 25.0));
}

#[test]
fn a_way_is_kept_and_read_again() {
    let mut r = roads();
    let f = one(&mut r, HERE, TOMB, By::Car, Wish::Fast);
    let b = f.save().unwrap();
    let g = Found::load(&b).unwrap();
    assert!(f.steps.len() == g.steps.len() && f.track == g.track && f.line.len() == g.line.len());
    assert!((f.seconds - g.seconds).abs() < 1e-6);
    for i in 0..200 {
        let mut c = b.clone();
        let n = i * 131 % b.len();
        c[n] ^= 1 << (i % 8);
        let _ = Found::load(&c);
        assert!(Found::load(&b[..n]).is_err());
    }
}

/// Prints what the search gives for a person to look at: `cargo test look_at -- --ignored --nocapture`.
#[test]
#[ignore]
fn look_at() {
    let mut r = roads();
    for by in [By::Car, By::Motorbike, By::Bike, By::Walk, By::Wheels] {
        let t = std::time::Instant::now();
        let l = r.ways(&Trip::new(&[HERE, TOMB], by, Wish::Fast), &Stop::new()).unwrap();
        println!("{by:?} in {:?}, looked at {}", t.elapsed(), r.looked());
        for f in &l {
            println!(
                "  {:.2} km {:.1} min climb {:.0} loud {:.2} signals {} turns {} {:?} {:?}",
                f.metres / 1e3,
                f.seconds / 60.0,
                f.climb,
                f.loud(),
                f.has.signals,
                f.turns(),
                f.why,
                f.wish
            );
        }
        for s in &l[0].steps {
            println!("    {:>6.0} m {:?} {:.0} exit {}", s.metres, s.act, s.angle, s.exit);
        }
    }
}
