//! Joins the places of OpenStreetMap and Overture with how often people read about them, square by square.
use crate::source::Far;
use crate::{fail, Result};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufRead, BufReader, BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex};
use yfgo_core::pack::add_other;
use yfgo_core::pack::cells::{by_cell, cell_of, pack, Writer};
use yfgo_core::pack::join::{Grid, Key};
use yfgo_core::search::place::{flag, known_of_views};
use yfgo_core::search::words::{alike, plain};
use yfgo_core::search::{kinds, Place};

/// The marks of the heaps: OpenStreetMap, All the Places, Overture, Foursquare, what Foursquare knew years ago, chargers of Open
/// Charge Map, Wikivoyage, and GeoNames.
const FROM: [char; 8] = ['o', 'a', 'v', 'f', 'x', 'c', 'w', 'g'];

/// What waits for the disk, by source and degree.
type Parts = HashMap<(char, u32), Vec<u8>>;

/// Places on disk, one heap for each degree of the world and each source. They are packed, so 160 million fit.
pub struct Heap {
    folder: PathBuf,
    open: Mutex<(Parts, usize)>,
    /// So much waits in memory.
    most: usize,
}

impl Heap {
    pub fn new(folder: &Path, most: usize) -> Result<Self> {
        let _ = std::fs::remove_dir_all(folder);
        std::fs::create_dir_all(folder)?;
        Ok(Self {
            folder: folder.into(),
            open: Mutex::new((HashMap::new(), 0)),
            most,
        })
    }

    pub fn put(&self, from: char, l: &[Place]) -> Result<()> {
        let mut parts: Parts = HashMap::new();
        for p in l {
            // By the position as it is kept, with seven figures: one just beside a whole degree may move over it.
            let kept = |v: f64| (v * 1e7).round() / 1e7;
            let at = (kept(p.at.0), kept(p.at.1));
            let b = parts.entry((from, cell_of(at) / 16)).or_default();
            p.write(p.kind.0 as u64, b);
        }
        let full = {
            let mut o = self.open.lock().map_err(|_| fail("a thread failed"))?;
            for (k, b) in parts {
                o.1 += b.len();
                o.0.entry(k).or_default().extend(b);
            }
            if o.1 < self.most {
                return Ok(());
            }
            o.1 = 0;
            // Written while the others wait: two that write one file at once would mix it up.
            let full = std::mem::take(&mut o.0);
            self.write(&full)?;
            full
        };
        drop(full);
        Ok(())
    }

    fn write(&self, full: &Parts) -> Result<()> {
        for ((from, d), b) in full {
            let mut f = File::options()
                .append(true)
                .create(true)
                .open(self.folder.join(format!("{from}{d}")))?;
            // Frames one after the other are one stream for zstd.
            f.write_all(&zstd::encode_all(b.as_slice(), 1)?)?;
        }
        Ok(())
    }

    /// Everything to disk. Gives the degrees that have places, in order.
    pub fn close(&self) -> Result<Vec<u32>> {
        let mut o = self.open.lock().map_err(|_| fail("a thread failed"))?;
        self.write(&o.0)?;
        *o = (HashMap::new(), 0);
        let mut l: Vec<u32> = std::fs::read_dir(&self.folder)?
            .filter_map(|f| f.ok()?.file_name().to_str()?.get(1..)?.parse().ok())
            .collect();
        l.sort_unstable();
        l.dedup();
        Ok(l)
    }

    pub fn get(&self, from: char, d: u32) -> Result<Vec<Place>> {
        let p = self.folder.join(format!("{from}{d}"));
        if !p.exists() {
            return Ok(vec![]);
        }
        let b = zstd::decode_all(File::open(p)?)?;
        let list: Vec<_> = kinds().all().map(|k| k.0).collect();
        let (mut at, mut out) = (0, vec![]);
        while at < b.len() {
            out.push(Place::read(&b, &mut at, &list)?);
        }
        Ok(out)
    }

    pub fn forget(&self, d: u32) {
        for from in FROM {
            let _ = std::fs::remove_file(self.folder.join(format!("{from}{d}")));
        }
    }
}

/// How often each Wikidata item is read. `qrank.csv.gz`: `Q42,12345`.
pub struct Views {
    list: Vec<(u32, u32)>,
}

