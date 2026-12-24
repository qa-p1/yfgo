//! Ways over the streets, rounds, reach, charging, and the streets of a region in one file.
//!
//! Lines go over as numbers one after the other: longitude, latitude, longitude, latitude. Everything here that is not marked
//! `sync` runs beside the thread that draws.
use crate::api::stop::{ranges, YfError, YfRange, YfStop};
use flutter_rust_bridge::frb;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use yfgo_core::route::{self, charge, walk, Found, Roads};
use yfgo_core::{matching, By, Error, Fix, Point};

pub(crate) fn hold<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    // A call that ended badly leaves nothing half done that the next one could trip over: all state is asked again.
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub(crate) fn flat(l: &[Point]) -> Vec<f64> {
    l.iter().flat_map(|p| [p.0, p.1]).collect()
}

pub(crate) fn points(l: &[f64]) -> Vec<Point> {
    l.as_chunks::<2>().0.iter().map(|c| (c[0], c[1])).collect()
}

/// How somebody moves.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfBy {
    Car,
    Motorbike,
    /// Metro, bus and train, with the walk to them.
    Transit,
    Bike,
    RoadBike,
    GravelBike,
    MountainBike,
    Walk,
    /// Wheels, prams, suitcases: no steps, low kerbs, gentle climbs.
    Wheels,
}

impl From<By> for YfBy {
    fn from(v: By) -> Self {
        match v {
            By::Car => Self::Car,
            By::Motorbike => Self::Motorbike,
            By::Transit => Self::Transit,
            By::Bike => Self::Bike,
            By::RoadBike => Self::RoadBike,
            By::GravelBike => Self::GravelBike,
            By::MountainBike => Self::MountainBike,
            By::Walk => Self::Walk,
            By::Wheels => Self::Wheels,
        }
    }
}

impl From<YfBy> for By {
    fn from(v: YfBy) -> Self {
        match v {
            YfBy::Car => Self::Car,
            YfBy::Motorbike => Self::Motorbike,
            YfBy::Transit => Self::Transit,
            YfBy::Bike => Self::Bike,
            YfBy::RoadBike => Self::RoadBike,
            YfBy::GravelBike => Self::GravelBike,
            YfBy::MountainBike => Self::MountainBike,
            YfBy::Walk => Self::Walk,
            YfBy::Wheels => Self::Wheels,
        }
    }
}

/// What somebody wants from a way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfWish {
    Fast,
    Short,
    Quiet,
    Shade,
    Lit,
    NoSteps,
    NewStreets,
    CleanAir,
}

impl From<route::Wish> for YfWish {
    fn from(v: route::Wish) -> Self {
        match v {
            route::Wish::Fast => Self::Fast,
            route::Wish::Short => Self::Short,
            route::Wish::Quiet => Self::Quiet,
            route::Wish::Shade => Self::Shade,
            route::Wish::Lit => Self::Lit,
            route::Wish::NoSteps => Self::NoSteps,
            route::Wish::NewStreets => Self::NewStreets,
            route::Wish::CleanAir => Self::CleanAir,
        }
    }
}

impl From<YfWish> for route::Wish {
    fn from(v: YfWish) -> Self {
        match v {
            YfWish::Fast => Self::Fast,
            YfWish::Short => Self::Short,
            YfWish::Quiet => Self::Quiet,
            YfWish::Shade => Self::Shade,
            YfWish::Lit => Self::Lit,
            YfWish::NoSteps => Self::NoSteps,
            YfWish::NewStreets => Self::NewStreets,
            YfWish::CleanAir => Self::CleanAir,
        }
    }
}

/// The kind of a vehicle in the garage.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfVehicleKind {
    Car,
    Van,
    Truck,
    Bus,
    Rickshaw,
    Caravan,
    Motorbike,
}

impl From<route::VehicleKind> for YfVehicleKind {
    fn from(v: route::VehicleKind) -> Self {
        match v {
            route::VehicleKind::Car => Self::Car,
            route::VehicleKind::Van => Self::Van,
            route::VehicleKind::Truck => Self::Truck,
            route::VehicleKind::Bus => Self::Bus,
            route::VehicleKind::Rickshaw => Self::Rickshaw,
            route::VehicleKind::Caravan => Self::Caravan,
            route::VehicleKind::Motorbike => Self::Motorbike,
        }
    }
}

impl From<YfVehicleKind> for route::VehicleKind {
    fn from(v: YfVehicleKind) -> Self {
        match v {
            YfVehicleKind::Car => Self::Car,
            YfVehicleKind::Van => Self::Van,
            YfVehicleKind::Truck => Self::Truck,
            YfVehicleKind::Bus => Self::Bus,
            YfVehicleKind::Rickshaw => Self::Rickshaw,
            YfVehicleKind::Caravan => Self::Caravan,
            YfVehicleKind::Motorbike => Self::Motorbike,
        }
    }
}

/// What a vehicle runs on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfFuel {
    Petrol,
    Diesel,
    /// CNG or LPG, in kilograms.
    Gas,
    Electric,
}

impl From<route::Fuel> for YfFuel {
    fn from(v: route::Fuel) -> Self {
        match v {
            route::Fuel::Petrol => Self::Petrol,
            route::Fuel::Diesel => Self::Diesel,
            route::Fuel::Gas => Self::Gas,
            route::Fuel::Electric => Self::Electric,
        }
    }
}

impl From<YfFuel> for route::Fuel {
    fn from(v: YfFuel) -> Self {
        match v {
            YfFuel::Petrol => Self::Petrol,
            YfFuel::Diesel => Self::Diesel,
            YfFuel::Gas => Self::Gas,
            YfFuel::Electric => Self::Electric,
        }
    }
}

/// The kind of a street.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfStreetKind {
    Motorway,
    Trunk,
    Primary,
    Secondary,
    Tertiary,
    Road,
    Residential,
    Living,
    Service,
    Track,
    Cycleway,
    Path,
    Footway,
    Pedestrian,
    Bridleway,
    Steps,
    Ferry,
    Other,
}

