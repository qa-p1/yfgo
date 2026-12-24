//! Areas for offline maps: their size while a finger draws, and the loading of their pieces.
//!
//! The app does the network. For every question the planet file has to be asked (`YfPlanet` in `tiles.rs`): when a step says
//! `need`, load those ranges, give them to the planet, and ask again.
use crate::api::search::YfBounds;
use crate::api::stop::{ranges, YfError, YfRange, YfStop};
use crate::api::tiles::{YfPieceName, YfPlanet};
use flutter_rust_bridge::frb;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;
use yfgo_core::area::{self, sums::Sums, Go, Pieces, Shape, Step};
use yfgo_core::tiles::File;

pub struct YfStopAt {
    pub lon: f64,
    pub lat: f64,
    pub metres: f64,
}

/// A shape to save, or to search in. Make it with the functions beside it.
#[frb(opaque)]
#[derive(Clone, Debug)]
pub struct YfShape {
    pub(crate) inner: Shape,
}

pub(crate) fn read_shape(json: &str) -> Result<Shape, YfError> {
    Ok(serde_json::from_str(json).map_err(|e| yfgo_core::Error::Broken(e.to_string()))?)
}

impl YfShape {
    /// Drawn with a finger. It is closed by itself, and may cross itself.
    #[frb(sync)]
    pub fn line(points: Vec<(f64, f64)>) -> YfShape {
        Self {
            inner: Shape::Line { points },
        }
    }
    #[frb(sync)]
    pub fn square(bounds: YfBounds) -> YfShape {
        Self {
            inner: Shape::square(bounds.west, bounds.south, bounds.east, bounds.north),
        }
    }
    #[frb(sync)]
    pub fn circle(lon: f64, lat: f64, metres: f64) -> YfShape {
        Self {
            inner: Shape::Circle { at: (lon, lat), metres },
        }
    }
    /// Borders of a country or state: outer lines and holes, in any order.
    #[frb(sync)]
    pub fn borders(rings: Vec<Vec<(f64, f64)>>) -> YfShape {
        Self {
            inner: Shape::Borders { rings },
        }
    }
    /// So many metres to both sides of a way, more at each stop.
    #[frb(sync)]
    pub fn band(line: Vec<(f64, f64)>, metres: f64, stops: Vec<YfStopAt>) -> YfShape {
        let stops = stops.into_iter().map(|s| ((s.lon, s.lat), s.metres)).collect();
        Self {
            inner: Shape::Band { line, metres, stops },
        }
    }
    /// Along a trip: the band with less detail, and everything around the stops.
    #[frb(sync)]
    pub fn trip(line: Vec<(f64, f64)>, metres: f64, stops: Vec<YfStopAt>) -> YfShape {
        let mut shapes: Vec<Shape> = stops
            .iter()
            .map(|s| Shape::Circle {
                at: (s.lon, s.lat),
                metres: s.metres,
            })
            .collect();
        shapes.push(Shape::Shallow {
            shape: Box::new(Shape::Band {
                line,
                metres,
                stops: vec![],
            }),
            deepest: 14,
        });
        Self {
            inner: Shape::List { shapes },
        }
    }
    /// All of them together, each as `to_json` gives it.
    #[frb(sync)]
    pub fn all(shapes: Vec<String>) -> Result<YfShape, YfError> {
        let shapes = shapes.iter().map(|s| read_shape(s)).collect::<Result<_, _>>()?;
        Ok(Self {
            inner: Shape::List { shapes },
        })
    }
    /// To keep it in `region.json`, and for `YfFilter::shape`.
    #[frb(sync)]
    pub fn to_json(&self) -> String {
        serde_json::to_string(&self.inner).unwrap_or_default()
    }
    #[frb(sync)]
    pub fn from_json(text: String) -> Result<YfShape, YfError> {
        Ok(Self {
            inner: read_shape(&text)?,
        })
    }
    #[frb(sync)]
    pub fn has(&self, lon: f64, lat: f64) -> bool {
        self.inner.has((lon, lat))
    }
    /// Null when it is empty.
    #[frb(sync)]
    pub fn bounds(&self) -> Option<YfBounds> {
        self.inner.bounds().map(Into::into)
    }
    pub fn km2(&self) -> f64 {
        self.inner.km2()
    }
    /// How many pieces of these zooms it has.
    #[frb(sync)]
    pub fn count(&self, lowest: u8, deepest: u8) -> i64 {
        self.inner
            .cover((lowest, deepest))
            .iter()
            .map(|r| (r.end - r.start) as i64)
            .sum()
    }
    /// Its pieces in the order of a map file, `most` at most.
    pub fn pieces(&self, lowest: u8, deepest: u8, most: u32) -> Vec<YfPieceName> {
        let all = self.inner.cover((lowest, deepest)).into_iter().flatten();
        all.take(most as usize)
            .map(|n| {
                let (z, x, y) = area::format::piece_of(n);
                YfPieceName { z, x, y }
            })
            .collect()
    }
    /// Closed lines around it, to draw it and for the route files.
    #[frb(sync)]
    pub fn rings(&self) -> Vec<Vec<(f64, f64)>> {
        self.inner.rings()
    }
}

