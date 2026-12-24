//! GPX, the form that every program for walking knows, and TCX, the one of older sports watches.
use crate::files::xml::{safe, text_of, walk, Event};
use crate::files::{read_time, write_time, Count, Layer, Line, Mark, Step};
use crate::Result;
use std::fmt::Write;

pub fn read_gpx(data: &[u8]) -> Result<Layer> {
    let text = text_of(data);
    let mut l = Layer::default();
    let (mut mark, mut line, mut step) = (Mark::default(), Line::default(), Step::default());
    // Text of one tag may come in pieces.
    let mut words = String::new();
    let mut count = Count::default();
    walk(&text, &mut |path, e| {
        match e {
            Event::Start(n, a) => {
                words.clear();
                let at = (a.number("lon").unwrap_or(f64::NAN), a.number("lat").unwrap_or(f64::NAN));
                match n {
                    "wpt" => {
                        count.one()?;
                        mark = Mark { at, ..Mark::default() };
                    }
                    "trk" | "rte" => {
                        line = Line {
                            is_plan: n == "rte",
                            ..Line::default()
                        };
                        if n == "rte" {
                            line.parts.push(vec![]);
                        }
                    }
                    "trkseg" => line.parts.push(vec![]),
                    "trkpt" | "rtept" => {
                        count.one()?;
                        step = Step::new(at);
                    }
                    // `<link href="...">`
                    "link" if path.last() == Some(&"wpt") => {
                        mark.link = a.get("href").unwrap_or_default().into_owned();
                    }
                    _ => {}
                }
            }
            Event::Text(t) => words.push_str(&t),
            Event::End(n) => {
                let t = words.trim();
                let up = path.last().copied().unwrap_or("");
                match (up, n) {
                    ("wpt", "name") => mark.name = t.into(),
                    ("wpt", "desc") => mark.text = t.into(),
                    ("wpt", "cmt") if mark.text.is_empty() => mark.text = t.into(),
                    ("wpt", "sym") => mark.sign = t.into(),
                    ("wpt", "type") if mark.sign.is_empty() => mark.sign = t.into(),
                    ("wpt", "ele") => mark.height = t.parse().ok(),
                    ("wpt", "time") => mark.when = read_time(t),
                    ("trk" | "rte", "name") => line.name = t.into(),
                    ("trk" | "rte", "desc") => line.text = t.into(),
                    ("trkpt" | "rtept", "ele") => step.height = t.parse().unwrap_or(f32::NAN),
                    ("trkpt" | "rtept", "time") => step.when = read_time(t).unwrap_or(0),
                    (_, "hr") if path.contains(&"trkpt") => step.heart = t.parse().unwrap_or(0),
                    (_, "cad") if path.contains(&"trkpt") => step.cadence = t.parse().unwrap_or(0),
                    (_, "power" | "PowerInWatts") if path.contains(&"trkpt") => step.power = t.parse().unwrap_or(0),
                    (_, "DisplayColor") if path.contains(&"trk") => line.color = color_of(t),
                    ("metadata", "name") => l.name = t.into(),
                    ("gpx", "name") if l.name.is_empty() => l.name = t.into(),
                    ("gpx", "wpt") => l.marks.push(std::mem::take(&mut mark)),
                    ("trkseg", "trkpt") | ("rte", "rtept") => {
                        if let Some(p) = line.parts.last_mut() {
                            p.push(step);
                        }
                    }
                    ("gpx", "trk" | "rte") => l.lines.push(std::mem::take(&mut line)),
                    _ => {}
                }
                words.clear();
            }
        }
        Ok(())
    })?;
    Ok(l)
}

/// The names of colours that Garmin writes.
fn color_of(name: &str) -> String {
    match name.to_lowercase().replace("dark", "").replace("light", "").as_str() {
        "red" => "#d63a2f",
        "green" => "#2f9e44",
        "yellow" => "#f2b705",
        "blue" => "#1c7ed6",
        "magenta" => "#c2255c",
        "cyan" => "#1098ad",
        "gray" => "#868e96",
        "black" => "#212529",
        _ => "",
    }
    .into()
}

