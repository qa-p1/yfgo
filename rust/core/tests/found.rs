//! What is on the map can be found: places of real cities, each searched the way people type a name. The full measurement over
//! any file is `examples/recall.rs`.
#![allow(clippy::unwrap_used, clippy::expect_used)]
use std::io::Read;
use yfgo_core::search::words::plain;
use yfgo_core::search::{other_id, place::flag, Ask, Builder, Filter, Index, Place};
use yfgo_core::{Bounds, Point, Stop};

const DELHI: Point = (77.2190, 28.6309);

fn open(name: &str) -> Index {
    let p = format!("{}/../../test/data/cities/{name}.yfs.gz", env!("CARGO_MANIFEST_DIR"));
    let mut b = vec![];
    flate2::read::GzDecoder::new(std::fs::File::open(p).unwrap())
        .read_to_end(&mut b)
        .unwrap();
    let to = std::env::temp_dir().join(format!("yfgo-found-{name}-{}.yfs", std::process::id()));
    std::fs::write(&to, b).unwrap();
    let i = Index::open(std::slice::from_ref(&to)).unwrap();
    std::fs::remove_file(to).ok();
    i
}

fn ask(words: &str, me: Point) -> Ask {
    Ask {
        words: words.into(),
        me: Some(me),
        view: Bounds::around(me, 2_000.0),
        when: 1_798_000_000,
        most: 24,
        limit: std::time::Duration::from_secs(20),
        ..Ask::default()
    }
}

/// Of `most` places around, the part that is among the first five when it is typed as `how` says. `how` gives nothing for names
/// that cannot be typed like this.
fn part(i: &Index, me: Point, most: usize, how: &dyn Fn(&[&str]) -> Option<String>) -> f64 {
    let mut l: Vec<Place> = i
        .around_with(me, &Filter::default(), 2_500.0, 100_000, 0)
        .into_iter()
        .map(|p| p.1)
        .collect();
    l.retain(|p| plain(&p.name).len() > 2);
    let step = (l.len() / most).max(1);
    let (mut all, mut good) = (0, 0);
    for p in l.iter().step_by(step) {
        let name = plain(&p.name);
        let Some(typed) = how(&name.split(' ').collect::<Vec<_>>()) else {
            continue;
        };
        let a = i.find(&ask(&typed, me), &Stop::new());
        let has = |n: &str| typed.split(' ').all(|w| n.split(' ').any(|x| x.starts_with(w)));
        let first: Vec<_> = a.lead.iter().chain(&a.near).take(5).collect();
        all += 1;
        // Five others that have all these words are as good an answer.
        good += (first.iter().any(|h| h.place.id == p.id || plain(&h.place.name) == name)
            || first.iter().filter(|h| has(&plain(&h.place.name))).count() == 5) as usize;
    }
    assert!(all > 30, "too few places to say anything: {all}");
    good as f64 / all as f64
}

#[test]
fn what_is_on_the_map_is_found_however_it_is_typed() {
    std::thread::scope(|s| {
        for (city, me) in [
            ("delhi", DELHI),
            ("mumbai", (72.8347, 18.9322)),
            ("berlin", (13.4050, 52.5200)),
            ("nairobi", (36.8219, -1.2841)),
        ] {
            s.spawn(move || {
                let i = open(city);
                let is = |what: &str, least: f64, how: &dyn Fn(&[&str]) -> Option<String>| {
                    let p = part(&i, me, 120, how);
                    println!("{city}, {what}: {p:.2}");
                    assert!(p >= least, "{city}, {what}: {p:.2}, {least} is the least");
                };
                is("whole", 0.98, &|w| Some(w.join(" ")));
                is("without the first word", 0.93, &|w| {
                    (w.len() > 2).then(|| w[1..].join(" "))
                });
                is("other way round", 0.93, &|w| {
                    (w.len() > 1).then(|| w.iter().rev().copied().collect::<Vec<_>>().join(" "))
                });
                is("without spaces", 0.93, &|w| (w.len() > 1).then(|| w.concat()));
                is("with a word too many", 0.95, &|w| {
                    (w.len() > 1).then(|| w.join(" ") + " shop")
                });
                is("with a wrong letter", 0.9, &|w| {
                    let k = (0..w.len()).max_by_key(|&k| w[k].len())?;
                    let long = w[k];
                    (long.is_ascii() && long.len() > 5).then(|| {
                        let bad = format!("{}{}", &long[..3], &long[4..]);
                        let mut l = w.to_vec();
                        l[k] = &bad;
                        l.join(" ")
                    })
                });
            });
        }
    });
}

