//! What stands on the horizon: the skyline from the heights, and which named peaks are in it.
use crate::heights::Ground;
use crate::{bearing, go, metres, Point, Stop, EARTH};

/// The air bends light a little around the earth, as if the earth were flatter by this part.
const BENT: f64 = 0.13;
/// Steps around the whole horizon: every third of a degree.
pub const AROUND: usize = 1080;

/// The horizon around somebody. Index 0 is north, then over east.
#[derive(Clone, Debug, PartialEq)]
pub struct Skyline {
    pub at: Point,
    /// Metres above the sea of the eyes.
    pub eye: f64,
    /// Degrees above the level line, and how far away that is in metres.
    pub edge: Vec<(f32, f32)>,
}

/// A summit with a name.
#[derive(Clone, Debug, PartialEq)]
pub struct Peak {
    pub id: u64,
    pub name: String,
    pub at: Point,
    /// Metres above the sea, 0 when it is not known.
    pub height: f64,
    /// 0 to 1.
    pub known: f32,
}

/// A summit that can be seen.
#[derive(Clone, Debug, PartialEq)]
pub struct Seen {
    pub peak: Peak,
    /// Degrees from north over east, and above the level line.
    pub azimuth: f64,
    pub up: f64,
    pub metres: f64,
}

/// How much lower something looks because the earth is round, in metres.
fn drop(far: f64) -> f64 {
    far * far * (1.0 - BENT) / (2.0 * EARTH)
}

/// How far away the horizon of the sea is for eyes at this height, in metres.
pub fn horizon(eye: f64) -> f64 {
    (2.0 * EARTH * eye.max(0.0) / (1.0 - BENT)).sqrt()
}

fn angle(height: f64, eye: f64, far: f64) -> f64 {
    ((height - eye - drop(far)) / far.max(1.0)).atan().to_degrees()
}

/// Works out the skyline. `above`: how high the eyes are above the ground. `far`: metres, 200 km at most. Steps are short
/// near and longer far away, so that it takes the same time everywhere. `None` when no height is known there.
pub fn skyline(g: &dyn Ground, at: Point, above: f64, far: f64, stop: &Stop) -> Option<Skyline> {
    let eye = g.at(at)? as f64 + above;
    let far = far.clamp(1000.0, 200_000.0);
    let threads = std::thread::available_parallelism().map_or(2, |n| n.get()).clamp(1, 4);
    let mut edge = vec![(0f32, 0f32); AROUND];
    std::thread::scope(|s| {
        for (k, part) in edge.chunks_mut(AROUND.div_ceil(threads)).enumerate() {
            s.spawn(move || {
                for (i, e) in part.iter_mut().enumerate() {
                    if stop.stopped() {
                        return;
                    }
                    let i = k * AROUND.div_ceil(threads) + i;
                    let az = i as f64 * 360.0 / AROUND as f64;
                    let (mut best, mut best_far) = (f64::MIN, 0.0);
                    let mut m = 40.0;
                    while m <= far {
                        if let Some(h) = g.at(go(at, az, m)) {
                            let a = angle(h as f64, eye, m);
                            if a > best {
                                (best, best_far) = (a, m);
                            }
                        }
                        m += (m * 0.008).clamp(20.0, 400.0);
                    }
                    // Without any height around, the level line of the sea.
                    *e = if best == f64::MIN {
                        (-(horizon(eye) / EARTH * (1.0 - BENT)).to_degrees() as f32, 0.0)
                    } else {
                        (best as f32, best_far as f32)
                    };
                }
            });
        }
    });
    (!stop.stopped()).then_some(Skyline { at, eye, edge })
}

/// Whether the line from the eyes to a point is free. `height` is that of the point, `far` how far it is.
fn is_free(g: &dyn Ground, s: &Skyline, height: f64, far: f64, az: f64) -> bool {
    let up = angle(height, s.eye, far);
    // The last part belongs to the mountain itself.
    let end = far - (far * 0.03).clamp(200.0, 1200.0);
    let mut m = 60.0;
    while m < end {
        if let Some(h) = g.at(go(s.at, az, m)) {
            // Pictures of heights cut summits off a little, and ridges too, so a hand's width does not hide a mountain.
            // The rim of a crater before its highest point is the same mountain.
            let same = far - m < 1500.0 && height - h as f64 <= 150.0;
            if angle(h as f64, s.eye, m) > up + 0.06 && !same {
                return false;
            }
        }
        m += (m * 0.006).clamp(20.0, 250.0);
    }
    true
}

