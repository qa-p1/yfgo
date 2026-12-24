//! GeoJSON, also the lists of saved places that Google gives out. Coordinates are read straight into points, so a large
//! file needs little more memory than its points.
use crate::files::{read_time, write_time, Area, Layer, Line, Mark, Step, MOST_POINTS};
use crate::{Error, Point, Result};
use serde::de::{Deserialize, Deserializer, IgnoredAny, MapAccess, SeqAccess, Visitor};
use serde_json::{json, Map, Value};
use std::fmt::Write;

/// Points in lists of any depth.
enum Nest {
    Point(Step),
    List(Vec<Nest>),
    /// The innermost list, flat, because nearly all memory goes here.
    Row(Vec<Step>),
    Nothing,
}

impl<'de> Deserialize<'de> for Nest {
    fn deserialize<D: Deserializer<'de>>(d: D) -> std::result::Result<Self, D::Error> {
        struct V;
        /// A number or a deeper list.
        enum One {
            Number(f64),
            Nest(Nest),
            Nothing,
        }
        impl<'de> Deserialize<'de> for One {
            fn deserialize<D: Deserializer<'de>>(d: D) -> std::result::Result<Self, D::Error> {
                struct W;
                impl<'de> Visitor<'de> for W {
                    type Value = One;
                    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                        f.write_str("a number or a list")
                    }
                    fn visit_f64<E>(self, v: f64) -> std::result::Result<One, E> {
                        Ok(One::Number(v))
                    }
                    fn visit_i64<E>(self, v: i64) -> std::result::Result<One, E> {
                        Ok(One::Number(v as f64))
                    }
                    fn visit_u64<E>(self, v: u64) -> std::result::Result<One, E> {
                        Ok(One::Number(v as f64))
                    }
                    fn visit_unit<E>(self) -> std::result::Result<One, E> {
                        Ok(One::Nothing)
                    }
                    fn visit_seq<A: SeqAccess<'de>>(self, a: A) -> std::result::Result<One, A::Error> {
                        V.visit_seq(a).map(One::Nest)
                    }
                }
                d.deserialize_any(W)
            }
        }
        impl<'de> Visitor<'de> for V {
            type Value = Nest;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("coordinates")
            }
            fn visit_unit<E>(self) -> std::result::Result<Nest, E> {
                Ok(Nest::Nothing)
            }
            fn visit_seq<A: SeqAccess<'de>>(self, mut a: A) -> std::result::Result<Nest, A::Error> {
                let mut n = [f64::NAN; 3];
                let mut i = 0;
                let (mut row, mut list) = (vec![], vec![]);
                while let Some(o) = a.next_element::<One>()? {
                    match o {
                        One::Number(v) => {
                            if let Some(x) = n.get_mut(i) {
                                *x = v;
                            }
                            i += 1;
                        }
                        One::Nest(Nest::Point(p)) => row.push(p),
                        One::Nest(x) => list.push(x),
                        One::Nothing => {}
                    }
                }
                Ok(if i >= 2 {
                    Nest::Point(Step {
                        height: n[2] as f32,
                        ..Step::new((n[0], n[1]))
                    })
                } else if !row.is_empty() {
                    Nest::Row(row)
                } else {
                    Nest::List(list)
                })
            }
        }
        d.deserialize_any(V)
    }
}

/// A shape, a feature or a list of them: all fields that any of these has.
#[derive(Default)]
struct Any {
    kind: String,
    coordinates: Option<Nest>,
    shapes: Vec<Any>,
    features: Vec<Any>,
    shape: Option<Box<Any>>,
    tags: Map<String, Value>,
    name: String,
}

impl<'de> Deserialize<'de> for Any {
    fn deserialize<D: Deserializer<'de>>(d: D) -> std::result::Result<Self, D::Error> {
        struct V;
        impl<'de> Visitor<'de> for V {
            type Value = Any;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("GeoJSON")
            }
            fn visit_unit<E>(self) -> std::result::Result<Any, E> {
                Ok(Any::default())
            }
            /// Some files are a plain list of features.
            fn visit_seq<A: SeqAccess<'de>>(self, mut a: A) -> std::result::Result<Any, A::Error> {
                let mut out = Any {
                    kind: "FeatureCollection".into(),
                    ..Any::default()
                };
                while let Some(f) = a.next_element()? {
                    out.features.push(f);
                }
                Ok(out)
            }
            fn visit_map<A: MapAccess<'de>>(self, mut a: A) -> std::result::Result<Any, A::Error> {
                let mut out = Any::default();
                while let Some(k) = a.next_key::<String>()? {
                    match k.as_str() {
                        "type" => {
                            if let Value::String(s) = a.next_value()? {
                                out.kind = s;
                            }
                        }
                        "coordinates" => out.coordinates = Some(a.next_value()?),
                        "geometries" => out.shapes = a.next_value::<Option<_>>()?.unwrap_or_default(),
                        "features" => out.features = a.next_value::<Option<_>>()?.unwrap_or_default(),
                        "geometry" => out.shape = a.next_value()?,
                        "properties" => {
                            if let Value::Object(m) = a.next_value()? {
                                out.tags = m;
                            }
                        }
                        "name" => {
                            if let Value::String(s) = a.next_value()? {
                                out.name = s;
                            }
                        }
                        _ => {
                            a.next_value::<IgnoredAny>()?;
                        }
                    }
                }
                Ok(out)
            }
        }
        d.deserialize_any(V)
    }
}

