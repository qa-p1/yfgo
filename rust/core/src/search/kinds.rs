//! Every kind of place, from `assets/kinds.json`: its icon, how far people go for it, and its words in 25 languages.
use crate::search::words::{latin, plain};
use serde::Deserialize;
use std::collections::HashMap;
use std::sync::OnceLock;

/// A kind, by its number in the list of this version of the app. On disk kinds are kept by name.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, PartialOrd, Ord)]
pub struct Kind(pub u16);

#[derive(Debug)]
pub struct About {
    pub id: String,
    /// Phosphor, as in `packages/yf_kit`.
    pub icon: String,
    /// Metres. A place this far away counts a third of one right here.
    pub reach: f64,
    pub group: String,
    pub words: HashMap<String, Vec<String>>,
}

#[derive(Debug)]
pub struct FlagAbout {
    pub id: String,
    pub icon: String,
}

#[derive(Deserialize)]
struct File {
    flags: Vec<RawFlag>,
    kinds: Vec<Raw>,
}
#[derive(Deserialize)]
struct RawFlag {
    id: String,
    icon: String,
    words: Vec<String>,
}
#[derive(Deserialize)]
struct Raw {
    id: String,
    icon: String,
    reach: f64,
    group: String,
    osm: Vec<String>,
    overture: Vec<String>,
    words: HashMap<String, Vec<String>>,
}

/// One word of a kind.
struct Word {
    plain: String,
    kind: Kind,
    language: String,
    /// 0 is the first word of its language, the one that is shown.
    place: usize,
}

pub struct Kinds {
    list: Vec<About>,
    flags: Vec<FlagAbout>,
    by_id: HashMap<String, Kind>,
    osm: HashMap<String, Kind>,
    overture: HashMap<String, Kind>,
    /// Sorted by the plain word.
    words: Vec<Word>,
    flag_words: HashMap<String, u32>,
}

const EVERYDAY: [&str; 24] = [
    "cafe",
    "tea",
    "restaurant",
    "fast_food",
    "bakery",
    "bar",
    "pharmacy",
    "hospital",
    "atm",
    "bank",
    "toilets",
    "water",
    "fuel",
    "parking",
    "metro",
    "train",
    "bus_stop",
    "supermarket",
    "convenience",
    "market",
    "hotel",
    "park",
    "temple",
    "sight",
];

/// The kinds of this app.
pub fn kinds() -> &'static Kinds {
    static LIST: OnceLock<Kinds> = OnceLock::new();
    LIST.get_or_init(|| {
        // The file is part of the app and a test reads it, so it is never broken here.
        let raw: File = serde_json::from_str(include_str!("../../../../assets/kinds.json")).unwrap_or(File {
            flags: vec![],
            kinds: vec![],
        });
        Kinds::new(raw)
    })
}

impl Kinds {
    fn new(raw: File) -> Self {
        let mut k = Kinds {
            list: vec![],
            flags: vec![],
            by_id: HashMap::new(),
            osm: HashMap::new(),
            overture: HashMap::new(),
            words: vec![],
            flag_words: HashMap::new(),
        };
        for (i, r) in raw.kinds.into_iter().enumerate() {
            let kind = Kind(i as u16);
            k.by_id.insert(r.id.clone(), kind);
            k.osm.extend(r.osm.into_iter().map(|o| (o, kind)));
            k.overture.extend(r.overture.into_iter().map(|o| (o, kind)));
            for (language, words) in &r.words {
                for (place, w) in words.iter().enumerate() {
                    let p = plain(w);
                    let l = latin(&p).into_owned();
                    let foreign = l != p;
                    let mut put = |plain| {
                        k.words.push(Word {
                            plain,
                            kind,
                            language: language.clone(),
                            place,
                        })
                    };
                    put(p);
                    if foreign {
                        put(l);
                    }
                }
            }
            k.list.push(About {
                id: r.id,
                icon: r.icon,
                reach: r.reach,
                group: r.group,
                words: r.words,
            });
        }
        k.words.sort_by(|a, b| a.plain.cmp(&b.plain));
        for (i, f) in raw.flags.into_iter().enumerate() {
            for w in f.words {
                k.flag_words.insert(plain(&w), 1 << i);
            }
            k.flags.push(FlagAbout { id: f.id, icon: f.icon });
        }
        k
    }

    pub fn all(&self) -> impl Iterator<Item = (Kind, &About)> {
        self.list.iter().enumerate().map(|(i, a)| (Kind(i as u16), a))
    }

    pub fn about(&self, k: Kind) -> &About {
        // A kind is only made from this list; the last one is "place".
        &self.list[(k.0 as usize).min(self.list.len() - 1)]
    }

    pub fn named(&self, id: &str) -> Option<Kind> {
        self.by_id.get(id).copied()
    }

    /// The kind of an OpenStreetMap place, by the values of its main tags, the best first.
    pub fn of_osm(&self, values: &[&str]) -> Kind {
        values
            .iter()
            .find_map(|v| self.osm.get(*v))
            .copied()
            .unwrap_or(self.other())
    }