/// Shops that one list alone knows are drawn on the map from close by. They were left out of the search unless their whole name
/// was typed, so a shop in the next street was not found and one in another country was.
#[test]
fn a_shop_that_one_list_alone_knows_is_found_by_a_part_of_its_name() {
    let shop = |name: &str, weak: bool, east: f64| Place {
        id: other_id(name),
        flags: if weak { flag::WEAK } else { 0 },
        ..Place::new(name, "clothes", (DELHI.0 + east, DELHI.1))
    };
    let to = std::env::temp_dir().join(format!("yfgo-weak-{}.yfs", std::process::id()));
    let mut b = Builder::new(&to).unwrap();
    for p in [
        shop("New Balu Garments", true, 0.001),
        shop("Balu Garments", false, 5.0),
        shop("Mohan Garments", false, 0.0005),
    ] {
        b.put(&p).unwrap();
    }
    b.finish(0, &Stop::new()).unwrap();
    let i = Index::open(std::slice::from_ref(&to)).unwrap();
    for typed in [
        "balu garments",
        "balu",
        "garments balu",
        "balugarments",
        "newbalu",
        "balu garment",
        "baalu garments",
    ] {
        let a = i.find(&ask(typed, DELHI), &Stop::new());
        let first = a.near.first().map(|h| h.place.name.as_str());
        assert_eq!(first, Some("New Balu Garments"), "{typed}");
    }
    for typed in ["xqzvw", "blorptangle mek", "zzzz garments qqqq"] {
        let a = i.find(&ask(typed, DELHI), &Stop::new());
        assert!(a.near.iter().all(|h| h.why.words < 0.75), "{typed}: {:?}", a.near);
    }
}

#[test]
fn near_comes_before_far_and_what_everybody_knows_is_not_hidden() {
    let place = |name: &str, kind: &str, known: f32, east: f64, north: f64| Place {
        id: other_id(&format!("{name} {east} {north}")),
        known,
        ..Place::new(name, kind, (DELHI.0 + east, DELHI.1 + north))
    };
    let to = std::env::temp_dir().join(format!("yfgo-near-{}.yfs", std::process::id()));
    let mut b = Builder::new(&to).unwrap();
    for p in [
        place("Garments Emporium", "clothes", 0.0, 0.2, 0.0),
        place("Narula Garments", "clothes", 0.0, 0.02, 0.0),
        place("Taj Mahal", "sight", 0.82, 0.83, -1.46),
        place("Taj Mahal", "shop", 0.0, 0.05, 0.0),
        place("Agra", "city", 0.68, 0.8, -1.45),
        place("Agra", "suburb", 0.04, 0.04, 0.0),
        place("Cook Islands", "city", 0.5, 120.0, -50.0),
    ] {
        b.put(&p).unwrap();
    }
    b.finish(0, &Stop::new()).unwrap();
    let i = Index::open(std::slice::from_ref(&to)).unwrap();
    let find = |w: &str| i.find(&ask(w, DELHI), &Stop::new());
    assert_eq!(find("garments").near[0].place.name, "Narula Garments");
    for w in ["taj mahal", "agra"] {
        let a = find(w);
        assert!(a.lead.is_some_and(|l| l.place.known > 0.6), "{w}");
        assert_eq!(a.near.len(), 1, "{w}");
    }
    let a = find("book land");
    assert!(a.near.is_empty() && a.far.is_empty() && a.lead.is_none(), "{:?}", a.far);
}

