//! Many map files, one map. Each is mapped into memory, so a piece costs no copy until it is asked for.
use crate::area::format::{directory, number, unpack, varint, Entry, Head, Pack};
use crate::{Error, Result};
use memmap2::Mmap;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// How many directories one file keeps unpacked. One is about 4,000 entries, 100 KB.
const KEEP: usize = 24;

/// One map file.
pub struct File {
    map: Mmap,
    pub head: Head,
    root: Vec<Entry>,
    /// Directory by its place, with the time it was last used.
    leaves: Mutex<(u64, Leaves)>,
    /// When the map was made, in Unix seconds, 0 where the file does not say.
    pub made: i64,
}

type Leaves = HashMap<u64, (u64, Arc<Vec<Entry>>)>;

impl File {
    pub fn open(path: &Path) -> Result<Self> {
        let file = std::fs::File::open(path)?;
        // SAFETY: yfgo writes a map file once under another name and never changes it afterwards.
        let map = unsafe { Mmap::map(&file)? };
        let head = Head::read(&map)?;
        let part = |(from, n): (u64, u64)| slice(&map, from, n);
        let root = directory(part(head.root)?, head.pack)?;
        let made = part(head.about)
            .and_then(|b| unpack(b, head.pack, 16 << 20))
            .ok()
            .and_then(|b| made(&b))
            .unwrap_or(0);
        // A file that was cut short is found here and not when somebody looks at the map.
        if head.data.1 > 0 && head.data.0.saturating_add(head.data.1) > map.len() as u64 {
            return Err(Error::Broken("the map file is not whole".into()));
        }
        Ok(Self {
            map,
            head,
            root,
            leaves: Mutex::new((0, HashMap::new())),
            made,
        })
    }

    /// The words the maker wrote about the map, as JSON.
    pub fn about(&self) -> Result<String> {
        let b = unpack(
            slice(&self.map, self.head.about.0, self.head.about.1)?,
            self.head.pack,
            16 << 20,
        )?;
        Ok(String::from_utf8_lossy(&b).into_owned())
    }

    /// When a map was made, by the words of its maker. 0 where they do not say.
    pub fn made_of(about: &[u8]) -> i64 {
        made(about).unwrap_or(0)
    }

    /// One piece, packed as the file keeps it (`head.tiles`).
    pub fn raw(&self, z: u8, x: u32, y: u32) -> Option<&[u8]> {
        if z > 30 || x >= 1 << z || y >= 1 << z {
            return None;
        }
        self.by_number(number(z, x, y))
    }

    pub fn by_number(&self, id: u64) -> Option<&[u8]> {
        let e = self.entry(id)?;
        slice(&self.map, self.head.data.0.checked_add(e.offset)?, e.length as u64).ok()
    }

    pub fn entry(&self, id: u64) -> Option<Entry> {
        let mut found = find(&self.root, id)?;
        for _ in 0..4 {
            if found.run > 0 {
                return Some(found);
            }
            found = find(&self.leaf(found)?, id)?;
        }
        None
    }

    fn leaf(&self, e: Entry) -> Option<Arc<Vec<Entry>>> {
        let mut l = self.leaves.lock().unwrap_or_else(|p| p.into_inner());
        l.0 += 1;
        let now = l.0;
        if let Some((used, d)) = l.1.get_mut(&e.offset) {
            *used = now;
            return Some(d.clone());
        }
        let raw = slice(&self.map, self.head.leaves.0.checked_add(e.offset)?, e.length as u64).ok()?;
        let d = Arc::new(directory(raw, self.head.pack).ok()?);
        if l.1.len() >= KEEP {
            if let Some(oldest) = l.1.iter().min_by_key(|(_, v)| v.0).map(|(k, _)| *k) {
                l.1.remove(&oldest);
            }
        }
        l.1.insert(e.offset, (now, d.clone()));
        Some(d)
    }

    /// Every entry in the order of the numbers.
    pub fn each<'a>(&'a self, on: &mut dyn FnMut(Entry, &'a [u8]) -> Result<()>) -> Result<()> {
        self.walk(&self.root, on, 0)
    }

