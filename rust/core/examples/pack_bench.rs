//! Time and memory of making the index of a large region: `pack_bench [places]`. Half of the places are on the map too.
use yfgo_core::area::format::{first, gzip, piece_of, Pack, Writer};
use yfgo_core::area::Shape;
use yfgo_core::mvt::{unworld, Kind, Maker, Value};
use yfgo_core::pack::cells::{by_cell, List, Load, Writer as Cells};
use yfgo_core::pack::{make_index, Work};
use yfgo_core::search::{osm_id, other_id, Place};
use yfgo_core::{tiles::File, Point, Stop};

struct Dice(u64);
impl Dice {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn part(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }
}

fn name(d: &mut Dice, words: usize) -> String {
    let parts = [
        "ka", "lo", "mi", "ra", "sen", "tar", "vi", "du", "bha", "ne", "gor", "pal", "shi", "wen", "zu", "eri",
    ];
    (0..words)
        .map(|_| {
            let w: String = (0..2 + d.next() % 3).map(|_| parts[d.next() as usize % 16]).collect();
            w[..1].to_uppercase() + &w[1..]
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn peak() -> String {
    let s = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    s.lines().find(|l| l.starts_with("VmHWM")).unwrap_or("").into()
}

fn main() -> yfgo_core::Result<()> {
    let n: usize = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(1_000_000);
    let dir = std::env::temp_dir().join("yfgo-pack-bench");
    let (map, cells) = (dir.join("map.pmtiles"), dir.join("cells"));
    if std::env::args().nth(2).as_deref() == Some("make") {
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir)?;
        let mut d = Dice(88172645463325252);
        let each = 40;
        let pieces = (n / 2 / each).next_power_of_two() as u64;
        // One block of pieces around Delhi.
        let start = yfgo_core::area::format::number(15, 23360, 13632) / pieces * pieces;
        let mut w = Writer::new(
            &map,
            (15, 15),
            [75.0, 26.0, 80.0, 31.0],
            1,
            Pack::Gzip,
            "{\"vector_layers\":[]}",
        )?;
        let mut all: Vec<Place> = vec![];
        let mut node = 1u64;
        assert!(start >= first(15));
        for id in start..start + pieces {
            let (z, x, y) = piece_of(id);
            let mut m = Maker::new();
            let at =
                |d: &mut Dice| -> Point { unworld(((x as f64 + d.part()) / 32768.0, (y as f64 + d.part()) / 32768.0)) };
            for i in 0..25 {
                let a = at(&mut d);
                let l: Vec<Point> = (0..12)
                    .map(|k| (a.0 + k as f64 * 0.0004, a.1 + d.part() * 0.0003))
                    .collect();
                let nm = name(&mut d, 2);
                let tags = [("kind", Value::Text("minor_road".into())), ("name", Value::Text(nm))];
                m.put("roads", i, Kind::Line, &[l], &tags, (z, x, y));
            }
            for i in 0..each {
                let p = at(&mut d);
                let nm = name(&mut d, 2);
                node += 1;
                let kind = ["cafe", "restaurant", "bank", "hotel", "pharmacy"][i % 5];
                let tags = [("kind", Value::Text(kind.into())), ("name", Value::Text(nm.clone()))];
                m.put("pois", osm_id('n', node), Kind::Point, &[vec![p]], &tags, (z, x, y));
                let mut q = Place::new(&nm, kind, p);
                q.id = osm_id('n', node);
                q.hours = "Mo-Su 09:00-21:00".into();
                all.push(q);
                let mut o = Place::new(&name(&mut d, 3), kind, at(&mut d));
                o.id = other_id(&o.name);
                o.phone = format!("+9111{:08}", d.next() % 100_000_000);
                o.website = format!("https://www.{}.example", o.name.replace(' ', "").to_lowercase());
                all.push(o);
            }
            for i in 0..80 {
                let p = at(&mut d);
                let tags = [("addr_housenumber", Value::Text(format!("{}", i * 3)))];
                m.put("buildings", 0, Kind::Point, &[vec![p]], &tags, (z, x, y));
            }
            w.put(z, x, y, &gzip(&m.finish()))?;
        }
        w.finish()?;
        let mut raw = vec![];
        let mut c = Cells::new(&mut raw);
        for (cell, l) in by_cell(all) {
            c.put(cell, &l)?;
        }
        std::fs::write(dir.join("list"), c.finish(1)?)?;
        std::fs::write(dir.join("raw"), raw)?;
        return Ok(());
    }
    let shape = Shape::square(75.0, 26.0, 80.0, 31.0);
    let list = List::read(&std::fs::read(dir.join("list"))?)?;
    let raw = std::fs::File::open(dir.join("raw"))?;
    let mut load = Load::begin(&cells, &list, &shape)?;
    for r in load.left() {
        use yfgo_core::area::Source;
        let b = raw.try_clone()?.load(r.start, r.end - r.start)?;
        load.give(r.start, &b)?;
    }
    println!("before: {}", peak());
    let map = File::open(&map)?;
    let work = Work {
        map: &map,
        places: Some((&list, &load)),
        shape: &shape,
        made: 1,
    };
    let start = std::time::Instant::now();
    let n = make_index(&work, &dir.join("places.yfs"), &Stop::new(), &mut |f| {
        if std::env::var("SHOW").is_ok() {
            println!("{f:.2} {:.1} s {}", start.elapsed().as_secs_f64(), peak());
        }
    })?;
    println!(
        "{n} places and streets in {:.1} s, {}",
        start.elapsed().as_secs_f64(),
        peak()
    );
    Ok(())
}
