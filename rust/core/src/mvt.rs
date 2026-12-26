//! Reads and writes one vector piece of the map (MVT 2): layers, features with their tags, and lines in degrees.
//! <https://github.com/mapbox/vector-tile-spec/tree/master/2.1>
use crate::area::format::{broken, put_varint, varint};
use crate::{Point, Result};
use std::f64::consts::PI;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Point,
    Line,
    Area,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Text(String),
    Number(f64),
    Bool(bool),
}

impl Value {
    pub fn text(&self) -> Option<&str> {
        match self {
            Value::Text(t) => Some(t),
            _ => None,
        }
    }
    pub fn number(&self) -> Option<f64> {
        match self {
            Value::Number(n) => Some(*n),
            Value::Text(t) => t.parse().ok(),
            Value::Bool(_) => None,
        }
    }
}

#[derive(Clone, Debug)]
pub struct Layer {
    pub name: String,
    /// How many steps the side of the piece has, nearly always 4096.
    pub extent: u32,
    pub features: Vec<Feature>,
    keys: Vec<String>,
    values: Vec<Value>,
}

#[derive(Clone, Debug)]
pub struct Feature {
    /// 0 where the maker gave none.
    pub id: u64,
    pub kind: Kind,
    /// Points: one list with all of them. Lines: one list each. Areas: rings, where the first point is not repeated.
    pub parts: Vec<Vec<Point>>,
    tags: Vec<(u32, u32)>,
}

impl Layer {
    /// The value of a tag of one of this layer's features.
    pub fn get<'a>(&'a self, f: &Feature, key: &str) -> Option<&'a Value> {
        f.tags
            .iter()
            .find(|t| self.keys.get(t.0 as usize).is_some_and(|k| k == key))
            .and_then(|t| self.values.get(t.1 as usize))
    }
    pub fn text<'a>(&'a self, f: &Feature, key: &str) -> Option<&'a str> {
        self.get(f, key)?.text()
    }
    pub fn number(&self, f: &Feature, key: &str) -> Option<f64> {
        self.get(f, key)?.number()
    }
    /// `true`, `1` and `"yes"` are yes.
    pub fn yes(&self, f: &Feature, key: &str) -> bool {
        match self.get(f, key) {
            Some(Value::Bool(b)) => *b,
            Some(Value::Number(n)) => *n != 0.0,
            Some(Value::Text(t)) => t == "yes" || t == "true",
            None => false,
        }
    }
    pub fn tags<'a>(&'a self, f: &'a Feature) -> impl Iterator<Item = (&'a str, &'a Value)> {
        f.tags
            .iter()
            .filter_map(|t| Some((self.keys.get(t.0 as usize)?.as_str(), self.values.get(t.1 as usize)?)))
    }
}

/// Walks through the fields of a message: number of the field, a number, or bytes.
struct Fields<'a> {
    b: &'a [u8],
    at: usize,
}

enum Field<'a> {
    Number(u64),
    Bytes(&'a [u8]),
}

impl<'a> Fields<'a> {
    fn new(b: &'a [u8]) -> Self {
        Self { b, at: 0 }
    }
    fn next(&mut self) -> Result<Option<(u64, Field<'a>)>> {
        if self.at >= self.b.len() {
            return Ok(None);
        }
        let key = varint(self.b, &mut self.at)?;
        let n = match key & 7 {
            0 => return Ok(Some((key >> 3, Field::Number(varint(self.b, &mut self.at)?)))),
            1 => 8,
            2 => usize::try_from(varint(self.b, &mut self.at)?).map_err(|_| broken("a field is too long"))?,
            5 => 4,
            _ => return Err(broken("a field of a kind that is not known")),
        };
        let end = self.at.checked_add(n).ok_or_else(|| broken("a field is too long"))?;
        let part = self
            .b
            .get(self.at..end)
            .ok_or_else(|| broken("the piece ends too early"))?;
        self.at = end;
        Ok(Some((key >> 3, Field::Bytes(part))))
    }
}