fn tag(s: &mut String, pad: &str, name: &str, v: &str) {
    if !v.is_empty() {
        let _ = writeln!(s, "{pad}<{name}>{}</{name}>", safe(v));
    }
}

pub fn write_gpx(l: &Layer) -> String {
    let mut s = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"yfgo\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\">\n",
    );
    if !l.name.is_empty() {
        let _ = writeln!(s, "<metadata><name>{}</name></metadata>", safe(&l.name));
    }
    for m in &l.marks {
        let _ = writeln!(s, "<wpt lat=\"{:.7}\" lon=\"{:.7}\">", m.at.1, m.at.0);
        if let Some(h) = m.height {
            let _ = writeln!(s, "  <ele>{h:.1}</ele>");
        }
        if let Some(t) = m.when {
            let _ = writeln!(s, "  <time>{}</time>", write_time(t));
        }
        tag(&mut s, "  ", "name", &m.name);
        tag(&mut s, "  ", "desc", &m.text);
        if !m.link.is_empty() {
            let _ = writeln!(s, "  <link href=\"{}\"/>", safe(&m.link));
        }
        tag(&mut s, "  ", "sym", &m.sign);
        s.push_str("</wpt>\n");
    }
    // The order in the file is fixed: plans before tracks.
    let areas = l.areas.iter().map(|a| Line {
        name: a.name.clone(),
        text: a.text.clone(),
        // An area is its edge here, because GPX has no areas.
        parts: a
            .rings
            .iter()
            .map(|r| r.iter().chain(r.first()).map(|p| Step::new(*p)).collect())
            .collect(),
        ..Line::default()
    });
    let areas: Vec<Line> = areas.collect();
    let plans = l.lines.iter().filter(|w| w.is_plan && w.parts.len() == 1);
    let tracks = l.lines.iter().filter(|w| !w.is_plan || w.parts.len() != 1);
    for w in plans {
        s.push_str("<rte>\n");
        tag(&mut s, "  ", "name", &w.name);
        tag(&mut s, "  ", "desc", &w.text);
        w.parts.iter().flatten().for_each(|p| step(&mut s, "rtept", p));
        s.push_str("</rte>\n");
    }
    for w in tracks.chain(&areas) {
        s.push_str("<trk>\n");
        tag(&mut s, "  ", "name", &w.name);
        tag(&mut s, "  ", "desc", &w.text);
        for p in &w.parts {
            s.push_str("<trkseg>\n");
            p.iter().for_each(|p| step(&mut s, "trkpt", p));
            s.push_str("</trkseg>\n");
        }
        s.push_str("</trk>\n");
    }
    s.push_str("</gpx>\n");
    s
}

fn step(s: &mut String, name: &str, p: &Step) {
    let _ = write!(s, "<{name} lat=\"{:.7}\" lon=\"{:.7}\">", p.at.1, p.at.0);
    if p.height.is_finite() {
        let _ = write!(s, "<ele>{:.1}</ele>", p.height);
    }
    if p.when != 0 {
        let _ = write!(s, "<time>{}</time>", write_time(p.when));
    }
    if p.heart > 0 || p.cadence > 0 || p.power > 0 {
        s.push_str("<extensions>");
        if p.power > 0 {
            let _ = write!(s, "<power>{}</power>", p.power);
        }
        if p.heart > 0 || p.cadence > 0 {
            s.push_str("<gpxtpx:TrackPointExtension>");
            if p.heart > 0 {
                let _ = write!(s, "<gpxtpx:hr>{}</gpxtpx:hr>", p.heart);
            }
            if p.cadence > 0 {
                let _ = write!(s, "<gpxtpx:cad>{}</gpxtpx:cad>", p.cadence);
            }
            s.push_str("</gpxtpx:TrackPointExtension>");
        }
        s.push_str("</extensions>");
    }
    let _ = writeln!(s, "</{name}>");
}

