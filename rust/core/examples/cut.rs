//! Cuts a square out of a map file: `cut from.pmtiles to.pmtiles west south east north`.
use yfgo_core::area::{pieces, write_region, Go, Shape};

fn main() -> yfgo_core::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    let n: Vec<f64> = a.iter().skip(3).filter_map(|n| n.parse().ok()).collect();
    let [w, s, e, north] = n.as_slice() else {
        println!("cut from.pmtiles to.pmtiles west south east north");
        return Ok(());
    };
    let mut from = std::fs::File::open(&a[1])?;
    let p = pieces(&mut from, &Shape::square(*w, *s, *e, *north), 15)?;
    write_region(&mut from, &p, a[2].as_ref(), None, &mut |_| Go::On)?;
    println!("{} pieces, {} bytes", p.entries.len(), p.bytes);
    Ok(())
}
