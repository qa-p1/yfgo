//! Tells the search how much of a street lies in the shade, and how lively it is. The buildings are taken once from the saved
//! map around the way, not for each street.
use super::cost::Share;
use super::finish::Found;
use crate::sky::{self, shade, Buildings};
use crate::{Bounds, Point, Tiles};
use std::collections::HashMap;
use std::f64::consts::PI;
use std::sync::Arc;

/// At most so many pieces of the map, about 20 by 20 km. On longer ways nobody asks for shade.
const MOST: usize = 400;

/// The pieces of the map that lie in a box: zoom, and from which to which.
pub fn pieces(tiles: &Tiles, b: Bounds) -> Vec<(u8, u32, u32)> {
    let z = tiles.zoom().map_or(15, |z| z.1.min(16));
    let n = (1u32 << z) as f64;
    let x = |v: f64| ((v + 180.0) / 360.0 * n).clamp(0.0, n - 1.0) as u32;
    let y = |v: f64| {
        let r = v.clamp(-85.0, 85.0).to_radians();
        ((1.0 - (r.tan() + 1.0 / r.cos()).ln() / PI) / 2.0 * n).clamp(0.0, n - 1.0) as u32
    };
    let (x0, x1, y0, y1) = (x(b.west), x(b.east), y(b.north), y(b.south));
    if x1 < x0 || (x1 - x0 + 1) as usize * (y1 - y0 + 1) as usize > MOST {
        return vec![];
    }
    (x0..=x1).flat_map(|x| (y0..=y1).map(move |y| (z, x, y))).collect()
}

/// The buildings around some stops, with room for a way that goes around. `None` when it is too far or nothing is saved.
pub fn buildings(tiles: &Tiles, stops: &[Point]) -> Option<Buildings> {
    let b = Bounds::of(stops)?;
    let m = crate::metres((b.west, b.south), (b.east, b.north)) * 0.2 + 400.0;
    let (sw, ne) = (
        Bounds::around((b.west, b.south), m),
        Bounds::around((b.east, b.north), m),
    );
    let l: Vec<_> = pieces(
        tiles,
        Bounds {
            west: sw.west,
            south: sw.south,
            east: ne.east,
            north: ne.north,
        },
    )
    .into_iter()
    .filter_map(|(z, x, y)| shade::of_piece(&tiles.get(z, x, y)?, z, x, y).ok())
    .flatten()
    .collect();
    (!l.is_empty()).then(|| Buildings::new(&l))
}

/// The share of a street that is in the shade at a moment.
pub fn share(b: Arc<Buildings>) -> Share {
    Arc::new(move |line, when| match line.first() {
        Some(&at) => b.share(line, sky::sun(at, when)) as f32,
        None => 0.0,
    })
}

/// How much shade lies on the left and on the right side of a part of a way.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sides {
    pub from: u32,
    pub to: u32,
    pub left: f64,
    pub right: f64,
}

/// For each part between two turns: the shade 6 m to the left and to the right of the middle, where people walk.
pub fn sides(f: &Found, b: &Buildings, when: i64) -> Vec<Sides> {
    let steps: Vec<u32> = f.steps.iter().map(|s| s.at).collect();
    steps
        .windows(2)
        .filter(|w| w[1] > w[0])
        .map(|w| {
            let l = &f.line[w[0] as usize..=w[1] as usize];
            let sun = sky::sun(l[0], when);
            let side = |metres: f64| -> f64 {
                let (mut sum, mut all) = (0.0, 0.0);
                for p in l.windows(2) {
                    let m = crate::metres(p[0], p[1]);
                    let k = p[0].1.to_radians().cos().max(0.01);
                    let way = crate::bearing(p[0], p[1]).to_radians();
                    // To the right of the way: east when it goes north.
                    let (dx, dy) = (way.cos() * metres / 111_320.0 / k, -way.sin() * metres / 110_574.0);
                    sum += m * b.share(&[(p[0].0 + dx, p[0].1 + dy), (p[1].0 + dx, p[1].1 + dy)], sun);
                    all += m;
                }
                if all > 0.0 {
                    sum / all
                } else {
                    0.0
                }
            };
            Sides {
                from: w[0],
                to: w[1],
                left: side(-6.0),
                right: side(6.0),
            }
        })
        .collect()
}