/// The peaks that stand free before the sky or before a mountain behind them, the most telling first. Of two that would
/// lie over each other on the screen, `apart` degrees, the less known one is left out.
pub fn seen(g: &dyn Ground, s: &Skyline, peaks: &[Peak], far: f64, apart: f64) -> Vec<Seen> {
    let mut l: Vec<Seen> = peaks
        .iter()
        .filter_map(|p| {
            let m = metres(s.at, p.at);
            if !(150.0..=far).contains(&m) {
                return None;
            }
            // The height on the map is better than the one in the picture, which is a mean.
            let ground = g.at(p.at).map_or(0.0, |h| h as f64);
            let height = if p.height > 0.0 && (ground == 0.0 || (p.height - ground).abs() < 600.0) {
                p.height.max(ground)
            } else {
                ground
            };
            let az = bearing(s.at, p.at);
            let up = angle(height, s.eye, m);
            is_free(g, s, height, m, az).then(|| Seen {
                peak: p.clone(),
                azimuth: az,
                up,
                metres: m,
            })
        })
        .collect();
    // Known, high in the picture, and near.
    let worth = |x: &Seen| x.peak.known as f64 * 3.0 + x.up * 0.15 - x.metres / 120_000.0;
    l.sort_by(|a, b| worth(b).total_cmp(&worth(a)));
    let mut out: Vec<Seen> = vec![];
    for x in l {
        let free = out.iter().all(|o| {
            let d = (o.azimuth - x.azimuth + 540.0).rem_euclid(360.0) - 180.0;
            d.abs() >= apart
        });
        if free {
            out.push(x);
        }
    }
    out
}