impl From<route::Kind> for YfStreetKind {
    fn from(v: route::Kind) -> Self {
        match v {
            route::Kind::Motorway => Self::Motorway,
            route::Kind::Trunk => Self::Trunk,
            route::Kind::Primary => Self::Primary,
            route::Kind::Secondary => Self::Secondary,
            route::Kind::Tertiary => Self::Tertiary,
            route::Kind::Road => Self::Road,
            route::Kind::Residential => Self::Residential,
            route::Kind::Living => Self::Living,
            route::Kind::Service => Self::Service,
            route::Kind::Track => Self::Track,
            route::Kind::Cycleway => Self::Cycleway,
            route::Kind::Path => Self::Path,
            route::Kind::Footway => Self::Footway,
            route::Kind::Pedestrian => Self::Pedestrian,
            route::Kind::Bridleway => Self::Bridleway,
            route::Kind::Steps => Self::Steps,
            route::Kind::Ferry => Self::Ferry,
            route::Kind::Other => Self::Other,
        }
    }
}

impl From<YfStreetKind> for route::Kind {
    fn from(v: YfStreetKind) -> Self {
        match v {
            YfStreetKind::Motorway => Self::Motorway,
            YfStreetKind::Trunk => Self::Trunk,
            YfStreetKind::Primary => Self::Primary,
            YfStreetKind::Secondary => Self::Secondary,
            YfStreetKind::Tertiary => Self::Tertiary,
            YfStreetKind::Road => Self::Road,
            YfStreetKind::Residential => Self::Residential,
            YfStreetKind::Living => Self::Living,
            YfStreetKind::Service => Self::Service,
            YfStreetKind::Track => Self::Track,
            YfStreetKind::Cycleway => Self::Cycleway,
            YfStreetKind::Path => Self::Path,
            YfStreetKind::Footway => Self::Footway,
            YfStreetKind::Pedestrian => Self::Pedestrian,
            YfStreetKind::Bridleway => Self::Bridleway,
            YfStreetKind::Steps => Self::Steps,
            YfStreetKind::Ferry => Self::Ferry,
            YfStreetKind::Other => Self::Other,
        }
    }
}

/// What a street is made of.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfSurface {
    Unknown,
    Smooth,
    Stones,
    Cobbles,
    Gravel,
    Ground,
    Soft,
}

impl From<route::Surface> for YfSurface {
    fn from(v: route::Surface) -> Self {
        match v {
            route::Surface::Unknown => Self::Unknown,
            route::Surface::Smooth => Self::Smooth,
            route::Surface::Stones => Self::Stones,
            route::Surface::Cobbles => Self::Cobbles,
            route::Surface::Gravel => Self::Gravel,
            route::Surface::Ground => Self::Ground,
            route::Surface::Soft => Self::Soft,
        }
    }
}

/// An arrow on a lane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfArrow {
    None,
    SharpLeft,
    Left,
    SlightLeft,
    Through,
    SlightRight,
    Right,
    SharpRight,
    Reverse,
}

impl From<route::Arrow> for YfArrow {
    fn from(v: route::Arrow) -> Self {
        match v {
            route::Arrow::None => Self::None,
            route::Arrow::SharpLeft => Self::SharpLeft,
            route::Arrow::Left => Self::Left,
            route::Arrow::SlightLeft => Self::SlightLeft,
            route::Arrow::Through => Self::Through,
            route::Arrow::SlightRight => Self::SlightRight,
            route::Arrow::Right => Self::Right,
            route::Arrow::SharpRight => Self::SharpRight,
            route::Arrow::Reverse => Self::Reverse,
        }
    }
}

/// What to do at one place of the way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfAct {
    Start,
    Straight,
    SlightLeft,
    Left,
    SharpLeft,
    SlightRight,
    Right,
    SharpRight,
    UTurn,
    KeepLeft,
    KeepRight,
    /// Leave the large road.
    ExitLeft,
    ExitRight,
    Merge,
    Roundabout,
    Ferry,
    StairsUp,
    StairsDown,
    /// One of the stops on the way.
    Stop,
    Arrive,
}

impl From<route::Act> for YfAct {
    fn from(v: route::Act) -> Self {
        match v {
            route::Act::Start => Self::Start,
            route::Act::Straight => Self::Straight,
            route::Act::SlightLeft => Self::SlightLeft,
            route::Act::Left => Self::Left,
            route::Act::SharpLeft => Self::SharpLeft,
            route::Act::SlightRight => Self::SlightRight,
            route::Act::Right => Self::Right,
            route::Act::SharpRight => Self::SharpRight,
            route::Act::UTurn => Self::UTurn,
            route::Act::KeepLeft => Self::KeepLeft,
            route::Act::KeepRight => Self::KeepRight,
            route::Act::ExitLeft => Self::ExitLeft,
            route::Act::ExitRight => Self::ExitRight,
            route::Act::Merge => Self::Merge,
            route::Act::Roundabout => Self::Roundabout,
            route::Act::Ferry => Self::Ferry,
            route::Act::StairsUp => Self::StairsUp,
            route::Act::StairsDown => Self::StairsDown,
            route::Act::Stop => Self::Stop,
            route::Act::Arrive => Self::Arrive,
        }
    }
}

/// How hard a piece of a ride is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfHard {
    Easy,
    Some,
    Hard,
    Push,
}

impl From<route::Hard> for YfHard {
    fn from(v: route::Hard) -> Self {
        match v {
            route::Hard::Easy => Self::Easy,
            route::Hard::Some => Self::Some,
            route::Hard::Hard => Self::Hard,
            route::Hard::Push => Self::Push,
        }
    }
}

/// What is kept off a way. Tolls, motorways, ferries and tunnels are closed, so there may be no way without them: then the
/// error is `nothing`. The others are only made dear.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfAvoid {
    pub tolls: bool,
    pub motorways: bool,
    pub ferries: bool,
    pub tunnels: bool,
    pub unpaved: bool,
    pub u_turns: bool,
    pub steep: bool,
}

impl YfAvoid {
    /// Everything may be used.
    #[frb(sync)]
    pub fn nothing() -> YfAvoid {
        YfAvoid {
            tolls: false,
            motorways: false,
            ferries: false,
            tunnels: false,
            unpaved: false,
            u_turns: false,
            steep: false,
        }
    }
}

/// A vehicle of the garage. 0 stands for "not known" and forbids nothing.
#[derive(Clone, Debug, PartialEq)]
pub struct YfVehicle {
    pub kind: YfVehicleKind,
    /// Metres.
    pub height: f64,
    pub width: f64,
    pub length: f64,
    /// Tonnes, with load.
    pub weight: f64,
    /// km/h.
    pub top: f64,
    pub fuel: YfFuel,
    /// Litres, kilograms or kWh for 100 km.
    pub per_100: f64,
    /// How much the tank or the battery holds.
    pub holds: f64,
    /// Words of the plugs that fit, as in OpenStreetMap: `type2`, `ccs`.
    pub plugs: Vec<String>,
}