impl Views {
    pub fn read(far: &Far) -> Result<Self> {
        let b = BufReader::new(flate2::read::MultiGzDecoder::new(far.stream(0, far.size)));
        let mut list = vec![];
        for l in b.lines() {
            let l = l?;
            let Some((q, n)) = l.split_once(',') else { continue };
            let q = q.strip_prefix('Q').and_then(|q| q.parse::<u32>().ok());
            if let (Some(q), Ok(n)) = (q, n.trim().parse::<u64>()) {
                // Less than this says nothing, and most of the list is less.
                if n >= 120 {
                    list.push((q, n.min(u32::MAX as u64) as u32));
                }
            }
        }
        if list.is_empty() {
            return Err(fail("the list of views is empty"));
        }
        list.sort_unstable();
        Ok(Self { list })
    }

    pub fn of(&self, wikidata: &str) -> u64 {
        // Some places have several, "Q42;Q43". The first is meant.
        let q = wikidata.split(';').next().unwrap_or("").trim();
        let Some(q) = q.strip_prefix('Q').and_then(|q| q.parse::<u32>().ok()) else {
            return 0;
        };
        self.list
            .binary_search_by_key(&q, |l| l.0)
            .map_or(0, |i| self.list[i].1 as u64)
    }
}

/// The lists beside OpenStreetMap, of one degree.
#[derive(Default)]
pub struct Others {
    /// Of the companies themselves: they are sure, and they have opening hours.
    pub shops: Vec<Place>,
    pub overture: Vec<Place>,
    pub foursquare: Vec<Place>,
    /// Nobody has looked at these for years. They may complete a place that another list knows, and are none by themselves.
    pub old: Vec<Place>,
    pub chargers: Vec<Place>,
    pub travel: Vec<Place>,
    /// Villages, hills and postcodes.
    pub names: Vec<Place>,
}

/// What is the same without the same name: chargers, which have none, villages, which everybody writes in another way, and what
/// has the same number in Wikidata.
struct Beside {
    cells: HashMap<(u8, i32, i32), Vec<u32>>,
    numbers: HashMap<String, u32>,
}

impl Beside {
    fn new(l: &[Place]) -> Self {
        let mut b = Self {
            cells: HashMap::new(),
            numbers: HashMap::new(),
        };
        l.iter().enumerate().for_each(|(i, p)| b.put(i, p));
        b
    }

    /// 1: a charger, 2: a town or village, 0: neither.
    fn sort(p: &Place) -> u8 {
        let a = kinds().about(p.kind);
        match (a.id.as_str(), a.group.as_str()) {
            ("charging", _) => 1,
            ("village" | "town" | "city" | "suburb", _) => 2,
            _ => 0,
        }
    }

    fn cell(at: yfgo_core::Point) -> (i32, i32) {
        ((at.0 * 20.0).floor() as i32, (at.1 * 20.0).floor() as i32)
    }

    fn put(&mut self, i: usize, p: &Place) {
        if !p.wikidata.is_empty() {
            self.numbers.entry(p.wikidata.clone()).or_insert(i as u32);
        }
        let s = Self::sort(p);
        if s > 0 {
            let (x, y) = Self::cell(p.at);
            self.cells.entry((s, x, y)).or_default().push(i as u32);
        }
    }

    fn find(&self, p: &Place, all: &[Place]) -> Option<usize> {
        if let Some(&i) = self.numbers.get(&p.wikidata).filter(|_| !p.wikidata.is_empty()) {
            if yfgo_core::metres(all[i as usize].at, p.at) < 3_000.0 {
                return Some(i as usize);
            }
        }
        let s = Self::sort(p);
        if s == 0 {
            return None;
        }
        let (x, y) = Self::cell(p.at);
        let name = plain(&p.name);
        let mut best: Option<(f64, usize)> = None;
        for (dx, dy) in (-1..=1).flat_map(|i| (-1..=1).map(move |j| (i, j))) {
            for &i in self.cells.get(&(s, x + dx, y + dy)).into_iter().flatten() {
                let o = &all[i as usize];
                let far = yfgo_core::metres(o.at, p.at);
                let same = if s == 1 {
                    far < 60.0
                } else {
                    // The library puts a village up to some kilometres beside where it is.
                    far < 5_000.0 && {
                        let one = |n: &str| alike(&plain(n), &name) > 0.8;
                        one(&o.name) || o.names.iter().any(|n| one(&n.1))
                    }
                };
                if same && best.is_none_or(|b| far < b.0) {
                    best = Some((far, i as usize));
                }
            }
        }
        best.map(|b| b.1)
    }
}

