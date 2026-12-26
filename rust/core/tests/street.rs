//! Where no map is saved, the street at a point comes from the one piece of the map that it lies in. It has to be the
//! one that the index of a saved map says for the same point.
#![allow(clippy::unwrap_used)]
use yfgo_core::pack::pieces::street_at;
use yfgo_core::search::Index;
use yfgo_core::tiles::Tiles;

fn region(name: &str) -> std::path::PathBuf {
    format!("{}/../../test/region/delhi/{name}", env!("CARGO_MANIFEST_DIR")).into()
}

#[test]
fn a_piece_of_the_map_says_the_same_as_the_index() {
    let map = Tiles::open(&[region("map.pmtiles")]).unwrap();
    let index = Index::open(&[region("places.yfs")]).unwrap();
    let (west, south, east, north) = (77.200, 28.615, 77.235, 28.642);
    let (mut streets, mut same) = (0, 0);
    for i in 0..900 {
        let at = (
            west + (east - west) * (i % 30) as f64 / 30.0,
            south + (north - south) * (i / 30) as f64 / 30.0,
        );
        let n = 32_768.0;
        let x = ((at.0 + 180.0) / 360.0 * n) as u32;
        let y = ((1.0 - at.1.to_radians().tan().asinh() / std::f64::consts::PI) / 2.0 * n) as u32;
        let Some(piece) = map.get(15, x, y) else { continue };
        let said = index.at(at);
        let found = street_at(&piece, 15, x, y, at).unwrap();
        if said.street.is_empty() {
            continue;
        }
        streets += 1;
        same += found.is_some_and(|f| f.0 == said.street) as usize;
    }
    assert!(streets > 300, "too few to say anything: {streets}");
    // Beside the edge of a piece the nearest street can lie in the next one.
    assert!(same * 100 >= streets * 93, "{same} of {streets}");
}