impl From<&YfVehicle> for route::Vehicle {
    fn from(v: &YfVehicle) -> Self {
        Self {
            kind: v.kind.into(),
            height: v.height as f32,
            width: v.width as f32,
            length: v.length as f32,
            weight: v.weight as f32,
            top: v.top as f32,
            fuel: v.fuel.into(),
            per_100: v.per_100 as f32,
            holds: v.holds as f32,
            plugs: v.plugs.clone(),
        }
    }
}

/// How long a street really takes the person: 1.3 is a third longer than worked out.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfLearnt {
    pub from: (f64, f64),
    pub to: (f64, f64),
    pub factor: f64,
}

/// A question for ways. `YfTrip.simple` fills in what is seldom needed.
#[derive(Clone, Debug)]
pub struct YfTrip {
    pub stops: Vec<(f64, f64)>,
    /// For each stop whether it only bends the line. May be empty.
    pub silent: Vec<bool>,
    pub by: YfBy,
    pub wish: YfWish,
    pub avoid: YfAvoid,
    pub vehicle: Option<YfVehicle>,
    /// Areas that must not be entered, each a closed line.
    pub blocked: Vec<Vec<(f64, f64)>>,
    /// Unix seconds of the start.
    pub when: i64,
    /// Degrees, when the person already moves.
    pub heading: Option<f64>,
    /// At most so many ways, up to 3.
    pub most: u32,
    /// Tracks of where the person has been, for new streets.
    pub visited: Vec<Vec<f64>>,
    pub learnt: Vec<YfLearnt>,
    /// The steepest climb in percent for wheels, 0 for the usual 8.
    pub steepest: f64,
    /// Places that are open at that hour, as longitude, latitude and so on: lit ways go past them.
    pub open: Vec<f64>,
}

impl YfTrip {
    #[frb(sync)]
    pub fn simple(stops: Vec<(f64, f64)>, by: YfBy, wish: YfWish, when: i64) -> YfTrip {
        YfTrip {
            stops,
            silent: vec![],
            by,
            wish,
            avoid: YfAvoid::nothing(),
            vehicle: None,
            blocked: vec![],
            when,
            heading: None,
            most: 3,
            visited: vec![],
            learnt: vec![],
            steepest: 0.0,
            open: vec![],
        }
    }
}

impl From<&YfTrip> for route::Trip {
    fn from(t: &YfTrip) -> Self {
        let a = t.avoid;
        Self {
            stops: t.stops.clone(),
            by: Some(t.by.into()),
            wish: t.wish.into(),
            vehicle: t.vehicle.as_ref().map(Into::into),
            avoid: route::Avoid {
                tolls: a.tolls,
                motorways: a.motorways,
                ferries: a.ferries,
                tunnels: a.tunnels,
                unpaved: a.unpaved,
                u_turns: a.u_turns,
                steep: a.steep,
            },
            blocked: t.blocked.clone(),
            when: t.when,
            extra: route::Extra {
                silent: t.silent.clone(),
                heading: t.heading.map(|h| h as f32),
                most: t.most as usize,
                visited: t.visited.iter().map(|l| points(l)).collect(),
                learnt: t
                    .learnt
                    .iter()
                    .map(|l| route::Learnt {
                        from: l.from,
                        to: l.to,
                        factor: l.factor as f32,
                    })
                    .collect(),
                steepest: t.steepest as f32,
                lively: (!t.open.is_empty()).then(|| route::shady::lively(&points(&t.open))),
                ..Default::default()
            },
        }
    }
}

/// Why somebody would take a way. `amount` belongs to it: seconds, metres, percent or a count.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfWayWhy {
    Fastest,
    /// Metres shorter than the fastest.
    Shorter,
    Shortest,
    /// Percent less of it on loud roads.
    Calmer,
    /// Percent more shade.
    MoreShade,
    /// Percent more lit streets.
    MoreLight,
    NoToll,
    /// Metres less to climb.
    LessClimb,
    /// So many turns less.
    FewerTurns,
    NoSteps,
    /// Percent of it on streets where the person never was.
    New,
    /// Seconds slower than the fastest, and nothing else to say.
    Slower,
}

/// The numbers of a way.
#[derive(Clone, Debug, PartialEq)]
pub struct YfWayAbout {
    pub by: YfBy,
    pub wish: YfWish,
    pub metres: f64,
    pub seconds: f64,
    pub climb: f64,
    pub descent: f64,
    pub why: YfWayWhy,
    pub amount: f64,
    /// The share in the shade from 0 to 1, when somebody could tell.
    pub shade: Option<f64>,
    /// The share on loud roads from 0 to 1.
    pub loud: f64,
    pub turns: u32,
    pub toll: bool,
    pub toll_metres: f64,
    pub motorway: bool,
    pub ferry: bool,
    pub tunnel: bool,
    pub unpaved_metres: f64,
    pub steps: bool,
    pub signals: u32,
    pub lit_metres: f64,
    /// Metres of which nobody wrote whether there are lamps.
    pub unknown_light_metres: f64,
    /// For wheels: crossings of which the kerb is not known.
    pub unknown_kerbs: u32,
    /// Metres between the asked places and the street.
    pub off_start: f64,
    pub off_end: f64,
}

