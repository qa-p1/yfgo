use super::*;
use crate::go;
use crate::matching::tests::{drive, Dice};
use crate::route::tests::delhi::{one, roads, HERE, TOMB};
use crate::route::tests::town::{Folder, Town};
use crate::route::{Names, Roads, StreetFacts, Trip, Wish};
use crate::Stop;
use std::sync::Arc;

const FOLDER: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/talk");

fn talk(language: &str) -> Talk {
    Talk::load(&std::fs::read_to_string(format!("{FOLDER}/{language}.json")).unwrap()).unwrap()
}

fn holes(t: &str) -> Vec<String> {
    let mut l: Vec<String> = t
        .split('{')
        .skip(1)
        .map(|p| p.split('}').next().unwrap().to_string())
        .collect();
    l.sort();
    l
}

#[test]
fn every_language_has_every_sentence() {
    let en = talk("en");
    let mut n = 0;
    for f in std::fs::read_dir(FOLDER).unwrap() {
        let p = f.unwrap().path();
        let code = p.file_stem().unwrap().to_str().unwrap().to_string();
        let t = talk(&code);
        assert_eq!(t.language, code);
        assert!(!t.name.is_empty());
        assert_eq!(t.words.len(), WORDS.len(), "{code} has words that nobody uses");
        for w in WORDS {
            assert_eq!(holes(t.word(w)), holes(en.word(w)), "{code} {w}");
        }
        assert!(t.exits.iter().all(|x| !x.contains(['{', ','])), "{code}");
        for m in [1.0, 2.0, 5.0, 11.0, 21.0, 300.0, 1500.0, 2000.0, 12_000.0] {
            for u in [Units::Metres, Units::Yards, Units::Feet] {
                let d = t.distance(m, u);
                assert!(!d.contains('{') && d.chars().any(|c| c.is_numeric()), "{code} {d}");
            }
        }
        n += 1;
    }
    assert!(n >= 24, "{n}");
}

#[test]
fn distances_as_somebody_says_them() {
    let (en, ru, pl, de) = (talk("en"), talk("ru"), talk("pl"), talk("de"));
    assert_eq!(en.distance(313.0, Units::Metres), "300 metres");
    assert_eq!(en.distance(1540.0, Units::Metres), "1.5 kilometres");
    assert_eq!(en.distance(960.0, Units::Metres), "1 kilometre");
    assert_eq!(en.distance(37.0, Units::Yards), "40 yards");
    assert_eq!(en.distance(1609.0, Units::Yards), "1 mile");
    assert_eq!(en.distance(100.0, Units::Feet), "350 feet");
    assert_eq!(de.distance(1540.0, Units::Metres), "1,5 Kilometern");
    assert_eq!(ru.distance(2000.0, Units::Metres), "2 километра");
    assert_eq!(ru.distance(5000.0, Units::Metres), "5 километров");
    assert_eq!(ru.distance(21_000.0, Units::Metres), "21 километр");
    assert_eq!(pl.distance(22_000.0, Units::Metres), "22 kilometry");
    assert_eq!(pl.distance(12_000.0, Units::Metres), "12 kilometrów");
}

#[test]
fn a_name_with_a_hole_in_it_stays_a_name() {
    let en = talk("en");
    let s = Step {
        act: Act::Left,
        at: 0,
        metres: 0.0,
        seconds: 0.0,
        angle: -90.0,
        name: "{act} {street} Road".into(),
        number: String::new(),
        toward: String::new(),
        exit: 0,
        lanes: vec![],
        side: 0,
    };
    assert_eq!(en.act(&s, None, false), "turn left onto {act} {street} Road");
}

#[test]
fn broken_words_are_not_taken() {
    assert!(Talk::load("{").is_err());
    let text = std::fs::read_to_string(format!("{FOLDER}/en.json")).unwrap();
    assert!(Talk::load(&text.replace("\"u_turn\"", "\"u_tern\"")).is_err());
}

/// Every word of a drive, with the second it was said and the metres that were done.
fn play(g: &mut Guide, fixes: &[Fix]) -> Vec<(f64, f64, Say)> {
    let mut out = vec![];
    for f in fixes {
        let n = g.at(*f);
        assert!(!n.off_way, "off the way at {} m", n.gone);
        if let Some(s) = n.say {
            out.push((f.when - fixes[0].when, n.gone, s));
        }
    }
    out
}

