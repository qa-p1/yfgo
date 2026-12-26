//! Every case under "Cases that are tests" in `docs/spec.md`, and the things that must always be true.
mod delhi;
use delhi::{index, view, ME};
use yfgo_core::search::words::plain;
use yfgo_core::search::{kinds, Address, Answer, Ask, Filter, Place, Yours};
use yfgo_core::{metres, Point, Stop};

/// 24 December 2026, 15:00 in Delhi.
const AFTERNOON: i64 = 20_811 * 86_400 + 9 * 3600 + 1800;

fn ask(words: &str) -> Ask {
    Ask {
        words: words.into(),
        me: Some(ME),
        view: view(ME, 3.0),
        when: AFTERNOON,
        ..Ask::default()
    }
}

fn find(words: &str) -> Answer {
    index().find(&ask(words), &Stop::new())
}

fn names(a: &Answer) -> Vec<String> {
    a.near.iter().map(|h| h.place.name.clone()).collect()
}

fn kind(p: &Place) -> &'static str {
    &kinds().about(p.kind).id
}

fn show(a: &Answer) -> String {
    let row = |h: &yfgo_core::search::Hit| {
        format!(
            "{} ({}, {:.0} m, {:.2}, +{}) {:?}",
            h.place.name,
            kind(&h.place),
            h.metres,
            h.why.score(),
            h.more.len(),
            h.why
        )
    };
    let l: Vec<String> = a.near.iter().map(row).collect();
    let f: Vec<String> = a.far.iter().map(row).collect();
    format!(
        "lead {:?}\nnear {}\nfar {}",
        a.lead.as_ref().map(row),
        l.join("\n     "),
        f.join("\n    ")
    )
}

#[test]
fn park_gives_five_parks_near_and_none_far() {
    let a = find("park");
    let near = a
        .near
        .iter()
        .take(5)
        .filter(|h| kind(&h.place) == "park" || kind(&h.place) == "garden")
        .count();
    assert!(
        near == 5 && a.near[..5].iter().all(|h| h.metres < 3_000.0),
        "{}",
        show(&a)
    );
    assert!(a.lead.is_none());
    assert!(
        a.near.iter().all(|h| h.metres < 150_000.0) && a.far.is_empty(),
        "{}",
        show(&a)
    );
}

#[test]
fn delhi_gives_the_city_and_then_its_stations() {
    let a = find("delhi");
    assert!(a.lead.is_none(), "{}", show(&a));
    assert_eq!(
        (names(&a)[0].as_str(), kind(&a.near[0].place)),
        ("Delhi", "city"),
        "{}",
        show(&a)
    );
    assert!(
        a.near[1..6].iter().any(|h| matches!(kind(&h.place), "metro" | "train")),
        "{}",
        show(&a)
    );
    // Those of the same name in America are there, but closed away.
    assert!(a.far.iter().all(|h| h.metres > 150_000.0) && a.far.len() >= 2);
}

#[test]
fn famous_names_far_away_lead_and_others_do_not() {
    for (w, area) in [("new york", "USA"), ("paris", "France"), ("Tokyo", "Japan")] {
        let a = find(w);
        assert_eq!(
            a.lead.as_ref().map(|l| l.place.area.as_str()),
            Some(area),
            "{w} {}",
            show(&a)
        );
    }
    let a = find("lodi");
    assert!(
        a.lead.is_none() && names(&a)[0].starts_with("Lodhi Garden"),
        "{}",
        show(&a)
    );
    assert!(a.far.iter().any(|h| h.place.name == "Lodi"));
    let a = find("central park");
    assert!(
        a.lead.is_none() && names(&a)[0] == "Rajiv Chowk Central Park",
        "{}",
        show(&a)
    );
    assert!(a.far.iter().any(|h| h.place.area == "New York, USA"));
}