/// A piece of a way that is the same from its start to its end. Classes go from 0, nothing known, to 6.
#[derive(Clone, Debug, PartialEq)]
pub struct YfPiece {
    /// From which point of the line to which.
    pub from: u32,
    pub to: u32,
    pub metres: f64,
    pub seconds: f64,
    pub kind: YfStreetKind,
    pub link: bool,
    pub surface: YfSurface,
    /// km/h, 0 when no sign is known.
    pub limit: u32,
    pub lit: Option<bool>,
    pub toll: bool,
    pub bridge: bool,
    pub tunnel: bool,
    pub noise: u32,
    pub traffic: u32,
    pub green: u32,
    pub town: u32,
    pub lanes: u32,
    /// Percent.
    pub slope: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfLane {
    pub arrows: Vec<YfArrow>,
    /// Whether it goes your way.
    pub good: bool,
}

pub(crate) fn lanes(l: &[route::Lane]) -> Vec<YfLane> {
    l.iter()
        .map(|l| YfLane {
            arrows: l.arrows.iter().map(|&a| a.into()).collect(),
            good: l.good,
        })
        .collect()
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfStep {
    pub act: YfAct,
    /// Which point of the line.
    pub at: u32,
    /// From the start.
    pub metres: f64,
    pub seconds: f64,
    /// Degrees, right is more than 0.
    pub angle: f64,
    /// The street after it, empty when nobody knows its name.
    pub name: String,
    pub number: String,
    pub toward: String,
    /// Which exit of a roundabout, 0 for anything else.
    pub exit: u32,
    pub lanes: Vec<YfLane>,
    /// Where a stop or the target is: -1 left, 1 right, 0 not sure.
    pub side: i32,
}

impl From<&route::Step> for YfStep {
    fn from(s: &route::Step) -> Self {
        Self {
            act: s.act.into(),
            at: s.at,
            metres: s.metres,
            seconds: s.seconds,
            angle: s.angle as f64,
            name: s.name.clone(),
            number: s.number.clone(),
            toward: s.toward.clone(),
            exit: s.exit as u32,
            lanes: lanes(&s.lanes),
            side: s.side as i32,
        }
    }
}

/// One part of a trip, between two stops.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfLeg {
    pub from: u32,
    pub to: u32,
    pub metres: f64,
    pub seconds: f64,
    pub silent: bool,
}

/// How hard a piece of a ride is. The metres count from the start.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfHardness {
    pub from: f64,
    pub to: f64,
    pub slope: f64,
    pub climb: YfHard,
    pub surface: YfHard,
    pub traffic: YfHard,
}

/// Prices that somebody set, or that are public here.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfPrices {
    pub fuel: Option<f64>,
    pub toll_km: Option<f64>,
    pub parking: Option<f64>,
}

/// What a trip costs. What is empty is not known, and the page must say so.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfCost {
    /// Litres, kilograms or kWh.
    pub fuel: Option<f64>,
    pub fuel_money: Option<f64>,
    /// There is a toll on the way.
    pub toll: bool,
    pub toll_money: Option<f64>,
    pub parking: Option<f64>,
    /// The sum of what is known.
    pub sum: f64,
    /// Nothing is missing in the sum.
    pub whole: bool,
}

/// What stands on a way. `value` is the limit in metres or tonnes for the last four.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfThingKind {
    Camera,
    Bump,
    School,
    Zebra,
    Railway,
    MaxHeight,
    MaxWidth,
    MaxLength,
    MaxWeight,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfThing {
    pub kind: YfThingKind,
    pub value: f64,
    /// From the start.
    pub metres: f64,
    pub lon: f64,
    pub lat: f64,
}

impl YfThing {
    fn of(t: &route::Thing) -> Self {
        use route::SignKind as S;
        let (kind, value) = match t.kind {
            S::Camera => (YfThingKind::Camera, 0.0),
            S::Bump => (YfThingKind::Bump, 0.0),
            S::School => (YfThingKind::School, 0.0),
            S::Zebra => (YfThingKind::Zebra, 0.0),
            S::Railway => (YfThingKind::Railway, 0.0),
            S::MaxHeight(v) => (YfThingKind::MaxHeight, v),
            S::MaxWidth(v) => (YfThingKind::MaxWidth, v),
            S::MaxLength(v) => (YfThingKind::MaxLength, v),
            S::MaxWeight(v) => (YfThingKind::MaxWeight, v),
        };
        Self {
            kind,
            value: value as f64,
            metres: t.metres,
            lon: t.at.0,
            lat: t.at.1,
        }
    }
}

/// The shade on both sides of a part of a way, from 0 to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfShadySides {
    pub from: u32,
    pub to: u32,
    pub left: f64,
    pub right: f64,
}

/// A way that was found. It stays in Rust; ask for the parts that a page shows.
#[frb(opaque)]
#[derive(Clone)]
pub struct YfWay {
    pub(crate) inner: Arc<Found>,
}

impl From<Found> for YfWay {
    fn from(f: Found) -> Self {
        Self { inner: Arc::new(f) }
    }
}

impl YfWay {
    #[frb(sync)]
    pub fn about(&self) -> YfWayAbout {
        let f = &self.inner;
        use route::Why as W;
        let (why, amount) = match f.why {
            W::Fastest => (YfWayWhy::Fastest, 0.0),
            W::Shorter(v) => (YfWayWhy::Shorter, v),
            W::Shortest => (YfWayWhy::Shortest, 0.0),
            W::Calmer(v) => (YfWayWhy::Calmer, v),
            W::MoreShade(v) => (YfWayWhy::MoreShade, v),
            W::MoreLight(v) => (YfWayWhy::MoreLight, v),
            W::NoToll => (YfWayWhy::NoToll, 0.0),
            W::LessClimb(v) => (YfWayWhy::LessClimb, v),
            W::FewerTurns(v) => (YfWayWhy::FewerTurns, v as f64),
            W::NoSteps => (YfWayWhy::NoSteps, 0.0),
            W::New(v) => (YfWayWhy::New, v),
            W::Slower(v) => (YfWayWhy::Slower, v),
        };
        YfWayAbout {
            by: f.by.into(),
            wish: f.wish.into(),
            metres: f.metres,
            seconds: f.seconds,
            climb: f.climb,
            descent: f.descent,
            why,
            amount,
            shade: f.shade.map(|s| s as f64),
            loud: f.loud(),
            turns: f.turns() as u32,
            toll: f.has.toll,
            toll_metres: f.has.toll_metres,
            motorway: f.has.motorway,
            ferry: f.has.ferry,
            tunnel: f.has.tunnel,
            unpaved_metres: f.has.unpaved_metres,
            steps: f.has.steps,
            signals: f.has.signals,
            lit_metres: f.has.lit_metres,
            unknown_light_metres: f.has.unknown_light_metres,
            unknown_kerbs: f.has.unknown_kerbs,
            off_start: f.off_start,
            off_end: f.off_end,
        }
    }

    #[frb(sync)]
    pub fn line(&self) -> Vec<f64> {
        flat(&self.inner.line)
    }

    /// Metres above the sea at each point of the line. Empty when no height is known.
    #[frb(sync)]
    pub fn heights(&self) -> Vec<f32> {
        self.inner.heights.clone()
    }

