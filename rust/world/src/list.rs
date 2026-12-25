//! `world.json`, the small list that the app reads. It is written last, so the app never sees half a world.
use crate::release::{Asset, To};
use crate::{fail, Result};
use serde_json::{json, Value};
use std::collections::BTreeMap;

/// Square kilometres of land, for the guess of a size while a finger draws.
const LAND: f64 = 149e6;

/// All parts of one set in their order. An error when one is missing or has another size than it must have.
fn parts(there: &BTreeMap<String, Asset>, name: &str, part: u64) -> Result<(Vec<String>, u64)> {
    let mut urls = vec![];
    let mut size = 0;
    let of = |n: usize| there.get(&format!("{name}.{n:03}"));
    while let Some(a) = of(urls.len()) {
        urls.push(a.url.clone());
        size += a.size;
        if of(urls.len()).is_some() && a.size != part {
            return Err(fail(format!("part {} of {name} is not whole", urls.len() - 1)));
        }
    }
    let many = there
        .keys()
        .filter(|k| {
            k.strip_prefix(name)
                .and_then(|r| r.strip_prefix('.'))
                .is_some_and(|r| r.len() == 3 && r.bytes().all(|b| b.is_ascii_digit()))
        })
        .count();
    if urls.is_empty() || many != urls.len() {
        return Err(fail(format!(
            "{name} has {} parts in a row, and {many} in all",
            urls.len()
        )));
    }
    Ok((urls, size))
}

/// `plan`: what [`crate::plan`] wrote at the beginning.
pub fn list(to: &To, plan: &Value, made: &str) -> Result<Value> {
    let there = to.list()?;
    let part = plan["part"]
        .as_u64()
        .ok_or_else(|| fail("the plan has no size of a part"))?;
    let url = |n: &str| {
        there
            .get(n)
            .map(|a| a.url.clone())
            .ok_or_else(|| fail(format!("{n} is missing")))
    };
    let (map, map_size) = parts(&there, "map", part)?;
    if Some(map_size) != plan["map"]["size"].as_u64() {
        return Err(fail(format!(
            "the map has {map_size} bytes and not {}",
            plan["map"]["size"]
        )));
    }
    let sums = (0..map.len())
        .map(|n| url(&format!("map.sums.{n:03}")))
        .collect::<Result<Vec<_>>>()?;
    let (routes, routes_size) = parts(&there, "routes", part)?;
    let routes_list: Value = serde_json::from_slice(&to.read("routes.list")?.unwrap_or_default())
        .map_err(|_| fail("routes.list is missing or broken"))?;
    if routes_list["size"].as_u64() != Some(routes_size) {
        return Err(fail("the routes are not whole"));
    }
    let (places, places_size) = parts(&there, "places", part)?;
    let places_list = yfgo_core::pack::cells::List::read(&to.read("places.list")?.unwrap_or_default())?;
    if places_list.size() != places_size {
        return Err(fail("the places are not whole"));
    }
    let per = |n: u64| (n as f64 / LAND * 10.0).round() / 10.0;
    let mut v = json!({
        "v": 1,
        "made": made,
        "sets": {
            "map": {"part": part, "size": map_size, "parts": map, "sums": sums, "id": plan["map"]["id"]},
            "routes": {"part": part, "size": routes_size, "parts": routes, "list": url("routes.list")?, "per_km2": per(routes_size)},
            "places": {"part": part, "size": places_size, "parts": places, "list": url("places.list")?, "per_km2": per(places_size)},
        },
        "small": {"map": url("world-small.pmtiles")?, "places": url("world-small.yfs")?},
    });
    // An app without them shows no lanes and says that heights are not known, so a world without them is still whole.
    if let Some(l) = to.read("limits.list")? {
        let (limits, size) = parts(&there, "limits", part)?;
        if yfgo_core::route::limits::read_list(&l)?.last().map_or(0, |c| c.1.end) != size {
            return Err(fail("the limits are not whole"));
        }
        v["sets"]["limits"] =
            json!({"part": part, "size": size, "parts": limits, "list": url("limits.list")?, "per_km2": per(size)});
    }
    Ok(v)
}