/// The first of some keys that has a text. `location.name` goes into another object.
fn text(t: &Map<String, Value>, keys: &[&str]) -> String {
    for k in keys {
        let mut v: Option<&Value> = None;
        for (i, p) in k.split('.').enumerate() {
            v = if i == 0 { t.get(p) } else { v.and_then(|v| v.get(p)) };
        }
        match v {
            Some(Value::String(s)) if !s.trim().is_empty() => return s.clone(),
            Some(Value::Number(n)) => return n.to_string(),
            _ => {}
        }
    }
    String::new()
}

fn color(s: String) -> String {
    let s = s.trim().to_lowercase();
    let good = |s: &str| s.bytes().all(|b| b.is_ascii_hexdigit());
    match s.strip_prefix('#') {
        Some(h) if h.len() == 6 && good(h) => s,
        Some(h) if h.len() == 3 && good(h) => {
            let mut out = String::from("#");
            h.chars().for_each(|c| out.extend([c, c]));
            out
        }
        _ => String::new(),
    }
}

fn rings(n: Nest) -> Vec<Vec<Point>> {
    let flat = |r: Vec<Step>| r.into_iter().map(|s| s.at).collect();
    match n {
        Nest::Row(r) => vec![flat(r)],
        Nest::List(l) => l
            .into_iter()
            .filter_map(|n| match n {
                Nest::Row(r) => Some(flat(r)),
                _ => None,
            })
            .collect(),
        _ => vec![],
    }
}

fn shape(g: Any, t: &Map<String, Value>, l: &mut Layer) {
    let name = text(
        t,
        &[
            "name",
            "title",
            "Title",
            "Name",
            "location.name",
            "Location.Business Name",
            "ref",
        ],
    );
    let about = text(
        t,
        &[
            "desc",
            "description",
            "text",
            "Comment",
            "note",
            "location.address",
            "Location.Address",
            "address",
        ],
    );
    let line_color = || color(text(t, &["stroke", "color"]));
    let mut line = |parts: Vec<Vec<Step>>| {
        l.lines.push(Line {
            name: name.clone(),
            text: about.clone(),
            color: line_color(),
            is_plan: parts.iter().flatten().all(|s| s.when == 0),
            parts,
        })
    };
    match (g.kind.as_str(), g.coordinates) {
        ("Point", Some(Nest::Point(p))) => l.marks.push(mark(p, &name, &about, t)),
        ("MultiPoint", Some(Nest::Row(r))) => {
            r.into_iter().for_each(|p| l.marks.push(mark(p, &name, &about, t)));
        }
        ("LineString", Some(Nest::Row(mut r))) => {
            // Times beside the points, as some programs write them.
            let times = t.get("coordTimes").or_else(|| t.get("times")).and_then(Value::as_array);
            if let Some(w) = times.filter(|w| w.len() == r.len()) {
                for (s, w) in r.iter_mut().zip(w) {
                    s.when = w.as_str().and_then(read_time).unwrap_or(0);
                }
            }
            line(vec![r]);
        }
        ("MultiLineString", Some(Nest::List(m))) => line(
            m.into_iter()
                .filter_map(|n| match n {
                    Nest::Row(r) => Some(r),
                    _ => None,
                })
                .collect(),
        ),
        ("Polygon" | "MultiPolygon", Some(n)) => {
            let all = match n {
                Nest::List(m) if g.kind == "MultiPolygon" => m.into_iter().map(rings).collect(),
                n => vec![rings(n)],
            };
            for rings in all {
                l.areas.push(Area {
                    name: name.clone(),
                    text: about.clone(),
                    color: color(text(t, &["fill", "stroke", "color"])),
                    rings,
                });
            }
        }
        ("GeometryCollection", _) => g.shapes.into_iter().for_each(|s| shape(s, t, l)),
        _ => {}
    }
}

