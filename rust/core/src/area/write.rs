//! Loads the pieces of a region into its own map file. It can be stopped at any moment, also by a phone that dies: what is
//! whole stays, and the rest goes on from there.
//!
//! Beside `map.pmtiles` there are three files while it is not finished. `.part` has the final size from the start, `.plan`
//! says which piece goes where, and `.log` gets one line for each range that was written, with its checksum.
use crate::area::format::{beside, broken, front, put_varint, varint, write_directory, Entry, Head, Pack};
use crate::area::kept::{pieces, ranges, until, Pieces, Source};
use crate::area::shape::Shape;
use crate::area::sums::Sums;
use crate::tiles::{crc, File as MapFile};
use crate::{Error, Result};
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::ops::Range;
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Progress {
    pub done: u64,
    pub all: u64,
}

/// What to do after a step.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Go {
    On,
    /// Stop here. The next call goes on from this place.
    Pause,
}

/// Pieces less than this apart are loaded together.
const GAP: u64 = 20_000;
/// One request loads at most so much, so that a bad line loses little.
const MOST: u64 = 4_000_000;

/// One piece on its way: where it is in the planet file, how long it is, where it goes, its checksum where known.
#[derive(Clone, Copy)]
struct Move {
    from: u64,
    length: u32,
    to: u64,
    same: bool,
}

/// The making of one region's map.
pub struct Job {
    to: PathBuf,
    part: File,
    log: File,
    moves: Vec<Move>,
    /// The range to ask for, and which moves are in it.
    chunks: Vec<(Range<u64>, Range<usize>)>,
    done: Vec<bool>,
    progress: Progress,
    sums: HashMap<u64, u32>,
}

/// Everything about a region that is known before the first piece is loaded.
pub struct Plan<'a> {
    pub pieces: &'a Pieces,
    /// Names the exact source, such as `world-202612`. If it is another one next time, the work begins anew.
    pub id: &'a str,
    /// JSON of the maker, kept in the new file.
    pub about: &'a str,
    /// When the data was made, Unix seconds.
    pub made: i64,
    pub bounds: [f64; 4],
    /// The region of last month, for the pieces that are the same.
    pub old: Option<&'a MapFile>,
    /// Checksums of pieces by their place in the source, to find damage on the way. May be empty.
    pub sums: HashMap<u64, u32>,
}

impl Job {
    /// Starts anew. `on` hears how the copying from the old region goes.
    pub fn begin(to: &Path, plan: Plan, on: &mut dyn FnMut(Progress) -> Go) -> Result<Self> {
        drop_files(to);
        let p = plan.pieces;
        // New places, in the order of the numbers. The same piece twice is stored once.
        let (mut places, mut end) = (HashMap::new(), 0u64);
        let mut list = Vec::with_capacity(p.entries.len());
        let mut moves = vec![];
        for (i, e) in p.entries.iter().enumerate() {
            let same = plan.old.is_some() && p.same.get(i).copied().unwrap_or(false);
            let at = *places.entry(e.offset).or_insert_with(|| {
                let at = end;
                end += e.length as u64;
                moves.push(Move {
                    from: p.head.data.0 + e.offset,
                    length: e.length,
                    to: at,
                    same,
                });
                at
            });
            list.push(Entry { offset: at, ..*e });
        }
        let mut about: serde_json::Value = serde_json::from_str(plan.about).unwrap_or(serde_json::json!({}));
        if let Some(m) = about.as_object_mut() {
            m.insert("yfgo:made".into(), plan.made.into());
        }
        let like = Head {
            bounds: plan.bounds,
            ..p.head.clone()
        };
        let head = front(&list, &like, &about.to_string())?;
        let data = head.len() as u64;
        moves.iter_mut().for_each(|m| m.to += data);

        let mut b = vec![];
        put_varint(&mut b, plan.id.len() as u64);
        b.extend(plan.id.as_bytes());
        put_varint(&mut b, moves.len() as u64);
        let mut last = 0i64;
        for m in &moves {
            // Neighbours in the source are neighbours here too, so these numbers are small.
            let d = m.from as i64 - last;
            put_varint(&mut b, ((d << 1) ^ (d >> 63)) as u64);
            put_varint(&mut b, (m.length as u64) << 1 | m.same as u64);
            last = m.from as i64 + m.length as i64;
        }
        put_varint(&mut b, data);
        let mut part = create(&beside(to, "part"))?;
        part.write_all(&head)?;
        part.set_len(data + end)?;
        let log = create(&beside(to, "log"))?;
        // The plan comes last: without it nothing goes on.
        let plan_new = beside(to, "plan.new");
        let mut f = create(&plan_new)?;
        f.write_all(&zstd::bulk::compress(&b, 3)?)?;
        f.write_all(&crc(&b).to_le_bytes())?;
        f.sync_all()?;
        drop(f);
        std::fs::rename(&plan_new, beside(to, "plan"))?;
        let mut job = Self::new(to, part, log, moves, plan.sums);
        if let Some(old) = plan.old {
            job.take_old(old, &list, data, on)?;
        }
        Ok(job)
    }