const SQUARE: f64 = 0.000_4;

/// How lively a street is: from the places that are open at that hour. Three of them on 100 m are as lively as it gets.
pub fn lively(open: &[Point]) -> Share {
    let mut grid: HashMap<(i32, i32), Vec<Point>> = HashMap::new();
    let square = |p: Point| ((p.0 / SQUARE).floor() as i32, (p.1 / SQUARE).floor() as i32);
    for &p in open {
        grid.entry(square(p)).or_default().push(p);
    }
    Arc::new(move |line, _| {
        let long: f64 = line.windows(2).map(|w| crate::metres(w[0], w[1])).sum();
        let mut seen: Vec<Point> = vec![];
        let Some(b) = Bounds::of(line) else { return 0.0 };
        let (a, c) = (
            square((b.west - SQUARE, b.south - SQUARE)),
            square((b.east + SQUARE, b.north + SQUARE)),
        );
        if (c.0 - a.0) as i64 * (c.1 - a.1) as i64 > 20_000 {
            return 0.0;
        }
        for x in a.0..=c.0 {
            for y in a.1..=c.1 {
                for &p in grid.get(&(x, y)).into_iter().flatten() {
                    if crate::nearest_on(line, p).is_some_and(|n| n.0 < 35.0) {
                        seen.push(p);
                    }
                }
            }
        }
        (seen.len() as f64 / (long.max(60.0) / 100.0) / 3.0).min(1.0) as f32
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::route::{Roads, Trip, Wish};
    use crate::{By, Stop};
    use std::path::PathBuf;

    /// 21 June 2027, 15:00 in Delhi.
    const JUNE: i64 = 1_813_570_200;

    fn delhi() -> (Tiles, Roads) {
        let f = PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../../test/region/delhi"));
        let tiles = Tiles::open(&[f.join("map.pmtiles")]).unwrap();
        (tiles, Roads::open(&[f.join("routes.rd5s")]).unwrap())
    }

    #[test]
    fn on_a_june_afternoon_the_shady_way_has_more_shade() {
        let (tiles, mut roads) = delhi();
        let mut more = 0.0;
        for (a, b) in [
            ((77.2167, 28.6315), (77.2300, 28.6290)),
            ((77.2090, 28.6400), (77.2230, 28.6330)),
            ((77.2140, 28.6450), (77.2290, 28.6480)),
        ] {
            let all = Arc::new(buildings(&tiles, &[a, b]).unwrap());
            let mut t = Trip::new(&[a, b], By::Walk, Wish::Shade);
            t.when = JUNE;
            t.extra.shade = Some(share(all.clone()));
            t.extra.most = 1;
            let shady = roads.ways(&t, &Stop::new()).unwrap().remove(0);
            t.wish = Wish::Short;
            let short = roads.ways(&t, &Stop::new()).unwrap().remove(0);
            let (s, q) = (shady.shade.unwrap(), short.shade.unwrap());
            assert!(s >= q - 0.001, "{s} is less than {q}");
            more += s - q;
            for x in sides(&shady, &all, JUNE) {
                assert!((0.0..=1.0).contains(&x.left) && (0.0..=1.0).contains(&x.right));
            }
        }
        assert!(more > 0.02, "only {more} more");
    }

    #[test]
    fn far_ways_have_no_shade() {
        let (tiles, _) = delhi();
        assert!(buildings(&tiles, &[(77.2, 28.6), (78.0, 27.2)]).is_none());
        assert!(buildings(&tiles, &[(10.0, 50.0), (10.01, 50.0)]).is_none());
    }

    #[test]
    fn open_places_make_a_street_lively() {
        let s = lively(&[(77.2, 28.6), (77.2005, 28.6001), (77.201, 28.6)]);
        assert!(s(&[(77.2, 28.6), (77.201, 28.6)], 0) > 0.9);
        assert_eq!(s(&[(77.2, 28.61), (77.201, 28.61)], 0), 0.0);
        assert_eq!(s(&[], 0), 0.0);
    }
}
