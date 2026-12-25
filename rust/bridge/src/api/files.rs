//! Files with tracks, routes and places: GPX, KML, KMZ, GeoJSON, TCX and FIT.
use crate::api::stop::YfError;
use flutter_rust_bridge::frb;
use yfgo_core::files::{self, Form, Layer, Line, Mark, Step};

pub enum YfFileForm {
    Gpx,
    Kml,
    Kmz,
    GeoJson,
    Tcx,
    Fit,
}

impl From<YfFileForm> for Form {
    fn from(f: YfFileForm) -> Self {
        match f {
            YfFileForm::Gpx => Form::Gpx,
            YfFileForm::Kml => Form::Kml,
            YfFileForm::Kmz => Form::Kmz,
            YfFileForm::GeoJson => Form::GeoJson,
            YfFileForm::Tcx => Form::Tcx,
            YfFileForm::Fit => Form::Fit,
        }
    }
}

/// A place with a name in a file.
#[derive(Clone, Debug, Default)]
pub struct YfMark {
    pub lon: f64,
    pub lat: f64,
    pub name: String,
    pub text: String,
    /// `#rrggbb` or empty.
    pub color: String,
    pub sign: String,
    pub height: Option<f64>,
    /// Unix seconds.
    pub when: Option<i64>,
    pub link: String,
}

/// One point of a line.
#[derive(Clone, Copy, Debug)]
pub struct YfTrackStep {
    pub lon: f64,
    pub lat: f64,
    pub height: Option<f64>,
    /// Unix seconds, 0 when it is not known.
    pub when: i64,
    /// Beats in a minute, 0 when it is not known.
    pub heart: u8,
    /// Turns of the pedals in a minute, 0 when it is not known.
    pub cadence: u8,
    /// Watts, 0 when it is not known.
    pub power: u16,
}

pub struct YfFileLine {
    pub name: String,
    pub text: String,
    pub color: String,
    /// A plan to follow, or where somebody was.
    pub is_plan: bool,
    pub parts: Vec<Vec<YfTrackStep>>,
}

/// What a line is, without its points.
pub struct YfLineAbout {
    pub name: String,
    pub text: String,
    pub color: String,
    pub is_plan: bool,
    pub points: i64,
    pub metres: f64,
    pub up: f64,
    pub down: f64,
    pub lowest: Option<f64>,
    pub highest: Option<f64>,
    pub from: i64,
    pub to: i64,
    /// Seconds without the breaks.
    pub moving: i64,
}

fn step(s: &Step) -> YfTrackStep {
    YfTrackStep {
        lon: s.at.0,
        lat: s.at.1,
        height: Some(s.height as f64).filter(|h| h.is_finite()),
        when: s.when,
        heart: s.heart,
        cadence: s.cadence,
        power: s.power,
    }
}

/// Everything in one file. It stays in Rust, because a file may have millions of points.
#[frb(opaque)]
pub struct YfLayer {
    inner: Layer,
}

impl YfLayer {
    /// Reads a file from the disk. `name` is what the person sees, used when there is no name inside.
    pub fn open(path: String, name: String) -> Result<YfLayer, YfError> {
        let size = std::fs::metadata(&path).map_err(yfgo_core::Error::from)?.len();
        if size > files::MOST_BYTES {
            return Err(yfgo_core::Error::Broken("the file is too large".into()).into());
        }
        let data = std::fs::read(&path).map_err(yfgo_core::Error::from)?;
        Self::read(data, name)
    }

    pub fn read(data: Vec<u8>, name: String) -> Result<YfLayer, YfError> {
        Ok(Self {
            inner: files::read(&name, &data)?,
        })
    }