pub fn read_tcx(data: &[u8]) -> Result<Layer> {
    let text = text_of(data);
    let mut l = Layer::default();
    let (mut mark, mut line, mut step) = (Mark::default(), Line::default(), Step::default());
    let mut words = String::new();
    let mut count = Count::default();
    walk(&text, &mut |path, e| {
        match e {
            Event::Start(n, a) => {
                words.clear();
                match n {
                    "Activity" | "Course" => {
                        line = Line {
                            is_plan: n == "Course",
                            name: a.get("Sport").unwrap_or_default().into_owned(),
                            ..Line::default()
                        };
                    }
                    "Track" => line.parts.push(vec![]),
                    "Trackpoint" => {
                        count.one()?;
                        step = Step::new((f64::NAN, f64::NAN));
                    }
                    "CoursePoint" => {
                        count.one()?;
                        mark = Mark {
                            at: (f64::NAN, f64::NAN),
                            ..Mark::default()
                        };
                    }
                    _ => {}
                }
            }
            Event::Text(t) => words.push_str(&t),
            Event::End(n) => {
                let t = words.trim();
                let up = path.last().copied().unwrap_or("");
                let point = path.contains(&"CoursePoint");
                match (up, n) {
                    ("Position", "LatitudeDegrees") if point => mark.at.1 = t.parse().unwrap_or(f64::NAN),
                    ("Position", "LongitudeDegrees") if point => mark.at.0 = t.parse().unwrap_or(f64::NAN),
                    ("Position", "LatitudeDegrees") => step.at.1 = t.parse().unwrap_or(f64::NAN),
                    ("Position", "LongitudeDegrees") => step.at.0 = t.parse().unwrap_or(f64::NAN),
                    ("Trackpoint", "Time") => step.when = read_time(t).unwrap_or(0),
                    ("Trackpoint", "AltitudeMeters") => step.height = t.parse().unwrap_or(f32::NAN),
                    ("HeartRateBpm", "Value") if path.contains(&"Trackpoint") => step.heart = t.parse().unwrap_or(0),
                    ("Trackpoint", "Cadence") => step.cadence = t.parse().unwrap_or(0),
                    (_, "Watts") if path.contains(&"Trackpoint") => step.power = t.parse().unwrap_or(0),
                    ("CoursePoint", "Name") => mark.name = t.into(),
                    ("CoursePoint", "Notes") => mark.text = t.into(),
                    ("CoursePoint", "PointType") => mark.sign = t.into(),
                    ("Course", "Name") => line.name = t.into(),
                    ("Activity" | "Course", "Notes") => line.text = t.into(),
                    // A point without a position is a pause.
                    ("Track", "Trackpoint") => {
                        if let Some(p) = line.parts.last_mut().filter(|_| step.at.0.is_finite()) {
                            p.push(step);
                        }
                    }
                    (_, "CoursePoint") => l.marks.push(std::mem::take(&mut mark)),
                    (_, "Activity" | "Course") => l.lines.push(std::mem::take(&mut line)),
                    _ => {}
                }
                words.clear();
            }
        }
        Ok(())
    })?;
    Ok(l)
}