    /// The kind of an Overture category. What is not in the list is guessed by its end.
    pub fn of_overture(&self, category: &str) -> Kind {
        if let Some(k) = self.overture.get(category) {
            return *k;
        }
        let end = |t: &str| category.ends_with(t);
        let id = if end("restaurant") {
            "restaurant"
        } else if end("school") {
            "school"
        } else if end("store") || end("shop") || end("supplies") {
            "shop"
        } else if end("museum") {
            "museum"
        } else if end("doctor") || end("ologist") || end("surgeon") {
            "doctor"
        } else if end("church") {
            "church"
        } else if end("temple") {
            "temple"
        } else if end("service") || end("services") || end("agency") || end("contractor") || end("company") {
            "office"
        } else {
            "place"
        };
        self.named(id).unwrap_or(self.other())
    }

    pub fn other(&self) -> Kind {
        Kind(self.list.len().saturating_sub(1) as u16)
    }

    /// The word for a kind on screen.
    pub fn title(&self, k: Kind, language: &str) -> &str {
        let a = self.about(k);
        a.words
            .get(language)
            .or_else(|| a.words.get("en"))
            .and_then(|w| w.first())
            .map_or(a.id.as_str(), |w| w.as_str())
    }

    /// The kind that a word means, in any language. A person's own language is asked first.
    pub fn by_word(&self, word: &str, languages: &[&str]) -> Option<Kind> {
        let from = self.words.partition_point(|w| w.plain.as_str() < word);
        self.words[from..]
            .iter()
            .take_while(|w| w.plain == word)
            // A short word of a far language is more often a part of a name.
            .filter(|w| word.chars().count() > 2 || !word.is_ascii() || languages.contains(&w.language.as_str()))
            .min_by_key(|w| {
                let l = languages.iter().position(|l| *l == w.language).unwrap_or(99);
                (l, w.place, w.kind)
            })
            .map(|w| w.kind)
    }

    /// Kinds with a word that begins like this, the best first, each once. Only for the languages given.
    pub fn starting(&self, start: &str, languages: &[&str]) -> Vec<Kind> {
        if start.is_empty() {
            return vec![];
        }
        let from = self.words.partition_point(|w| w.plain.as_str() < start);
        let mut l: Vec<(usize, usize, usize, Kind)> = self.words[from..]
            .iter()
            .take_while(|w| w.plain.starts_with(start))
            .filter_map(|w| {
                let l = languages.iter().position(|l| *l == w.language)?;
                let rest = w.plain.len() - start.len();
                // What people look for every day comes before churches and charts.
                let rare = if EVERYDAY.contains(&self.about(w.kind).id.as_str()) {
                    0
                } else {
                    3
                };
                Some((usize::from(rest > 0), l + w.place.min(1) + rare, rest, w.kind))
            })
            .collect();
        l.sort_unstable();
        let mut seen = std::collections::HashSet::new();
        l.into_iter().map(|w| w.3).filter(|k| seen.insert(*k)).collect()
    }

    /// The longest word or words at the start of `words` that are a kind, and how many words that took.
    pub fn at_start(&self, words: &[&str], languages: &[&str]) -> Option<(Kind, usize)> {
        (1..=words.len().min(4)).rev().find_map(|n| {
            let w = words[..n].join(" ");
            self.by_word(&w, languages).map(|k| (k, n))
        })
    }

    pub fn flags(&self) -> &[FlagAbout] {
        &self.flags
    }

    /// The filter that these words ask for, such as "pure veg", as its bit.
    pub fn flag_by_word(&self, words: &str) -> Option<u32> {
        self.flag_words.get(words).copied()
    }

    pub fn flag(&self, id: &str) -> u32 {
        self.flags.iter().position(|f| f.id == id).map_or(0, |i| 1 << i)
    }
}

