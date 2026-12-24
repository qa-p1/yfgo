//! FIT, the packed form of sports watches: small messages that say before what is in them.
//! <https://developer.garmin.com/fit/protocol/>
use crate::files::{broken, Count, Layer, Line, Mark, Step};
use crate::{metres, Result};

/// Seconds between 1970 and 31 December 1989, where the time of FIT begins.
const BEGIN: i64 = 631_065_600;
/// The globe in 32 bits.
const HALF: f64 = 180.0 / 2_147_483_648.0;

fn sum(b: &[u8]) -> u16 {
    const T: [u16; 16] = [
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01,
        0x8801, 0x4400,
    ];
    b.iter().fold(0, |mut c, b| {
        for n in [b & 15, b >> 4] {
            c = (c >> 4) & 0x0FFF ^ T[(c & 15) as usize] ^ T[n as usize];
        }
        c
    })
}

/// What a kind of message holds.
#[derive(Clone, Default)]
struct Plan {
    message: u16,
    big: bool,
    /// Number, size, kind.
    fields: Vec<(u8, u8, u8)>,
    size: usize,
}

struct Values<'a> {
    plan: &'a Plan,
    b: &'a [u8],
}

impl Values<'_> {
    fn raw(&self, number: u8) -> Option<(&[u8], u8)> {
        let mut at = 0;
        for (n, size, kind) in &self.plan.fields {
            let part = self.b.get(at..at + *size as usize)?;
            if *n == number {
                return Some((part, *kind));
            }
            at += *size as usize;
        }
        None
    }

    /// A whole number. `None` when it is missing or marked as not measured.
    fn number(&self, number: u8) -> Option<i64> {
        let (b, kind) = self.raw(number)?;
        let kind = kind & 31;
        let size = match kind {
            0 | 1 | 2 | 10 | 13 => 1,
            3 | 4 | 11 => 2,
            5 | 6 | 12 => 4,
            _ => return None,
        };
        let b = b.get(..size)?;
        let v = b.iter().enumerate().fold(0u64, |v, (i, x)| {
            let shift = if self.plan.big { size - 1 - i } else { i };
            v | (*x as u64) << (8 * shift)
        });
        let bits = 8 * size as u32;
        let all = (1u64 << bits) - 1;
        match kind {
            // With a sign: the largest number means that nothing was measured.
            1 | 3 | 5 => (v != all >> 1).then_some(((v << (64 - bits)) as i64) >> (64 - bits)),
            // Kinds where 0 means that.
            10..=12 => (v != 0).then_some(v as i64),
            _ => (v != all).then_some(v as i64),
        }
    }

    fn text(&self, number: u8) -> String {
        let b = self.raw(number).map_or(&[][..], |r| r.0);
        let n = b.iter().position(|c| *c == 0).unwrap_or(b.len());
        String::from_utf8_lossy(&b[..n]).into_owned()
    }

    fn at(&self, lat: u8, lon: u8) -> Option<crate::Point> {
        Some((self.number(lon)? as f64 * HALF, self.number(lat)? as f64 * HALF))
    }

    /// Metres above the sea, from the finer field where there is one.
    fn height(&self, fine: u8, plain: u8) -> f32 {
        self.number(fine)
            .or_else(|| self.number(plain))
            .map_or(f32::NAN, |v| v as f32 / 5.0 - 500.0)
    }
}

