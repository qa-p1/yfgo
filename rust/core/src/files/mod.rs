//! Files with tracks, routes and places: GPX, KML, KMZ, GeoJSON, TCX and FIT. Each is read into a [`Layer`] and written
//! from one. A file comes from anywhere, so nothing in it is trusted: sizes have limits, names never become paths.
pub mod fit;
pub mod json;
pub mod kml;
pub mod text;
pub mod tracks;
pub mod xml;
pub mod zip;

use crate::{Error, Point, Result};

/// No file is read that has more points than this. A year of walking with a point each second has fewer.
pub const MOST_POINTS: usize = 12_000_000;
/// What a packed file may be when it is unpacked.
pub const MOST_BYTES: u64 = 1 << 30;
/// Names and texts are cut here.
const MOST_TEXT: usize = 20_000;

/// One place with a name.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Mark {
    pub at: Point,
    pub name: String,
    pub text: String,
    /// `#RRGGBB`, or empty.
    pub color: String,
    /// A word for the sign, as the file has it: `Campground`, `summit`.
    pub sign: String,
    /// Metres above the sea.
    pub height: Option<f32>,
    /// Unix seconds.
    pub when: Option<i64>,
    pub link: String,
}

/// One point of a line.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Step {
    pub at: Point,
    /// Metres above the sea. `NAN` when nobody measured it.
    pub height: f32,
    /// Unix seconds, 0 when it is not known.
    pub when: i64,
    /// Beats in a minute, 0 when it is not known.
    pub heart: u8,
    /// Turns of the pedals in a minute, 0 when it is not known.
    pub cadence: u8,
    /// Watts, 0 when it is not known.
    pub power: u16,
}

