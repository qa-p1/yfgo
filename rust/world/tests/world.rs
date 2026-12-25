//! A whole run over a small world, with a server on this machine that breaks off now and then, and a copy of what GitHub's
//! release pages answer.
#![allow(clippy::unwrap_used, clippy::expect_used)]
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use yfgo_core::area::{Kept, Shape};
use yfgo_core::pack::cells::{cell_of, List, Load};
use yfgo_core::search::{osm_id, Ask, Index, Place};
use yfgo_core::Stop;
use yfgo_world::places::{Heap, Views};
use yfgo_world::release::To;
use yfgo_world::source::Far;
use yfgo_world::{copy, limits, list, overture, places, plan, planet, routes, small};

fn folder(name: &str) -> PathBuf {
    // Before anything is asked for.
    std::env::set_var("YFGO_WAIT", "3");
    let p = std::env::temp_dir().join(format!("yfgo-world-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&p);
    std::fs::create_dir_all(&p).unwrap();
    p
}

fn core_file(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../core/tests/files")
        .join(name)
}

// The server.

struct Server {
    base: String,
    folder: PathBuf,
    /// Files of the release: name, number, bytes.
    release: Mutex<Vec<(String, u64, Vec<u8>)>>,
    asked: AtomicUsize,
}

/// Answers `/files/...` with ranges, and `/repos/...` as GitHub does. Every fifth answer with a file ends in the middle.
fn server() -> &'static Arc<Server> {
    static S: OnceLock<Arc<Server>> = OnceLock::new();
    S.get_or_init(|| {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", l.local_addr().unwrap());
        std::env::set_var("GITHUB_API_URL", &base);
        std::env::set_var("GITHUB_UPLOADS_URL", &base);
        std::env::set_var("GITHUB_TOKEN", "secret");
        let s = Arc::new(Server {
            base,
            folder: folder("server"),
            release: Mutex::new(vec![]),
            asked: AtomicUsize::new(0),
        });
        let t = s.clone();
        std::thread::spawn(move || {
            for c in l.incoming().flatten() {
                let t = t.clone();
                std::thread::spawn(move || {
                    let mut r = BufReader::new(c.try_clone().unwrap());
                    let mut c = c;
                    while answer(&t, &mut r, &mut c).unwrap_or(false) {}
                });
            }
        });
        s
    })
}

fn say(c: &mut TcpStream, status: &str, head: &str, b: &[u8]) -> std::io::Result<()> {
    write!(c, "HTTP/1.1 {status}\r\ncontent-length: {}\r\n{head}\r\n", b.len())?;
    c.write_all(b)
}

fn answer(s: &Server, r: &mut BufReader<TcpStream>, c: &mut TcpStream) -> std::io::Result<bool> {
    let mut line = String::new();
    if r.read_line(&mut line)? == 0 {
        return Ok(false);
    }
    let mut w = line.split(' ');
    let (method, path) = (w.next().unwrap_or("").to_owned(), w.next().unwrap_or("").to_owned());
    let mut head = HashMap::new();
    loop {
        let mut l = String::new();
        r.read_line(&mut l)?;
        let Some((k, v)) = l.trim().split_once(':') else { break };
        head.insert(k.to_lowercase(), v.trim().to_owned());
    }
    let long: usize = head.get("content-length").and_then(|n| n.parse().ok()).unwrap_or(0);
    let mut body = vec![0; long];
    r.read_exact(&mut body)?;
    if let Some(f) = path.strip_prefix("/files/") {
        let p = s.folder.join(f);
        if p.is_dir() {
            let page: String = std::fs::read_dir(p)?
                .flatten()
                .map(|f| format!("<a href=\"{}\">x</a>", f.file_name().to_string_lossy()))
                .collect();
            say(c, "200 OK", "", page.as_bytes())?;
            return Ok(true);
        }
        let Ok(b) = std::fs::read(p) else {
            say(c, "404 Not Found", "", b"")?;
            return Ok(true);
        };
        let r = head
            .get("range")
            .and_then(|r| r.strip_prefix("bytes=")?.split_once('-'))
            .unwrap();
        let (a, e) = (
            r.0.parse::<usize>().unwrap(),
            r.1.parse::<usize>().unwrap().min(b.len() - 1),
        );
        let part = &b[a..=e];
        let n = s.asked.fetch_add(1, Ordering::Relaxed);
        write!(
            c,
            "HTTP/1.1 206 Partial Content\r\ncontent-length: {}\r\netag: \"one\"\r\ncontent-range: bytes {a}-{e}/{}\r\n\r\n",
            part.len(),
            b.len()
        )?;
        if n % 5 == 4 && part.len() > 1 {
            c.write_all(&part[..part.len() / 2])?;
            c.shutdown(std::net::Shutdown::Both)?;
            return Ok(false);
        }
        c.write_all(part)?;
        return Ok(true);
    }
    if head.get("authorization").map(String::as_str) != Some("Bearer secret") {
        say(c, "401 Unauthorized", "", b"{}")?;
        return Ok(true);
    }
    let mut files = s.release.lock().unwrap();
    let show = |f: &(String, u64, Vec<u8>)| {
        serde_json::json!({"name": f.0, "id": f.1, "size": f.2.len(), "state": "uploaded",
            "browser_download_url": format!("{}/get/{}", s.base, f.0)})
    };
    match (method.as_str(), path.as_str()) {
        ("GET", "/repos/me/map/releases/tags/world-1") => say(c, "200 OK", "", b"{\"id\": 7}")?,
        ("GET", p) if p.starts_with("/repos/me/map/releases/7/assets?") => {
            let page: usize = p.rsplit('=').next().unwrap().parse().unwrap();
            let l: Vec<_> = files.iter().skip((page - 1) * 100).take(100).map(show).collect();
            say(c, "200 OK", "", serde_json::to_string(&l).unwrap().as_bytes())?;
        }
        ("GET", p) => {
            let id: u64 = p.rsplit('/').next().unwrap().parse().unwrap();
            let f = files.iter().find(|f| f.1 == id).unwrap();
            say(c, "200 OK", "", &f.2)?;
        }
        ("DELETE", p) => {
            let id: u64 = p.rsplit('/').next().unwrap().parse().unwrap();
            files.retain(|f| f.1 != id);
            say(c, "204 No Content", "", b"")?;
        }
        ("POST", p) => {
            let name = p.rsplit('=').next().unwrap().to_owned();
            if files.iter().any(|f| f.0 == name) {
                say(c, "422 Unprocessable", "", b"{\"message\": \"already_exists\"}")?;
            } else {
                let id = 100 + s.asked.fetch_add(1, Ordering::Relaxed) as u64;
                files.push((name, id, body));
                let f = files.last().unwrap();
                say(c, "201 Created", "", show(f).to_string().as_bytes())?;
            }
        }
        _ => say(c, "404 Not Found", "", b"{}")?,
    }
    Ok(true)
}

// A small planet file.

fn varint(b: &mut Vec<u8>, mut v: u64) {
    while v > 127 {
        b.push(v as u8 & 127 | 128);
        v >>= 7;
    }
    b.push(v as u8);
}
fn zig(v: i64) -> u64 {
    ((v << 1) ^ (v >> 63)) as u64
}
fn bytes(b: &mut Vec<u8>, field: u64, v: &[u8]) {
    varint(b, field << 3 | 2);
    varint(b, v.len() as u64);
    b.extend(v);
}
fn number(b: &mut Vec<u8>, field: u64, v: u64) {
    varint(b, field << 3);
    varint(b, v);
}
fn packed(l: impl IntoIterator<Item = u64>) -> Vec<u8> {
    let mut b = vec![];
    l.into_iter().for_each(|v| varint(&mut b, v));
    b
}
fn steps(l: impl IntoIterator<Item = i64>) -> Vec<u8> {
    let mut last = 0;
    packed(l.into_iter().map(|v| zig(v - std::mem::replace(&mut last, v))))
}

type Tags = Vec<(&'static str, &'static str)>;
type Members = Vec<(char, i64)>;
enum Group {
    Points(Vec<(i64, f64, f64, Tags)>),
    Lines(Vec<(u64, Vec<i64>, Tags)>),
    /// Members: `w` or `n`.
    Groups(Vec<(u64, Members, Tags)>),
}

fn block(name: &str, raw: &[u8]) -> Vec<u8> {
    let mut z = flate2::write::ZlibEncoder::new(vec![], flate2::Compression::fast());
    z.write_all(raw).unwrap();
    let mut blob = vec![];
    number(&mut blob, 2, raw.len() as u64);
    bytes(&mut blob, 3, &z.finish().unwrap());
    let mut head = vec![];
    bytes(&mut head, 1, name.as_bytes());
    number(&mut head, 3, blob.len() as u64);
    let mut out = (head.len() as u32).to_be_bytes().to_vec();
    out.extend(head);
    out.extend(blob);
    out
}

fn data(g: &Group) -> Vec<u8> {
    let mut words: Vec<String> = vec![String::new()];
    let mut word = |w: &str| {
        words.iter().position(|x| x == w).unwrap_or_else(|| {
            words.push(w.into());
            words.len() - 1
        }) as u64
    };
    let mut group = vec![];
    match g {
        Group::Points(l) => {
            let mut d = vec![];
            bytes(&mut d, 1, &steps(l.iter().map(|p| p.0)));
            bytes(&mut d, 8, &steps(l.iter().map(|p| (p.2 * 1e7).round() as i64)));
            bytes(&mut d, 9, &steps(l.iter().map(|p| (p.1 * 1e7).round() as i64)));
            let mut t = vec![];
            for p in l {
                for (k, v) in &p.3 {
                    t.extend([word(k), word(v)]);
                }
                t.push(0);
            }
            bytes(&mut d, 10, &packed(t));
            bytes(&mut group, 2, &d);
        }
        Group::Lines(l) => {
            for (id, refs, tags) in l {
                let mut d = vec![];
                number(&mut d, 1, *id);
                bytes(&mut d, 2, &packed(tags.iter().map(|t| word(t.0)).collect::<Vec<_>>()));
                bytes(&mut d, 3, &packed(tags.iter().map(|t| word(t.1)).collect::<Vec<_>>()));
                bytes(&mut d, 8, &steps(refs.iter().copied()));
                bytes(&mut group, 3, &d);
            }
        }
        Group::Groups(l) => {
            for (id, members, tags) in l {
                let mut d = vec![];
                number(&mut d, 1, *id);
                bytes(&mut d, 2, &packed(tags.iter().map(|t| word(t.0)).collect::<Vec<_>>()));
                bytes(&mut d, 3, &packed(tags.iter().map(|t| word(t.1)).collect::<Vec<_>>()));
                bytes(&mut d, 8, &packed(members.iter().map(|_| 0)));
                bytes(&mut d, 9, &steps(members.iter().map(|m| m.1)));
                bytes(&mut d, 10, &packed(members.iter().map(|m| (m.0 == 'w') as u64)));
                bytes(&mut group, 4, &d);
            }
        }
    }
    let mut table = vec![];
    words.iter().for_each(|w| bytes(&mut table, 1, w.as_bytes()));
    let mut raw = vec![];
    bytes(&mut raw, 1, &table);
    bytes(&mut raw, 2, &group);
    block("OSMData", &raw)
}

/// Three degrees with a café, a museum as a line, a park as a group, and very many points that are no places.
fn little_planet(p: &Path) {
    let mut b = block("OSMHeader", b"");
    let cafe: Tags = vec![
        ("amenity", "cafe"),
        ("name", "Indian Coffee House"),
        (
            "name:hi",
            "\u{907}\u{902}\u{921}\u{93f}\u{92f}\u{928} \u{915}\u{949}\u{92b}\u{940} \u{939}\u{93e}\u{909}\u{938}",
        ),
        ("opening_hours", "09:00-21:00"),
    ];
    b.extend(data(&Group::Points(vec![
        (5, 77.2172, 28.6309, cafe),
        (7, 77.5, 28.2, vec![("highway", "bus_stop"), ("name", "Village Stop")]),
        (8, 77.5, 28.2, vec![("highway", "crossing")]),
        (
            9,
            78.04,
            27.17,
            vec![
                ("place", "city"),
                ("name", "Agra"),
                ("wikidata", "Q42941"),
                ("population", "1585704"),
            ],
        ),
    ])));
    // Many blocks, so that several threads have work.
    for k in 0..60i64 {
        let l = (0..8000).map(|i| {
            (
                100 + k * 8000 + i,
                77.0 + i as f64 * 1e-5,
                28.0 + k as f64 * 1e-3,
                vec![],
            )
        });
        b.extend(data(&Group::Points(l.collect())));
    }
    let corner = |id: i64, x: f64, y: f64| (id, x, y, vec![]);
    b.extend(data(&Group::Points(vec![
        corner(900_001, 77.219, 28.611),
        corner(900_002, 77.221, 28.611),
        corner(900_003, 77.221, 28.613),
        corner(900_004, 77.219, 28.613),
        corner(900_005, 179.9999, -16.5),
        corner(900_006, -179.9999, -16.5),
    ])));
    let museum: Tags = vec![
        ("tourism", "museum"),
        ("name", "National Museum"),
        ("building", "yes"),
        ("wikidata", "Q1967614"),
    ];
    b.extend(data(&Group::Lines(vec![
        (11, vec![900_001, 900_002, 900_003, 900_004, 900_001], museum),
        (12, vec![900_001, 900_002], vec![("highway", "service")]),
        (13, vec![900_003, 900_004], vec![]),
        (
            14,
            vec![900_005, 900_006],
            vec![("natural", "beach"), ("name", "Date Line Beach")],
        ),
    ])));
    b.extend(data(&Group::Groups(vec![
        (
            21,
            vec![('w', 12), ('w', 13)],
            vec![("type", "multipolygon"), ("leisure", "park"), ("name", "Group Park")],
        ),
        (
            22,
            vec![('w', 11)],
            vec![("type", "boundary"), ("place", "city"), ("name", "New Delhi")],
        ),
    ])));
    std::fs::write(p, b).unwrap();
}

fn views(p: &Path) -> Views {
    let mut z = flate2::write::GzEncoder::new(vec![], flate2::Compression::fast());
    z.write_all(b"Entity,QRank\nQ90,31000000\nQ1967614,220000\nQ42941,2400000\nQ5,3\n")
        .unwrap();
    std::fs::write(p, z.finish().unwrap()).unwrap();
    Views::read(&Far::open(p.to_str().unwrap()).unwrap()).unwrap()
}

#[test]
fn a_whole_month() {
    let s = server();
    let dir = folder("month");
    std::fs::copy(core_file("cp.pmtiles"), s.folder.join("20261224.pmtiles")).unwrap();
    little_planet(&s.folder.join("planet.osm.pbf"));
    std::fs::create_dir_all(s.folder.join("segments4")).unwrap();
    let mut all_routes: Vec<u8> = vec![];
    for (i, n) in ["E75_N20.rd5", "E75_N25.rd5", "W5_N50.rd5"].iter().enumerate() {
        let b: Vec<u8> = (0..150_000 + i * 90_000).map(|k| (k * (i + 7) % 251) as u8).collect();
        all_routes.extend(&b);
        std::fs::write(s.folder.join("segments4").join(n), b).unwrap();
    }
    std::fs::write(s.folder.join("segments4/readme.txt"), "x").unwrap();
    let part = 400_000;
    let to = To::open("me/map@world-1").unwrap();
    let web = |n: &str| format!("{}/files/{n}", s.base);
    let sources = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/files");
    let p = plan(
        &to,
        &web("20261224.pmtiles"),
        &web("planet.osm.pbf"),
        sources.to_str(),
        (Some("four"), Some("shops.zip")),
        part,
    )
    .unwrap();
    assert_eq!(p["map"]["parts"], 5);
    // A job that is started again gets the same plan, whatever is newest by then.
    assert_eq!(plan(&to, "https://elsewhere", "x", None, (None, None), 5).unwrap(), p);
    assert!(list::list(&to, &p, "2026-12-24").is_err());

    // The map: its parts joined are the same bytes, and the checksums are those of the pieces.
    let far = Far::open(&web("20261224.pmtiles")).unwrap();
    for n in [3, 0, 1, 2, 4] {
        copy::copy(&far, n, part, "map", &to).unwrap();
    }
    copy::copy(&far, 1, part, "map", &to).unwrap();
    assert!(copy::copy(&far, 5, part, "map", &to).is_err());
    let get = |n: &str| to.read(n).unwrap().unwrap();
    let whole = std::fs::read(core_file("cp.pmtiles")).unwrap();
    let joined: Vec<u8> = (0..5).flat_map(|n| get(&format!("map.{n:03}"))).collect();
    assert!(joined == whole);
    let pieces = copy::pieces(&far, 0, far.size).unwrap();
    let mut known = 0;
    for n in 0..5u64 {
        let raw = get(&format!("map.sums.{n:03}"));
        let mut sums = yfgo_core::area::sums::Sums::new();
        let mut kept = std::io::Cursor::new(raw);
        struct Held<'a>(&'a mut std::io::Cursor<Vec<u8>>);
        impl yfgo_core::area::Source for Held<'_> {
            fn load(&mut self, from: u64, len: u64) -> yfgo_core::Result<Vec<u8>> {
                Ok(self.0.get_ref()[from as usize..(from + len) as usize].to_vec())
            }
        }
        let want: Vec<u64> = pieces.iter().map(|p| p.0).filter(|p| p / part == n).collect();
        let got = yfgo_core::area::kept::until(
            &mut sums,
            &mut Held(&mut kept),
            &mut |s: &mut yfgo_core::area::sums::Sums| s.of(&want),
        )
        .unwrap();
        for (at, len) in pieces.iter().filter(|p| p.0 / part == n) {
            let mut c = flate2::Crc::new();
            c.update(&whole[*at as usize..*at as usize + *len as usize]);
            assert_eq!(got[at], c.sum());
            known += 1;
        }
    }
    assert_eq!(known, pieces.len());

    // The routes, also after a run that died.
    to.put_bytes("routes.000", vec![1; 400_000]).unwrap();
    routes::routes(&web("segments4"), part, &to).unwrap();
    routes::routes(&web("segments4"), part, &to).unwrap();
    let r: serde_json::Value = serde_json::from_slice(&get("routes.list")).unwrap();
    let joined: Vec<u8> = (0..2).flat_map(|n| get(&format!("routes.{n:03}"))).collect();
    assert!(joined == all_routes);
    assert_eq!(r["files"][1], serde_json::json!(["E75_N25.rd5", 150_000, 240_000]));

    // The places.
    let work = dir.join("work");
    std::fs::create_dir_all(&work).unwrap();
    let heap = Heap::new(&work.join("heap"), 10_000).unwrap();
    let v = views(&dir.join("qrank.csv.gz"));
    let n = planet::read(&Far::open(&web("planet.osm.pbf")).unwrap(), &work, 4, &heap).unwrap();
    assert_eq!(n, 6);
    let n = overture::read(&overture::files(sources.to_str().unwrap()).unwrap(), 4, &heap).unwrap();
    assert!((300..=600).contains(&n), "{n}");
    let out = work.join("out");
    let count = places::write(&heap, &v, &out, 30_000, 1_782_000_000, 3).unwrap();
    assert!(count > 200);
    let raw: Vec<u8> = (0..)
        .map_while(|i| std::fs::read(out.join(format!("places.{i:03}"))).ok())
        .flatten()
        .collect();
    assert!(raw.len() > 30_000 && out.join("places.001").exists());
    let l = List::read(&std::fs::read(out.join("places.list")).unwrap()).unwrap();
    assert_eq!(l.size(), raw.len() as u64);
    let square = |at| -> Vec<Place> {
        let shape = Shape::Circle { at, metres: 50.0 };
        let mut load = Load::begin(&dir.join(format!("load{}", cell_of(at))), &l, &shape).unwrap();
        for r in load.left() {
            load.give(r.start, &raw[r.start as usize..r.end as usize]).unwrap();
        }
        let mut out = vec![];
        load.each(&l, &Stop::new(), &mut |p| {
            assert_eq!(cell_of(p.at), cell_of(at));
            out.push(p);
            Ok(())
        })
        .unwrap();
        out
    };
    let delhi = square((77.2172, 28.6309));
    let find = |l: &[Place], id| l.iter().find(|p| p.id == id).cloned().unwrap();
    // The café has its hours from the one and its phone or website from the other, and is there once.
    let cafe = find(&delhi, osm_id('n', 5));
    assert_eq!(cafe.hours, "09:00-21:00");
    let same: Vec<_> = delhi
        .iter()
        .filter(|p| p.name.to_lowercase().contains("indian coffee house"))
        .collect();
    assert_eq!(same.len(), 1, "{same:#?}");
    let museum = find(&delhi, osm_id('w', 11));
    assert!(
        (museum.at.0 - 77.22).abs() < 1e-6 && (museum.at.1 - 28.612).abs() < 1e-6,
        "{:?}",
        museum.at
    );
    assert!(museum.known > 0.55);
    let park = find(&delhi, osm_id('r', 21));
    assert!(yfgo_core::metres(park.at, (77.22, 28.612)) < 200.0);
    assert!(delhi.iter().all(|p| p.id != osm_id('r', 22)));
    assert!(delhi
        .iter()
        .any(|p| !p.is_osm() && !p.phone.is_empty() && !p.website.is_empty()));
    assert_eq!(square((77.5, 28.2)).len(), 1);
    // A line over 180 degrees has its middle there and not in Africa.
    assert!(find(&square((179.99995, -16.5)), osm_id('w', 14)).at.0.abs() > 179.99);

    // The small world.
    let borders = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../assets/borders.zst");
    small::places(&out.join("famous"), &borders, &work.join("small.yfs"), 5).unwrap();
    let index = Index::open(&[work.join("small.yfs")]).unwrap();
    let ask = Ask {
        words: "agra".into(),
        ..Ask::default()
    };
    let a = index.find(&ask, &Stop::new());
    let hit = a
        .lead
        .or(a.far.into_iter().next())
        .or(a.near.into_iter().next())
        .unwrap();
    assert_eq!(
        (hit.place.name.as_str(), hit.place.area.as_str()),
        ("Agra", "Uttar Pradesh, India")
    );
    let n = small::shrink(&work.join("small.yfs"), &work.join("smaller.yfs"), 1, 5).unwrap();
    assert_eq!(n, 1);
    let z = small::map(&mut far.clone(), &work.join("small.pmtiles"), 18_000_000).unwrap();
    assert_eq!(z, 6);
    let f = yfgo_core::tiles::File::open(&work.join("small.pmtiles")).unwrap();
    assert_eq!(f.head.zoom.1, 6);

    // Everything there: the list, and a region from it over two parts.
    let whole_places = places::write(&heap, &v, &work.join("again"), part, 7, 2);
    // The heap is empty after it was written once.
    assert_eq!(whole_places.unwrap(), 0);
    for i in 0.. {
        let f = out.join(format!("places.{i:03}"));
        if !f.exists() {
            break;
        }
        to.put_file(&format!("places.{i:03}"), &f).unwrap();
    }
    to.put_file("places.list", &out.join("places.list")).unwrap();
    to.put_file("world-small.yfs", &work.join("small.yfs")).unwrap();
    assert!(list::list(&to, &p, "2026-12-24").is_err());
    to.put_file("world-small.pmtiles", &work.join("small.pmtiles")).unwrap();
    // Here the places were cut finer than the rest, which the list must see.
    assert!(list::list(&to, &p, "2026-12-24").is_err());
    let names: Vec<String> = to
        .list()
        .unwrap()
        .keys()
        .filter(|n| n.starts_with("places.0"))
        .cloned()
        .collect();
    names.iter().for_each(|n| to.remove(n).unwrap());
    to.put_bytes("places.000", raw).unwrap();
    // A world from before there were limits is whole, and one with half of them is not.
    let w = list::list(&to, &p, "2026-12-24").unwrap();
    assert!(w["sets"]["limits"].is_null());
    little_streets(&dir.join("streets.osm.pbf"));
    let streets = Far::open(dir.join("streets.osm.pbf").to_str().unwrap()).unwrap();
    limits::make(&streets, &work, &out, part, 2).unwrap();
    to.put_file("limits.list", &out.join("limits.list")).unwrap();
    assert!(list::list(&to, &p, "2026-12-24").is_err());
    to.put_file("limits.000", &out.join("limits.000")).unwrap();
    let w = list::list(&to, &p, "2026-12-24").unwrap();
    assert_eq!(w["sets"]["limits"]["parts"].as_array().unwrap().len(), 1);
    assert_eq!(w["sets"]["map"]["parts"].as_array().unwrap().len(), 5);
    assert_eq!(w["sets"]["map"]["size"], whole.len());
    assert_eq!(w["sets"]["map"]["sums"].as_array().unwrap().len(), 5);
    assert_eq!(w["made"], "2026-12-24");
    let mut kept = Kept::new();
    struct Parts<'a>(&'a To, u64);
    impl yfgo_core::area::Source for Parts<'_> {
        fn load(&mut self, from: u64, len: u64) -> yfgo_core::Result<Vec<u8>> {
            let mut out = vec![];
            let mut at = from;
            while at < from + len {
                let n = at / self.1;
                let b = self.0.read(&format!("map.{n:03}")).unwrap().unwrap();
                let a = (at % self.1) as usize;
                let e = (a + (from + len - at) as usize).min(b.len());
                out.extend(&b[a..e]);
                at += (e - a) as u64;
            }
            Ok(out)
        }
    }
    // The little world of the app's own tests (test/data/world): YFGO_KEEP=../../test/data/world cargo test a_whole_month
    if let Ok(keep) = std::env::var("YFGO_KEEP") {
        std::fs::create_dir_all(&keep).unwrap();
        for n in to
            .list()
            .unwrap()
            .keys()
            .filter(|n| n.starts_with("places.") || n.starts_with("limits.") || n.starts_with("map.sums."))
        {
            std::fs::write(Path::new(&keep).join(n), to.read(n).unwrap().unwrap()).unwrap();
        }
    }
    let shape = Shape::square(77.21, 28.625, 77.23, 28.64);
    let mut from = Parts(&to, part);
    let got = yfgo_core::area::kept::until(&mut kept, &mut from, &mut |k: &mut Kept| k.pieces(&shape, 15)).unwrap();
    yfgo_core::area::write_region(&mut from, &got, &dir.join("map.pmtiles"), None, &mut |_| {
        yfgo_core::area::Go::On
    })
    .unwrap();
    let f = yfgo_core::tiles::File::open(&dir.join("map.pmtiles")).unwrap();
    let old = yfgo_core::tiles::File::open(&core_file("cp.pmtiles")).unwrap();
    for e in &got.entries {
        assert_eq!(f.by_number(e.id), old.by_number(e.id));
    }
}

