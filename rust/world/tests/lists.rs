//! The lists beside OpenStreetMap and Overture: a zip file and rows made here, good ones and broken ones.
use arrow_array::builder::{ListBuilder, StringBuilder};
use arrow_array::{ArrayRef, Float64Array, RecordBatch, StringArray};
use std::io::Write;
use std::sync::Arc;
use yfgo_core::search::place::flag;
use yfgo_core::search::{kinds, osm_id, other_id, Place};
use yfgo_world::places::{join, Heap, Others, Views};
use yfgo_world::source::Far;
use yfgo_world::{foursquare, shops};

fn folder(name: &str) -> std::path::PathBuf {
    let p = std::env::temp_dir().join(format!("yfgo-lists-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&p);
    std::fs::create_dir_all(&p).unwrap();
    p
}

/// A zip file as a tool writes it. `large`: the numbers stand where those of files over 4 GB do.
fn zip(files: &[(&str, &str, bool)], large: bool) -> Vec<u8> {
    let (mut b, mut list) = (vec![], vec![]);
    for (name, text, packed) in files {
        let at = b.len() as u64;
        let body = if *packed {
            let mut z = flate2::write::DeflateEncoder::new(vec![], flate2::Compression::fast());
            z.write_all(text.as_bytes()).unwrap();
            z.finish().unwrap()
        } else {
            text.as_bytes().to_vec()
        };
        let how = if *packed { 8u16 } else { 0 };
        b.extend(b"PK\x03\x04\x14\0\0\0");
        b.extend(how.to_le_bytes());
        b.extend([0; 16]);
        b.extend((name.len() as u16).to_le_bytes());
        b.extend(4u16.to_le_bytes());
        b.extend(name.as_bytes());
        b.extend([9, 9, 0, 0]);
        b.extend(&body);
        let few = |v: u64| if large { u32::MAX } else { v as u32 }.to_le_bytes();
        list.extend(b"PK\x01\x02\x14\0\x14\0\0\0");
        list.extend(how.to_le_bytes());
        list.extend([0; 8]);
        list.extend(few(body.len() as u64));
        list.extend(few(text.len() as u64));
        list.extend((name.len() as u16).to_le_bytes());
        list.extend(if large { 28u16 } else { 0 }.to_le_bytes());
        list.extend([0; 10]);
        list.extend(few(at));
        list.extend(name.as_bytes());
        if large {
            list.extend([1, 0, 24, 0]);
            for v in [text.len() as u64, body.len() as u64, at] {
                list.extend(v.to_le_bytes());
            }
        }
    }
    let (from, long) = (b.len() as u64, list.len() as u64);
    b.extend(list);
    if large {
        b.extend(b"PK\x06\x06");
        b.extend(44u64.to_le_bytes());
        b.extend([0; 12]);
        for v in [files.len() as u64, files.len() as u64, long, from] {
            b.extend(v.to_le_bytes());
        }
    }
    b.extend(b"PK\x05\x06\0\0\0\0");
    b.extend([1, 0, 1, 0]);
    b.extend((long as u32).to_le_bytes());
    b.extend((from as u32).to_le_bytes());
    b.extend([0, 0]);
    b
}

const BANK: &str = r#"{"type":"FeatureCollection","features":[
{"type":"Feature","id":"a1","properties":{"@spider":"x","ref":"1","amenity":"bank","name":"Kotak Mahindra Bank","branch":"Connaught Place","addr:full":"1 Main Road","phone":"+91 11 5555","opening_hours":"Mo-Fr 10:00-16:00","website":"https://x.y/1"},"geometry":{"type":"Point","coordinates":[77.2172,28.6309]}},
{"type":"Feature","id":"a2","properties":{"amenity":"bank"},"geometry":{"type":"Point","coordinates":[77.3,28.6]}},
{"type":"Feature","id":"a3","properties":{"shop":"shoes","name":"Gone","end_date":"2024"},"geometry":{"type":"Point","coordinates":[77.3,28.6]}},
{"type":"Feature","id":"a4","properties":{"shop":"shoes","name":"No place"},"geometry":null},
{"type":"Feature","id":"a5","properties":{"highway":"street_lamp","name":"Lamp 7"},"geometry":{"type":"Point","coordinates":[77.3,28.6]}},
{"broken": [1, 2
]}
"#;

#[test]
fn a_zip_of_companies_is_read_from_its_place() {
    let dir = folder("zip");
    let files = [
        ("output/bank.geojson", BANK, true),
        ("output/again.geojson", BANK, false),
        ("output/notes.txt", BANK, true),
        ("output/none.geojson", "", false),
    ];
    for large in [false, true] {
        let f = dir.join(format!("{large}.zip"));
        std::fs::write(&f, zip(&files, large)).unwrap();
        let name = f.to_str().unwrap();
        assert_eq!(shops::inside(&Far::open(name).unwrap()).unwrap().len(), 4);
        let heap = Heap::new(&dir.join("heap"), 100).unwrap();
        // The bank with a name, in both files.
        assert_eq!(shops::read(name, 3, &heap).unwrap(), 2);
        let d = heap.close().unwrap();
        let l = heap.get('a', d[0]).unwrap();
        let p = &l[0];
        assert_eq!(
            (p.name.as_str(), p.hours.as_str()),
            ("Kotak Mahindra Bank", "Mo-Fr 10:00-16:00")
        );
        assert_eq!((p.street.as_str(), p.id), ("1 Main Road", other_id("a1")));
        assert_eq!(p.names[0].1, "Kotak Mahindra Bank Connaught Place");
        assert!(p.flags & flag::HOURS_OTHER > 0 && p.flags & flag::WEAK == 0);
        assert!(p.more("ref").is_none());
    }
}

#[test]
fn a_broken_zip_is_an_error_and_never_a_crash() {
    let dir = folder("broken");
    let good = zip(&[("output/bank.geojson", BANK, true)], true);
    let f = dir.join("x.zip");
    let mut seed = 7u64;
    let mut dice = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for k in 0..400 {
        let mut b = good.clone();
        if k % 2 == 0 {
            b.truncate(dice(good.len()));
        }
        for _ in 0..k % 5 {
            if !b.is_empty() {
                let i = dice(b.len());
                b[i] = dice(256) as u8;
            }
        }
        std::fs::write(&f, &b).unwrap();
        let heap = Heap::new(&dir.join("heap"), 100).unwrap();
        let _ = shops::read(f.to_str().unwrap(), 1, &heap);
    }
}

/// Number, name, east, north, phone, seen, closed, labels.
type Row<'a> = (
    &'a str,
    &'a str,
    f64,
    f64,
    &'a str,
    &'a str,
    Option<&'a str>,
    &'a [&'a str],
);