    fn walk<'a>(&'a self, dir: &[Entry], on: &mut dyn FnMut(Entry, &'a [u8]) -> Result<()>, depth: u8) -> Result<()> {
        if depth > 4 {
            return Err(Error::Broken("the directories go in a circle".into()));
        }
        for e in dir {
            if e.run == 0 {
                let raw = slice(&self.map, self.head.leaves.0.saturating_add(e.offset), e.length as u64)?;
                self.walk(&directory(raw, self.head.pack)?, on, depth + 1)?;
            } else {
                on(
                    *e,
                    slice(&self.map, self.head.data.0.saturating_add(e.offset), e.length as u64)?,
                )?;
            }
        }
        Ok(())
    }
}

fn slice(map: &[u8], from: u64, n: u64) -> Result<&[u8]> {
    usize::try_from(from)
        .ok()
        .and_then(|a| map.get(a..a.checked_add(usize::try_from(n).ok()?)?))
        .ok_or_else(|| Error::Broken("the map file is not whole".into()))
}

fn find(dir: &[Entry], id: u64) -> Option<Entry> {
    let e = *dir.get(dir.partition_point(|e| e.id <= id).checked_sub(1)?)?;
    (e.run == 0 || id < e.id + e.run as u64).then_some(e)
}

/// `yfgo:made` is written by yfgo, in Unix seconds. The planet file of Protomaps has a date in words.
fn made(about: &[u8]) -> Option<i64> {
    let v: serde_json::Value = serde_json::from_slice(about).ok()?;
    if let Some(n) = v.get("yfgo:made").and_then(|n| n.as_i64()) {
        return Some(n);
    }
    let t = v.get("planetiler:osm:osmosisreplicationtime")?.as_str()?;
    let mut n = t
        .split(|c: char| !c.is_ascii_digit())
        .filter_map(|p| p.parse::<i64>().ok());
    let (y, m, d) = (n.next()?, n.next()?, n.next()?);
    Some(crate::geo::days(y, m as u32, d as u32) * 86_400)
}

/// Regions, and whatever else has a map, as one. For one piece the newest file wins, and of two that are equally old the
/// one that was named later.
pub struct Tiles {
    files: Vec<(PathBuf, File)>,
}

impl Tiles {
    /// Opens all files. One that is broken or gone is left out, so that one bad region never hides the others; ask
    /// [`Tiles::missing`] what was left out.
    pub fn open(files: &[PathBuf]) -> Result<Self> {
        let mut list: Vec<(usize, PathBuf, File)> = files
            .iter()
            .enumerate()
            .filter_map(|(i, p)| match File::open(p) {
                Ok(f) => Some((i, p.clone(), f)),
                Err(e) => {
                    log::warn!("a map file was left out: {}", e.code());
                    None
                }
            })
            .collect();
        if list.is_empty() && !files.is_empty() {
            // Say why the first one did not open.
            File::open(&files[0])?;
        }
        list.sort_by_key(|(i, _, f)| std::cmp::Reverse((f.made, *i)));
        Ok(Self {
            files: list.into_iter().map(|(_, p, f)| (p, f)).collect(),
        })
    }

    /// The files that were asked for but could not be opened.
    pub fn missing(&self, files: &[PathBuf]) -> Vec<PathBuf> {
        files
            .iter()
            .filter(|p| !self.files.iter().any(|(q, _)| q == *p))
            .cloned()
            .collect()
    }

    pub fn files(&self) -> impl Iterator<Item = &File> {
        self.files.iter().map(|(_, f)| f)
    }

    /// The bytes of one piece, unpacked (plain MVT, PNG, WebP), because every map engine takes that. `None` where no
    /// file has it.
    pub fn get(&self, z: u8, x: u32, y: u32) -> Option<Vec<u8>> {
        self.files()
            .find_map(|f| unpack(f.raw(z, x, y)?, f.head.tiles, 64 << 20).ok())
    }

    /// The same piece as it is in the file, with how it is packed.
    pub fn raw(&self, z: u8, x: u32, y: u32) -> Option<(&[u8], Pack)> {
        self.files().find_map(|f| Some((f.raw(z, x, y)?, f.head.tiles)))
    }

    /// The lowest and the highest zoom of all files.
    pub fn zoom(&self) -> Option<(u8, u8)> {
        self.files()
            .map(|f| f.head.zoom)
            .reduce(|a, b| (a.0.min(b.0), a.1.max(b.1)))
    }
}

