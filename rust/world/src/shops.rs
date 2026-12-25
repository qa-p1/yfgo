//! All the Places: what companies write on their own pages about their shops, banks and fuel stations, collected every week.
//! It is one zip file with one GeoJSON file for each company. Each is read from its place in the zip, so nothing is stored.
use crate::places::Heap;
use crate::source::{again, agent, Far};
use crate::{fail, Result};
use flate2::read::DeflateDecoder;
use serde_json::Value;
use std::io::{BufRead, BufReader, Read};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::Mutex;
use yfgo_core::search::place::flag;
use yfgo_core::search::{kinds, other_id, Place};

const NEWEST: &str = "https://data.alltheplaces.xyz/runs/latest.json";

/// Longer than any shop is written.
const LONGEST: u64 = 1 << 20;

/// The zip file of the newest week.
pub fn newest() -> Result<String> {
    again("the weeks of All the Places", &mut || {
        let mut r = agent().get(NEWEST).call()?;
        if r.status() != 200 {
            return Err(fail(format!("status {}", r.status())));
        }
        let v: Value = serde_json::from_str(&r.body_mut().read_to_string()?)?;
        v["output_url"]
            .as_str()
            .filter(|u| u.starts_with("https://") && u.ends_with(".zip"))
            .map(String::from)
            .ok_or_else(|| fail("the newest week has no file"))
    })
}

/// One file inside the zip.
#[derive(Debug, Clone, PartialEq)]
pub struct Inside {
    pub name: String,
    at: u64,
    long: u64,
    packed: bool,
}

impl Inside {
    pub fn size(&self) -> u64 {
        self.long
    }

    /// Where its packed bytes are, behind its own head.
    pub fn body(&self, far: &Far) -> Result<(u64, u64)> {
        let head = far.read(self.at, self.at + 30)?;
        let (Some(name), Some(extra), Some(b"PK\x03\x04")) =
            (little(&head, 26, 2), little(&head, 28, 2), head.get(..4))
        else {
            return Err(fail(format!("{} is not where the zip file says", self.name)));
        };
        let from = self.at + 30 + name + extra;
        Ok((from, from + self.long))
    }
}

fn little(b: &[u8], at: usize, long: usize) -> Option<u64> {
    let v = b.get(at..at.checked_add(long)?)?;
    Some(v.iter().rev().fold(0, |n, x| n << 8 | *x as u64))
}

fn find(b: &[u8], what: &[u8]) -> Option<usize> {
    b.windows(what.len()).rposition(|w| w == what)
}

/// What is in the zip, from the list at its end.
pub fn inside(far: &Far) -> Result<Vec<Inside>> {
    let broken = || fail("the zip file of All the Places is broken");
    let end = far.read(far.size.saturating_sub(66_000), far.size)?;
    let (size, from) = if let Some(i) = find(&end, b"PK\x06\x06") {
        (little(&end, i + 40, 8), little(&end, i + 48, 8))
    } else {
        let i = find(&end, b"PK\x05\x06").ok_or_else(broken)?;
        (little(&end, i + 12, 4), little(&end, i + 16, 4))
    };
    let (size, from) = (size.ok_or_else(broken)?, from.ok_or_else(broken)?);
    if size > 1 << 28 || from.checked_add(size).is_none_or(|e| e > far.size) {
        return Err(broken());
    }
    let b = far.read(from, from + size)?;
    let (mut at, mut out) = (0usize, vec![]);
    while b.get(at..at + 4) == Some(b"PK\x01\x02") {
        let n = |o: usize, l: usize| little(&b, at + o, l).ok_or_else(broken);
        let (how, mut long, mut open, mut start) = (n(10, 2)?, n(20, 4)?, n(24, 4)?, n(42, 4)?);
        let (name, extra, note) = (n(28, 2)? as usize, n(30, 2)? as usize, n(32, 2)? as usize);
        let x = b.get(at + 46 + name..at + 46 + name + extra).ok_or_else(broken)?;
        // Numbers that do not fit into four bytes stand here, in this order.
        let mut i = 0;
        while let (Some(k), Some(l)) = (little(x, i, 2), little(x, i + 2, 2)) {
            if k == 1 {
                let mut j = i + 4;
                for v in [&mut open, &mut long, &mut start] {
                    if *v == u32::MAX as u64 {
                        *v = little(x, j, 8).ok_or_else(broken)?;
                        j += 8;
                    }
                }
            }
            i += 4 + l as usize;
        }
        if !matches!(how, 0 | 8) {
            return Err(broken());
        }
        out.push(Inside {
            name: String::from_utf8_lossy(b.get(at + 46..at + 46 + name).ok_or_else(broken)?).into_owned(),
            at: start,
            long,
            packed: how == 8,
        });
        at += 46 + name + extra + note;
    }
    Ok(out)
}