impl Step {
    pub fn new(at: Point) -> Self {
        Self {
            at,
            height: f32::NAN,
            ..Self::default()
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Line {
    pub name: String,
    pub text: String,
    pub color: String,
    /// `true`: a plan to follow. `false`: where somebody was.
    pub is_plan: bool,
    /// Parts with a break between them.
    pub parts: Vec<Vec<Step>>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Area {
    pub name: String,
    pub text: String,
    pub color: String,
    /// The outer line, then holes.
    pub rings: Vec<Vec<Point>>,
}

/// Everything in a file.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Layer {
    pub name: String,
    pub marks: Vec<Mark>,
    pub lines: Vec<Line>,
    pub areas: Vec<Area>,
}

impl Layer {
    pub fn is_empty(&self) -> bool {
        self.marks.is_empty() && self.lines.is_empty() && self.areas.is_empty()
    }

    pub fn points(&self) -> usize {
        let steps: usize = self.lines.iter().flat_map(|l| &l.parts).map(Vec::len).sum();
        let edges: usize = self.areas.iter().flat_map(|a| &a.rings).map(Vec::len).sum();
        self.marks.len() + steps + edges
    }

    fn has_times(&self) -> bool {
        self.lines.iter().flat_map(|l| &l.parts).flatten().any(|s| s.when != 0)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Form {
    Gpx,
    Kml,
    Kmz,
    GeoJson,
    Tcx,
    Fit,
}

impl Form {
    pub const ALL: [Form; 6] = [Form::Gpx, Form::Kml, Form::Kmz, Form::GeoJson, Form::Tcx, Form::Fit];

    /// The end of a file name.
    pub fn end(self) -> &'static str {
        match self {
            Form::Gpx => "gpx",
            Form::Kml => "kml",
            Form::Kmz => "kmz",
            Form::GeoJson => "geojson",
            Form::Tcx => "tcx",
            Form::Fit => "fit",
        }
    }

    /// What a file is, by its first bytes. Its name may say anything.
    pub fn of(data: &[u8]) -> Option<Self> {
        if data.starts_with(b"PK\x03\x04") {
            return Some(Form::Kmz);
        }
        if data.get(8..12) == Some(b".FIT") {
            return Some(Form::Fit);
        }
        let front = &data[..data.len().min(4096)];
        let text = xml::text_of(front);
        let t = text.trim_start_matches('\u{feff}').trim_start();
        if t.starts_with(['{', '[']) {
            return Some(Form::GeoJson);
        }
        // The first tag that is no remark says it.
        let tag = t
            .split('<')
            .skip(1)
            .filter(|p| !p.starts_with(['?', '!']))
            .filter_map(|p| p.split([' ', '>', '\n', '\r', '\t', '/']).next())
            .map(|p| p.rsplit(':').next().unwrap_or(p).to_lowercase())
            .next()?;
        match tag.as_str() {
            "gpx" => Some(Form::Gpx),
            "kml" | "document" | "placemark" | "folder" => Some(Form::Kml),
            "trainingcenterdatabase" => Some(Form::Tcx),
            _ => None,
        }
    }
}

/// What a line is, in numbers.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Numbers {
    pub points: usize,
    pub metres: f64,
    /// Metres up and down. A step of less than 5 m is the shaking of the measuring and does not count.
    pub up: f64,
    pub down: f64,
    pub lowest: Option<f32>,
    pub highest: Option<f32>,
    /// First and last moment, 0 when they are not known.
    pub from: i64,
    pub to: i64,
    /// Seconds in which it moved faster than 0.3 m/s.
    pub moving: i64,
}

impl Line {
    pub fn numbers(&self) -> Numbers {
        let mut n = Numbers::default();
        for p in &self.parts {
            n.points += p.len();
            let mut at: Option<f32> = None;
            for s in p.iter().filter(|s| s.height.is_finite()) {
                n.lowest = Some(n.lowest.map_or(s.height, |l| l.min(s.height)));
                n.highest = Some(n.highest.map_or(s.height, |l| l.max(s.height)));
                let last = *at.get_or_insert(s.height);
                if (s.height - last).abs() >= 5.0 {
                    if s.height > last {
                        n.up += (s.height - last) as f64;
                    } else {
                        n.down += (last - s.height) as f64;
                    }
                    at = Some(s.height);
                }
            }
            for w in p.windows(2) {
                let m = crate::metres(w[0].at, w[1].at);
                n.metres += m;
                if w[0].when != 0 && w[1].when > w[0].when {
                    let t = w[1].when - w[0].when;
                    if m / t as f64 > 0.3 {
                        n.moving += t;
                    }
                }
            }
        }
        let mut times = self.parts.iter().flatten().map(|s| s.when).filter(|w| *w != 0);
        n.from = times.next().unwrap_or(0);
        n.to = times.next_back().unwrap_or(n.from);
        n
    }
}

fn broken(why: &str) -> Error {
    Error::Broken(why.into())
}

/// Reads a file. `name` is only used when the file has no name inside, and never as a path.
pub fn read(name: &str, data: &[u8]) -> Result<Layer> {
    let mut l = match Form::of(data).ok_or_else(|| broken("a file of a kind that is not known"))? {
        Form::Gpx => tracks::read_gpx(data)?,
        Form::Tcx => tracks::read_tcx(data)?,
        Form::Kml => kml::read(data)?,
        Form::Kmz => {
            let z = zip::Zip::open(data)?;
            // `doc.kml` by custom, or the first one in the upper folder.
            let mut names: Vec<&str> = z.names().filter(|n| n.to_lowercase().ends_with(".kml")).collect();
            names.sort_by_key(|n| (n.matches('/').count(), n.to_lowercase() != "doc.kml"));
            let first = names
                .first()
                .ok_or_else(|| Error::Nothing("no map in the file".into()))?;
            kml::read(&z.read(first, MOST_BYTES)?)?
        }
        Form::GeoJson => json::read(data)?,
        Form::Fit => fit::read(data)?,
    };
    tidy(&mut l);
    if l.is_empty() {
        return Err(Error::Nothing("the file has no places and no lines".into()));
    }
    if l.name.is_empty() {
        l.name = title(name);
    }
    Ok(l)
}

pub fn write(l: &Layer, form: Form) -> Result<Vec<u8>> {
    Ok(match form {
        Form::Gpx => tracks::write_gpx(l).into_bytes(),
        Form::Tcx => tracks::write_tcx(l).into_bytes(),
        Form::Kml => kml::write(l).into_bytes(),
        Form::Kmz => zip::write(&[("doc.kml", kml::write(l).into_bytes())])?,
        Form::GeoJson => json::write(l).into_bytes(),
        Form::Fit => fit::write(l),
    })
}

fn is_place(p: Point) -> bool {
    p.0.is_finite() && p.1.is_finite() && p.0.abs() <= 180.0 && p.1.abs() <= 90.0
}

/// Throws out what cannot be on a map, and cuts texts that are too long.
fn tidy(l: &mut Layer) {
    fn short(s: &mut String) {
        if s.len() > MOST_TEXT {
            let n = (0..=MOST_TEXT).rev().find(|i| s.is_char_boundary(*i)).unwrap_or(0);
            s.truncate(n);
        }
        let t = s.trim();
        if t.len() != s.len() {
            *s = t.to_owned();
        }
    }
    l.marks.retain(|m| is_place(m.at));
    for m in &mut l.marks {
        for s in [&mut m.name, &mut m.text, &mut m.color, &mut m.sign, &mut m.link] {
            short(s);
        }
        m.height = m.height.filter(|h| h.is_finite());
        // Only links to pages. Others could start something on the device.
        if !m.link.starts_with("http://") && !m.link.starts_with("https://") {
            m.link.clear();
        }
    }
    for w in &mut l.lines {
        short(&mut w.name);
        short(&mut w.text);
        for p in &mut w.parts {
            p.retain(|s| is_place(s.at));
            p.iter_mut()
                .filter(|s| s.height.is_infinite())
                .for_each(|s| s.height = f32::NAN);
        }
        w.parts.retain(|p| p.len() > 1);
    }
    l.lines.retain(|w| !w.parts.is_empty());
    for a in &mut l.areas {
        short(&mut a.name);
        short(&mut a.text);
        for r in &mut a.rings {
            r.retain(|p| is_place(*p));
            if r.len() > 1 && r.first() == r.last() {
                r.pop();
            }
        }
        // A broken outer line takes its holes with it.
        if a.rings.first().is_some_and(|r| r.len() < 3) {
            a.rings.clear();
        }
        a.rings.retain(|r| r.len() > 2);
    }
    l.areas.retain(|a| !a.rings.is_empty());
    short(&mut l.name);
}

/// The name of a file without folders, without its end and without signs that a system does not like.
pub fn title(name: &str) -> String {
    let last = name.rsplit(['/', '\\']).next().unwrap_or("");
    let stem = match last.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() && e.len() <= 7 => s,
        _ => last,
    };
    safe(stem)
}

/// A name that can be used for a file on every system: no folders, no signs with a meaning, not too long.
pub fn safe(name: &str) -> String {
    let s: String = name
        .chars()
        .map(|c| {
            if c.is_control() || r#"/\:*?"<>|"#.contains(c) {
                ' '
            } else {
                c
            }
        })
        .collect();
    let mut s = s.split_whitespace().collect::<Vec<_>>().join(" ");
    s = s.trim_matches(['.', ' ']).to_owned();
    while s.len() > 120 {
        s.pop();
    }
    let low = s.to_lowercase();
    // Names of machines in Windows.
    let machine = ["con", "prn", "aux", "nul"].contains(&low.as_str())
        || low.len() == 4 && (low.starts_with("com") || low.starts_with("lpt"));
    if s.is_empty() || machine {
        s.push_str(if s.is_empty() { "map" } else { " map" });
    }
    s
}

/// `2026-12-24T06:30:00Z`, also with a zone or with parts of a second.
pub(crate) fn read_time(s: &str) -> Option<i64> {
    let s = s.trim();
    let b = s.as_bytes();
    let n = |a: usize, e: usize| -> Option<i64> {
        let t = s.get(a..e)?;
        t.bytes().all(|c| c.is_ascii_digit()).then(|| t.parse().ok())?
    };
    let (y, m, d) = (n(0, 4)?, n(5, 7)?, n(8, 10)?);
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return None;
    }
    let mut t = crate::geo::days(y, m as u32, d as u32) * 86_400;
    if b.len() > 10 {
        t += n(11, 13)? * 3600 + n(14, 16)? * 60 + n(17, 19).unwrap_or(0);
        let rest = s.get(16..)?;
        if let Some(i) = rest.find(['+', '-']) {
            let z: String = rest[i + 1..].chars().filter(char::is_ascii_digit).collect();
            let h: i64 = z.get(..2)?.parse().ok()?;
            let m: i64 = z.get(2..4).and_then(|m| m.parse().ok()).unwrap_or(0);
            let off = h * 3600 + m * 60;
            t += if rest.as_bytes()[i] == b'+' { -off } else { off };
        }
    }
    Some(t)
}

pub(crate) fn write_time(t: i64) -> String {
    let (y, m, d) = crate::geo::date(t.div_euclid(86_400));
    let s = t.rem_euclid(86_400);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", s / 3600, s / 60 % 60, s % 60)
}

/// Counts points while a file is read, and stops one that has too many.
#[derive(Default)]
pub(crate) struct Count(usize);

impl Count {
    pub fn one(&mut self) -> Result<()> {
        self.0 += 1;
        if self.0 > MOST_POINTS {
            return Err(broken("the file has too many points"));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