/// A store for pieces that came from the internet, in one file that grows to `most` bytes and then starts over with its
/// newer half. Killed at any moment, it loses at most the piece that was being written.
pub struct Cache {
    path: PathBuf,
    most: u64,
    inner: Mutex<Store>,
}

struct Store {
    file: std::fs::File,
    list: Places,
    end: u64,
}

/// Number of the piece: where it is, how long, when it was kept (Unix seconds).
type Places = HashMap<u64, (u64, u32, i64)>;

const MARK: [u8; 4] = *b"yfc1";

impl Cache {
    pub fn open(path: &Path, most: u64) -> Result<Self> {
        let mut file = std::fs::File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(path)?;
        let (list, end) = Self::list(&mut file)?;
        file.set_len(end)?;
        Ok(Self {
            path: path.into(),
            most,
            inner: Mutex::new(Store { file, list, end }),
        })
    }

    /// Reads the list and ends before the first piece that is not whole.
    fn list(file: &mut std::fs::File) -> Result<(Places, u64)> {
        use std::io::{BufReader, Read, Seek};
        let size = file.metadata()?.len();
        file.rewind()?;
        let mut r = BufReader::with_capacity(1 << 16, file);
        let (mut list, mut at) = (HashMap::new(), 0u64);
        let mut h = [0u8; 28];
        while at + 28 <= size && r.read_exact(&mut h).is_ok() && h[..4] == MARK {
            let mut p = &h[4..];
            let (id, when, n, sum) = (take8(&mut p), take8(&mut p) as i64, take4(&mut p), take4(&mut p));
            if sum != check(id, when, n) || at + 28 + n as u64 > size {
                break;
            }
            list.insert(id, (at + 28, n, when));
            at += 28 + n as u64;
            r.seek_relative(n as i64)?;
        }
        Ok((list, at))
    }

    /// The piece and when it was kept.
    pub fn get(&self, z: u8, x: u32, y: u32) -> Option<(Vec<u8>, i64)> {
        use std::io::{Read, Seek, SeekFrom};
        let mut s = self.inner.lock().unwrap_or_else(|p| p.into_inner());
        let &(at, n, when) = s.list.get(&number(z, x, y))?;
        let mut b = vec![0; n as usize];
        s.file.seek(SeekFrom::Start(at)).ok()?;
        s.file.read_exact(&mut b).ok()?;
        // The sum of the bytes stands at their end: a disk that lies is not shown as a map.
        let (body, sum) = b.split_at(b.len().checked_sub(4)?);
        let good = sum == crc(body).to_le_bytes();
        if !good {
            s.list.remove(&number(z, x, y));
            return None;
        }
        b.truncate(n as usize - 4);
        Some((b, when))
    }

    pub fn put(&self, z: u8, x: u32, y: u32, piece: &[u8], when: i64) -> Result<()> {
        use std::io::{Seek, SeekFrom, Write};
        let mut s = self.inner.lock().unwrap_or_else(|p| p.into_inner());
        if s.end + piece.len() as u64 + 32 > self.most {
            self.shrink(&mut s)?;
        }
        let (id, n) = (number(z, x, y), piece.len() as u32 + 4);
        let mut b = Vec::with_capacity(piece.len() + 32);
        b.extend(MARK);
        b.extend(id.to_le_bytes());
        b.extend(when.to_le_bytes());
        b.extend(n.to_le_bytes());
        b.extend(check(id, when, n).to_le_bytes());
        b.extend(piece);
        b.extend(crc(piece).to_le_bytes());
        let end = s.end;
        s.file.seek(SeekFrom::Start(end))?;
        s.file.write_all(&b)?;
        s.list.insert(id, (end + 28, n, when));
        s.end = end + b.len() as u64;
        Ok(())
    }

    pub fn clear(&self) -> Result<()> {
        let mut s = self.inner.lock().unwrap_or_else(|p| p.into_inner());
        s.file.set_len(0)?;
        s.list.clear();
        s.end = 0;
        Ok(())
    }

    pub fn bytes(&self) -> u64 {
        self.inner.lock().unwrap_or_else(|p| p.into_inner()).end
    }

