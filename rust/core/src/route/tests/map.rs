//! What the saved map adds: names, streets without a route file, schools. Connaught Place in Delhi, zoom 15.
use super::delhi::{files, one, roads, HERE};
use crate::route::*;
use crate::{metres, By, Point, Stop, Tiles};
use std::sync::Arc;

fn map(language: &str) -> Arc<FromMap> {
    let t = Tiles::open(&[files().join("cp.pmtiles")]).unwrap();
    Arc::new(FromMap::new(t, language))
}

/// At the south end of Janpath, still inside the small map.
const SOUTH: Point = (77.2190, 28.6235);

#[test]
fn a_way_has_the_names_of_its_streets() {
    let mut r = roads();
    let m = map("en");
    r.know(Some(m.clone()), Some(m));
    let f = one(&mut r, HERE, SOUTH, By::Car, Wish::Fast);
    let names: Vec<_> = f
        .steps
        .iter()
        .map(|s| (s.act, s.name.as_str(), s.number.as_str()))
        .collect();
    // Two large circles: each exit has the name of the street behind it.
    let out: Vec<_> = f
        .steps
        .iter()
        .filter(|s| s.act == Act::Roundabout)
        .map(|s| s.name.as_str())
        .collect();
    assert_eq!(out, ["Radial Road 7", "Janpath"], "{names:?}");
    // It starts on a lane without a name, and then turns left onto another one before the circle.
    assert_eq!(names[0].1, "", "{names:?}");
    assert_eq!(names[1].1, "", "{names:?}");
    assert!(f.steps.iter().all(|s| !s.name.contains(';')));
}

#[test]
fn a_name_is_in_the_language_of_the_person() {
    let mut seen = 0;
    let (en, hi) = (map("en"), map("hi"));
    let around = crate::Bounds::around(HERE, 900.0);
    for s in en.streets(around) {
        let (a, b) = (s.line[0], s.line[1]);
        let (Some(e), Some(h)) = (en.street(a, b), hi.street(a, b)) else {
            continue;
        };
        if e.name != h.name {
            assert!(h.name.chars().any(|c| ('\u{900}'..'\u{980}').contains(&c)), "{h:?}");
            seen += 1;
        }
    }
    assert!(seen > 20, "{seen}");
}

#[test]
fn a_street_is_only_known_where_it_is() {
    let m = map("en");
    let around = crate::Bounds::around(HERE, 500.0);
    let mut own = 0;
    let mut all = 0;
    for s in m.streets(around) {
        for w in s.line.windows(2).filter(|w| metres(w[0], w[1]) > 20.0) {
            all += 1;
            own += m.street(w[0], w[1]).is_some() as u32;
        }
    }
    assert!(all > 100 && own == all, "{own} of {all}");
    assert!(m.street((77.5, 28.9), (77.501, 28.9)).is_none());
    assert!(m.street((0.0, 90.0), (0.0, 89.0)).is_none());
}

#[test]
fn without_a_route_file_the_map_is_enough() {
    let mut r = Roads::open(&[]).unwrap();
    r.use_map(map("en"));
    let mut real = roads();
    for by in [By::Car, By::Bike, By::Walk] {
        let f = one(&mut r, HERE, SOUTH, by, Wish::Fast);
        let g = one(&mut real, HERE, SOUTH, by, Wish::Fast);
        println!("{by:?}: {} m on the map, {} m on real streets", f.metres, g.metres);
        assert!(f.line.windows(2).all(|w| metres(w[0], w[1]) < 400.0));
        assert!((f.metres / g.metres - 1.0).abs() < 0.25, "{by:?}");
    }
    assert!(r
        .ways(
            &Trip::new(&[(10.0, 10.0), (10.01, 10.0)], By::Car, Wish::Fast),
            &Stop::new()
        )
        .is_err());
}

#[test]
fn a_school_is_told_once() {
    let m = map("en");
    let mut r = roads();
    r.know(None, Some(m.clone()));
    let mut found = 0;
    for s in m
        .streets(crate::Bounds::around(HERE, 1500.0))
        .iter()
        .filter(|s| s.kind == "residential")
    {
        if m.along(&s.line).is_empty() {
            continue;
        }
        let t = Trip::new(&[HERE, s.line[s.line.len() / 2]], By::Car, Wish::Fast);
        let Ok(l) = r.ways(&t, &Stop::new()) else { continue };
        let schools: Vec<f64> = l[0]
            .things
            .iter()
            .filter(|t| t.kind == SignKind::School)
            .map(|t| t.metres)
            .collect();
        assert!(schools.windows(2).all(|w| w[1] - w[0] >= 300.0), "{schools:?}");
        found += schools.len();
        if found > 5 {
            break;
        }
    }
    assert!(found > 0);
}

#[test]
fn a_vehicle_does_not_slow_the_search_when_the_map_knows_no_limits() {
    assert!(!map("en").limits());
}
