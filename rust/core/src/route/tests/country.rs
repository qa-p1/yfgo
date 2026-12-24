//! A made up country of 1,200 by 250 km with 2 million streets, to measure long ways. It takes a minute to make, so it runs
//! only when asked for: `cargo test --release country -- --ignored --nocapture`.
use super::town::Town;
use crate::route::*;
use crate::{metres, By, Point, Stop};
use std::path::PathBuf;
use std::time::Instant;

const STEP: f64 = 0.005;
const WIDE: i64 = 500;
const HIGH: i64 = 2_190;

fn place(i: i64, j: i64) -> Point {
    let mut h = (i * 7_919 + j * 104_729) as u64;
    h = (h ^ h >> 13).wrapping_mul(0x9e37_79b9_7f4a_7c15);
    let shake = |v: u64| (v % 1000) as f64 / 1000.0 * STEP * 0.4;
    let p = (
        76.0 + i as f64 * STEP + shake(h >> 20),
        20.5 + j as f64 * STEP + shake(h >> 40),
    );
    ((p.0 * 1e6).round() / 1e6, (p.1 * 1e6).round() / 1e6)
}

fn kind(line: i64, along: i64) -> Option<&'static str> {
    Some(match line {
        l if l % 100 == 50 => "trunk",
        l if l % 36 == 18 => "primary",
        l if l % 14 == 7 => "secondary",
        l if l % 6 == 3 => "tertiary",
        l => {
            let h = ((l * 31 + along * 17) as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15) >> 40;
            if h % 100 < 35 {
                return None;
            }
            ["residential", "unclassified", "service", "track"][(h / 100 % 4) as usize]
        }
    })
}

pub fn make() -> PathBuf {
    let dir = std::env::temp_dir().join("yfgo-country-1");
    if dir.join("done").exists() {
        return dir;
    }
    for (from, to) in [(0, 900), (900, 1_900), (1_900, HIGH)] {
        let mut t = Town::default();
        for j in (from - 1).max(0)..=to.min(HIGH) {
            for i in 0..=WIDE {
                let a = place(i, j);
                for (b, k) in [(place(i + 1, j), kind(j, i)), (place(i, j + 1), kind(i + 5_000, j))] {
                    if let Some(k) = k {
                        let mid = |t: f64, off: f64| (a.0 + (b.0 - a.0) * t + off, a.1 + (b.1 - a.1) * t - off);
                        t.street(
                            &[a, mid(0.3, 0.0002), mid(0.7, -0.0001), b],
                            &[("highway", k), ("surface", "asphalt")],
                        );
                    }
                }
            }
        }
        t.write_some(&dir, (255, (110.5 + from as f64 * STEP + 0.01) as i32 / 5 * 5));
    }
    std::fs::write(dir.join("done"), "").unwrap();
    dir
}

#[test]
#[ignore]
fn country() {
    let dir = make();
    let to = dir.join("region.rd5s");
    let files: Vec<PathBuf> = std::fs::read_dir(&dir).unwrap().map(|e| e.unwrap().path()).collect();
    let files: Vec<PathBuf> = files
        .into_iter()
        .filter(|p| p.extension().is_some_and(|e| e == "rd5"))
        .collect();
    let bytes: u64 = files.iter().map(|f| std::fs::metadata(f).unwrap().len()).sum();
    println!("{} files, {:.1} MB", files.len(), bytes as f64 / 1e6);
    let stop = Stop::new();
    if !to.exists() {
        let t = Instant::now();
        let mut world = vec![];
        let mut parts = vec![];
        for f in &files {
            let b = std::fs::read(f).unwrap();
            parts.push(Part {
                name: f.file_name().unwrap().to_str().unwrap().into(),
                from: world.len() as u64,
                size: b.len() as u64,
            });
            world.extend(b);
        }
        let ring = vec![(75.9, 20.4), (78.6, 20.4), (78.6, 31.5), (75.9, 31.5)];
        let size = pack_routes(&mut world.as_slice(), &parts, &[ring], &to, &stop, &mut |_, _| {}).unwrap();
        println!("packed to {:.1} MB in {:?}", size as f64 / 1e6, t.elapsed());
    }
    let at = |i: i64, j: i64| place(i, j);
    for (name, a, b) in [
        ("10 km", at(200, 1000), at(212, 1018)),
        ("50 km", at(200, 1000), at(260, 1080)),
        ("300 km", at(100, 800), at(210, 1340)),
        ("1100 km", at(60, 60), at(440, 2100)),
    ] {
        for (source, files) in [("packed", vec![to.clone()]), ("raw", files.clone())] {
            for (by, wish) in [(By::Car, Wish::Fast), (By::Bike, Wish::Fast), (By::Walk, Wish::Fast)] {
                let far = metres(a, b);
                if (by == By::Walk && far > 60_000.0) || (by == By::Bike && far > 400_000.0) {
                    continue;
                }
                let mut r = Roads::open(&files).unwrap();
                let mut trip = Trip::new(&[a, b], by, wish);
                trip.extra.most = 1;
                let t = Instant::now();
                let one = r.ways(&trip, &stop).unwrap().remove(0);
                let (cold, looked) = (t.elapsed(), r.looked());
                let t = Instant::now();
                r.ways(&trip, &stop).unwrap();
                let warm = t.elapsed();
                trip.extra.most = 3;
                let t = Instant::now();
                let n = r.ways(&trip, &stop).unwrap().len();
                let three = t.elapsed();
                let mid = one.line[one.line.len() / 2];
                let t = Instant::now();
                let again = r.again(crate::go(mid, 45.0, 300.0), 45.0, &one).unwrap();
                println!(
                    "{name} {source} {by:?}: first {cold:.0?}, once more {warm:.0?}, {n} ways {three:.0?}, after a wrong turn {:.0?}; {:.0} km for {:.0} straight, {:.0} min, looked at {looked}, again {:.0} km, {} streets kept",
                    t.elapsed(),
                    one.metres / 1e3,
                    far / 1e3,
                    one.seconds / 60.0,
                    again.metres / 1e3,
                    r.net.streets.len(),
                );
            }
        }
    }
    // The way with small streets left out in the middle against the very best one.
    let mut r = Roads::open(&[to]).unwrap();
    for (a, b, by) in [
        (at(100, 800), at(210, 1000), By::Car),
        (at(30, 700), at(300, 760), By::Car),
        (at(100, 800), at(180, 960), By::Bike),
        (at(100, 800), at(210, 1340), By::Bike),
    ] {
        let mut trip = Trip::new(&[a, b], by, Wish::Fast);
        trip.extra.most = 1;
        let quick = r.ways(&trip, &stop).unwrap().remove(0);
        let exact = r.exact(a, b, by);
        println!(
            "{:.0} km: {:.0} s, the best {:.0} s",
            quick.metres / 1e3,
            quick.seconds,
            exact.seconds
        );
        assert!(quick.seconds < exact.seconds * 1.08);
    }
}