    /// Keeps what came last, up to half of the size.
    fn shrink(&self, s: &mut Store) -> Result<()> {
        use std::io::{Read, Seek, SeekFrom, Write};
        let mut live: Vec<(u64, u32)> = s.list.values().map(|v| (v.0, v.1)).collect();
        live.sort_unstable_by_key(|v| std::cmp::Reverse(v.0));
        let mut sum = 0;
        live.retain(|v| {
            sum += v.1 as u64 + 28;
            sum <= self.most / 2
        });
        live.reverse();
        let part = crate::area::format::beside(&self.path, "new");
        let mut to = std::io::BufWriter::new(
            std::fs::File::options()
                .read(true)
                .write(true)
                .create(true)
                .truncate(true)
                .open(&part)?,
        );
        let mut b = vec![];
        for (at, n) in live {
            b.resize(n as usize + 28, 0);
            s.file.seek(SeekFrom::Start(at - 28))?;
            s.file.read_exact(&mut b)?;
            to.write_all(&b)?;
        }
        let mut file = to.into_inner().map_err(|e| Error::File(e.to_string()))?;
        let (list, end) = Self::list(&mut file)?;
        // Windows does not rename over an open file: let go of the old one first.
        s.file = file;
        if std::fs::rename(&part, &self.path).is_err() {
            // The old file is still open elsewhere. Write into it instead.
            std::fs::copy(&part, &self.path)?;
            s.file = std::fs::File::options().read(true).write(true).open(&self.path)?;
            let _ = std::fs::remove_file(&part);
        }
        s.list = list;
        s.end = end;
        Ok(())
    }
}

fn take8(b: &mut &[u8]) -> u64 {
    let (a, r) = b.split_at(8);
    *b = r;
    a.iter().rev().fold(0, |v, &x| v << 8 | x as u64)
}

fn take4(b: &mut &[u8]) -> u32 {
    let (a, r) = b.split_at(4);
    *b = r;
    a.iter().rev().fold(0, |v, &x| v << 8 | x as u32)
}

pub(crate) fn crc(b: &[u8]) -> u32 {
    let mut c = flate2::Crc::new();
    c.update(b);
    c.sum()
}

fn check(id: u64, when: i64, n: u32) -> u32 {
    let mut c = flate2::Crc::new();
    c.update(&id.to_le_bytes());
    c.update(&when.to_le_bytes());
    c.update(&n.to_le_bytes());
    c.sum()
}