struct Book;
impl Names for Book {
    fn street(&self, a: Point, b: Point) -> Option<StreetFacts> {
        let east = (a.1 - b.1).abs() < (a.0 - b.0).abs();
        Some(StreetFacts {
            name: if east { "Long Row" } else { "Hill Lane" }.into(),
            lanes: if east { "left|through|through;right" } else { "" }.into(),
            ..Default::default()
        })
    }
}

/// 2 km east, left, 600 m north, right after 70 m again, and 500 m east.
fn corner(name: &str) -> (Folder, Roads, Found) {
    let dir = Folder::new(name);
    let mut t = Town::default();
    let road: &[(&str, &str)] = &[("highway", "primary"), ("maxspeed", "60")];
    let p = [
        (77.0, 28.0),
        (77.02, 28.0),
        (77.02, 28.0054),
        (77.0207, 28.0054),
        (77.0207, 28.012),
    ];
    t.node((77.01, 28.0), 200.0, &[("highway", "speed_camera")]);
    t.street(&[p[0], (77.01, 28.0)], road);
    t.street(&[(77.01, 28.0), p[1]], road);
    t.street(&[p[1], (77.03, 28.0)], road);
    t.street(&[p[1], p[2]], road);
    t.street(&[p[2], (77.02, 28.01)], road);
    t.street(&[p[2], p[3]], road);
    t.street(&[p[3], (77.03, 28.0054)], road);
    t.street(&[p[3], p[4]], road);
    t.write(&dir.0);
    let mut r = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
    r.know(Some(Arc::new(Book)), None);
    let mut trip = Trip::new(&[(77.0005, 28.0), (77.0208, 28.0115)], By::Car, Wish::Fast);
    trip.extra.most = 1;
    let f = r.ways(&trip, &Stop::new()).unwrap().remove(0);
    (dir, r, f)
}

#[test]
fn every_word_of_a_drive_and_when() {
    let (_d, _r, f) = corner("words");
    let acts: Vec<Act> = f.steps.iter().map(|s| s.act).collect();
    assert_eq!(acts, [Act::Start, Act::Left, Act::Right, Act::Left, Act::Arrive]);
    let (fixes, _) = drive(&f, 1.0, 0.0, 1);
    let mut g = Guide::new(f.clone(), &talk("en"));
    let said = play(&mut g, &fixes);
    let text: Vec<&str> = said.iter().map(|s| s.2.text.as_str()).collect();
    let speed = f.pieces[0].metres / f.pieces[0].seconds;
    for s in &said {
        println!("{:>4.0} s {:>5.0} m  {}", s.0, s.1, s.2.text);
    }
    assert_eq!(text[0], "Head east on Long Row");
    assert_eq!(text[1], "Speed camera ahead, the limit is 60");
    // Once with everything in it, and once in few words right before the turn.
    let at = |i: usize| (f.steps[1].metres - said[i].1) / speed;
    assert!(
        text[2].starts_with("In ") && text[2].ends_with(" metres, turn left onto Hill Lane"),
        "{}",
        text[2]
    );
    assert!((20.0..25.5).contains(&at(2)), "{}", at(2));
    assert_eq!(
        (text[3], said[3].2.kind, said[3].2.knock),
        ("Turn left", SayKind::Now, Some(Knock::Left))
    );
    assert!((3.0..5.0).contains(&at(3)), "{}", at(3));
    // Two turns 70 m apart are told together.
    assert!(
        text.iter()
            .any(|t| t.to_lowercase().contains("turn right, then turn left")),
        "{text:?}"
    );
    assert_eq!(
        text[text.len() - 1],
        "You have arrived, your destination is on the right"
    );
    // Never two sentences within two seconds.
    assert!(said.windows(2).all(|w| w[1].0 - w[0].0 >= 2.0));
}

