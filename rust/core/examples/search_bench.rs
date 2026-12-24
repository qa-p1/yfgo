//! cargo run --release --example search_bench -- 5000000 : makes an index of so many made up places in 60 cities, and measures.
use std::time::Instant;
use yfgo_core::search::{kinds, Ask, Builder, Index, Place};
use yfgo_core::{Bounds, Stop};

struct Dice(u64);
impl Dice {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
    fn part(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }
}

const SYLLABLES: [&str; 48] = [
    "ra", "ma", "na", "pur", "gar", "kan", "del", "sha", "li", "bad", "vi", "ko", "tri", "ba", "zar", "chow", "ki",
    "lon", "ber", "ta", "sun", "mer", "os", "ne", "ga", "tu", "hin", "dra", "mo", "sel", "win", "ter", "ber", "lin",
    "go", "pal", "ni", "wa", "la", "jan", "path", "esh", "kri", "hna", "du", "rga", "ya", "mu",
];
const COMMON: [&str; 24] = [
    "Hotel",
    "Cafe",
    "Shri",
    "New",
    "Royal",
    "Sweets",
    "Medical",
    "Store",
    "Bank",
    "School",
    "Park",
    "Temple",
    "Restaurant",
    "House",
    "Palace",
    "Garden",
    "Market",
    "Road",
    "Clinic",
    "Garments",
    "Electronics",
    "Bakery",
    "Point",
    "City",
];
const CHAINS: [&str; 6] = [
    "Starbucks",
    "Apollo Pharmacy",
    "State Bank of India",
    "Domino's Pizza",
    "Indian Oil",
    "Haldiram's",
];

fn memory() -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("VmHWM"))?
                .split_whitespace()
                .nth(1)?
                .parse()
                .ok()
        })
        .unwrap_or(0)
        / 1024
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let n: usize = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(1_000_000);
    let to = std::env::temp_dir().join(format!("bench-{n}.yfs"));
    let mut r = Dice(1);
    let list: Vec<_> = kinds().all().map(|k| k.0).collect();
    let words: Vec<String> = (0..400_000)
        .map(|_| {
            let w: String = (0..2 + r.below(3)).map(|_| SYLLABLES[r.below(48)]).collect();
            w[..1].to_uppercase() + &w[1..]
        })
        .collect();
    let cities: Vec<(f64, f64)> = (0..60)
        .map(|_| (70.0 + r.part() * 18.0, 9.0 + r.part() * 22.0))
        .collect();
    if !to.exists() {
        let t = Instant::now();
        let mut b = Builder::new(&to)?;
        for i in 0..n {
            // Some cities are much larger than others, and dense in the middle.
            let c = cities[(r.part().powi(3) * 60.0) as usize % 60];
            let (a, d) = (r.part() * std::f64::consts::TAU, r.part().powi(2) * 0.35);
            let name = match r.below(20) {
                0 => CHAINS[r.below(6)].to_owned(),
                k => {
                    let own = &words[(r.part().powi(3) * 400_000.0) as usize];
                    let mut s = own.clone();
                    if k > 4 {
                        s = format!("{s} {}", COMMON[r.below(24)]);
                    }
                    if k > 13 {
                        s = format!("{} {s}", words[(r.part().powi(3) * 400_000.0) as usize]);
                    }
                    s
                }
            };
            let mut p = Place {
                kind: list[r.below(125)],
                ..Place::new(&name, "place", (c.0 + a.cos() * d, c.1 + a.sin() * d))
            };
            p.id = if r.below(5) == 0 {
                1 << 44 | (r.next() & 0x3_ffff_ffff)
            } else {
                yfgo_core::search::place::other_id(&i.to_string())
            };
            p.known = (r.part().powi(6) * 0.8) as f32;
            if r.below(10) < 8 {
                p.phone = format!("+91{}", 6_000_000_000 + r.next() % 3_999_999_999);
            }
            if r.below(10) < 4 {
                p.website = format!("https://www.{}.in/", name.to_lowercase().replace([' ', '\''], ""));
            }
            b.put(&p)?;
        }
        println!("put {:.1} s", t.elapsed().as_secs_f32());
        b.finish(0, &Stop::new())?;
        println!(
            "made in {:.1} s, {} MB on disk, at most {} MB of memory",
            t.elapsed().as_secs_f32(),
            std::fs::metadata(&to)?.len() / 1_000_000,
            memory()
        );
    }
    let t = Instant::now();
    let index = Index::open(std::slice::from_ref(&to))?;
    println!(
        "{} places, {} MB, opened in {:.1} ms",
        index.len(),
        std::fs::metadata(&to)?.len() / 1_000_000,
        t.elapsed().as_secs_f32() * 1000.0
    );
    let me = cities[0];
    let mut all = vec![];
    for q in [
        "s",
        "st",
        "sta",
        "star",
        "starb",
        "starbucks",
        "strabucks",
        "hotel",
        "hotel ra",
        "royal garden",
        "cafe",
        "medical store",
        "apolo farmacy",
        "krihna sweets",
        "delgar",
        "new city school",
        "rajan",
        "zzkqj",
        "state bank of india",
        "मेडिकल",
    ] {
        let ask = Ask {
            words: q.into(),
            me: Some(me),
            view: Bounds::around(me, 5000.0),
            when: 1_766_000_000,
            ..Ask::default()
        };
        let mut best = f32::MAX;
        let mut first = 0.0;
        let mut a = Default::default();
        for i in 0..3 {
            let t = Instant::now();
            a = index.find(&ask, &Stop::new());
            let ms = t.elapsed().as_secs_f32() * 1000.0;
            if i == 0 {
                first = ms;
            }
            best = best.min(ms);
        }
        all.push(best);
        let top: Vec<String> = a
            .near
            .iter()
            .take(3)
            .map(|h| format!("{} {:.0} m", h.place.name, h.metres))
            .collect();
        println!(
            "{q:22} first {first:6.1} ms, then {best:6.1} ms  {}{}",
            top.join(", "),
            if a.cut { " (cut)" } else { "" }
        );
    }
    all.sort_by(f32::total_cmp);
    println!(
        "middle {:.1} ms, worst {:.1} ms, memory {} MB",
        all[all.len() / 2],
        all[all.len() - 1],
        memory()
    );
    let t = Instant::now();
    let k = kinds().named("pharmacy").into_iter().collect::<Vec<_>>();
    let l = index.near(me, &k, 5000.0, 20);
    println!("near {} in {:.2} ms", l.len(), t.elapsed().as_secs_f32() * 1000.0);
    Ok(())
}
