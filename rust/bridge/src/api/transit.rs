//! Metro, bus and train from saved timetables.
use crate::api::route::{flat, hold, points, YfBy, YfRoads};
use crate::api::stop::{YfError, YfStop};
use flutter_rust_bridge::frb;
use std::path::{Path, PathBuf};
use yfgo_core::route::{Trip, Wish};
use yfgo_core::transit::{self, Times};
use yfgo_core::By;

/// What somebody rides in.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfClass {
    Tram,
    Metro,
    Train,
    Bus,
    Ferry,
    Cable,
    Other,
}

impl From<transit::Class> for YfClass {
    fn from(v: transit::Class) -> Self {
        match v {
            transit::Class::Tram => Self::Tram,
            transit::Class::Metro => Self::Metro,
            transit::Class::Train => Self::Train,
            transit::Class::Bus => Self::Bus,
            transit::Class::Ferry => Self::Ferry,
            transit::Class::Cable => Self::Cable,
            transit::Class::Other => Self::Other,
        }
    }
}

impl From<YfClass> for transit::Class {
    fn from(v: YfClass) -> Self {
        match v {
            YfClass::Tram => Self::Tram,
            YfClass::Metro => Self::Metro,
            YfClass::Train => Self::Train,
            YfClass::Bus => Self::Bus,
            YfClass::Ferry => Self::Ferry,
            YfClass::Cable => Self::Cable,
            YfClass::Other => Self::Other,
        }
    }
}

/// What matters most to somebody who rides.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfCare {
    Time,
    Changes,
    Walking,
    Price,
}

impl From<transit::Care> for YfCare {
    fn from(v: transit::Care) -> Self {
        match v {
            transit::Care::Time => Self::Time,
            transit::Care::Changes => Self::Changes,
            transit::Care::Walking => Self::Walking,
            transit::Care::Price => Self::Price,
        }
    }
}

impl From<YfCare> for transit::Care {
    fn from(v: YfCare) -> Self {
        match v {
            YfCare::Time => Self::Time,
            YfCare::Changes => Self::Changes,
            YfCare::Walking => Self::Walking,
            YfCare::Price => Self::Price,
        }
    }
}

/// A question for metro, bus and train.
#[derive(Clone, Debug, PartialEq)]
pub struct YfRideAsk {
    pub from: (f64, f64),
    pub to: (f64, f64),
    /// Unix seconds of the start, or of the arrival when `arrive_by` is set.
    pub when: i64,
    pub arrive_by: bool,
    pub care: YfCare,
    /// Cycle to the first stop, or from the last one.
    pub first_by_bike: bool,
    pub last_by_bike: bool,
    /// Kinds that are not taken.
    pub without: Vec<YfClass>,
    pub wheels: bool,
}

