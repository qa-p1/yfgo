//! Sun, moon, stars, shade and prayer times. All quick enough for the thread of the screen but the shade of many buildings.
use crate::api::area::YfShape;
use flutter_rust_bridge::frb;
use yfgo_core::area::Shape;
use yfgo_core::sky::{self, stars::Sort, Phase};

/// In degrees: from north over east, and from the horizon up.
#[derive(Clone, Copy, Debug)]
pub struct YfAngles {
    pub azimuth: f64,
    pub height: f64,
}

impl From<sky::Angles> for YfAngles {
    fn from(a: sky::Angles) -> Self {
        Self {
            azimuth: a.azimuth,
            height: a.height,
        }
    }
}

impl From<YfAngles> for sky::Angles {
    fn from(a: YfAngles) -> Self {
        Self {
            azimuth: a.azimuth,
            height: a.height,
        }
    }
}

pub struct YfGlow {
    pub from: i64,
    pub to: i64,
}

/// One day of the sun. Unix seconds, null for what does not happen that day.
pub struct YfSunDay {
    pub rise: Option<i64>,
    pub set: Option<i64>,
    /// Directions for the lines on the map.
    pub rise_at: Option<f64>,
    pub set_at: Option<f64>,
    pub noon: i64,
    pub highest: f64,
    /// First and last light, the sun 6 degrees below the horizon.
    pub dawn: Option<i64>,
    pub dusk: Option<i64>,
    /// Full night, the sun 18 degrees below.
    pub night_ends: Option<i64>,
    pub night_begins: Option<i64>,
    pub golden_morning: Option<YfGlow>,
    pub golden_evening: Option<YfGlow>,
    pub blue_morning: Option<YfGlow>,
    pub blue_evening: Option<YfGlow>,
    /// Seconds of daylight.
    pub light: i64,
    pub always_up: bool,
    pub always_down: bool,
}

pub enum YfPhase {
    New,
    Young,
    FirstHalf,
    Growing,
    Full,
    Shrinking,
    LastHalf,
    Old,
}

pub struct YfMoon {
    pub angles: YfAngles,
    /// How much is lit, 0 to 1.
    pub lit: f64,
    /// 0 new, 0.5 full, up to 1.
    pub age: f64,
    pub phase: YfPhase,
    pub km: f64,
    /// Where the lit side points for this person, degrees from up over the right.
    pub lit_side: f64,
}

pub enum YfLightSort {
    Star,
    Planet,
    Moon,
}

pub struct YfLight {
    pub name: String,
    /// Constellation of a star, in Latin.
    pub group: String,
    pub sort: YfLightSort,
    pub angles: YfAngles,
    /// Smaller is brighter.
    pub magnitude: f64,
}

pub struct YfPrayers {
    pub fajr: Option<i64>,
    pub sunrise: Option<i64>,
    pub dhuhr: Option<i64>,
    pub asr: Option<i64>,
    pub maghrib: Option<i64>,
    pub isha: Option<i64>,
}

/// How the first and last prayer are worked out. `yf_prayer_method` gives the custom of the country.
#[derive(Clone, Copy)]
pub struct YfPrayerMethod {
    pub fajr: f64,
    pub isha: f64,
    pub isha_minutes: f64,
    pub maghrib: f64,
    pub late_asr: bool,
}

/// Where the sun is seen from a place at a moment.
#[frb(sync)]
pub fn yf_sun(lon: f64, lat: f64, when: i64) -> YfAngles {
    sky::sun((lon, lat), when).into()
}

/// `date`: days since 1970 by the clock of the place, see `yf_date_at`.
#[frb(sync)]
pub fn yf_sun_day(lon: f64, lat: f64, date: i64) -> YfSunDay {
    let d = sky::day((lon, lat), date);
    let times = |t: Option<(i64, i64)>| t.map(|(from, to)| YfGlow { from, to });
    YfSunDay {
        rise: d.rise,
        set: d.set,
        rise_at: d.rise_at,
        set_at: d.set_at,
        noon: d.noon,
        highest: d.highest,
        dawn: d.civil.0,
        dusk: d.civil.1,
        night_ends: d.astronomical.0,
        night_begins: d.astronomical.1,
        golden_morning: times(d.golden_morning),
        golden_evening: times(d.golden_evening),
        blue_morning: times(d.blue_morning),
        blue_evening: times(d.blue_evening),
        light: d.light,
        always_up: d.always_up,
        always_down: d.always_down,
    }
}

#[frb(sync)]
pub fn yf_moon(lon: f64, lat: f64, when: i64) -> YfMoon {
    let m = sky::moon((lon, lat), when);
    YfMoon {
        angles: m.angles.into(),
        lit: m.lit,
        age: m.age,
        phase: match m.phase {
            Phase::New => YfPhase::New,
            Phase::Young => YfPhase::Young,
            Phase::FirstHalf => YfPhase::FirstHalf,
            Phase::Growing => YfPhase::Growing,
            Phase::Full => YfPhase::Full,
            Phase::Shrinking => YfPhase::Shrinking,
            Phase::LastHalf => YfPhase::LastHalf,
            Phase::Old => YfPhase::Old,
        },
        km: m.km,
        lit_side: m.lit_side,
    }
}

/// Rise and set of the moon on one day. On some days it does only one of them.
#[frb(sync)]
pub fn yf_moon_day(lon: f64, lat: f64, date: i64) -> (Option<i64>, Option<i64>) {
    sky::moon_day((lon, lat), date)
}

/// The next new (0), first half (1), full (2) or last half (3) moon.
#[frb(sync)]
pub fn yf_next_moon(when: i64, quarter: u8) -> i64 {
    sky::next_phase(when, quarter)
}

