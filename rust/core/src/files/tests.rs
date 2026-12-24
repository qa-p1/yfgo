use super::*;
use crate::metres;
use crate::testing::Dice;

fn sample() -> Layer {
    let mut d = Dice(7);
    let mut line = |n: usize, timed: bool, t0: i64| -> Vec<Step> {
        let mut p = (77.2, 28.6);
        (0..n)
            .map(|i| {
                p = (p.0 + d.between(0.0, 0.0003), p.1 + d.between(-0.0001, 0.0003));
                Step {
                    at: p,
                    height: (215.0 + i as f32 * 0.2).round(),
                    when: if timed { t0 + i as i64 * 5 } else { 0 },
                    heart: if timed { 90 + (i % 50) as u8 } else { 0 },
                    cadence: if timed { 60 + (i % 40) as u8 } else { 0 },
                    power: if timed { 100 + (i % 700) as u16 } else { 0 },
                }
            })
            .collect()
    };
    Layer {
        name: "Delhi & \"around\" <1>".into(),
        marks: vec![
            Mark {
                at: (77.2167, 28.6315),
                name: "Café दिल्ली".into(),
                text: "Good tea & cake\nsecond line".into(),
                color: "#d63a2f".into(),
                sign: "cafe".into(),
                height: Some(216.0),
                when: Some(1_798_100_000),
                link: "https://example.org/?a=1&b=2".into(),
            },
            Mark {
                at: (-179.5, -16.5),
                name: "Far".into(),
                ..Mark::default()
            },
        ],
        lines: vec![
            Line {
                name: "Morning walk".into(),
                text: "nice".into(),
                color: "#1c7ed6".into(),
                is_plan: false,
                parts: vec![line(200, true, 1_798_100_000), line(100, true, 1_798_110_000)],
            },
            Line {
                name: "The plan".into(),
                is_plan: true,
                parts: vec![line(150, false, 0)],
                ..Line::default()
            },
        ],
        areas: vec![Area {
            name: "Park".into(),
            text: "".into(),
            color: "#2f9e44".into(),
            rings: vec![
                vec![(77.0, 28.0), (77.1, 28.0), (77.1, 28.1), (77.0, 28.1)],
                vec![(77.04, 28.04), (77.06, 28.04), (77.05, 28.06)],
            ],
        }],
    }
}

fn same_line(a: &Line, b: &Line, times: bool) {
    let (x, y): (Vec<&Step>, Vec<&Step>) = (a.parts.iter().flatten().collect(), b.parts.iter().flatten().collect());
    assert_eq!(x.len(), y.len());
    for (p, q) in x.iter().zip(&y) {
        assert!(
            metres(p.at, q.at) < 0.05 && (p.height - q.height).abs() < 0.21,
            "{p:?} {q:?}"
        );
        if times {
            assert_eq!(
                (p.when, p.heart, p.cadence, p.power),
                (q.when, q.heart, q.cadence, q.power)
            );
        }
    }
}