#[test]
fn blocks_are_read_once_wherever_the_file_is_cut() {
    let p = folder("cut").join("planet.osm.pbf");
    little_planet(&p);
    let far = Far::open(p.to_str().unwrap()).unwrap();
    for n in [1, 2, 7, 50, 333] {
        let step = far.size.div_ceil(n);
        let mut sorts = vec![];
        for i in 0..n {
            yfgo_world::pbf::blocks(&far, i * step, (i + 1) * step, &mut |b| {
                sorts.push(b.sort().unwrap().unwrap());
                Ok(true)
            })
            .unwrap();
        }
        assert_eq!(sorts.len(), 64, "{n}");
        assert!(sorts.windows(2).all(|w| w[0] <= w[1]));
    }
}

#[test]
fn a_folder_works_like_a_release() {
    let to = To::open(folder("to").to_str().unwrap()).unwrap();
    to.put_bytes("a", b"hello".to_vec()).unwrap();
    to.put_bytes("a", b"hi".to_vec()).unwrap();
    assert!(to.has("a", 2).unwrap() && !to.has("a", 5).unwrap());
    assert_eq!(to.read("a").unwrap().unwrap(), b"hi");
    assert!(to.read("b").unwrap().is_none());
    to.remove("a").unwrap();
    to.remove("a").unwrap();
    assert!(to.list().unwrap().is_empty());
    // Too few bytes are an error and leave nothing whole behind.
    assert!(to.put("c", 9, &mut || Ok(Box::new(&b"short"[..]))).is_err());
    assert!(to.list().unwrap().is_empty());
}