    /// Goes on with what was begun. `None` when nothing was, or it was from another source: then begin.
    pub fn go_on(to: &Path, id: &str) -> Result<Option<Self>> {
        let Ok(raw) = std::fs::read(beside(to, "plan")) else {
            return Ok(None);
        };
        let Some((packed, sum)) = raw.split_at_checked(raw.len().saturating_sub(4)) else {
            return Ok(None);
        };
        let Ok(b) = zstd::stream::decode_all(packed) else {
            return Ok(None);
        };
        if sum != crc(&b).to_le_bytes() {
            return Ok(None);
        }
        let Ok((plan_id, mut moves, data)) = read_plan(&b) else {
            return Ok(None);
        };
        if plan_id != id {
            return Ok(None);
        }
        let mut end = data;
        for m in moves.iter_mut() {
            m.to = end;
            end += m.length as u64;
        }
        let open = |n: &str| OpenOptions::new().read(true).write(true).open(beside(to, n));
        let (Ok(part), Ok(log)) = (open("part"), open("log")) else {
            return Ok(None);
        };
        if part.metadata()?.len() != end {
            return Ok(None);
        }
        let mut job = Self::new(to, part, log, moves, HashMap::new());
        job.read_log()?;
        Ok(Some(job))
    }

    fn new(to: &Path, part: File, log: File, moves: Vec<Move>, sums: HashMap<u64, u32>) -> Self {
        let all = moves.iter().map(|m| m.length as u64).sum();
        let mut moves = moves;
        moves.sort_unstable_by_key(|m| (m.same, m.from));
        let news = moves.partition_point(|m| !m.same);
        // Those of the old region are planned like the others, in case it is gone when this goes on.
        let mut chunks = vec![];
        for (from, to) in [(0, news), (news, moves.len())] {
            let entries: Vec<Entry> = moves[from..to]
                .iter()
                .map(|m| Entry {
                    id: 0,
                    offset: m.from,
                    length: m.length,
                    run: 1,
                })
                .collect();
            let mut at = from;
            for r in ranges(&entries, 0, GAP, MOST) {
                let first = at;
                while at < to && moves[at].from + moves[at].length as u64 <= r.end {
                    at += 1;
                }
                chunks.push((r, first..at));
            }
        }
        Self {
            to: to.into(),
            part,
            log,
            moves,
            done: vec![false; chunks.len()],
            chunks,
            progress: Progress { done: 0, all },
            sums,
        }
    }

