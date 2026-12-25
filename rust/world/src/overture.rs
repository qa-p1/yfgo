//! The places of Overture: 99 million, from parquet files in a public bucket.
use crate::places::Heap;
use crate::source::{again, agent, Far};
use crate::{fail, Result};
use arrow_array::cast::AsArray;
use arrow_array::types::Float64Type;
use arrow_array::{Array, ListArray, MapArray, RecordBatch, StringArray, StructArray};
use bytes::Bytes;
use parquet::arrow::arrow_reader::{ArrowReaderMetadata, ArrowReaderOptions, ParquetRecordBatchReaderBuilder};
use parquet::arrow::ProjectionMask;
use parquet::file::reader::{ChunkReader, Length};
use std::io::Read;
use std::ops::Range;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use yfgo_core::search::place::flag;
use yfgo_core::search::{kinds, other_id, Place};

pub const BUCKET: &str = "https://overturemaps-us-west-2.s3.us-west-2.amazonaws.com/";

/// Below this Overture itself is not sure that the place is there.
const LEAST: f64 = 0.25;
/// Below this nobody is sure of a place: it is on the map only from close by, and last in lists of its kind. How often a second
/// list knows the same place was counted in India: it is alike from 0.6 to 0.8, and below 0.6 it falls.
const SURE: f64 = 0.6;

/// The text between two marks, again and again.
pub fn between<'a>(s: &'a str, a: &'a str, b: &'a str) -> impl Iterator<Item = &'a str> + 'a {
    s.split(a).skip(1).filter_map(move |p| p.split(b).next())
}

fn list(query: &str) -> Result<String> {
    again("the list of Overture", &mut || {
        let mut r = agent().get(format!("{BUCKET}?list-type=2&{query}")).call()?;
        if r.status() != 200 {
            return Err(fail(format!("status {}", r.status())));
        }
        Ok(r.body_mut().read_to_string()?)
    })
}

/// The newest release that is in the bucket, such as `2026-12-16.0`.
pub fn newest() -> Result<String> {
    let l = list("prefix=release/&delimiter=/")?;
    between(&l, "<Prefix>release/", "/</Prefix>")
        .filter(|r| r.starts_with("20"))
        .max()
        .map(String::from)
        .ok_or_else(|| fail("Overture has no release"))
}

/// The files with places of a release, or all parquet files of a folder here.
pub fn files(release: &str) -> Result<Vec<String>> {
    let here = std::path::Path::new(release);
    if here.is_dir() {
        let mut l: Vec<String> = std::fs::read_dir(here)?
            .filter_map(|f| Some(f.ok()?.path().to_str()?.to_owned()))
            .filter(|f| f.ends_with(".parquet"))
            .collect();
        l.sort();
        return Ok(l);
    }
    let l = list(&format!("prefix=release/{release}/theme=places/type=place/"))?;
    let l: Vec<String> = between(&l, "<Key>", "</Key>")
        .filter(|k| k.ends_with(".parquet"))
        .map(|k| format!("{BUCKET}{k}"))
        .collect();
    if l.is_empty() {
        return Err(fail(format!("release {release} has no places")));
    }
    Ok(l)
}

/// One group of rows is loaded in one piece, because many small requests take longer than what lies between.
struct Piece {
    far: Far,
    held: (u64, Bytes),
}

impl Length for Piece {
    fn len(&self) -> u64 {
        self.far.size
    }
}

impl ChunkReader for Piece {
    type T = Box<dyn Read + Send>;

    fn get_read(&self, start: u64) -> parquet::errors::Result<Self::T> {
        let (from, b) = &self.held;
        if start >= *from && start < from + b.len() as u64 {
            return Ok(Box::new(std::io::Cursor::new(b.slice((start - from) as usize..))));
        }
        Ok(Box::new(self.far.stream(start, self.far.size)))
    }

    fn get_bytes(&self, start: u64, length: usize) -> parquet::errors::Result<Bytes> {
        let (from, b) = &self.held;
        if start >= *from && start + length as u64 <= from + b.len() as u64 {
            let a = (start - from) as usize;
            return Ok(b.slice(a..a + length));
        }
        self.far
            .read(start, start + length as u64)
            .map(Bytes::from)
            .map_err(|e| parquet::errors::ParquetError::General(e.to_string()))
    }
}

const COLUMNS: [&str; 13] = [
    "id",
    "geometry",
    "confidence",
    "websites",
    "emails",
    "socials",
    "phones",
    "brand",
    "addresses",
    "names",
    "operating_status",
    "basic_category",
    "taxonomy",
];