    /// The climb as a picture: height in metres at so many even steps along the way.
    #[frb(sync)]
    pub fn profile(&self, steps: u32) -> Vec<f64> {
        route::profile(&self.inner, steps.min(4_000) as usize)
            .iter()
            .map(|p| p.1 as f64)
            .collect()
    }

    #[frb(sync)]
    pub fn hardness(&self) -> Vec<YfHardness> {
        let one = |h: route::Hardness| YfHardness {
            from: h.from,
            to: h.to,
            slope: h.slope as f64,
            climb: h.climb.into(),
            surface: h.surface.into(),
            traffic: h.traffic.into(),
        };
        route::hardness(&self.inner).into_iter().map(one).collect()
    }

    #[frb(sync)]
    pub fn pieces(&self) -> Vec<YfPiece> {
        let one = |p: &route::Piece| YfPiece {
            from: p.from,
            to: p.to,
            metres: p.metres,
            seconds: p.seconds,
            kind: p.kind.into(),
            link: p.link,
            surface: p.surface.into(),
            limit: p.limit as u32,
            lit: p.lit,
            toll: p.toll,
            bridge: p.bridge,
            tunnel: p.tunnel,
            noise: p.noise as u32,
            traffic: p.traffic as u32,
            green: p.green as u32,
            town: p.town as u32,
            lanes: p.lanes as u32,
            slope: p.slope as f64,
        };
        self.inner.pieces.iter().map(one).collect()
    }

    #[frb(sync)]
    pub fn steps(&self) -> Vec<YfStep> {
        self.inner.steps.iter().map(Into::into).collect()
    }

    #[frb(sync)]
    pub fn legs(&self) -> Vec<YfLeg> {
        let one = |l: &route::Leg| YfLeg {
            from: l.from,
            to: l.to,
            metres: l.metres,
            seconds: l.seconds,
            silent: l.silent,
        };
        self.inner.legs.iter().map(one).collect()
    }

    /// Seconds from the start to each point of the line, for rain on the way and the like.
    #[frb(sync)]
    pub fn seconds_along(&self) -> Vec<f64> {
        route::seconds_along(&self.inner)
    }

    /// Fuel or charge, toll and parking.
    #[frb(sync)]
    pub fn price(&self, vehicle: YfVehicle, prices: YfPrices) -> YfCost {
        let prices = route::Prices {
            fuel: prices.fuel,
            toll_km: prices.toll_km,
            parking: prices.parking,
        };
        let c = route::price(&self.inner, &(&vehicle).into(), &prices);
        YfCost {
            fuel: (c.fuel >= 0.0).then_some(c.fuel),
            fuel_money: c.fuel_money,
            toll: c.toll != route::Toll::None,
            toll_money: match c.toll {
                route::Toll::Known(t) => Some(t),
                _ => None,
            },
            parking: c.parking,
            sum: c.sum,
            whole: c.whole,
        }
    }

    /// Cameras, bumps, schools, crossings and limits on the way.
    #[frb(sync)]
    pub fn things(&self) -> Vec<YfThing> {
        self.inner.things.iter().map(YfThing::of).collect()
    }

    /// How long its streets really took. `metres` that were done and the moments in Unix seconds, in their order.
    pub fn learnt(&self, metres: Vec<f64>, when: Vec<f64>) -> Vec<YfLearnt> {
        let drive: Vec<(f64, f64)> = metres.into_iter().zip(when).collect();
        route::learnt(&self.inner, &drive)
            .into_iter()
            .map(|l| YfLearnt {
                from: l.from,
                to: l.to,
                factor: l.factor as f64,
            })
            .collect()
    }

    /// The answer of an open router (Valhalla) as ways, for where no streets are saved. `silent` as in `YfTrip`.
    pub fn from_router(text: String, by: YfBy, wish: YfWish, silent: Vec<bool>) -> Result<Vec<YfWay>, YfError> {
        let l = route::far::read(&text, by.into(), wish.into(), &silent)?;
        Ok(l.into_iter().map(Into::into).collect())
    }

    /// The way as bytes, to keep it, or to send it to another device.
    pub fn save(&self) -> Result<Vec<u8>, YfError> {
        Ok(self.inner.save()?)
    }

    pub fn load(bytes: Vec<u8>) -> Result<YfWay, YfError> {
        Ok(Found::load(&bytes)?.into())
    }
}

/// One answer of the location sensor. Speed in metres a second and heading in degrees are less than 0 when not known.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfFix {
    pub lon: f64,
    pub lat: f64,
    /// Unix seconds, with parts of a second.
    pub when: f64,
    /// Metres. How far off it may be.
    pub off: f64,
    pub speed: f64,
    pub heading: f64,
}

impl From<YfFix> for Fix {
    fn from(f: YfFix) -> Self {
        Self {
            at: (f.lon, f.lat),
            when: f.when,
            off: f.off as f32,
            speed: f.speed as f32,
            heading: f.heading as f32,
        }
    }
}

/// Where a position lies on the streets.
#[derive(Clone, Debug, PartialEq)]
pub struct YfOn {
    pub lon: f64,
    pub lat: f64,
    /// Metres between the position and the street.
    pub off: f64,
    pub heading: f64,
    pub kind: YfStreetKind,
    pub limit: u32,
    pub bridge: bool,
    pub tunnel: bool,
    /// The two ends of the street.
    pub from: (f64, f64),
    pub to: (f64, f64),
}

impl From<&matching::On> for YfOn {
    fn from(o: &matching::On) -> Self {
        Self {
            lon: o.at.0,
            lat: o.at.1,
            off: o.off as f64,
            heading: o.heading as f64,
            kind: o.kind.into(),
            limit: o.limit as u32,
            bridge: o.bridge,
            tunnel: o.tunnel,
            from: o.from,
            to: o.to,
        }
    }
}

impl From<&YfOn> for matching::On {
    fn from(o: &YfOn) -> Self {
        Self {
            at: (o.lon, o.lat),
            off: o.off as f32,
            heading: o.heading as f32,
            kind: o.kind.into(),
            limit: o.limit.min(255) as u8,
            bridge: o.bridge,
            tunnel: o.tunnel,
            from: o.from,
            to: o.to,
        }
    }
}

/// A track laid on the streets.
#[derive(Clone, Debug, PartialEq)]
pub struct YfMatched {
    /// One for each position, empty where no street fits.
    pub on: Vec<Option<YfOn>>,
    pub lines: Vec<Vec<f64>>,
    pub metres: f64,
}

