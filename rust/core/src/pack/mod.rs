//! Makes the search index of a region: from the places of the world, from the pieces of the map, or from both, each place
//! once.
pub mod cells;
pub mod join;
pub mod pieces;

use crate::area::Shape;
use crate::pack::cells::{List, Load};
use crate::pack::join::{Grid, Key};
use crate::pack::pieces::{on_map, Found};
use crate::search::kinds::kinds;
use crate::search::place::{flag, Place};
use crate::search::{Builder, Ready};
use crate::tiles::File;
use crate::{Result, Stop};
use std::collections::HashSet;
use std::path::Path;

/// What the index of a region is made from.
pub struct Work<'a> {
    /// The map of the region, written before.
    pub map: &'a File,
    /// The loaded squares of the world's places with their list. Without them the map alone gives fewer places.
    pub places: Option<(&'a List, &'a Load)>,
    pub shape: &'a Shape,
    pub made: i64,
}

/// Writes `places.yfs`. `on` gets how much is done, 0 to 1. Gives back how many places and streets are in it.
pub fn make_index(work: &Work, to: &Path, stop: &Stop, on: &mut dyn FnMut(f32)) -> Result<usize> {
    let mut index = Builder::new(to)?;
    let done = fill(work, &mut index, stop, on);
    let n = index.len();
    if let Err(e) = done {
        index.forget();
        return Err(e);
    }
    on(0.75);
    index.finish(work.made, stop)?;
    on(1.0);
    Ok(n)
}

/// Writes an index from the places of the world alone: all of the loaded squares, for a place without a saved map.
pub fn make_places(list: &List, load: &Load, to: &Path, made: i64, stop: &Stop) -> Result<usize> {
    let mut index = Builder::new(to)?;
    let mut areas = pieces::Areas::default();
    let mut fill = || -> Result<()> {
        load.raw(list, stop, &mut |b| {
            if pieces::Areas::takes(list.kind(b)?) {
                areas.put(&list.place(b)?);
            }
            Ok(())
        })?;
        // Some thousand places at a time, on all cores.
        let mut heap: Vec<Vec<Vec<u8>>> = vec![vec![]];
        let mut give = |heap: &mut Vec<Vec<Vec<u8>>>| -> Result<()> {
            for r in crate::many::many(heap, |l| -> Result<Ready> {
                let (areas, mut out) = (areas.clone(), Ready::default());
                for b in l {
                    let mut p = list.place(b)?;
                    if p.area.is_empty() || !p.area.contains(',') {
                        p.area = areas.of(p.at, &p.name);
                    }
                    out.put(&p);
                }
                Ok(out)
            }) {
                index.take(r?)?;
            }
            *heap = vec![vec![]];
            Ok(())
        };
        let most = crate::many::threads() * 2;
        load.raw(list, stop, &mut |b| {
            if heap.last().is_none_or(|l| l.len() >= 4096) {
                if heap.len() >= most {
                    give(&mut heap)?;
                } else {
                    heap.push(vec![]);
                }
            }
            if let Some(l) = heap.last_mut() {
                l.push(b.into());
            }
            Ok(())
        })?;
        give(&mut heap)
    };
    if let Err(e) = fill() {
        index.forget();
        return Err(e);
    }
    let n = index.len();
    index.finish(made, stop)?;
    Ok(n)
}