#[test]
fn a_file_that_is_missing_or_broken_says_so() {
    let s = server();
    assert!(!Far::is_there(&format!("{}/files/nothing", s.base)));
    let p = folder("bad").join("x.pbf");
    std::fs::write(&p, vec![7; 5000]).unwrap();
    let heap = Heap::new(&folder("bad-heap"), 10).unwrap();
    assert!(planet::read(&Far::open(p.to_str().unwrap()).unwrap(), &folder("bad-work"), 2, &heap).is_err());
    assert!(copy::pieces(&Far::open(p.to_str().unwrap()).unwrap(), 0, 5000).is_err());
    std::fs::write(&p, b"no csv").unwrap();
    assert!(Views::read(&Far::open(p.to_str().unwrap()).unwrap()).is_err());
}

/// Streets of Connaught Place with arrows, a town on a sign, a low bridge and a bar over the road.
fn little_streets(p: &Path) {
    let mut b = block("OSMHeader", b"");
    let at = |id: i64, x: f64, y: f64| (id, x, y, vec![]);
    b.extend(data(&Group::Points(vec![
        at(1, 77.2167, 28.6290),
        at(2, 77.2167, 28.6300),
        at(3, 77.2167, 28.6310),
        at(4, 77.2499, 28.6300),
        at(5, 77.2501, 28.6300),
        (
            6,
            77.2200,
            28.6300,
            vec![("barrier", "height_restrictor"), ("maxheight", "2.1")],
        ),
        (7, 77.2200, 28.6310, vec![("highway", "stop"), ("destination", "Agra")]),
    ])));
    // Points that nobody needs, so that several threads have work.
    for k in 0..20i64 {
        let l = (0..8000).map(|i| (100 + k * 8000 + i, 77.0 + i as f64 * 1e-5, 28.0, vec![]));
        b.extend(data(&Group::Points(l.collect())));
    }
    b.extend(data(&Group::Lines(vec![
        (
            11,
            vec![1, 2, 3],
            vec![
                ("highway", "primary"),
                ("oneway", "yes"),
                ("turn:lanes", "left|through"),
                ("destination", "Agra;Jaipur"),
            ],
        ),
        // Over the border between two squares.
        (
            12,
            vec![4, 5],
            vec![("highway", "service"), ("maxheight", "3.8"), ("maxweight", "7.5")],
        ),
        // The next three say nothing for a car, or have no place.
        (13, vec![1, 2], vec![("highway", "footway"), ("maxwidth", "1")]),
        (14, vec![1, 2], vec![("waterway", "river"), ("maxheight", "4")]),
        (
            15,
            vec![1, 999_999_999],
            vec![("highway", "primary"), ("maxheight", "4")],
        ),
        (16, vec![1, 2], vec![("highway", "primary"), ("maxheight", "none")]),
    ])));
    std::fs::write(p, b).unwrap();
}