impl From<&YfRideAsk> for Trip {
    fn from(a: &YfRideAsk) -> Self {
        let mut t = Trip::new(&[a.from, a.to], By::Transit, Wish::Fast);
        t.when = a.when;
        t.extra.ride = transit::RideWish {
            arrive_by: a.arrive_by,
            care: a.care.into(),
            first_by_bike: a.first_by_bike,
            last_by_bike: a.last_by_bike,
            without: a.without.iter().map(|&c| c.into()).collect(),
            wheels: a.wheels,
        };
        t
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfRideVehicle {
    /// What stands on it: `2A`, `Yellow Line`.
    pub line: String,
    pub long: String,
    /// Red, green and blue in one number.
    pub colour: Option<u32>,
    pub class: YfClass,
    pub agency: String,
}

impl From<&transit::Vehicle> for YfRideVehicle {
    fn from(v: &transit::Vehicle) -> Self {
        Self {
            line: v.line.clone(),
            long: v.long.clone(),
            colour: v.colour,
            class: v.class.into(),
            agency: v.agency.clone(),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfRideStop {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub lon: f64,
    pub lat: f64,
    pub come: i64,
    pub go: i64,
}

/// One part of a ride: a walk, a bicycle, or a vehicle.
#[derive(Clone, Debug, PartialEq)]
pub struct YfRidePart {
    /// `Transit` for a vehicle.
    pub by: YfBy,
    pub leave: i64,
    pub arrive: i64,
    pub metres: f64,
    pub line: Vec<f64>,
    pub vehicle: Option<YfRideVehicle>,
    /// What stands on its front.
    pub sign: String,
    pub stops: Vec<YfRideStop>,
    /// It has no real minutes and comes about every so many. 0 for a real timetable.
    pub about: u32,
    /// No later one goes there today.
    pub last: bool,
    /// The nearest entrance of the station, for the walk to and from it. Empty when not known.
    pub door: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfRide {
    pub parts: Vec<YfRidePart>,
    pub leave: i64,
    pub arrive: i64,
    pub changes: u32,
    pub walk_metres: f64,
    /// Only where the fare is public.
    pub price: Option<f64>,
    pub currency: String,
}

impl From<&transit::Ride> for YfRide {
    fn from(r: &transit::Ride) -> Self {
        let stop = |s: &transit::RideStop| YfRideStop {
            id: s.id.clone(),
            name: s.name.clone(),
            platform: s.platform.clone(),
            lon: s.at.0,
            lat: s.at.1,
            come: s.come,
            go: s.go,
        };
        let part = |p: &transit::Part| YfRidePart {
            by: p.by.into(),
            leave: p.leave,
            arrive: p.arrive,
            metres: p.metres,
            line: flat(&p.line),
            vehicle: p.vehicle.as_ref().map(Into::into),
            sign: p.sign.clone(),
            stops: p.stops.iter().map(stop).collect(),
            about: p.about as u32,
            last: p.last,
            door: p.door.clone(),
        };
        Self {
            parts: r.parts.iter().map(part).collect(),
            leave: r.leave,
            arrive: r.arrive,
            changes: r.changes,
            walk_metres: r.walk_metres,
            price: r.price,
            currency: r.currency.clone(),
        }
    }
}

/// Something that leaves a stop.
#[derive(Clone, Debug, PartialEq)]
pub struct YfLeave {
    pub vehicle: YfRideVehicle,
    pub sign: String,
    pub when: i64,
    pub stop: String,
    pub platform: String,
    pub about: u32,
    pub first: bool,
    pub last: bool,
}

/// The first and the last one of a day in one direction.
#[derive(Clone, Debug, PartialEq)]
pub struct YfRuns {
    pub vehicle: YfRideVehicle,
    pub sign: String,
    pub first: i64,
    pub last: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfStation {
    pub id: String,
    pub name: String,
    pub lon: f64,
    pub lat: f64,
    pub metres: f64,
    pub vehicles: Vec<YfRideVehicle>,
}

/// The timetables of all saved regions.
#[frb(opaque)]
pub struct YfTimes {
    inner: Times,
}

impl YfTimes {
    /// Opens `times.yft` files.
    pub fn open(files: Vec<String>) -> Result<YfTimes, YfError> {
        let files: Vec<PathBuf> = files.into_iter().map(PathBuf::from).collect();
        Ok(Self {
            inner: Times::open(&files)?,
        })
    }

    /// The first moment that the timetables know, and the one at which the first of them ends.
    #[frb(sync)]
    pub fn valid(&self) -> Option<(i64, i64)> {
        self.inner.valid()
    }

    /// Several best answers, the best one first. The walks are guessed from the straight line: only for a region without
    /// saved streets.
    pub fn plan(&self, ask: YfRideAsk) -> Vec<YfRide> {
        self.inner.plan(&(&ask).into()).iter().map(Into::into).collect()
    }

    /// The same with real ways to and from the stops.
    pub fn plan_on(&self, ask: YfRideAsk, roads: &YfRoads, stop: &YfStop) -> Result<Vec<YfRide>, YfError> {
        let l = self
            .inner
            .plan_on(&(&ask).into(), &mut hold(&roads.inner), &stop.inner)?;
        Ok(l.iter().map(Into::into).collect())
    }

    /// What leaves a stop or a station after a moment.
    pub fn board(&self, stop: String, when: i64) -> Vec<YfLeave> {
        let one = |l: transit::Leave| YfLeave {
            vehicle: (&l.vehicle).into(),
            sign: l.sign,
            when: l.when,
            stop: l.stop,
            platform: l.platform,
            about: l.about as u32,
            first: l.first,
            last: l.last,
        };
        self.inner.board(&stop, when).into_iter().map(one).collect()
    }

    /// The first and the last one of the day for each line and direction.
    pub fn first_last(&self, stop: String, when: i64) -> Vec<YfRuns> {
        let one = |r: transit::Runs| YfRuns {
            vehicle: (&r.vehicle).into(),
            sign: r.sign,
            first: r.first,
            last: r.last,
        };
        self.inner.first_last(&stop, when).into_iter().map(one).collect()
    }

    /// The lines of some kinds with their stations, for the map of the metro.
    pub fn network(&self, classes: Vec<YfClass>) -> Vec<YfNetLine> {
        let classes: Vec<transit::Class> = classes.into_iter().map(Into::into).collect();
        let stop = |s: transit::NetStop| YfNetStop {
            id: s.id,
            name: s.name,
            lon: s.at.0,
            lat: s.at.1,
        };
        let one = |l: transit::NetLine| YfNetLine {
            vehicle: (&l.vehicle).into(),
            line: flat(&l.line),
            stops: l.stops.into_iter().map(stop).collect(),
        };
        self.inner.network(&classes).into_iter().map(one).collect()
    }

    /// Stations and stops around a place, the nearest first.
    pub fn around(&self, at: (f64, f64), metres: f64) -> Vec<YfStation> {
        let one = |s: transit::Station| YfStation {
            id: s.id,
            name: s.name,
            lon: s.at.0,
            lat: s.at.1,
            metres: s.metres,
            vehicles: s.vehicles.iter().map(Into::into).collect(),
        };
        self.inner.around(at, metres).into_iter().map(one).collect()
    }
}

/// A line of the network with its stations in order. A branch is a line of its own.
#[derive(Clone, Debug, PartialEq)]
pub struct YfNetLine {
    pub vehicle: YfRideVehicle,
    pub line: Vec<f64>,
    pub stops: Vec<YfNetStop>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfNetStop {
    pub id: String,
    pub name: String,
    pub lon: f64,
    pub lat: f64,
}

/// Makes the `times.yft` of a region from published timetables (GTFS files on this device). With `shapes`, closed lines of
/// longitude and latitude, only lines that stop inside are kept. Tells which files could not be read, by their number.
pub fn make_times(files: Vec<String>, shapes: Vec<Vec<f64>>, to: String) -> Result<Vec<u32>, YfError> {
    let mut bytes = vec![];
    for f in &files {
        bytes.push(std::fs::read(f).map_err(yfgo_core::Error::from)?);
    }
    let list: Vec<&[u8]> = bytes.iter().map(Vec::as_slice).collect();
    let shapes: Vec<_> = shapes.iter().map(|l| points(l)).collect();
    let bad = transit::make_times(&list, &shapes, Path::new(&to))?;
    Ok(bad.into_iter().map(|b| b.0 as u32).collect())
}