#[test]
fn thirty_drives_say_each_turn_in_time_and_not_too_often() {
    let mut r = roads();
    let places = [
        HERE,
        TOMB,
        (77.2295, 28.6129),
        (77.241, 28.612),
        (77.205, 28.612),
        (77.215, 28.600),
        (77.237, 28.632),
    ];
    let mut n = 0;
    for (i, &a) in places.iter().enumerate() {
        for (j, &b) in places.iter().enumerate() {
            if i == j || (i + 2 * j) % 3 == 0 {
                continue;
            }
            let by = [By::Car, By::Motorbike, By::Bike, By::Walk][(i + j) % 4];
            let f = one(&mut r, a, b, by, Wish::Fast);
            let every = if by == By::Walk { 2.0 } else { 1.0 };
            let (fixes, _) = drive(&f, every, 3.0, (i * 7 + j) as u64);
            let mut g = Guide::new(f.clone(), &talk("en"));
            let mut last = 0.0;
            let mut words: Vec<(f64, Now)> = vec![];
            for x in &fixes {
                let now = g.at(*x);
                assert!(!now.off_way, "{by:?} {i} {j}: off the way at {:.0} m", now.gone);
                assert!(
                    now.gone >= last - 45.0,
                    "{by:?} {i} {j}: back from {last} to {}",
                    now.gone
                );
                last = now.gone;
                if now.say.is_some() {
                    words.push((x.when, now));
                }
            }
            assert!(
                g.state.arrived,
                "{by:?} {i} {j} did not arrive, {last} of {}",
                g.whole()
            );
            // Not more than twice for a turn, on a fast road three times, and never two at once.
            for k in 0..f.steps.len() {
                let turn = |w: &&(f64, Now)| {
                    let kind = w.1.say.as_ref().unwrap().kind;
                    w.1.turn.index == k && matches!(kind, SayKind::Early | SayKind::Soon | SayKind::Now)
                };
                assert!(words.iter().filter(turn).count() <= 3);
            }
            assert!(words.windows(2).all(|w| w[1].0 - w[0].0 >= 2.0), "{by:?} {i} {j}");
            // Every real turn is told before it, on its own or with the one before.
            for (k, s) in f.steps.iter().enumerate() {
                let real = s.act.is_left() || s.act.is_right() || matches!(s.act, Act::Roundabout | Act::UTurn);
                if !real || s.metres < 5.0 {
                    continue;
                }
                let own = words
                    .iter()
                    .any(|w| w.1.turn.index == k && w.1.say.as_ref().unwrap().kind != SayKind::Alert);
                let with = words.iter().any(|w| {
                    w.1.then.as_ref().is_some_and(|t| t.index == k)
                        && w.1.say.as_ref().unwrap().text.contains(", then ")
                });
                assert!(
                    own || with,
                    "{by:?} {i} {j}: nobody told of step {k} {:?} at {:.0} m",
                    s.act,
                    s.metres
                );
            }
            n += 1;
        }
    }
    assert!(n >= 28, "{n}");
}

#[test]
fn what_comes_is_known_before_it_is_said() {
    let (_d, _r, f) = corner("coming");
    let (fixes, _) = drive(&f, 1.0, 0.0, 1);
    let mut g = Guide::new(f, &talk("en"));
    let (mut ready, mut hits, mut n) = (vec![], 0, 0);
    for x in &fixes {
        let before = g.save().unwrap();
        let next = g.coming(3);
        assert_eq!(before, g.save().unwrap(), "looking ahead changes nothing");
        ready.extend(next);
        if let Some(s) = g.at(*x).say {
            n += 1;
            hits += ready.contains(&s.text) as usize;
        }
    }
    assert!(n >= 6 && hits + 2 >= n, "{hits} of {n}");
}

#[test]
fn an_exit_is_counted_like_people_do() {
    let en = talk("en");
    assert_eq!(en.exit(3), "take the third exit");
    assert_eq!(en.exit(11), "take the 11 exit");
    assert_eq!(talk("hi").exit(2), "दूसरा निकास लें");
}