#[test]
fn a_chain_is_one_row_with_the_nearest_open_one() {
    let a = find("starbucks");
    let l: Vec<_> = a.near.iter().filter(|h| h.place.name == "Starbucks").collect();
    assert!(
        l.len() == 1 && names(&a)[0] == "Starbucks" && l[0].more.len() >= 6,
        "{}",
        show(&a)
    );
    // The nearest, 60 m away, is closed at this hour. The next is open.
    assert!((l[0].place.at.0 - 77.22048).abs() < 1e-5, "{}", show(&a));
    // At half past nine in the morning the nearest is open.
    let morning = Ask {
        when: AFTERNOON - 5 * 3600 - 1800,
        ..ask("starbucks")
    };
    let a = index().find(&morning, &Stop::new());
    assert!((a.near[0].place.at.0 - 77.21771).abs() < 1e-5, "{}", show(&a));
}

#[test]
fn chai_gives_cafes_and_tea() {
    let a = find("chai");
    let l: Vec<_> = a.near.iter().take(8).map(|h| kind(&h.place)).collect();
    assert!(l.contains(&"cafe") && l.contains(&"tea"), "{}", show(&a));
    assert!(
        l.iter().filter(|k| **k == "cafe" || **k == "tea").count() >= 6,
        "{}",
        show(&a)
    );
    assert_eq!(kinds().about(a.kinds[0]).id, "tea");
}

#[test]
fn india_gate_in_every_way() {
    for w in [
        "india gate",
        "indai gate",
        "इंडिया गेट",
        "इण्डिया गेट",
        "INDIA GATE ",
        "india gat",
        "انڈیا گیٹ",
    ] {
        let a = find(w);
        assert_eq!(
            names(&a).first().map(|s| s.as_str()),
            Some("India Gate"),
            "{w}\n{}",
            show(&a)
        );
        assert!(a.near[0].metres < 3_000.0, "{w} {}", show(&a));
    }
}

#[test]
fn wrong_letters_and_beginnings() {
    for (w, want) in [
        ("conaught plase", "Connaught Place"),
        ("connaught", "Connaught Place"),
        ("wengers", "Wenger's"),
        ("agrasen ki baoli", "Agrasen ki Baoli"),
        ("humayuns tomb", "Humayun's Tomb"),
        ("jantar mntar", "Jantar Mantar"),
        ("red fort", "Red Fort"),
        ("कनॉट प्लेस", "Connaught Place"),
    ] {
        let a = find(w);
        assert!(names(&a)[0].starts_with(want), "{w}\n{}", show(&a));
    }
    assert!(names(&find("jan")).iter().take(5).any(|n| n.starts_with("Jan")));
}

#[test]
fn two_letters_give_chemists_and_chai() {
    let l: Vec<_> = find("ch").kinds.iter().map(|k| kinds().about(*k).id.clone()).collect();
    assert!(l.contains(&"pharmacy".into()) && l.contains(&"tea".into()), "{l:?}");
}

#[test]
fn everyday_words_work() {
    for (w, k) in [
        ("dawai", "pharmacy"),
        ("petrol pump", "fuel"),
        ("mandir", "temple"),
        ("atm", "atm"),
        ("hotel", "hotel"),
        ("museum", "museum"),
        ("toilet", "toilets"),
        ("metro", "metro"),
        ("पार्क", "park"),
    ] {
        let a = find(w);
        assert!(!a.near.is_empty(), "{w}");
        assert_eq!(kinds().about(a.kinds[0]).id, k, "{w}");
    }
}

#[test]
fn after_moving_the_map_it_searches_there() {
    let jaipur: Point = (75.80, 26.93);
    let a = index().find(
        &Ask {
            view: view(jaipur, 12.0),
            ..ask("fort")
        },
        &Stop::new(),
    );
    let l = names(&a);
    assert!(
        l.len() >= 3 && l[..3].iter().all(|n| n.ends_with("Fort")),
        "{}",
        show(&a)
    );
    assert!(metres(a.from, jaipur) < 2_000.0);
    // While the person is on the screen, the map's middle does not matter.
    let a = index().find(
        &Ask {
            view: view((77.23, 28.62), 5.0),
            ..ask("fort")
        },
        &Stop::new(),
    );
    assert_eq!(a.from, ME);
}

