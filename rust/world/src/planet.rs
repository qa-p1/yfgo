//! The places of OpenStreetMap: everything with a tag that people look for, with its hours, phone and names.
use crate::pbf::{each_block, parts, Block, Wanted};
use crate::places::Heap;
use crate::source::Far;
use crate::{fail, Result};
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Write};
use std::path::Path;
use std::sync::Mutex;
use yfgo_core::search::{osm_id, Place};

/// Keys that make a thing a place. `Place::from_tags` decides about the rest.
fn is_key(k: &str) -> bool {
    matches!(
        k,
        "amenity"
            | "shop"
            | "tourism"
            | "historic"
            | "leisure"
            | "railway"
            | "public_transport"
            | "aeroway"
            | "healthcare"
            | "office"
            | "natural"
            | "emergency"
            | "craft"
            | "club"
            | "place"
            | "man_made"
            | "military"
            | "waterway"
    )
}

/// A place as bytes without its position, which is found later.
struct Waiting {
    file: BufWriter<File>,
    count: u32,
}

impl Waiting {
    fn put(&mut self, p: &Place) -> Result<u32> {
        let mut b = vec![];
        p.write(p.kind.0 as u64, &mut b);
        self.file.write_all(&(b.len() as u32).to_le_bytes())?;
        self.file.write_all(&b)?;
        self.count += 1;
        Ok(self.count - 1)
    }
}

/// Up to four points of a line, spread over it: their middle is close to the middle of the building.
fn some<T: Copy>(l: &[T]) -> Vec<T> {
    // A closed line says its first point twice.
    let n = l.len().saturating_sub(1).max(1).min(l.len());
    if n <= 4 {
        l[..n].to_vec()
    } else {
        (0..4).map(|i| l[i * n / 4]).collect()
    }
}

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