fn rows(l: &[Row]) -> RecordBatch {
    let text =
        |f: &dyn Fn(usize) -> Option<String>| -> ArrayRef { Arc::new((0..l.len()).map(f).collect::<StringArray>()) };
    let mut labels = ListBuilder::new(StringBuilder::new());
    for r in l {
        for x in r.7 {
            labels.values().append_value(x);
        }
        labels.append(!r.7.is_empty());
    }
    let some = |s: &str| Some(s.to_owned()).filter(|s| !s.is_empty());
    let same = |t: &'static str| text(&move |_| some(t));
    RecordBatch::try_from_iter([
        ("fsq_place_id", text(&|i| some(l[i].0))),
        ("name", text(&|i| some(l[i].1))),
        (
            "longitude",
            Arc::new(Float64Array::from_iter_values(l.iter().map(|r| r.2))) as ArrayRef,
        ),
        (
            "latitude",
            Arc::new(Float64Array::from_iter_values(l.iter().map(|r| r.3))) as ArrayRef,
        ),
        ("tel", text(&|i| some(l[i].4))),
        ("date_refreshed", text(&|i| some(l[i].5))),
        ("date_closed", text(&|i| l[i].6.map(String::from))),
        ("address", same("Main Road 1")),
        ("locality", same("New Delhi")),
        ("fsq_category_labels", Arc::new(labels.finish()) as ArrayRef),
    ])
    .unwrap()
}

const CAFE: &[&str] = &["Dining and Drinking > Cafe, Coffee, and Tea House > Café"];

#[test]
fn foursquare_gives_new_places_and_completes_old_ones() {
    let (new, old) = foursquare::places(&rows(&[
        ("1", "Blue Tokai", 77.2, 28.6, "+91 1", "2024-05-01", None, CAFE),
        ("2", "Old Cafe", 77.2, 28.6, "+91 2", "2012-05-01", None, CAFE),
        ("3", "Closed", 77.2, 28.6, "", "2024-05-01", Some("2024-06-01"), CAFE),
        (
            "4",
            "Somebody",
            77.2,
            28.6,
            "",
            "2024-05-01",
            None,
            &["Community and Government > Residential Building > Home (private)"],
        ),
        ("5", "Nowhere", 0.0, 0.0, "", "2024-05-01", None, CAFE),
        ("6", "Beyond", 200.0, 28.6, "", "2024-05-01", None, CAFE),
        ("7", "No kind", 77.2, 28.6, "", "2024-05-01", None, &[]),
    ]));
    let names = |l: &[Place]| l.iter().map(|p| p.name.clone()).collect::<Vec<_>>();
    assert_eq!(names(&new), ["Blue Tokai", "No kind"]);
    assert_eq!(names(&old), ["Old Cafe"]);
    assert_eq!(kinds().about(new[0].kind).id, "cafe");
    assert!(new.iter().all(|p| p.flags & flag::WEAK > 0));
}

