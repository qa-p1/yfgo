//! Cycling: four riders, the heights of a ride, and how hard each piece of it is.
use super::facts::{Facts, Kind, Surface};
use super::tags::{Tags, Words};
use super::Found;
use crate::By;
use serde::{Deserialize, Serialize};

/// The highest speed in km/h that is counted for a rider.
pub fn fastest(by: By) -> f32 {
    match by {
        By::RoadBike => 26.0,
        By::GravelBike => 21.0,
        By::MountainBike => 18.0,
        _ => 19.0,
    }
}

/// Speeds in km/h on a flat street of each kind.
pub fn speed(by: By, f: &Facts) -> f32 {
    let (street, small, track, path) = match by {
        By::RoadBike => (25.0, 20.0, 9.0, 8.0),
        By::GravelBike => (20.0, 17.0, 16.0, 13.0),
        By::MountainBike => (17.0, 15.0, 15.0, 13.0),
        _ => (17.0, 14.0, 12.0, 12.0),
    };
    match f.kind {
        Kind::Motorway | Kind::Steps | Kind::Other => 0.0,
        Kind::Trunk | Kind::Footway | Kind::Pedestrian | Kind::Ferry => 8.0,
        Kind::Path | Kind::Bridleway => path,
        Kind::Track => track,
        Kind::Cycleway => fastest(by),
        Kind::Service | Kind::Living => small,
        _ => street,
    }
}

/// How much of the speed is left on a surface.
pub fn on(by: By, s: Surface) -> f32 {
    let (cobbles, gravel, ground, soft) = match by {
        By::RoadBike => (0.5, 0.35, 0.25, 0.1),
        By::GravelBike => (0.75, 0.95, 0.8, 0.4),
        By::MountainBike => (0.85, 1.0, 0.95, 0.6),
        _ => (0.7, 0.7, 0.6, 0.3),
    };
    match s {
        Surface::Cobbles => cobbles,
        Surface::Gravel => gravel,
        Surface::Ground => ground,
        Surface::Soft => soft,
        _ => 1.0,
    }
}

/// Extra seconds for a metre up: the work of lifting rider and bicycle, with the strength that each rider has.
pub fn climb(by: By) -> f32 {
    match by {
        By::RoadBike => 3.6,
        By::GravelBike => 4.4,
        By::MountainBike => 4.8,
        _ => 6.0,
    }
}

/// How much longer a street feels for a rider: traffic for all, and what each one came for.
pub fn feels(by: By, f: &Facts, t: &Tags) -> f32 {
    let w = Words::streets();
    let marked = |k: &str| matches!(w.get(t, k), Some("lane" | "track" | "yes" | "both" | "designated"));
    let own = f.kind == Kind::Cycleway
        || marked("cycleway")
        || marked("cycleway:both")
        || marked("cycleway:left")
        || marked("cycleway:right")
        || w.get(t, "bicycle") == Some("designated");
    let route = [
        "route_bicycle_icn",
        "route_bicycle_ncn",
        "route_bicycle_rcn",
        "route_bicycle_lcn",
        "lcn",
        "rcn",
        "ncn",
    ]
    .iter()
    .any(|k| w.get(t, k) == Some("yes"));
    let cars = match f.kind {
        _ if own => 1.0,
        Kind::Trunk => 2.2,
        Kind::Primary => 1.5,
        Kind::Secondary => 1.2,
        _ => 1.0,
    };
    let fear = match by {
        By::RoadBike => 1.0 + (cars - 1.0) * 0.4,
        By::GravelBike | By::MountainBike => 1.0 + (cars - 1.0) * 1.3,
        _ => cars,
    };
    // Gravel and mountain riders look for the unpaved.
    let taste = match by {
        By::GravelBike if f.surface.unpaved() || f.kind == Kind::Track => 1.0,
        By::GravelBike => 1.25,
        By::MountainBike if f.surface.unpaved() || matches!(f.kind, Kind::Track | Kind::Path) => 1.0,
        By::MountainBike => 1.5,
        _ => 1.0,
    };
    let rough = match (by, w.get(t, "mtb:scale").and_then(|s| s.chars().next())) {
        (By::MountainBike, Some('0'..='2') | None) => 1.0,
        (By::MountainBike, Some('3')) => 1.8,
        (_, None | Some('0')) => 1.0,
        (By::GravelBike, Some('1')) => 1.6,
        _ => 6.0,
    };
    fear * taste * rough * if route { 1.0 } else { 1.08 }
}