#[test]
fn the_same_place_of_two_files_comes_once() {
    let a = find("delhi");
    assert_eq!(
        a.near
            .iter()
            .filter(|h| h.place.name == "Delhi" && kind(&h.place) == "city")
            .count(),
        1
    );
    assert_eq!(find("india gate").far.len(), 1);
}

#[test]
fn an_own_word_comes_first() {
    let mum = Yours {
        name: "mum".into(),
        at: (77.2, 28.6),
        weight: 1.0,
        id: 0,
    };
    let gate = index().find(&ask("india gate"), &Stop::new()).near[0].place.clone();
    let good = Yours {
        name: "the good dosa".into(),
        at: gate.at,
        weight: 0.5,
        id: gate.id,
    };
    let yours = vec![mum, good];
    let a = index().find(
        &Ask {
            yours: yours.clone(),
            ..ask("mum")
        },
        &Stop::new(),
    );
    assert_eq!(names(&a)[0], "mum");
    let a = index().find(
        &Ask {
            yours,
            ..ask("good dosa")
        },
        &Stop::new(),
    );
    assert_eq!((names(&a)[0].as_str(), a.near[0].place.id), ("the good dosa", gate.id));
}

#[test]
fn what_is_saved_comes_up() {
    let before = find("central park");
    let other = before
        .near
        .iter()
        .find(|h| h.place.name == "Central Park")
        .unwrap()
        .place
        .clone();
    let y = Yours {
        id: other.id,
        at: other.at,
        weight: 1.0,
        ..Yours::default()
    };
    let a = index().find(
        &Ask {
            yours: vec![y],
            ..ask("central park")
        },
        &Stop::new(),
    );
    let score = |a: &Answer| {
        a.near
            .iter()
            .find(|h| h.place.id == other.id)
            .map(|h| h.why.score())
            .unwrap()
    };
    assert!(score(&a) > score(&before) + 0.08);
}

#[test]
fn filters_and_shapes() {
    let only = Filter {
        open: true,
        ..Filter::default()
    };
    let a = index().find(&Ask { only, ..ask("wengers") }, &Stop::new());
    assert_eq!(names(&a), ["Wenger's"]);
    let inside = yfgo_core::area::Shape::Circle {
        at: (77.2295, 28.6129),
        metres: 700.0,
    };
    let only = Filter {
        shape: Some(inside.clone()),
        ..Filter::default()
    };
    let a = index().find(&Ask { only, ..ask("park") }, &Stop::new());
    assert!(!a.near.is_empty() && a.near.iter().all(|h| inside.has(h.place.at)));
}

#[test]
fn near_gives_the_nearest_of_a_kind() {
    let k = kinds().named("cafe").unwrap();
    let l = index().near(ME, &[k], 5_000.0, 10);
    assert_eq!(l.len(), 10);
    let d: Vec<f64> = l.iter().map(|p| metres(ME, p.at)).collect();
    assert!(d.windows(2).all(|w| w[0] <= w[1]) && l.iter().all(|p| p.kind == k));
    // The same as a look at all of them.
    let mut all: Vec<f64> = delhi::places()
        .iter()
        .filter(|p| p.kind == k)
        .map(|p| metres(ME, p.at))
        .collect();
    all.sort_by(|a, b| a.total_cmp(b));
    assert!(d.iter().zip(&all).all(|(a, b)| (a - b).abs() < 0.2));
    assert!(index().near((0.0, 0.0), &[k], 5_000.0, 10).is_empty());
}