    /// Believes only those lines of the log whose bytes are really there.
    fn read_log(&mut self) -> Result<()> {
        let mut b = vec![];
        self.log.seek(SeekFrom::Start(0))?;
        self.log.read_to_end(&mut b)?;
        let mut good = 0;
        for line in b.as_chunks::<12>().0 {
            let n = |i: usize| u32::from_le_bytes([line[i], line[i + 1], line[i + 2], line[i + 3]]);
            let (chunk, sum) = (n(0), n(4));
            if n(8) != crc(&line[..8]) {
                break;
            }
            good += 12;
            let of = match self.chunks.get(chunk as usize) {
                Some(c) if !self.done[chunk as usize] => c.1.clone(),
                _ => continue,
            };
            if self.sum_on_disk(of.clone())? == sum {
                self.progress.done += self.moves[of].iter().map(|m| m.length as u64).sum::<u64>();
                self.done[chunk as usize] = true;
            }
        }
        self.log.set_len(good)?;
        self.log.seek(SeekFrom::End(0))?;
        Ok(())
    }

    fn sum_on_disk(&mut self, moves: Range<usize>) -> Result<u32> {
        let (mut sum, mut b) = (flate2::Crc::new(), vec![]);
        for m in &self.moves[moves] {
            b.resize(m.length as usize, 0);
            self.part.seek(SeekFrom::Start(m.to))?;
            self.part.read_exact(&mut b)?;
            sum.update(&b);
        }
        Ok(sum.sum())
    }

    fn take_old(&mut self, old: &MapFile, list: &[Entry], data: u64, on: &mut dyn FnMut(Progress) -> Go) -> Result<()> {
        let by_place: HashMap<u64, u64> = list.iter().rev().map(|e| (e.offset + data, e.id)).collect();
        for i in 0..self.chunks.len() {
            let of = self.chunks[i].1.clone();
            if !self.moves[of.start].same {
                continue;
            }
            let mut sum = flate2::Crc::new();
            let mut bytes = 0;
            for m in &self.moves[of] {
                let piece = by_place
                    .get(&m.to)
                    .and_then(|id| old.by_number(*id))
                    .filter(|p| p.len() == m.length as usize)
                    .ok_or_else(|| broken("the old region has not what it had"))?;
                self.part.seek(SeekFrom::Start(m.to))?;
                self.part.write_all(piece)?;
                sum.update(piece);
                bytes += m.length as u64;
            }
            self.write_log(i as u32, sum.sum())?;
            self.done[i] = true;
            self.progress.done += bytes;
            if on(self.progress) == Go::Pause {
                return Err(Error::Stopped);
            }
        }
        Ok(())
    }

    fn write_log(&mut self, chunk: u32, sum: u32) -> Result<()> {
        let mut line = chunk.to_le_bytes().to_vec();
        line.extend(sum.to_le_bytes());
        line.extend(crc(&line).to_le_bytes());
        self.log.write_all(&line)?;
        Ok(())
    }

    /// The byte ranges that are still to be loaded. They may come in any order.
    pub fn left(&self) -> Vec<Range<u64>> {
        self.chunks
            .iter()
            .zip(&self.done)
            .filter(|(_, d)| !**d)
            .map(|(c, _)| c.0.clone())
            .collect()
    }

    pub fn progress(&self) -> Progress {
        self.progress
    }

    /// Takes the bytes of one whole range from [`Job::left`]. Bytes that are damaged are refused, and can be asked for
    /// again.
    pub fn give(&mut self, from: u64, bytes: &[u8]) -> Result<Progress> {
        let i = self
            .chunks
            .iter()
            .position(|c| c.0.start == from && c.0.end - from == bytes.len() as u64)
            .ok_or_else(|| broken("these bytes were not asked for"))?;
        if self.done[i] {
            return Ok(self.progress);
        }
        let moves = self.chunks[i].1.clone();
        let mut sum = flate2::Crc::new();
        for m in &self.moves[moves.clone()] {
            let a = (m.from - from) as usize;
            let piece = &bytes[a..a + m.length as usize];
            if self.sums.get(&m.from).is_some_and(|s| *s != crc(piece)) {
                return Err(broken("a piece was damaged on the way"));
            }
            sum.update(piece);
        }
        // Neighbours that stay neighbours are written in one go.
        let mut k = moves.start;
        while k < moves.end {
            let (a, mut n) = (self.moves[k], self.moves[k].length as u64);
            k += 1;
            while k < moves.end && self.moves[k].from == a.from + n && self.moves[k].to == a.to + n {
                n += self.moves[k].length as u64;
                k += 1;
            }
            self.part.seek(SeekFrom::Start(a.to))?;
            let at = (a.from - from) as usize;
            self.part.write_all(&bytes[at..at + n as usize])?;
        }
        self.write_log(i as u32, sum.sum())?;
        self.done[i] = true;
        self.progress.done += self.moves[moves].iter().map(|m| m.length as u64).sum::<u64>();
        Ok(self.progress)
    }

