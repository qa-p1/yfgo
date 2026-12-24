//! What the tags of a street or a crossing say, in plain words. Worked out once for each set of tags.
use super::tags::{Tags, Words};
use crate::By;
use serde::{Deserialize, Serialize};

/// The kind of a street.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Kind {
    Motorway,
    Trunk,
    Primary,
    Secondary,
    Tertiary,
    /// A small road between places.
    Road,
    Residential,
    Living,
    Service,
    Track,
    Cycleway,
    Path,
    Footway,
    Pedestrian,
    Bridleway,
    Steps,
    Ferry,
    #[default]
    Other,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Hash, Serialize, Deserialize)]
pub enum Surface {
    #[default]
    Unknown,
    /// Asphalt and concrete.
    Smooth,
    /// Paving stones, bricks, wood, metal.
    Stones,
    Cobbles,
    Gravel,
    /// Earth, grass, rock.
    Ground,
    /// Sand and mud.
    Soft,
}

impl Surface {
    pub fn unpaved(self) -> bool {
        matches!(self, Surface::Gravel | Surface::Ground | Surface::Soft)
    }
    pub fn read(word: &str) -> Self {
        match word {
            "asphalt" | "concrete" | "paved" => Surface::Smooth,
            "paving_stones" | "wood" | "metal" | "grass_paver" => Surface::Stones,
            "cobblestone" | "sett" => Surface::Cobbles,
            "unpaved" | "gravel" | "compacted" | "fine_gravel" | "pebblestone" | "laterite" => Surface::Gravel,
            "ground" | "dirt" | "grass" | "earth" | "clay" | "rock" | "stone" => Surface::Ground,
            "sand" | "mud" => Surface::Soft,
            _ => Surface::Unknown,
        }
    }
}

/// What a street is. Classes go from 0, nothing known, to 6.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct Facts {
    pub kind: Kind,
    /// A ramp from one street to another.
    pub link: bool,
    pub surface: Surface,
    /// The signs along and against the street in km/h, 0 when not known.
    pub limits: (u8, u8),
    pub lit: Option<bool>,
    pub toll: bool,
    pub bridge: bool,
    pub tunnel: bool,
    pub roundabout: bool,
    pub noise: u8,
    pub traffic: u8,
    /// Trees and water beside it.
    pub green: u8,
    pub town: u8,
    pub lanes: u8,
    /// Where vehicles may go: 1 along it, -1 against it, 0 both.
    pub one_way: i8,
}

impl Facts {
    pub fn of(t: &Tags) -> Self {
        let w = Words::streets();
        let is = |k: &str| w.get(t, k);
        let word = is("highway").unwrap_or(match is("route") {
            Some("ferry") => "ferry",
            _ => "",
        });
        let base = word.trim_end_matches("_link");
        let class = |k: &str| is(k).and_then(|c| c.parse::<u8>().ok()).unwrap_or(0);
        let kind = match base {
            "motorway" => Kind::Motorway,
            "trunk" => Kind::Trunk,
            "primary" => Kind::Primary,
            "secondary" => Kind::Secondary,
            "tertiary" => Kind::Tertiary,
            "unclassified" | "road" => Kind::Road,
            "residential" => Kind::Residential,
            "living_street" => Kind::Living,
            "service" | "busway" | "services" | "rest_area" => Kind::Service,
            "track" => Kind::Track,
            "cycleway" => Kind::Cycleway,
            "path" | "via_ferrata" => Kind::Path,
            "footway" | "corridor" | "platform" | "elevator" => Kind::Footway,
            "pedestrian" => Kind::Pedestrian,
            "bridleway" => Kind::Bridleway,
            "steps" => Kind::Steps,
            "ferry" => Kind::Ferry,
            _ => Kind::Other,
        };
        let roundabout = matches!(is("junction"), Some("roundabout" | "circular"));
        let one = is("oneway").or((roundabout || (kind == Kind::Motorway && word == "motorway")).then_some("yes"));
        let limit = |k: &str| {
            is(k).and_then(|m| match m {
                "urban" => Some(50),
                "rural" => Some(90),
                m => m.parse::<u8>().ok(),
            })
        };
        let both = limit("maxspeed").or_else(|| limit("zone:maxspeed")).unwrap_or(0);
        let yes = |k: &str| is(k).is_some_and(|v| v != "no");
        Facts {
            kind,
            link: word != base,
            surface: is("surface").map_or(Surface::Unknown, Surface::read),
            limits: (
                limit("maxspeed:forward").unwrap_or(both),
                limit("maxspeed:backward").unwrap_or(both),
            ),
            lit: is("lit").map(|l| l != "no"),
            toll: is("toll") == Some("yes"),
            bridge: yes("bridge"),
            tunnel: yes("tunnel") && is("tunnel") != Some("building_passage"),
            roundabout,
            noise: class("estimated_noise_class"),
            traffic: class("estimated_traffic_class"),
            green: class("estimated_forest_class").max(class("estimated_river_class")),
            town: class("estimated_town_class"),
            lanes: is("lanes").and_then(|l| l.parse::<f32>().ok()).unwrap_or(0.0) as u8,
            one_way: match one {
                Some("yes" | "true" | "1") => 1,
                Some("-1") => -1,
                _ => 0,
            },
        }
    }