pub struct YfSizeStep {
    pub need: Vec<YfRange>,
    pub done: bool,
    pub bytes: i64,
}

/// What the map of a shape weighs. Some milliseconds once the directories around are known.
pub fn yf_map_size(planet: &YfPlanet, shape: &YfShape, deepest: u8) -> Result<YfSizeStep, YfError> {
    Ok(match planet.lock().size(&shape.inner, deepest)? {
        Step::Need(l) => YfSizeStep {
            need: ranges(l),
            done: false,
            bytes: 0,
        },
        Step::Done(bytes) => YfSizeStep {
            need: vec![],
            done: true,
            bytes: bytes as i64,
        },
    })
}

/// The pieces of a region, exactly.
#[frb(opaque)]
pub struct YfPieces {
    inner: Pieces,
}

pub struct YfPiecesStep {
    pub need: Vec<YfRange>,
    /// Set when nothing is needed any more.
    pub pieces: Option<YfPieces>,
}

pub fn yf_pieces(planet: &YfPlanet, shape: &YfShape, deepest: u8) -> Result<YfPiecesStep, YfError> {
    Ok(match planet.lock().pieces(&shape.inner, deepest)? {
        Step::Need(l) => YfPiecesStep {
            need: ranges(l),
            pieces: None,
        },
        Step::Done(inner) => YfPiecesStep {
            need: vec![],
            pieces: Some(YfPieces { inner }),
        },
    })
}

impl YfPieces {
    #[frb(sync)]
    pub fn bytes(&self) -> i64 {
        self.inner.bytes as i64
    }
    /// For an update, after `mark_same`: what is still to be loaded.
    pub fn to_load(&self) -> i64 {
        self.inner.to_load() as i64
    }
    #[frb(sync)]
    pub fn count(&self) -> i64 {
        self.inner.entries.len() as i64
    }
    /// Where the words of the maker are, for `YfJob::begin`.
    #[frb(sync)]
    pub fn about_at(&self) -> YfRange {
        let (a, n) = self.inner.head.about;
        YfRange {
            from: a as i64,
            to: (a + n) as i64,
        }
    }
    /// Leaves out what other saved regions have already.
    pub fn leave_out(&mut self, maps: Vec<String>) -> Result<(), YfError> {
        let l: Vec<File> = maps.iter().filter_map(|m| File::open(&PathBuf::from(m)).ok()).collect();
        area::write::leave_out(&mut self.inner, &l);
        Ok(())
    }
    /// Marks what the region of last month has already.
    pub fn mark_same(&mut self, old_map: String, sums: &YfSums) -> Result<(), YfError> {
        area::write::mark_same(&mut self.inner, &File::open(&PathBuf::from(old_map))?, &sums.known());
        Ok(())
    }
}

/// A list, and the sums that were asked for.
type KnownSums = (Sums, HashMap<u64, u32>);

/// Checksums of the planet's pieces, one list for each part of it (`map.sums.000`), so that an update loads only what
/// changed and damage is found.
#[frb(opaque)]
pub struct YfSums {
    parts: Mutex<HashMap<u32, KnownSums>>,
}

