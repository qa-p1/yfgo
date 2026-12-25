//! Whether what lies on the map can be found: takes places of real files, searches each the way people type, and counts.
//! `cargo run --release -p yfgo-core --example recall -- LON,LAT KM HOW_MANY FILE.yfs…`
#![allow(clippy::unwrap_used)]
use std::collections::BTreeMap;
use yfgo_core::search::words::plain;
use yfgo_core::search::{Ask, Index, Place};
use yfgo_core::{Bounds, Stop};

struct Dice(u64);
impl Dice {
    fn below(&mut self, n: usize) -> usize {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) as usize % n.max(1)
    }
}

/// The ways to type a name, with what each is called.
fn typed(name: &str, d: &mut Dice) -> Vec<(&'static str, String)> {
    let p = plain(name);
    let w: Vec<&str> = p.split(' ').filter(|w| !w.is_empty()).collect();
    let mut l = vec![("whole", p.clone())];
    if w.len() > 1 {
        l.push(("without the first word", w[1..].join(" ")));
        l.push(("without the last word", w[..w.len() - 1].join(" ")));
        l.push(("without spaces", w.concat()));
        l.push(("other way round", w.iter().rev().copied().collect::<Vec<_>>().join(" ")));
        l.push((
            "still typing",
            format!("{} {}", w[0], w[1].chars().take(3).collect::<String>()),
        ));
    }
    if w.len() > 2 {
        l.push(("first and last word", format!("{} {}", w[0], w[w.len() - 1])));
        l.push(("a word too many", format!("{p} shop")));
    }
    let k = (0..w.len()).max_by_key(|&i| w[i].len()).unwrap_or(0);
    if w[k].is_ascii() && w[k].len() > 4 {
        let mut c: Vec<char> = w[k].chars().collect();
        let i = 1 + d.below(c.len() - 2);
        match d.below(3) {
            0 => drop(c.remove(i)),
            1 => c.swap(i, i + 1),
            _ => c.insert(i, c[i]),
        }
        let bad: String = c.into_iter().collect();
        let all: Vec<&str> = w
            .iter()
            .enumerate()
            .map(|(i, x)| if i == k { bad.as_str() } else { x })
            .collect();
        l.push(("a wrong letter", all.join(" ")));
    }
    l
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let at = a[0]
        .split_once(',')
        .map(|(x, y)| (x.parse().unwrap(), y.parse().unwrap()))
        .unwrap();
    let (km, many): (f64, usize) = (a[1].parse().unwrap(), a[2].parse().unwrap());
    let files: Vec<_> = a[3..].iter().map(Into::into).collect();
    let index = Index::open(&files).unwrap();
    let b = Bounds::around(at, km * 1000.0);
    if let Ok(words) = std::env::var("ASK") {
        for w in words.split(';') {
            let r = index.find(
                &Ask {
                    words: w.into(),
                    me: Some(at),
                    view: b,
                    when: 1_798_000_000,
                    ..Ask::default()
                },
                &Stop::new(),
            );
            println!("== {w}: understood {:?}, meant {:?}", r.understood, r.meant);
            for h in r.lead.iter().chain(r.near.iter().take(6)).chain(r.far.iter().take(2)) {
                println!(
                    "  {} ({:.1} km) words {:.2} near {:.2} known {:.2}",
                    h.place.name,
                    h.metres / 1000.0,
                    h.why.words,
                    h.why.near,
                    h.why.known
                );
            }
        }
        return;
    }
    let mut all: Vec<Place> = index.on_map(b, 21.0, &[], 1_000_000);
    all.retain(|p| plain(&p.name).len() > 2);
    println!("{} places on the map", all.len());
    let mut d = Dice(7);
    let some: Vec<Place> = (0..many.min(all.len()))
        .map(|_| all[d.below(all.len())].clone())
        .collect();
    let asks: Vec<_> = some
        .iter()
        .flat_map(|p| typed(&p.name, &mut d).into_iter().map(move |t| (p, t)))
        .collect();
    let next = std::sync::atomic::AtomicUsize::new(0);
    let done = std::sync::Mutex::new(vec![]);
    std::thread::scope(|s| {
        for _ in 0..8 {
            s.spawn(|| loop {
                let i = next.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                let Some((p, (how, words))) = asks.get(i) else { return };
                let ask = Ask {
                    words: words.clone(),
                    me: Some(at),
                    view: b,
                    when: 1_798_000_000,
                    most: 24,
                    ..Ask::default()
                };
                let start = std::time::Instant::now();
                let r = index.find(&ask, &Stop::new());
                let took = start.elapsed().as_millis();
                let name = plain(&p.name);
                let rank = r.lead.iter().chain(&r.near).position(|h| {
                    h.place.id == p.id || h.more.contains(&p.id) || plain(&h.place.name) == name && h.metres < 60_000.0
                });
                // Other places that have all these words are as good an answer.
                let has = |n: &str| words.split(' ').all(|w| n.split(' ').any(|x| x.starts_with(w)));
                let good = r.near.iter().take(5).filter(|h| has(&plain(&h.place.name))).count();
                let rank = rank.or((good >= 5).then_some(4));
                let first = r.near.first().map_or(String::new(), |h| h.place.name.clone());
                done.lock()
                    .unwrap()
                    .push((*how, rank, took, words.clone(), p.name.clone(), first));
            });
        }
    });
    let mut by: BTreeMap<&str, (usize, usize, usize, usize)> = BTreeMap::new();
    let done = done.into_inner().unwrap();
    for x in &done {
        let e = by.entry(x.0).or_default();
        e.0 += 1;
        e.1 += x.1.is_some_and(|r| r < 1) as usize;
        e.2 += x.1.is_some_and(|r| r < 5) as usize;
        e.3 += x.1.is_some() as usize;
    }
    for (how, (n, one, five, any)) in by {
        let p = |x: usize| 100.0 * x as f64 / n as f64;
        println!(
            "{how}: first {:.0} %, in five {:.0} %, at all {:.0} % of {n}",
            p(one),
            p(five),
            p(any)
        );
    }
    let mut t: Vec<u128> = done.iter().map(|x| x.2).collect();
    t.sort_unstable();
    println!(
        "time: half in {} ms, 95 % in {} ms, the longest {} ms",
        t[t.len() / 2],
        t[t.len() * 95 / 100],
        t[t.len() - 1]
    );
    for x in done.iter().filter(|x| x.1.is_none()).take(60) {
        println!("  {}: \"{}\" for \"{}\", gave \"{}\"", x.0, x.3, x.4, x.5);
    }
}
