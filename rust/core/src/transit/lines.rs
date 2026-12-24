//! The whole network as lines and stations, for the map of the metro.
use super::plan::Vehicle;
use super::times::{Class, NONE};
use super::Times;
use crate::Point;
use std::collections::HashMap;

/// One line with its stations in order, as drawn on a map of the network.
#[derive(Clone, Debug, PartialEq)]
pub struct NetLine {
    pub vehicle: Vehicle,
    pub line: Vec<Point>,
    pub stops: Vec<NetStop>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct NetStop {
    /// Of the station, where there is one: all lines that stop there have the same.
    pub id: String,
    pub name: String,
    pub at: Point,
}

impl Times {
    /// All lines of some kinds. Each branch and each way of a line is there once, in one direction.
    pub fn network(&self, classes: &[Class]) -> Vec<NetLine> {
        let feed = &self.feed;
        // For each line its different rows of stations, the longest first.
        let mut rows: HashMap<u32, Vec<(Vec<u32>, usize)>> = HashMap::new();
        for (i, p) in feed.patterns.iter().enumerate() {
            let Some(l) = feed.lines.get(p.line as usize) else {
                continue;
            };
            if !classes.contains(&l.class) || p.trips.is_empty() {
                continue;
            }
            let row: Vec<u32> = p.stops.iter().map(|&s| self.station_of(s)).collect();
            rows.entry(p.line).or_default().push((row, i));
        }
        let mut lines: Vec<u32> = rows.keys().copied().collect();
        lines.sort_unstable();
        let mut out = vec![];
        for l in lines {
            let mut of = rows.remove(&l).unwrap_or_default();
            of.sort_by_key(|r| std::cmp::Reverse(r.0.len()));
            let mut kept: Vec<Vec<u32>> = vec![];
            for (row, i) in of {
                let back: Vec<u32> = row.iter().rev().copied().collect();
                let inside = |k: &Vec<u32>, r: &Vec<u32>| k.windows(r.len()).any(|w| w == r.as_slice());
                if kept.iter().any(|k| inside(k, &row) || inside(k, &back)) {
                    continue;
                }
                let p = &feed.patterns[i];
                let stop = |&s: &u32| {
                    let s = &feed.stops[s as usize];
                    NetStop {
                        id: s.id.clone(),
                        name: s.name.clone(),
                        at: s.at,
                    }
                };
                out.push(NetLine {
                    vehicle: self.vehicle(l),
                    line: if p.shape.len() > 1 {
                        p.shape.clone()
                    } else {
                        p.stops.iter().map(|&s| feed.stops[s as usize].at).collect()
                    },
                    stops: row.iter().map(stop).collect(),
                });
                kept.push(row);
            }
        }
        out
    }

    fn station_of(&self, s: u32) -> u32 {
        match self.feed.stops[s as usize].parent {
            NONE => s,
            p => p,
        }
    }
}