/// Whether bytes look like a vector piece: used by tests and when a file from somebody else is taken in.
pub fn looks_like_map(plain: &[u8]) -> bool {
    let mut at = 0;
    plain.is_empty() || matches!(varint(plain, &mut at), Ok(26))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::area::Writer;
    use crate::testing::{file, folder, Dice};

    const TILE: (u8, u32, u32) = (15, 23412, 13662);

    #[test]
    fn a_real_piece_comes_unpacked() {
        let t = Tiles::open(&[file("cp.pmtiles")]).unwrap();
        let b = t.get(TILE.0, TILE.1, TILE.2).unwrap();
        assert!(b.len() > 1000 && looks_like_map(&b));
        assert_eq!(&t.raw(TILE.0, TILE.1, TILE.2).unwrap().0[..2], &[0x1f, 0x8b]);
        assert!(t.get(15, 0, 0).is_none() && t.get(3, 99, 0).is_none() && t.get(31, 0, 0).is_none());
    }

    #[allow(clippy::type_complexity)]
    fn map(path: &Path, made: i64, pieces: &[((u8, u32, u32), &[u8])]) {
        let about = format!("{{\"yfgo:made\":{made}}}");
        let mut w = Writer::new(path, (0, 15), [77.0, 28.0, 78.0, 29.0], 1, Pack::Plain, &about).unwrap();
        for ((z, x, y), b) in pieces {
            w.put(*z, *x, *y, b).unwrap();
        }
        w.finish().unwrap();
    }

    #[test]
    fn the_newest_region_wins_and_the_others_fill_in() {
        let d = folder("newest");
        let (a, b) = (d.join("a.pmtiles"), d.join("b.pmtiles"));
        map(&a, 200, &[((3, 1, 1), b"new")]);
        map(&b, 100, &[((3, 1, 1), b"old"), ((3, 2, 1), b"only here")]);
        for order in [[a.clone(), b.clone()], [b.clone(), a.clone()]] {
            let t = Tiles::open(&order).unwrap();
            assert_eq!(t.get(3, 1, 1).unwrap(), b"new");
            assert_eq!(t.get(3, 2, 1).unwrap(), b"only here");
        }
    }

    #[test]
    fn many_pieces_in_any_order_come_back() {
        let d = folder("many");
        let p = d.join("m.pmtiles");
        let mut r = Dice(1);
        let mut w = Writer::new(&p, (0, 14), [0.0, 0.0, 1.0, 1.0], 1, Pack::Plain, "{}").unwrap();
        let mut want = HashMap::new();
        for _ in 0..60_000 {
            let z = 8 + r.below(7) as u8;
            let k = (z, r.below(1 << z) as u32, r.below(1 << z) as u32);
            if want.contains_key(&k) {
                continue;
            }
            let b = if r.below(3) == 0 {
                b"sea".to_vec()
            } else {
                r.next().to_le_bytes().to_vec()
            };
            w.put(k.0, k.1, k.2, &b).unwrap();
            want.insert(k, b);
        }
        w.finish().unwrap();
        let t = Tiles::open(std::slice::from_ref(&p)).unwrap();
        assert!(
            t.files[0].1.head.leaves.1 > 0,
            "this test needs directories under directories"
        );
        for (k, b) in &want {
            assert_eq!(&t.get(k.0, k.1, k.2).unwrap(), b);
        }
        let mut n = 0;
        t.files[0]
            .1
            .each(&mut |e, _| {
                n += e.run as usize;
                Ok(())
            })
            .unwrap();
        assert_eq!(n, want.len());
        assert_eq!(
            std::fs::read_dir(&d).unwrap().count(),
            1,
            "nothing is left beside the file"
        );
    }

    #[test]
    fn broken_files_are_errors_and_do_not_hide_good_ones() {
        let d = folder("broken");
        let good = std::fs::read(file("cp.pmtiles")).unwrap();
        for (i, b) in [vec![], vec![7; 5000], good[..100_000].to_vec(), good[..100].to_vec()]
            .iter()
            .enumerate()
        {
            let p = d.join(format!("{i}.pmtiles"));
            std::fs::write(&p, b).unwrap();
            assert!(Tiles::open(std::slice::from_ref(&p)).is_err(), "{i}");
            let both = [p.clone(), file("cp.pmtiles")];
            let t = Tiles::open(&both).unwrap();
            assert!(t.get(TILE.0, TILE.1, TILE.2).is_some());
            assert_eq!(t.missing(&both), [p]);
        }
        assert!(Tiles::open(&[]).unwrap().get(0, 0, 0).is_none());
    }

    #[test]
    fn any_changed_byte_is_no_crash() {
        let d = folder("bytes");
        let good = std::fs::read(file("cp.pmtiles")).unwrap();
        let mut r = Dice(9);
        for _ in 0..150 {
            let mut b = good.clone();
            for _ in 0..4 {
                let at = r.below(20_000) as usize;
                b[at] = r.next() as u8;
            }
            let p = d.join("x.pmtiles");
            std::fs::write(&p, &b).unwrap();
            if let Ok(t) = Tiles::open(std::slice::from_ref(&p)) {
                let _ = t.get(TILE.0, TILE.1, TILE.2);
                let _ = t.files[0].1.each(&mut |_, _| Ok(()));
            }
        }
    }

    #[test]
    fn the_cache_keeps_the_newest_and_survives_a_cut() {
        let p = folder("cache").join("c.yfc");
        let c = Cache::open(&p, 100_000).unwrap();
        for i in 0..500u32 {
            c.put(12, i, 7, &[i as u8; 1000], 5).unwrap();
        }
        assert!(c.bytes() <= 100_000);
        assert_eq!(c.get(12, 499, 7).unwrap(), (vec![243u8; 1000], 5));
        assert!(c.get(12, 1, 7).is_none());
        c.put(12, 499, 7, b"newer", 6).unwrap();
        drop(c);
        let n = std::fs::metadata(&p).unwrap().len();
        std::fs::File::options()
            .write(true)
            .open(&p)
            .unwrap()
            .set_len(n - 3)
            .unwrap();
        let c = Cache::open(&p, 100_000).unwrap();
        assert_eq!(
            c.get(12, 499, 7).unwrap().0,
            vec![243u8; 1000],
            "the one before the cut"
        );
        assert_eq!(c.get(12, 498, 7).unwrap().0.len(), 1000);
        c.clear().unwrap();
        assert!(c.get(12, 498, 7).is_none() && c.bytes() == 0);
    }
}
