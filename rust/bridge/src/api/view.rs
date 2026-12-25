//! Heights of the ground: contour lines, how steep it is, the climb of a way, and the peaks that eyes can see. Also small
//! things about shapes on the globe.
use crate::api::search::YfBounds;
use crate::api::sky::{YfAngles, YfPieceAt};
use crate::api::stop::{YfError, YfStop};
use flutter_rust_bridge::frb;
use yfgo_core::heights::{self, Ground, Heights};
use yfgo_core::make::{self, Wish};
use yfgo_core::{geo, sky, view};

/// Which piece of the heights is wanted from the internet.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct YfPieceId {
    pub z: u8,
    pub x: u32,
    pub y: u32,
}

/// Metres along a line, and the height there.
#[derive(Clone, Copy, Debug)]
pub struct YfHeightAt {
    pub along: f64,
    pub height: f64,
}

pub struct YfSteep {
    /// Degrees from flat.
    pub degrees: f64,
    /// Where it falls to, degrees from north over east.
    pub down: f64,
}

pub struct YfClimb {
    pub up: f64,
    pub down: f64,
}

pub struct YfPeak {
    pub id: i64,
    pub name: String,
    pub lon: f64,
    pub lat: f64,
    /// As the map has it, 0 when it is not known.
    pub height: f64,
    /// How known it is, 0 to 1.
    pub known: f64,
}

pub struct YfPeakSeen {
    pub peak: YfPeak,
    pub angles: YfAngles,
    pub metres: f64,
}

/// Heights from the saved regions, and pieces that the app loaded. Keep one for the whole app.
#[frb(opaque)]
pub struct YfHeights {
    inner: Heights,
}

impl YfHeights {
    /// `files`: PMTiles with height pictures, none is fine. `zoom`: the deepest that is worth its bytes, 12 for most.
    pub fn open(files: Vec<String>, zoom: u8) -> Result<YfHeights, YfError> {
        let l: Vec<std::path::PathBuf> = files.into_iter().map(Into::into).collect();
        Ok(Self {
            inner: Heights::open(&l, zoom)?,
        })
    }

    #[frb(sync)]
    pub fn zoom(&self) -> u8 {
        self.inner.zoom()
    }

    /// A height picture that the app loaded, PNG or WebP with the height in its colours.
    pub fn give(&self, z: u8, x: u32, y: u32, picture: Vec<u8>) -> Result<(), YfError> {
        Ok(self.inner.give(z, x, y, &picture)?)
    }

    /// Which pieces to load and give before the heights along a line are known.
    pub fn missing(&self, line: Vec<(f64, f64)>) -> Vec<YfPieceId> {
        let l = self.inner.missing(&line);
        l.into_iter().map(|(z, x, y)| YfPieceId { z, x, y }).collect()
    }

    pub fn at(&self, lon: f64, lat: f64) -> Option<f64> {
        self.inner.at((lon, lat)).map(|h| h as f64)
    }

    pub fn steep(&self, lon: f64, lat: f64) -> Option<YfSteep> {
        heights::slope(&self.inner, (lon, lat)).map(|(d, to)| YfSteep {
            degrees: d as f64,
            down: to as f64,
        })
    }

    /// At most `most` heights along a line, for the drawing of a climb.
    pub fn profile(&self, line: Vec<(f64, f64)>, most: u32) -> Vec<YfHeightAt> {
        let l = heights::profile(&self.inner, &line, most as usize);
        l.into_iter()
            .map(|(along, h)| YfHeightAt {
                along,
                height: h as f64,
            })
            .collect()
    }

    /// Contour lines of one piece of the map as a vector piece with the layer `contours`: `ele`, and `main` for each fifth.
    pub fn contours(&self, z: u8, x: u32, y: u32, step: f64) -> Option<Vec<u8>> {
        self.inner.contours(z, x, y, step)
    }

    /// A PNG that colours ground steeper than 20 degrees.
    pub fn slopes(&self, z: u8, x: u32, y: u32) -> Option<Vec<u8>> {
        self.inner.slopes(z, x, y)
    }