    /// Gives the file its name. Before this, an old region under the same name still works.
    pub fn finish(self) -> Result<()> {
        if self.done.iter().any(|d| !d) {
            return Err(Error::Nothing("not everything is loaded yet".into()));
        }
        self.part.sync_all()?;
        drop((self.part, self.log));
        std::fs::rename(beside(&self.to, "part"), &self.to)?;
        let _ = std::fs::remove_file(beside(&self.to, "plan"));
        let _ = std::fs::remove_file(beside(&self.to, "log"));
        Ok(())
    }
}

/// Throws away what was begun.
pub fn drop_files(to: &Path) {
    for n in ["plan", "plan.new", "log", "part"] {
        let _ = std::fs::remove_file(beside(to, n));
    }
}

fn create(p: &Path) -> Result<File> {
    Ok(OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(true)
        .open(p)?)
}

fn read_plan(b: &[u8]) -> Result<(String, Vec<Move>, u64)> {
    let mut at = 0;
    let n = varint(b, &mut at)? as usize;
    let id = b.get(at..at.saturating_add(n)).ok_or_else(|| broken("plan"))?;
    let id = String::from_utf8_lossy(id).into_owned();
    at += n;
    let n = varint(b, &mut at)? as usize;
    let (mut moves, mut last) = (vec![], 0i64);
    for _ in 0..n {
        let d = varint(b, &mut at)?;
        let from = last + ((d >> 1) as i64 ^ -((d & 1) as i64));
        let l = varint(b, &mut at)?;
        moves.push(Move {
            from: from as u64,
            length: (l >> 1) as u32,
            to: 0,
            same: l & 1 == 1,
        });
        last = from + (l >> 1) as i64;
    }
    Ok((id, moves, varint(b, &mut at)?))
}

/// Marks the pieces that the old region has already, by checksum. `sums` are those of the new pieces by their place in
/// the source (`data` and `offset`).
pub fn mark_same(p: &mut Pieces, old: &MapFile, sums: &HashMap<u64, u32>) {
    p.same = p
        .entries
        .iter()
        .map(|e| {
            sums.get(&(p.head.data.0 + e.offset)).is_some_and(|s| {
                old.by_number(e.id)
                    .is_some_and(|b| b.len() == e.length as usize && crc(b) == *s)
            })
        })
        .collect();
}

/// What an update has to do: all pieces of the shape, with those marked that the old region has already. Without a list of
/// checksums nothing can be known to be the same, so everything is loaded.
pub fn changed(
    old: &Path,
    source: &mut dyn Source,
    sums: Option<&mut dyn Source>,
    shape: &Shape,
    deepest: u8,
) -> Result<Pieces> {
    let mut p = pieces(source, shape, deepest)?;
    if let Some(s) = sums {
        let want: Vec<u64> = p.entries.iter().map(|e| p.head.data.0 + e.offset).collect();
        let known = until(&mut Sums::new(), s, &mut |s: &mut Sums| s.of(&want))?;
        mark_same(&mut p, &MapFile::open(old)?, &known);
    }
    Ok(p)
}