#[test]
fn an_address_in_words_and_back() {
    let a = index().at((77.2191, 28.62752));
    assert_eq!(
        (a.house.as_str(), a.street.as_str(), a.country.as_str()),
        ("12", "Janpath", "IN")
    );
    assert_eq!(a.line(), "12 Janpath, Connaught Place, New Delhi");
    let there = Address {
        house: "5".into(),
        street: "Hauptstraße".into(),
        country: "DE".into(),
        ..Address::default()
    };
    assert_eq!(
        (a.door().as_str(), there.door().as_str()),
        ("12 Janpath", "Hauptstraße 5")
    );
    let p = index().house("janpath", "14 a", ME).unwrap();
    assert!((p.at.0 - 77.2189).abs() < 1e-5 && p.name == "14A Janpath");
    assert!(index().house("janpath", "99", ME).is_none());
    assert_eq!(index().at((77.19, 28.70)).street, "");
}

#[test]
fn a_place_is_found_again_by_its_number() {
    let p = find("red fort").near[0].place.clone();
    assert_eq!(index().place(p.id, p.at).unwrap().name, p.name);
    assert!(index().place(12345, p.at).is_none());
}

#[test]
fn nothing_is_no_dead_end() {
    let a = find("zzzzqqqq");
    assert!(a.near.is_empty() && a.far.is_empty() && a.lead.is_none());
    for w in ["", "   ", "!!", "🍕", "a", "\u{0}", "ा", &"x".repeat(5000)] {
        find(w);
    }
}

#[test]
fn a_stopped_search_ends_at_once() {
    index();
    let s = Stop::new();
    s.stop();
    let t = std::time::Instant::now();
    let a = index().find(&ask("central"), &s);
    assert!(a.near.is_empty() && t.elapsed().as_millis() < 5);
}

#[test]
fn it_never_leads_with_another_country_for_words_that_are_here() {
    for p in delhi::places().iter().step_by(97) {
        if p.name.len() < 4 {
            continue;
        }
        let a = find(&p.name);
        assert!(a.lead.is_none(), "{} {}", p.name, show(&a));
        assert!(
            a.near.iter().take(6).any(|h| plain(&h.place.name) == plain(&p.name)),
            "{}\n{}",
            p.name,
            show(&a)
        );
    }
}

const GATE: Point = (77.2295, 28.6129);

#[test]
fn codes_and_links_open_the_same_place() {
    use yfgo_core::codes::{write, Form};
    let mut l = vec![
        "28.6129, 77.2295".to_owned(),
        "https://www.google.com/maps/place/India+Gate/@28.61,77.2,17z/data=!3d28.6129!4d77.2295".into(),
    ];
    l.extend(Form::ALL.iter().map(|f| write(GATE, *f)));
    for t in l {
        let a = find(&t);
        assert!(
            a.near.len() == 1 && metres(a.near[0].place.at, GATE) < 12.0,
            "{t} {}",
            show(&a)
        );
        assert_eq!(a.understood[0].what, "point");
        assert!(
            a.near[0].place.area.contains("New Delhi"),
            "{t} {}",
            a.near[0].place.area
        );
    }
    assert_eq!(
        find("https://maps.app.goo.gl/abc").link.as_deref(),
        Some("https://maps.app.goo.gl/abc")
    );
    assert_eq!(names(&find("geo:0,0?q=India+Gate"))[0], "India Gate");
}

#[test]
fn coffee_near_khan_market_ranks_from_there() {
    for w in [
        "coffee near khan market",
        "khan market ke paas coffee",
        "खान मार्केट के पास कॉफी",
    ] {
        let a = find(w);
        assert!(
            metres(a.from, (77.2265, 28.6001)) < 400.0,
            "{w} {:?} {}",
            a.from,
            show(&a)
        );
        assert!(
            a.near.len() > 3
                && a.near[..3]
                    .iter()
                    .all(|h| h.metres < 1_000.0 && matches!(kind(&h.place), "cafe" | "tea")),
            "{w} {}",
            show(&a)
        );
        assert!(
            a.understood.iter().any(|c| c.what == "near" && c.text == "Khan Market"),
            "{:?}",
            a.understood
        );
    }
}