fn mark(p: Step, name: &str, about: &str, t: &Map<String, Value>) -> Mark {
    Mark {
        at: p.at,
        name: name.into(),
        text: about.into(),
        color: color(text(t, &["marker-color", "color"])),
        sign: text(t, &["marker-symbol", "sym", "icon"]),
        height: Some(p.height)
            .filter(|h| h.is_finite())
            .or_else(|| text(t, &["ele"]).parse().ok()),
        when: read_time(&text(t, &["time", "date", "Published"])),
        link: text(t, &["link", "url", "website", "google_maps_url", "Google Maps URL"]),
    }
}

fn add(a: Any, l: &mut Layer) {
    if l.name.is_empty() {
        l.name = a.name.clone();
    }
    match a.kind.as_str() {
        "FeatureCollection" => a.features.into_iter().for_each(|f| add(f, l)),
        "Feature" => {
            if let Some(g) = a.shape {
                shape(*g, &a.tags, l);
            }
        }
        _ => shape(a, &Map::new(), l),
    }
}

pub fn read(data: &[u8]) -> Result<Layer> {
    // Two brackets and two numbers are the least that a point takes.
    if data.len() / 5 > MOST_POINTS * 16 {
        return Err(crate::files::broken("the file is too large"));
    }
    let text = crate::files::xml::text_of(data);
    let a: Any = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| Error::Broken(e.to_string()))?;
    let mut l = Layer::default();
    add(a, &mut l);
    if l.points() > MOST_POINTS {
        return Err(crate::files::broken("the file has too many points"));
    }
    Ok(l)
}

fn point(s: &mut String, p: &Step) {
    let _ = write!(s, "[{:.7},{:.7}", p.at.0, p.at.1);
    if p.height.is_finite() {
        let _ = write!(s, ",{:.1}", p.height);
    }
    s.push(']');
}

fn list<T>(s: &mut String, l: &[T], one: &dyn Fn(&mut String, &T)) {
    s.push('[');
    for (i, x) in l.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        one(s, x);
    }
    s.push(']');
}

pub fn write(l: &Layer) -> String {
    let mut s = format!(
        "{{\"type\":\"FeatureCollection\",\"name\":{},\"features\":[",
        json!(l.name)
    );
    let mut first = true;
    let mut feature = |s: &mut String, tags: Vec<(&str, Value)>, kind: &str, shape: &dyn Fn(&mut String)| {
        if !std::mem::take(&mut first) {
            s.push(',');
        }
        let empty = |v: &Value| v.is_null() || v.as_str().is_some_and(str::is_empty);
        let tags: Map<String, Value> = tags
            .into_iter()
            .filter(|t| !empty(&t.1))
            .map(|(k, v)| (k.into(), v))
            .collect();
        let _ = write!(
            s,
            "\n{{\"type\":\"Feature\",\"properties\":{},\"geometry\":{{\"type\":\"{kind}\",\"coordinates\":",
            Value::Object(tags)
        );
        shape(s);
        s.push_str("}}");
    };
    for m in &l.marks {
        let tags = vec![
            ("name", json!(m.name)),
            ("desc", json!(m.text)),
            ("marker-color", json!(m.color)),
            ("marker-symbol", json!(m.sign)),
            ("time", json!(m.when.map(write_time))),
            ("link", json!(m.link)),
        ];
        let p = Step {
            height: m.height.unwrap_or(f32::NAN),
            ..Step::new(m.at)
        };
        feature(&mut s, tags, "Point", &|s| point(s, &p));
    }
    for w in &l.lines {
        let one = w.parts.len() == 1;
        let timed = one && w.parts[0].iter().any(|p| p.when != 0);
        let times: Vec<String> = if timed {
            w.parts[0].iter().map(|p| write_time(p.when)).collect()
        } else {
            vec![]
        };
        let tags = vec![
            ("name", json!(w.name)),
            ("desc", json!(w.text)),
            ("stroke", json!(w.color)),
            ("coordTimes", if timed { json!(times) } else { Value::Null }),
        ];
        let kind = if one { "LineString" } else { "MultiLineString" };
        feature(&mut s, tags, kind, &|s| {
            if one {
                list(s, &w.parts[0], &point);
            } else {
                list(s, &w.parts, &|s, p| list(s, p, &point));
            }
        });
    }
    for a in &l.areas {
        let tags = vec![
            ("name", json!(a.name)),
            ("desc", json!(a.text)),
            ("fill", json!(a.color)),
        ];
        feature(&mut s, tags, "Polygon", &|s| {
            list(s, &a.rings, &|s, r| {
                let closed: Vec<Step> = r.iter().chain(r.first()).map(|p| Step::new(*p)).collect();
                list(s, &closed, &point);
            });
        });
    }
    s.push_str("\n]}\n");
    s
}
