//! The arrows on lanes, the towns on signs, and how high, wide, long and heavy a vehicle may be, of all streets. The format and
//! the reading of tags are in `yfgo_core::route::limits`.
use crate::pbf::{each_block, parts, Block, Wanted};
use crate::places::Cut;
use crate::source::Far;
use crate::{fail, Result};
use std::collections::BTreeMap;
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Write};
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use yfgo_core::area::format::{put_varint, varint};
use yfgo_core::route::limits::{pack, write_list, Limited};

/// Keys that say something. `Limited::from_tags` decides about the rest.
fn is_key(k: &str) -> bool {
    [
        "turn:lanes",
        "destination",
        "maxheight",
        "maxwidth",
        "maxlength",
        "maxweight",
    ]
    .iter()
    .any(|w| k.strip_prefix(w).is_some_and(|r| r.is_empty() || r.starts_with(':')))
        || k == "maxweightrating"
}

/// Streets that no car takes have limits of their own, for others.
fn is_street(tags: &[(&str, &str)]) -> bool {
    tags.iter().any(|t| {
        t.0 == "highway"
            && !matches!(
                t.1,
                "footway" | "path" | "steps" | "pedestrian" | "corridor" | "bridleway"
            )
    })
}

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

/// Streets without their points, as bytes: their number, what they say, and the numbers of their points.
struct Waiting {
    file: BufWriter<File>,
    /// The points that they need.
    points: Vec<u64>,
}