#[test]
fn there_and_back() {
    let l = sample();
    for f in Form::ALL {
        let b = write(&l, f).unwrap();
        assert_eq!(Form::of(&b), Some(f));
        let g = read("x", &b).unwrap_or_else(|e| panic!("{f:?} {e}"));
        match f {
            // A watch has one line and no texts.
            Form::Fit => {
                assert_eq!((g.lines.len(), g.marks.len()), (1, 2));
                assert_eq!(g.lines[0].parts.len(), 3);
                let track = Line {
                    parts: g.lines[0].parts[..2].to_vec(),
                    ..Line::default()
                };
                same_line(&l.lines[0], &track, true);
                assert_eq!(g.marks[0].name, "Café दिल्ली");
                continue;
            }
            Form::Tcx => {
                same_line(&l.lines[0], &g.lines[0], true);
                same_line(&l.lines[1], &g.lines[1], false);
                assert!(g.lines[1].is_plan && g.lines[1].name == "The plan");
                assert_eq!(g.marks[0].name, l.marks[0].name);
                continue;
            }
            _ => {}
        }
        assert_eq!(g.name, l.name, "{f:?}");
        let by = |n: &str| g.lines.iter().find(|w| w.name == n).unwrap();
        same_line(&l.lines[0], by("Morning walk"), f == Form::Gpx);
        same_line(&l.lines[1], by("The plan"), false);
        assert!(by("The plan").is_plan && by("Morning walk").parts.len() == 2, "{f:?}");
        assert_eq!(
            (&g.marks[0].name, &g.marks[0].text),
            (&l.marks[0].name, &l.marks[0].text)
        );
        assert_eq!(
            (g.marks[0].when, g.marks[0].height),
            (l.marks[0].when, l.marks[0].height)
        );
        assert!(metres(g.marks[1].at, l.marks[1].at) < 0.05);
        if f == Form::Gpx {
            // Areas are lines there.
            assert_eq!(by("Park").parts.len(), 2);
            assert_eq!(g.marks[0].link, l.marks[0].link);
        } else {
            assert_eq!(g.areas.len(), 1);
            assert_eq!(g.areas[0].color, "#2f9e44");
            assert_eq!(g.areas[0].rings.iter().map(Vec::len).collect::<Vec<_>>(), [4, 3]);
            assert_eq!(
                (g.marks[0].color.as_str(), by("Morning walk").color.as_str()),
                ("#d63a2f", "#1c7ed6")
            );
        }
    }
    // Only a plan: a watch gets a course.
    let mut plan = sample();
    plan.lines.remove(0);
    let g = read("a", &write(&plan, Form::Fit).unwrap()).unwrap();
    assert!(g.lines[0].is_plan && g.name == "The plan");
    assert_eq!(g.lines[0].parts[0][0].when, 0);
}

#[test]
fn files_of_other_programs() {
    let gpx = r#"<?xml version='1.0'?><!DOCTYPE gpx [<!ENTITY a "x">]><g:gpx xmlns:g="u">
        <!-- <wpt lat="1" lon="1"/> --><g:trk><g:name><![CDATA[A & B]]></g:name><g:number>1</g:number>
        <g:trkseg><g:trkpt lon='7.1' lat='50.1'/><g:trkpt lat="50.2" lon="7.2"><g:time>2026-05-01T10:00:00.123+02:00</g:time></g:trkpt>
        <g:trkpt lat="abc" lon="7.3"/></g:trkseg></g:trk></g:gpx>"#;
    let l = read("walk.gpx", gpx.as_bytes()).unwrap();
    assert_eq!(l.name, "walk");
    assert_eq!(l.lines[0].name, "A & B");
    assert_eq!(l.lines[0].parts[0].len(), 2);
    assert_eq!(l.lines[0].parts[0][1].when, 1_777_622_400);
    let kml = r##"<kml><Document><name>My map</name><Style id="n"><LineStyle><color>ff0000ff</color></LineStyle></Style>
        <StyleMap id="m"><Pair><key>normal</key><styleUrl>#n</styleUrl></Pair><Pair><key>highlight</key><styleUrl>#h</styleUrl></Pair></StyleMap>
        <Folder><Placemark><name>Way</name><description><![CDATA[one<br>two &amp; <b>three</b>]]></description><styleUrl>#m</styleUrl>
        <LineString><coordinates> 7,50,0
          7.1,50.1,10 </coordinates></LineString></Placemark></Folder></Document></kml>"##;
    let l = read("", kml.as_bytes()).unwrap();
    assert_eq!((l.name.as_str(), l.lines[0].color.as_str()), ("My map", "#ff0000"));
    assert_eq!(l.lines[0].text, "one\ntwo & three");
    // Saved places as Google gives them out.
    let g = r#"{"type":"FeatureCollection","features":[{"geometry":{"coordinates":[77.2,28.6],"type":"Point"},"properties":
        {"date":"2025-01-02T03:04:05Z","google_maps_url":"http://maps.google.com/?cid=1","location":{"address":"Street 1","name":"Tea House"}},"type":"Feature"},
        {"type":"Feature","geometry":null,"properties":null}]}"#;
    let m = &read("Saved Places.json", g.as_bytes()).unwrap().marks[0];
    assert_eq!((m.name.as_str(), m.text.as_str()), ("Tea House", "Street 1"));
    // Two bytes for each letter.
    let two: Vec<u8> = [0xff, 0xfe]
        .into_iter()
        .chain(
            r#"<gpx><wpt lat="1" lon="2"><name>Ä</name></wpt></gpx>"#
                .encode_utf16()
                .flat_map(u16::to_le_bytes),
        )
        .collect();
    assert_eq!(read("x", &two).unwrap().marks[0].name, "Ä");
    for (t, want) in [
        ("[[1,2],[3,4]]", 0),
        (r#"{"type":"LineString","coordinates":[[1,2],[3,4,5]]}"#, 1),
        (
            r##"[{"type":"Feature","properties":{"stroke":"#f00"},"geometry":{"type":"MultiLineString","coordinates":[[[1,2],[3,4]],[[5,6],[7,8]]]}}]"##,
            1,
        ),
    ] {
        assert_eq!(read("x", t.as_bytes()).map_or(0, |l| l.lines.len()), want, "{t}");
    }
}