#[test]
fn lanes_towns_and_limits_come_out_of_the_planet() {
    use yfgo_core::route::limits::{read_list, write_region, Limits};
    let dir = folder("limits");
    let planet = dir.join("planet.osm.pbf");
    little_streets(&planet);
    let far = Far::open(planet.to_str().unwrap()).unwrap();
    let out = dir.join("out");
    let mut before = None;
    for threads in [1, 4] {
        let n = limits::make(&far, &dir.join("work"), &out, 100, threads).unwrap();
        assert_eq!(n, 3);
        let whole: Vec<u8> = (0..)
            .map_while(|i| std::fs::read(out.join(format!("limits.{i:03}"))).ok())
            .flatten()
            .collect();
        // The same file, however many threads made it.
        assert!(before.replace(whole.clone()).is_none_or(|b| b == whole));
        let list = read_list(&std::fs::read(out.join("limits.list")).unwrap()).unwrap();
        let mut want = vec![cell_of((77.2167, 28.63)), cell_of((77.2501, 28.63))];
        want.sort_unstable();
        want.dedup();
        assert_eq!(list.iter().map(|c| c.0).collect::<Vec<_>>(), want);
        assert_eq!(list.last().unwrap().1.end, whole.len() as u64);
        let cells: Vec<_> = list
            .iter()
            .map(|(c, r)| (*c, whole[r.start as usize..r.end as usize].to_vec()))
            .collect();
        let file = dir.join("limits.yfl");
        write_region(&cells, &file).unwrap();
        assert!(!Limits::open(&[file]).is_empty());
    }
    let list = std::fs::read(out.join("limits.list")).unwrap();
    assert!(read_list(&list[..list.len() - 1]).is_err());
}

