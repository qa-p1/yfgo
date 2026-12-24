//! The private diary: where somebody stayed and how they moved, and the fog that lifts from known streets. It all stays on
//! the device.
use crate::api::area::YfShape;
use crate::api::search::YfBounds;
use crate::api::stop::YfError;
use flutter_rust_bridge::frb;
use yfgo_core::visits::{self, Fog, Part};
use yfgo_core::{By, Fix};

/// One place that the phone knew.
#[derive(Clone, Copy, Debug)]
pub struct YfSeenAt {
    pub lon: f64,
    pub lat: f64,
    /// Unix seconds, with parts of a second.
    pub when: f64,
    /// Metres. How far off it may be.
    pub off: f64,
    /// Metres a second, less than 0 when not known.
    pub speed: f64,
}

pub enum YfMovedBy {
    Walk,
    Bike,
    Motorbike,
    Car,
    Transit,
}

pub struct YfVisit {
    pub lon: f64,
    pub lat: f64,
    pub from: i64,
    pub to: i64,
}

pub struct YfMove {
    pub from: i64,
    pub to: i64,
    pub line: Vec<(f64, f64)>,
    pub metres: f64,
    pub by: YfMovedBy,
    /// 0 to 1. Ask the user when it is below 0.6.
    pub sure: f64,
}

/// One part of a day: either a visit or a move.
pub struct YfDayPart {
    pub visit: Option<YfVisit>,
    pub trip: Option<YfMove>,
}

/// Visits and moves of some fixes, in order. Any length works, a day at a time is best.
pub fn yf_day(fixes: Vec<YfSeenAt>) -> Vec<YfDayPart> {
    let l: Vec<Fix> = fixes
        .iter()
        .map(|f| Fix {
            at: (f.lon, f.lat),
            when: f.when,
            off: f.off as f32,
            speed: f.speed as f32,
            heading: -1.0,
        })
        .collect();
    visits::day(&l)
        .into_iter()
        .map(|p| match p {
            Part::Visit(v) => YfDayPart {
                visit: Some(YfVisit {
                    lon: v.at.0,
                    lat: v.at.1,
                    from: v.from,
                    to: v.to,
                }),
                trip: None,
            },
            Part::Move(m) => YfDayPart {
                visit: None,
                trip: Some(YfMove {
                    from: m.from,
                    to: m.to,
                    metres: m.metres,
                    by: match m.by {
                        By::Car => YfMovedBy::Car,
                        By::Motorbike => YfMovedBy::Motorbike,
                        By::Transit => YfMovedBy::Transit,
                        By::Walk | By::Wheels => YfMovedBy::Walk,
                        _ => YfMovedBy::Bike,
                    },
                    sure: m.sure as f64,
                    line: m.line,
                }),
            },
        })
        .collect()
}

pub struct YfKnown {
    pub known: f64,
    pub all: f64,
}

/// Where somebody was, as small squares.
#[frb(opaque)]
#[derive(Default)]
pub struct YfFog {
    inner: Fog,
}

impl YfFog {
    #[frb(sync)]
    pub fn new() -> YfFog {
        Self::default()
    }

    pub fn read(bytes: Vec<u8>) -> Result<YfFog, YfError> {
        Ok(Self {
            inner: Fog::read(&bytes)?,
        })
    }

    pub fn write(&self) -> Vec<u8> {
        self.inner.write()
    }

    /// Lifts the fog along a line, `wide` metres to each side.
    pub fn clear(&mut self, line: Vec<(f64, f64)>, wide: f64) {
        self.inner.clear(&line, wide);
    }

    /// Adds what another device knows.
    pub fn join(&mut self, other: &YfFog) {
        self.inner.join(&other.inner);
    }

    #[frb(sync)]
    pub fn has(&self, lon: f64, lat: f64) -> bool {
        self.inner.has((lon, lat))
    }

    pub fn km2(&self) -> f64 {
        self.inner.km2()
    }

    /// The clear parts in the picture, as rings for the map. The app draws the fog with these as holes.
    pub fn rings(&self, bounds: YfBounds, zoom: u8) -> Vec<Vec<(f64, f64)>> {
        self.inner.rings(&bounds.into(), zoom)
    }

    /// The clear parts as a shape, such as for "cafes in streets that I do not know".
    pub fn shape(&self, bounds: YfBounds) -> YfShape {
        YfShape {
            inner: self.inner.shape(&bounds.into()),
        }
    }

    /// How many metres of these streets are known, and of all.
    pub fn streets(&self, streets: Vec<Vec<(f64, f64)>>) -> YfKnown {
        let (known, all) = visits::known_streets(&self.inner, streets.iter().map(Vec::as_slice));
        YfKnown { known, all }
    }
}
