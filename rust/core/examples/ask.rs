//! What a search index answers: `ask places.yfs lon lat words...`.
use yfgo_core::search::{kinds, Ask, Index};

fn main() -> yfgo_core::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 5 {
        println!("ask places.yfs lon lat words...");
        return Ok(());
    }
    let me = (a[2].parse().unwrap_or(0.0), a[3].parse().unwrap_or(0.0));
    let index = Index::open(&[a[1].as_str().into()])?;
    let ask = Ask {
        words: a[4..].join(" "),
        me: Some(me),
        view: yfgo_core::Bounds::around(me, 3000.0),
        when: 1_766_550_000,
        ..Ask::default()
    };
    let start = std::time::Instant::now();
    let found = index.find(&ask, &yfgo_core::Stop::new());
    println!("{:.1} ms", start.elapsed().as_secs_f64() * 1000.0);
    for h in &found.near {
        let kind = &kinds().about(h.place.kind).id;
        println!(
            "{} [{kind}] {} {:.0} m {:.2} {:?}",
            h.place.name,
            h.place.area,
            h.metres,
            h.why.score(),
            h.why
        );
    }
    Ok(())
}
