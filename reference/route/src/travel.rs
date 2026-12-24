//! How somebody moves, and what a street costs them. All times are in seconds.
use crate::tags::{Tags, Words};

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash)]
pub enum By {
    Car,
    Bike,
    Walk,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Hash)]
pub enum Wish {
    Fast,
    Short,
    /// Away from loud roads. Uses the noise, traffic and green classes in the files.
    Quiet,
}

/// What matters of a street's tags. Made once per kind of street and kept.
#[derive(Clone, Copy, Debug, Default)]
pub struct Way {
    /// Seconds per metre along the street, and against it. 0 is not allowed.
    pub along: f32,
    pub against: f32,
    /// How much longer it feels, 1 is no difference.
    pub along_feels: f32,
    pub limit: u8,
    pub big: bool,
}

pub fn way(w: &Words, t: &Tags, by: By, wish: Wish) -> Way {
    let is = |k: &str| w.get(t, k);
    let Some(kind) = is("highway").or(is("route").filter(|r| *r == "ferry")) else {
        return Way::default();
    };
    let link = kind.ends_with("_link");
    let base = kind.trim_end_matches("_link");
    // Speeds in km/h when nothing is known.
    let mut v: f32 = match (by, base) {
        (By::Car, "motorway") => 100.0,
        (By::Car, "trunk") => 72.0,
        (By::Car, "primary") => 50.0,
        (By::Car, "secondary") => 43.0,
        (By::Car, "tertiary") => 36.0,
        (By::Car, "unclassified" | "road") => 28.0,
        (By::Car, "residential") => 22.0,
        (By::Car, "living_street") => 10.0,
        (By::Car, "service" | "ferry") => 12.0,
        (By::Car, "track") => 10.0,
        (By::Bike, "motorway" | "steps" | "corridor") => 0.0,
        (By::Bike, "trunk" | "footway" | "pedestrian" | "ferry") => 8.0,
        (By::Bike, "path" | "track" | "bridleway") => 12.0,
        (By::Bike, "cycleway") => 19.0,
        (
            By::Bike,
            "primary" | "secondary" | "tertiary" | "unclassified" | "residential" | "road",
        ) => 17.0,
        (By::Bike, "service" | "living_street") => 14.0,
        (By::Walk, "motorway") => 0.0,
        (By::Walk, "steps") => 2.6,
        (By::Walk, "ferry") => 8.0,
        (
            By::Walk,
            "construction" | "proposed" | "abandoned" | "raceway" | "via_ferrata" | "bus_stop"
            | "rest_area" | "services",
        ) => 0.0,
        (By::Walk, _) => 4.8,
        _ => 0.0,
    };
    if link && by == By::Car {
        v *= 0.7;
    }
    let mut limit = 0;
    if let Some(m) = is("maxspeed").and_then(|m| match m {
        "urban" => Some(50.0),
        "rural" => Some(90.0),
        m => m.parse::<f32>().ok(),
    }) {
        limit = m as u8;
        if by == By::Car && v > 0.0 {
            v = v.min(m * 0.92).max((m * 0.62).min(v * 1.35));
        }
    }
    if by == By::Car && v > 0.0 {
        // Towns are slower than their signs: crossings, lights, people.
        let town = is("estimated_town_class")
            .and_then(|c| c.parse::<f32>().ok())
            .unwrap_or(0.0);
        v *= 1.0 - 0.075 * town;
    }
    if matches!(
        is("surface"),
        Some(
            "unpaved"
                | "gravel"
                | "ground"
                | "dirt"
                | "sand"
                | "mud"
                | "grass"
                | "earth"
                | "cobblestone"
        )
    ) {
        v *= match by {
            By::Car => 0.6,
            By::Bike => 0.7,
            By::Walk => 0.95,
        };
    }
    // Who may use it: the word for the one who moves wins over the word for all.
    let own: &[&str] = match by {
        By::Car => &["motorcar", "motor_vehicle", "vehicle", "access"],
        By::Bike => &["bicycle", "vehicle", "access"],
        By::Walk => &["foot", "access"],
    };
    match own.iter().find_map(|k| is(k)) {
        Some(
            "no" | "private" | "agricultural" | "forestry" | "psv" | "hov" | "military"
            | "delivery",
        ) => v = 0.0,
        Some("dismount") => v = v.min(5.0),
        Some("yes" | "designated" | "permissive") if v == 0.0 && base != "motorway" => {
            v = if by == By::Bike { 14.0 } else { 4.8 }
        }
        Some("destination" | "customers") => v *= 0.5,
        _ => {}
    }
    if v <= 0.0 {
        return Way::default();
    }
    let round = is("junction") == Some("roundabout");
    let one = is("oneway").or(if round || (base == "motorway" && !link) {
        Some("yes")
    } else {
        None
    });
    let (mut fore, mut back) = match one {
        Some("yes" | "true" | "1") => (true, false),
        Some("-1") => (false, true),
        _ => (true, true),
    };
    if by == By::Walk
        || (by == By::Bike
            && (is("oneway:bicycle") == Some("no")
                || matches!(
                    is("cycleway"),
                    Some("opposite" | "opposite_lane" | "opposite_track")
                )))
    {
        (fore, back) = (true, true);
    }
    let class = |k: &str| is(k).and_then(|c| c.parse::<f32>().ok()).unwrap_or(0.0);
    let loud = matches!(base, "motorway" | "trunk" | "primary");
    let feels = match wish {
        Wish::Fast => 1.0,
        Wish::Short => v / 20.0,
        Wish::Quiet => {
            (1.0 + class("estimated_noise_class") * 0.16 + class("estimated_traffic_class") * 0.14
                - class("estimated_forest_class") * 0.05
                - class("estimated_river_class") * 0.05)
                .max(0.6)
                * if loud {
                    2.4
                } else if matches!(base, "secondary") {
                    1.5
                } else {
                    1.0
                }
        }
    };
    let s = 3.6 / v;
    Way {
        along: if fore { s } else { 0.0 },
        against: if back { s } else { 0.0 },
        along_feels: feels,
        limit,
        big: loud || base == "secondary",
    }
}
