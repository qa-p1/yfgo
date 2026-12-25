//! Guidance: positions go in, what to show and to say comes out.
use crate::api::route::{flat, hold, lanes, YfFix, YfLane, YfOn, YfStep, YfWay};
use crate::api::stop::YfError;
use flutter_rust_bridge::frb;
use std::sync::Mutex;
use yfgo_core::guide::{self, Guide, State, Talk};
use yfgo_core::matching;

/// How distances are said.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfUnits {
    Metres,
    /// Miles and yards.
    Yards,
    /// Miles and feet.
    Feet,
}

impl From<guide::Units> for YfUnits {
    fn from(v: guide::Units) -> Self {
        match v {
            guide::Units::Metres => Self::Metres,
            guide::Units::Yards => Self::Yards,
            guide::Units::Feet => Self::Feet,
        }
    }
}

impl From<YfUnits> for guide::Units {
    fn from(v: YfUnits) -> Self {
        match v {
            YfUnits::Metres => Self::Metres,
            YfUnits::Yards => Self::Yards,
            YfUnits::Feet => Self::Feet,
        }
    }
}

/// How much the voice says.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfLevel {
    All,
    /// Each turn once, shortly before it.
    Less,
    /// Only cameras, crossings and the like, and a wrong turn.
    Alerts,
    Nothing,
}

impl From<guide::Level> for YfLevel {
    fn from(v: guide::Level) -> Self {
        match v {
            guide::Level::All => Self::All,
            guide::Level::Less => Self::Less,
            guide::Level::Alerts => Self::Alerts,
            guide::Level::Nothing => Self::Nothing,
        }
    }
}

impl From<YfLevel> for guide::Level {
    fn from(v: YfLevel) -> Self {
        match v {
            YfLevel::All => Self::All,
            YfLevel::Less => Self::Less,
            YfLevel::Alerts => Self::Alerts,
            YfLevel::Nothing => Self::Nothing,
        }
    }
}

/// What lies ahead.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfAlertKind {
    Camera,
    Bump,
    School,
    Railway,
    Zebra,
    BendLeft,
    BendRight,
}

impl From<guide::AlertKind> for YfAlertKind {
    fn from(v: guide::AlertKind) -> Self {
        match v {
            guide::AlertKind::Camera => Self::Camera,
            guide::AlertKind::Bump => Self::Bump,
            guide::AlertKind::School => Self::School,
            guide::AlertKind::Railway => Self::Railway,
            guide::AlertKind::Zebra => Self::Zebra,
            guide::AlertKind::BendLeft => Self::BendLeft,
            guide::AlertKind::BendRight => Self::BendRight,
        }
    }
}

/// What a sentence is about.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfSayKind {
    Start,
    Early,
    Soon,
    Now,
    Stop,
    Arrive,
    Alert,
    OffWay,
}

impl From<guide::SayKind> for YfSayKind {
    fn from(v: guide::SayKind) -> Self {
        match v {
            guide::SayKind::Start => Self::Start,
            guide::SayKind::Early => Self::Early,
            guide::SayKind::Soon => Self::Soon,
            guide::SayKind::Now => Self::Now,
            guide::SayKind::Stop => Self::Stop,
            guide::SayKind::Arrive => Self::Arrive,
            guide::SayKind::Alert => Self::Alert,
            guide::SayKind::OffWay => Self::OffWay,
        }
    }
}

/// A knock in the pocket: once for left, twice for right.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfKnock {
    Left,
    Right,
    Long,
}

impl From<guide::Knock> for YfKnock {
    fn from(v: guide::Knock) -> Self {
        match v {
            guide::Knock::Left => Self::Left,
            guide::Knock::Right => Self::Right,
            guide::Knock::Long => Self::Long,
        }
    }
}

