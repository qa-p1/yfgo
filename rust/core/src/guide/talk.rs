//! What the voice says. The words of each language are in `assets/talk/<language>.json`, so a new language is one new file.
use crate::route::{Act, Step};
use crate::{Error, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// How distances are said and shown.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Serialize, Deserialize)]
pub enum Units {
    #[default]
    Metres,
    /// Miles and yards.
    Yards,
    /// Miles and feet.
    Feet,
}

/// Every sentence that a language must have. `{…}` stands for what is put in.
pub const WORDS: &[&str] = &[
    "start",
    "start_on",
    "north",
    "north_east",
    "east",
    "south_east",
    "south",
    "south_west",
    "west",
    "north_west",
    "left",
    "right",
    "slight_left",
    "slight_right",
    "sharp_left",
    "sharp_right",
    "u_turn",
    "keep_left",
    "keep_right",
    "exit_left",
    "exit_right",
    "merge",
    "straight",
    "roundabout",
    "exit",
    "ferry",
    "stairs_up",
    "stairs_down",
    "onto",
    "toward",
    "after",
    "at",
    "before",
    "in",
    "then",
    "go_on",
    "continue_on",
    "continue",
    "stop",
    "stop_left",
    "stop_right",
    "arrive",
    "arrive_left",
    "arrive_right",
    "arrive_soon",
    "stop_soon",
    "new_way",
    "turn_around",
    "lost",
    "found",
    "camera",
    "camera_limit",
    "bump",
    "school",
    "railway",
    "bend_left",
    "bend_right",
    "zebra",
    "limit",
    "slow_down",
];

/// The distances. Each has the forms of [`plural`].
pub const DISTANCES: &[&str] = &["metre", "kilometre", "yard", "foot", "mile"];

/// The words of one language.
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
pub struct Talk {
    /// Such as `hi`.
    pub language: String,
    /// The name of the language in the language itself.
    pub name: String,
    /// What stands between whole and part: `1.5` or `1,5`.
    pub point: String,
    pub words: BTreeMap<String, String>,
    /// "first" to "eighth", as they stand before the exit of a roundabout.
    pub exits: Vec<String>,
    /// "300 metres" with `{n}`, for each form that the language has: `one`, `two`, `few`, `many`, `other`.
    pub distances: BTreeMap<String, BTreeMap<String, String>>,
}

/// Which form of a word goes with a number, by the rules of the Unicode people. `part` says that it has a decimal part.
pub fn plural(language: &str, n: f64, part: bool) -> &'static str {
    let i = n as u64;
    let (ten, hundred) = (i % 10, i % 100);
    match language {
        "ru" | "uk" => match (ten, hundred) {
            _ if part => "other",
            (1, h) if h != 11 => "one",
            (2..=4, h) if !(12..=14).contains(&h) => "few",
            _ => "many",
        },
        "pl" => match (ten, hundred) {
            _ if part => "other",
            _ if i == 1 => "one",
            (2..=4, h) if !(12..=14).contains(&h) => "few",
            _ => "many",
        },
        "ar" => match (i, hundred) {
            _ if part => "other",
            (1, _) => "one",
            (2, _) => "two",
            (_, 3..=10) => "few",
            (_, 11..=99) => "many",
            _ => "other",
        },
        "ja" | "zh" | "ko" | "th" | "vi" | "id" | "tr" => "other",
        "fr" | "pt" if n < 2.0 => "one",
        "hi" | "bn" | "gu" | "pa" if n <= 1.0 => "one",
        _ if n == 1.0 => "one",
        _ => "other",
    }
}

/// A landmark that is used in a sentence.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Landmark {
    pub name: String,
    pub how: How,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub enum How {
    /// It is passed shortly before the turn.
    After,
    /// It stands on the corner.
    At,
    /// It lies behind the turn: too far if you reach it.
    Before,
}

fn fill(text: &str, with: &[(&str, &str)]) -> String {
    // Put in once and in one go, so that a name with `{act}` in it stays a name.
    let mut out = String::new();
    let mut rest = text;
    while let Some(i) = rest.find('{') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let Some(end) = rest.find('}') else { break };
        match with.iter().find(|w| w.0 == &rest[1..end]) {
            Some(w) => out.push_str(w.1),
            None => out.push_str(&rest[..=end]),
        }
        rest = &rest[end + 1..];
    }
    out.push_str(rest);
    out
}

/// The first letter large.
fn sentence(t: &str) -> String {
    let mut c = t.chars();
    match c.next() {
        Some(f) => f.to_uppercase().chain(c).collect(),
        None => String::new(),
    }
}

impl Talk {
    /// Reads a file of words. A file in which a sentence is missing is not taken.
    pub fn load(json: &str) -> Result<Self> {
        let t: Talk = serde_json::from_str(json).map_err(|e| Error::Broken(format!("words of a language: {e}")))?;
        for w in WORDS {
            if t.words.get(*w).is_none_or(|x| x.trim().is_empty()) {
                return Err(Error::Broken(format!("{} has no words for {w}", t.language)));
            }
        }
        if t.exits.len() != 8 || t.exits.iter().any(|x| x.trim().is_empty()) {
            return Err(Error::Broken(format!("{} cannot count exits", t.language)));
        }
        for d in DISTANCES {
            if t.distances.get(*d).is_none_or(|x| !x.contains_key("other")) {
                return Err(Error::Broken(format!("{} has no words for {d}", t.language)));
            }
        }
        Ok(t)
    }