#[test]
fn a_station_and_the_sight_beside_it_with_its_name_are_one() {
    let to = std::env::temp_dir().join(format!("yfgo-found-twin-{}.yfs", std::process::id()));
    let at = |m: f64| (DELHI.0, DELHI.1 + m / 111_320.0);
    for turned in [false, true] {
        let mut b = Builder::new(&to).unwrap();
        for (k, kind, m) in [
            ("a", if turned { "sight" } else { "train" }, 5.0),
            ("b", if turned { "train" } else { "sight" }, 40.0),
            ("c", "sight", 900.0),
        ] {
            b.put(&Place {
                id: other_id(k),
                ..Place::new("Old Central Station", kind, at(m))
            })
            .unwrap();
        }
        b.finish(0, &Stop::new()).unwrap();
        let i = Index::open(std::slice::from_ref(&to)).unwrap();
        let a = i.find(&ask("old central station", DELHI), &Stop::new());
        let l: Vec<_> = a
            .lead
            .iter()
            .chain(&a.near)
            .map(|h| yfgo_core::search::kinds().about(h.place.kind).id.as_str())
            .collect();
        assert_eq!(l.iter().filter(|k| **k == "train").count(), 1, "{l:?}");
        assert!(l.first() == Some(&"train"), "{l:?}");
        assert!(l.iter().filter(|k| **k == "sight").count() <= 1, "{l:?}");
    }
    std::fs::remove_file(&to).ok();
}

#[test]
fn the_branches_of_a_chain_are_all_there_behind_five_hundred_others() {
    let to = std::env::temp_dir().join(format!("yfgo-found-chain-{}.yfs", std::process::id()));
    let at = |m: f64| (DELHI.0, DELHI.1 + m / 111_320.0);
    let mut b = Builder::new(&to).unwrap();
    for n in 0..500 {
        b.put(&Place {
            id: other_id(&format!("s{n}")),
            ..Place::new(&format!("Stop {n}"), "bus_stop", at(n as f64))
        })
        .unwrap();
    }
    for n in 0..3 {
        b.put(&Place {
            id: other_id(&format!("k{n}")),
            ..Place::new("Kurfürstenstraße", "bus_stop", at(3700.0 + 300.0 * n as f64))
        })
        .unwrap();
    }
    b.finish(0, &Stop::new()).unwrap();
    let i = Index::open(std::slice::from_ref(&to)).unwrap();
    let a = i.find(&ask("kurfurstenstrasse", DELHI), &Stop::new());
    let h = &a.near[0];
    let ids: Vec<_> = std::iter::once(h.place.id).chain(h.more.iter().copied()).collect();
    assert_eq!(ids.len(), 3);
    let l = i.by_ids(&ids);
    assert_eq!(l.len(), 3);
    assert!(l.iter().all(|p| p.name == "Kurfürstenstraße" && ids.contains(&p.id)));
    assert!(i.by_ids(&[1, 2]).is_empty());
    let _ = std::fs::remove_file(&to);
}

/// The places that come inside the app: a name and its town, without a word between them, from Delhi.
#[test]
fn a_place_and_its_town() {
    let file = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../assets/world-small/world.yfs");
    let index = Index::open(&[file]).unwrap();
    let me = (77.2167, 28.6315);
    let ask = |words: &str| {
        index.find(
            &Ask {
                words: words.into(),
                me: Some(me),
                view: yfgo_core::Bounds::around(me, 3_000.0),
                ..Ask::default()
            },
            &yfgo_core::Stop::new(),
        )
    };
    for (words, town) in [
        ("taj mahal agra", "Agra"),
        ("eiffel tower paris", "Paris"),
        ("paris eiffel tower", "Paris"),
        ("golden temple amritsar", "Amritsar"),
        ("big ben london", "London"),
        ("berlin germany", "Germany"),
    ] {
        let a = ask(words);
        let lead = a.lead.unwrap_or_else(|| panic!("{words}: nothing leads"));
        assert!(
            lead.place.area.contains(town),
            "{words}: {} in {}",
            lead.place.name,
            lead.place.area
        );
        assert!(a.look.is_none(), "{words}: found, so nothing is loaded");
    }
    // Not in these files: the app is told where to look.
    for (words, at) in [
        ("charminar hyderabad", (78.47, 17.36)),
        ("gateway of india mumbai", (72.87, 19.05)),
        ("cafe in agra", (78.01, 27.18)),
    ] {
        let look = ask(words).look.unwrap_or_else(|| panic!("{words}: nowhere to look"));
        assert!(yfgo_core::metres(look, at) < 5_000.0, "{words}: {look:?}");
    }
    // A word for a kind is no town, though there is a town called Metro.
    assert_ne!(ask("karol bagh metro").look.map(|p| p.0 > 100.0), Some(true));
    assert!(ask("asdf qwer").look.is_none());
}
