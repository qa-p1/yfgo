//! What the smaller lists give, by the files of `src/more.rs` on this machine: `more GEONAMES.zip POSTCODES.zip CHARGERS.tar.gz
//! TRAVEL.xml.bz2 LON LAT`. Prints how many there are and some around a point.
use yfgo_world::more;
use yfgo_world::places::Heap;

fn main() -> yfgo_world::Result<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let heap = Heap::new(&std::env::temp_dir().join("yfgo-more"), 1 << 28)?;
    more::read([&a[0], &a[1], &a[2], &a[3]], &heap)?;
    let at = (a[4].parse().unwrap_or(77.2), a[5].parse().unwrap_or(28.6));
    let d = yfgo_core::pack::cells::cell_of(at) / 16;
    println!("{} degrees", heap.close()?.len());
    for from in ['g', 'c', 'w'] {
        let mut l = heap.get(from, d)?;
        println!("== {from}: {} in this degree", l.len());
        l.sort_by(|a, b| yfgo_core::metres(a.at, at).total_cmp(&yfgo_core::metres(b.at, at)));
        for p in l.iter().take(12) {
            println!(
                "{} | {} | {} | {:?} | {:?}",
                p.name,
                yfgo_core::search::kinds().about(p.kind).id,
                p.area,
                p.names,
                p.more
            );
        }
    }
    Ok(())
}