impl YfSums {
    #[frb(sync)]
    pub fn new() -> YfSums {
        Self {
            parts: Mutex::new(HashMap::new()),
        }
    }
    fn known(&self) -> HashMap<u64, u32> {
        let l = self.parts.lock().unwrap_or_else(|p| p.into_inner());
        l.values().flat_map(|p| p.1.iter().map(|(a, b)| (*a, *b))).collect()
    }
    /// The ranges of list `part` that are needed for these pieces. Empty when all is known. The list `part` is about the
    /// bytes from `from` to `to` of the planet file.
    pub fn need(&self, part: u32, from: i64, to: i64, pieces: &YfPieces) -> Result<Vec<YfRange>, YfError> {
        let data = pieces.inner.head.data.0;
        let want: Vec<u64> = pieces
            .inner
            .entries
            .iter()
            .map(|e| data + e.offset)
            .filter(|a| (from as u64..to as u64).contains(a))
            .collect();
        if want.is_empty() {
            return Ok(vec![]);
        }
        let mut l = self.parts.lock().unwrap_or_else(|p| p.into_inner());
        let p = l.entry(part).or_default();
        Ok(match p.0.of(&want)? {
            Step::Need(r) => ranges(r),
            Step::Done(m) => {
                p.1.extend(m);
                vec![]
            }
        })
    }
    pub fn give(&self, part: u32, from: i64, bytes: Vec<u8>) -> Result<(), YfError> {
        use yfgo_core::area::kept::Asks;
        let mut l = self.parts.lock().unwrap_or_else(|p| p.into_inner());
        Ok(l.entry(part).or_default().0.give(from as u64, &bytes)?)
    }
}

impl Default for YfSums {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Clone, Copy, Debug)]
pub struct YfProgress {
    pub done: i64,
    pub all: i64,
}

impl From<area::Progress> for YfProgress {
    fn from(p: area::Progress) -> Self {
        Self {
            done: p.done as i64,
            all: p.all as i64,
        }
    }
}

/// The loading of one region's map. Stop at any moment, also by killing the app, and `go_on` later.
#[frb(opaque)]
pub struct YfJob {
    inner: Mutex<Option<area::Job>>,
}

impl YfJob {
    /// Starts anew. `id` names the exact planet file. `about` are the bytes at `YfPieces::about_at`. `made`: when the data
    /// was made, Unix seconds, 0 to take it from `about`. With `old_map` its equal pieces are copied and not loaded. `sums` may be empty.
    #[allow(clippy::too_many_arguments)]
    pub fn begin(
        to: String,
        id: String,
        planet: &YfPlanet,
        pieces: &YfPieces,
        about: Vec<u8>,
        made: i64,
        shape: &YfShape,
        old_map: Option<String>,
        sums: &YfSums,
        stop: &YfStop,
    ) -> Result<YfJob, YfError> {
        let about = planet.lock().about(&about)?;
        let b = shape.inner.bounds();
        let bounds = b.map_or(pieces.inner.head.bounds, |b| {
            // The head of a map file cannot say "over 180 degrees".
            if b.west <= b.east {
                [b.west, b.south, b.east, b.north]
            } else {
                [-180.0, b.south, 180.0, b.north]
            }
        });
        let old = old_map.map(|o| File::open(&PathBuf::from(o))).transpose()?;
        let made = if made == 0 {
            File::made_of(about.as_bytes())
        } else {
            made
        };
        let plan = area::Plan {
            pieces: &pieces.inner,
            id: &id,
            about: &about,
            made,
            bounds,
            old: old.as_ref(),
            sums: sums.known(),
        };
        let job = area::Job::begin(&PathBuf::from(to), plan, &mut |_| {
            if stop.inner.stopped() {
                Go::Pause
            } else {
                Go::On
            }
        })?;
        Ok(Self {
            inner: Mutex::new(Some(job)),
        })
    }