/// Reads the whole file and writes `limits.000` and so on with `limits.list` into `to`. Gives how many there are.
pub fn make(far: &Far, work: &Path, to: &Path, part: u64, threads: usize) -> Result<u64> {
    std::fs::create_dir_all(work)?;
    std::fs::create_dir_all(to)?;
    let (lines, groups) = parts(far)?;
    let file = work.join("waiting-limits");
    let waiting = Mutex::new(Waiting {
        file: BufWriter::with_capacity(1 << 20, File::create(&file)?),
        points: vec![],
    });
    let none: &(dyn Fn(u64) -> bool + Sync) = &|_| false;
    let key: Wanted = &is_key;
    each_block(far, (lines, groups + (64 << 20)), threads, "streets", &|b: &Block| {
        let (mut bytes, mut points) = (vec![], vec![]);
        b.read(key, none, None, &mut |t| {
            if t.kind != 'w' || t.refs.len() < 2 || !is_street(&t.tags) {
                return Ok(());
            }
            let Some(v) = Limited::from_tags(&t.tags) else {
                return Ok(());
            };
            let mut one = vec![];
            put_varint(&mut one, t.id);
            v.write(&mut one);
            put_varint(&mut one, t.refs.len() as u64);
            for r in &t.refs {
                put_varint(&mut one, r.1);
                points.push(r.1);
            }
            bytes.extend((one.len() as u32).to_le_bytes());
            bytes.extend(one);
            Ok(())
        })?;
        let mut w = lock(&waiting);
        w.points.extend(points);
        Ok(w.file.write_all(&bytes)?)
    })?;
    let mut points = {
        let mut w = lock(&waiting);
        w.file.flush()?;
        std::mem::take(&mut w.points)
    };
    points.sort_unstable();
    points.dedup();
    points.shrink_to_fit();
    eprintln!("the streets need {} points", points.len());

    // Where the points are, and those that say something themselves, such as a bar over the road.
    let places = Mutex::new(vec![(i32::MAX, i32::MAX); points.len()]);
    let alone: Mutex<Vec<Limited>> = Mutex::default();
    each_block(far, (0, lines + (64 << 20)), threads, "points", &|b: &Block| {
        let mut at: Option<usize> = None;
        let mut here: Vec<(usize, i32, i32)> = vec![];
        let mut own = vec![];
        b.read(
            key,
            none,
            Some(&mut |id, x, y| {
                let mut i = at.unwrap_or_else(|| points.partition_point(|n| *n < id));
                // Points come in the order of their numbers, but a file may break that.
                if i > 0 && points[i - 1] >= id {
                    i = points.partition_point(|n| *n < id);
                }
                while points.get(i).is_some_and(|n| *n < id) {
                    i += 1;
                }
                if points.get(i) == Some(&id) {
                    if let (Ok(x), Ok(y)) = (i32::try_from(x), i32::try_from(y)) {
                        here.push((i, x, y));
                    }
                }
                at = Some(i);
            }),
            &mut |t| {
                if let (Some(at), 'n') = (t.at, t.kind) {
                    if let Some(mut v) = Limited::from_tags(&t.tags) {
                        // Arrows and towns need a street to lie on.
                        (v.lanes, v.toward) = Default::default();
                        v.line = vec![at];
                        if v.height + v.width + v.length + v.weight > 0.0 {
                            own.push((t.id, v));
                        }
                    }
                }
                Ok(())
            },
        )?;
        let mut p = lock(&places);
        for (i, x, y) in here {
            p[i] = (x, y);
        }
        lock(&alone).extend(own.into_iter().map(|o| o.1));
        Ok(())
    })?;
    let places = std::mem::take(&mut *lock(&places));

    // Into the squares. A street over a border lies in both.
    let mut cells: BTreeMap<u32, Vec<(u64, Limited)>> = BTreeMap::new();
    let mut count = 0u64;
    let mut put = |id: u64, v: Limited| {
        let l = v.cells();
        count += 1;
        for c in l {
            cells.entry(c).or_default().push((id, v.clone()));
        }
    };
    let mut f = BufReader::with_capacity(1 << 20, File::open(&file)?);
    let broken = |_| fail("the waiting streets are broken");
    let mut size = [0; 4];
    while f.read(&mut size[..1])? == 1 {
        f.read_exact(&mut size[1..])?;
        let mut b = vec![0; u32::from_le_bytes(size) as usize];
        f.read_exact(&mut b)?;
        let mut at = 0;
        let id = varint(&b, &mut at).map_err(broken)?;
        let mut v = Limited::read(&b, &mut at).map_err(broken)?;
        for _ in 0..varint(&b, &mut at).map_err(broken)? {
            let n = varint(&b, &mut at).map_err(broken)?;
            // A piece of the world has streets whose points lie outside of it.
            if let Some(&(x, y)) = points
                .binary_search(&n)
                .ok()
                .map(|i| &places[i])
                .filter(|p| p.0 != i32::MAX)
            {
                v.line.push((x as f64 / 1e7, y as f64 / 1e7));
            }
        }
        if v.line.len() > 1 {
            put(id, v);
        }
    }
    // A block near the border between two parts of the file is read twice.
    let mut alone = std::mem::take(&mut *lock(&alone));
    alone.sort_by(|a, b| {
        a.line[0]
            .0
            .total_cmp(&b.line[0].0)
            .then(a.line[0].1.total_cmp(&b.line[0].1))
    });
    alone.dedup();
    for v in alone {
        put(0, v);
    }
    drop((points, places));
    std::fs::remove_file(&file)?;

    let cells: Vec<_> = cells.into_iter().map(|(c, l)| (c, Mutex::new((l, vec![])))).collect();
    let next = AtomicUsize::new(0);
    let failed = Mutex::new(None);
    std::thread::scope(|s| {
        for _ in 0..threads.max(1) {
            s.spawn(|| {
                while let Some(c) = cells.get(next.fetch_add(1, Ordering::Relaxed)) {
                    let mut c = lock(&c.1);
                    let mut l = std::mem::take(&mut c.0);
                    l.sort_by_key(|v| v.0);
                    l.dedup();
                    match pack(&l.into_iter().map(|v| v.1).collect::<Vec<_>>()) {
                        Ok(b) => c.1 = b,
                        Err(e) => *lock(&failed) = Some(e),
                    }
                }
            });
        }
    });
    if let Some(e) = lock(&failed).take() {
        return Err(e.into());
    }
    let mut out = Cut::new(to, "limits", part);
    let mut list = vec![];
    for (c, b) in &cells {
        let b = &lock(b).1;
        out.write_all(b)?;
        list.push((*c, b.len() as u64));
    }
    out.flush()?;
    std::fs::write(to.join("limits.list"), write_list(&list))?;
    eprintln!(
        "{count} streets and points with limits, lanes or towns in {} squares",
        list.len()
    );
    Ok(count)
}