/// How high the ground stands in one direction, in degrees: where the sun really goes down behind the hills.
pub fn covered(s: &Skyline, azimuth: f64) -> f64 {
    let x = azimuth.rem_euclid(360.0) / 360.0 * AROUND as f64;
    let i = x as usize % AROUND;
    let t = x.fract();
    s.edge[i].0 as f64 * (1.0 - t) + s.edge[(i + 1) % AROUND].0 as f64 * t
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::heights::tests::{Grid, Rule};

    fn peak(name: &str, lon: f64, lat: f64, height: f64) -> Peak {
        Peak {
            id: 0,
            name: name.into(),
            at: (lon, lat),
            height,
            known: 0.5,
        }
    }

    fn names(ground: &str, at: Point, peaks: &[Peak]) -> Vec<String> {
        let g = Grid::open(ground);
        let s = skyline(&g, at, 2.0, 200_000.0, &Stop::new()).unwrap();
        seen(&g, &s, peaks, 200_000.0, 0.0)
            .into_iter()
            .map(|s| s.peak.name)
            .collect()
    }

    /// What people see from ten places, as photos and signs there show it.
    #[test]
    fn peaks_from_ten_known_places() {
        let has = |g: &str, at: Point, yes: &[Peak], no: &[Peak]| {
            let all: Vec<Peak> = yes.iter().chain(no).cloned().collect();
            let n = names(g, at, &all);
            for p in yes {
                assert!(n.contains(&p.name), "{g}: {} is not seen, only {n:?}", p.name);
            }
            for p in no {
                assert!(!n.contains(&p.name), "{g}: {} is seen", p.name);
            }
        };
        // Zermatt, the bridge: the Matterhorn, but neither Monte Rosa nor the Weisshorn.
        has(
            "zermatt",
            (7.7476, 46.0199),
            &[peak("Matterhorn", 7.6586, 45.9763, 4478.0)],
            &[
                peak("Dufourspitze", 7.8668, 45.9369, 4634.0),
                peak("Weisshorn", 7.7161, 46.1013, 4506.0),
            ],
        );
        // Gornergrat: both.
        has(
            "zermatt",
            (7.7847, 45.9834),
            &[
                peak("Matterhorn", 7.6586, 45.9763, 4478.0),
                peak("Dufourspitze", 7.8668, 45.9369, 4634.0),
            ],
            &[],
        );
        has(
            "chamonix",
            (6.8694, 45.9237),
            &[
                peak("Mont Blanc", 6.8652, 45.8326, 4806.0),
                peak("Aiguille du Midi", 6.8872, 45.8785, 3842.0),
            ],
            &[],
        );
        has(
            "interlaken",
            (7.8580, 46.6863),
            &[peak("Jungfrau", 7.9625, 46.5369, 4158.0)],
            &[
                peak("Finsteraarhorn", 8.1261, 46.5372, 4274.0),
                peak("Aletschhorn", 7.9930, 46.4650, 4193.0),
            ],
        );
        // The lake of Pokhara: the fish tail, and Annapurna South.
        has(
            "pokhara",
            (83.9560, 28.2090),
            &[
                peak("Machapuchare", 83.9492, 28.4950, 6993.0),
                peak("Annapurna South", 83.8061, 28.5185, 7219.0),
            ],
            &[],
        );
        // Darjeeling, the observatory hill, 74 km away.
        has(
            "darjeeling",
            (88.2663, 27.0510),
            &[peak("Kangchenjunga", 88.1475, 27.7025, 8586.0)],
            &[],
        );
        // Everest is seen from Kala Patthar, and famously not from its base camp.
        let everest = peak("Everest", 86.9250, 27.9881, 8849.0);
        has("kalapatthar", (86.8286, 27.9958), std::slice::from_ref(&everest), &[]);
        has("kalapatthar", (86.8528, 28.0026), &[], &[everest]);
        // Kerry Park in Seattle, 95 km.
        has(
            "seattle",
            (-122.3599, 47.6295),
            &[peak("Mount Rainier", -121.7603, 46.8523, 4392.0)],
            &[],
        );
        // City Park in Denver.
        has(
            "denver",
            (-104.9430, 39.7475),
            &[
                peak("Longs Peak", -105.6160, 40.2549, 4346.0),
                peak("Mount Blue Sky", -105.6438, 39.5883, 4350.0),
            ],
            &[],
        );
        has(
            "capetown",
            (18.4215, -33.9050),
            &[
                peak("Maclear's Beacon", 18.4256, -33.9626, 1084.0),
                peak("Lion's Head", 18.3890, -33.9351, 669.0),
            ],
            &[],
        );
        has(
            "kawaguchi",
            (138.7455, 35.5226),
            &[peak("Mount Fuji", 138.7274, 35.3606, 3776.0)],
            &[],
        );
    }

    #[test]
    fn the_earth_is_round() {
        // Over a flat sea a hill of 500 m sinks: from 2 m it is seen from 80 km and not from 100 km.
        let sea = Rule(|_| 0.0);
        for (km, want) in [(80.0, true), (100.0, false)] {
            let to = go((0.0, 0.0), 90.0, km * 1000.0);
            let s = skyline(&sea, (0.0, 0.0), 2.0, 150_000.0, &Stop::new()).unwrap();
            let free = !seen(
                &Rule(|p: Point| if metres(p, to) < 400.0 { 500.0 } else { 0.0 }),
                &s,
                &[peak("Hill", to.0, to.1, 500.0)],
                150_000.0,
                0.0,
            )
            .is_empty();
            assert_eq!(free, want, "{km}");
        }
        assert!((horizon(2.0) - 5411.0).abs() < 60.0);
        assert!((horizon(100.0) - 38_270.0).abs() < 300.0);
    }

    #[test]
    fn a_skyline_is_quick() {
        let g = Grid::open("denver");
        let start = std::time::Instant::now();
        let s = skyline(&g, (-104.9430, 39.7475), 2.0, 150_000.0, &Stop::new()).unwrap();
        let ms = start.elapsed().as_millis();
        println!("a skyline of 150 km in {ms} ms");
        assert_eq!(s.edge.len(), AROUND);
        assert!(ms < 3000);
    }

    #[test]
    fn a_wall_covers_the_sky() {
        // 300 m high, one kilometre to the east.
        let g = Rule(|p: Point| if p.0 > 0.00899 { 300.0 } else { 0.0 });
        let s = skyline(&g, (0.0, 0.0), 0.0, 5000.0, &Stop::new()).unwrap();
        assert!((covered(&s, 90.0) - 16.6).abs() < 0.4, "{}", covered(&s, 90.0));
        assert!(covered(&s, 270.0).abs() < 0.1);
        let two = [peak("Low", 0.02, 0.001, 0.0), peak("High", 0.02, -0.001, 0.0)];
        assert!(seen(&g, &s, &two, 5000.0, 10.0).len() <= 1);
        let stop = Stop::new();
        stop.stop();
        assert!(skyline(&g, (0.0, 0.0), 0.0, 5000.0, &stop).is_none());
    }
}