#[test]
fn names_never_become_paths() {
    for (a, b) in [
        ("../../etc/passwd", "passwd"),
        ("C:\\Users\\me\\walk.gpx", "walk"),
        ("a/b/My walk.2026.kml", "My walk.2026"),
        ("..", "map"),
        ("", "map"),
        ("con.gpx", "con map"),
        ("we?ird*na:me.gpx", "we ird na me"),
        (".hidden", "hidden"),
    ] {
        assert_eq!(title(a), b, "{a}");
    }
    assert!(
        !zip::is_inside("../x") && !zip::is_inside("/x") && !zip::is_inside("a/../../x") && !zip::is_inside("c:\\x")
    );
    let bad = zip::write(&[("../doc.kml", b"<kml/>".to_vec()), ("/abs.kml", b"<kml/>".to_vec())]).unwrap();
    assert_eq!(zip::Zip::open(&bad).unwrap().names().count(), 0);
    assert!(read("x.kmz", &bad).is_err());
}

#[test]
fn thirty_broken_files() {
    let l = sample();
    let whole: Vec<Vec<u8>> = Form::ALL.into_iter().map(|f| write(&l, f).unwrap()).collect();
    let mut bad: Vec<Vec<u8>> = vec![
        vec![],
        b" ".to_vec(),
        b"hello".to_vec(),
        b"<gpx>".to_vec(),
        b"<gpx></gpx>".to_vec(),
        b"<gpx><trk></gpx></trk>".to_vec(),
        b"<gpx><wpt lat=\"91\" lon=\"0\"/></gpx>".to_vec(),
        b"<gpx><wpt lat=\"nan\" lon=\"inf\"/></gpx>".to_vec(),
        b"<gpx><!-- ".to_vec(),
        b"<gpx><![CDATA[ x".to_vec(),
        b"<!DOCTYPE lolz [<!ENTITY lol \"lol\"><!ENTITY lol2 \"&lol;&lol;\">]><lolz>&lol2;</lolz>".to_vec(),
        b"<gpx a='".to_vec(),
        format!("<gpx>{}", "<a>".repeat(100_000)).into_bytes(),
        b"<kml><Placemark><LineString><coordinates>,,, , 5</coordinates></LineString></Placemark></kml>".to_vec(),
        b"{".to_vec(),
        b"{}".to_vec(),
        b"[]".to_vec(),
        b"{\"type\":\"Feature\"}".to_vec(),
        b"{\"type\":\"Point\",\"coordinates\":\"x\"}".to_vec(),
        b"{\"type\":\"Polygon\",\"coordinates\":[[[1,2]]]}".to_vec(),
        "[".repeat(100_000).into_bytes(),
        format!("{{\"type\":\"LineString\",\"coordinates\":{}", "[".repeat(100_000)).into_bytes(),
        b"PK\x03\x04".to_vec(),
        b"PK\x03\x04PK\x05\x06\0\0\0\0\x01\0\x01\0\0\0\0\0\xff\xff\xff\xff\0\0".to_vec(),
        b"\x0e\x10\0\0\xff\xff\xff\xff.FIT".to_vec(),
        b"\x0e\x10\0\0\x01\0\0\0.FIT\0\0\x05".to_vec(),
        b"\xff\xfe<".to_vec(),
        vec![0; 5000],
    ];
    for w in &whole {
        bad.push(w[..w.len() / 2].to_vec());
    }
    assert!(bad.len() >= 30);
    for (i, b) in bad.iter().enumerate() {
        assert!(
            read("x", b).is_err(),
            "{i} {:?}",
            String::from_utf8_lossy(&b[..b.len().min(60)])
        );
    }
    // Any damage at all must end in an answer or an error.
    let mut d = Dice(11);
    for w in &whole {
        for _ in 0..150 {
            let mut b = w.clone();
            for _ in 0..1 + d.below(6) {
                let i = d.below(b.len() as u64) as usize;
                b[i] = d.next() as u8;
            }
            let _ = read("x", &b);
        }
    }
}

