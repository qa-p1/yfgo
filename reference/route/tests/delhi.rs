//! Real streets: twelve or so cells around central Delhi, cut out of BRouter's file of 24 December 2026.
use std::path::Path;
use yfgo_route::{
    file::{Point, RouteFile},
    network::{turn, Network},
    travel::{By, Wish},
};

const HERE: (f64, f64) = (77.21795, 28.63165);
const TOMB: (f64, f64) = (77.2506, 28.5933);

fn files() -> &'static Path {
    Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/files"))
}
fn p(x: (f64, f64)) -> Point {
    Point::new(x.0, x.1)
}

#[test]
fn a_file_has_the_name_of_its_corner() {
    assert_eq!(RouteFile::name(p(HERE)), "E75_N25.rd5");
    assert_eq!(RouteFile::name(Point::new(-0.12, 51.5)), "W5_N50.rd5");
    assert_eq!(RouteFile::name(Point::new(-70.6, -33.4)), "W75_S35.rd5");
}

#[test]
fn every_way_of_moving_gets_there() {
    let mut n = Network::new(files());
    for (by, wish, km, min) in [
        (By::Car, Wish::Fast, 6.0..9.0, 9.0..30.0),
        (By::Bike, Wish::Fast, 5.5..9.0, 18.0..40.0),
        (By::Walk, Wish::Fast, 5.0..7.0, 60.0..90.0),
        (By::Bike, Wish::Quiet, 5.5..10.0, 18.0..50.0),
    ] {
        let f = n.find(p(HERE), p(TOMB), by, wish).unwrap().expect("a way");
        assert!(
            km.contains(&(f.metres / 1000.0)),
            "{by:?} {wish:?} {} m",
            f.metres
        );
        assert!(
            min.contains(&(f.seconds / 60.0)),
            "{by:?} {wish:?} {} s",
            f.seconds
        );
        assert!(
            f.climb < 100.0,
            "Delhi is flat, and this says {} m",
            f.climb
        );
        let (a, b) = (f.line[0], f.line[f.line.len() - 1]);
        assert!(p(a).metres_to(p(HERE)) < 200.0 && p(b).metres_to(p(TOMB)) < 300.0);
    }
}

#[test]
fn the_line_has_no_holes() {
    let mut n = Network::new(files());
    let f = n
        .find(p(HERE), p(TOMB), By::Car, Wish::Fast)
        .unwrap()
        .expect("a way");
    let long = f
        .line
        .windows(2)
        .map(|w| p(w[0]).metres_to(p(w[1])))
        .fold(0.0, f64::max);
    assert!(long < 600.0, "a jump of {long} m");
}

#[test]
fn a_car_keeps_to_the_direction_of_a_street() {
    let mut n = Network::new(files());
    let f = n
        .find(p(HERE), p(TOMB), By::Car, Wish::Fast)
        .unwrap()
        .expect("a way");
    for s in &f.steps {
        if n.words.get(&n.streets[s.street as usize].tags, "oneway") == Some("yes") {
            assert!(!s.back, "against a one way street");
        }
    }
}

#[test]
fn a_quiet_way_is_quieter() {
    let mut n = Network::new(files());
    let mut loud = |wish| {
        let f = n
            .find(p(HERE), p(TOMB), By::Bike, wish)
            .unwrap()
            .expect("a way");
        let noisy = f
            .steps
            .iter()
            .filter(|s| {
                matches!(
                    n.words.get(&n.streets[s.street as usize].tags, "highway"),
                    Some("trunk" | "primary")
                )
            })
            .count();
        noisy as f64 / f.steps.len() as f64
    };
    assert!(loud(Wish::Quiet) <= loud(Wish::Fast));
}

#[test]
fn reach_grows_with_time_and_with_wheels() {
    let mut n = Network::new(files());
    let a = n.reach(p(HERE), By::Walk, 300.0).unwrap().len();
    let b = n.reach(p(HERE), By::Walk, 900.0).unwrap().len();
    let c = n.reach(p(HERE), By::Bike, 900.0).unwrap().len();
    assert!(a > 50 && b > a * 3 && c > b, "{a} {b} {c}");
}

#[test]
fn a_place_with_no_file_is_no_way_and_no_crash() {
    let mut n = Network::new(files());
    assert!(n
        .find(
            Point::new(2.35, 48.85),
            Point::new(2.29, 48.86),
            By::Walk,
            Wish::Fast
        )
        .unwrap()
        .is_none());
}

#[test]
fn a_damaged_file_says_so() {
    let dir = std::env::temp_dir().join(format!("yfgo-route-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let mut b = std::fs::read(files().join("E75_N25.rd5")).unwrap();
    let mid = b.len() / 2;
    b[mid] ^= 0x55;
    std::fs::write(dir.join("E75_N25.rd5"), b).unwrap();
    let mut n = Network::new(&dir);
    let bad = (0..40).any(|i| {
        n.nearest(
            Point::new(
                77.17 + (i % 8) as f64 * 0.012,
                28.58 + (i / 8) as f64 * 0.018,
            ),
            By::Walk,
        )
        .is_err()
    });
    std::fs::remove_dir_all(&dir).unwrap();
    assert!(bad);
}

#[test]
fn right_is_right() {
    let (a, b) = (Point::new(77.0, 28.0), Point::new(77.0, 28.001));
    assert!((turn(a, b, Point::new(77.001, 28.001)) - 90.0).abs() < 1.0);
    assert!((turn(a, b, Point::new(76.999, 28.001)) + 90.0).abs() < 1.0);
}