/// The languages that people use at a place, for its everyday words. Rough boxes are enough: it only decides which
/// words come up after two letters.
pub fn languages_at(at: crate::Point) -> &'static [&'static str] {
    const L: [(f64, f64, f64, f64, &[&str]); 24] = [
        (74.0, 29.5, 76.9, 32.6, &["pa", "hi"]),
        (68.0, 20.1, 74.5, 24.7, &["gu", "hi"]),
        (72.6, 15.6, 80.9, 22.0, &["mr", "hi"]),
        (76.2, 8.0, 80.4, 13.6, &["ta", "te", "hi"]),
        (77.0, 12.6, 84.8, 19.9, &["te", "hi", "ta"]),
        (85.8, 20.5, 92.7, 27.2, &["bn", "hi"]),
        (68.1, 6.5, 97.4, 35.6, &["hi", "ur"]),
        (60.8, 23.6, 77.8, 37.1, &["ur", "pa"]),
        (-9.6, 35.9, 3.4, 43.8, &["es", "pt"]),
        (-118.0, -56.0, -66.0, 32.7, &["es"]),
        (-74.0, -34.0, -34.0, 5.3, &["pt", "es"]),
        (2.5, 50.7, 7.3, 53.6, &["nl", "fr", "de"]),
        (-5.2, 42.3, 7.0, 51.1, &["fr"]),
        (5.9, 45.8, 17.2, 55.1, &["de"]),
        (6.6, 35.4, 18.6, 47.1, &["it"]),
        (14.1, 49.0, 24.2, 54.9, &["pl"]),
        (25.6, 35.8, 44.8, 42.2, &["tr"]),
        (22.1, 44.3, 40.3, 52.4, &["uk", "ru"]),
        (27.0, 41.0, 180.0, 82.0, &["ru"]),
        (-17.0, 12.0, 60.0, 37.5, &["ar", "fr"]),
        (95.0, -11.0, 141.0, 6.0, &["id"]),
        (102.1, 8.2, 109.6, 23.4, &["vi", "th"]),
        (97.3, 5.6, 105.7, 20.5, &["th"]),
        (128.0, 30.0, 146.0, 45.6, &["ja"]),
    ];
    if (73.4..135.1).contains(&at.0) && (18.0..53.6).contains(&at.1) && !(68.1..97.4).contains(&at.0) {
        let japan = (128.6..146.0).contains(&at.0) && at.1 < 45.6;
        let vietnam = at.0 < 109.6 && at.1 < 23.0;
        if !japan && !vietnam {
            return &["zh"];
        }
    }
    L.iter()
        .find(|b| (b.0..b.2).contains(&at.0) && (b.1..b.3).contains(&at.1))
        .map_or(&[], |b| b.4)
}

#[cfg(test)]
mod tests {
    use super::*;

    const LANGUAGES: [&str; 25] = [
        "en", "hi", "pa", "bn", "ta", "te", "mr", "gu", "ur", "es", "fr", "de", "pt", "it", "nl", "pl", "tr", "ar",
        "ru", "uk", "id", "vi", "th", "ja", "zh",
    ];

    #[test]
    fn every_kind_has_an_icon_of_the_kit_and_words_in_25_languages() {
        let icons = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../packages/yf_kit/lib/src/icons.dart"
        ))
        .unwrap();
        let k = kinds();
        assert!(k.list.len() > 130);
        assert_eq!(k.about(k.other()).id, "place");
        for (_, a) in k.all() {
            assert!(
                icons.contains(&format!("static const {} ", a.icon)),
                "{} {}",
                a.id,
                a.icon
            );
            assert!(a.reach >= 1000.0, "{}", a.id);
            for l in LANGUAGES {
                assert!(
                    a.words
                        .get(l)
                        .is_some_and(|w| !w.is_empty() && w.iter().all(|w| !plain(w).is_empty())),
                    "{} {l}",
                    a.id
                );
            }
        }
        for f in k.flags() {
            assert!(icons.contains(&format!("static const {} ", f.icon)), "{}", f.id);
        }
        assert!(k.flags().len() < 28);
    }

    #[test]
    fn everyday_words_mean_a_kind() {
        let k = kinds();
        for (w, id) in [
            ("chai", "tea"),
            ("dawai", "pharmacy"),
            ("petrol pump", "fuel"),
            ("mandir", "temple"),
            ("kirana", "convenience"),
            ("atm", "atm"),
            ("चाय", "tea"),
            ("دواخانہ", "pharmacy"),
            ("gasolinera", "fuel"),
            ("restaurants", "restaurant"),
            ("bahnhof", "train"),
            ("地铁", "metro"),
            ("metro", "metro"),
            ("park", "park"),
            ("cafe", "cafe"),
        ] {
            assert_eq!(
                k.by_word(&plain(w), &["en", "hi"])
                    .map(|k| kinds().about(k).id.as_str()),
                Some(id),
                "{w}"
            );
        }
        assert_eq!(k.by_word("connaught", &["en"]), None);
    }

    #[test]
    fn two_letters_give_kinds() {
        let l: Vec<_> = kinds()
            .starting("ch", &["en", "hi"])
            .into_iter()
            .map(|k| kinds().about(k).id.clone())
            .collect();
        assert!(l.contains(&"pharmacy".into()) && l.contains(&"tea".into()), "{l:?}");
        assert!(kinds().starting("zzz", &["en"]).is_empty() && kinds().starting("", &["en"]).is_empty());
    }

    #[test]
    fn categories_of_both_sources() {
        let k = kinds();
        let id = |x: Kind| k.about(x).id.as_str();
        assert_eq!(id(k.of_osm(&["nonsense", "cafe"])), "cafe");
        assert_eq!(id(k.of_overture("vietnamese_restaurant")), "restaurant");
        assert_eq!(id(k.of_overture("bicycle_shop")), "bicycle");
        assert_eq!(id(k.of_overture("what")), "place");
    }

    #[test]
    fn the_languages_of_a_place() {
        assert_eq!(languages_at((77.2, 28.6)), ["hi", "ur"]);
        assert_eq!(languages_at((2.35, 48.86)), ["fr"]);
        assert_eq!(languages_at((139.7, 35.7)), ["ja"]);
        assert_eq!(languages_at((116.4, 39.9)), ["zh"]);
        assert!(languages_at((-0.13, 51.5)).is_empty());
    }
}