fn fill(work: &Work, index: &mut Builder, stop: &Stop, on: &mut dyn FnMut(f32)) -> Result<()> {
    let found = pieces::read(work.map, index, stop, &mut |f| on(f * 0.5))?;
    let mut left: HashSet<u64> = found.places.ids().into_iter().collect();
    if let Some((list, load)) = work.places {
        // Which places of the map does the world not know? Only those can be the same as another under another number.
        load.each(list, stop, &mut |p| {
            left.remove(&p.id);
            Ok(())
        })?;
        on(0.6);
        let (mut grid, mut ids) = (Grid::default(), vec![]);
        for id in found.places.ids().into_iter().filter(|i| left.contains(i)) {
            if let Some(p) = found.places.get(id) {
                grid.put(Key::of(&p));
                ids.push(id);
            }
        }
        let z = work.map.head.zoom.1;
        let cover = work.shape.cover((z, z));
        let inside = |p: &Place| {
            let (x, y) = crate::mvt::piece(z, p.at);
            let n = crate::area::format::number(z, x, y);
            let i = cover.partition_point(|r| r.end <= n);
            cover.get(i).is_some_and(|r| r.contains(&n)) || on_map(work.map, p.at)
        };
        load.each(list, stop, &mut |mut p| {
            if let Some(m) = found.places.get(p.id) {
                merge(&mut p, m);
            } else if !inside(&p) {
                return Ok(());
            } else if !p.is_osm() {
                // A newer map has it already.
                if let Some(id) = grid.same(&Key::of(&p)).and_then(|i| ids.get(i)) {
                    if left.remove(id) {
                        if let Some(mut m) = found.places.get(*id) {
                            add_other(&mut m, p);
                            return put(index, m, &found);
                        }
                    }
                    return Ok(());
                }
            }
            put(index, p, &found)
        })?;
    }
    on(0.7);
    for id in found.places.ids() {
        if left.contains(&id) {
            if let Some(p) = found.places.get(id) {
                put(index, p, &found)?;
            }
        }
    }
    Ok(())
}

fn put(index: &mut Builder, mut p: Place, found: &Found) -> Result<()> {
    if let Some(m) = found.sizes.get(&p.id).filter(|m| **m > 0.0) {
        if p.more("area").is_none() {
            p.more.push(("area".into(), format!("{m:.0}")));
        }
    }
    let near = if kinds().about(p.kind).group == "area" {
        found.areas.whole(p.at, &p.name)
    } else {
        found.areas.of(p.at, &p.name)
    };
    if p.area.is_empty() || !p.area.contains(',') && near.contains(&p.area) {
        p.area = near;
    }
    index.put(&p)
}

/// The place of the world gets what the newer map says about it.
fn merge(p: &mut Place, m: Place) {
    p.at = m.at;
    if !m.name.is_empty() && m.name != p.name {
        p.name = m.name;
    }
    for n in m.names {
        if !p.names.contains(&n) {
            p.names.push(n);
        }
    }
    if p.kind == kinds().other() {
        p.kind = m.kind;
    }
    for (k, v) in m.more {
        if p.more(&k).is_none() {
            p.more.push((k, v));
        }
    }
    p.known = p.known.max(m.known);
}

/// What another list knows and OpenStreetMap does not. OpenStreetMap keeps the name, the position and what it has.
pub fn add_other(p: &mut Place, o: Place) {
    if p.phone.is_empty() && !o.phone.is_empty() {
        p.phone = o.phone;
        p.flags |= flag::PHONE_OVERTURE;
    }
    if p.website.is_empty() && !o.website.is_empty() {
        p.website = o.website;
        p.flags |= flag::WEB_OVERTURE;
    }
    if p.hours.is_empty() && !o.hours.is_empty() {
        p.hours = o.hours;
        p.flags |= flag::HOURS_OTHER;
    }
    if p.street.is_empty() && !o.street.is_empty() {
        p.street = o.street;
        p.house = o.house;
        p.flags |= flag::ADDRESS_OVERTURE;
    }
    if p.postcode.is_empty() {
        p.postcode = o.postcode;
    }
    if p.brand.is_empty() {
        p.brand = o.brand;
    }
    if p.wikidata.is_empty() {
        p.wikidata = o.wikidata;
    }
    if p.kind == kinds().other() {
        p.kind = o.kind;
    }
    let low = |s: &str| s.to_lowercase();
    if low(&o.name) != low(&p.name) && !o.name.is_empty() && !p.names.iter().any(|n| low(&n.1) == low(&o.name)) {
        p.names.push(("alt".into(), o.name));
    }
    for n in o.names {
        if !p.names.iter().any(|q| q.0 == n.0) {
            p.names.push(n);
        }
    }
    p.known = p.known.max(o.known).max(p.completeness());
}

#[cfg(test)]
mod tests;