/// Reads a piece that is not packed any more. Only the layers in `only`, or all when it is empty.
pub fn read(plain: &[u8], z: u8, x: u32, y: u32, only: &[&str]) -> Result<Vec<Layer>> {
    let mut out = vec![];
    let mut fields = Fields::new(plain);
    while let Some(f) = fields.next()? {
        if let (3, Field::Bytes(b)) = f {
            if let Some(l) = layer(b, z, x, y, only)? {
                out.push(l);
            }
        }
    }
    Ok(out)
}

fn string(b: &[u8]) -> String {
    String::from_utf8_lossy(b).into_owned()
}

fn layer(b: &[u8], z: u8, x: u32, y: u32, only: &[&str]) -> Result<Option<Layer>> {
    let mut l = Layer {
        name: String::new(),
        extent: 4096,
        features: vec![],
        keys: vec![],
        values: vec![],
    };
    let mut raw = vec![];
    let mut fields = Fields::new(b);
    while let Some(f) = fields.next()? {
        match f {
            (1, Field::Bytes(b)) => {
                l.name = string(b);
                if !only.is_empty() && !only.contains(&l.name.as_str()) {
                    return Ok(None);
                }
            }
            (2, Field::Bytes(b)) => raw.push(b),
            (3, Field::Bytes(b)) => l.keys.push(string(b)),
            (4, Field::Bytes(b)) => l.values.push(value(b)?),
            (5, Field::Number(n)) => l.extent = (n as u32).max(1),
            _ => {}
        }
    }
    // The name may come after the features.
    if !only.is_empty() && !only.contains(&l.name.as_str()) {
        return Ok(None);
    }
    let place = Place::new(z, x, y, l.extent);
    l.features.reserve(raw.len());
    for f in raw {
        if let Some(f) = feature(f, &place)? {
            l.features.push(f);
        }
    }
    Ok(Some(l))
}

fn value(b: &[u8]) -> Result<Value> {
    let mut fields = Fields::new(b);
    let mut v = Value::Bool(false);
    while let Some(f) = fields.next()? {
        v = match f {
            (1, Field::Bytes(b)) => Value::Text(string(b)),
            (2, Field::Bytes(b)) => Value::Number(b.try_into().map_or(0.0, f32::from_le_bytes) as f64),
            (3, Field::Bytes(b)) => Value::Number(b.try_into().map_or(0.0, f64::from_le_bytes)),
            (4, Field::Number(n)) => Value::Number(n as i64 as f64),
            (5, Field::Number(n)) => Value::Number(n as f64),
            (6, Field::Number(n)) => Value::Number(unzig(n) as f64),
            (7, Field::Number(n)) => Value::Bool(n != 0),
            _ => continue,
        };
    }
    Ok(v)
}

fn unzig(n: u64) -> i64 {
    (n >> 1) as i64 ^ -((n & 1) as i64)
}

fn zig(n: i64) -> u64 {
    ((n << 1) ^ (n >> 63)) as u64
}

/// Turns steps inside a piece into degrees.
struct Place {
    x: f64,
    y: f64,
    step: f64,
}

impl Place {
    fn new(z: u8, x: u32, y: u32, extent: u32) -> Self {
        let n = 2f64.powi(z as i32);
        Self {
            x: x as f64 / n,
            y: y as f64 / n,
            step: 1.0 / (n * extent as f64),
        }
    }
    fn at(&self, x: i64, y: i64) -> Point {
        unworld((self.x + x as f64 * self.step, self.y + y as f64 * self.step))
    }
}

/// From degrees to the flat world of the map, 0 to 1 from west to east and from north to south.
pub fn world(p: Point) -> (f64, f64) {
    let la = p.1.clamp(-85.051_128, 85.051_128).to_radians();
    ((p.0 + 180.0) / 360.0, (1.0 - la.tan().asinh() / PI) / 2.0)
}

