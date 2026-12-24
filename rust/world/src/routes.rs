//! All route files of BRouter one after the other, cut into parts, with a list of where each one is.
use crate::release::To;
use crate::source::{again, agent, Far};
use crate::{fail, Result};
use std::collections::VecDeque;
use std::io::Read;

/// `E75_N25.rd5`
fn is_name(n: &str) -> bool {
    let Some((x, y)) = n.strip_suffix(".rd5").and_then(|n| n.split_once('_')) else {
        return false;
    };
    let ok = |s: &str, l: [char; 2]| {
        s.starts_with(l) && s.len() > 1 && s.len() <= 4 && s[1..].bytes().all(|b| b.is_ascii_digit())
    };
    ok(x, ['E', 'W']) && ok(y, ['N', 'S'])
}

/// The files that a page or a folder has.
pub fn files(from: &str) -> Result<Vec<Far>> {
    let mut names: Vec<String> = if from.starts_with("http") {
        let page = again(from, &mut || {
            let mut r = agent().get(from).call()?;
            if r.status() != 200 {
                return Err(fail(format!("status {}", r.status())));
            }
            Ok(r.body_mut().read_to_string()?)
        })?;
        page.split("href=\"")
            .skip(1)
            .filter_map(|p| p.split('"').next())
            .filter_map(|p| p.rsplit('/').next())
            .map(String::from)
            .collect()
    } else {
        std::fs::read_dir(from)?
            .filter_map(|f| f.ok()?.file_name().into_string().ok())
            .collect()
    };
    names.retain(|n| is_name(n));
    names.sort();
    names.dedup();
    if names.is_empty() {
        return Err(fail(format!("{from} has no route files")));
    }
    let base = from.trim_end_matches('/');
    names.iter().map(|n| Far::open(&format!("{base}/{n}"))).collect()
}

/// Several files as one stream, from one place to another.
struct Chain(VecDeque<crate::source::Stream>);

impl Read for Chain {
    fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
        while let Some(s) = self.0.front_mut() {
            let n = s.read(b)?;
            if n > 0 || b.is_empty() {
                return Ok(n);
            }
            if s.left() > 0 {
                return Err(std::io::Error::other("a route file ended too early"));
            }
            self.0.pop_front();
        }
        Ok(0)
    }
}

pub fn routes(from: &str, size: u64, to: &To) -> Result<()> {
    let there = to.list()?;
    if there.contains_key("routes.list") {
        eprintln!("the routes are there");
        return Ok(());
    }
    // The files are made new each day, so parts from a run before do not fit to those of today.
    for n in there.keys().filter(|n| n.starts_with("routes.")) {
        to.remove(n)?;
    }
    let files = files(from)?;
    let mut list = vec![];
    let mut at = 0;
    for f in &files {
        let name = f.name.rsplit('/').next().unwrap_or("");
        list.push(serde_json::json!([name, at, f.size]));
        at += f.size;
    }
    eprintln!("{} route files, {at} bytes", files.len());
    for n in 0..at.div_ceil(size) {
        let (a, b) = (n * size, ((n + 1) * size).min(at));
        to.put(&format!("routes.{n:03}"), b - a, &mut || {
            let mut l = VecDeque::new();
            let mut start = 0;
            for f in &files {
                let end = start + f.size;
                if end > a && start < b {
                    l.push_back(f.stream(a.saturating_sub(start), b.min(end) - start));
                }
                start = end;
            }
            Ok(Box::new(Chain(l)))
        })?;
        eprintln!("routes.{n:03} is there");
    }
    let v = serde_json::json!({"v": 1, "size": at, "files": list});
    to.put_bytes("routes.list", serde_json::to_vec(&v)?)
}