    /// From what the app has, to write it.
    pub fn make(name: String, marks: Vec<YfMark>, lines: Vec<YfFileLine>) -> YfLayer {
        Self {
            inner: Layer {
                name,
                marks: marks
                    .into_iter()
                    .map(|m| Mark {
                        at: (m.lon, m.lat),
                        name: m.name,
                        text: m.text,
                        color: m.color,
                        sign: m.sign,
                        height: m.height.map(|h| h as f32),
                        when: m.when,
                        link: m.link,
                    })
                    .collect(),
                lines: lines
                    .into_iter()
                    .map(|l| Line {
                        name: l.name,
                        text: l.text,
                        color: l.color,
                        is_plan: l.is_plan,
                        parts: l
                            .parts
                            .into_iter()
                            .map(|p| {
                                p.into_iter()
                                    .map(|s| Step {
                                        at: (s.lon, s.lat),
                                        height: s.height.map_or(f32::NAN, |h| h as f32),
                                        when: s.when,
                                        heart: s.heart,
                                        cadence: s.cadence,
                                        power: s.power,
                                    })
                                    .collect()
                            })
                            .collect(),
                    })
                    .collect(),
                areas: vec![],
            },
        }
    }

    #[frb(sync)]
    pub fn name(&self) -> String {
        self.inner.name.clone()
    }

    pub fn marks(&self) -> Vec<YfMark> {
        self.inner
            .marks
            .iter()
            .map(|m| YfMark {
                lon: m.at.0,
                lat: m.at.1,
                name: m.name.clone(),
                text: m.text.clone(),
                color: m.color.clone(),
                sign: m.sign.clone(),
                height: m.height.map(|h| h as f64),
                when: m.when,
                link: m.link.clone(),
            })
            .collect()
    }

    pub fn lines(&self) -> Vec<YfLineAbout> {
        self.inner
            .lines
            .iter()
            .map(|l| {
                let n = l.numbers();
                YfLineAbout {
                    name: l.name.clone(),
                    text: l.text.clone(),
                    color: l.color.clone(),
                    is_plan: l.is_plan,
                    points: n.points as i64,
                    metres: n.metres,
                    up: n.up,
                    down: n.down,
                    lowest: n.lowest.map(|h| h as f64),
                    highest: n.highest.map(|h| h as f64),
                    from: n.from,
                    to: n.to,
                    moving: n.moving,
                }
            })
            .collect()
    }

    /// The points of one line, part by part.
    pub fn steps(&self, line: u32) -> Vec<Vec<YfTrackStep>> {
        self.inner
            .lines
            .get(line as usize)
            .map(|l| l.parts.iter().map(|p| p.iter().map(step).collect()).collect())
            .unwrap_or_default()
    }

    /// Everything as GeoJSON for the map. Lines may be `off` metres from the real one, 0 keeps every point.
    pub fn for_map(&self, off: f64) -> String {
        let mut l = self.inner.clone();
        if off > 0.0 {
            for p in l.lines.iter_mut().flat_map(|l| &mut l.parts) {
                let at: Vec<_> = p.iter().map(|s| s.at).collect();
                *p = yfgo_core::geo::simplify(&at, off).into_iter().map(Step::new).collect();
            }
        }
        files::json::write(&l)
    }

    pub fn write(&self, form: YfFileForm) -> Result<Vec<u8>, YfError> {
        Ok(files::write(&self.inner, form.into())?)
    }
}

/// A name that is safe for a file on every system, without folders and without its end.
#[frb(sync)]
pub fn yf_file_name(name: String) -> String {
    files::title(&name)
}

/// The end of a file name for a form: `gpx`.
#[frb(sync)]
pub fn yf_file_end(form: YfFileForm) -> String {
    Form::from(form).end().into()
}

/// The words of a booking: a PDF, a pass for a wallet, a mail or a page. Empty when it has none, such as a scanned page.
pub fn yf_words_of_file(path: String) -> Result<String, YfError> {
    let data = std::fs::read(&path).map_err(|e| yfgo_core::Error::File(e.to_string()))?;
    Ok(files::text::words(&data, &path)?)
}