pub fn unworld(w: (f64, f64)) -> Point {
    (w.0 * 360.0 - 180.0, (PI * (1.0 - 2.0 * w.1)).sinh().atan().to_degrees())
}

/// The piece of a zoom that a point is in.
pub fn piece(z: u8, p: Point) -> (u32, u32) {
    let (x, y) = world(p);
    let n = 2f64.powi(z as i32);
    let f = |v: f64| ((v * n).floor().max(0.0) as u32).min((1u32 << z) - 1);
    (f(x), f(y))
}

fn feature(b: &[u8], place: &Place) -> Result<Option<Feature>> {
    let (mut id, mut kind, mut tags, mut shape) = (0, None, vec![], &[][..]);
    let mut fields = Fields::new(b);
    while let Some(f) = fields.next()? {
        match f {
            (1, Field::Number(n)) => id = n,
            (2, Field::Bytes(b)) => {
                let mut at = 0;
                while at < b.len() {
                    let k = varint(b, &mut at)? as u32;
                    if at < b.len() {
                        tags.push((k, varint(b, &mut at)? as u32));
                    }
                }
            }
            (3, Field::Number(n)) => {
                kind = match n {
                    1 => Some(Kind::Point),
                    2 => Some(Kind::Line),
                    3 => Some(Kind::Area),
                    _ => None,
                }
            }
            (4, Field::Bytes(b)) => shape = b,
            _ => {}
        }
    }
    let Some(kind) = kind else { return Ok(None) };
    Ok(Some(Feature {
        id,
        kind,
        parts: lines(shape, place)?,
        tags,
    }))
}

fn lines(b: &[u8], place: &Place) -> Result<Vec<Vec<Point>>> {
    let (mut out, mut line): (Vec<Vec<Point>>, Vec<Point>) = (vec![], vec![]);
    let (mut at, mut x, mut y) = (0, 0i64, 0i64);
    while at < b.len() {
        let c = varint(b, &mut at)?;
        let (what, n) = (c & 7, c >> 3);
        match what {
            1 | 2 => {
                // A move starts a new line, but many points in one move are one list.
                if what == 1 && !line.is_empty() {
                    out.push(std::mem::take(&mut line));
                }
                for _ in 0..n {
                    x = x.wrapping_add(unzig(varint(b, &mut at)?));
                    y = y.wrapping_add(unzig(varint(b, &mut at)?));
                    line.push(place.at(x, y));
                }
            }
            7 => {
                if !line.is_empty() {
                    out.push(std::mem::take(&mut line));
                }
            }
            _ => return Err(broken("a line has a step that is not known")),
        }
    }
    if !line.is_empty() {
        out.push(line);
    }
    Ok(out)
}

/// Makes a piece from features. What is outside the piece is written too: cut it before when that matters.
#[derive(Default)]
pub struct Maker {
    layers: Vec<(String, Layer, Vec<u8>)>,
    /// Where a word is in the list of a layer: thousands of names would be searched again and again.
    known: std::collections::HashMap<(usize, bool, String), usize>,
}

impl Maker {
    pub fn new() -> Self {
        Self::default()
    }