pub fn read(data: &[u8]) -> Result<Layer> {
    let bad = || broken("the watch file is damaged");
    let head = *data.first().ok_or_else(bad)? as usize;
    let size = data
        .get(4..8)
        .and_then(|b| b.try_into().ok())
        .map(u32::from_le_bytes)
        .ok_or_else(bad)? as usize;
    if head < 12 || data.get(8..12) != Some(b".FIT") {
        return Err(bad());
    }
    let end = head.checked_add(size).ok_or_else(bad)?;
    let all = data.get(..end).ok_or_else(|| broken("the watch file ends too early"))?;
    if let Some(c) = data.get(end..end + 2) {
        if sum(all) != u16::from_le_bytes([c[0], c[1]]) {
            return Err(broken("the check sum of the watch file is wrong"));
        }
    }
    let mut plans: Vec<Option<Plan>> = vec![None; 16];
    let mut l = Layer::default();
    let mut line = Line::default();
    let mut part: Vec<Step> = vec![];
    let mut clock = 0i64;
    let mut count = Count::default();
    let mut is_course = false;
    let mut at = head;
    while at < end {
        let h = all[at];
        at += 1;
        if h & 0x80 == 0 && h & 0x40 != 0 {
            let b = all.get(at..at + 5).ok_or_else(bad)?;
            let big = b[1] != 0;
            let two = [b[2], b[3]];
            let n = b[4] as usize;
            let mut p = Plan {
                message: if big {
                    u16::from_be_bytes(two)
                } else {
                    u16::from_le_bytes(two)
                },
                big,
                ..Plan::default()
            };
            at += 5;
            for f in all.get(at..at + n * 3).ok_or_else(bad)?.chunks(3) {
                p.fields.push((f[0], f[1], f[2]));
                p.size += f[1] as usize;
            }
            at += n * 3;
            if h & 0x20 != 0 {
                // Fields of other makers. They are skipped, but their size counts.
                let n = *all.get(at).ok_or_else(bad)? as usize;
                at += 1;
                for f in all.get(at..at + n * 3).ok_or_else(bad)?.chunks(3) {
                    p.size += f[1] as usize;
                }
                at += n * 3;
            }
            plans[(h & 15) as usize] = Some(p);
            continue;
        }
        // A short head holds the last bits of the time.
        let kind = if h & 0x80 != 0 {
            (h >> 5 & 3) as usize
        } else {
            (h & 15) as usize
        };
        let plan = plans[kind].clone().ok_or_else(bad)?;
        let b = all.get(at..at + plan.size).ok_or_else(bad)?;
        at += plan.size;
        let v = Values { plan: &plan, b };
        if let Some(t) = v.number(253) {
            clock = t;
        } else if h & 0x80 != 0 {
            let low = (h & 31) as i64;
            clock += (low - (clock & 31)).rem_euclid(32);
        }
        let when = if clock > 0 { clock + BEGIN } else { 0 };
        match plan.message {
            // What the file is: 4 a track, 6 a plan.
            0 => is_course = v.number(0) == Some(6),
            20 => {
                count.one()?;
                if let Some(p) = v.at(0, 1) {
                    part.push(Step {
                        at: p,
                        height: v.height(78, 2),
                        when,
                        heart: v.number(3).unwrap_or(0) as u8,
                        cadence: v.number(4).unwrap_or(0) as u8,
                        power: v.number(7).unwrap_or(0) as u16,
                    });
                }
            }
            // The clock was stopped: what comes next is a new part.
            21 if v.number(0) == Some(0) && matches!(v.number(1), Some(1 | 4)) && part.len() > 1 => {
                line.parts.push(std::mem::take(&mut part));
            }
            31 => line.name = v.text(5),
            32 => {
                count.one()?;
                if let Some(p) = v.at(2, 3) {
                    l.marks.push(Mark {
                        at: p,
                        name: v.text(6),
                        ..Mark::default()
                    });
                }
            }
            _ => {}
        }
    }
    if !part.is_empty() {
        line.parts.push(part);
    }
    line.is_plan = is_course;
    if is_course {
        // The times of a plan are made up by the program that wrote it.
        line.parts.iter_mut().flatten().for_each(|s| s.when = 0);
    }
    l.name = line.name.clone();
    l.lines.push(line);
    Ok(l)
}

/// Writes messages: first what is in them, then the values.
struct Out {
    b: Vec<u8>,
    known: Vec<u16>,
}

/// Number of a field, size, kind.
type Field = (u8, u8, u8);

impl Out {
    fn put(&mut self, message: u16, fields: &[Field], values: &[&[u8]]) {
        let i = match self.known.iter().position(|k| *k == message) {
            Some(i) => i,
            None => {
                self.known.push(message);
                let i = self.known.len() - 1;
                self.b.extend([0x40 | i as u8, 0, 0]);
                self.b.extend(message.to_le_bytes());
                self.b.push(fields.len() as u8);
                fields.iter().for_each(|f| self.b.extend([f.0, f.1, f.2]));
                i
            }
        };
        self.b.push(i as u8);
        values.iter().for_each(|v| self.b.extend(*v));
    }
}

fn short(name: &str) -> [u8; 32] {
    let mut out = [0; 32];
    let n = (0..=name.len().min(31))
        .rev()
        .find(|i| name.is_char_boundary(*i))
        .unwrap_or(0);
    out[..n].copy_from_slice(&name.as_bytes()[..n]);
    out
}

