//! Makes the search index of a map file and says how long it took: `make_index map.pmtiles places.yfs`.
fn main() -> yfgo_core::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    let [_, map, to] = a.as_slice() else {
        println!("make_index map.pmtiles places.yfs");
        return Ok(());
    };
    let map = yfgo_core::tiles::File::open(map.as_ref())?;
    let b = map.head.bounds;
    let work = yfgo_core::pack::Work {
        map: &map,
        places: None,
        shape: &yfgo_core::area::Shape::square(b[0], b[1], b[2], b[3]),
        made: 0,
    };
    let start = std::time::Instant::now();
    let n = yfgo_core::pack::make_index(&work, to.as_ref(), &yfgo_core::Stop::new(), &mut |_| {})?;
    println!("{n} places and streets in {} ms", start.elapsed().as_millis());
    Ok(())
}
