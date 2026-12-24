//! A checksum for every piece of the planet map, so that an update loads only what changed.
//!
//! The planet file has none. The program that copies it makes one list for each part of it (`map.sums.000`). A list is
//! cut into blocks, so the sums of a city are a few kilobytes.
//!
//! `YFS1`, how many blocks (u32), then for each block the place of its first piece in the planet file (u64) and where the
//! block begins (u32), the end (u32), then the blocks: per piece the distance from the one before (varint) and its CRC-32.
use crate::area::format::{broken, put_varint, varint};
use crate::area::kept::{Asks, Step};
use crate::Result;
use std::collections::HashMap;

const BLOCK: usize = 2048;

/// Writes a list. `pieces`: where each piece begins in the planet file, and its CRC-32. In order, each once.
pub fn write(pieces: &[(u64, u32)]) -> Vec<u8> {
    let (mut table, mut body) = (vec![], vec![]);
    let blocks = pieces.chunks(BLOCK);
    let front = 12 + blocks.len() * 12;
    for block in blocks {
        table.extend(block[0].0.to_le_bytes());
        table.extend(((front + body.len()) as u32).to_le_bytes());
        let mut last = block[0].0;
        for (at, sum) in block {
            put_varint(&mut body, at - last);
            body.extend(sum.to_le_bytes());
            last = *at;
        }
    }
    let mut b = b"YFS1".to_vec();
    b.extend(((table.len() / 12) as u32).to_le_bytes());
    b.extend(table);
    b.extend(((front + body.len()) as u32).to_le_bytes());
    b.extend(body);
    b
}

/// What is known of one list.
#[derive(Default)]
pub struct Sums {
    blocks: Option<u32>,
    /// First piece, and where the block begins. One more at the end.
    table: Vec<(u64, u32)>,
    known: HashMap<usize, HashMap<u64, u32>>,
}

fn u32_at(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?))
}

impl Sums {
    pub fn new() -> Self {
        Self::default()
    }

    /// The sums of pieces, by where they begin in the planet file. One that is not in the list is left out.
    pub fn of(&mut self, pieces: &[u64]) -> Result<Step<HashMap<u64, u32>>> {
        let Some(n) = self.blocks else {
            return Ok(Step::Need(std::iter::once(0..8).collect()));
        };
        if self.table.is_empty() {
            return Ok(Step::Need(std::iter::once(0..12 + n as u64 * 12).collect()));
        }
        let (mut out, mut need): (_, Vec<std::ops::Range<u64>>) = (HashMap::new(), vec![]);
        let mut pieces = pieces.to_vec();
        pieces.sort_unstable();
        for p in pieces {
            let last = self.table.len() - 1;
            let Some(i) = self.table[..last].partition_point(|b| b.0 <= p).checked_sub(1) else {
                continue;
            };
            if let Some(b) = self.known.get(&i) {
                if let Some(s) = b.get(&p) {
                    out.insert(p, *s);
                }
                continue;
            }
            let (a, e) = (self.table[i].1 as u64, self.table[i + 1].1 as u64);
            match need.last_mut() {
                Some(l) if l.end >= e => {}
                Some(l) if l.end == a && e - l.start < 4_000_000 => l.end = e,
                _ => need.push(a..e),
            }
        }
        Ok(if need.is_empty() {
            Step::Done(out)
        } else {
            Step::Need(need)
        })
    }
}

impl Asks for Sums {
    fn give(&mut self, from: u64, b: &[u8]) -> Result<()> {
        if from == 0 && self.blocks.is_none() {
            if b.get(..4) != Some(b"YFS1") {
                return Err(broken("this is no list of checksums"));
            }
            self.blocks = u32_at(b, 4).filter(|n| *n < 50_000_000);
            if self.blocks.is_none() {
                return Err(broken("the list of checksums ends too early"));
            }
            return Ok(());
        }
        if from == 0 {
            let n = self.blocks.unwrap_or(0) as usize;
            let mut table = Vec::with_capacity(n + 1);
            for i in 0..n {
                let first = b.get(8 + i * 12..16 + i * 12).and_then(|s| s.try_into().ok());
                match (first, u32_at(b, 16 + i * 12)) {
                    (Some(f), Some(at)) => table.push((u64::from_le_bytes(f), at)),
                    _ => return Err(broken("the list of checksums ends too early")),
                }
            }
            let end = u32_at(b, 8 + n * 12).ok_or_else(|| broken("the list of checksums ends too early"))?;
            table.push((u64::MAX, end));
            if table.windows(2).any(|w| w[0].0 > w[1].0 || w[0].1 > w[1].1) {
                return Err(broken("the list of checksums is not in order"));
            }
            self.table = table;
            return Ok(());
        }
        let end = from + b.len() as u64;
        for i in 0..self.table.len().saturating_sub(1) {
            let (a, e) = (self.table[i].1 as u64, self.table[i + 1].1 as u64);
            if a < from || e > end {
                continue;
            }
            let part = &b[(a - from) as usize..(e - from) as usize];
            let (mut at, mut place, mut m) = (0, self.table[i].0, HashMap::new());
            while at < part.len() {
                place = place.wrapping_add(varint(part, &mut at)?);
                let sum = u32_at(part, at).ok_or_else(|| broken("the list of checksums ends too early"))?;
                at += 4;
                m.insert(place, sum);
            }
            self.known.insert(i, m);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::area::kept::until;
    use crate::testing::{folder, Dice};

    #[test]
    fn the_sum_of_any_piece_is_found_with_little_reading() {
        let mut r = Dice(1);
        let mut at = 5_000_000_000u64;
        let list: Vec<(u64, u32)> = (0..50_000)
            .map(|_| {
                at += 1 + r.below(9000);
                (at, r.next() as u32)
            })
            .collect();
        let p = folder("sums").join("map.sums");
        std::fs::write(&p, write(&list)).unwrap();
        let want: Vec<u64> = list[30_000..31_000].iter().map(|l| l.0).chain([17, at + 1]).collect();
        let (mut s, mut f) = (Sums::new(), std::fs::File::open(&p).unwrap());
        let got = until(&mut s, &mut f, &mut |s: &mut Sums| s.of(&want)).unwrap();
        assert_eq!(got.len(), 1000);
        assert!(list[30_000..31_000].iter().all(|l| got[&l.0] == l.1));
        assert!(s.known.len() <= 3);
    }

    #[test]
    fn an_empty_or_broken_list_is_no_crash() {
        let p = folder("sums2").join("s");
        std::fs::write(&p, write(&[])).unwrap();
        let ask = |s: &mut Sums| s.of(&[1, 2]);
        let mut f = std::fs::File::open(&p).unwrap();
        assert!(until(&mut Sums::new(), &mut f, &mut { ask }).unwrap().is_empty());
        std::fs::write(&p, b"YFS1\xff\xff\x00\x00 something").unwrap();
        assert!(until(&mut Sums::new(), &mut std::fs::File::open(&p).unwrap(), &mut { ask }).is_err());
    }
}
