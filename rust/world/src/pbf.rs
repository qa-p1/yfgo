//! Reads the planet file of OpenStreetMap (PBF) for the places in it. The file holds points, then lines, then groups. It is
//! read in the other order: groups say which lines they need, lines which points, and so one reading is enough.
//! <https://wiki.openstreetmap.org/wiki/PBF_Format>
use crate::source::Far;
use crate::{fail, Result};
use std::io::Read;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use yfgo_core::area::format::varint;

/// So much of the file one thread takes at a time.
const TAKE: u64 = 24 << 20;
/// No block may be larger, by the description of the format.
const MOST: usize = 32 << 20;

/// One thing with its tags.
pub struct Thing<'a> {
    pub kind: char,
    pub id: u64,
    pub tags: Vec<(&'a str, &'a str)>,
    /// Points: where. Otherwise nothing.
    pub at: Option<(f64, f64)>,
    /// Lines: the points. Groups: members as type and number.
    pub refs: Vec<(char, u64)>,
}

/// Which of the three parts of the file.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Sort {
    Points,
    Lines,
    Groups,
}

enum Field<'a> {
    Number(u64),
    Bytes(&'a [u8]),
}

fn field<'a>(b: &'a [u8], at: &mut usize) -> Result<Option<(u64, Field<'a>)>> {
    if *at >= b.len() {
        return Ok(None);
    }
    let key = varint(b, at)?;
    let n = match key & 7 {
        0 => return Ok(Some((key >> 3, Field::Number(varint(b, at)?)))),
        1 => 8,
        2 => varint(b, at)? as usize,
        5 => 4,
        _ => return Err(fail("a field of a kind that is not known")),
    };
    let part = b
        .get(*at..at.saturating_add(n))
        .ok_or_else(|| fail("a block ends too early"))?;
    *at += n;
    Ok(Some((key >> 3, Field::Bytes(part))))
}

fn numbers(b: &[u8]) -> impl Iterator<Item = u64> + '_ {
    let mut at = 0;
    std::iter::from_fn(move || if at < b.len() { varint(b, &mut at).ok() } else { None })
}

fn unzig(v: u64) -> i64 {
    (v >> 1) as i64 ^ -((v & 1) as i64)
}

/// The head of a block: how long the data after it is.
fn head(b: &[u8]) -> Result<(bool, usize)> {
    let (mut at, mut data, mut size) = (0, false, None);
    while let Some(f) = field(b, &mut at)? {
        match f {
            (1, Field::Bytes(t)) => data = t == b"OSMData",
            (3, Field::Number(n)) => size = Some(n as usize),
            _ => {}
        }
    }
    let size = size
        .filter(|s| *s <= MOST)
        .ok_or_else(|| fail("a block without a size"))?;
    Ok((data, size))
}

fn unpack(b: &[u8]) -> Result<Vec<u8>> {
    let (mut at, mut size) = (0, 0);
    while let Some(f) = field(b, &mut at)? {
        match f {
            (1, Field::Bytes(raw)) => return Ok(raw.to_vec()),
            (2, Field::Number(n)) => size = (n as usize).min(MOST * 2),
            (3, Field::Bytes(z)) => {
                let mut out = Vec::with_capacity(size);
                flate2::read::ZlibDecoder::new(z)
                    .take(MOST as u64 * 2)
                    .read_to_end(&mut out)?;
                return Ok(out);
            }
            (7, Field::Bytes(z)) => return Ok(zstd::decode_all(z)?),
            _ => {}
        }
    }
    Err(fail("a block that is packed in a way that is not known"))
}

/// One unpacked block with its list of words.
pub struct Block {
    raw: Vec<u8>,
}

/// Which keys make a thing worth a look. A block without any of them is skipped quickly.
pub type Wanted<'a> = &'a (dyn Fn(&str) -> bool + Sync);