    #[allow(clippy::too_many_arguments)]
    pub fn put(
        &mut self,
        layer: &str,
        id: u64,
        kind: Kind,
        parts: &[Vec<Point>],
        tags: &[(&str, Value)],
        (z, x, y): (u8, u32, u32),
    ) {
        let at = match self.layers.iter().position(|l| l.0 == layer) {
            Some(i) => i,
            None => {
                let l = Layer {
                    name: layer.into(),
                    extent: 4096,
                    features: vec![],
                    keys: vec![],
                    values: vec![],
                };
                self.layers.push((layer.into(), l, vec![]));
                self.layers.len() - 1
            }
        };
        let (_, l, raw) = &mut self.layers[at];
        let mut f = vec![];
        if id > 0 {
            put_varint(&mut f, 1 << 3);
            put_varint(&mut f, id);
        }
        let mut t = vec![];
        for (k, v) in tags {
            let key = *self.known.entry((at, true, k.to_string())).or_insert_with(|| {
                l.keys.push(k.to_string());
                l.keys.len() - 1
            });
            let value = *self.known.entry((at, false, format!("{v:?}"))).or_insert_with(|| {
                l.values.push(v.clone());
                l.values.len() - 1
            });
            put_varint(&mut t, key as u64);
            put_varint(&mut t, value as u64);
        }
        bytes(&mut f, 2, &t);
        put_varint(&mut f, 3 << 3);
        put_varint(&mut f, kind as u64 + 1);
        let n = 2f64.powi(z as i32) * 4096.0;
        let step = |p: Point| {
            let w = world(p);
            (
                (w.0 * n).round() as i64 - x as i64 * 4096,
                (w.1 * n).round() as i64 - y as i64 * 4096,
            )
        };
        let (mut g, mut last) = (vec![], (0, 0));
        let mut go = |g: &mut Vec<u8>, p: Point| {
            let s = step(p);
            put_varint(g, zig(s.0 - last.0));
            put_varint(g, zig(s.1 - last.1));
            last = s;
        };
        for part in parts.iter().filter(|p| !p.is_empty()) {
            if kind == Kind::Point {
                put_varint(&mut g, (part.len() as u64) << 3 | 1);
                part.iter().for_each(|&p| go(&mut g, p));
                continue;
            }
            put_varint(&mut g, 1 << 3 | 1);
            go(&mut g, part[0]);
            put_varint(&mut g, (part.len() as u64 - 1) << 3 | 2);
            part[1..].iter().for_each(|&p| go(&mut g, p));
            if kind == Kind::Area {
                put_varint(&mut g, 1 << 3 | 7);
            }
        }
        bytes(&mut f, 4, &g);
        bytes(raw, 2, &f);
    }

    pub fn finish(self) -> Vec<u8> {
        let mut out = vec![];
        for (name, l, raw) in self.layers {
            let mut b = vec![];
            bytes(&mut b, 1, name.as_bytes());
            b.extend(raw);
            for k in &l.keys {
                bytes(&mut b, 3, k.as_bytes());
            }
            for v in &l.values {
                let mut t = vec![];
                match v {
                    Value::Text(s) => bytes(&mut t, 1, s.as_bytes()),
                    Value::Number(n) => {
                        put_varint(&mut t, 3 << 3 | 1);
                        t.extend(n.to_le_bytes());
                    }
                    Value::Bool(b) => t.extend([7 << 3, *b as u8]),
                }
                bytes(&mut b, 4, &t);
            }
            put_varint(&mut b, 5 << 3);
            put_varint(&mut b, l.extent as u64);
            b.extend([15 << 3, 2]);
            bytes(&mut out, 3, &b);
        }
        out
    }
}

fn bytes(b: &mut Vec<u8>, field: u64, what: &[u8]) {
    put_varint(b, field << 3 | 2);
    put_varint(b, what.len() as u64);
    b.extend(what);
}

/// Adds `name:yf` to everything whose name nobody has written in Latin letters: the name, letter by letter. The rest of the
/// piece stays byte for byte as it was. `language`: names in it count as written already. `at`: which piece it is.
pub fn with_latin(plain: &[u8], language: &str, at: (u8, u32, u32)) -> Result<Vec<u8>> {
    let (own, japan) = (format!("name:{language}"), in_japan(at));
    let mut out = Vec::with_capacity(plain.len() + plain.len() / 16);
    let mut fields = Fields::new(plain);
    let mut some = false;
    while let Some(f) = fields.next()? {
        match f {
            (3, Field::Bytes(b)) => match latin_layer(b, &own, japan)? {
                Some(l) => {
                    some = true;
                    bytes(&mut out, 3, &l);
                }
                None => bytes(&mut out, 3, b),
            },
            (n, Field::Bytes(b)) => bytes(&mut out, n, b),
            (n, Field::Number(v)) => {
                put_varint(&mut out, n << 3);
                put_varint(&mut out, v);
            }
        }
    }
    Ok(if some { out } else { plain.to_vec() })
}