    /// What of the land the eyes can see from here. Null when no height is known here or it was stopped.
    pub fn skyline(&self, lon: f64, lat: f64, eye: f64, far: f64, stop: &YfStop) -> Option<YfSkyline> {
        view::skyline(&self.inner, (lon, lat), eye, far, &stop.inner).map(|inner| YfSkyline { inner })
    }

    /// The peaks that can be seen, the ones to name first. `apart`: degrees between two names.
    pub fn peaks(&self, skyline: &YfSkyline, peaks: Vec<YfPeak>, far: f64, apart: f64) -> Vec<YfPeakSeen> {
        let l: Vec<view::Peak> = peaks
            .into_iter()
            .map(|p| view::Peak {
                id: p.id as u64,
                name: p.name,
                at: (p.lon, p.lat),
                height: p.height,
                known: p.known as f32,
            })
            .collect();
        view::seen(&self.inner, &skyline.inner, &l, far, apart)
            .into_iter()
            .map(|s| YfPeakSeen {
                angles: YfAngles {
                    azimuth: s.azimuth,
                    height: s.up,
                },
                metres: s.metres,
                peak: YfPeak {
                    id: s.peak.id as i64,
                    name: s.peak.name,
                    lon: s.peak.at.0,
                    lat: s.peak.at.1,
                    height: s.peak.height,
                    known: s.peak.known as f64,
                },
            })
            .collect()
    }

    /// A piece of a city for a 3D printer. `pieces` are vector pieces of the map, each unpacked.
    pub fn city(&self, bounds: YfBounds, pieces: Vec<YfPieceAt>, wish: YfModelWish) -> Result<YfModel, YfError> {
        model(bounds, &buildings(&pieces), &self.inner, wish)
    }
}

#[derive(Clone, Copy)]
pub struct YfModelWish {
    /// The longer side in millimetres, 150 is good.
    pub side: f64,
    /// The plate under the lowest ground in millimetres, 2 is good.
    pub plate: f64,
    /// 1 for real heights.
    pub higher: f64,
}

fn buildings(pieces: &[YfPieceAt]) -> Vec<sky::Building> {
    pieces
        .iter()
        .flat_map(|p| sky::shade::of_piece(&p.bytes, p.z, p.x, p.y).unwrap_or_default())
        .collect()
}

fn model(b: YfBounds, l: &[sky::Building], g: &dyn Ground, w: YfModelWish) -> Result<YfModel, YfError> {
    let wish = Wish {
        side: w.side,
        plate: w.plate,
        higher: w.higher,
    };
    Ok(YfModel {
        inner: make::city(b.into(), l, g, wish)?,
    })
}

struct Flat;

impl Ground for Flat {
    fn at(&self, _: (f64, f64)) -> Option<f32> {
        None
    }
}

/// A closed model, ready to be printed.
#[frb(opaque)]
pub struct YfModel {
    inner: make::Solid,
}

impl YfModel {
    /// From the buildings in pieces of the map, on flat ground.
    pub fn flat(bounds: YfBounds, pieces: Vec<YfPieceAt>, wish: YfModelWish) -> Result<YfModel, YfError> {
        model(bounds, &buildings(&pieces), &Flat, wish)
    }

    #[frb(sync)]
    pub fn sides(&self) -> i64 {
        self.inner.sides.len() as i64
    }

    pub fn stl(&self) -> Vec<u8> {
        make::stl(&self.inner)
    }

    pub fn three_mf(&self, name: String) -> Result<Vec<u8>, YfError> {
        Ok(make::three_mf(&self.inner, &name)?)
    }
}

/// How high the land stands around a place, for each third of a degree.
#[frb(opaque)]
pub struct YfSkyline {
    inner: view::Skyline,
}

impl YfSkyline {
    /// Degrees above the horizon and metres to that edge, from north over east, all the same step apart.
    #[frb(sync)]
    pub fn edge(&self) -> Vec<(f32, f32)> {
        self.inner.edge.clone()
    }

    /// How high the eyes are above the sea.
    #[frb(sync)]
    pub fn eye(&self) -> f64 {
        self.inner.eye
    }