/// A street that is reached, from its first point to its last.
#[derive(Clone, Debug, PartialEq)]
pub struct YfReached {
    pub line: Vec<f64>,
    /// Seconds, or units of energy.
    pub from: f64,
    pub to: f64,
}

/// Everything that is reached.
#[frb(opaque)]
pub struct YfReach {
    inner: route::Reach,
}

impl YfReach {
    pub fn streets(&self) -> Vec<YfReached> {
        let one = |s: &route::Reached| YfReached {
            line: flat(&s.line),
            from: s.from as f64,
            to: s.to as f64,
        };
        self.inner.streets.iter().map(one).collect()
    }
    /// Metres of all streets that are reached.
    #[frb(sync)]
    pub fn metres(&self) -> f64 {
        self.inner.metres
    }
    /// What it takes to some places, given as longitude, latitude, and so on. Less than 0 where it is not reached.
    #[frb(sync)]
    pub fn at(&self, places: Vec<f64>) -> Vec<f64> {
        points(&places)
            .into_iter()
            .map(|p| self.inner.at(p).map_or(-1.0, |v| v as f64))
            .collect()
    }
    /// The edge of what is reached within a limit, as closed lines: outer ones and holes. 100 steps are fine for a screen.
    pub fn edge(&self, limit: f64, steps: u32) -> Vec<Vec<f64>> {
        self.inner
            .edge(limit as f32, steps as usize)
            .iter()
            .map(|l| flat(l))
            .collect()
    }
}

/// The weather of the day, as far as it changes the use of a vehicle.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfWeather {
    pub celsius: f64,
    /// Metres a second against the way.
    pub wind: f64,
}

