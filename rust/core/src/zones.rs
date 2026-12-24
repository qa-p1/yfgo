//! The country, the state and the time zone of any point, with no internet.
//!
//! `zones.zlib` is a tree of squares down to 0.022 degrees (2.4 km), made on 24 December 2026 from the shapes of
//! timezone-boundary-builder 2026f (through tzf-dist) and the boundaries of the `country-boundaries` crate. Both are from
//! OpenStreetMap, ODbL. So close to a border the answer can be the neighbour's.
use crate::{lon, Point};
use chrono::{Offset, TimeZone};
use std::sync::OnceLock;

const DEEP: u32 = 14;
/// From this depth on squares are found through a table.
const TABLE: u32 = 6;

struct Tree {
    /// Time zone and country, such as `Asia/Kolkata IN-DL`.
    names: Vec<(String, String)>,
    nodes: Vec<u8>,
    /// Where each square of the table depth begins.
    table: Vec<u32>,
}

fn tree() -> &'static Tree {
    static TREE: OnceLock<Tree> = OnceLock::new();
    TREE.get_or_init(|| {
        use std::io::Read;
        let mut b = vec![];
        let _ = flate2::read::ZlibDecoder::new(&include_bytes!("zones.zlib")[..]).read_to_end(&mut b);
        let end = b.windows(2).position(|w| w == b"\n\n").map_or(0, |i| i + 1);
        let names = String::from_utf8_lossy(&b[..end])
            .lines()
            .map(|l| {
                let (z, c) = l.split_once(' ').unwrap_or((l, ""));
                (z.to_owned(), c.to_owned())
            })
            .collect();
        let nodes = b.split_off((end + 1).min(b.len()));
        // The world is two squares beside each other.
        let mut table = vec![u32::MAX; 2 << (2 * (TABLE - 1))];
        let mut at = 0;
        for side in 0..2 {
            fill(&nodes, &mut at, 1, side, 0, &mut table);
        }
        Tree { names, nodes, table }
    })
}

/// Goes through the nodes once and notes where the squares of the table begin.
fn fill(nodes: &[u8], at: &mut usize, depth: u32, x: usize, y: usize, table: &mut [u32]) {
    let here = *at as u32;
    let width = 1usize << TABLE;
    if depth <= TABLE && nodes.get(*at) != Some(&0) {
        let s = 1 << (TABLE - depth);
        for j in y * s..(y + 1) * s {
            table[j * width + x * s..j * width + (x + 1) * s].fill(here);
        }
    } else if depth == TABLE {
        table[y * width + x] = here;
    }
    match nodes.get(*at) {
        Some(0) => {
            *at += 1;
            for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                fill(nodes, at, depth + 1, x * 2 + i, y * 2 + j, table);
            }
        }
        Some(255) => *at += 3,
        _ => *at += 1,
    }
}

/// (time zone, country and state).
fn names(at: Point) -> (&'static str, &'static str) {
    let t = tree();
    let n = 1u32 << DEEP;
    let cell = 360.0 / n as f64;
    let x = (((lon(at.0) + 180.0) / cell) as u32).min(n - 1);
    let y = (((90.0 - at.1.clamp(-90.0, 90.0)) / cell) as u32).min(n / 2 - 1);
    let (tx, ty) = (x >> (DEEP - TABLE), y >> (DEEP - TABLE));
    let mut i = t.table[(ty << TABLE | tx) as usize] as usize;
    let mut s = DEEP - TABLE;
    let leaf = |i: usize| match t.nodes.get(i) {
        Some(255) => t
            .nodes
            .get(i + 1..i + 3)
            .map_or(0, |b| b[0] as usize | (b[1] as usize) << 8),
        Some(&v) => v as usize,
        None => 0,
    };
    let size = |i: usize| if t.nodes.get(i) == Some(&255) { 3 } else { 1 };
    while t.nodes.get(i) == Some(&0) && s > 0 {
        s -= 1;
        let k = ((y >> s & 1) << 1 | (x >> s & 1)) as usize;
        i += 1;
        // Go over the squares before the wanted one.
        let mut skip = k;
        while skip > 0 {
            let mut open = 1;
            while open > 0 && i < t.nodes.len() {
                if t.nodes[i] == 0 {
                    open += 3;
                    i += 1;
                } else {
                    open -= 1;
                    i += size(i);
                }
            }
            skip -= 1;
        }
    }
    leaf(i)
        .checked_sub(1)
        .and_then(|k| t.names.get(k))
        .map_or(("Etc/UTC", ""), |n| (&n.0, &n.1))
}

/// Two letters, such as `IN`. Empty on the sea.
pub fn country(at: Point) -> &'static str {
    let c = names(at).1;
    c.split('-').next().unwrap_or(c)
}

/// Country and state, such as `IN-DL`, or only the country.
pub fn state(at: Point) -> &'static str {
    names(at).1
}

/// Such as `Asia/Kolkata`.
pub fn zone(at: Point) -> &'static str {
    names(at).0
}

pub(crate) fn tz(at: Point) -> chrono_tz::Tz {
    zone(at).parse().unwrap_or(chrono_tz::Tz::UTC)
}

/// Seconds that the clock at a place is before UTC at a moment, with summer time.
pub fn offset(at: Point, when: i64) -> i32 {
    tz(at)
        .timestamp_opt(when, 0)
        .single()
        .map_or(0, |t| t.offset().fix().local_minus_utc())
}

/// When a day begins by the clock of a place, in Unix seconds. `date`: days since 1 January 1970.
pub fn midnight(at: Point, date: i64) -> i64 {
    let utc = date * 86_400;
    // The clock may change in this night, so look twice.
    let first = utc - offset(at, utc) as i64;
    utc - offset(at, first) as i64
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::days;

    #[test]
    fn known_places_are_in_their_country_and_zone() {
        for (at, z, c) in [
            ((77.2, 28.6), "Asia/Kolkata", "IN"),
            ((2.35, 48.86), "Europe/Paris", "FR"),
            ((-73.97, 40.78), "America/New_York", "US"),
            ((139.7, 35.7), "Asia/Tokyo", "JP"),
            ((85.3, 27.7), "Asia/Kathmandu", "NP"),
            ((151.2, -33.87), "Australia/Sydney", "AU"),
            ((-58.4, -34.6), "America/Argentina/Buenos_Aires", "AR"),
            ((55.27, 25.2), "Asia/Dubai", "AE"),
            ((116.4, 39.9), "Asia/Shanghai", "CN"),
            ((178.44, -18.12), "Pacific/Fiji", "FJ"),
        ] {
            assert_eq!((zone(at), country(at)), (z, c));
        }
        assert_eq!(country((-40.0, 30.0)), "");
        assert!(state((-73.97, 40.78)).starts_with("US"));
    }

    #[test]
    fn summer_time_comes_and_goes() {
        let paris = (2.35, 48.86);
        assert_eq!(offset(paris, days(2026, 1, 15) * 86_400), 3600);
        assert_eq!(offset(paris, days(2026, 7, 15) * 86_400), 7200);
        assert_eq!(offset((77.2, 28.6), 0), 19_800);
    }

    #[test]
    fn every_point_has_an_answer() {
        let mut r = crate::testing::Dice(1);
        for _ in 0..20_000 {
            let z = zone((r.between(-200.0, 200.0), r.between(-95.0, 95.0)));
            assert!(z.parse::<chrono_tz::Tz>().is_ok(), "{z}");
        }
    }
}