#[test]
fn a_file_that_grows_without_an_end_is_stopped() {
    // A thousand times larger when it is unpacked, and it says that it is small.
    let mut z = zip::write(&[("doc.kml", vec![b' '; 50_000_000])]).unwrap();
    let list = z.windows(4).rposition(|w| w == b"PK\x01\x02").unwrap();
    z[list + 24..list + 28].copy_from_slice(&100u32.to_le_bytes());
    assert!(z.len() < 100_000);
    assert!(zip::Zip::open(&z).unwrap().read("doc.kml", MOST_BYTES).is_err());
    assert!(zip::Zip::open(&zip::write(&[("a", vec![0; 5000])]).unwrap())
        .unwrap()
        .read("a", 4999)
        .is_err());
}

/// 200 MB. Slow without optimising, so it runs with `cargo test --release -- --ignored`.
#[test]
#[ignore]
fn a_file_of_200_mb() {
    use std::fmt::Write;
    let mut s = String::with_capacity(210 << 20);
    s.push_str("<gpx><trk><trkseg>\n");
    let mut i = 0i64;
    while s.len() < 200_000_000 {
        let _ = writeln!(
            s,
            "<trkpt lat=\"{:.6}\" lon=\"{:.6}\"><ele>{}</ele><time>{}</time></trkpt>",
            28.0 + (i % 100_000) as f64 * 1e-5,
            77.0 + (i % 90_000) as f64 * 1e-5,
            i % 900,
            write_time(1_700_000_000 + i)
        );
        i += 1;
    }
    s.push_str("</trkseg></trk></gpx>");
    let start = std::time::Instant::now();
    let l = read("big.gpx", s.as_bytes()).unwrap();
    println!("{} points of GPX in {} ms", l.points(), start.elapsed().as_millis());
    assert_eq!(l.points(), i as usize);
    drop(s);
    let b = write(&l, Form::GeoJson).unwrap();
    let start = std::time::Instant::now();
    assert_eq!(read("big.json", &b).unwrap().points(), i as usize);
    println!(
        "{} MB of GeoJSON in {} ms",
        b.len() / 1_000_000,
        start.elapsed().as_millis()
    );
}

#[test]
fn the_numbers_of_a_line() {
    let step = |i: i64, h: f32, t: i64| Step {
        at: (77.0, 28.0 + i as f64 * 0.001),
        height: h,
        when: t,
        heart: 0,
        cadence: 0,
        power: 0,
    };
    let l = Line {
        parts: vec![vec![
            step(0, 200.0, 1000),
            step(1, 202.0, 1100),
            step(2, 210.0, 1200),
            step(2, 204.0, 1900),
        ]],
        ..Line::default()
    };
    let n = l.numbers();
    assert!((n.metres - 222.4).abs() < 0.5, "{n:?}");
    assert_eq!((n.up, n.down, n.moving, n.from, n.to), (10.0, 6.0, 200, 1000, 1900));
    assert_eq!((n.lowest, n.highest), (Some(200.0), Some(210.0)));
    assert_eq!(Line::default().numbers(), Numbers::default());
}
