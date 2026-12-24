//! Reads the answer of an open router (Valhalla) as a way of our own, for where no region is saved. Guidance, the steps and the
//! page then work as with a way that was found on the device. What the router does not tell stays not known.
use super::finish::{Act, Arrow, Found, Has, Lane, Leg, Piece, Step, Why};
use super::{Kind, Surface, Wish};
use crate::{By, Error, Point, Result};
use serde::Deserialize;

#[derive(Deserialize)]
struct Answer {
    trip: Trip,
    #[serde(default)]
    alternates: Vec<Other>,
}

#[derive(Deserialize)]
struct Other {
    trip: Trip,
}

#[derive(Deserialize)]
struct Trip {
    legs: Vec<Part>,
    #[serde(default)]
    units: String,
}

#[derive(Deserialize)]
struct Part {
    shape: String,
    maneuvers: Vec<Move>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Move {
    #[serde(rename = "type")]
    kind: u32,
    street_names: Vec<String>,
    begin_street_names: Vec<String>,
    length: f64,
    time: f64,
    begin_shape_index: usize,
    end_shape_index: usize,
    toll: bool,
    highway: bool,
    ferry: bool,
    rough: bool,
    roundabout_exit_count: u8,
    sign: Sign,
    lanes: Vec<Row>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Sign {
    exit_toward_elements: Vec<Text>,
    exit_branch_elements: Vec<Text>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Text {
    text: String,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Row {
    directions: u32,
    valid: u32,
    active: u32,
}

/// The answer as ways, the best one first. `silent` says of each stop whether it only bends the line.
pub fn read(text: &str, by: By, wish: Wish, silent: &[bool]) -> Result<Vec<Found>> {
    let a: Answer = serde_json::from_str(text).map_err(|e| Error::Broken(e.to_string()))?;
    let mut out = vec![];
    for t in std::iter::once(a.trip).chain(a.alternates.into_iter().map(|o| o.trip)) {
        let f = one(&t, by, wish, silent)?;
        if out.len() < 3 {
            out.push(f);
        }
    }
    super::reasons(&mut out, &Default::default());
    Ok(out)
}

fn one(t: &Trip, by: By, wish: Wish, silent: &[bool]) -> Result<Found> {
    let far = if t.units == "miles" { 1609.344 } else { 1000.0 };
    let mut f = Found {
        by,
        wish,
        line: vec![],
        heights: vec![],
        metres: 0.0,
        seconds: 0.0,
        climb: 0.0,
        descent: 0.0,
        pieces: vec![],
        steps: vec![],
        things: vec![],
        legs: vec![],
        has: Has::default(),
        why: Why::Fastest,
        shade: None,
        off_start: 0.0,
        off_end: 0.0,
        cost: 0.0,
        track: vec![],
        avoid: Default::default(),
        vehicle: None,
        blocked: vec![],
    };
    for (i, part) in t.legs.iter().enumerate() {
        let line = polyline(&part.shape)?;
        if line.len() < 2 {
            return Err(Error::Broken("a part without a line".into()));
        }
        let last = i + 1 == t.legs.len();
        let quiet = !last && silent.get(i + 1).copied().unwrap_or(false);
        let after_quiet = i > 0 && silent.get(i).copied().unwrap_or(false);
        // The first point of a part is the last one of the part before.
        let start = f.line.len().saturating_sub(1);
        f.line.extend(line.iter().skip(usize::from(i > 0)));
        let (m0, s0) = (f.metres, f.seconds);
        let at = |k: usize| (start + k.min(line.len() - 1)) as u32;
        for (j, m) in part.maneuvers.iter().enumerate() {
            let (from, to) = (at(m.begin_shape_index), at(m.end_shape_index));
            let metres = m.length * far;
            let act = act(m, part.maneuvers.get(j + 1));
            let skip = act.is_none()
                || (after_quiet && act == Some(Act::Start))
                || (quiet && act == Some(Act::Arrive))
                // On the next part it goes on by itself.
                || (i > 0 && act == Some(Act::Start));
            if let (Some(act), false) = (act, skip) {
                let name = m.begin_street_names.first().or(m.street_names.first());
                let name = match (act, part.maneuvers.get(j + 1)) {
                    // The street after a roundabout is told by the exit.
                    (Act::Roundabout, Some(n)) if n.kind == 27 => {
                        n.begin_street_names.first().or(n.street_names.first())
                    }
                    _ => name,
                };
                let sign = m
                    .sign
                    .exit_toward_elements
                    .first()
                    .or(m.sign.exit_branch_elements.first());
                let own = f.line[..=from as usize].len();
                f.steps.push(Step {
                    act: if act == Act::Arrive && !last { Act::Stop } else { act },
                    at: from,
                    metres: f.metres,
                    seconds: f.seconds,
                    angle: angle(&f.line, own - 1),
                    name: name.cloned().unwrap_or_default(),
                    number: String::new(),
                    toward: sign.map(|s| s.text.clone()).unwrap_or_default(),
                    exit: if act == Act::Roundabout {
                        m.roundabout_exit_count
                    } else {
                        0
                    },
                    lanes: m.lanes.iter().map(lane).collect(),
                    side: match m.kind {
                        5 => 1,
                        6 => -1,
                        _ => 0,
                    },
                });
            }
            if to > from {
                f.pieces.push(Piece {
                    from,
                    to,
                    metres,
                    seconds: m.time,
                    kind: match (m.ferry, m.highway) {
                        (true, _) => Kind::Ferry,
                        (_, true) => Kind::Motorway,
                        _ => Kind::Other,
                    },
                    link: false,
                    surface: if m.rough { Surface::Gravel } else { Surface::Unknown },
                    limit: 0,
                    lit: None,
                    toll: m.toll,
                    bridge: false,
                    tunnel: false,
                    roundabout: matches!(m.kind, 26 | 27),
                    noise: 0,
                    traffic: 0,
                    green: 0,
                    town: 0,
                    lanes: 0,
                    slope: 0.0,
                });
                f.has.toll |= m.toll;
                f.has.toll_metres += if m.toll { metres } else { 0.0 };
                f.has.motorway |= m.highway;
                f.has.ferry |= m.ferry;
                f.has.unpaved_metres += if m.rough { metres } else { 0.0 };
                f.has.steps |= m.kind == 40;
                f.has.unknown_light_metres += metres;
            }
            f.metres += metres;
            f.seconds += m.time;
        }
        f.legs.push(Leg {
            from: start as u32,
            to: (f.line.len() - 1) as u32,
            metres: f.metres - m0,
            seconds: f.seconds - s0,
            silent: quiet,
            track: (0, 0),
            parts: (0.0, 1.0),
        });
    }
    f.cost = f.seconds;
    if f.steps.is_empty() || !f.is_whole() {
        return Err(Error::Broken("the answer of the router is not whole".into()));
    }
    Ok(f)
}

/// What the numbers of the router mean. `None` for what is said by the one before.
fn act(m: &Move, next: Option<&Move>) -> Option<Act> {
    Some(match m.kind {
        1..=3 => Act::Start,
        4..=6 => Act::Arrive,
        9 => Act::SlightRight,
        10 => Act::Right,
        11 => Act::SharpRight,
        12 | 13 => Act::UTurn,
        14 => Act::SharpLeft,
        15 => Act::Left,
        16 => Act::SlightLeft,
        18 | 20 => Act::ExitRight,
        19 | 21 => Act::ExitLeft,
        23 => Act::KeepRight,
        24 => Act::KeepLeft,
        25 | 37 | 38 => Act::Merge,
        26 => Act::Roundabout,
        28 => Act::Ferry,
        // Nobody says whether it is up or down, so nothing wrong is said.
        8 | 17 | 22 | 39..=43 => Act::Straight,
        // The street has another name now.
        7 if next.is_some() => Act::Straight,
        _ => return None,
    })
}

fn lane(l: &Row) -> Lane {
    let all = [
        (2, Arrow::Through),
        (4, Arrow::SharpLeft),
        (8, Arrow::Left),
        (16, Arrow::SlightLeft),
        (32, Arrow::SlightRight),
        (64, Arrow::Right),
        (128, Arrow::SharpRight),
        (256, Arrow::Reverse),
        (512, Arrow::SlightLeft),
        (1024, Arrow::SlightRight),
    ];
    let arrows: Vec<Arrow> = all.iter().filter(|a| l.directions & a.0 != 0).map(|a| a.1).collect();
    Lane {
        arrows: if arrows.is_empty() { vec![Arrow::None] } else { arrows },
        good: l.valid != 0 || l.active != 0,
    }
}

/// How much the line turns at a point, right is more than 0. It looks 15 m back and ahead, because lines are bent there.
fn angle(line: &[Point], i: usize) -> f32 {
    let walk = |step: i64| {
        let mut j = i as i64;
        let mut m = 0.0;
        while m < 15.0 && j + step >= 0 && ((j + step) as usize) < line.len() {
            m += crate::metres(line[j as usize], line[(j + step) as usize]);
            j += step;
        }
        line[j as usize]
    };
    let (a, b) = (walk(-1), walk(1));
    if a == line[i] || b == line[i] {
        return 0.0;
    }
    let turn = crate::bearing(line[i], b) - crate::bearing(a, line[i]);
    ((turn + 540.0) % 360.0 - 180.0) as f32
}

/// The line as the router packs it: latitude and longitude, six places after the point.
fn polyline(s: &str) -> Result<Vec<Point>> {
    let mut b = s.bytes();
    let mut number = || -> Result<Option<i64>> {
        let (mut v, mut shift) = (0i64, 0);
        loop {
            let Some(c) = b.next() else {
                return if shift == 0 {
                    Ok(None)
                } else {
                    Err(Error::Broken("the line ends too early".into()))
                };
            };
            if c < 63 || shift > 55 {
                return Err(Error::Broken("not a line".into()));
            }
            let c = (c - 63) as i64;
            v |= (c & 31) << shift;
            shift += 5;
            if c < 32 {
                return Ok(Some(if v & 1 == 1 { !(v >> 1) } else { v >> 1 }));
            }
        }
    };
    let (mut lat, mut lon) = (0i64, 0i64);
    let mut out = vec![];
    while let Some(a) = number()? {
        let Some(o) = number()? else {
            return Err(Error::Broken("half a point".into()));
        };
        lat += a;
        lon += o;
        let p = (lon as f64 / 1e6, lat as f64 / 1e6);
        if p.0.abs() > 360.0 || p.1.abs() > 90.0 {
            return Err(Error::Broken("not a place on earth".into()));
        }
        out.push(p);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Written by hand after the documentation of Valhalla: no such server can be reached from the machine it was made on.
    fn pack(l: &[(f64, f64)]) -> String {
        let (mut a, mut b) = (0i64, 0i64);
        let mut s = String::new();
        let mut put = |v: i64| {
            let mut v = if v < 0 { !(v << 1) } else { v << 1 };
            while v >= 32 {
                s.push(((32 | (v & 31)) as u8 + 63) as char);
                v >>= 5;
            }
            s.push((v as u8 + 63) as char);
        };
        for p in l {
            let (y, x) = ((p.1 * 1e6).round() as i64, (p.0 * 1e6).round() as i64);
            put(y - a);
            put(x - b);
            (a, b) = (y, x);
        }
        s
    }

    fn answer() -> String {
        let one = pack(&[(77.2, 28.6), (77.2, 28.61), (77.21, 28.61)]);
        let two = pack(&[(77.21, 28.61), (77.22, 28.61)]);
        let leg = |shape: &str, m: &str| {
            format!(
                r#"{{"shape":{},"maneuvers":[{m}]}}"#,
                serde_json::to_string(shape).unwrap()
            )
        };
        let a = leg(
            &one,
            r#"{"type":1,"street_names":["Janpath"],"length":1.11,"time":100,"begin_shape_index":0,"end_shape_index":1},
               {"type":10,"street_names":["Rajpath"],"length":0.98,"time":80,"begin_shape_index":1,"end_shape_index":2,"toll":true,
                "lanes":[{"directions":2},{"directions":66,"valid":64,"active":64}],"sign":{"exit_toward_elements":[{"text":"Agra"}]}},
               {"type":5,"length":0,"time":0,"begin_shape_index":2,"end_shape_index":2}"#,
        );
        let b = leg(
            &two,
            r#"{"type":2,"length":0.98,"time":70,"begin_shape_index":0,"end_shape_index":1},
               {"type":4,"length":0,"time":0,"begin_shape_index":1,"end_shape_index":1}"#,
        );
        format!(r#"{{"trip":{{"units":"kilometers","legs":[{a},{b}]}},"alternates":[{{"trip":{{"legs":[{b}]}}}}]}}"#)
    }

    #[test]
    fn an_answer_becomes_a_way() {
        let l = read(&answer(), By::Car, Wish::Fast, &[]).unwrap();
        assert_eq!(l.len(), 2);
        let f = &l[0];
        assert_eq!(f.line.len(), 4);
        assert!((f.metres - 3070.0).abs() < 1.0 && f.seconds == 250.0 && f.has.toll);
        let acts: Vec<Act> = f.steps.iter().map(|s| s.act).collect();
        assert_eq!(acts, [Act::Start, Act::Right, Act::Stop, Act::Arrive]);
        let turn = &f.steps[1];
        assert!((turn.angle - 90.0).abs() < 1.0 && turn.name == "Rajpath" && turn.toward == "Agra");
        assert_eq!(turn.lanes[1].arrows, [Arrow::Through, Arrow::Right]);
        assert!(turn.lanes[1].good && !turn.lanes[0].good);
        assert_eq!(f.steps[2].side, 1);
        assert_eq!(f.legs.len(), 2);
        // It can be kept, and guidance takes it.
        assert_eq!(&Found::load(&f.save().unwrap()).unwrap(), f);
    }

    #[test]
    fn a_silent_stop_is_not_told() {
        let l = read(&answer(), By::Car, Wish::Fast, &[false, true, false]).unwrap();
        assert!(l[0].steps.iter().all(|s| s.act != Act::Stop));
        assert!(l[0].legs[0].silent);
    }

    #[test]
    fn what_is_broken_is_an_error() {
        for s in [
            "",
            "{}",
            r#"{"trip":{"legs":[]}}"#,
            r#"{"trip":{"legs":[{"shape":"~","maneuvers":[]}]}}"#,
        ] {
            assert!(read(s, By::Car, Wish::Fast, &[]).is_err(), "{s}");
        }
        let whole = answer();
        for i in (0..whole.len()).step_by(7) {
            let _ = read(&whole[..i], By::Car, Wish::Fast, &[]);
        }
    }
}
