use super::*;
use crate::pack::cells::{by_cell, Writer};
use crate::search::{Ask, Index};
use crate::testing::{file, folder};
use crate::{metres, Bounds, Point};

const ME: Point = (77.21795, 28.63165);

fn ask(words: &str) -> Ask {
    Ask {
        words: words.into(),
        me: Some(ME),
        view: Bounds::around(ME, 2000.0),
        when: 1_766_550_000,
        language: "en".into(),
        ..Ask::default()
    }
}

fn shape() -> Shape {
    Shape::square(77.205, 28.62, 77.235, 28.645)
}

#[test]
fn the_map_alone_can_be_searched() {
    let dir = folder("pack1");
    let map = File::open(&file("cp.pmtiles")).unwrap();
    let to = dir.join("places.yfs");
    let work = Work {
        map: &map,
        places: None,
        shape: &shape(),
        made: 5,
    };
    let mut last = 0.0;
    let n = make_index(&work, &to, &Stop::new(), &mut |f| {
        assert!(f >= last && f <= 1.0);
        last = f;
    })
    .unwrap();
    assert!(n > 2000, "{n}");
    assert_eq!(last, 1.0);
    let index = Index::open(&[to]).unwrap();
    let first = |w: &str| index.find(&ask(w), &Stop::new()).near.first().map(|h| h.place.clone());
    let p = first("agrasen ki baoli").unwrap();
    assert!(p.name.contains("Agrasen"), "{p:?}");
    assert!(p.area.contains("New Delhi"), "{}", p.area);
    // A street with its name and lines, and a house in it.
    let s = first("janpath").unwrap();
    assert_eq!(kinds().about(s.kind).id, "street");
    let park = first("central park").unwrap();
    assert_eq!(kinds().about(park.kind).id, "park");
    let m: f64 = park.more("area").unwrap().parse().unwrap();
    assert!((10_000.0..90_000.0).contains(&m), "{m}");
    // Stations are not lost, and trees are no places.
    assert_eq!(kinds().about(first("rajiv chowk metro").unwrap().kind).id, "metro");
    let at = index.at(ME);
    assert!(!at.street.is_empty() && at.area == "Connaught Place", "{at:?}");
}

#[test]
fn world_and_map_give_each_place_once() {
    let dir = folder("pack2");
    let map = File::open(&file("cp.pmtiles")).unwrap();
    let alone = dir.join("alone.yfs");
    let of_map = Work {
        map: &map,
        places: None,
        shape: &shape(),
        made: 5,
    };
    make_index(&of_map, &alone, &Stop::new(), &mut |_| {}).unwrap();
    let index = Index::open(&[alone]).unwrap();
    let get = |w: &str| index.find(&ask(w), &Stop::new()).near[0].place.clone();
    let (baoli, wengers) = (get("agrasen ki baoli"), get("wengers"));
    // The world knows more about the first, and has the second only from Overture, a little beside.
    let mut a = Place::new("Agrasen ki Baoli", "sight", baoli.at);
    a.id = baoli.id;
    a.hours = "09:00-17:30".into();
    a.known = 0.6;
    let mut b = Place::new("Wengers Bakery", "bakery", crate::go(wengers.at, 40.0, 30.0));
    b.id = crate::search::other_id("w");
    b.phone = "+91 11 2332 4373".into();
    let mut c = Place::new("A New Cafe", "cafe", crate::go(ME, 10.0, 200.0));
    c.id = crate::search::other_id("c");
    let mut far = Place::new("Far Away", "cafe", (77.4, 28.6));
    far.id = crate::search::other_id("f");
    let mut raw = vec![];
    let mut w = Writer::new(&mut raw);
    for (cell, l) in by_cell(vec![a, b, c, far]) {
        w.put(cell, &l).unwrap();
    }
    let list = List::read(&w.finish(9).unwrap()).unwrap();
    let mut load = Load::begin(&dir.join("cells"), &list, &shape()).unwrap();
    for r in load.left() {
        load.give(r.start, &raw[r.start as usize..r.end as usize]).unwrap();
    }
    let to = dir.join("places.yfs");
    let work = Work {
        places: Some((&list, &load)),
        ..of_map
    };
    make_index(&work, &to, &Stop::new(), &mut |_| {}).unwrap();
    let index = Index::open(&[to]).unwrap();
    let all = |w: &str| index.find(&ask(w), &Stop::new()).near;
    let hit = &all("agrasen ki baoli")[0].place;
    assert_eq!((hit.hours.as_str(), hit.id), ("09:00-17:30", baoli.id));
    let near: Vec<_> = all("wengers")
        .into_iter()
        .filter(|h| metres(h.place.at, wengers.at) < 60.0 && h.place.name.starts_with("Wenger"))
        .collect();
    let w = near.iter().find(|h| h.place.id == wengers.id).unwrap();
    assert_eq!(w.place.phone, "+91 11 2332 4373");
    assert!(near.iter().all(|h| h.place.name != "Wengers Bakery"));
    assert_eq!(all("a new cafe")[0].place.name, "A New Cafe");
    assert!(all("far away").iter().all(|h| h.place.name != "Far Away"));
}

#[test]
fn stopping_leaves_nothing_behind() {
    let dir = folder("pack3");
    let map = File::open(&file("cp.pmtiles")).unwrap();
    let stop = Stop::new();
    let work = Work {
        map: &map,
        places: None,
        shape: &shape(),
        made: 5,
    };
    let s = stop.clone();
    let done = make_index(&work, &dir.join("places.yfs"), &stop, &mut |f| {
        if f > 0.05 {
            s.stop()
        }
    });
    assert_eq!(done, Err(crate::Error::Stopped));
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 0);
}