/// A run of `places::write` that has to end: before, it could wait for ever.
fn write_in_time(name: &str, l: &[Place], broken: bool) -> yfgo_world::Result<u64> {
    let work = folder(name);
    let heap = Heap::new(&work.join("heap"), 1000)?;
    heap.put('v', l)?;
    let v = views(&work.join("qrank.csv.gz"));
    let out = work.join("out");
    if broken {
        std::fs::create_dir_all(out.join("places.000"))?; // where a file should be
    }
    let (tell, told) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = tell.send(places::write(&heap, &v, &out, 1 << 30, 0, 3).map_err(|e| e.to_string()));
    });
    told.recv_timeout(std::time::Duration::from_secs(60))
        .expect("it hangs")
        .map_err(|e| e.into())
}

#[test]
fn a_place_on_the_edge_of_a_degree_does_not_stop_the_world() {
    // Kept with seven figures after the point, the first one lies in the next degree.
    let mut l = vec![];
    for (i, at) in [
        (10.5, -6.000_000_01),
        (10.5, -5.5),
        (11.000_000_01, -5.5),
        (10.999_999_99, -5.5),
    ]
    .into_iter()
    .enumerate()
    {
        let mut p = Place::new(&format!("Edge {i}"), "shop", at);
        p.id = 1 << 63 | i as u64;
        l.push(p);
    }
    assert_eq!(write_in_time("edge", &l, false).unwrap(), 4);
}

#[test]
fn a_disk_that_cannot_be_written_ends_the_run() {
    let l: Vec<Place> = (0..60)
        .map(|i| {
            let mut p = Place::new(&format!("Shop {i}"), "shop", (i as f64 + 0.5, 10.5));
            p.id = 1 << 63 | i as u64;
            p
        })
        .collect();
    assert!(write_in_time("full", &l, true).is_err());
}
