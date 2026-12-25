//! Counts what the lists beside OpenStreetMap give for one area: `cargo run --example lists -- overture/ foursquare/ shops.zip`
use std::collections::BTreeMap;
use yfgo_core::search::place::flag;
use yfgo_core::search::{kinds, Place};
use yfgo_world::places::{join, Heap, Others, Views};
use yfgo_world::source::Far;
use yfgo_world::{foursquare, overture, shops, Result};

fn say(what: &str, l: &[Place]) {
    let seen = |p: &&Place| p.flags & flag::WEAK == 0 && kinds().about(p.kind).group != "noise";
    let mut by: BTreeMap<&str, usize> = BTreeMap::new();
    for p in l.iter().filter(seen) {
        *by.entry(kinds().about(p.kind).group.as_str()).or_default() += 1;
    }
    let n = |f: &dyn Fn(&&Place) -> bool| l.iter().filter(|p| f(p)).count();
    println!(
        "{what}: {} in all, {} on the map, {} with a phone, {} with hours, {} without a kind\n  {by:?}",
        l.len(),
        n(&|p| seen(p)),
        n(&|p| !p.phone.is_empty()),
        n(&|p| !p.hours.is_empty()),
        n(&|p| p.kind == kinds().other()),
    );
}

fn main() -> Result<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let heap = Heap::new(&std::env::temp_dir().join("yfgo-lists"), 1 << 28)?;
    overture::read(&overture::files(&a[0])?, 8, &heap)?;
    foursquare::read(&foursquare::files(&a[1])?, 8, &heap)?;
    shops::read(&a[2], 8, &heap)?;
    let views = Views::read(&Far::open(&a[3])?)?;
    let degrees = heap.close()?;
    let all = |from: char| -> Result<Vec<Place>> {
        let mut l = vec![];
        for d in &degrees {
            l.extend(heap.get(from, *d)?);
        }
        l.retain(|p| (77.0..=77.35).contains(&p.at.0) && (28.45..=28.75).contains(&p.at.1));
        Ok(l)
    };
    let of = |v: bool, a: bool, f: bool| -> Result<Vec<Place>> {
        let pick = |on: bool, c| if on { all(c) } else { Ok(vec![]) };
        let o = Others {
            shops: pick(a, 'a')?,
            overture: pick(v, 'v')?,
            foursquare: pick(f, 'f')?,
            old: pick(f, 'x')?,
            ..Others::default()
        };
        Ok(join(vec![], o, &views))
    };
    say("Overture", &of(true, false, false)?);
    say("and All the Places", &of(true, true, false)?);
    let l = of(true, true, true)?;
    say("and Foursquare", &l);
    for p in l.iter().step_by(l.len() / 25) {
        let b = kinds().about(p.kind);
        println!(
            "{} | {} | weak {} | {} | {}",
            p.name,
            b.id,
            p.flags & flag::WEAK > 0,
            p.phone,
            p.hours
        );
    }
    Ok(())
}