/// Loads a whole region from a source that may be waited for. Paused or killed, the next call goes on.
pub fn write_region(
    source: &mut dyn Source,
    pieces: &Pieces,
    to: &Path,
    old: Option<&MapFile>,
    on: &mut dyn FnMut(Progress) -> Go,
) -> Result<()> {
    // Two files with the same pieces at the same places are the same file for this.
    let list = write_directory(&pieces.entries);
    let id = format!("{:08x}-{}-{}", crc(&list), list.len(), pieces.head.data.0);
    let mut job = match Job::go_on(to, &id)? {
        Some(j) => j,
        None => {
            let (at, n) = pieces.head.about;
            let raw = source.load(at, n)?;
            let about = crate::area::format::unpack(&raw, pieces.head.pack, 16 << 20)?;
            let about = String::from_utf8_lossy(&about).into_owned();
            let plan = Plan {
                pieces,
                id: &id,
                about: &about,
                made: MapFile::made_of(about.as_bytes()),
                bounds: pieces.head.bounds,
                old,
                sums: HashMap::new(),
            };
            Job::begin(to, plan, on)?
        }
    };
    for r in job.left() {
        let b = source.load(r.start, r.end - r.start)?;
        if on(job.give(r.start, &b)?) == Go::Pause {
            return Err(Error::Stopped);
        }
    }
    job.finish()
}

/// Leaves out what other saved regions have already, so that regions that lie over each other keep shared pieces once.
pub fn leave_out(p: &mut Pieces, others: &[MapFile]) {
    let left: Vec<Entry> = std::mem::take(&mut p.entries)
        .into_iter()
        .filter(|e| {
            !others
                .iter()
                .any(|o| (0..e.run.max(1)).all(|i| o.entry(e.id + i as u64).is_some()))
        })
        .collect();
    let deepest = p.head.zoom;
    *p = Pieces::new(left, p.head.clone());
    p.head.zoom = deepest;
}

/// Writes one map with all pieces of a shape that some files have together: when a region that others shared with goes, and
/// before one is given to somebody else. `files`: the best first.
pub fn join_maps(
    files: &[std::path::PathBuf],
    shape: &crate::area::Shape,
    to: &Path,
    stop: &crate::Stop,
) -> Result<()> {
    let maps = files.iter().map(|f| MapFile::open(f)).collect::<Result<Vec<_>>>()?;
    let first = maps.first().ok_or_else(|| Error::Nothing("there is no map".into()))?;
    let b = shape.bounds().map_or(first.head.bounds, |b| {
        if b.west <= b.east {
            [b.west, b.south, b.east, b.north]
        } else {
            [-180.0, b.south, 180.0, b.north]
        }
    });
    let (low, deep) = maps
        .iter()
        .fold((30, 0), |z, m| (m.head.zoom.0.min(z.0), m.head.zoom.1.max(z.1)));
    let mut about: serde_json::Value = serde_json::from_str(&first.about()?).unwrap_or(serde_json::json!({}));
    if let Some(m) = about.as_object_mut() {
        m.insert("yfgo:made".into(), first.made.into());
    }
    let mut w = crate::area::format::Writer::new(
        to,
        (low, deep),
        b,
        first.head.kind,
        first.head.tiles,
        &about.to_string(),
    )?;
    for (i, id) in shape.cover((low, deep)).into_iter().flatten().enumerate() {
        if i % 1024 == 0 && stop.stopped() {
            return Err(Error::Stopped);
        }
        let Some(m) = maps
            .iter()
            .filter(|m| m.head.tiles == first.head.tiles)
            .find_map(|m| m.by_number(id))
        else {
            continue;
        };
        let (z, x, y) = crate::area::format::piece_of(id);
        w.put(z, x, y, m)?;
    }
    w.finish()
}

/// Reads every piece once. For a region that came from somebody else, or a disk that is not trusted.
pub fn whole(path: &Path, stop: &crate::Stop) -> Result<()> {
    let f = MapFile::open(path)?;
    let mut n = 0u32;
    f.each(&mut |_, b| {
        n += 1;
        if n.is_multiple_of(256) && stop.stopped() {
            return Err(Error::Stopped);
        }
        if f.head.tiles != Pack::Plain {
            crate::area::format::unpack(b, f.head.tiles, 64 << 20)?;
        }
        Ok(())
    })
}

#[cfg(test)]
mod shared {
    use super::*;
    use crate::area::kept::{until, Kept};
    use crate::area::Shape;
    use crate::testing::{file, folder};

