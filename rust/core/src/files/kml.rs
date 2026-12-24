//! KML, the form of Google Earth, with colours of lines and places.
use crate::files::xml::{safe, text_of, walk, Event};
use crate::files::{read_time, write_time, Area, Count, Layer, Line, Mark, Step};
use crate::{Point, Result};
use std::collections::HashMap;
use std::fmt::Write;

/// One `Placemark` while it is read. It may hold several shapes.
#[derive(Default)]
struct Thing {
    name: String,
    text: String,
    style: String,
    color: String,
    when: Option<i64>,
    points: Vec<Step>,
    lines: Vec<Vec<Step>>,
    areas: Vec<Vec<Vec<Point>>>,
    times: Vec<i64>,
}

/// `lon,lat,height lon,lat,height`
fn steps(s: &str, count: &mut Count) -> Result<Vec<Step>> {
    let mut out = vec![];
    for t in s.split_whitespace() {
        let mut n = t.split(',').map(|n| n.trim().parse::<f64>());
        if let (Some(Ok(x)), Some(Ok(y))) = (n.next(), n.next()) {
            count.one()?;
            let height = n.next().and_then(|h| h.ok()).map_or(f32::NAN, |h| h as f32);
            out.push(Step {
                height,
                ..Step::new((x, y))
            });
        }
    }
    Ok(out)
}

/// `aabbggrr` as `#rrggbb`.
fn color(s: &str) -> String {
    let s = s.trim().trim_start_matches('#');
    if s.len() == 8 && s.bytes().all(|b| b.is_ascii_hexdigit()) {
        format!("#{}{}{}", &s[6..8], &s[4..6], &s[2..4]).to_lowercase()
    } else {
        String::new()
    }
}

/// Text without the tags that Google puts into it.
fn no_tags(s: &str) -> String {
    if !s.contains('<') {
        return s.trim().into();
    }
    let s = s.replace("<br>", "\n").replace("<br/>", "\n").replace("</p>", "\n");
    let mut out = String::with_capacity(s.len());
    let mut inside = false;
    for c in s.chars() {
        match c {
            '<' => inside = true,
            '>' if inside => inside = false,
            c if !inside => out.push(c),
            _ => {}
        }
    }
    crate::files::xml::plain(&out).replace("&nbsp;", " ").trim().into()
}

pub fn read(data: &[u8]) -> Result<Layer> {
    let text = text_of(data);
    let mut l = Layer::default();
    let mut t = Thing::default();
    let mut words = String::new();
    let mut count = Count::default();
    // Styles by their id, and pairs that point from one id to another.
    let (mut styles, mut maps): (HashMap<String, String>, HashMap<String, String>) = Default::default();
    let (mut id, mut map_id) = (String::new(), String::new());
    let mut found: Vec<Thing> = vec![];
    walk(&text, &mut |path, e| {
        let within = |n: &str| path.contains(&n);
        match e {
            Event::Start(n, a) => {
                words.clear();
                match n {
                    "Placemark" => t = Thing::default(),
                    "Style" => id = a.get("id").unwrap_or_default().into_owned(),
                    "StyleMap" => map_id = a.get("id").unwrap_or_default().into_owned(),
                    "Polygon" => t.areas.push(vec![]),
                    "Track" => {
                        t.lines.push(vec![]);
                        t.times.clear();
                    }
                    _ => {}
                }
            }
            Event::Text(x) => words.push_str(&x),
            Event::End(n) => {
                let up = path.last().copied().unwrap_or("");
                match (up, n) {
                    ("Placemark", "name") => t.name = words.trim().into(),
                    ("Placemark", "description") => t.text = no_tags(&words),
                    ("Placemark", "styleUrl") => t.style = words.trim().trim_start_matches('#').into(),
                    ("Document", "name") if l.name.is_empty() => l.name = words.trim().into(),
                    ("Pair", "styleUrl") => {
                        // The first of a pair is how it looks when nobody touches it.
                        maps.entry(map_id.clone())
                            .or_insert(words.trim().trim_start_matches('#').into());
                    }
                    ("TimeStamp", "when") => t.when = read_time(&words),
                    ("LineStyle" | "PolyStyle" | "IconStyle", "color") => {
                        let c = color(&words);
                        if within("Placemark") {
                            t.color = c;
                        } else if !c.is_empty() {
                            styles.entry(id.clone()).or_insert(c);
                        }
                    }
                    ("Point", "coordinates") => t.points.extend(steps(&words, &mut count)?.first()),
                    ("LineString", "coordinates") => t.lines.push(steps(&words, &mut count)?),
                    ("LinearRing", "coordinates") => {
                        let r = steps(&words, &mut count)?;
                        match t.areas.last_mut().filter(|_| within("Polygon")) {
                            Some(a) => {
                                let r: Vec<Point> = r.iter().map(|s| s.at).collect();
                                // The outer line first, whatever the order in the file is.
                                if within("outerBoundaryIs") {
                                    a.insert(0, r);
                                } else {
                                    a.push(r);
                                }
                            }
                            None => t.lines.push(r),
                        }
                    }
                    ("Track", "when") => t.times.push(read_time(&words).unwrap_or(0)),
                    ("Track", "coord") => {
                        count.one()?;
                        let mut n = words.split_whitespace().map(|n| n.parse::<f64>());
                        if let (Some(Ok(x)), Some(Ok(y))) = (n.next(), n.next()) {
                            let height = n.next().and_then(|h| h.ok()).map_or(f32::NAN, |h| h as f32);
                            if let Some(p) = t.lines.last_mut() {
                                p.push(Step {
                                    height,
                                    ..Step::new((x, y))
                                });
                            }
                        }
                    }
                    (_, "Track") => {
                        if let Some(p) = t.lines.last_mut().filter(|p| p.len() == t.times.len()) {
                            p.iter_mut().zip(&t.times).for_each(|(s, w)| s.when = *w);
                        }
                    }
                    (_, "Placemark") => found.push(std::mem::take(&mut t)),
                    _ => {}
                }
                words.clear();
            }
        }
        Ok(())
    })?;
    for t in found {
        let color = if t.color.is_empty() {
            let id = maps.get(&t.style).unwrap_or(&t.style);
            styles.get(id).cloned().unwrap_or_default()
        } else {
            t.color
        };
        for p in t.points {
            l.marks.push(Mark {
                at: p.at,
                name: t.name.clone(),
                text: t.text.clone(),
                color: color.clone(),
                height: Some(p.height).filter(|h| h.is_finite() && *h != 0.0),
                when: t.when,
                ..Mark::default()
            });
        }
        if !t.lines.is_empty() {
            l.lines.push(Line {
                name: t.name.clone(),
                text: t.text.clone(),
                color: color.clone(),
                is_plan: t.lines.iter().flatten().all(|s| s.when == 0),
                parts: t.lines,
            });
        }
        for rings in t.areas {
            l.areas.push(Area {
                name: t.name.clone(),
                text: t.text.clone(),
                color: color.clone(),
                rings,
            });
        }
    }
    Ok(l)
}