/// A track with times becomes an activity, anything else a course that a watch can follow. A watch knows one line in a
/// file, so several become one with breaks.
pub fn write(l: &Layer) -> Vec<u8> {
    let is_track = l.has_times();
    let parts: Vec<&Vec<Step>> = l.lines.iter().flat_map(|w| &w.parts).collect();
    let mut o = Out {
        b: vec![],
        known: vec![],
    };
    let first = parts
        .iter()
        .copied()
        .flatten()
        .find(|s| s.when > BEGIN)
        .map_or(BEGIN + 1_000_000_000, |s| s.when);
    let time = |t: i64| ((t - BEGIN).clamp(0, u32::MAX as i64 - 1) as u32).to_le_bytes();
    let half = |d: f64| ((d / HALF).round().clamp(i32::MIN as f64, i32::MAX as f64 - 1.0) as i32).to_le_bytes();
    // Type, maker (255: in development), product, serial number, time.
    o.put(
        0,
        &[(0, 1, 0), (1, 2, 0x84), (2, 2, 0x84), (3, 4, 0x8C), (4, 4, 0x86)],
        &[
            &[if is_track { 4 } else { 6 }],
            &255u16.to_le_bytes(),
            &1u16.to_le_bytes(),
            &1u32.to_le_bytes(),
            &time(first),
        ],
    );
    let name = l
        .lines
        .iter()
        .map(|w| w.name.as_str())
        .chain([l.name.as_str()])
        .find(|n| !n.is_empty())
        .unwrap_or("yfgo");
    if !is_track {
        o.put(31, &[(5, 32, 7), (4, 1, 0)], &[&short(name), &[0]]);
    }
    let event = [(253, 4, 0x86), (0, 1, 0), (1, 1, 0)];
    let (mut far, mut last_time) = (0.0f64, first);
    let mut last: Option<Step> = None;
    let mut start = None;
    for p in &parts {
        o.put(
            21,
            &event,
            &[
                &time(p.first().map_or(last_time, |s| s.when.max(last_time))),
                &[0],
                &[0],
            ],
        );
        for s in *p {
            far += last.map_or(0.0, |l| metres(l.at, s.at));
            // A plan has no times, so it goes at the speed of a slow walk: watches want a time in each point.
            last_time = if s.when > BEGIN {
                s.when.max(last_time)
            } else {
                first + (far / 1.2) as i64
            };
            last = Some(*s);
            start.get_or_insert(*s);
            let height = if s.height.is_finite() {
                ((s.height + 500.0) * 5.0).clamp(0.0, 65_534.0) as u16
            } else {
                u16::MAX
            };
            o.put(
                20,
                &[
                    (253, 4, 0x86),
                    (0, 4, 0x85),
                    (1, 4, 0x85),
                    (2, 2, 0x84),
                    (5, 4, 0x86),
                    (3, 1, 2),
                    (4, 1, 2),
                    (7, 2, 0x84),
                ],
                &[
                    &time(last_time),
                    &half(s.at.1),
                    &half(s.at.0),
                    &height.to_le_bytes(),
                    &((far * 100.0).min(u32::MAX as f64 - 1.0) as u32).to_le_bytes(),
                    &[if s.heart == 0 { 255 } else { s.heart }],
                    &[if s.cadence == 0 { 255 } else { s.cadence }],
                    &(if s.power == 0 { u16::MAX } else { s.power }).to_le_bytes(),
                ],
            );
        }
        o.put(21, &event, &[&time(last_time), &[0], &[4]]);
    }
    for m in &l.marks {
        o.put(
            32,
            &[(1, 4, 0x86), (2, 4, 0x85), (3, 4, 0x85), (5, 1, 0), (6, 32, 7)],
            &[
                &time(m.when.unwrap_or(first)),
                &half(m.at.1),
                &half(m.at.0),
                &[0],
                &short(&m.name),
            ],
        );
    }
    let ms = ((last_time - first).clamp(0, 4_000_000) as u32 * 1000).to_le_bytes();
    let cm = ((far * 100.0).min(u32::MAX as f64 - 1.0) as u32).to_le_bytes();
    let (a, b) = (start.unwrap_or_default().at, last.unwrap_or_default().at);
    let lap: [Field; 9] = [
        (253, 4, 0x86),
        (2, 4, 0x86),
        (3, 4, 0x85),
        (4, 4, 0x85),
        (5, 4, 0x85),
        (6, 4, 0x85),
        (7, 4, 0x86),
        (8, 4, 0x86),
        (9, 4, 0x86),
    ];
    let (t0, t1) = (time(first), time(last_time));
    o.put(
        19,
        &lap,
        &[&t1, &t0, &half(a.1), &half(a.0), &half(b.1), &half(b.0), &ms, &ms, &cm],
    );
    if is_track {
        o.put(
            18,
            &[
                (253, 4, 0x86),
                (2, 4, 0x86),
                (7, 4, 0x86),
                (8, 4, 0x86),
                (9, 4, 0x86),
                (5, 1, 0),
                (25, 2, 0x84),
                (26, 2, 0x84),
            ],
            &[&t1, &t0, &ms, &ms, &cm, &[0], &0u16.to_le_bytes(), &1u16.to_le_bytes()],
        );
        o.put(
            34,
            &[
                (253, 4, 0x86),
                (0, 4, 0x86),
                (1, 2, 0x84),
                (2, 1, 0),
                (3, 1, 0),
                (4, 1, 0),
            ],
            &[&t1, &ms, &1u16.to_le_bytes(), &[0], &[26], &[1]],
        );
    }
    let mut out = vec![14, 0x10];
    out.extend(2_132u16.to_le_bytes());
    out.extend((o.b.len() as u32).to_le_bytes());
    out.extend(b".FIT");
    let c = sum(&out);
    out.extend(c.to_le_bytes());
    out.extend(o.b);
    let c = sum(&out);
    out.extend(c.to_le_bytes());
    out
}