#[test]
fn cafes_within_five_minutes_of_a_metro() {
    let a = find("cafes within 5 minutes walk of a metro");
    assert!(a.near.len() > 5, "{}", show(&a));
    for h in &a.near {
        let b = h.beside.as_ref().unwrap();
        assert!(b.metres <= 320.0 && (metres(b.at, h.place.at) - b.metres).abs() < 1.0);
        assert!(matches!(kind(&h.place), "cafe" | "tea"));
    }
    let what: Vec<_> = a.understood.iter().map(|c| c.what).collect();
    assert_eq!(what, ["kind", "near", "within"]);
    // Taken away one by one, there are more and more of them.
    let without = Ask {
        without: vec!["near".into()],
        ..ask("cafes within 5 minutes walk of a metro")
    };
    let b = index().find(&without, &Stop::new());
    assert!(
        b.near.iter().all(|h| h.metres <= 330.0) && b.understood.len() == 2,
        "{}",
        show(&b)
    );
    let without = Ask {
        without: vec!["near".into(), "within".into()],
        ..ask("cafes within 5 minutes walk of a metro")
    };
    assert!(index().find(&without, &Stop::new()).near.len() >= b.near.len());
}

#[test]
fn open_now_keeps_only_what_is_known_to_be_open() {
    let a = find("starbucks open now");
    assert_eq!(a.near.len(), 1, "{}", show(&a));
    assert!(a.near[0].more.len() < 8 && a.near[0].place.hours == "Mo-Su 08:00-23:00");
    assert!(find("starbucks open at 11:30 pm").near.is_empty());
}

#[test]
fn on_the_way_home() {
    let home = Yours {
        name: "home".into(),
        at: (77.2466, 28.5905),
        weight: 1.0,
        id: 0,
    };
    let a = index().find(
        &Ask {
            yours: vec![home.clone()],
            ..ask("pharmacy on my way home")
        },
        &Stop::new(),
    );
    assert_eq!(a.target, Some(home.at));
    let band = yfgo_core::area::Shape::Band {
        line: vec![ME, home.at],
        metres: 1_210.0,
        stops: vec![],
    };
    assert!(
        !a.near.is_empty()
            && a.near
                .iter()
                .all(|h| kind(&h.place) == "pharmacy" && band.has(h.place.at))
    );
    let a = index().find(
        &Ask {
            yours: vec![home],
            ..ask("home")
        },
        &Stop::new(),
    );
    assert_eq!((a.action, names(&a)[0].as_str()), ("home", "home"));
    assert_eq!(find("where did I park").action, "parked");
}

#[test]
fn pages_of_the_app_are_found_too() {
    let pages = vec![
        ("offline".to_owned(), "Offline maps, download, save area".to_owned()),
        ("measure".to_owned(), "Measure, distance".to_owned()),
    ];
    let of = |w: &str| {
        index()
            .find(
                &Ask {
                    pages: pages.clone(),
                    ..ask(w)
                },
                &Stop::new(),
            )
            .pages
    };
    assert_eq!(of("offline maps"), ["offline"]);
    assert_eq!(of("measure"), ["measure"]);
    assert!(of("khan market").is_empty());
}

#[test]
fn addresses_as_people_write_them() {
    for (t, want) in [
        ("12 janpath", "12 Janpath"),
        ("Janpath 12", "12 Janpath"),
        (
            "Shop 5, 2nd floor, 12 Janpath, Connaught Place, New Delhi 110001",
            "12 Janpath",
        ),
        ("Shop no 12, 2nd floor, opposite Wenger's", "Wenger's"),
        ("Flat 3, near Jantar Mantar", "Jantar Mantar"),
        ("Wenger's, Connaught Place, New Delhi", "Wenger's"),
    ] {
        let a = find(t);
        assert!(
            names(&a).first().is_some_and(|n| n.starts_with(want)),
            "{t}\n{}",
            show(&a)
        );
    }
}

#[test]
fn in_another_city() {
    let a = find("fort in jaipur");
    assert!(
        a.near.len() == 3 && metres(a.from, (75.787, 26.912)) < 100.0,
        "{}",
        show(&a)
    );
    // What cannot be found is searched as it is written.
    let a = find("coffee near xyzzyqwerty");
    assert!(a.understood.is_empty());
}