/// What does not change during a trip.
#[derive(Clone, Debug, PartialEq)]
pub struct YfGuideWays {
    pub units: YfUnits,
    pub level: YfLevel,
    /// Two letters such as `IN`, for usual limits and for where cameras must not be told. Empty when not known.
    pub country: String,
    pub alerts: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfTurn {
    /// Which of the way's steps.
    pub index: u32,
    pub step: YfStep,
    pub metres: f64,
    pub seconds: f64,
    /// "Turn left onto Janpath", in the language of the voice.
    pub text: String,
    /// What stands at the corner, empty when there is nothing good.
    pub landmark: String,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YfAlert {
    pub kind: YfAlertKind,
    pub lon: f64,
    pub lat: f64,
    pub metres: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct YfSay {
    pub text: String,
    pub kind: YfSayKind,
    pub knock: Option<YfKnock>,
}

/// Everything that the screen and the voice need at this moment.
#[derive(Clone, Debug, PartialEq)]
pub struct YfNow {
    /// Where the person is on the way.
    pub lon: f64,
    pub lat: f64,
    pub heading: f64,
    /// Metres that are done and that are left.
    pub gone: f64,
    pub left: f64,
    pub seconds_left: f64,
    /// Unix seconds.
    pub arrive: i64,
    pub turn: YfTurn,
    pub then: Option<YfTurn>,
    /// Empty until they matter.
    pub lanes: Vec<YfLane>,
    /// km/h.
    pub limit: Option<u32>,
    /// The limit is the country's usual one and no sign.
    pub limit_is_usual: bool,
    /// km/h.
    pub speed: f64,
    pub too_fast: bool,
    pub ahead: Vec<YfAlert>,
    pub say: Option<YfSay>,
    /// Ask `YfRoads.again` with `gone`, and give the answer to `new_way`.
    pub off_way: bool,
    /// There is no position, and this is worked out from the last speed.
    pub guessed: bool,
    pub leg: u32,
    pub arrived: bool,
}

/// A place with a name near a corner, from the search index.
#[derive(Clone, Debug, PartialEq)]
pub struct YfLandmark {
    pub name: String,
    pub lon: f64,
    pub lat: f64,
    /// How known it is, from 0 to 1.
    pub known: f64,
}

fn turn(t: guide::Turn) -> YfTurn {
    YfTurn {
        index: t.index as u32,
        step: (&t.step).into(),
        metres: t.metres,
        seconds: t.seconds,
        text: t.text,
        landmark: t.landmark.map(|l| l.name).unwrap_or_default(),
    }
}

fn now(n: guide::Now) -> YfNow {
    YfNow {
        lon: n.on.0,
        lat: n.on.1,
        heading: n.heading as f64,
        gone: n.gone,
        left: n.left,
        seconds_left: n.seconds_left,
        arrive: n.arrive,
        turn: turn(n.turn),
        then: n.then.map(turn),
        lanes: lanes(&n.lanes),
        limit: n.limit.map(|l| l as u32),
        limit_is_usual: n.limit_is_usual,
        speed: n.speed as f64,
        too_fast: n.too_fast,
        ahead: n
            .ahead
            .into_iter()
            .map(|a| YfAlert {
                kind: a.kind.into(),
                lon: a.at.0,
                lat: a.at.1,
                metres: a.metres,
            })
            .collect(),
        say: n.say.map(|s| YfSay {
            text: s.text,
            kind: s.kind.into(),
            knock: s.knock.map(Into::into),
        }),
        off_way: n.off_way,
        guessed: n.guessed,
        leg: n.leg as u32,
        arrived: n.arrived,
    }
}

/// Follows a person along a way.
#[frb(opaque)]
pub struct YfGuide {
    inner: Mutex<Guide>,
}

impl YfGuide {
    /// `words` is the text of `assets/talk/<language>.json`.
    pub fn start(way: &YfWay, words: String, ways: YfGuideWays) -> Result<YfGuide, YfError> {
        let g = Guide::new((*way.inner).clone(), &Talk::load(&words)?);
        let me = Self { inner: Mutex::new(g) };
        me.set(ways);
        Ok(me)
    }

    /// Goes on after the app was closed, with the way (`YfWay.save`) and the last `state`.
    pub fn resume(way: &YfWay, words: String, state: String) -> Result<YfGuide, YfError> {
        let g = Guide::resume((*way.inner).clone(), &Talk::load(&words)?, State::load(&state)?);
        Ok(Self { inner: Mutex::new(g) })
    }

    /// A small text to write down every few seconds.
    #[frb(sync)]
    pub fn state(&self) -> Result<String, YfError> {
        Ok(hold(&self.inner).state().save()?)
    }

    #[frb(sync)]
    pub fn set(&self, ways: YfGuideWays) {
        hold(&self.inner).set(guide::Ways {
            units: ways.units.into(),
            level: ways.level.into(),
            country: ways.country,
            alerts: ways.alerts,
        });
    }

    /// Another language during the trip.
    #[frb(sync)]
    pub fn words(&self, words: String) -> Result<(), YfError> {
        hold(&self.inner).words(&Talk::load(&words)?);
        Ok(())
    }

    /// A new position. `street` is what matching says of it, when somebody asked.
    #[frb(sync)]
    pub fn at(&self, fix: YfFix, street: Option<YfOn>) -> YfNow {
        let street: Option<matching::On> = street.as_ref().map(Into::into);
        now(hold(&self.inner).at_with(fix.into(), street.as_ref()))
    }

    /// Time went on without a position. Call it each second then: in a tunnel the last speed carries on.
    #[frb(sync)]
    pub fn tick(&self, when: f64) -> YfNow {
        now(hold(&self.inner).tick(when))
    }

    /// A new way after a wrong turn.
    #[frb(sync)]
    pub fn new_way(&self, way: &YfWay) {
        hold(&self.inner).new_way((*way.inner).clone());
    }

    /// The next sentences, up to `most`, as they will be said if nothing changes: for a voice that takes time to speak.
    #[frb(sync)]
    pub fn coming(&self, most: u32) -> Vec<String> {
        hold(&self.inner).coming(most as usize)
    }

    /// The corners where a landmark would help, as longitude, latitude, and so on.
    #[frb(sync)]
    pub fn corners(&self) -> Vec<f64> {
        let g = hold(&self.inner);
        let w = g.way();
        let l: Vec<_> = w
            .steps
            .iter()
            .filter(|s| s.act.is_left() || s.act.is_right())
            .map(|s| w.line[s.at as usize])
            .collect();
        flat(&l)
    }

    /// Named places within 90 m of the corners, for "left after the temple". The good ones are picked here.
    pub fn landmarks(&self, near: Vec<YfLandmark>) {
        hold(&self.inner).landmarks(&|p, metres| {
            near.iter()
                .filter(|m| yfgo_core::metres(p, (m.lon, m.lat)) <= metres)
                .map(|m| guide::Mark {
                    name: m.name.clone(),
                    at: (m.lon, m.lat),
                    known: m.known as f32,
                })
                .collect()
        });
    }
}

/// Whether drivers may be told of cameras in a country of two letters, and whether distances are in miles there.
#[frb(sync)]
pub fn country_of_guide(country: String) -> (bool, bool) {
    (guide::cameras_allowed(&country), guide::miles(&country))
}

/// A sentence in the language of `words`: `new_way`, `turn_around`, `lost`, `found`, `slow_down`.
#[frb(sync)]
pub fn sentence(words: String, key: String) -> Result<String, YfError> {
    Ok(Talk::load(&words)?.plain(&key))
}