/// Reads the whole file and puts each place into its square.
pub fn read(far: &Far, work: &Path, threads: usize, out: &Heap) -> Result<u64> {
    let (lines, groups) = parts(far)?;
    eprintln!("points end at {lines}, lines at {groups}, all {}", far.size);
    let file = work.join("waiting");
    let waiting = Mutex::new(Waiting {
        file: BufWriter::with_capacity(1 << 20, File::create(&file)?),
        count: 0,
    });
    // What a place waits for: the number of a line or point, and the place.
    let (ways, nodes) = (Mutex::new(vec![]), Mutex::new(vec![]));
    let none: &(dyn Fn(u64) -> bool + Sync) = &|_| false;

    let key: Wanted = &is_key;
    each_block(far, (groups, far.size), threads, "groups", &|b: &Block| {
        b.read(key, none, None, &mut |t| {
            if t.kind != 'r' || t.tags.iter().any(|t| t.0 == "place" || t.1 == "administrative") {
                return Ok(());
            }
            if let Some(p) = Place::from_tags(osm_id('r', t.id), (0.0, 0.0), &t.tags) {
                let i = lock(&waiting).put(&p)?;
                let l: Vec<u64> = t.refs.iter().filter(|r| r.0 == 'w').map(|r| r.1).take(4).collect();
                if l.is_empty() {
                    let l = t.refs.iter().filter(|r| r.0 == 'n').take(2);
                    lock(&nodes).extend(l.map(|r| (r.1, i)));
                } else {
                    lock(&ways).extend(l.into_iter().map(|w| (w, i)));
                }
            }
            Ok(())
        })
    })?;
    let mut ways = std::mem::take(&mut *lock(&ways));
    ways.sort_unstable();
    let of = |id: u64| {
        let from = ways.partition_point(|w| w.0 < id);
        ways[from..].iter().take_while(move |w| w.0 == id).map(|w| w.1)
    };
    let need: &(dyn Fn(u64) -> bool + Sync) = &|id| ways.binary_search_by_key(&id, |w| w.0).is_ok();
    each_block(far, (lines, groups + (64 << 20)), threads, "lines", &|b: &Block| {
        let mut wait: Vec<(u64, u32)> = vec![];
        b.read(key, need, None, &mut |t| {
            if t.kind != 'w' || t.refs.is_empty() {
                return Ok(());
            }
            let l = some(&t.refs);
            for i in of(t.id) {
                wait.extend(l.iter().take(2).map(|r| (r.1, i)));
            }
            if t.tags.iter().any(|t| is_key(t.0)) {
                if let Some(p) = Place::from_tags(osm_id('w', t.id), (0.0, 0.0), &t.tags) {
                    let i = lock(&waiting).put(&p)?;
                    wait.extend(l.iter().map(|r| (r.1, i)));
                }
            }
            Ok(())
        })?;
        lock(&nodes).extend(wait);
        Ok(())
    })?;
    drop(ways);
    let count = {
        let mut w = lock(&waiting);
        w.file.flush()?;
        w.count as usize
    };
    let mut nodes = std::mem::take(&mut *lock(&nodes));
    nodes.sort_unstable();
    // A block near the border between two parts is read in both, so a line may ask for its points twice.
    nodes.dedup();
    eprintln!("{count} places wait for {} points", nodes.len());
    let sums = Mutex::new(vec![(0i64, 0i64, 0u32, 0i64); count]);
    let found = Mutex::new(0u64);
    let point_key: Wanted = &|k| is_key(k) || k == "highway";
    each_block(far, (0, lines + (64 << 20)), threads, "points", &|b: &Block| {
        let mut at: Option<usize> = None;
        let mut here: Vec<(u32, i64, i64)> = vec![];
        let mut places = vec![];
        b.read(
            point_key,
            none,
            Some(&mut |id, x, y| {
                let mut i = at.unwrap_or_else(|| nodes.partition_point(|n| n.0 < id));
                // Points come in the order of their numbers, but a file may break that.
                if i > 0 && nodes[i - 1].0 >= id {
                    i = nodes.partition_point(|n| n.0 < id);
                }
                while nodes.get(i).is_some_and(|n| n.0 < id) {
                    i += 1;
                }
                while let Some(n) = nodes.get(i).filter(|n| n.0 == id) {
                    here.push((n.1, x, y));
                    i += 1;
                }
                at = Some(i);
            }),
            &mut |t| {
                if let (Some(at), 'n') = (t.at, t.kind) {
                    // Of all things on a street only stops are places.
                    if t.tags.iter().any(|t| is_key(t.0) || *t == ("highway", "bus_stop")) {
                        places.extend(Place::from_tags(osm_id('n', t.id), at, &t.tags));
                    }
                }
                Ok(())
            },
        )?;
        if !here.is_empty() {
            let mut s = lock(&sums);
            for (i, x, y) in here {
                let s = &mut s[i as usize];
                // Over the line of 180 degrees all go to the side of the first.
                if s.2 == 0 {
                    s.3 = x;
                }
                let x = if x - s.3 > 1_800_000_000 {
                    x - 3_600_000_000
                } else if x - s.3 < -1_800_000_000 {
                    x + 3_600_000_000
                } else {
                    x
                };
                s.0 += x;
                s.1 += y;
                s.2 += 1;
            }
        }
        *lock(&found) += places.len() as u64;
        out.put('o', &places)
    })?;
    drop(nodes);
    // Now every waiting place knows where it is.
    let sums = std::mem::take(&mut *lock(&sums));
    let list: Vec<_> = yfgo_core::search::kinds().all().map(|k| k.0).collect();
    let mut f = BufReader::with_capacity(1 << 20, File::open(&file)?);
    let (mut some, mut lost) = (Vec::with_capacity(4096), 0u64);
    for (x, y, n, _) in sums {
        let mut l = [0; 4];
        f.read_exact(&mut l)?;
        let mut b = vec![0; u32::from_le_bytes(l) as usize];
        f.read_exact(&mut b)?;
        if n == 0 {
            lost += 1;
            continue;
        }
        let mut p = Place::read(&b, &mut 0, &list).map_err(|e| fail(e.to_string()))?;
        let at = (x as f64 / n as f64 / 1e7, y as f64 / n as f64 / 1e7);
        p.at = (yfgo_core::lon(at.0), at.1);
        some.push(p);
        if some.len() == 4096 {
            out.put('o', &some)?;
            *lock(&found) += some.len() as u64;
            some.clear();
        }
    }
    out.put('o', &some)?;
    *lock(&found) += some.len() as u64;
    std::fs::remove_file(&file)?;
    let found = *lock(&found);
    eprintln!("{found} places of OpenStreetMap, {lost} without a position");
    Ok(found)
}