    #[test]
    fn regions_over_each_other_keep_a_piece_once() {
        let dir = folder("shared");
        let mut far = std::fs::File::open(file("cp.pmtiles")).unwrap();
        let (a, b) = (
            Shape::square(77.205, 28.62, 77.22, 28.64),
            Shape::square(77.212, 28.62, 77.23, 28.64),
        );
        let mut kept = Kept::new();
        let mut get =
            |s: &Shape, far: &mut std::fs::File| until(&mut kept, far, &mut |k: &mut Kept| k.pieces(s, 15)).unwrap();
        let pa = get(&a, &mut far);
        let (fa, fb) = (dir.join("a.pmtiles"), dir.join("b.pmtiles"));
        write_region(&mut far, &pa, &fa, None, &mut |_| Go::On).unwrap();
        let whole = get(&b, &mut far);
        let mut pb = whole.clone();
        leave_out(&mut pb, &[MapFile::open(&fa).unwrap()]);
        assert!(!pb.entries.is_empty() && pb.entries.len() < whole.entries.len() && pb.bytes < whole.bytes);
        write_region(&mut far, &pb, &fb, None, &mut |_| Go::On).unwrap();
        // The first one goes: the second gets what it had from it.
        let fc = dir.join("c.pmtiles");
        join_maps(&[fb, fa], &b, &fc, &crate::Stop::new()).unwrap();
        let c = MapFile::open(&fc).unwrap();
        let source = MapFile::open(&file("cp.pmtiles")).unwrap();
        for e in &whole.entries {
            assert_eq!(c.by_number(e.id), source.by_number(e.id));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::area::kept::tests::large;
    use crate::area::Writer;
    use crate::testing::{file, folder, Dice};
    use crate::Tiles;

    /// Counts the bytes that are read, and can fail on purpose.
    struct Line(File, u64);
    impl Source for Line {
        fn load(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
            self.1 += len;
            Source::load(&mut self.0, from, len)
        }
    }

    fn is_the_same(region: &Path, source: &Path, p: &Pieces) {
        let (a, b) = (MapFile::open(region).unwrap(), MapFile::open(source).unwrap());
        for e in &p.entries {
            for id in e.id..e.id + e.run as u64 {
                assert_eq!(a.by_number(id), b.by_number(id), "{id}");
            }
        }
    }

    #[test]
    fn a_region_is_the_same_bytes_as_its_source_and_as_large_as_was_said() {
        let source = file("cp.pmtiles");
        let to = folder("region").join("map.pmtiles");
        let mut f = File::open(&source).unwrap();
        let p = pieces(&mut f, &Shape::square(77.21, 28.625, 77.23, 28.64), 15).unwrap();
        let mut last = Progress { done: 0, all: 0 };
        write_region(&mut f, &p, &to, None, &mut |g| {
            last = g;
            Go::On
        })
        .unwrap();
        assert_eq!((last.done, last.all), (p.bytes, p.bytes));
        is_the_same(&to, &source, &p);
        let size = std::fs::metadata(&to).unwrap().len();
        assert!((size as f64 / p.bytes as f64) < 1.03, "{size} {}", p.bytes);
        whole(&to, &crate::Stop::new()).unwrap();
        assert_eq!(std::fs::read_dir(to.parent().unwrap()).unwrap().count(), 1);
        assert!(MapFile::open(&to).unwrap().about().unwrap().contains("vector_layers"));
    }

    #[test]
    fn stopped_at_any_moment_it_goes_on_and_loads_nothing_twice() {
        let source = large("resume");
        let shape = Shape::square(76.7, 28.3, 77.6, 28.9);
        let mut r = Dice(3);
        for round in 0..12 {
            let to = folder(&format!("resume{round}")).join("map.pmtiles");
            let mut f = File::open(&source).unwrap();
            let p = pieces(&mut f, &shape, 15).unwrap();
            // Small ranges, so that there are many moments to stop at.
            let plan = |p| Plan {
                pieces: p,
                id: "x",
                about: "{}",
                made: 7,
                bounds: [0.0; 4],
                old: None,
                sums: HashMap::new(),
            };
            let mut job = Job::begin(&to, plan(&p), &mut |_| Go::On).unwrap();
            let mut given = std::collections::HashSet::new();
            loop {
                let left = job.left();
                assert!(left.iter().all(|l| !given.contains(&l.start)));
                if left.is_empty() {
                    break;
                }
                // Killed: the job is dropped, sometimes with a line of the log half written.
                let l = &left[r.below(left.len() as u64) as usize];
                job.give(l.start, &f.load(l.start, l.end - l.start).unwrap()).unwrap();
                given.insert(l.start);
                drop(job);
                if r.below(2) == 0 {
                    let mut log = OpenOptions::new().append(true).open(beside(&to, "log")).unwrap();
                    log.write_all(&[1, 2, 3, 4, 5]).unwrap();
                }
                job = Job::go_on(&to, "x").unwrap().unwrap();
            }
            assert_eq!(job.progress().done, p.bytes);
            job.finish().unwrap();
            is_the_same(&to, &source, &p);
        }
    }

    #[test]
    fn bytes_that_never_reached_the_disk_are_loaded_again() {
        let source = file("cp.pmtiles");
        let to = folder("lost").join("map.pmtiles");
        let mut f = File::open(&source).unwrap();
        let p = pieces(&mut f, &Shape::square(77.205, 28.62, 77.235, 28.645), 15).unwrap();
        let plan = Plan {
            pieces: &p,
            id: "x",
            about: "{}",
            made: 7,
            bounds: [0.0; 4],
            old: None,
            sums: HashMap::new(),
        };
        let mut job = Job::begin(&to, plan, &mut |_| Go::On).unwrap();
        let l = job.left()[0].clone();
        let n = job.left().len();
        job.give(l.start, &f.load(l.start, l.end - l.start).unwrap()).unwrap();
        assert_eq!(job.left().len(), n - 1);
        let to_byte = job.moves[0].to;
        drop(job);
        let mut part = OpenOptions::new().write(true).open(beside(&to, "part")).unwrap();
        part.seek(SeekFrom::Start(to_byte + 5)).unwrap();
        part.write_all(&[0; 9]).unwrap();
        assert_eq!(Job::go_on(&to, "x").unwrap().unwrap().left().len(), n);
        // Another source, or a broken plan: nothing to go on with.
        assert!(Job::go_on(&to, "y").unwrap().is_none());
        std::fs::write(beside(&to, "plan"), b"??").unwrap();
        assert!(Job::go_on(&to, "x").unwrap().is_none());
        drop_files(&to);
        assert_eq!(std::fs::read_dir(to.parent().unwrap()).unwrap().count(), 0);
    }

    #[test]
    fn damage_on_the_way_is_refused() {
        let source = file("cp.pmtiles");
        let to = folder("damage").join("map.pmtiles");
        let mut f = File::open(&source).unwrap();
        let p = pieces(&mut f, &Shape::square(77.21, 28.63, 77.22, 28.64), 15).unwrap();
        let sums = p
            .entries
            .iter()
            .map(|e| {
                let at = p.head.data.0 + e.offset;
                (at, crc(&f.load(at, e.length as u64).unwrap()))
            })
            .collect();
        let plan = Plan {
            pieces: &p,
            id: "x",
            about: "{}",
            made: 7,
            bounds: [0.0; 4],
            old: None,
            sums,
        };
        let mut job = Job::begin(&to, plan, &mut |_| Go::On).unwrap();
        let l = job.left()[0].clone();
        let mut b = f.load(l.start, l.end - l.start).unwrap();
        b[3] ^= 1;
        assert!(job.give(l.start, &b).is_err());
        assert!(job.give(l.start + 1, &b).is_err() && job.finish().is_err());
    }

    /// The same map a month later: `n` in a hundred pieces are different. With its list of checksums.
    fn a_month_later(source: &Path, to: &Path, n: u64) -> PathBuf {
        let old = MapFile::open(source).unwrap();
        let mut w = Writer::new(
            to,
            old.head.zoom,
            old.head.bounds,
            1,
            old.head.tiles,
            "{\"yfgo:made\":99}",
        )
        .unwrap();
        let mut r = Dice(77);
        old.each(&mut |e, b| {
            for id in e.id..e.id + e.run as u64 {
                let (z, x, y) = crate::area::format::piece_of(id);
                let mut b = b.to_vec();
                if r.below(100) < n {
                    // Often as long as before: the length alone says nothing.
                    let i = b.len() / 2;
                    b[i] ^= 0x55;
                }
                w.put(z, x, y, &b)?;
            }
            Ok(())
        })
        .unwrap();
        w.finish().unwrap();
        let new = MapFile::open(to).unwrap();
        let mut sums = std::collections::BTreeMap::new();
        new.each(&mut |e, b| {
            sums.insert(new.head.data.0 + e.offset, crc(b));
            Ok(())
        })
        .unwrap();
        let p = beside(to, "sums");
        std::fs::write(&p, crate::area::sums::write(&sums.into_iter().collect::<Vec<_>>())).unwrap();
        p
    }

    #[test]
    fn an_update_loads_only_what_changed() {
        let source = large("update");
        let d = folder("update2");
        let shape = Shape::square(76.8, 28.4, 77.4, 28.8);
        let region = d.join("map.pmtiles");
        let mut f = File::open(&source).unwrap();
        let p = pieces(&mut f, &shape, 15).unwrap();
        write_region(&mut f, &p, &region, None, &mut |_| Go::On).unwrap();

        let later = d.join("later.pmtiles");
        let sums = a_month_later(&source, &later, 3);
        let mut f = Line(File::open(&later).unwrap(), 0);
        let mut s = File::open(&sums).unwrap();
        let p = changed(&region, &mut f, Some(&mut s), &shape, 15).unwrap();
        assert!(p.to_load() * 100 < p.bytes * 8, "{} of {}", p.to_load(), p.bytes);
        let new = d.join("new.pmtiles");
        let old = MapFile::open(&region).unwrap();
        write_region(&mut f, &p, &new, Some(&old), &mut |_| Go::On).unwrap();
        is_the_same(&new, &later, &p);
        assert_eq!(MapFile::open(&new).unwrap().made, 99);
        // The old one still works beside it, and the new one wins.
        assert!(
            Tiles::open(&[region.clone(), new])
                .unwrap()
                .files()
                .next()
                .unwrap()
                .made
                == 99
        );
        // Without checksums all of it is loaded.
        let all = changed(&region, &mut f, None, &shape, 15).unwrap();
        assert_eq!(all.to_load(), all.bytes);
    }

    #[test]
    fn an_update_that_loses_the_old_region_still_ends_well() {
        let source = large("orphan");
        let d = folder("orphan2");
        let shape = Shape::square(76.8, 28.4, 77.4, 28.8);
        let region = d.join("map.pmtiles");
        let mut f = File::open(&source).unwrap();
        let p = pieces(&mut f, &shape, 15).unwrap();
        write_region(&mut f, &p, &region, None, &mut |_| Go::On).unwrap();
        let later = d.join("later.pmtiles");
        let sums = a_month_later(&source, &later, 50);
        let (mut f, mut s) = (File::open(&later).unwrap(), File::open(&sums).unwrap());
        let p = changed(&region, &mut f, Some(&mut s), &shape, 15).unwrap();
        let new = d.join("new.pmtiles");
        let old = MapFile::open(&region).unwrap();
        let stopped = write_region(&mut f, &p, &new, Some(&old), &mut |_| Go::Pause);
        assert_eq!(stopped, Err(Error::Stopped));
        drop(old);
        std::fs::remove_file(&region).unwrap();
        write_region(&mut f, &p, &new, None, &mut |_| Go::On).unwrap();
        is_the_same(&new, &later, &p);
    }
}