    /// Goes on with what was begun. Null when there is nothing, or it was from another planet file: then `begin`.
    pub fn go_on(to: String, id: String) -> Result<Option<YfJob>, YfError> {
        let job = area::Job::go_on(&PathBuf::from(to), &id)?;
        Ok(job.map(|j| Self {
            inner: Mutex::new(Some(j)),
        }))
    }

    fn with<T>(&self, f: impl FnOnce(&mut area::Job) -> yfgo_core::Result<T>) -> Result<T, YfError> {
        let mut l = self.inner.lock().unwrap_or_else(|p| p.into_inner());
        let job = l
            .as_mut()
            .ok_or_else(|| yfgo_core::Error::Nothing("this job is finished".into()))?;
        Ok(f(job)?)
    }

    /// The ranges that are still to be loaded, each at most 4 MB. They may come in any order and side by side.
    pub fn left(&self) -> Result<Vec<YfRange>, YfError> {
        self.with(|j| Ok(ranges(j.left())))
    }

    /// The bytes of one whole range. `broken`: they were damaged on the way, load them again.
    pub fn give(&self, from: i64, bytes: Vec<u8>) -> Result<YfProgress, YfError> {
        self.with(|j| j.give(from as u64, &bytes)).map(Into::into)
    }

    #[frb(sync)]
    pub fn progress(&self) -> Result<YfProgress, YfError> {
        self.with(|j| Ok(j.progress())).map(Into::into)
    }

    /// When nothing is left: the file gets its name.
    pub fn finish(&self) -> Result<(), YfError> {
        let job = self.inner.lock().unwrap_or_else(|p| p.into_inner()).take();
        match job {
            Some(j) => Ok(j.finish()?),
            None => Ok(()),
        }
    }
}

/// Throws away what a job has loaded so far.
pub fn yf_drop_job(to: String) {
    area::write::drop_files(&PathBuf::from(to));
}

/// Writes one map with all pieces of a shape that some files have together, the best file first.
pub fn yf_join_maps(maps: Vec<String>, shape: &YfShape, to: String, stop: &YfStop) -> Result<(), YfError> {
    let l: Vec<PathBuf> = maps.into_iter().map(Into::into).collect();
    Ok(area::write::join_maps(
        &l,
        &shape.inner,
        &PathBuf::from(to),
        &stop.inner,
    )?)
}

/// Reads every piece of a map file once. For a region that came from somebody else.
pub fn yf_check_map(file: String, stop: &YfStop) -> Result<(), YfError> {
    Ok(area::write::whole(&PathBuf::from(file), &stop.inner)?)
}

/// A country or a state with its borders.
pub struct YfLand {
    /// `IN`, or `IN-DL` for a state.
    pub code: String,
    pub name: String,
    pub km2: f64,
}

/// Countries and states of the world, from `assets/borders.zst`.
#[frb(opaque)]
pub struct YfLands {
    inner: area::borders::Lands,
}

impl YfLands {
    pub fn read(bytes: Vec<u8>) -> Result<YfLands, YfError> {
        Ok(Self {
            inner: area::borders::Lands::read(&bytes)?,
        })
    }
    /// By their name in a language. With a country its states, else all countries.
    pub fn list(&self, language: String, country: Option<String>) -> Vec<YfLand> {
        let l = match &country {
            Some(c) => self.inner.states(c, &language),
            None => self.inner.countries(&language),
        };
        l.into_iter()
            .map(|l| YfLand {
                code: l.code.clone(),
                name: l.name_in(&language).into(),
                km2: l.km2(),
            })
            .collect()
    }
    /// Countries and states whose name, or a word of it, begins with these letters: the best first. Small and large letters
    /// and accents do not matter. In the person's language and in English.
    pub fn find(&self, words: String, language: String, most: u32) -> Vec<YfLand> {
        self.inner
            .find(&words, &language, most as usize)
            .into_iter()
            .map(|l| YfLand {
                code: l.code.clone(),
                name: l.name_in(&language).into(),
                km2: l.km2(),
            })
            .collect()
    }
    /// To save it, to draw it and to search in it.
    pub fn shape(&self, code: String) -> Option<YfShape> {
        self.inner.get(&code).map(|l| YfShape { inner: l.shape() })
    }
}