    /// How high the land covers the sky in one direction, in degrees.
    #[frb(sync)]
    pub fn covered(&self, azimuth: f64) -> f64 {
        view::covered(&self.inner, azimuth)
    }
}

/// Climb and descent of a profile, without the small noise of the heights.
#[frb(sync)]
pub fn yf_climb(profile: Vec<YfHeightAt>) -> YfClimb {
    let l: Vec<(f64, f32)> = profile.iter().map(|p| (p.along, p.height as f32)).collect();
    let (up, down) = heights::climb(&l);
    YfClimb { up, down }
}

/// Metres to the horizon of the sea for eyes at this height.
#[frb(sync)]
pub fn yf_horizon(eye: f64) -> f64 {
    view::horizon(eye)
}

/// The point on the other side of the earth.
#[frb(sync)]
pub fn yf_antipode(lon: f64, lat: f64) -> (f64, f64) {
    geo::antipode((lon, lat))
}

/// Square metres inside a line.
#[frb(sync)]
pub fn yf_area(ring: Vec<(f64, f64)>) -> f64 {
    geo::area(&ring)
}

/// The middle of a country or another shape, to hold it by.
#[frb(sync)]
pub fn yf_middle(rings: Vec<Vec<(f64, f64)>>) -> Option<(f64, f64)> {
    geo::middle_of(&rings)
}

/// The same land at its true size somewhere else. `turn` in degrees.
#[frb(sync)]
pub fn yf_moved(rings: Vec<Vec<(f64, f64)>>, lon: f64, lat: f64, turn: f64) -> Vec<Vec<(f64, f64)>> {
    geo::moved(&rings, (lon, lat), turn)
}

/// A line with fewer points, nowhere more than `off` metres beside the old one.
pub fn yf_simplify(line: Vec<(f64, f64)>, off: f64) -> Vec<(f64, f64)> {
    geo::simplify(&line, off)
}

/// All shapes of one part of the map: green, water, rivers, buildings, paths, rails, small, middle and big roads, in this order.
pub struct YfDrawnGroup {
    /// `x, y` for each point: 1 is the width of the picture, y goes down.
    pub points: Vec<f32>,
    /// Where each line or ring ends, counted in points.
    pub ends: Vec<u32>,
}

/// The map as plain shapes, to draw in any colour and any size.
pub struct YfDrawing {
    /// Height of the picture for a width of 1.
    pub high: f64,
    pub groups: Vec<YfDrawnGroup>,
    /// The most important first.
    pub names: Vec<YfDrawnName>,
}

/// A name and where it goes, 1 for the width of the picture.
pub struct YfDrawnName {
    pub text: String,
    pub x: f64,
    pub y: f64,
    /// Radians: it reads along its street.
    pub turn: f64,
    /// The straight room it has. 0 for a place, which has all of it.
    pub room: f64,
    /// 0 is a city, then 1 towns, 2 quarters, 3 big, 4 middle and 5 small streets.
    pub rank: u8,
}

/// `pieces` are vector pieces of the map, each unpacked. `off`: how far a line may be from the real one, 1 for the width.
/// `languages`: which names are wanted, the first that there is.
pub fn yf_drawing(
    pieces: Vec<YfPieceAt>,
    bounds: YfBounds,
    off: f64,
    languages: Vec<String>,
) -> Result<YfDrawing, YfError> {
    let l: Vec<yfgo_core::drawn::Piece> = pieces.iter().map(|p| (p.z, p.x, p.y, p.bytes.as_slice())).collect();
    let d = yfgo_core::drawn::drawing(&l, &bounds.into(), off, &languages)?;
    Ok(YfDrawing {
        high: d.high,
        names: d
            .names
            .into_iter()
            .map(|n| YfDrawnName {
                text: n.text,
                x: n.x.into(),
                y: n.y.into(),
                turn: n.turn.into(),
                room: n.room.into(),
                rank: n.rank,
            })
            .collect(),
        groups: d
            .groups
            .into_iter()
            .map(|g| YfDrawnGroup {
                points: g.points,
                ends: g.ends,
            })
            .collect(),
    })
}