#[test]
fn a_wrong_turn_is_seen_and_the_new_way_goes_on() {
    let (_d, mut r, f) = corner("wrong");
    let (fixes, _) = drive(&f, 1.0, 2.0, 3);
    let mut g = Guide::new(f.clone(), &talk("en"));
    let turn = f.steps[1].metres;
    let mut missed = None;
    // Straight on at the corner instead of left.
    let mut m = 0.0;
    for x in &fixes {
        let now = g.at(*x);
        m = now.gone;
        if turn - m < 15.0 {
            break;
        }
    }
    let start = g.state.when;
    for i in 1..30 {
        let at = go((77.02, 28.0), 90.0, i as f64 * 14.0);
        let fix = Fix {
            at,
            when: start + i as f64,
            off: 4.0,
            speed: 14.0,
            heading: 90.0,
        };
        let now = g.at(fix);
        if now.off_way {
            assert_eq!(now.say.as_ref().unwrap().text, "Finding a new route");
            missed = Some((i, fix));
            break;
        }
    }
    let (after, fix) = missed.expect("the wrong turn was not seen");
    assert!(after <= 6, "seen only after {after} s");
    assert!(m > 0.0);
    // Told once and not again and again.
    assert!(g
        .at(Fix {
            when: fix.when + 1.0,
            ..fix
        })
        .say
        .is_none());
    let new = r
        .again_at(fix.at, fix.heading, &f, g.state().gone, &Stop::new())
        .unwrap();
    g.new_way(new);
    let now = g.at(Fix {
        when: fix.when + 2.0,
        ..fix
    });
    assert!(!now.off_way && now.left > 500.0);
}

#[test]
fn a_street_beside_the_way_is_noticed_through_matching() {
    let (_d, _r, f) = corner("beside");
    let (fixes, _) = drive(&f, 1.0, 0.0, 3);
    let mut g = Guide::new(f, &talk("en"));
    let mut seen = false;
    for (i, x) in fixes.iter().enumerate().take(70) {
        // 12 m beside the way, on a street of its own.
        let beside = i > 40;
        let fix = Fix {
            at: if beside { go(x.at, 0.0, 12.0) } else { x.at },
            ..*x
        };
        let on = On {
            at: fix.at,
            off: 1.0,
            heading: 90.0,
            kind: crate::route::Kind::Residential,
            limit: 0,
            bridge: false,
            tunnel: false,
            from: (77.0, 28.000_1),
            to: (77.02, 28.000_1),
        };
        seen |= g.at_with(fix, beside.then_some(&on)).off_way;
        assert!(!seen || i > 41);
    }
    assert!(seen);
}

#[test]
fn a_killed_app_goes_on_where_it_was() {
    let (_d, _r, f) = corner("killed");
    let (fixes, _) = drive(&f, 1.0, 2.0, 8);
    let words = talk("hi");
    let mut whole = Guide::new(f.clone(), &words);
    let mut parts = Guide::new(f, &words);
    for (i, x) in fixes.iter().enumerate() {
        if i % 17 == 5 {
            // Closed and opened again, from the text that was written.
            let text = parts.save().unwrap();
            parts = Guide::load(&text, &words).unwrap();
        }
        if i % 29 == 7 {
            // The same from the small state beside the way.
            let state: State = serde_json::from_str(&serde_json::to_string(parts.state()).unwrap()).unwrap();
            parts = Guide::resume(parts.way().clone(), &words, state);
        }
        let (a, b) = (whole.at(*x), parts.at(*x));
        assert_eq!(
            (a.say, a.turn.index, a.leg, a.arrive),
            (b.say, b.turn.index, b.leg, b.arrive),
            "at {i}"
        );
        assert!((a.gone - b.gone).abs() < 1e-3 && (a.left - b.left).abs() < 1e-3);
    }
    for bad in ["", "{}", "[1,2]", "[{},{}]"] {
        assert!(Guide::load(bad, &words).is_err());
    }
    let text = parts.save().unwrap();
    assert!(Guide::load(&text.replace("\"at\":", "\"at\":9"), &words).is_err());
}

#[test]
fn a_tunnel_carries_on_with_the_last_speed() {
    let dir = Folder::new("tunnel");
    let mut t = Town::default();
    let p = [(77.0, 28.0), (77.01, 28.0), (77.03, 28.0), (77.04, 28.0)];
    let road: &[(&str, &str)] = &[("highway", "trunk"), ("maxspeed", "70")];
    t.street(&[p[0], p[1]], road);
    t.street(
        &[p[1], p[2]],
        &[("highway", "trunk"), ("maxspeed", "70"), ("tunnel", "yes")],
    );
    t.street(&[p[2], p[3]], road);
    t.write(&dir.0);
    let mut r = Roads::open(std::slice::from_ref(&dir.0)).unwrap();
    let f = one(&mut r, p[0], p[3], By::Car, Wish::Fast);
    let (fixes, truth) = drive(&f, 1.0, 0.0, 1);
    let mut g = Guide::new(f, &talk("en"));
    let mut far: f64 = 0.0;
    for (x, p) in fixes.iter().zip(&truth) {
        let now = if (77.01..77.03).contains(&p.0) {
            g.tick(x.when)
        } else {
            g.at(*x)
        };
        assert_eq!(now.guessed, (77.01..77.03).contains(&p.0));
        assert!(!now.off_way);
        far = far.max(metres(now.on, *p));
    }
    assert!(far < 90.0, "{far} m from the true place");
    // Without a tunnel nobody is moved for long.
    let mut g = Guide::new(g.way.clone(), &talk("en"));
    for x in fixes.iter().take(10) {
        g.at(*x);
    }
    let a = g.tick(fixes[9].when + 4.0).gone;
    let b = g.tick(fixes[9].when + 100.0).gone;
    assert!(b - a < 5.0, "{a} {b}");
}