impl Block {
    /// What the block holds. `None` when it is empty.
    pub fn sort(&self) -> Result<Option<Sort>> {
        let mut at = 0;
        while let Some(f) = field(&self.raw, &mut at)? {
            if let (2, Field::Bytes(g)) = f {
                let mut at = 0;
                return Ok(match field(g, &mut at)? {
                    Some((1 | 2, _)) => Some(Sort::Points),
                    Some((3, _)) => Some(Sort::Lines),
                    Some((4, _)) => Some(Sort::Groups),
                    _ => None,
                });
            }
        }
        Ok(None)
    }

    /// Gives every thing that has a wanted key to `on`, also every line that `need` says yes to, and the place of every point to `point`, in the order of the file.
    pub fn read(
        &self,
        wanted: Wanted,
        need: &(dyn Fn(u64) -> bool + Sync),
        point: Option<&mut dyn FnMut(u64, i64, i64)>,
        on: &mut dyn FnMut(Thing) -> Result<()>,
    ) -> Result<()> {
        let (mut at, mut words, mut groups) = (0, vec![], vec![]);
        let (mut step, mut lat0, mut lon0) = (100i64, 0i64, 0i64);
        while let Some(f) = field(&self.raw, &mut at)? {
            match f {
                (1, Field::Bytes(b)) => {
                    let mut at = 0;
                    while let Some(f) = field(b, &mut at)? {
                        if let (1, Field::Bytes(w)) = f {
                            words.push(std::str::from_utf8(w).unwrap_or(""));
                        }
                    }
                }
                (2, Field::Bytes(b)) => groups.push(b),
                (17, Field::Number(n)) => step = n as i64,
                (19, Field::Number(n)) => lat0 = n as i64,
                (20, Field::Number(n)) => lon0 = n as i64,
                _ => {}
            }
        }
        let good: Vec<bool> = words.iter().map(|w| wanted(w)).collect();
        let any = good.iter().any(|g| *g);
        let word = |i: u64| words.get(i as usize).copied().unwrap_or("");
        let is = |i: u64| good.get(i as usize).copied().unwrap_or(false);
        // In steps of a ten millionth of a degree.
        let place = |v: i64, zero: i64| (zero + v * step) / 100;
        let mut point = point;
        for g in groups {
            let mut at = 0;
            while let Some(f) = field(g, &mut at)? {
                match f {
                    (2, Field::Bytes(d)) => {
                        let (mut ids, mut lats, mut lons, mut tags) = (&[][..], &[][..], &[][..], &[][..]);
                        let mut at = 0;
                        while let Some(f) = field(d, &mut at)? {
                            match f {
                                (1, Field::Bytes(b)) => ids = b,
                                (8, Field::Bytes(b)) => lats = b,
                                (9, Field::Bytes(b)) => lons = b,
                                (10, Field::Bytes(b)) => tags = b,
                                _ => {}
                            }
                        }
                        if !any && point.is_none() {
                            continue;
                        }
                        let (mut id, mut y, mut x) = (0i64, 0i64, 0i64);
                        let mut tags = numbers(tags);
                        for ((i, a), o) in numbers(ids).zip(numbers(lats)).zip(numbers(lons)) {
                            id += unzig(i);
                            y += unzig(a);
                            x += unzig(o);
                            if let Some(p) = point.as_deref_mut() {
                                p(id as u64, place(x, lon0), place(y, lat0));
                            }
                            if !any {
                                continue;
                            }
                            let (mut l, mut found) = (vec![], false);
                            while let Some(k) = tags.next().filter(|k| *k != 0) {
                                let v = tags.next().unwrap_or(0);
                                found |= is(k);
                                l.push((k, v));
                            }
                            if found {
                                on(Thing {
                                    kind: 'n',
                                    id: id as u64,
                                    tags: l.iter().map(|(k, v)| (word(*k), word(*v))).collect(),
                                    at: Some((place(x, lon0) as f64 / 1e7, place(y, lat0) as f64 / 1e7)),
                                    refs: vec![],
                                })?;
                            }
                        }
                    }
                    (n @ (1 | 3 | 4), Field::Bytes(b)) if any || n == 1 && point.is_some() || n == 3 => {
                        self.one(n, b, &word, &is, &place, (lon0, lat0), &mut point, need, on)?;
                    }
                    _ => {}
                }
            }
        }
        Ok(())
    }