#[test]
fn a_name_that_sounds_like_a_sentence_is_a_name() {
    let l = [
        Place::new("Food in the City", "restaurant", ME),
        Place::new("Bar at the Top", "bar", ME),
        Place::new("Open House", "cafe", ME),
    ];
    let d = std::env::temp_dir().join(format!("yfgo-names-{}.yfs", std::process::id()));
    let mut b = yfgo_core::search::Builder::new(&d).unwrap();
    l.iter().for_each(|p| b.put(p).unwrap());
    b.finish(0, &Stop::new()).unwrap();
    let i = yfgo_core::search::Index::open(&[d]).unwrap();
    for p in &l {
        let a = i.find(&ask(&p.name), &Stop::new());
        assert!(
            a.understood.is_empty() && a.near[0].place.name == p.name,
            "{}",
            show(&a)
        );
    }
}

#[test]
fn of_two_entries_of_one_place_the_better_known_stays() {
    let gate = |known: f32, at: Point, id: u64| Place {
        known,
        id,
        ..Place::new("India Gate", "sight", at)
    };
    let mut near = gate(0.1, (ME.0 + 0.001, ME.1), 7);
    near.phone = "+91 11 2336 5358".into();
    let files: Vec<_> = [near, gate(0.76, (ME.0 + 0.0014, ME.1), 8)]
        .iter()
        .enumerate()
        .map(|(n, p)| {
            let d = std::env::temp_dir().join(format!("yfgo-two-{n}-{}.yfs", std::process::id()));
            let mut b = yfgo_core::search::Builder::new(&d).unwrap();
            b.put(p).unwrap();
            b.finish(0, &Stop::new()).unwrap();
            d
        })
        .collect();
    let l = yfgo_core::search::Index::open(&files).unwrap().near(ME, &[], 1000.0, 5);
    assert_eq!(l.len(), 1);
    assert!(
        (l[0].known - 0.76).abs() < 0.01 && l[0].id == 8 && l[0].phone.starts_with("+91"),
        "{l:?}"
    );
}

#[test]
fn the_map_shows_sure_shops_first_and_the_others_when_it_is_close() {
    use yfgo_core::search::{other_id, place::flag};
    let shop = |n: usize, weak: bool, phone: bool| Place {
        id: other_id(&format!("shop {n}")),
        flags: if weak { flag::WEAK } else { 0 },
        known: if phone { 0.05 } else { 0.0 },
        ..Place::new(
            &format!("Shop {}", ["Asha", "Balaji", "Chandra", "Deepak", "Ekta"][n]),
            "clothes",
            (ME.0 + n as f64 * 0.002, ME.1),
        )
    };
    let l = [
        shop(0, false, true),
        shop(1, true, true),
        shop(2, true, false),
        // The map has those of OpenStreetMap itself.
        Place {
            id: 5,
            ..shop(3, false, true)
        },
        Place {
            name: "_x_".into(),
            ..shop(4, false, true)
        },
    ];
    let d = std::env::temp_dir().join(format!("yfgo-map-{}.yfs", std::process::id()));
    let mut b = yfgo_core::search::Builder::new(&d).unwrap();
    l.iter().for_each(|p| b.put(p).unwrap());
    b.finish(0, &Stop::new()).unwrap();
    let i = yfgo_core::search::Index::open(&[d]).unwrap();
    let on = |zoom: f64| -> Vec<String> {
        i.on_map(view(ME, 1.0), zoom, &[], 100)
            .into_iter()
            .map(|p| p.name)
            .collect()
    };
    assert!(on(14.0).is_empty());
    assert_eq!(on(15.0), ["Shop Asha"]);
    assert_eq!(on(16.0), ["Shop Asha", "Shop Balaji"]);
    assert_eq!(on(17.0).len(), 3);
    let hide = [kinds().named("clothes").unwrap()];
    assert!(i.on_map(view(ME, 1.0), 17.0, &hide, 100).is_empty());
}