/// Whether a piece lies in Japan. There the signs that came from China have other sounds, several each, and only who knows the name
/// knows which. The box leaves China and Russia out. Korea is partly in it, where names have
/// letters of their own. Shown from far, a piece is in many countries.
fn in_japan((z, x, y): (u8, u32, u32)) -> bool {
    let n = 2f64.powi(z as i32);
    let (lon, lat) = unworld(((x as f64 + 0.5) / n, (y as f64 + 0.5) / n));
    z >= 6
        && (123.0..154.0).contains(&lon)
        && (24.0..46.0).contains(&lat)
        && (lat < 41.6 || lon > 137.0)
        && (lon > 129.0 || lat < 35.0)
}

fn latin_layer(b: &[u8], own: &str, japan: bool) -> Result<Option<Vec<u8>>> {
    let (mut keys, mut values, mut fields) = (vec![], vec![], Fields::new(b));
    while let Some(f) = fields.next()? {
        match f {
            (3, Field::Bytes(b)) => keys.push(b),
            (4, Field::Bytes(b)) => values.push(b),
            _ => {}
        }
    }
    let at = |k: &str| keys.iter().position(|x| *x == k.as_bytes()).map(|i| i as u64);
    let Some(name) = at("name") else { return Ok(None) };
    let known = [at("name:en"), at(own)];
    // What each name becomes, None where it is Latin already.
    let mut made: std::collections::HashMap<u64, Option<u64>> = Default::default();
    let (mut new, mut out, mut some) = (vec![], vec![], false);
    let (key, first) = (keys.len() as u64, values.len() as u64);
    let mut fields = Fields::new(b);
    while let Some(f) = fields.next()? {
        match f {
            (2, Field::Bytes(raw)) => {
                let (mut f, mut parts) = (vec![], Fields::new(raw));
                while let Some(p) = parts.next()? {
                    match p {
                        (2, Field::Bytes(t)) => {
                            let (mut at, mut value, mut has) = (0, None, false);
                            while at < t.len() {
                                let k = varint(t, &mut at)?;
                                let v = varint(t, &mut at)?;
                                if k == name {
                                    value = Some(v);
                                }
                                has |= known.contains(&Some(k));
                            }
                            let mut t = t.to_vec();
                            if let (Some(v), false) = (value, has) {
                                let made = made.entry(v).or_insert_with(|| {
                                    let text = crate::search::words::plain(&value_of(values.get(v as usize)?)?);
                                    if !crate::search::words::is_foreign(&text) || japan && text.chars().any(is_han) {
                                        return None;
                                    }
                                    new.push(titled(&crate::search::words::latin(&text)));
                                    Some(first + new.len() as u64 - 1)
                                });
                                if let Some(v) = made {
                                    put_varint(&mut t, key);
                                    put_varint(&mut t, *v);
                                    some = true;
                                }
                            }
                            bytes(&mut f, 2, &t);
                        }
                        (n, Field::Bytes(b)) => bytes(&mut f, n, b),
                        (n, Field::Number(v)) => {
                            put_varint(&mut f, n << 3);
                            put_varint(&mut f, v);
                        }
                    }
                }
                bytes(&mut out, 2, &f);
            }
            (n, Field::Bytes(b)) => bytes(&mut out, n, b),
            (n, Field::Number(v)) => {
                put_varint(&mut out, n << 3);
                put_varint(&mut out, v);
            }
        }
    }
    if !some {
        return Ok(None);
    }
    bytes(&mut out, 3, b"name:yf");
    for t in new {
        let mut v = vec![];
        bytes(&mut v, 1, t.as_bytes());
        bytes(&mut out, 4, &v);
    }
    Ok(Some(out))
}

fn is_han(c: char) -> bool {
    matches!(c as u32, 0x3400..=0x9fff | 0xf900..=0xfaff | 0x20000..=0x323af)
}