#[test]
fn a_jump_of_200_metres_does_not_move_the_person() {
    let (_d, _r, f) = corner("jump");
    let (mut fixes, truth) = drive(&f, 1.0, 1.0, 2);
    for i in [30, 31, 60, 90] {
        fixes[i].at = go(fixes[i].at, 10.0, 200.0);
    }
    let mut g = Guide::new(f, &talk("en"));
    for (x, p) in fixes.iter().zip(&truth) {
        let now = g.at(*x);
        assert!(!now.off_way);
        assert!(metres(now.on, *p) < 60.0);
    }
}

#[test]
fn standing_at_lights_is_quiet() {
    let (_d, _r, f) = corner("lights");
    let (fixes, _) = drive(&f, 1.0, 0.0, 2);
    let mut g = Guide::new(f, &talk("en"));
    for x in &fixes[..60] {
        g.at(*x);
    }
    let mut d = Dice(1);
    let before = g.state.gone;
    let arrive = g.at(fixes[60]).arrive;
    let mut last = arrive;
    for i in 0..60 {
        let now = g.at(Fix {
            at: go(fixes[60].at, d.roll() * 360.0, d.roll() * 8.0),
            when: fixes[60].when + 1.0 + i as f64,
            speed: 0.1,
            heading: -1.0,
            ..fixes[60]
        });
        assert!(!now.off_way && (now.gone - before).abs() < 45.0);
        assert!(i < 12 || now.say.is_none(), "{:?}", now.say);
        last = now.arrive;
    }
    assert!(
        (40..160).contains(&(last - arrive)),
        "a minute at lights moves the arrival by a minute: {}",
        last - arrive
    );
}

#[test]
fn speaks_less_and_not_at_all() {
    let (_d, _r, f) = corner("less");
    let (fixes, _) = drive(&f, 1.0, 0.0, 1);
    let count = |level, country: &str| {
        let mut g = Guide::new(f.clone(), &talk("en"));
        g.set(Ways {
            level,
            country: country.into(),
            ..Default::default()
        });
        play(&mut g, &fixes)
    };
    let (all, less, alerts) = (
        count(Level::All, "IN"),
        count(Level::Less, "IN"),
        count(Level::Alerts, "IN"),
    );
    assert!(all.len() > less.len() && less.len() > alerts.len());
    assert!(alerts.iter().all(|s| s.2.kind == SayKind::Alert) && alerts.len() == 1);
    assert!(count(Level::Nothing, "IN").is_empty());
    // No word of cameras where the law forbids it.
    assert!(count(Level::Alerts, "DE").is_empty());
}

#[test]
fn limits_lanes_and_what_is_ahead() {
    let (_d, _r, mut f) = corner("limits");
    let (fixes, _) = drive(&f, 1.0, 0.0, 1);
    let mut g = Guide::new(f.clone(), &talk("en"));
    let (mut lanes, mut camera) = (0, 0);
    for x in &fixes {
        let mut fast = *x;
        fast.speed = 21.0;
        let now = g.at(fast);
        assert_eq!((now.limit, now.limit_is_usual, now.too_fast), (Some(60), false, true));
        lanes += !now.lanes.is_empty() as u32;
        camera += now
            .ahead
            .iter()
            .any(|a| a.kind == AlertKind::Camera && a.metres < 800.0) as u32;
        if now.turn.index == 1 && !now.lanes.is_empty() {
            assert_eq!(
                now.lanes.iter().map(|l| l.good).collect::<Vec<_>>(),
                [true, false, false]
            );
        }
    }
    assert!(lanes > 5 && camera > 20);
    // Without a sign it is the usual limit of the country, and it says so.
    f.pieces.iter_mut().for_each(|p| p.limit = 0);
    let mut g = Guide::new(f, &talk("en"));
    g.set(Ways {
        country: "IN".into(),
        ..Default::default()
    });
    let now = g.at(fixes[5]);
    assert_eq!((now.limit, now.limit_is_usual), (Some(70), true));
}

