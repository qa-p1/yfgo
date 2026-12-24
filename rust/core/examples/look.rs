//! cargo run --example look -- map.pmtiles : which layers and tags a map has, with examples.
use std::collections::BTreeMap;
use yfgo_core::{area::format::unpack, mvt, tiles::File};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let f = File::open(std::path::Path::new(&std::env::args().nth(1).ok_or("a map file")?))?;
    let mut seen: BTreeMap<String, BTreeMap<String, (usize, std::collections::BTreeSet<String>)>> = BTreeMap::new();
    f.each(&mut |e, b| {
        let (z, x, y) = yfgo_core::area::format::piece_of(e.id);
        if z < f.head.zoom.1 {
            return Ok(());
        }
        for l in mvt::read(&unpack(b, f.head.tiles, 64 << 20)?, z, x, y, &[])? {
            for t in &l.features {
                for (k, v) in l.tags(t) {
                    let s = seen.entry(l.name.clone()).or_default().entry(k.into()).or_default();
                    s.0 += 1;
                    if s.1.len() < 60 {
                        s.1.insert(match v {
                            mvt::Value::Text(t) => t.clone(),
                            mvt::Value::Number(n) => n.to_string(),
                            mvt::Value::Bool(b) => b.to_string(),
                        });
                    }
                }
            }
        }
        Ok(())
    })?;
    for (l, tags) in seen {
        println!("# {l}");
        for (k, (n, v)) in tags {
            println!(
                "  {k} {n}: {}",
                v.into_iter()
                    .collect::<Vec<_>>()
                    .join(" | ")
                    .chars()
                    .take(400)
                    .collect::<String>()
            );
        }
    }
    Ok(())
}