pub fn text(a: Option<&dyn Array>, i: usize) -> &str {
    a.and_then(|a| a.as_any().downcast_ref::<StringArray>())
        .filter(|a| i < a.len() && a.is_valid(i))
        .map_or("", |a| a.value(i).trim())
}

fn part<'a>(s: Option<&'a StructArray>, name: &str) -> Option<&'a dyn Array> {
    s?.column_by_name(name).map(|c| c.as_ref())
}

fn as_struct(a: Option<&dyn Array>) -> Option<&StructArray> {
    a?.as_any().downcast_ref()
}

/// Which entries of the inner list belong to a row, and the inner list.
pub fn row(a: Option<&dyn Array>, i: usize) -> Option<(&dyn Array, Range<usize>)> {
    let l = a?.as_any().downcast_ref::<ListArray>()?;
    if i >= l.len() || l.is_null(i) {
        return None;
    }
    let o = l.value_offsets();
    Some((l.values().as_ref(), o[i] as usize..o[i + 1] as usize))
}

fn first(a: Option<&dyn Array>, i: usize) -> &str {
    row(a, i).map_or("", |(l, r)| {
        r.map(|k| text(Some(l), k)).find(|t| !t.is_empty()).unwrap_or("")
    })
}

/// A point as WKB: the order of the bytes, the kind, then two numbers.
fn point(b: &[u8]) -> Option<(f64, f64)> {
    let f = |a: usize| -> Option<f64> {
        let v: [u8; 8] = b.get(a..a + 8)?.try_into().ok()?;
        Some(if b[0] == 1 {
            f64::from_le_bytes(v)
        } else {
            f64::from_be_bytes(v)
        })
    };
    let p = (f(5)?, f(13)?);
    (p.0.abs() <= 180.0 && p.1.abs() <= 90.0).then_some(p)
}

/// Every place of one batch that is worth keeping.
pub fn places(b: &RecordBatch) -> Vec<Place> {
    let col = |n: &str| b.column_by_name(n).map(|c| c.as_ref());
    let (names, brand, taxonomy) = (
        as_struct(col("names")),
        as_struct(col("brand")),
        as_struct(col("taxonomy")),
    );
    let brand_names = as_struct(part(brand, "names"));
    let common = part(names, "common").and_then(|c| c.as_any().downcast_ref::<MapArray>());
    let geometry = col("geometry");
    let sure = col("confidence").and_then(|c| c.as_primitive_opt::<Float64Type>());
    let mut out = vec![];
    for i in 0..b.num_rows() {
        let conf = sure.filter(|s| s.is_valid(i)).map_or(0.5, |s| s.value(i));
        let name = text(part(names, "primary"), i);
        let closed = matches!(
            text(col("operating_status"), i),
            "permanently_closed" | "closed" | "temporarily_closed"
        );
        let long = name.chars().count();
        if closed || conf < LEAST || !(2..=120).contains(&long) {
            continue;
        }
        let at = geometry.and_then(|g| {
            let raw = g
                .as_binary_opt::<i32>()
                .map(|g| g.value(i))
                .or_else(|| g.as_binary_opt::<i64>().map(|g| g.value(i)))?;
            point(raw)
        });
        let Some(at) = at else { continue };
        let k = kinds();
        // From the finest word for what it is to the widest.
        let mut kind = k.of_overture(text(part(taxonomy, "primary"), i));
        if kind == k.other() {
            if let Some((l, r)) = row(part(taxonomy, "hierarchy"), i) {
                kind = r
                    .rev()
                    .map(|j| k.of_overture(text(Some(l), j)))
                    .find(|k2| *k2 != k.other())
                    .unwrap_or(kind);
            }
        }
        if kind == k.other() {
            kind = k.of_overture(text(col("basic_category"), i));
        }
        let mut p = Place {
            id: other_id(text(col("id"), i)),
            name: name.into(),
            kind,
            at,
            phone: first(col("phones"), i).into(),
            website: first(col("websites"), i).into(),
            brand: text(part(brand_names, "primary"), i).into(),
            ..Place::default()
        };
        if let Some(m) = common.filter(|m| i < m.len() && m.is_valid(i)) {
            let o = m.value_offsets();
            for j in o[i] as usize..o[i + 1] as usize {
                let (l, n) = (text(Some(m.keys().as_ref()), j), text(Some(m.values().as_ref()), j));
                if !l.is_empty() && l.len() <= 7 && !n.is_empty() && n != name {
                    p.names.push((l.into(), n.into()));
                }
            }
        }
        if let Some((a, mut r)) = row(col("addresses"), i) {
            if let (Some(a), Some(j)) = (a.as_any().downcast_ref::<StructArray>(), r.next()) {
                p.street = text(part(Some(a), "freeform"), j).into();
                p.area = text(part(Some(a), "locality"), j).into();
                p.postcode = text(part(Some(a), "postcode"), j).into();
            }
        }
        let mail = first(col("emails"), i);
        if !mail.is_empty() {
            p.more.push(("email".into(), mail.into()));
        }
        if let Some((l, r)) = row(col("socials"), i) {
            for t in r.map(|j| text(Some(l), j)) {
                let key = ["instagram", "facebook"].into_iter().find(|k| t.contains(k));
                if let Some(k) = key.filter(|k| p.more(&format!("contact:{k}")).is_none()) {
                    p.more.push((format!("contact:{k}"), t.into()));
                }
            }
        }
        if !p.phone.is_empty() {
            p.flags |= flag::PHONE_OVERTURE;
        }
        if !p.website.is_empty() {
            p.flags |= flag::WEB_OVERTURE;
        }
        if !p.street.is_empty() {
            p.flags |= flag::ADDRESS_OVERTURE;
        }
        if conf < SURE || kind == k.other() {
            p.flags |= flag::WEAK;
        }
        p.known = p.completeness();
        out.push(p);
    }
    out
}