/// The place of one line of GeoJSON.
pub fn place(line: &str) -> Option<Place> {
    let v: Value = serde_json::from_str(line.trim().trim_end_matches(',')).ok()?;
    let (g, tags) = (&v["geometry"], v["properties"].as_object()?);
    if g["type"] != "Point" {
        return None;
    }
    let at = (g["coordinates"][0].as_f64()?, g["coordinates"][1].as_f64()?);
    if at.0.abs() > 180.0 || at.1.abs() > 90.0 || at == (0.0, 0.0) {
        return None;
    }
    // Its number in the shop's own list says nothing to people, and its pictures belong to the company.
    let tags: Vec<(&str, &str)> = tags
        .iter()
        .filter(|(k, _)| !k.starts_with('@') && !matches!(k.as_str(), "ref" | "image" | "nsi_id"))
        .filter_map(|(k, v)| Some((k.as_str(), v.as_str()?.trim())))
        .collect();
    let get = |k: &str| tags.iter().find(|t| t.0 == k).map_or("", |t| t.1);
    if !get("end_date").is_empty() || get("opening_hours") == "closed" {
        return None;
    }
    let mut p = Place::from_tags(other_id(v["id"].as_str()?), at, &tags)?;
    let about = kinds().about(p.kind);
    if p.name.is_empty() || p.name.chars().count() > 120 || about.group == "noise" && about.id != "office" {
        return None;
    }
    if p.street.is_empty() {
        p.street = [get("addr:street_address"), get("addr:full")]
            .into_iter()
            .find(|s| !s.is_empty() && s.chars().count() < 200)
            .unwrap_or("")
            .into();
    }
    if !p.website.starts_with("http") {
        p.website.clear();
    }
    // One word for the branch, when it is not only the address again.
    let branch = get("branch");
    if (2..=60).contains(&branch.chars().count()) && !p.name.contains(branch) {
        p.names.push(("alt".into(), format!("{} {branch}", p.name)));
    }
    for (has, f) in [
        (!p.phone.is_empty(), flag::PHONE_OVERTURE),
        (!p.website.is_empty(), flag::WEB_OVERTURE),
        (!p.street.is_empty(), flag::ADDRESS_OVERTURE),
        (!p.hours.is_empty(), flag::HOURS_OTHER),
    ] {
        p.flags |= if has { f } else { 0 };
    }
    p.known = p.completeness();
    Some(p)
}

/// Gives the places of one file, some thousand at a time.
fn one(far: &Far, f: &Inside, give: &mut dyn FnMut(Vec<Place>) -> Result<()>) -> Result<()> {
    let (from, to) = f.body(far)?;
    let raw = far.stream(from, to);
    let mut r: Box<dyn BufRead> = if f.packed {
        Box::new(BufReader::with_capacity(1 << 18, DeflateDecoder::new(raw)))
    } else {
        Box::new(BufReader::with_capacity(1 << 18, raw))
    };
    let (mut line, mut l) = (vec![], vec![]);
    loop {
        line.clear();
        if (&mut r).take(LONGEST).read_until(b'\n', &mut line)? == 0 {
            break;
        }
        l.extend(std::str::from_utf8(&line).ok().and_then(place));
        if l.len() >= 4000 {
            give(std::mem::take(&mut l))?;
        }
    }
    give(l)
}

/// Reads all files of the zip with several threads. Gives how many places there are.
pub fn read(name: &str, threads: usize, out: &Heap) -> Result<u64> {
    let far = Far::open(name)?;
    let mut files: Vec<Inside> = inside(&far)?
        .into_iter()
        .filter(|f| f.name.ends_with(".geojson") && f.long > 60)
        .collect();
    if files.is_empty() {
        return Err(fail("All the Places has no files"));
    }
    // The long ones first, so that no thread is left with one at the end.
    files.sort_by_key(|f| std::cmp::Reverse(f.long));
    let (next, found) = (AtomicUsize::new(0), AtomicU64::new(0));
    let failed: Mutex<Vec<String>> = Mutex::new(vec![]);
    std::thread::scope(|s| {
        for _ in 0..threads.max(1) {
            s.spawn(|| {
                while let Some(f) = files.get(next.fetch_add(1, Ordering::Relaxed)) {
                    let done = one(&far, f, &mut |l| {
                        found.fetch_add(l.len() as u64, Ordering::Relaxed);
                        out.put('a', &l)
                    });
                    if let (Err(e), Ok(mut l)) = (done, failed.lock()) {
                        eprintln!("{}: {e}", f.name);
                        l.push(f.name.clone());
                    }
                }
            });
        }
    });
    let bad = failed.lock().map_or(0, |l| l.len());
    // One company less is no reason to have no world. Many are.
    if bad * 50 > files.len() {
        return Err(fail(format!("{bad} files of All the Places cannot be read")));
    }
    let n = found.load(Ordering::Relaxed);
    eprintln!("{n} places of All the Places");
    Ok(n)
}