/// How hard a piece of a ride is, for a colour that never stands alone.
#[derive(Clone, Copy, PartialEq, Eq, Debug, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Hard {
    Easy,
    Some,
    Hard,
    Push,
}

#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Hardness {
    /// Metres from the start where the piece begins and ends.
    pub from: f64,
    pub to: f64,
    /// Percent, up is more than 0.
    pub slope: f32,
    pub climb: Hard,
    pub surface: Hard,
    pub traffic: Hard,
}

impl Hardness {
    pub fn worst(&self) -> Hard {
        self.climb.max(self.surface).max(self.traffic)
    }
}

/// Steepness, surface and traffic along a ride, piece by piece. A street is cut into parts of at most 250 m, so that a short
/// steep ramp is seen in a long one.
pub fn hardness(f: &Found) -> Vec<Hardness> {
    let along = super::along(&f.line);
    let mut out: Vec<Hardness> = vec![];
    for p in &f.pieces {
        let (a, b) = (p.from as usize, p.to as usize);
        let surface = match (f.by, p.surface) {
            _ if p.kind == Kind::Steps => Hard::Push,
            (_, Surface::Smooth | Surface::Stones | Surface::Unknown) => Hard::Easy,
            (By::MountainBike, Surface::Soft) => Hard::Hard,
            (By::MountainBike, _) => Hard::Easy,
            (By::GravelBike, Surface::Soft) => Hard::Hard,
            (By::GravelBike, Surface::Ground) => Hard::Some,
            (By::GravelBike, _) => Hard::Easy,
            (By::RoadBike, Surface::Cobbles) => Hard::Hard,
            (By::RoadBike, _) => Hard::Push,
            (_, Surface::Cobbles | Surface::Gravel) => Hard::Some,
            (_, Surface::Ground) => Hard::Hard,
            (_, Surface::Soft) => Hard::Push,
        };
        let traffic = match (p.kind, p.traffic.max(p.noise.saturating_sub(1))) {
            (Kind::Trunk | Kind::Motorway, _) | (_, 6..) => Hard::Hard,
            (Kind::Primary, _) | (_, 4..=5) => Hard::Some,
            _ => Hard::Easy,
        };
        let mut i = a;
        while i < b {
            let mut j = i + 1;
            while j < b && along[j] - along[i] < 250.0 {
                j += 1;
            }
            let slope = slope(f, &along, i, j);
            let climb = match slope {
                s if s < 3.0 => Hard::Easy,
                s if s < 6.0 => Hard::Some,
                s if s < 12.0 => Hard::Hard,
                _ => Hard::Push,
            };
            let h = Hardness {
                from: along[i],
                to: along[j],
                slope,
                climb,
                surface,
                traffic,
            };
            match out.last_mut() {
                Some(l) if (l.climb, l.surface, l.traffic) == (climb, surface, traffic) => {
                    let (x, y) = (l.to - l.from, h.to - h.from);
                    l.slope = ((l.slope as f64 * x + slope as f64 * y) / (x + y).max(1.0)) as f32;
                    l.to = h.to;
                }
                _ => out.push(h),
            }
            i = j;
        }
    }
    out
}

/// Percent between two points of the line, measured over at least 100 m where there is so much.
fn slope(f: &Found, along: &[f64], i: usize, j: usize) -> f32 {
    if f.heights.len() != f.line.len() {
        return 0.0;
    }
    let (mut a, mut b) = (i, j);
    while along[b] - along[a] < 100.0 && (a > 0 || b + 1 < along.len()) {
        a = a.saturating_sub(1);
        b = (b + 1).min(along.len() - 1);
    }
    let m = along[b] - along[a];
    if m < 40.0 {
        return 0.0;
    }
    ((f.heights[b] - f.heights[a]) as f64 / m * 100.0) as f32
}

/// The climb as a picture: (metres from the start, height in metres) at so many steps, evenly along the ride. Empty when no
/// height is known.
pub fn profile(f: &Found, steps: usize) -> Vec<(f64, f32)> {
    let along = super::along(&f.line);
    let all = along.last().copied().unwrap_or(0.0);
    if f.heights.len() != f.line.len() || all <= 0.0 || steps < 2 {
        return vec![];
    }
    let mut i = 1;
    (0..steps)
        .map(|n| {
            let m = all * n as f64 / (steps - 1) as f64;
            while i + 1 < along.len() && along[i] < m {
                i += 1;
            }
            let part = ((m - along[i - 1]) / (along[i] - along[i - 1]).max(1e-9)).clamp(0.0, 1.0) as f32;
            (m, f.heights[i - 1] + (f.heights[i] - f.heights[i - 1]) * part)
        })
        .collect()
}