fn turned(c: &str) -> Option<String> {
    let c = c.strip_prefix('#').filter(|c| c.len() == 6 && c.is_ascii())?;
    Some(format!("ff{}{}{}", &c[4..6], &c[2..4], &c[..2]))
}

fn front(s: &mut String, name: &str, text: &str, color: &str, kind: &str) {
    s.push_str("<Placemark>");
    if !name.is_empty() {
        let _ = write!(s, "<name>{}</name>", safe(name));
    }
    if !text.is_empty() {
        let _ = write!(s, "<description>{}</description>", safe(text));
    }
    if let Some(c) = turned(color) {
        let more = if kind == "LineStyle" { "<width>4</width>" } else { "" };
        let _ = write!(s, "<Style><{kind}><color>{c}</color>{more}</{kind}></Style>");
    }
}

fn line(s: &mut String, p: &[Step]) {
    for q in p {
        let _ = write!(s, "{:.7},{:.7}", q.at.0, q.at.1);
        if q.height.is_finite() {
            let _ = write!(s, ",{:.1}", q.height);
        }
        s.push(' ');
    }
}

pub fn write(l: &Layer) -> String {
    let mut s = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\" xmlns:gx=\"http://www.google.com/kml/ext/2.2\">\n<Document>\n",
    );
    let _ = writeln!(s, "<name>{}</name>", safe(&l.name));
    for m in &l.marks {
        front(&mut s, &m.name, &m.text, &m.color, "IconStyle");
        if let Some(t) = m.when {
            let _ = write!(s, "<TimeStamp><when>{}</when></TimeStamp>", write_time(t));
        }
        let _ = write!(s, "<Point><coordinates>{:.7},{:.7}", m.at.0, m.at.1);
        if let Some(h) = m.height {
            let _ = write!(s, ",{h:.1}");
        }
        s.push_str("</coordinates></Point></Placemark>\n");
    }
    for w in &l.lines {
        front(&mut s, &w.name, &w.text, &w.color, "LineStyle");
        s.push_str("<MultiGeometry>");
        for p in &w.parts {
            if p.iter().any(|q| q.when != 0) {
                s.push_str("<gx:Track><altitudeMode>absolute</altitudeMode>");
                for q in p {
                    let _ = write!(s, "<when>{}</when>", write_time(q.when));
                }
                for q in p {
                    let _ = write!(s, "<gx:coord>{:.7} {:.7}", q.at.0, q.at.1);
                    if q.height.is_finite() {
                        let _ = write!(s, " {:.1}", q.height);
                    }
                    s.push_str("</gx:coord>");
                }
                s.push_str("</gx:Track>");
            } else {
                s.push_str("<LineString><tessellate>1</tessellate><coordinates>");
                line(&mut s, p);
                s.push_str("</coordinates></LineString>");
            }
        }
        s.push_str("</MultiGeometry></Placemark>\n");
    }
    for a in &l.areas {
        front(&mut s, &a.name, &a.text, &a.color, "PolyStyle");
        s.push_str("<Polygon>");
        for (i, r) in a.rings.iter().enumerate() {
            let side = if i == 0 { "outerBoundaryIs" } else { "innerBoundaryIs" };
            let _ = write!(s, "<{side}><LinearRing><coordinates>");
            let r: Vec<Step> = r.iter().chain(r.first()).map(|p| Step::new(*p)).collect();
            line(&mut s, &r);
            let _ = write!(s, "</coordinates></LinearRing></{side}>");
        }
        s.push_str("</Polygon></Placemark>\n");
    }
    s.push_str("</Document>\n</kml>\n");
    s
}