impl From<YfWeather> for route::Weather {
    fn from(w: YfWeather) -> Self {
        Self {
            celsius: w.celsius as f32,
            wind: w.wind as f32,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfCharger {
    pub lon: f64,
    pub lat: f64,
    pub kw: f64,
    /// Empty when not known.
    pub plugs: Vec<String>,
    pub price: Option<f64>,
}

/// How somebody wants to charge. Charges go from 0 to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfCharging {
    pub start: f64,
    /// It never goes under this.
    pub lowest: f64,
    /// What must be left at the target.
    pub arrive: f64,
    /// The most that the vehicle takes, in kW.
    pub most_kw: f64,
    pub weather: YfWeather,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfChargeStop {
    /// Which of the chargers.
    pub charger: u32,
    /// Metres from the start.
    pub metres: f64,
    pub come: f64,
    pub leave: f64,
    /// Seconds at the plug.
    pub seconds: f64,
    pub price: Option<f64>,
}

/// A way with its stops to charge.
#[frb(non_opaque)]
pub struct YfCharged {
    pub way: YfWay,
    pub stops: Vec<YfChargeStop>,
    /// The charge at the target.
    pub arrive: f64,
    /// Driving and charging.
    pub seconds: f64,
}

/// A shape on the streets.
#[frb(non_opaque)]
pub struct YfDrawn {
    pub way: YfWay,
    /// Where the shape was laid.
    pub wanted: Vec<f64>,
    /// How far the way is from the shape on average, as a share of its size.
    pub off: f64,
}

/// What to draw with a run.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfDrawForm {
    Heart,
    Star,
    /// The words in `words`, at most 12 letters and digits.
    Words,
    /// The line in `own`.
    Own,
}

/// The streets of all saved regions. One call at a time: a second one waits, so stop the first when it is not needed any more.
#[frb(opaque)]
pub struct YfRoads {
    pub(crate) inner: Mutex<Roads>,
    /// The saved map, for the buildings of shady ways.
    map: Mutex<Option<Arc<yfgo_core::Tiles>>>,
    /// The buildings of the last question, and the stops it was for.
    shade: Mutex<Option<(Vec<Point>, Arc<yfgo_core::sky::Buildings>)>>,
    limits: Mutex<Vec<PathBuf>>,
}

impl YfRoads {
    /// Opens `routes.rd5s` files, or folders with `.rd5` files. The newest goes first.
    pub fn open(files: Vec<String>) -> Result<YfRoads, YfError> {
        let files: Vec<PathBuf> = files.into_iter().map(PathBuf::from).collect();
        Ok(Self {
            inner: Mutex::new(Roads::open(&files)?),
            map: Mutex::default(),
            shade: Mutex::default(),
            limits: Mutex::default(),
        })
    }

    /// Says where the `limits.yfl` files are: lanes, towns on signs, and how high and heavy a vehicle may be. Call it before
    /// `use_map`. Without them these are not known.
    pub fn use_limits(&self, files: Vec<String>) {
        *hold(&self.limits) = files.into_iter().map(PathBuf::from).collect();
    }

    /// Whether limits of height, width, length and weight are known here.
    #[frb(sync)]
    pub fn knows_limits(&self) -> bool {
        !hold(&self.limits).is_empty()
    }

    fn buildings(&self, stops: &[Point]) -> Option<Arc<yfgo_core::sky::Buildings>> {
        if let Some((old, b)) = hold(&self.shade).as_ref() {
            if old == stops {
                return Some(b.clone());
            }
        }
        let map = hold(&self.map).clone()?;
        let b = Arc::new(route::shady::buildings(&map, stops)?);
        *hold(&self.shade) = Some((stops.to_vec(), b.clone()));
        Some(b)
    }

    /// The question as the core has it, with the shade of the hour when somebody wants it.
    fn trip(&self, trip: &YfTrip) -> route::Trip {
        let mut t: route::Trip = trip.into();
        if trip.wish == YfWish::Shade {
            t.extra.shade = self.buildings(&trip.stops).map(route::shady::share);
        }
        t
    }

    /// The shade on the left and on the right for each part of a way between two turns. Empty without buildings.
    pub fn shady_sides(&self, way: &YfWay, when: i64) -> Vec<YfShadySides> {
        let ends: Vec<Point> = {
            let l = &way.inner.legs;
            let at = |i: u32| way.inner.line.get(i as usize).copied();
            let first = l.first().and_then(|l| at(l.from));
            first.into_iter().chain(l.iter().filter_map(|l| at(l.to))).collect()
        };
        let Some(b) = self.buildings(&ends) else {
            return vec![];
        };
        route::shady::sides(&way.inner, &b, when)
            .into_iter()
            .map(|s| YfShadySides {
                from: s.from,
                to: s.to,
                left: s.left,
                right: s.right,
            })
            .collect()
    }

    /// Takes names, schools, and the streets of regions without a route file from saved `map.pmtiles` files. Call it after
    /// `open`, and again when the regions or the language (two letters) change. Without files the map is not used any more.
    pub fn use_map(&self, files: Vec<String>, language: String) -> Result<(), YfError> {
        let files: Vec<PathBuf> = files.into_iter().map(PathBuf::from).collect();
        let tiles = yfgo_core::Tiles::open(&files)?;
        *hold(&self.map) = Some(Arc::new(yfgo_core::Tiles::open(&files)?));
        *hold(&self.shade) = None;
        let map = Arc::new(route::FromMap::new(tiles, &language));
        let limits = route::Limits::open(&hold(&self.limits));
        let mut r = hold(&self.inner);
        if limits.is_empty() {
            r.know(Some(map.clone()), Some(map.clone()));
        } else {
            let known = Arc::new(route::Known {
                map: map.clone(),
                limits,
            });
            r.know(Some(known.clone()), Some(known));
        }
        r.use_map(map);
        Ok(())
    }

    /// Lets go of streets that were read, when the system says that memory is short.
    pub fn forget(&self) {
        hold(&self.inner).forget();
    }

    /// Up to three ways, the best first, only when they really differ.
    pub fn ways(&self, trip: YfTrip, stop: &YfStop) -> Result<Vec<YfWay>, YfError> {
        let trip = self.trip(&trip);
        let l = hold(&self.inner).ways(&trip, &stop.inner)?;
        Ok(l.into_iter().map(Into::into).collect())
    }

    /// A new way after a wrong turn. `gone` is how many metres of the old way are done, from `YfNow`.
    pub fn again(&self, at: (f64, f64), heading: f64, old: &YfWay, gone: f64, stop: &YfStop) -> Result<YfWay, YfError> {
        let w = hold(&self.inner).again_at(at, heading as f32, &old.inner, gone, &stop.inner)?;
        Ok(w.into())
    }

    /// Every street that is reached within so many seconds.
    pub fn reach(
        &self,
        from: (f64, f64),
        by: YfBy,
        wish: YfWish,
        seconds: f64,
        stop: &YfStop,
    ) -> Result<YfReach, YfError> {
        let r = hold(&self.inner).reach_with(from, by.into(), wish.into(), seconds as f32, &stop.inner)?;
        Ok(YfReach { inner: r })
    }

    /// Every street that the charge or the tank reaches. `units` is what may be used: litres, kilograms or kWh.
    pub fn range(
        &self,
        from: (f64, f64),
        vehicle: YfVehicle,
        units: f64,
        weather: YfWeather,
        there_and_back: bool,
        stop: &YfStop,
    ) -> Result<YfReach, YfError> {
        let r = hold(&self.inner).range(
            from,
            &(&vehicle).into(),
            units as f32,
            weather.into(),
            there_and_back,
            &stop.inner,
        )?;
        Ok(YfReach { inner: r })
    }

    /// The streets that a track was on. Without `by` it is guessed from the speeds. For guidance the last 12 positions are
    /// enough, and the last answer goes to `YfGuide.at`.
    pub fn matched(&self, track: Vec<YfFix>, by: Option<YfBy>) -> YfMatched {
        let track: Vec<Fix> = track.into_iter().map(Into::into).collect();
        let mut r = hold(&self.inner);
        let m = match by {
            Some(b) => r.matched_as(&track, b.into()),
            None => r.matched(&track),
        };
        YfMatched {
            on: m.on.iter().map(|o| o.as_ref().map(Into::into)).collect(),
            lines: m.lines.iter().map(|l| flat(l)).collect(),
            metres: m.metres,
        }
    }

    /// The best order of up to 25 stops, as their old numbers. The first one stays, and so do those that are `fixed`. With
    /// `back` it is a round that ends at the first one.
    pub fn order(
        &self,
        stops: Vec<(f64, f64)>,
        fixed: Vec<bool>,
        by: YfBy,
        back: bool,
        stop: &YfStop,
    ) -> Result<Vec<u32>, YfError> {
        let l = hold(&self.inner).order_with(&stops, &fixed, by.into(), back, &stop.inner)?;
        Ok(l.into_iter().map(|i| i as u32).collect())
    }

    /// The seconds from each place to each other one, row after row.
    pub fn table(&self, stops: Vec<(f64, f64)>, by: YfBy, stop: &YfStop) -> Result<Vec<f64>, YfError> {
        let t = hold(&self.inner).table(&stops, by.into(), &stop.inner)?;
        Ok(t.into_iter().flatten().map(|v| v as f64).collect())
    }

    /// A round that starts and ends here, another one for each `seed`.
    #[allow(clippy::too_many_arguments)]
    pub fn round(
        &self,
        from: (f64, f64),
        seconds: f64,
        by: YfBy,
        wish: YfWish,
        when: i64,
        seed: u32,
        visited: Vec<Vec<f64>>,
        stop: &YfStop,
    ) -> Result<YfWay, YfError> {
        // A round of some minutes stays inside a circle of about this size.
        let r = (seconds * if by == YfBy::Walk { 1.28 } else { 4.2 } / 5.0).min(6000.0);
        let b = yfgo_core::Bounds::around(from, r);
        let shade = (wish == YfWish::Shade)
            .then(|| self.buildings(&[from, (b.west, b.south), (b.east, b.north)]))
            .flatten();
        let extra = route::Extra {
            visited: visited.iter().map(|l| points(l)).collect(),
            shade: shade.map(route::shady::share),
            ..Default::default()
        };
        let f = hold(&self.inner).round_with(
            from,
            seconds as f32,
            by.into(),
            wish.into(),
            when,
            seed as u64,
            &extra,
            &stop.inner,
        )?;
        Ok(f.into())
    }

    /// A way as close as the streets allow to a line that was drawn.
    pub fn shaped(&self, line: Vec<f64>, by: YfBy, stop: &YfStop) -> Result<YfWay, YfError> {
        Ok(hold(&self.inner)
            .shaped_with(&points(&line), by.into(), &stop.inner)?
            .into())
    }

    /// A heart, a star, words or one's own line, turned and scaled until it fits the streets best.
    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &self,
        middle: (f64, f64),
        form: YfDrawForm,
        words: String,
        own: Vec<f64>,
        metres: f64,
        by: YfBy,
        stop: &YfStop,
    ) -> Result<YfDrawn, YfError> {
        let form = match form {
            YfDrawForm::Heart => walk::Form::Heart,
            YfDrawForm::Star => walk::Form::Star,
            YfDrawForm::Words => walk::Form::Words(words),
            YfDrawForm::Own => walk::Form::Own(points(&own)),
        };
        let d = hold(&self.inner).draw(middle, &form, metres, by.into(), &stop.inner)?;
        Ok(YfDrawn {
            way: d.found.into(),
            wanted: flat(&d.wanted),
            off: d.off,
        })
    }

    /// The longest straight line that can be walked from about here.
    pub fn straight(&self, from: (f64, f64), most: f64, stop: &YfStop) -> Result<YfWay, YfError> {
        Ok(hold(&self.inner).straight(from, most, &stop.inner)?.into())
    }

    /// A way with stops to charge, on which the charge never goes under the lowest one.
    pub fn charged(
        &self,
        trip: YfTrip,
        chargers: Vec<YfCharger>,
        how: YfCharging,
        stop: &YfStop,
    ) -> Result<YfCharged, YfError> {
        let chargers: Vec<route::Charger> = chargers
            .into_iter()
            .map(|c| route::Charger {
                at: (c.lon, c.lat),
                kw: c.kw as f32,
                plugs: c.plugs,
                price: c.price,
            })
            .collect();
        let how = route::Charging {
            start: how.start,
            lowest: how.lowest,
            arrive: how.arrive,
            most_kw: how.most_kw as f32,
            weather: how.weather.into(),
        };
        let (f, p) = hold(&self.inner).charged(&self.trip(&trip), &chargers, &how, &stop.inner)?;
        let one = |s: &charge::ChargeStop| YfChargeStop {
            charger: s.charger as u32,
            metres: s.metres,
            come: s.come,
            leave: s.leave,
            seconds: s.seconds,
            price: s.price,
        };
        Ok(YfCharged {
            way: f.into(),
            stops: p.stops.iter().map(one).collect(),
            arrive: p.arrive,
            seconds: p.seconds,
        })
    }
}

/// One fill of the fuel book.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfFill {
    /// Kilometres on the clock.
    pub km: f64,
    pub units: f64,
    pub money: f64,
    pub full: bool,
}