    /// A point on its own, a line or a group.
    #[allow(clippy::too_many_arguments)]
    fn one<'w>(
        &self,
        n: u64,
        b: &[u8],
        word: &dyn Fn(u64) -> &'w str,
        is: &dyn Fn(u64) -> bool,
        place: &dyn Fn(i64, i64) -> i64,
        zero: (i64, i64),
        point: &mut Option<&mut dyn FnMut(u64, i64, i64)>,
        need: &(dyn Fn(u64) -> bool + Sync),
        on: &mut dyn FnMut(Thing) -> Result<()>,
    ) -> Result<()> {
        let (mut at, mut id, mut keys, mut values) = (0, 0u64, &[][..], &[][..]);
        let (mut x, mut y, mut refs, mut sorts) = (0i64, 0i64, &[][..], &[][..]);
        while let Some(f) = field(b, &mut at)? {
            match (n, f) {
                (1, (1, Field::Number(v))) => id = unzig(v) as u64,
                (_, (1, Field::Number(v))) => id = v,
                (_, (2, Field::Bytes(v))) => keys = v,
                (_, (3, Field::Bytes(v))) => values = v,
                (1, (8, Field::Number(v))) => y = unzig(v),
                (1, (9, Field::Number(v))) => x = unzig(v),
                (3, (8, Field::Bytes(v))) | (4, (9, Field::Bytes(v))) => refs = v,
                (4, (10, Field::Bytes(v))) => sorts = v,
                _ => {}
            }
        }
        let where_ = (place(x, zero.0), place(y, zero.1));
        if let (1, Some(p)) = (n, point.as_deref_mut()) {
            p(id, where_.0, where_.1);
        }
        if !numbers(keys).any(is) && !(n == 3 && need(id)) {
            return Ok(());
        }
        let mut last = 0i64;
        let mut sorts = numbers(sorts);
        let refs = numbers(refs)
            .map(|r| {
                last += unzig(r);
                let kind = match (n, sorts.next()) {
                    (4, Some(1)) => 'w',
                    (4, Some(2)) => 'r',
                    _ => 'n',
                };
                (kind, last as u64)
            })
            .collect();
        on(Thing {
            kind: match n {
                1 => 'n',
                3 => 'w',
                _ => 'r',
            },
            id,
            tags: numbers(keys)
                .zip(numbers(values))
                .map(|(k, v)| (word(k), word(v)))
                .collect(),
            at: (n == 1).then_some((where_.0 as f64 / 1e7, where_.1 as f64 / 1e7)),
            refs,
        })
    }
}

/// Finds the first block that begins at or after a place in the file. Blocks begin with their size and `OSMData`.
fn first_block(b: &[u8]) -> Option<usize> {
    const NAME: &[u8] = b"\x0a\x07OSMData";
    let mut from = 0;
    while let Some(i) = b[from..].windows(NAME.len()).position(|w| w == NAME) {
        let i = from + i;
        if i >= 4 {
            let n = u32::from_be_bytes([b[i - 4], b[i - 3], b[i - 2], b[i - 1]]) as usize;
            if (NAME.len()..200).contains(&n) && b.get(i..i + n).is_some_and(|h| head(h).is_ok_and(|h| h.0)) {
                return Some(i - 4);
            }
        }
        from = i + 1;
    }
    None
}

