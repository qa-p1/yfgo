//! Copies one part of the planet map as a stream, and makes the list of checksums for the pieces that begin in it.
use crate::release::To;
use crate::source::Far;
use crate::{fail, Result};
use std::io::Read;
use std::sync::{Arc, Mutex};
use yfgo_core::area::format::{directory, Entry, Head};
use yfgo_core::area::sums;

/// The pieces that begin between two places of the file, each once: where, and how long.
pub fn pieces(far: &Far, from: u64, to: u64) -> Result<Vec<(u64, u32)>> {
    let front = far.read(0, 16_384)?;
    let head = Head::read(&front)?;
    let root = far.read(head.root.0, head.root.0 + head.root.1)?;
    let root = directory(&root, head.pack)?;
    let mut out = vec![];
    let mut keep = |e: &Entry| {
        let at = head.data.0 + e.offset;
        if (from..to).contains(&at) {
            out.push((at, e.length));
        }
    };
    root.iter().filter(|e| e.run > 0).for_each(&mut keep);
    // The directories lie one after the other, so one stream gives them all.
    let mut leaves: Vec<&Entry> = root.iter().filter(|e| e.run == 0).collect();
    leaves.sort_by_key(|e| e.offset);
    let mut s = far.stream(head.leaves.0, head.leaves.0 + head.leaves.1);
    let mut at = 0u64;
    for l in leaves {
        if l.offset < at {
            return Err(fail("two directories lie over each other"));
        }
        std::io::copy(&mut (&mut s).take(l.offset - at), &mut std::io::sink())?;
        let mut b = vec![0; l.length as usize];
        s.read_exact(&mut b)?;
        at = l.offset + l.length as u64;
        for e in directory(&b, head.pack)? {
            if e.run == 0 {
                return Err(fail("a directory in a directory in a directory"));
            }
            keep(&e);
        }
    }
    out.sort_unstable();
    out.dedup();
    Ok(out)
}

/// Works out the checksum of each piece while the bytes run by.
struct Summing {
    pieces: Vec<(u64, u32)>,
    /// The next piece, and those that are not over yet.
    next: usize,
    open: Vec<(usize, flate2::Crc)>,
    at: u64,
    sums: Vec<u32>,
}

impl Summing {
    fn new(pieces: Vec<(u64, u32)>, at: u64) -> Self {
        Self {
            sums: vec![0; pieces.len()],
            pieces,
            next: 0,
            open: vec![],
            at,
        }
    }

    fn take(&mut self, b: &[u8]) {
        let end = self.at + b.len() as u64;
        while self.pieces.get(self.next).is_some_and(|p| p.0 < end) {
            self.open.push((self.next, flate2::Crc::new()));
            self.next += 1;
        }
        let (at, pieces, sums) = (self.at, &self.pieces, &mut self.sums);
        self.open.retain_mut(|(i, crc)| {
            let (from, n) = pieces[*i];
            let stop = from + n as u64;
            let a = from.saturating_sub(at) as usize;
            let e = (stop.min(end) - at) as usize;
            crc.update(&b[a..e]);
            if stop <= end {
                sums[*i] = crc.sum();
            }
            stop > end
        });
        self.at = end;
    }
}

struct Through<R> {
    from: R,
    sums: Arc<Mutex<Summing>>,
}

impl<R: Read> Read for Through<R> {
    fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
        let n = self.from.read(b)?;
        if n > 0 {
            self.sums
                .lock()
                .map_err(|_| std::io::Error::other("a thread failed"))?
                .take(&b[..n]);
        }
        Ok(n)
    }
}

/// Copies part `n` as `map.007` with `map.sums.007`. What is there already is left alone.
pub fn copy(far: &Far, n: u64, size: u64, name: &str, to: &To) -> Result<()> {
    let (from, end) = (n * size, ((n + 1) * size).min(far.size));
    if from >= end {
        return Err(fail(format!("there is no part {n}")));
    }
    let (file, list) = (format!("{name}.{n:03}"), format!("{name}.sums.{n:03}"));
    let there = to.list()?;
    if there.contains_key(&list) && there.get(&file).is_some_and(|a| a.size == end - from) {
        eprintln!("{file} is there");
        return Ok(());
    }
    let pieces = pieces(far, from, end)?;
    eprintln!("{file}: {} pieces", pieces.len());
    let mut last = None;
    to.put(&file, end - from, &mut || {
        let sums = Arc::new(Mutex::new(Summing::new(pieces.clone(), from)));
        last = Some(sums.clone());
        Ok(Box::new(Through {
            from: far.stream(from, end),
            sums,
        }))
    })?;
    let sums = last.ok_or_else(|| fail("nothing was copied"))?;
    let mut s = sums.lock().map_err(|_| fail("a thread failed"))?;
    // The last piece may go on in the next part.
    if s.at != end {
        return Err(fail("not all bytes ran by"));
    }
    let far_end = pieces.iter().map(|p| p.0 + p.1 as u64).max().unwrap_or(end);
    if far_end > end {
        let b = far.read(end, far_end)?;
        s.take(&b);
    }
    if !s.open.is_empty() || s.next != pieces.len() {
        return Err(fail("a piece goes past the end of the file"));
    }
    let l: Vec<(u64, u32)> = pieces.iter().zip(&s.sums).map(|(p, c)| (p.0, *c)).collect();
    to.put_bytes(&list, sums::write(&l))
}