#[test]
fn lists_that_agree_make_a_place_sure_and_old_ones_only_help() {
    let dir = folder("join");
    let v = dir.join("v.csv.gz");
    let mut z = flate2::write::GzEncoder::new(std::fs::File::create(&v).unwrap(), flate2::Compression::fast());
    z.write_all(b"Entity,QRank\nQ90,31000000\n").unwrap();
    z.finish().unwrap();
    let views = Views::read(&Far::open(v.to_str().unwrap()).unwrap()).unwrap();
    let place = |id: &str, name: &str, x: f64, weak: bool| Place {
        id: other_id(id),
        flags: if weak { flag::WEAK } else { 0 },
        ..Place::new(name, "cafe", (77.2 + x, 28.6))
    };
    let osm = Place {
        id: osm_id('n', 5),
        ..Place::new("Triveni Terrace Cafe", "cafe", (77.21, 28.6))
    };
    let l = join(
        vec![osm],
        Others {
            shops: vec![Place {
                hours: "24/7".into(),
                ..place("a", "Triveni Terrace Cafe", 0.0101, false)
            }],
            overture: vec![place("b", "Blue Tokai", 0.0, true), place("c", "Alone", 0.02, true)],
            foursquare: vec![place("d", "Blue Tokai", 0.0002, true)],
            old: vec![
                Place {
                    phone: "+91 11 7".into(),
                    ..place("e", "Alone", 0.02, true)
                },
                place("f", "Long gone", 0.05, true),
            ],
            ..Others::default()
        },
        &views,
    );
    let of = |n: &str| l.iter().find(|p| p.name == n);
    assert_eq!(l.len(), 3);
    let own = of("Triveni Terrace Cafe").unwrap();
    assert!(own.is_osm() && own.hours == "24/7" && own.flags & flag::HOURS_OTHER > 0);
    assert_eq!(of("Blue Tokai").unwrap().flags & flag::WEAK, 0, "two lists know it");
    let alone = of("Alone").unwrap();
    assert!(alone.flags & flag::WEAK > 0 && alone.phone == "+91 11 7");
    assert!(of("Long gone").is_none());
}

#[test]
fn what_has_another_name_in_another_list_is_still_once() {
    let d = folder("beside");
    let v = d.join("q.gz");
    let mut z = flate2::write::GzEncoder::new(std::fs::File::create(&v).unwrap(), flate2::Compression::fast());
    z.write_all(b"Entity,QRank\nQ7,9000\n").unwrap();
    z.finish().unwrap();
    let views = Views::read(&Far::open(v.to_str().unwrap()).unwrap()).unwrap();
    let at = |n: u64, name: &str, kind: &str, x: f64| Place {
        id: osm_id('n', n),
        ..Place::new(name, kind, (77.2 + x, 28.6))
    };
    let new = |id: &str, name: &str, kind: &str, x: f64| Place {
        id: other_id(id),
        ..Place::new(name, kind, (77.2 + x, 28.6))
    };
    let mut fort = at(3, "लाल क़िला", "fort", 0.1);
    fort.wikidata = "Q7".into();
    let l = join(
        vec![at(1, "Rampura", "village", 0.0), at(2, "", "charging", 0.05), fort],
        Others {
            names: vec![
                new("g1", "Rāmpura", "village", 0.03),
                new("g2", "Kheri", "village", 0.03),
            ],
            chargers: vec![
                Place {
                    more: vec![("socket:type2".into(), "2".into())],
                    ..new("c1", "Volt Mall", "charging", 0.0503)
                },
                new("c2", "Volt Park", "charging", 0.06),
            ],
            travel: vec![Place {
                wikidata: "Q7".into(),
                more: vec![("voyage".into(), "Go early.".into())],
                ..new("w1", "Red Fort", "sight", 0.105)
            }],
            ..Others::default()
        },
        &views,
    );
    assert_eq!(l.len(), 5, "{:?}", l.iter().map(|p| &p.name).collect::<Vec<_>>());
    let of = |n: u64| l.iter().find(|p| p.id == osm_id('n', n)).unwrap();
    assert_eq!(of(2).more("socket:type2"), Some("2"));
    assert_eq!(of(3).more("voyage"), Some("Go early."));
    assert!(of(3).names.iter().any(|n| n.1 == "Red Fort"));
}
