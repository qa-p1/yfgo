//! The places of the world for one region, and the making of its search index.
use crate::api::area::YfShape;
use crate::api::stop::{ranges, YfError, YfRange, YfStop};
use flutter_rust_bridge::frb;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use yfgo_core::pack::cells::{List, Load};
use yfgo_core::pack::{make_index, make_places, Work};
use yfgo_core::tiles::File;

/// The list of the world's places (`places.list`), kept by the app for each month.
#[frb(opaque)]
#[derive(Clone)]
pub struct YfWorldPlaces {
    inner: Arc<List>,
}

impl YfWorldPlaces {
    pub fn read(bytes: Vec<u8>) -> Result<YfWorldPlaces, YfError> {
        Ok(Self {
            inner: Arc::new(List::read(&bytes)?),
        })
    }

    /// When they were made, Unix seconds.
    #[frb(sync)]
    pub fn made(&self) -> i64 {
        self.inner.made
    }

    /// Bytes of the places inside a shape, to show beside the size of the map.
    pub fn bytes(&self, shape: &YfShape) -> i64 {
        self.inner
            .inside(&shape.inner)
            .iter()
            .map(|c| (c.1.end - c.1.start) as i64)
            .sum()
    }
}

/// The loading of the places of one region into a folder. What is there already is not loaded again.
#[frb(opaque)]
pub struct YfPlacesLoad {
    list: Arc<List>,
    inner: Mutex<Load>,
}

impl YfPlacesLoad {
    pub fn begin(folder: String, world: &YfWorldPlaces, shape: &YfShape) -> Result<YfPlacesLoad, YfError> {
        Ok(Self {
            list: world.inner.clone(),
            inner: Mutex::new(Load::begin(&PathBuf::from(folder), &world.inner, &shape.inner)?),
        })
    }
    /// Only the best known places of each square, about `most` bytes of it, for a first look at a large city. A `begin` in the
    /// same folder goes on from there.
    pub fn first(folder: String, world: &YfWorldPlaces, shape: &YfShape, most: i64) -> Result<YfPlacesLoad, YfError> {
        let l = Load::first(&PathBuf::from(folder), &world.inner, &shape.inner, most.max(1) as u64)?;
        Ok(Self {
            list: world.inner.clone(),
            inner: Mutex::new(l),
        })
    }
    /// Whether there are more places than these.
    #[frb(sync)]
    pub fn is_cut(&self) -> bool {
        self.lock().is_cut()
    }
    fn lock(&self) -> std::sync::MutexGuard<'_, Load> {
        self.inner.lock().unwrap_or_else(|p| p.into_inner())
    }
    /// What is still missing, as places in the whole file `places` (all its parts one after the other).
    pub fn left(&self) -> Vec<YfRange> {
        ranges(self.lock().left())
    }
    /// Takes one of the ranges, whole.
    pub fn give(&self, from: i64, bytes: Vec<u8>) -> Result<(), YfError> {
        Ok(self.lock().give(from.max(0) as u64, &bytes)?)
    }
    #[frb(sync)]
    pub fn bytes(&self) -> i64 {
        self.lock().bytes() as i64
    }
    #[frb(sync)]
    pub fn done(&self) -> i64 {
        self.lock().done() as i64
    }
}

/// How far a long call is. Ask it from a timer while the call runs.
#[frb(opaque)]
#[derive(Clone, Default)]
pub struct YfHowFar {
    pub(crate) part: Arc<AtomicU32>,
}

impl YfHowFar {
    #[frb(sync)]
    pub fn new() -> Self {
        Self::default()
    }
    /// 0 to 1.
    #[frb(sync)]
    pub fn part(&self) -> f64 {
        self.part.load(Ordering::Relaxed) as f64 / 1000.0
    }
}

/// Writes the search index of a region from its finished map and its places, and gives back how many places and streets
/// are in it. Without `places` the map alone gives fewer places and no phones. `made`: Unix seconds.
pub fn yf_make_index(
    map: String,
    places: Option<YfPlacesLoad>,
    shape: &YfShape,
    to: String,
    made: i64,
    stop: &YfStop,
    how_far: &YfHowFar,
) -> Result<i64, YfError> {
    let map = File::open(&PathBuf::from(map))?;
    let load = places.as_ref().map(|p| (p.list.as_ref(), p.lock()));
    let work = Work {
        map: &map,
        places: load.as_ref().map(|(list, load)| (*list, &**load)),
        shape: &shape.inner,
        made,
    };
    let n = make_index(&work, &PathBuf::from(to), &stop.inner, &mut |f| {
        how_far.part.store((f * 1000.0) as u32, Ordering::Relaxed)
    })?;
    Ok(n as i64)
}

/// Writes a search index from the loaded places alone, for around a point where no map is saved.
pub fn yf_make_places(places: YfPlacesLoad, to: String, made: i64, stop: &YfStop) -> Result<i64, YfError> {
    let load = places.lock();
    Ok(make_places(&places.list, &load, &PathBuf::from(to), made, &stop.inner)? as i64)
}

/// A map file of pictures that the app loaded one by one, such as satellite pictures.
#[frb(opaque)]
pub struct YfPictures {
    inner: Mutex<Option<yfgo_core::area::format::Writer>>,
}

impl YfPictures {
    /// `kind`: `png`, `jpg` or `webp`. `about`: JSON with the credit.
    pub fn begin(
        to: String,
        lowest: u8,
        deepest: u8,
        shape: &YfShape,
        kind: String,
        about: String,
    ) -> Result<YfPictures, YfError> {
        let b = shape.inner.bounds();
        let bounds = b.map_or([-180.0, -85.0, 180.0, 85.0], |b| {
            if b.west <= b.east {
                [b.west, b.south, b.east, b.north]
            } else {
                [-180.0, b.south, 180.0, b.north]
            }
        });
        let kind = match kind.as_str() {
            "png" => 2,
            "webp" => 4,
            _ => 3,
        };
        let to = PathBuf::from(to);
        let w = yfgo_core::area::format::Writer::new(
            &to,
            (lowest, deepest),
            bounds,
            kind,
            yfgo_core::area::Pack::Plain,
            &about,
        )?;
        Ok(Self {
            inner: Mutex::new(Some(w)),
        })
    }
    /// One piece, in the order that `YfShape::pieces` gives them.
    pub fn put(&self, z: u8, x: u32, y: u32, picture: Vec<u8>) -> Result<(), YfError> {
        match self.inner.lock().unwrap_or_else(|p| p.into_inner()).as_mut() {
            Some(w) => Ok(w.put(z, x, y, &picture)?),
            None => Ok(()),
        }
    }
    pub fn finish(&self) -> Result<(), YfError> {
        match self.inner.lock().unwrap_or_else(|p| p.into_inner()).take() {
            Some(w) => Ok(w.finish()?),
            None => Ok(()),
        }
    }
}
