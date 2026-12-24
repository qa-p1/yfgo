//! The places of central Delhi from the prototype, and a small list of the wide world.
#![allow(dead_code, clippy::unwrap_used, clippy::expect_used)]
use std::path::PathBuf;
use std::sync::OnceLock;
use yfgo_core::search::{kinds, Builder, Index, Place, Street};
use yfgo_core::{Bounds, Point, Stop};

/// In Connaught Place.
pub const ME: Point = (77.21795, 28.63165);

pub fn data(name: &str) -> serde_json::Value {
    let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../prototype/source/data/");
    serde_json::from_slice(&std::fs::read(format!("{p}{name}")).unwrap()).unwrap()
}

pub fn view(at: Point, km: f64) -> Bounds {
    Bounds::around(at, km * 1000.0)
}

pub fn world() -> Vec<Place> {
    // Name, where, kind, lon, lat, how known: what the small world of the app says.
    [
        ("Delhi", "New York, USA", "town", -74.92, 42.28, 0.3),
        ("Delhi", "Louisiana, USA", "town", -91.49, 32.46, 0.25),
        ("Delhi", "Ontario, Canada", "town", -80.5, 42.85, 0.25),
        ("Lodi", "California, USA", "city", -121.27, 38.13, 0.4),
        ("Lodi", "Lombardy, Italy", "city", 9.5, 45.31, 0.45),
        ("Paris", "France", "city", 2.352, 48.857, 1.0),
        ("Paris", "Texas, USA", "city", -95.56, 33.66, 0.35),
        ("London", "United Kingdom", "city", -0.127, 51.507, 1.0),
        ("London", "Ontario, Canada", "city", -81.25, 42.98, 0.5),
        ("New York", "USA", "city", -74.006, 40.713, 1.0),
        ("Central Park", "New York, USA", "park", -73.966, 40.782, 0.85),
        ("Tokyo", "Japan", "city", 139.69, 35.69, 1.0),
        ("Dubai", "United Arab Emirates", "city", 55.27, 25.2, 0.95),
        ("Jaipur", "Rajasthan, India", "city", 75.787, 26.912, 0.9),
        ("Amber Fort", "Jaipur, Rajasthan", "fort", 75.8513, 26.9855, 0.72),
        ("Nahargarh Fort", "Jaipur, Rajasthan", "fort", 75.8155, 26.9374, 0.55),
        ("Jaigarh Fort", "Jaipur, Rajasthan", "fort", 75.8452, 26.9851, 0.5),
        ("Hawa Mahal", "Jaipur, Rajasthan", "sight", 75.8267, 26.9239, 0.75),
        ("Agra", "Uttar Pradesh, India", "city", 78.008, 27.177, 0.85),
        ("Taj Mahal", "Agra, Uttar Pradesh", "sight", 78.042, 27.175, 1.0),
        ("Amritsar", "Punjab, India", "city", 74.872, 31.634, 0.85),
        ("Mumbai", "Maharashtra, India", "city", 72.877, 19.076, 1.0),
        ("Goa", "India", "state", 74.124, 15.3, 0.9),
        ("Park", "Kansas, USA", "village", -100.36, 39.11, 0.1),
        ("Hyde Park", "London, United Kingdom", "park", -0.1657, 51.5073, 0.82),
        ("India Gate", "Rajasthan", "village", 73.1, 26.1, 0.05),
    ]
    .into_iter()
    .enumerate()
    .map(|(i, (n, area, kind, x, y, known))| Place {
        id: 1 << 44 | (900_000 + i as u64),
        area: area.into(),
        known,
        ..Place::new(n, kind, (x, y))
    })
    .chain([{
        let mut p = Place::new("Delhi", "city", (77.2273, 28.6517));
        p.id = 1 << 44 | 800_000;
        p.known = 1.0;
        p.names = vec![("hi".into(), "दिल्ली".into())];
        p
    }])
    .collect()
}

/// What QRank says about the famous ones.
fn known(name: &str) -> f32 {
    match name {
        "India Gate" => 0.76,
        "Red Fort" => 0.8,
        "Jama Masjid" => 0.68,
        "Lodhi Garden" | "Lodhi Gardens" => 0.58,
        "Humayun's Tomb" => 0.72,
        "Jantar Mantar" => 0.6,
        "Agrasen ki Baoli" => 0.55,
        "National Museum" => 0.55,
        "Purana Qila" => 0.55,
        "Gurudwara Bangla Sahib" => 0.6,
        "Khan Market" => 0.45,
        "Rajiv Chowk" => 0.4,
        "New Delhi" => 0.95,
        _ => 0.0,
    }
}