fn value_of(b: &[u8]) -> Option<String> {
    match value(b).ok()? {
        Value::Text(t) => Some(t),
        _ => None,
    }
}

/// `janpath road` as `Janpath Road`.
fn titled(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut start = true;
    for c in s.chars() {
        match start {
            true => out.extend(c.to_uppercase()),
            false => out.push(c),
        }
        start = !c.is_alphanumeric() && c != '\'';
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{file, Dice};
    use crate::tiles::Tiles;

    #[test]
    fn a_real_piece_of_delhi_has_its_streets_and_places() {
        let t = Tiles::open(&[file("cp.pmtiles")]).unwrap();
        let (x, y) = piece(15, (77.2167, 28.6315));
        let l = read(&t.get(15, x, y).unwrap(), 15, x, y, &[]).unwrap();
        let roads = l.iter().find(|l| l.name == "roads").unwrap();
        assert!(roads.features.len() > 20);
        let named = roads
            .features
            .iter()
            .find(|f| roads.text(f, "name").is_some_and(|n| n.contains("Connaught")))
            .unwrap();
        assert_eq!(named.kind, Kind::Line);
        for p in named.parts.iter().flatten() {
            assert!((p.0 - 77.2167).abs() < 0.02 && (p.1 - 28.6315).abs() < 0.02, "{p:?}");
        }
        assert!(l
            .iter()
            .any(|l| l.name == "pois" && l.features.iter().any(|f| f.kind == Kind::Point)));
    }

    #[test]
    fn what_is_written_is_read_again() {
        let mut m = Maker::new();
        let at = (14, 11706, 6831);
        let line = vec![(77.21, 28.63), (77.2101, 28.6305), (77.2109, 28.6301)];
        let tags = [
            ("name", Value::Text("Janpath जनपथ".into())),
            ("lanes", Value::Number(4.0)),
            ("lit", Value::Bool(true)),
        ];
        m.put("roads", 9, Kind::Line, std::slice::from_ref(&line), &tags, at);
        m.put("roads", 0, Kind::Area, &[line.clone(), line.clone()], &tags[..1], at);
        m.put("pois", 3, Kind::Point, std::slice::from_ref(&line), &[], at);
        let l = read(&m.finish(), at.0, at.1, at.2, &[]).unwrap();
        assert_eq!(l.len(), 2);
        let f = &l[0].features[0];
        assert_eq!((f.id, f.kind), (9, Kind::Line));
        assert_eq!(l[0].text(f, "name"), Some("Janpath जनपथ"));
        assert!(l[0].yes(f, "lit") && l[0].number(f, "lanes") == Some(4.0));
        assert_eq!(l[0].tags(f).count(), 3);
        assert_eq!(l[0].features[1].parts.len(), 2);
        assert_eq!(l[1].features[0].parts[0].len(), 3);
        for (a, b) in f.parts[0].iter().zip(&line) {
            assert!(crate::metres(*a, *b) < 0.5);
        }
    }

    #[test]
    fn names_that_nobody_can_read_get_latin_letters() {
        let at = (14, 11706, 6831);
        let p = [vec![(77.21, 28.63)]];
        let mut m = Maker::new();
        let text = |t: &str| Value::Text(t.into());
        m.put(
            "pois",
            1,
            Kind::Point,
            &p,
            &[("name", text("जनपथ")), ("kind", text("bus_stop"))],
            at,
        );
        m.put(
            "pois",
            2,
            Kind::Point,
            &p,
            &[("name", text("लाल क़िला")), ("name:en", text("Red Fort"))],
            at,
        );
        m.put("pois", 3, Kind::Point, &p, &[("name", text("Janpath"))], at);
        m.put("water", 4, Kind::Point, &p, &[("name", text("Yamuna"))], at);
        let plain = m.finish();
        let made = with_latin(&plain, "de", at).unwrap();
        let l = read(&made, at.0, at.1, at.2, &[]).unwrap();
        let f = |i: usize| l[0].text(&l[0].features[i], "name:yf").map(String::from);
        assert_eq!(f(0).unwrap().to_lowercase().chars().next(), Some('j'), "{:?}", f(0));
        assert!(f(0).unwrap().chars().next().unwrap().is_uppercase());
        assert_eq!((f(1), f(2)), (None, None));
        assert_eq!(l[0].text(&l[0].features[0], "name"), Some("जनपथ"));
        // The signs of China have one sound there. In Japan nobody can say it without knowing the name, so it stays as it is written.
        let signs = |at: Point, name: &str| {
            let (x, y) = piece(14, at);
            let mut m = Maker::new();
            let tags = [("name", Value::Text(name.into()))];
            m.put("pois", 1, Kind::Point, &[vec![at]], &tags, (14, x, y));
            let made = with_latin(&m.finish(), "en", (14, x, y)).unwrap();
            let l = read(&made, 14, x, y, &[]).unwrap();
            l[0].text(&l[0].features[0], "name:yf").map(String::from)
        };
        for city in [
            (139.7005, 35.6595),
            (130.40, 33.59),
            (127.68, 26.21),
            (141.35, 43.06),
            (129.29, 34.20),
        ] {
            assert_eq!(signs(city, "稲荷橋広場"), None, "{city:?}");
            assert_eq!(
                signs(city, "スターバックス").as_deref(),
                Some("Sutabakkusu"),
                "{city:?}"
            );
        }
        for city in [
            (121.47, 31.23),
            (121.56, 25.04),
            (116.40, 39.90),
            (124.39, 40.12),
            (131.89, 43.12),
        ] {
            assert_eq!(signs(city, "人民广场").as_deref(), Some("Renminguangchang"), "{city:?}");
        }
        // A real piece where every name can be read stays as it was.
        let mut m = Maker::new();
        m.put("pois", 3, Kind::Point, &p, &[("name", text("Janpath"))], at);
        let b = m.finish();
        assert_eq!(with_latin(&b, "en", at).unwrap(), b);
        let t = Tiles::open(&[file("cp.pmtiles")]).unwrap();
        let b = t.get(14, 11706, 6831).unwrap();
        let start = std::time::Instant::now();
        let made = with_latin(&b, "en", (14, 11706, 6831)).unwrap();
        assert!(start.elapsed().as_millis() < 300);
        let (a, c) = (
            read(&b, 14, 11706, 6831, &[]).unwrap(),
            read(&made, 14, 11706, 6831, &[]).unwrap(),
        );
        assert_eq!(a.len(), c.len());
        for (a, c) in a.iter().zip(&c) {
            assert_eq!(a.features.len(), c.features.len());
            assert!(a
                .features
                .iter()
                .zip(&c.features)
                .all(|(a, c)| a.parts == c.parts && a.id == c.id));
        }
    }

    #[test]
    fn only_the_wanted_layers_are_read() {
        let t = Tiles::open(&[file("cp.pmtiles")]).unwrap();
        let (x, y) = piece(15, (77.2167, 28.6315));
        let l = read(&t.get(15, x, y).unwrap(), 15, x, y, &["places", "roads"]).unwrap();
        assert!(l.iter().all(|l| l.name == "places" || l.name == "roads") && !l.is_empty());
    }

    #[test]
    fn nonsense_is_an_error_and_no_crash() {
        let t = Tiles::open(&[file("cp.pmtiles")]).unwrap();
        let (x, y) = piece(15, (77.2167, 28.6315));
        let good = t.get(15, x, y).unwrap();
        let mut r = Dice(4);
        for _ in 0..300 {
            let mut b = good.clone();
            for _ in 0..3 {
                let i = r.below(b.len() as u64) as usize;
                b[i] = r.next() as u8;
            }
            b.truncate(r.below(b.len() as u64 + 1) as usize);
            let _ = read(&b, 15, x, y, &[]);
        }
        assert!(read(&[26, 255, 255, 255, 255, 15], 1, 0, 0, &[]).is_err());
    }
}