/// Every block that begins between two places of the file, in order.
pub fn blocks(far: &Far, from: u64, to: u64, on: &mut dyn FnMut(Block) -> Result<bool>) -> Result<()> {
    let to = to.min(far.size);
    let mut s = far.stream(from, far.size);
    let mut b: Vec<u8> = vec![];
    let more = |b: &mut Vec<u8>, s: &mut crate::source::Stream, n: usize| -> Result<bool> {
        let had = b.len();
        if had < n {
            (&mut *s).take((n - had) as u64).read_to_end(b)?;
        }
        Ok(b.len() >= n)
    };
    // `base`: where `b` begins in the file.
    let mut base = from;
    if from > 0 {
        loop {
            let n = b.len() + (1 << 20);
            let all = !more(&mut b, &mut s, n)?;
            if let Some(i) = first_block(&b) {
                b.drain(..i);
                base += i as u64;
                break;
            }
            if all || base >= to {
                return Ok(());
            }
            // Keep the end, where a name may be cut in two.
            let cut = b.len().saturating_sub(300);
            b.drain(..cut);
            base += cut as u64;
        }
    }
    while base < to {
        if !more(&mut b, &mut s, 4)? {
            return Ok(());
        }
        let n = u32::from_be_bytes([b[0], b[1], b[2], b[3]]) as usize;
        if n > 65_536 || !more(&mut b, &mut s, 4 + n)? {
            return Err(fail(format!("a broken block at {base}")));
        }
        let (data, size) = head(&b[4..4 + n])?;
        let end = 4 + n + size;
        if !more(&mut b, &mut s, end)? {
            return Err(fail("the file ends in a block"));
        }
        if data {
            let raw = unpack(&b[4 + n..end])?;
            if !on(Block { raw })? {
                return Ok(());
            }
        }
        b.drain(..end);
        base += end as u64;
    }
    Ok(())
}

/// Where lines and groups begin in the file. Close is enough: a little of the part before is read too.
pub fn parts(far: &Far) -> Result<(u64, u64)> {
    let sort_at = |at: u64| -> Result<Option<Sort>> {
        let mut found = None;
        blocks(far, at, far.size, &mut |b| {
            found = b.sort()?;
            Ok(found.is_none())
        })?;
        Ok(found)
    };
    let search = |want: Sort| -> Result<u64> {
        let (mut a, mut b) = (0, far.size);
        while b - a > 4 << 20 {
            let m = (a + b) / 2;
            if sort_at(m)?.is_some_and(|s| s < want) {
                a = m;
            } else {
                b = m;
            }
        }
        Ok(a)
    };
    Ok((search(Sort::Lines)?, search(Sort::Groups)?))
}

/// Reads a part of the file with several threads. `on` gets the blocks in no order, each with the number of its thread.
pub fn each_block(
    far: &Far,
    (from, to): (u64, u64),
    threads: usize,
    what: &str,
    on: &(dyn Fn(&Block) -> Result<()> + Sync),
) -> Result<()> {
    let next = AtomicU64::new(from);
    let failed: Mutex<Option<crate::Fail>> = Mutex::new(None);
    let start = std::time::Instant::now();
    std::thread::scope(|s| {
        for _ in 0..threads.max(1) {
            s.spawn(|| loop {
                let at = next.fetch_add(TAKE, Ordering::Relaxed);
                if at >= to || failed.lock().is_ok_and(|f| f.is_some()) {
                    return;
                }
                let done = blocks(far, at, (at + TAKE).min(to), &mut |b| on(&b).map(|_| true));
                if let Err(e) = done {
                    if let Ok(mut f) = failed.lock() {
                        f.get_or_insert(e);
                    }
                    return;
                }
                if (at - from) / TAKE % 40 == 39 {
                    let part = (at + TAKE - from) as f64 / (to - from) as f64;
                    let s = start.elapsed().as_secs_f64();
                    eprintln!(
                        "{what}: {:.0} % after {:.0} s, {:.0} MB/s",
                        part * 100.0,
                        s,
                        (at + TAKE - from) as f64 / 1e6 / s
                    );
                }
            });
        }
    });
    let f = failed.lock().ok().and_then(|mut f| f.take());
    f.map_or(Ok(()), Err)
}
