//! The small world that is inside the app: the map of all countries from far, and the most known places.
use crate::places::read_famous;
use crate::source::Far;
use crate::{fail, Result};
use std::path::Path;
use yfgo_core::area::borders::Lands;
use yfgo_core::area::{pieces, write_region, Go, Shape};
use yfgo_core::pack::pieces::Areas;
use yfgo_core::search::index::File;
use yfgo_core::search::{kinds, Builder, Place};
use yfgo_core::{zones, Stop};

/// How many places are in it: about 470 bytes each, and map and places together stay under 25 MB of the app.
pub const MANY: usize = 21_000;
/// Languages of names that it keeps.
#[rustfmt::skip]
const LANGUAGES: [&str; 42] = [
    "en", "hi", "pa", "bn", "ta", "te", "mr", "gu", "ur", "es", "fr", "de", "pt", "it", "nl", "pl", "tr", "ar", "ru", "uk", "id",
    "vi", "th", "ja", "zh", "ko", "fa", "he", "el", "cs", "sk", "hu", "ro", "bg", "sr", "hr", "sv", "da", "nb", "fi", "ms", "alt",
];

/// The map from zoom 0 to the deepest that fits into `most` bytes, zoom 6 at the deepest.
pub fn map(far: &mut Far, to: &Path, most: u64) -> Result<u8> {
    let world = Shape::square(-179.9999, -85.0511, 179.9999, 85.0511);
    for z in (3..=6).rev() {
        let p = pieces(far, &world, z)?;
        eprintln!("zoom {z}: {} bytes", p.bytes);
        if p.bytes <= most || z == 3 {
            let _ = std::fs::remove_file(to);
            write_region(far, &p, to, None, &mut |_| Go::On)?;
            return Ok(z);
        }
    }
    Err(fail("no zoom fits"))
}

/// Where a famous place is, in words: "Rajasthan, India" for a city, "Agra, India" for a sight.
fn area(p: &Place, towns: &Areas, lands: &Lands) -> String {
    let kind = kinds().about(p.kind);
    let country = lands
        .get(zones::country(p.at))
        .map(|l| l.name_in("en").to_owned())
        .unwrap_or_default();
    let near = match kind.id.as_str() {
        "country" => return String::new(),
        "state" => String::new(),
        _ if kind.group == "area" => lands
            .get(zones::state(p.at))
            .map(|s| s.name_in("en").to_owned())
            .unwrap_or_default(),
        _ => towns.whole(p.at, &p.name),
    };
    match (near.is_empty(), country.is_empty()) {
        (false, false) if near != country => format!("{near}, {country}"),
        (false, _) => near,
        _ => country,
    }
}

/// Keeps the ones to have on every device. Countries always, then big cities before a village that is read about a lot.
fn best(l: &mut Vec<Place>, many: usize) {
    let rank = |p: &Place| {
        p.known
            + match kinds().about(p.kind).id.as_str() {
                "country" => 2.0,
                "state" => 0.6,
                "city" => 0.25,
                "airport" => 0.15,
                "town" => 0.05,
                _ => 0.0,
            }
    };
    l.sort_by(|a, b| rank(b).total_cmp(&rank(a)).then(a.id.cmp(&b.id)));
    l.dedup_by_key(|p| p.id);
    l.truncate(many);
}

/// Makes a small world smaller, without the places of the whole world at hand.
pub fn shrink(from: &Path, to: &Path, many: usize, made: i64) -> Result<usize> {
    let f = File::open(from)?;
    let mut l: Vec<Place> = (0..f.len()).filter_map(|i| f.place(i)).collect();
    best(&mut l, many);
    let mut b = Builder::new(to)?;
    l.iter().try_for_each(|p| b.put(p))?;
    let n = b.len();
    b.finish(made, &Stop::new())?;
    Ok(n)
}

/// The most known places of `famous` as a search index.
pub fn places(famous: &Path, borders: &Path, to: &Path, made: i64) -> Result<usize> {
    let mut l = read_famous(famous)?;
    let lands = Lands::read(&std::fs::read(borders)?)?;
    best(&mut l, MANY);
    let k = kinds();
    let mut towns = Areas::default();
    l.iter().for_each(|p| towns.put(p));
    let mut b = Builder::new(to)?;
    for mut p in l {
        p.area = area(&p, &towns, &lands);
        p.names.retain(|n| LANGUAGES.contains(&n.0.as_str()));
        p.more
            .retain(|m| matches!(m.0.as_str(), "ele" | "height" | "iata" | "population" | "heritage"));
        (p.phone, p.brand, p.street, p.house, p.postcode) = Default::default();
        // Capitals and millions of readers are known, also where nobody counted.
        if k.about(p.kind).id == "country" {
            p.known = p.known.max(0.95);
        }
        b.put(&p)?;
    }
    let n = b.len();
    b.finish(made, &Stop::new())?;
    Ok(n)
}