#[test]
fn landmarks_are_said_the_way_people_do() {
    let (_d, _r, f) = corner("landmark");
    let (fixes, _) = drive(&f, 1.0, 0.0, 1);
    let turn = f.line[f.steps[1].at as usize];
    let said = |at: Point, name: &str| {
        let mut g = Guide::new(f.clone(), &talk("en"));
        g.landmarks(&|p, m| {
            let mark = Mark {
                name: name.into(),
                at,
                known: 0.8,
            };
            if metres(p, at) < m {
                vec![mark]
            } else {
                vec![]
            }
        });
        play(&mut g, &fixes)
            .into_iter()
            .map(|s| s.2.text)
            .find(|t| t.contains("turn left"))
            .unwrap()
    };
    let after = said(go(go(turn, 270.0, 50.0), 0.0, 15.0), "Hanuman Mandir");
    assert!(after.contains("turn left after Hanuman Mandir"), "{after}");
    let at = said(go(turn, 315.0, 20.0), "Odeon");
    assert!(at.contains("turn left at Odeon"), "{at}");
    let before = said(go(turn, 90.0, 60.0), "Petrol pump");
    assert!(before.contains("turn left before Petrol pump"), "{before}");
    // A name nobody can say in time is not used.
    let long = said(go(turn, 315.0, 20.0), "The Very Long Name Of A Shop");
    assert!(long.contains("onto Hill Lane"), "{long}");
}

#[test]
fn stops_on_the_way_are_told_and_silent_ones_are_not() {
    let mut r = roads();
    let mid = (77.2295, 28.6129);
    for silent in [false, true] {
        let mut t = Trip::new(&[HERE, mid, TOMB], By::Car, Wish::Fast);
        t.extra.silent = vec![false, silent, false];
        let f = r.ways(&t, &Stop::new()).unwrap().remove(0);
        let (fixes, _) = drive(&f, 1.0, 2.0, 4);
        let mut g = Guide::new(f, &talk("en"));
        let said = play(&mut g, &fixes);
        assert_eq!(
            said.iter().filter(|s| s.2.kind == SayKind::Stop).count(),
            !silent as usize
        );
        assert!(said.last().unwrap().2.text.starts_with("You have arrived"));
    }
}

#[test]
fn nonsense_positions_do_no_harm() {
    let (_d, _r, f) = corner("nonsense");
    let mut g = Guide::new(f, &talk("en"));
    let bad = Fix {
        at: (f64::NAN, 1.0),
        when: f64::INFINITY,
        off: f32::NAN,
        speed: f32::NAN,
        heading: f32::NAN,
    };
    let now = g.at(bad);
    assert!(now.left > 0.0 && now.say.is_none());
    let far = Fix {
        at: (-120.0, 45.0),
        when: 100.0,
        off: 5.0,
        speed: f32::NAN,
        heading: f32::NAN,
    };
    for i in 0..20 {
        let now = g.at(Fix {
            when: 100.0 + i as f64,
            ..far
        });
        assert!(now.gone.is_finite() && now.left.is_finite() && now.seconds_left.is_finite());
    }
}

/// Prints a drive through Delhi: `cargo test listen -- --ignored --nocapture`.
#[test]
#[ignore]
fn listen() {
    let mut r = roads();
    for (by, language) in [(By::Car, "en"), (By::Walk, "hi")] {
        let f = one(&mut r, HERE, TOMB, by, Wish::Fast);
        let (fixes, _) = drive(&f, 1.0, 3.0, 4);
        let mut g = Guide::new(f, &talk(language));
        for s in play(&mut g, &fixes) {
            println!("{:>5.0} s {:>5.0} m  {:?} {}", s.0, s.1, s.2.kind, s.2.text);
        }
    }
}