/// What eyes can see in the sky at a moment, the brightest first.
#[frb(sync)]
pub fn yf_tonight(lon: f64, lat: f64, when: i64) -> Vec<YfLight> {
    sky::tonight((lon, lat), when)
        .into_iter()
        .map(|l| YfLight {
            name: l.name.into(),
            group: l.group.into(),
            sort: match l.sort {
                Sort::Star => YfLightSort::Star,
                Sort::Planet => YfLightSort::Planet,
                Sort::Moon => YfLightSort::Moon,
            },
            angles: l.angles.into(),
            magnitude: l.magnitude,
        })
        .collect()
}

#[frb(sync)]
pub fn yf_prayer_method(lon: f64, lat: f64) -> YfPrayerMethod {
    let m = sky::Method::of_country(yfgo_core::zones::country((lon, lat)));
    YfPrayerMethod {
        fajr: m.fajr,
        isha: m.isha,
        isha_minutes: m.isha_minutes,
        maghrib: m.maghrib,
        late_asr: m.late_asr,
    }
}

#[frb(sync)]
pub fn yf_prayers(lon: f64, lat: f64, date: i64, method: YfPrayerMethod) -> YfPrayers {
    let m = sky::Method {
        fajr: method.fajr,
        isha: method.isha,
        isha_minutes: method.isha_minutes,
        maghrib: method.maghrib,
        late_asr: method.late_asr,
    };
    let p = sky::prayers((lon, lat), date, m);
    YfPrayers {
        fajr: p.fajr,
        sunrise: p.sunrise,
        dhuhr: p.dhuhr,
        asr: p.asr,
        maghrib: p.maghrib,
        isha: p.isha,
    }
}

/// The direction to pray, degrees from north over east.
#[frb(sync)]
pub fn yf_qibla(lon: f64, lat: f64) -> f64 {
    sky::qibla((lon, lat))
}

/// A line on the globe from a point in a direction, such as to where the sun goes down.
#[frb(sync)]
pub fn yf_line_to(lon: f64, lat: f64, azimuth: f64, metres: f64) -> Vec<(f64, f64)> {
    sky::shade::line_to((lon, lat), azimuth, metres)
}

pub struct YfBuilding {
    pub ring: Vec<(f64, f64)>,
    pub base: f64,
    pub height: f64,
}

/// The buildings around, made ready once and asked for every moment of the day.
#[frb(opaque)]
pub struct YfBuildings {
    inner: sky::Buildings,
}

impl YfBuildings {
    pub fn new(list: Vec<YfBuilding>) -> YfBuildings {
        let l: Vec<sky::Building> = list
            .into_iter()
            .map(|b| sky::Building {
                ring: b.ring,
                base: b.base,
                height: b.height,
            })
            .collect();
        Self {
            inner: sky::Buildings::new(&l),
        }
    }

    /// From the pieces of the map (each unpacked, as `YfTiles.get` gives them, with its z, x and y). Heights as the map has
    /// them, and 3.2 m for a building that has none.
    pub fn from_pieces(pieces: Vec<YfPieceAt>) -> YfBuildings {
        let l: Vec<sky::Building> = pieces
            .iter()
            .flat_map(|p| sky::shade::of_piece(&p.bytes, p.z, p.x, p.y).unwrap_or_default())
            .collect();
        Self {
            inner: sky::Buildings::new(&l),
        }
    }

    #[frb(sync)]
    pub fn count(&self) -> u32 {
        self.inner.len() as u32
    }

    /// The shade as polygons that do not lie over each other: each an outer line, then its holes. 25 ms for 3,000 buildings.
    pub fn shade(&self, sun: YfAngles) -> Vec<Vec<Vec<(f64, f64)>>> {
        self.inner.shapes(sun.into())
    }

    /// The same as GeoJSON for the map.
    pub fn shade_json(&self, sun: YfAngles) -> String {
        sky::shade::json(&self.inner.shapes(sun.into()))
    }

    #[frb(sync)]
    pub fn in_shade(&self, lon: f64, lat: f64, sun: YfAngles) -> bool {
        self.inner.in_shade((lon, lat), sun.into())
    }

    /// The share of a line that lies in the shade, 0 to 1.
    pub fn share(&self, line: Vec<(f64, f64)>, sun: YfAngles) -> f64 {
        self.inner.share(&line, sun.into())
    }

    /// How high buildings cover the sky in one direction, in degrees, for eyes `eye` metres above the ground.
    #[frb(sync)]
    pub fn covered(&self, lon: f64, lat: f64, azimuth: f64, eye: f64) -> f64 {
        self.inner.covered((lon, lat), azimuth, eye)
    }
}

pub struct YfPieceAt {
    pub z: u8,
    pub x: u32,
    pub y: u32,
    pub bytes: Vec<u8>,
}

/// The shade as one shape, to search inside it.
pub fn yf_shade_shape(buildings: &YfBuildings, sun: YfAngles) -> YfShape {
    YfShape {
        inner: Shape::List {
            shapes: buildings
                .inner
                .shapes(sun.into())
                .into_iter()
                .map(|rings| Shape::Borders { rings })
                .collect(),
        },
    }
}

/// The building at a point, or the nearest one within `within` metres. `piece` is the piece of the map that the point is in.
pub fn yf_building_at(piece: YfPieceAt, lon: f64, lat: f64, within: f64) -> Option<YfBuilding> {
    let l = sky::shade::of_piece(&piece.bytes, piece.z, piece.x, piece.y).ok()?;
    sky::shade::building_at(&l, (lon, lat), within).map(|b| YfBuilding {
        ring: b.ring.clone(),
        base: b.base,
        height: b.height,
    })
}