/// One degree: every place once, with how known it is.
pub fn join(mut osm: Vec<Place>, others: Others, views: &Views) -> Vec<Place> {
    osm.sort_by_key(|p| p.id);
    osm.dedup_by_key(|p| p.id);
    for p in osm.iter_mut() {
        p.known = p.known.max(p.completeness()).max(known_of_views(views.of(&p.wikidata)));
    }
    let mut grid = Grid::default();
    // Without a name nothing can be the same. Beside each its list, by the mark of its heap.
    let mut at: Vec<(usize, char)> = vec![];
    for (i, p) in osm.iter().enumerate().filter(|p| !p.1.name.is_empty()) {
        grid.put(Key::of(p));
        at.push((i, 'o'));
    }
    let weak = |p: &Place| p.flags & flag::WEAK > 0;
    let mut all = osm;
    let mut beside = Beside::new(&all);
    for (from, mut l) in [
        ('a', others.shops),
        ('w', others.travel),
        ('c', others.chargers),
        ('v', others.overture),
        ('f', others.foursquare),
        ('x', others.old),
        ('g', others.names),
    ] {
        // The surest first, so that a weaker one of the same place finds it.
        l.sort_by(|a, b| {
            (weak(a).cmp(&weak(b)))
                .then(b.known.total_cmp(&a.known))
                .then(a.id.cmp(&b.id))
        });
        l.dedup_by_key(|p| p.id);
        for p in l {
            let k = Key::of(&p);
            let there = beside
                .find(&p, &all)
                .map(|i| (i, 'o'))
                .or_else(|| grid.same(&k).map(|i| at[i]));
            match there {
                Some((i, first)) => {
                    let there = &mut all[i];
                    let news = there.is_osm()
                        || there.phone.is_empty()
                        || there.website.is_empty()
                        || there.hours.is_empty() && !p.hours.is_empty();
                    let more = matches!(from, 'w' | 'c').then(|| p.more.clone());
                    // Two lists that do not know of each other are not both wrong.
                    let sure = !weak(there) || !weak(&p) || from == 'f' && first != 'f';
                    if news {
                        add_other(there, p);
                    }
                    for (k, v) in more.into_iter().flatten() {
                        if there.more(&k).is_none() {
                            there.more.push((k, v));
                        }
                    }
                    if sure && there.kind != kinds().other() {
                        there.flags &= !flag::WEAK;
                    }
                }
                None if from == 'x' => {}
                None => {
                    grid.put(k);
                    at.push((all.len(), from));
                    beside.put(all.len(), &p);
                    all.push(p);
                }
            }
        }
    }
    all
}

/// Writes one long file that is cut into parts.
pub struct Cut {
    folder: PathBuf,
    name: String,
    part: u64,
    now: Option<BufWriter<File>>,
    pub at: u64,
    pub sizes: Vec<u64>,
}

impl Cut {
    pub fn new(folder: &Path, name: &str, part: u64) -> Self {
        Self {
            folder: folder.into(),
            name: name.into(),
            part,
            now: None,
            at: 0,
            sizes: vec![],
        }
    }
}

impl Write for Cut {
    fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
        let inside = self.at % self.part;
        if inside == 0 && !b.is_empty() || self.now.is_none() {
            self.flush()?;
            let p = self.folder.join(format!("{}.{:03}", self.name, self.sizes.len()));
            self.now = Some(BufWriter::with_capacity(1 << 20, File::create(p)?));
            self.sizes.push(0);
        }
        let n = b.len().min((self.part - inside) as usize);
        if let Some(f) = &mut self.now {
            f.write_all(&b[..n])?;
        }
        self.at += n as u64;
        if let Some(s) = self.sizes.last_mut() {
            *s += n as u64;
        }
        Ok(n)
    }
    fn flush(&mut self) -> std::io::Result<()> {
        self.now.as_mut().map_or(Ok(()), |f| f.flush())
    }
}

/// The known ones of the world, for the small world inside the app.
fn is_famous(p: &Place) -> bool {
    let k = kinds();
    let a = k.about(p.kind);
    let least = match (a.id.as_str(), a.group.as_str()) {
        ("country" | "state" | "city", _) => 0.0,
        ("town", _) => 0.32,
        ("airport", _) => 0.3,
        ("train", _) => 0.42,
        (_, "sight" | "nature" | "park" | "faith" | "area") => 0.45,
        ("university" | "stadium" | "theatre" | "theme_park" | "zoo", _) => 0.5,
        _ => 0.62,
    };
    p.is_osm() && !p.name.is_empty() && p.known >= least
}

