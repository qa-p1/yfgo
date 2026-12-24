//! Simple zip files: KMZ and 3MF. Reading goes by the list at the end of the file, as every program does.
use crate::files::broken;
use crate::{Error, Result};
use std::io::{Read, Write};

/// More files than this are in no map.
const MOST_FILES: usize = 20_000;

pub struct Zip<'a> {
    data: &'a [u8],
    list: Vec<Inside>,
}

struct Inside {
    name: String,
    /// 0 as it is, 8 packed.
    method: u16,
    crc: u32,
    packed: usize,
    size: u64,
    at: usize,
}

fn u16_at(b: &[u8], at: usize) -> Option<usize> {
    Some(u16::from_le_bytes(b.get(at..at + 2)?.try_into().ok()?) as usize)
}

fn u32_at(b: &[u8], at: usize) -> Option<usize> {
    Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?) as usize)
}

/// Whether a name stays in its folder: no `..`, no beginning at the root, no drive.
pub fn is_inside(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with(['/', '\\'])
        && !name.contains(':')
        && !name.contains('\0')
        && name.split(['/', '\\']).all(|p| p != "..")
}

impl<'a> Zip<'a> {
    pub fn open(data: &'a [u8]) -> Result<Self> {
        // The end of the list is in the last bytes, before a remark of at most 64 KB.
        let from = data.len().saturating_sub(66_000);
        let end = data[from..]
            .windows(4)
            .rposition(|w| w == b"PK\x05\x06")
            .map(|i| i + from)
            .ok_or_else(|| broken("the packed file has no list"))?;
        let bad = || broken("the list of the packed file is damaged");
        let many = u16_at(data, end + 10).ok_or_else(bad)?;
        let mut at = u32_at(data, end + 16).ok_or_else(bad)?;
        if many > MOST_FILES {
            return Err(broken("too many files in one"));
        }
        let mut list = vec![];
        for _ in 0..many {
            if data.get(at..at + 4) != Some(b"PK\x01\x02") {
                return Err(bad());
            }
            let h = data.get(at..at + 46).ok_or_else(bad)?;
            let g = |i| u16_at(h, i).unwrap_or(0);
            let l = |i| u32_at(h, i).unwrap_or(0);
            let (name, extra, remark) = (g(28), g(30), g(32));
            let raw = data.get(at + 46..at + 46 + name).ok_or_else(bad)?;
            let name_text = String::from_utf8_lossy(raw).replace('\\', "/");
            // One with a secret word cannot be read, and one that leaves its folder is not shown at all.
            if g(8) & 1 == 0 && is_inside(&name_text) && !name_text.ends_with('/') {
                list.push(Inside {
                    name: name_text,
                    method: g(10) as u16,
                    crc: l(16) as u32,
                    packed: l(20),
                    size: l(24) as u64,
                    at: l(42),
                });
            }
            at += 46 + name + extra + remark;
        }
        Ok(Self { data, list })
    }

    pub fn names(&self) -> impl Iterator<Item = &str> {
        self.list.iter().map(|i| i.name.as_str())
    }

    /// One file, not larger than `most` bytes.
    pub fn read(&self, name: &str, most: u64) -> Result<Vec<u8>> {
        let i = self
            .list
            .iter()
            .find(|i| i.name == name)
            .ok_or_else(|| Error::Nothing(format!("no {name}")))?;
        if i.size > most {
            return Err(broken("a file inside is too large"));
        }
        let bad = || broken("a file inside is damaged");
        let skip = 30 + u16_at(self.data, i.at + 26).ok_or_else(bad)? + u16_at(self.data, i.at + 28).ok_or_else(bad)?;
        let from = i.at + skip;
        let raw = self.data.get(from..from.saturating_add(i.packed)).ok_or_else(bad)?;
        let out = match i.method {
            0 => raw.to_vec(),
            8 => {
                let mut out = Vec::with_capacity((i.size as usize).min(raw.len().saturating_mul(20)));
                // The size in the list may lie. One byte more than it says is enough to see that.
                flate2::read::DeflateDecoder::new(raw)
                    .take(i.size + 1)
                    .read_to_end(&mut out)
                    .map_err(|_| bad())?;
                out
            }
            _ => return Err(broken("a file inside is packed in a way that is not known")),
        };
        let mut c = flate2::Crc::new();
        c.update(&out);
        if out.len() as u64 != i.size || c.sum() != i.crc {
            return Err(bad());
        }
        Ok(out)
    }
}

/// Packs some files into one.
pub fn write(files: &[(&str, Vec<u8>)]) -> Result<Vec<u8>> {
    let (mut out, mut list) = (vec![], vec![]);
    for (name, b) in files {
        if b.len() as u64 >= u32::MAX as u64 || out.len() as u64 >= u32::MAX as u64 {
            return Err(broken("too large for one file"));
        }
        let mut z = flate2::write::DeflateEncoder::new(vec![], flate2::Compression::default());
        z.write_all(b)?;
        let packed = z.finish()?;
        let mut c = flate2::Crc::new();
        c.update(b);
        let at = out.len() as u32;
        // Version, flags (names in UTF-8), packed, time and date of 1 January 2026, sum, sizes, length of the name.
        let mut h = vec![];
        for v in [20u16, 0x800, 8, 0, (46 << 9) | (1 << 5) | 1] {
            h.extend(v.to_le_bytes());
        }
        h.extend(c.sum().to_le_bytes());
        h.extend((packed.len() as u32).to_le_bytes());
        h.extend((b.len() as u32).to_le_bytes());
        h.extend((name.len() as u16).to_le_bytes());
        h.extend([0, 0]);
        out.extend(b"PK\x03\x04");
        out.extend(&h);
        out.extend(name.as_bytes());
        out.extend(&packed);
        list.extend(b"PK\x01\x02\x14\x00");
        list.extend(&h);
        list.extend([0; 10]);
        list.extend(at.to_le_bytes());
        list.extend(name.as_bytes());
    }
    let from = out.len() as u32;
    let n = (files.len() as u16).to_le_bytes();
    out.extend(&list);
    out.extend(b"PK\x05\x06\0\0\0\0");
    out.extend(n);
    out.extend(n);
    out.extend((list.len() as u32).to_le_bytes());
    out.extend(from.to_le_bytes());
    out.extend([0, 0]);
    Ok(out)
}
