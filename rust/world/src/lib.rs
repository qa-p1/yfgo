//! Makes the monthly world files, on GitHub Actions. See "The world files" in `docs/architecture.md`.
pub mod copy;
pub mod foursquare;
pub mod limits;
pub mod list;
pub mod metro;
pub mod more;
pub mod overture;
pub mod pbf;
pub mod places;
pub mod planet;
pub mod release;
pub mod routes;
pub mod shops;
pub mod small;
pub mod source;

use release::To;
use serde_json::{json, Value};
use source::Far;

/// What went wrong, in words for the log.
pub type Fail = Box<dyn std::error::Error + Send + Sync>;
pub type Result<T> = std::result::Result<T, Fail>;

pub fn fail(why: impl Into<String>) -> Fail {
    why.into().into()
}

/// Unix seconds, for the day when the files are made.
pub fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

pub fn date(when: i64) -> String {
    let (y, m, d) = yfgo_core::geo::date(when.div_euclid(86_400));
    format!("{y:04}-{m:02}-{d:02}")
}

/// The newest planet file of a folder with one for each day, such as `https://build.protomaps.com/20261224.pmtiles`.
pub fn newest_map(base: &str, when: i64) -> Result<String> {
    (0..14)
        .map(|back| {
            let d = date(when - back * 86_400).replace('-', "");
            format!("{}/{d}.pmtiles", base.trim_end_matches('/'))
        })
        .find(|u| Far::is_there(u))
        .ok_or_else(|| fail(format!("{base} has no map of the last two weeks")))
}

/// The newest planet file of OpenStreetMap in its public bucket.
pub fn newest_planet(bucket: &str, when: i64) -> Result<String> {
    // One a week, named by its day.
    (0..45)
        .map(|back| {
            let d = date(when - back * 86_400);
            let short = d.replace('-', "");
            format!(
                "{}/planet/pbf/{}/planet-{}.osm.pbf",
                bucket.trim_end_matches('/'),
                &d[..4],
                &short[2..]
            )
        })
        .find(|u| Far::is_there(u))
        .ok_or_else(|| fail(format!("{bucket} has no planet file of the last weeks")))
}

/// What this run is made from. The first job writes it into the release, and every other job, also one that is started
/// again days later, reads it from there. So all parts are of the same files.
///
/// `foursquare` and `shops` are the other lists of places. A plan of before they were read gets them added.
pub fn plan(
    to: &To,
    map: &str,
    planet: &str,
    overture: Option<&str>,
    (foursquare, shops): (Option<&str>, Option<&str>),
    part: u64,
) -> Result<Value> {
    let lists = |mut v: Value| -> Result<Value> {
        if v.get("shops").is_none() {
            v["foursquare"] = json!(foursquare.map_or_else(foursquare::newest, |f| Ok(f.to_owned()))?);
            v["shops"] = json!(shops.map_or_else(shops::newest, |s| Ok(s.to_owned()))?);
            to.put_bytes("plan.json", serde_json::to_vec_pretty(&v)?)?;
        }
        Ok(v)
    };
    if let Some(b) = to.read("plan.json")? {
        return lists(serde_json::from_slice(&b)?);
    }
    let map = if map.ends_with(".pmtiles") {
        map.to_owned()
    } else {
        newest_map(map, now())?
    };
    let planet = if planet.ends_with(".pbf") {
        planet.to_owned()
    } else {
        newest_planet(planet, now())?
    };
    let overture = match overture {
        Some(o) => o.to_owned(),
        None => overture::newest()?,
    };
    let far = Far::open(&map)?;
    let id = map
        .rsplit('/')
        .next()
        .unwrap_or("")
        .trim_end_matches(".pmtiles")
        .to_owned();
    let v = json!({
        "part": part,
        "map": {"from": map, "size": far.size, "parts": far.size.div_ceil(part), "id": id},
        "planet": planet,
        "overture": overture,
    });
    lists(v)
}