/// Units and money for 100 km from the fuel book. The error is `nothing` until there are two full fills.
#[frb(sync)]
pub fn learnt_use(fills: Vec<YfFill>) -> Result<(f64, f64), YfError> {
    let l: Vec<charge::Fill> = fills
        .iter()
        .map(|f| charge::Fill {
            km: f.km,
            units: f.units,
            money: f.money,
            full: f.full,
        })
        .collect();
    Ok(charge::learnt_use(&l)?)
}

/// The length of a step in metres and the steps in a minute, learnt from walks: metres, steps, seconds of each.
#[frb(sync)]
pub fn learnt_step(walks: Vec<(f64, u32, f64)>) -> Option<(f64, f64)> {
    walk::Pace::learnt(&walks).map(|p| (p.step, p.beat))
}

/// One route file inside the world file.
#[derive(Clone, Debug, PartialEq)]
pub struct YfPart {
    /// `E75_N25.rd5`
    pub name: String,
    pub from: i64,
    pub size: i64,
}

/// Makes the `routes.rd5s` of a region. The app does the network: ask for all ranges in `wants`, `give` each, and look again,
/// until nothing is wanted. Then `finish`.
#[frb(opaque)]
pub struct YfPacking {
    inner: Mutex<Option<route::Packing>>,
}

fn gone() -> YfError {
    Error::Broken("this file is already finished".into()).into()
}

impl YfPacking {
    /// `shapes` are closed lines of longitude, latitude. 10 km around them are kept too.
    pub fn open(files: Vec<YfPart>, shapes: Vec<Vec<f64>>, to: String) -> Result<YfPacking, YfError> {
        let files: Vec<route::Part> = files
            .into_iter()
            .map(|f| route::Part {
                name: f.name,
                from: f.from.max(0) as u64,
                size: f.size.max(0) as u64,
            })
            .collect();
        let shapes: Vec<Vec<Point>> = shapes.iter().map(|l| points(l)).collect();
        let p = route::Packing::new(&files, &shapes, Path::new(&to))?;
        Ok(Self {
            inner: Mutex::new(Some(p)),
        })
    }

    /// The ranges that are still missing.
    pub fn wants(&self) -> Vec<YfRange> {
        let p = hold(&self.inner);
        let l = p.as_ref().map(|p| p.wants()).unwrap_or_default();
        ranges(l.into_iter().map(|(from, size)| from..from + size).collect())
    }

    /// Takes the bytes of one whole range, in any order.
    pub fn give(&self, from: i64, bytes: Vec<u8>) -> Result<(), YfError> {
        let mut p = hold(&self.inner);
        Ok(p.as_mut().ok_or_else(gone)?.give(from.max(0) as u64, &bytes)?)
    }

    /// Writes the file and tells its size.
    pub fn finish(&self, stop: &YfStop) -> Result<i64, YfError> {
        let p = hold(&self.inner).take().ok_or_else(gone)?;
        Ok(p.finish(&stop.inner)? as i64)
    }
}

/// The squares of the world file with limits that shapes touch. Shapes are closed lines of longitude, latitude.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfLimitCell {
    pub cell: u32,
    pub from: i64,
    pub to: i64,
}

/// Which bytes of the world file `limits` a region needs. `list` is `limits.list`.
pub fn limit_cells(list: Vec<u8>, shapes: Vec<Vec<f64>>) -> Result<Vec<YfLimitCell>, YfError> {
    let mut wanted = std::collections::BTreeSet::new();
    for s in &shapes {
        let shape = yfgo_core::area::Shape::Line { points: points(s) };
        wanted.extend(yfgo_core::pack::cells::cells(&shape));
    }
    Ok(route::limits::read_list(&list)?
        .into_iter()
        .filter(|c| wanted.contains(&c.0))
        .map(|c| YfLimitCell {
            cell: c.0,
            from: c.1.start as i64,
            to: c.1.end as i64,
        })
        .collect())
}

/// Writes `limits.yfl` from the squares as they came.
pub fn write_limits(cells: Vec<(u32, Vec<u8>)>, to: String) -> Result<(), YfError> {
    Ok(route::limits::write_region(&cells, Path::new(&to))?)
}