    pub fn word(&self, key: &str) -> &str {
        self.words.get(key).map(String::as_str).unwrap_or_default()
    }

    /// A whole sentence without anything put in.
    pub fn plain(&self, key: &str) -> String {
        sentence(self.word(key))
    }

    pub fn with(&self, key: &str, with: &[(&str, &str)]) -> String {
        sentence(&fill(self.word(key), with))
    }

    fn count(&self, what: &str, n: f64, part: bool) -> String {
        let number = if part {
            format!("{n:.1}").replace('.', &self.point)
        } else {
            format!("{n:.0}")
        };
        let forms = self.distances.get(what);
        let form = plural(&self.language, n, part);
        let text = forms.and_then(|f| f.get(form).or_else(|| f.get("other")));
        fill(text.map(String::as_str).unwrap_or("{n}"), &[("n", &number)])
    }

    /// A distance as somebody says it: "50 metres", "1.5 kilometres".
    pub fn distance(&self, metres: f64, units: Units) -> String {
        let whole = |v: f64, step: f64| ((v / step).round() * step).max(step);
        let small = |v: f64| match v {
            v if v < 95.0 => whole(v, 10.0),
            v if v < 475.0 => whole(v, 50.0),
            v => whole(v, 100.0),
        };
        let large = |v: f64| {
            let v = if v < 9.95 { (v * 10.0).round() / 10.0 } else { v.round() };
            (v, v.fract() > 0.05)
        };
        match units {
            Units::Metres if metres < 950.0 => self.count("metre", small(metres), false),
            Units::Metres => {
                let (v, part) = large(metres / 1000.0);
                self.count("kilometre", v, part)
            }
            Units::Yards if metres < 320.0 => self.count("yard", small(metres * 1.093_613), false),
            Units::Feet if metres < 240.0 => self.count("foot", small(metres * 3.280_84), false),
            _ => {
                let (v, part) = large(metres / 1609.344);
                self.count("mile", v, part)
            }
        }
    }

    /// "turn left after the temple onto Janpath", without the distance and in small letters.
    pub fn act(&self, s: &Step, mark: Option<&Landmark>, short: bool) -> String {
        let key = match s.act {
            Act::Start | Act::Straight => "straight",
            Act::SlightLeft => "slight_left",
            Act::Left => "left",
            Act::SharpLeft => "sharp_left",
            Act::SlightRight => "slight_right",
            Act::Right => "right",
            Act::SharpRight => "sharp_right",
            Act::UTurn => "u_turn",
            Act::KeepLeft => "keep_left",
            Act::KeepRight => "keep_right",
            Act::ExitLeft => "exit_left",
            Act::ExitRight => "exit_right",
            Act::Merge => "merge",
            Act::Roundabout => "roundabout",
            Act::Ferry => "ferry",
            Act::StairsUp => "stairs_up",
            Act::StairsDown => "stairs_down",
            Act::Stop => match s.side {
                -1 => "stop_left",
                1 => "stop_right",
                _ => "stop",
            },
            Act::Arrive => match s.side {
                -1 => "arrive_left",
                1 => "arrive_right",
                _ => "arrive",
            },
        };
        let mut t = fill(self.word(key), &[("n", &self.count_exit(s.exit))]);
        if short || matches!(s.act, Act::Stop | Act::Arrive) {
            return t;
        }
        if let Some(m) = mark {
            let how = match m.how {
                How::After => "after",
                How::At => "at",
                How::Before => "before",
            };
            // A landmark is easier to find than a name on a sign. One of them is enough.
            return fill(self.word(how), &[("act", &t), ("place", &m.name)]);
        }
        let street = if s.name.is_empty() { &s.number } else { &s.name };
        if !s.toward.is_empty()
            && matches!(
                s.act,
                Act::ExitLeft | Act::ExitRight | Act::KeepLeft | Act::KeepRight | Act::Merge
            )
        {
            t = fill(self.word("toward"), &[("act", &t), ("place", &s.toward)]);
        } else if !street.is_empty() {
            // Where the street goes first in the sentence, two places in a row would be hard to follow.
            let first = self.word("onto").starts_with("{street}") && s.act == Act::Roundabout;
            t = if first {
                format!("{t}, {street}")
            } else {
                fill(self.word("onto"), &[("act", &t), ("street", street)])
            };
        }
        t
    }

    fn count_exit(&self, n: u8) -> String {
        let n = n.max(1);
        self.exits.get(n as usize - 1).cloned().unwrap_or_else(|| n.to_string())
    }

    /// "take the second exit", right before the roundabout.
    pub fn exit(&self, n: u8) -> String {
        fill(self.word("exit"), &[("n", &self.count_exit(n))])
    }

    /// The first sentence of a trip: "Go north on Janpath".
    pub fn start(&self, heading: f64, street: &str) -> String {
        const WINDS: [&str; 8] = [
            "north",
            "north_east",
            "east",
            "south_east",
            "south",
            "south_west",
            "west",
            "north_west",
        ];
        let wind = self.word(WINDS[((heading.rem_euclid(360.0) + 22.5) / 45.0) as usize % 8]);
        if street.is_empty() {
            self.with("start", &[("direction", wind)])
        } else {
            self.with("start_on", &[("direction", wind), ("street", street)])
        }
    }
}
