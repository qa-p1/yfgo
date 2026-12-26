//! The map: saved regions, a store for pieces from the internet, and where a piece is in the far planet file.
use crate::api::stop::{ranges, YfError, YfRange};
use flutter_rust_bridge::frb;
use std::path::PathBuf;
use std::sync::Mutex;
use yfgo_core::area::{Kept, Step};

/// All saved map files as one. Of a piece that two files have, the newest is given.
#[frb(opaque)]
pub struct YfTiles {
    inner: yfgo_core::Tiles,
    files: Vec<PathBuf>,
}

impl YfTiles {
    /// Opens `map.pmtiles` files. Those that cannot be read are in `missing`. Fails only when none can be read.
    pub fn open(files: Vec<String>) -> Result<YfTiles, YfError> {
        let files: Vec<PathBuf> = files.into_iter().map(Into::into).collect();
        Ok(Self {
            inner: yfgo_core::Tiles::open(&files)?,
            files,
        })
    }

    /// The bytes of a piece, not packed. Null where no region has it.
    pub fn get(&self, z: u8, x: u32, y: u32) -> Option<Vec<u8>> {
        self.inner.get(z, x, y)
    }

    #[frb(sync)]
    pub fn missing(&self) -> Vec<String> {
        self.inner
            .missing(&self.files)
            .into_iter()
            .map(|p| p.to_string_lossy().into_owned())
            .collect()
    }

    /// The lowest and highest zoom, null without files.
    #[frb(sync)]
    pub fn zoom(&self) -> Option<(u8, u8)> {
        self.inner.zoom()
    }

    /// When the newest data was made, Unix seconds.
    #[frb(sync)]
    pub fn made(&self) -> Option<i64> {
        self.inner.files().map(|f| f.made).max()
    }
}

pub struct YfKept {
    pub bytes: Vec<u8>,
    /// When it was kept, Unix seconds.
    pub when: i64,
}

/// Pieces that came from the internet, in one file of at most so many bytes.
#[frb(opaque)]
pub struct YfCache {
    inner: yfgo_core::tiles::Cache,
}

impl YfCache {
    pub fn open(file: String, most: i64) -> Result<YfCache, YfError> {
        Ok(Self {
            inner: yfgo_core::tiles::Cache::open(&PathBuf::from(file), most.max(0) as u64)?,
        })
    }
    pub fn get(&self, z: u8, x: u32, y: u32) -> Option<YfKept> {
        self.inner.get(z, x, y).map(|(bytes, when)| YfKept { bytes, when })
    }
    pub fn put(&self, z: u8, x: u32, y: u32, bytes: Vec<u8>, when: i64) -> Result<(), YfError> {
        Ok(self.inner.put(z, x, y, &bytes, when)?)
    }
    pub fn clear(&self) -> Result<(), YfError> {
        Ok(self.inner.clear()?)
    }
    #[frb(sync)]
    pub fn bytes(&self) -> i64 {
        self.inner.bytes() as i64
    }
}

/// An answer about a far file: either `need` says which bytes to load first, or it is `done`.
pub struct YfPieceStep {
    pub need: Vec<YfRange>,
    pub done: bool,
    /// Where the piece is. Null with `done`: the map has nothing there.
    pub at: Option<YfRange>,
}

/// What is known of the far planet file. It has no network: when it needs bytes, it says which, you load them, call `give`
/// and ask again. All parts of the file count as one (`world.json` says where each part begins).
#[frb(opaque)]
pub struct YfPlanet {
    pub(crate) inner: Mutex<Kept>,
}

impl YfPlanet {
    #[frb(sync)]
    pub fn new() -> YfPlanet {
        Self {
            inner: Mutex::new(Kept::new()),
        }
    }

    /// With what `save` gave earlier. `id` names the exact planet file. Starts with nothing if it was another one.
    pub fn load(id: String, saved: Vec<u8>) -> YfPlanet {
        Self {
            inner: Mutex::new(Kept::load(&id, &saved).unwrap_or_default()),
        }
    }

    pub fn save(&self, id: String) -> Vec<u8> {
        self.lock().save(&id)
    }

    pub(crate) fn lock(&self) -> std::sync::MutexGuard<'_, Kept> {
        self.inner.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// The bytes that begin at `from`.
    pub fn give(&self, from: i64, bytes: Vec<u8>) -> Result<(), YfError> {
        Ok(self.lock().give(from as u64, &bytes)?)
    }

    /// Where one piece is, for the map that is seen online.
    pub fn piece(&self, z: u8, x: u32, y: u32) -> Result<YfPieceStep, YfError> {
        Ok(match self.lock().piece(z, x, y)? {
            Step::Need(l) => YfPieceStep {
                need: ranges(l),
                done: false,
                at: None,
            },
            Step::Done(at) => YfPieceStep {
                need: vec![],
                done: true,
                at: at.map(|r| YfRange {
                    from: r.start as i64,
                    to: r.end as i64,
                }),
            },
        })
    }

    /// Unpacks a piece that was loaded.
    pub fn unpack(&self, bytes: Vec<u8>) -> Result<Vec<u8>, YfError> {
        let pack = self.lock().head().map_or(yfgo_core::area::Pack::Gzip, |h| h.tiles);
        Ok(yfgo_core::area::format::unpack(&bytes, pack, 64 << 20)?)
    }
}

impl Default for YfPlanet {
    fn default() -> Self {
        Self::new()
    }
}

/// Which piece of OpenFreeMap has to be loaded for a piece of ours.
pub struct YfPieceName {
    pub z: u8,
    pub x: u32,
    pub y: u32,
}

#[frb(sync)]
pub fn yf_omt_from(z: u8, x: u32, y: u32) -> YfPieceName {
    let (z, x, y) = yfgo_core::omt::from(z, x, y);
    YfPieceName { z, x, y }
}

/// Turns a piece of OpenFreeMap (OpenMapTiles, unpacked or gzip) into the piece `z/x/y` as our style reads it.
pub fn yf_omt(bytes: Vec<u8>, z: u8, x: u32, y: u32) -> Result<Vec<u8>, YfError> {
    let plain = if bytes.starts_with(&[0x1f, 0x8b]) {
        yfgo_core::area::format::unpack(&bytes, yfgo_core::area::Pack::Gzip, 64 << 20)?
    } else {
        bytes
    };
    Ok(yfgo_core::omt::convert(&plain, z, x, y)?)
}

/// Adds `name:yf` to what has a name in letters that a reader of `language` cannot read: the name, letter by letter. It is
/// the piece `z/x/y`.
pub fn yf_latin(piece: Vec<u8>, language: String, z: u8, x: u32, y: u32) -> Result<Vec<u8>, YfError> {
    Ok(yfgo_core::mvt::with_latin(&piece, &language, (z, x, y))?)
}