    /// Streets that are wide and loud.
    pub fn big(&self) -> bool {
        self.kind <= Kind::Secondary
    }
    pub fn loud(&self) -> bool {
        self.kind <= Kind::Primary
    }
    /// How far from both ends of a long way a street of this size is still looked at.
    pub fn rank(&self) -> u8 {
        match self.kind {
            Kind::Motorway | Kind::Trunk | Kind::Ferry => 4,
            Kind::Primary => 3,
            Kind::Secondary => 2,
            Kind::Tertiary => 1,
            _ => 0,
        }
    }
}

/// What stands at a crossing or in the middle of a street.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct NodeFacts {
    pub signal: bool,
    /// People cross here.
    pub zebra: bool,
    pub railway: bool,
    pub camera: bool,
    pub bump: bool,
    pub stop: bool,
    pub toll: bool,
    /// The place where a motorway is left.
    pub exit: bool,
    pub gate: bool,
    pub no_car: bool,
    pub no_motorbike: bool,
    pub no_bike: bool,
    pub no_foot: bool,
    /// Something that wheels do not pass: a high kerb, a stile, a turnstile.
    pub no_wheels: bool,
    pub ford: bool,
}

impl NodeFacts {
    pub fn of(t: &Tags) -> Self {
        let w = Words::crossings();
        let is = |k: &str| w.get(t, k);
        let highway = is("highway");
        let barrier = is("barrier").unwrap_or("no");
        let closed = |keys: &[&str]| match keys.iter().find_map(|k| is(k)) {
            Some("no" | "private" | "agricultural" | "forestry" | "military") => Some(true),
            Some(_) => Some(false),
            None => None,
        };
        let solid = matches!(
            barrier,
            "fence" | "wall" | "hedge" | "guard_rail" | "ditch" | "debris" | "fallen_tree" | "windfall" | "tree"
        );
        let narrow = matches!(
            barrier,
            "stile" | "turnstile" | "full-height_turnstile" | "kissing_gate" | "horse_stile" | "footgate"
        );
        let posts = matches!(
            barrier,
            "bollard"
                | "block"
                | "cycle_barrier"
                | "log"
                | "chain"
                | "bus_trap"
                | "jersey_barrier"
                | "rope"
                | "motorcycle_barrier"
                | "bar"
                | "barrier"
                | "chicane"
                | "door"
        );
        NodeFacts {
            signal: highway == Some("traffic_signals") || is("crossing") == Some("traffic_signals"),
            zebra: highway == Some("crossing"),
            railway: is("railway") == Some("level_crossing"),
            camera: highway == Some("speed_camera"),
            bump: is("traffic_calming").is_some_and(|c| {
                matches!(
                    c,
                    "bump" | "hump" | "table" | "yes" | "cushion" | "rumble_strip" | "dip" | "double_dip"
                )
            }),
            stop: matches!(highway, Some("stop" | "give_way")),
            toll: barrier == "toll_booth" || matches!(highway, Some("toll_gantry" | "toll_bridge")),
            exit: highway == Some("motorway_junction"),
            gate: barrier.ends_with("gate") || matches!(barrier, "sally_port" | "border_control" | "checkpoint"),
            no_car: closed(&["motorcar", "motor_vehicle", "vehicle", "access"]).unwrap_or(solid || narrow || posts),
            no_motorbike: closed(&["motorcycle", "motor_vehicle", "vehicle", "access"])
                .unwrap_or(solid || narrow || matches!(barrier, "motorcycle_barrier" | "cycle_barrier" | "door")),
            no_bike: closed(&["bicycle", "vehicle", "access"]).unwrap_or(solid || narrow),
            no_foot: closed(&["foot", "access"]).unwrap_or(solid),
            no_wheels: is("wheelchair") == Some("no")
                || (is("wheelchair").is_none() && (narrow || solid || is("kerb") == Some("raised"))),
            ford: is("ford") == Some("yes"),
        }
    }

    pub fn closed_for(&self, by: By) -> bool {
        match by {
            By::Car => self.no_car,
            By::Motorbike => self.no_motorbike,
            By::Walk | By::Transit => self.no_foot,
            By::Wheels => self.no_foot || self.no_wheels,
            _ => self.no_bike,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_street_in_plain_words() {
        let t = Words::streets().tags(&[
            ("highway", "trunk_link"),
            ("surface", "asphalt"),
            ("maxspeed", "60"),
            ("lit", "no"),
            ("oneway", "-1"),
            ("bridge", "yes"),
        ]);
        let f = Facts::of(&t);
        assert_eq!((f.kind, f.link, f.surface), (Kind::Trunk, true, Surface::Smooth));
        assert_eq!((f.limits, f.lit, f.one_way), ((60, 60), Some(false), -1));
        assert!(f.bridge && !f.tunnel && f.big() && f.loud());
    }

    #[test]
    fn a_bollard_stops_a_car_and_no_bicycle() {
        let c = |l: &[(&str, &str)]| NodeFacts::of(&Words::crossings().tags(l));
        let b = c(&[("barrier", "bollard")]);
        assert!(b.closed_for(By::Car) && !b.closed_for(By::Bike) && !b.closed_for(By::Walk));
        assert!(!c(&[("barrier", "gate")]).closed_for(By::Car));
        assert!(c(&[("barrier", "gate"), ("access", "private")]).closed_for(By::Car));
        assert!(c(&[("barrier", "stile")]).closed_for(By::Wheels));
        assert!(c(&[("highway", "traffic_signals")]).signal);
    }
}