pub fn places() -> Vec<Place> {
    let mut out = vec![];
    let text = |v: &serde_json::Value| v.as_str().unwrap_or("").to_owned();
    for (i, r) in data("places.json").as_array().unwrap().iter().enumerate() {
        let kind = kinds().of_osm(&[r[1].as_str().unwrap()]);
        let mut p = Place {
            kind,
            ..Place::new(
                r[0].as_str().unwrap(),
                "place",
                (r[2].as_f64().unwrap(), r[3].as_f64().unwrap()),
            )
        };
        p.id = 1 << 44 | (i as u64 + 1);
        if r[4] != "" {
            p.names.push(("hi".into(), text(&r[4])));
        }
        p.known = known(&p.name).max(p.completeness());
        out.push(p);
    }
    for (i, r) in data("more.json").as_array().unwrap().iter().enumerate() {
        let name = text(&r[0]);
        let kind = match r[1].as_str().unwrap() {
            "coffee" => "cafe",
            "food" => "restaurant",
            "cash" if name.contains("ATM") => "atm",
            "cash" => "bank",
            "medicine" => "pharmacy",
            "doctor" => "clinic",
            "worship" => "worship",
            "stay" => "hotel",
            "drink" => "bar",
            "salon" => "hairdresser",
            "charge" => "charging",
            k => k,
        };
        let mut p = Place::new(&name, kind, (r[2].as_f64().unwrap(), r[3].as_f64().unwrap()));
        p.id = 1 << 63 | i as u64;
        p.known = 0.05;
        out.push(p);
    }
    for (i, (n, kind, x, y, hi)) in [
        ("New Delhi", "city", 77.2090, 28.6139, "नई दिल्ली"),
        ("Connaught Place", "suburb", 77.2197, 28.6322, "कनॉट प्लेस"),
        ("Paharganj", "suburb", 77.2126, 28.6447, "पहाड़गंज"),
        ("Daryaganj", "suburb", 77.2402, 28.6437, "दरियागंज"),
        ("Chanakyapuri", "suburb", 77.1862, 28.5936, "चाणक्यपुरी"),
        ("Karol Bagh", "suburb", 77.1901, 28.6514, "करोल बाग़"),
        ("Lodhi Colony", "suburb", 77.2226, 28.5846, "लोधी कॉलोनी"),
        ("Jor Bagh", "suburb", 77.2189, 28.5882, "जोर बाग़"),
        ("Old Delhi", "suburb", 77.2309, 28.6562, "पुरानी दिल्ली"),
    ]
    .into_iter()
    .enumerate()
    {
        let mut p = Place::new(n, kind, (x, y));
        p.id = 1 << 44 | (700_000 + i as u64);
        p.names.push(("hi".into(), hi.into()));
        p.known = known(n).max(0.3);
        out.push(p);
    }
    // Two of them with hours, as OpenStreetMap has them.
    for p in out.iter_mut() {
        match p.name.as_str() {
            "Wenger's" => p.hours = "Mo-Su 10:45-19:45".into(),
            "Starbucks" if (p.at.0 - 77.21771).abs() < 1e-6 => p.hours = "Mo-Su 09:00-10:00".into(),
            "Starbucks" => p.hours = "Mo-Su 08:00-23:00".into(),
            _ => {}
        }
    }
    out
}

fn build(name: &str, l: &[Place], streets: &[Street]) -> PathBuf {
    let d = std::env::temp_dir().join(format!("yfgo-delhi-{}", std::process::id()));
    std::fs::create_dir_all(&d).unwrap();
    let p = d.join(name);
    let mut b = Builder::new(&p).unwrap();
    l.iter().for_each(|x| b.put(x).unwrap());
    streets.iter().for_each(|s| b.street(s).unwrap());
    b.finish(1_766_000_000, &Stop::new()).unwrap();
    p
}

/// Delhi, with the small world behind it.
pub fn index() -> &'static Index {
    static INDEX: OnceLock<Index> = OnceLock::new();
    INDEX.get_or_init(|| {
        let janpath = Street {
            name: "Janpath".into(),
            names: vec![("hi".into(), "जनपथ".into())],
            lines: vec![vec![(77.21935, 28.6310), (77.2190, 28.6240), (77.2166, 28.6119)]],
            area: "Connaught Place".into(),
            houses: vec![("12".into(), (77.2191, 28.6275)), ("14A".into(), (77.2189, 28.6262))],
        };
        Index::open(&[
            build("delhi.yfs", &places(), &[janpath]),
            build("world.yfs", &world(), &[]),
        ])
        .unwrap()
    })
}