/// Reads all files with several threads and puts each place into its square.
pub fn read(files: &[String], threads: usize, out: &Heap) -> Result<u64> {
    each("Overture", &COLUMNS, files, threads, &|b| {
        let l = places(b);
        out.put('v', &l)?;
        Ok(l.len())
    })
}

/// Gives every batch of rows of some parquet files to `take`, which says how many places it kept.
pub fn each(
    what: &str,
    columns: &[&str],
    files: &[String],
    threads: usize,
    take: &(dyn Fn(&RecordBatch) -> Result<usize> + Sync),
) -> Result<u64> {
    let mut all = vec![];
    for f in files {
        let far = Far::open(f)?;
        let end = Piece {
            far: far.clone(),
            held: (0, Bytes::new()),
        };
        let meta = ArrowReaderMetadata::load(&end, ArrowReaderOptions::default())?;
        all.push((far, meta));
    }
    let work: Vec<(usize, usize)> = all
        .iter()
        .enumerate()
        .flat_map(|(i, (_, m))| (0..m.metadata().num_row_groups()).map(move |g| (i, g)))
        .collect();
    let (next, found) = (AtomicUsize::new(0), AtomicUsize::new(0));
    let failed: Mutex<Option<crate::Fail>> = Mutex::new(None);
    let start = std::time::Instant::now();
    let one = |file: usize, group: usize| -> Result<()> {
        let (far, meta) = &all[file];
        let g = meta.metadata().row_group(group);
        let ranges: Vec<(u64, u64)> = g.columns().iter().map(|c| c.byte_range()).collect();
        let from = ranges.iter().map(|r| r.0).min().unwrap_or(0);
        let to = ranges.iter().map(|r| r.0 + r.1).max().unwrap_or(0);
        let piece = Piece {
            far: far.clone(),
            held: (from, Bytes::from(far.read(from, to)?)),
        };
        let names = columns
            .iter()
            .copied()
            .filter(|c| meta.schema().column_with_name(c).is_some());
        let mask = ProjectionMask::columns(meta.parquet_schema(), names);
        let rows = ParquetRecordBatchReaderBuilder::new_with_metadata(piece, meta.clone())
            .with_projection(mask)
            .with_row_groups(vec![group])
            .build()?;
        for b in rows {
            found.fetch_add(take(&b?)?, Ordering::Relaxed);
        }
        Ok(())
    };
    std::thread::scope(|s| {
        for _ in 0..threads.max(1) {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                let Some(&(file, group)) = work.get(i) else { return };
                if failed.lock().is_ok_and(|f| f.is_some()) {
                    return;
                }
                if let Err(e) = one(file, group) {
                    if let Ok(mut f) = failed.lock() {
                        f.get_or_insert(e);
                    }
                    return;
                }
                if i % 500 == 499 {
                    eprintln!(
                        "{what}: {i} of {} groups after {:.0} s",
                        work.len(),
                        start.elapsed().as_secs_f64()
                    );
                }
            });
        }
    });
    if let Some(e) = failed.lock().ok().and_then(|mut f| f.take()) {
        return Err(e);
    }
    let n = found.load(Ordering::Relaxed) as u64;
    eprintln!("{n} places of {what}");
    Ok(n)
}