pub fn write_tcx(l: &Layer) -> String {
    let mut s = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<TrainingCenterDatabase xmlns=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2\">\n",
    );
    let timed = |w: &&Line| w.parts.iter().flatten().all(|p| p.when != 0);
    let (tracks, plans): (Vec<&Line>, Vec<&Line>) = l.lines.iter().partition(timed);
    if !tracks.is_empty() {
        s.push_str("<Activities>\n");
        for w in tracks {
            let mut steps = w.parts.iter().flatten();
            let first = steps.next().map_or(0, |p| p.when);
            let last = steps.last().map_or(first, |p| p.when);
            let long: f64 = w
                .parts
                .iter()
                .flat_map(|p| p.windows(2))
                .map(|p| crate::metres(p[0].at, p[1].at))
                .sum();
            let t = write_time(first);
            let _ = writeln!(
                s,
                "<Activity Sport=\"Other\"><Id>{t}</Id><Lap StartTime=\"{t}\"><TotalTimeSeconds>{}</TotalTimeSeconds><DistanceMeters>{long:.1}</DistanceMeters><Calories>0</Calories><Intensity>Active</Intensity><TriggerMethod>Manual</TriggerMethod>",
                last - first
            );
            w.parts.iter().for_each(|p| tcx_track(&mut s, p));
            s.push_str("</Lap>\n");
            let notes = if w.text.is_empty() { &w.name } else { &w.text };
            tag(&mut s, "", "Notes", notes);
            s.push_str("</Activity>\n");
        }
        s.push_str("</Activities>\n");
    }
    if !plans.is_empty() || !l.marks.is_empty() {
        s.push_str("<Courses>\n");
        for (i, w) in plans.iter().enumerate() {
            // Watches show 15 letters, and some refuse more.
            let name: String = w.name.chars().take(15).collect();
            s.push_str("<Course>\n");
            tag(&mut s, "", "Name", if name.is_empty() { "yfgo" } else { &name });
            w.parts.iter().for_each(|p| tcx_track(&mut s, p));
            if i == 0 {
                l.marks.iter().for_each(|m| tcx_mark(&mut s, m));
            }
            s.push_str("</Course>\n");
        }
        if plans.is_empty() {
            s.push_str("<Course>\n<Name>yfgo</Name>\n");
            l.marks.iter().for_each(|m| tcx_mark(&mut s, m));
            s.push_str("</Course>\n");
        }
        s.push_str("</Courses>\n");
    }
    s.push_str("</TrainingCenterDatabase>\n");
    s
}

fn tcx_mark(s: &mut String, m: &Mark) {
    s.push_str("<CoursePoint>");
    tag(s, "", "Name", &m.name);
    let _ = write!(s, "<Time>{}</Time>", write_time(m.when.unwrap_or(0)));
    tcx_position(s, m.at);
    s.push_str("<PointType>Generic</PointType>");
    tag(s, "", "Notes", &m.text);
    s.push_str("</CoursePoint>\n");
}

fn tcx_position(s: &mut String, p: crate::Point) {
    let _ = write!(
        s,
        "<Position><LatitudeDegrees>{:.7}</LatitudeDegrees><LongitudeDegrees>{:.7}</LongitudeDegrees></Position>",
        p.1, p.0
    );
}

fn tcx_track(s: &mut String, part: &[Step]) {
    s.push_str("<Track>\n");
    let mut far = 0.0;
    let mut last: Option<&Step> = None;
    for p in part {
        far += last.map_or(0.0, |l| crate::metres(l.at, p.at));
        last = Some(p);
        s.push_str("<Trackpoint>");
        if p.when != 0 {
            let _ = write!(s, "<Time>{}</Time>", write_time(p.when));
        }
        tcx_position(s, p.at);
        if p.height.is_finite() {
            let _ = write!(s, "<AltitudeMeters>{:.1}</AltitudeMeters>", p.height);
        }
        let _ = write!(s, "<DistanceMeters>{far:.1}</DistanceMeters>");
        if p.heart > 0 {
            let _ = write!(s, "<HeartRateBpm><Value>{}</Value></HeartRateBpm>", p.heart);
        }
        if p.cadence > 0 {
            let _ = write!(s, "<Cadence>{}</Cadence>", p.cadence);
        }
        if p.power > 0 {
            let _ = write!(
                s,
                "<Extensions><TPX xmlns=\"http://www.garmin.com/xmlschemas/ActivityExtension/v2\"><Watts>{}</Watts></TPX></Extensions>",
                p.power
            );
        }
        s.push_str("</Trackpoint>\n");
    }
    s.push_str("</Track>\n");
}