/// Joins degree by degree and writes `places.000` and so on with `places.list` into `to`, and `famous` beside them.
pub fn write(heap: &Heap, views: &Views, to: &Path, part: u64, made: i64, threads: usize) -> Result<u64> {
    let degrees = heap.close()?;
    std::fs::create_dir_all(to)?;
    let next = AtomicUsize::new(0);
    // Squares as packed frames, the famous places in them, and how many there are.
    type Done = (Vec<(u32, Vec<u8>)>, Vec<Place>, u64);
    type Ready = HashMap<usize, Done>;
    let work = |d: u32| -> Result<Done> {
        let l = {
            let others = Others {
                shops: heap.get('a', d)?,
                overture: heap.get('v', d)?,
                foursquare: heap.get('f', d)?,
                old: heap.get('x', d)?,
                chargers: heap.get('c', d)?,
                travel: heap.get('w', d)?,
                names: heap.get('g', d)?,
            };
            by_cell(join(heap.get('o', d)?, others, views))
        };
        let famous = l.iter().flat_map(|c| &c.1).filter(|p| is_famous(p)).cloned().collect();
        let n = l.iter().map(|c| c.1.len() as u64).sum();
        let packed = l.iter().map(|c| Ok((c.0, pack(&c.1)?))).collect::<Result<_>>()?;
        Ok((packed, famous, n))
    };
    let ready: Mutex<(Ready, usize, Option<crate::Fail>)> = Mutex::new((HashMap::new(), 0, None));
    let turn = Condvar::new();
    let mut w = Writer::new(Cut::new(to, "places", part));
    let mut famous: Vec<Place> = vec![];
    let mut count = 0u64;
    let threads = threads.max(1);
    std::thread::scope(|s| -> Result<()> {
        for _ in 0..threads {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                let Some(&d) = degrees.get(i) else { return };
                // Not far ahead of the writer, or the memory fills up.
                if let Ok(r) = ready.lock() {
                    drop(turn.wait_while(r, |r| i > r.1 + threads * 2 && r.2.is_none()));
                }
                let start = std::time::Instant::now();
                // A thread that ends without an answer would let the others wait for ever.
                let made = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| work(d)))
                    .unwrap_or_else(|_| Err(fail(format!("degree {d} cannot be joined"))));
                if start.elapsed().as_secs() > 60 {
                    eprintln!("degree {d} took {} s", start.elapsed().as_secs());
                }
                if let Ok(mut r) = ready.lock() {
                    match made {
                        Ok(l) => {
                            r.0.insert(i, l);
                        }
                        Err(e) => {
                            r.2.get_or_insert(e);
                        }
                    }
                }
                turn.notify_all();
            });
        }
        let written = (|| -> Result<()> {
            for i in 0..degrees.len() {
                let l = {
                    let r = ready.lock().map_err(|_| fail("a thread failed"))?;
                    let mut r = turn
                        .wait_while(r, |r| !r.0.contains_key(&i) && r.2.is_none())
                        .map_err(|_| fail("a thread failed"))?;
                    if let Some(e) = r.2.take() {
                        r.2 = Some(fail("stopped"));
                        next.store(degrees.len(), Ordering::Relaxed);
                        turn.notify_all();
                        return Err(e);
                    }
                    r.1 = i;
                    r.0.remove(&i).unwrap_or_default()
                };
                turn.notify_all();
                for (cell, frame) in l.0 {
                    w.put_packed(cell, &frame)?;
                }
                famous.extend(l.1);
                count += l.2;
                heap.forget(degrees[i]);
                if i % 500 == 499 {
                    eprintln!("{} of {} degrees, {count} places", i + 1, degrees.len());
                }
            }
            Ok(())
        })();
        if written.is_err() {
            // The threads wait for the writer. They have to hear that it is over, or this never ends.
            next.store(degrees.len(), Ordering::Relaxed);
            if let Ok(mut r) = ready.lock() {
                r.2.get_or_insert(fail("stopped"));
            }
            turn.notify_all();
        }
        written
    })?;
    std::fs::write(to.join("places.list"), w.finish(made)?)?;
    let mut f = BufWriter::new(File::create(to.join("famous"))?);
    let mut b = vec![];
    for p in &famous {
        p.write(p.kind.0 as u64, &mut b);
        f.write_all(&b)?;
        b.clear();
    }
    f.flush()?;
    eprintln!("{count} places, {} of them famous", famous.len());
    Ok(count)
}

pub fn read_famous(p: &Path) -> Result<Vec<Place>> {
    let mut b = vec![];
    File::open(p)?.read_to_end(&mut b)?;
    let list: Vec<_> = kinds().all().map(|k| k.0).collect();
    let (mut at, mut out) = (0, vec![]);
    while at < b.len() {
        out.push(Place::read(&b, &mut at, &list)?);
    }
    Ok(out)
}
