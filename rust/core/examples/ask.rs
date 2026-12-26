//! What search indexes answer: `ask places.yfs,world.yfs lon lat "first words" "second words"...`.
use yfgo_core::search::{kinds, Ask, Hit, Index};

fn main() -> yfgo_core::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 5 {
        println!("ask places.yfs[,more.yfs] lon lat words...");
        return Ok(());
    }
    let me = (a[2].parse().unwrap_or(0.0), a[3].parse().unwrap_or(0.0));
    let files: Vec<std::path::PathBuf> = a[1].split(',').map(Into::into).collect();
    let index = Index::open(&files)?;
    let show = |what: &str, h: &Hit| {
        let kind = &kinds().about(h.place.kind).id;
        println!(
            "  {what} {} [{kind}] {} {:.0} km, words {:.2} known {:.2} score {:.2}",
            h.place.name,
            h.place.area,
            h.metres / 1000.0,
            h.why.words,
            h.why.known,
            h.why.score(),
        );
    };
    for words in &a[4..] {
        let ask = Ask {
            words: words.clone(),
            me: Some(me),
            view: yfgo_core::Bounds::around(me, 3000.0),
            when: 1_766_550_000,
            ..Ask::default()
        };
        let start = std::time::Instant::now();
        let found = index.find(&ask, &yfgo_core::Stop::new());
        let chips: Vec<&str> = found.understood.iter().map(|c| c.text.as_str()).collect();
        println!(
            "{words}: {:.1} ms {chips:?} look {:?}",
            start.elapsed().as_secs_f64() * 1000.0,
            found.look
        );
        found.lead.iter().for_each(|h| show("lead", h));
        found.near.iter().take(4).for_each(|h| show("near", h));
        found.far.iter().take(3).for_each(|h| show("far ", h));
    }
    Ok(())
}
