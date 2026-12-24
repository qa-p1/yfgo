//! Reads the files inside a zip archive. Names in it are only compared and never become paths.
use crate::{Error, Result};
use std::io::Read;

/// Nothing larger than this is unpacked.
const MOST: u64 = 3 << 30;

pub struct Zip<'a> {
    data: &'a [u8],
    /// (name, method, packed size, size, where its head is)
    files: Vec<(String, u16, u64, u64, u64)>,
}

fn broken(t: &str) -> Error {
    Error::Broken(format!("zip: {t}"))
}

fn two(d: &[u8], at: usize) -> Option<u64> {
    Some(u16::from_le_bytes(d.get(at..at + 2)?.try_into().ok()?) as u64)
}
fn four(d: &[u8], at: usize) -> Option<u64> {
    Some(u32::from_le_bytes(d.get(at..at + 4)?.try_into().ok()?) as u64)
}
fn eight(d: &[u8], at: usize) -> Option<u64> {
    Some(u64::from_le_bytes(d.get(at..at + 8)?.try_into().ok()?))
}

impl<'a> Zip<'a> {
    pub fn open(data: &'a [u8]) -> Result<Self> {
        // The list is at the end, behind it a comment of any length up to 64 KB.
        let from = data.len().saturating_sub(66_000);
        let end = (from..data.len().saturating_sub(21))
            .rev()
            .find(|&i| data[i..i + 4] == *b"PK\x05\x06");
        let end = end.ok_or_else(|| broken("no list of files"))?;
        let short = || broken("cut off");
        let mut count = two(data, end + 10).ok_or_else(short)?;
        let mut at = four(data, end + 16).ok_or_else(short)?;
        if at == 0xffff_ffff || count == 0xffff {
            // The large form keeps its numbers in front of the end.
            let near = end.checked_sub(20).filter(|&i| data[i..i + 4] == *b"PK\x06\x07");
            if let Some(big) = near.and_then(|i| eight(data, i + 8)).map(|b| b as usize) {
                count = eight(data, big.saturating_add(32)).ok_or_else(short)?;
                at = eight(data, big.saturating_add(48)).ok_or_else(short)?;
            }
        }
        let mut files = vec![];
        let mut i = at as usize;
        for _ in 0..count.min(100_000) {
            let head = data
                .get(i..)
                .filter(|d| d.len() >= 46 && d[..4] == *b"PK\x01\x02")
                .ok_or_else(short)?;
            let get = |at| two(head, at).unwrap_or(0) as usize;
            let (name, extra, note) = (get(28), get(30), get(32));
            let raw = head.get(46..46 + name).ok_or_else(short)?;
            let (mut packed, mut size, mut place) = (
                four(head, 20).unwrap_or(0),
                four(head, 24).unwrap_or(0),
                four(head, 42).unwrap_or(0),
            );
            // Sizes that do not fit are in the extra part.
            let mut x = head.get(46 + name..46 + name + extra).ok_or_else(short)?;
            while x.len() >= 4 {
                let (id, long) = (two(x, 0).unwrap_or(0), two(x, 2).unwrap_or(0) as usize);
                let body = x.get(4..4 + long).ok_or_else(short)?;
                if id == 1 {
                    let mut k = 0;
                    for v in [&mut size, &mut packed, &mut place] {
                        if *v == 0xffff_ffff {
                            *v = eight(body, k).ok_or_else(short)?;
                            k += 8;
                        }
                    }
                }
                x = &x[4 + long..];
            }
            files.push((
                String::from_utf8_lossy(raw).into_owned(),
                get(10) as u16,
                packed,
                size,
                place,
            ));
            i += 46 + name + extra + note;
        }
        Ok(Self { data, files })
    }

    /// A file by its last name, in whatever folder it is.
    pub fn read(&self, name: &str) -> Option<Result<Box<dyn Read + 'a>>> {
        let f = self
            .files
            .iter()
            .find(|f| f.0.rsplit(['/', '\\']).next() == Some(name))?;
        let &(_, method, packed, size, at) = f;
        Some((|| {
            let short = || broken("cut off");
            if size > MOST {
                return Err(broken("too large"));
            }
            let head = self
                .data
                .get(at as usize..)
                .filter(|d| d.len() >= 30 && d[..4] == *b"PK\x03\x04");
            let head = head.ok_or_else(short)?;
            let from = 30 + two(head, 26).unwrap_or(0) as usize + two(head, 28).unwrap_or(0) as usize;
            let body = from
                .checked_add(packed as usize)
                .and_then(|end| head.get(from..end))
                .ok_or_else(short)?;
            match method {
                0 => Ok(Box::new(body) as Box<dyn Read>),
                8 => Ok(Box::new(flate2::read::DeflateDecoder::new(body).take(MOST)) as Box<dyn Read>),
                _ => Err(broken("packed in a way that is not known")),
            }
        })())
    }
}
