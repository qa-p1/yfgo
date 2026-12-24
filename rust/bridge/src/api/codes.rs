//! Codes for a point, links of other map apps, and the country and clock of any place.
use crate::api::stop::YfError;
use flutter_rust_bridge::frb;
use yfgo_core::codes::{self, Form, Link};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum YfForm {
    Degrees,
    Seconds,
    Minutes,
    Utm,
    Mgrs,
    Plus,
    Geohash,
    Digipin,
}

impl From<YfForm> for Form {
    fn from(f: YfForm) -> Self {
        match f {
            YfForm::Degrees => Form::Degrees,
            YfForm::Seconds => Form::Seconds,
            YfForm::Minutes => Form::Minutes,
            YfForm::Utm => Form::Utm,
            YfForm::Mgrs => Form::Mgrs,
            YfForm::Plus => Form::Plus,
            YfForm::Geohash => Form::Geohash,
            YfForm::Digipin => Form::Digipin,
        }
    }
}

/// A point as a code. Empty where the form does not reach: DIGIPIN is for India, UTM and MGRS end near the poles.
#[frb(sync)]
pub fn yf_write_code(lon: f64, lat: f64, form: YfForm) -> String {
    codes::write((lon, lat), form.into())
}

/// Reads any code. `near` completes a short Plus Code. Gives longitude and latitude.
#[frb(sync)]
pub fn yf_read_code(text: String, near_lon: f64, near_lat: f64) -> Option<(f64, f64)> {
    codes::read(&text, (near_lon, near_lat))
}

/// Where a link leads. `what` says which of the others is set.
#[derive(Clone, Debug, PartialEq)]
pub struct YfLink {
    /// `at`: a point. `words`: search for them. `thing`: a place by its number. `short`: it has to be opened once to see
    /// where it leads; read the address it leads to with this function again.
    pub what: String,
    pub at: Option<(f64, f64)>,
    /// `at`: the name that the link gives the point, or empty. `words`: what to search for. `short`: the address to open.
    pub text: String,
    /// `thing`: as `YfPlace::id`.
    pub id: i64,
}

/// Reads a link of Google Maps, Apple Maps, OpenStreetMap, WhatsApp, Waze, Organic Maps, `geo:` and others, also in the
/// middle of a message.
#[frb(sync)]
pub fn yf_read_link(text: String) -> Option<YfLink> {
    let (what, at, text, id) = match codes::link(&text)? {
        Link::At(p, name) => ("at", Some(p), name, 0),
        Link::Words(words) => ("words", None, words, 0),
        Link::Thing(id) => ("thing", None, String::new(), id),
        Link::Short(url) => ("short", None, url, 0),
    };
    Some(YfLink {
        what: what.into(),
        at,
        text,
        id: id as i64,
    })
}

/// What is known of a point with no internet and no region.
#[derive(Clone, Debug)]
pub struct YfZone {
    /// Two letters. Empty on the sea.
    pub country: String,
    /// Such as `IN-DL`.
    pub state: String,
    /// Such as `Asia/Kolkata`.
    pub zone: String,
    /// Seconds that the clock there is before UTC at the moment asked, with summer time.
    pub offset: i32,
}

#[frb(sync)]
pub fn yf_zone(lon: f64, lat: f64, when: i64) -> YfZone {
    let at = (lon, lat);
    YfZone {
        country: yfgo_core::zones::country(at).into(),
        state: yfgo_core::zones::state(at).into(),
        zone: yfgo_core::zones::zone(at).into(),
        offset: yfgo_core::zones::offset(at, when),
    }
}

/// The public half of a key of 32 random bytes, for signing reviews: x and y.
#[frb(sync)]
pub fn yf_public_key(secret: Vec<u8>) -> Result<(Vec<u8>, Vec<u8>), YfError> {
    Ok(yfgo_core::sign::public(&secret)?)
}

/// Signs bytes with ES256: 64 bytes, as a JWT has them.
#[frb(sync)]
pub fn yf_sign(secret: Vec<u8>, words: Vec<u8>) -> Result<Vec<u8>, YfError> {
    Ok(yfgo_core::sign::sign(&secret, &words)?)
}
