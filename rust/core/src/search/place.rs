//! One place with everything that is known about it, and how it is written into files.
use crate::area::format::{broken, put_varint, varint};
use crate::search::kinds::{kinds, Kind};
use crate::{Point, Result};

/// Stays the same over updates. OpenStreetMap: the number of the thing, and in the bits from 44 on its type (1 point, 2
/// line, 3 group), as in the map pieces. Others: the highest bit and a sum of their own number.
pub type PlaceId = u64;

/// Bits of [`Place::flags`] beside those in `assets/kinds.json`.
pub mod flag {
    /// Nobody is sure that it is there: on the map only from close by, last in lists of its kind, and found by its name.
    pub const WEAK: u32 = 1 << 28;
    /// The hours, phone, website or address is from another list and not from OpenStreetMap.
    pub const HOURS_OTHER: u32 = 1 << 27;
    pub const PHONE_OVERTURE: u32 = 1 << 29;
    pub const WEB_OVERTURE: u32 = 1 << 30;
    pub const ADDRESS_OVERTURE: u32 = 1 << 31;
    /// Those that a person can filter by.
    pub const ALL: u32 = (1 << 27) - 1;
}

/// The number of a thing in OpenStreetMap as a [`PlaceId`].
pub fn osm_id(kind: char, id: u64) -> PlaceId {
    let t = match kind {
        'n' => 1,
        'w' => 2,
        _ => 3,
    };
    t << 44 | id
}

/// A stable number for a text, such as the id of an Overture place.
pub fn other_id(text: &str) -> PlaceId {
    let mut h = 0xcbf2_9ce4_8422_2325u64;
    for b in text.bytes() {
        h = (h ^ b as u64).wrapping_mul(0x100_0000_01b3);
    }
    // 44 bits: enough to tell apart what is in one region, and short on disk.
    (h ^ h >> 29) & ((1 << 44) - 1) | 1 << 63
}

#[derive(Clone, Debug, PartialEq)]
pub struct Place {
    pub id: PlaceId,
    pub name: String,
    /// Language and name. The language `alt` is for other names of the same place.
    pub names: Vec<(String, String)>,
    pub kind: Kind,
    pub at: Point,
    /// 0 to 1: how known it is.
    pub known: f32,
    pub flags: u32,
    /// Where it is, in words: "Connaught Place, New Delhi", or "California, USA" for one that is far.
    pub area: String,
    pub street: String,
    pub house: String,
    pub postcode: String,
    pub phone: String,
    pub website: String,
    /// `opening_hours` as in OpenStreetMap.
    pub hours: String,
    pub brand: String,
    /// `Q42`
    pub wikidata: String,
    /// Everything else worth showing, with the keys of OpenStreetMap: `cuisine`, `fee`, `operator`, `ele`, `height` and so on.
    pub more: Vec<(String, String)>,
}

impl Default for Place {
    fn default() -> Self {
        Self {
            id: 0,
            name: String::new(),
            names: vec![],
            kind: kinds().other(),
            at: (0.0, 0.0),
            known: 0.0,
            flags: 0,
            area: String::new(),
            street: String::new(),
            house: String::new(),
            postcode: String::new(),
            phone: String::new(),
            website: String::new(),
            hours: String::new(),
            brand: String::new(),
            wikidata: String::new(),
            more: vec![],
        }
    }
}

impl Place {
    pub fn new(name: &str, kind: &str, at: Point) -> Self {
        Self {
            name: name.into(),
            kind: kinds().named(kind).unwrap_or(kinds().other()),
            at,
            ..Self::default()
        }
    }

    /// Takes over what another entry of the same place knows and this one does not.
    pub fn learn(&mut self, other: Place) {
        for (mine, its) in [
            (&mut self.area, other.area),
            (&mut self.phone, other.phone),
            (&mut self.website, other.website),
            (&mut self.hours, other.hours),
            (&mut self.wikidata, other.wikidata),
            (&mut self.postcode, other.postcode),
        ] {
            if mine.is_empty() {
                *mine = its;
            }
        }
        // A house number alone would stand in the wrong street.
        if self.street.is_empty() && self.house.is_empty() {
            (self.street, self.house) = (other.street, other.house);
        }
    }

    /// Whether it is from OpenStreetMap (or Overture only).
    pub fn is_osm(&self) -> bool {
        self.id >> 63 == 0
    }

    pub fn more(&self, key: &str) -> Option<&str> {
        self.more.iter().find(|m| m.0 == key).map(|m| m.1.as_str())
    }

    /// The name in a language, or the one of the place itself.
    pub fn name_in(&self, language: &str) -> &str {
        self.names.iter().find(|n| n.0 == language).map_or(&self.name, |n| &n.1)
    }

    /// How known a place is when nobody counted: how much is written about it.
    pub fn completeness(&self) -> f32 {
        let has = |s: &str| if s.is_empty() { 0.0 } else { 0.03 };
        has(&self.phone)
            + has(&self.website)
            + has(&self.hours)
            + has(&self.brand)
            + if self.wikidata.is_empty() { 0.0 } else { 0.12 }
            + (self.names.len() as f32 * 0.02).min(0.12)
            + (self.more.len() as f32 * 0.005).min(0.03)
    }

    /// From tags as OpenStreetMap has them. `None` for what is no place to look for.
    pub fn from_tags(id: PlaceId, at: Point, tags: &[(&str, &str)]) -> Option<Self> {
        let get = |k: &str| tags.iter().find(|t| t.0 == k).map(|t| t.1).filter(|v| !v.is_empty());
        let yes = |k: &str| matches!(get(k), Some("yes" | "only" | "designated"));
        // What a place mainly is, the most telling tag first.
        let mut values: Vec<&str> = vec![];
        if get("amenity") == Some("place_of_worship") {
            values.extend(get("religion").filter(|r| *r != "other"));
        }
        if get("railway") == Some("station") {
            let metro = matches!(get("station"), Some("subway" | "light_rail" | "monorail")) || yes("subway");
            values.push(if metro { "subway_station" } else { "train_station" });
        }
        for k in [
            "amenity",
            "shop",
            "tourism",
            "historic",
            "leisure",
            "railway",
            "public_transport",
            "aeroway",
            "healthcare",
            "office",
            "natural",
            "highway",
            "emergency",
            "craft",
            "club",
            "man_made",
            "place",
            "landuse",
            "boundary",
            "waterway",
            "military",
            "entrance",
        ] {
            let Some(v) = get(k).filter(|v| *v != "no") else {
                continue;
            };
            match (k, v) {
                // Streets come from the map pieces. Of the rest, only stops are places.
                ("highway", v) if v != "bus_stop" => continue,
                (
                    "public_transport" | "landuse" | "boundary" | "man_made" | "waterway" | "entrance" | "military",
                    _,
                ) => {
                    if kinds().of_osm(&[v]) == kinds().other() {
                        continue;
                    }
                }
                ("office", _) => values.push("office"),
                ("shop", _) => {
                    values.push(v);
                    values.push("shop");
                    continue;
                }
                ("craft", _) if kinds().of_osm(&[v]) == kinds().other() => values.push("shop"),
                _ => {}
            }
            values.push(v);
        }
        if values.is_empty() {
            return None;
        }
        let kind = kinds().of_osm(&values);
        let name = get("name")
            .or_else(|| get("name:en"))
            .or_else(|| get("brand"))
            .unwrap_or("");
        let group = kinds().about(kind).group.as_str();
        // Without a name only things that are looked for by their kind are worth keeping.
        let useful = matches!(
            group,
            "help" | "money" | "health" | "move" | "faith" | "food" | "nature" | "sight" | "park"
        );
        let id_of = kinds().about(kind).id.as_str();
        if name.is_empty() && (!useful || matches!(id_of, "park" | "garden" | "lake" | "forest" | "artwork")) {
            return None;
        }
        if id_of == "place" && name.is_empty() {
            return None;
        }
        let mut p = Self {
            id,
            name: name.into(),
            kind,
            at,
            ..Self::default()
        };
        for (k, v) in tags {
            if let Some(l) = k.strip_prefix("name:") {
                // Two or three letters, or with a script: "zh-Hant", "sr-Latn".
                if l.len() <= 7 && !v.is_empty() && *v != name {
                    p.names.push((l.into(), (*v).into()));
                }
            }
        }
        for k in [
            "alt_name",
            "short_name",
            "official_name",
            "old_name",
            "loc_name",
            "int_name",
        ] {
            for v in get(k).into_iter().flat_map(|v| v.split(';')).map(str::trim) {
                if !v.is_empty() && v != name && !p.names.iter().any(|n| n.1 == v) {
                    p.names.push(("alt".into(), v.into()));
                }
            }
        }
        let first = |keys: &[&str]| keys.iter().find_map(|k| get(k)).unwrap_or("").to_owned();
        p.phone = first(&["phone", "contact:phone", "contact:mobile", "mobile"]);
        p.website = first(&["website", "contact:website", "url"]);
        p.hours = first(&["opening_hours"]);
        p.brand = first(&["brand"]);
        p.wikidata = first(&["wikidata"]);
        p.street = first(&["addr:street", "addr:place"]);
        p.house = first(&["addr:housenumber", "addr:housename"]);
        p.postcode = first(&["addr:postcode"]);
        p.area = first(&["addr:suburb", "addr:city"]);
        for k in [
            "cuisine",
            "operator",
            "fee",
            "charge",
            "ele",
            "height",
            "building:levels",
            "email",
            "contact:email",
            "level",
            "stars",
            "rooms",
            "capacity",
            "description",
            "religion",
            "denomination",
            "sport",
            "network",
            "ref",
            "iata",
            "heritage",
            "start_date",
            "architect",
            "wikipedia",
            "check_date",
            "access",
            "dispensing",
            "socket:type2",
            "socket:ccs",
            "socket:chademo",
            "socket:type2_combo",
            "charging_station:output",
            "fuel:diesel",
            "fuel:cng",
            "fuel:lpg",
            "fuel:octane_95",
            "fuel:octane_91",
            "toilets:wheelchair",
            "menu",
            "website:menu",
            "contact:whatsapp",
            "contact:instagram",
            "image",
            "wikimedia_commons",
            "maxstay",
            "supervised",
            "covered",
            "surface",
            "lit",
            "location",
            "parking",
            "artist_name",
            "inscription",
            "population",
            "drive_through",
            "internet_access:fee",
            "min_age",
            "emergency",
            "healthcare:speciality",
            "name:etymology:wikidata",
        ] {
            if let Some(v) = get(k) {
                p.more.push((k.into(), v.chars().take(400).collect()));
            }
        }
        let k = kinds();
        let mut set = |id: &str, on: bool| {
            if on {
                p.flags |= k.flag(id);
            }
        };
        let cuisine = get("cuisine").unwrap_or("");
        set(
            "vegetarian",
            yes("diet:vegetarian") || yes("diet:vegan") || cuisine.contains("vegetarian"),
        );
        set("vegan", yes("diet:vegan") || cuisine.contains("vegan"));
        set("halal", yes("diet:halal"));
        set("jain", yes("diet:jain"));
        set("kosher", yes("diet:kosher"));
        set("wheelchair", yes("wheelchair"));
        set("outdoor", get("outdoor_seating").is_some_and(|v| v != "no"));
        set("wifi", matches!(get("internet_access"), Some("wlan" | "yes" | "wifi")));
        set(
            "cash",
            yes("payment:cash") || yes("payment:coins") || yes("payment:notes"),
        );
        set(
            "card",
            [
                "cards",
                "credit_cards",
                "debit_cards",
                "visa",
                "mastercard",
                "contactless",
                "upi",
            ]
            .iter()
            .any(|c| yes(&format!("payment:{c}"))),
        );
        set(
            "dogs",
            matches!(get("dog"), Some("yes" | "leashed")) || get("leisure") == Some("dog_park"),
        );
        set("quiet", yes("quiet") || get("amenity") == Some("library"));
        set("free", get("fee") == Some("no"));
        set("always", get("opening_hours").is_some_and(|h| h.trim() == "24/7"));
        set("takeaway", yes("takeaway"));
        set("delivery", yes("delivery"));
        set("ac", yes("air_conditioning"));
        set("covered", yes("covered"));
        set("lit", yes("lit"));
        set("shower", yes("shower"));
        set("baby", yes("changing_table") || yes("diaper"));
        set("women", yes("female"));
        set(
            "smoking",
            matches!(
                get("smoking"),
                Some("yes" | "outside" | "separated" | "dedicated" | "isolated")
            ),
        );
        set("alcohol", yes("drink:alcohol") || yes("alcohol") || yes("bar"));
        set("breakfast", yes("breakfast") || cuisine.contains("breakfast"));
        p.known = p.completeness();
        Some(p)
    }

    /// Everything except place, kind, flags and `known`, which the files keep apart.
    pub(crate) fn write_words(&self, b: &mut Vec<u8>) {
        let mut put = |tag: u8, v: &str| {
            if !v.is_empty() {
                b.push(tag);
                put_varint(b, v.len() as u64);
                b.extend(v.as_bytes());
            }
        };
        put(1, &self.name);
        put(2, &self.area);
        put(3, &self.street);
        put(4, &self.house);
        put(5, &self.postcode);
        put(6, &self.phone);
        put(7, &self.website);
        put(8, &self.hours);
        put(9, &self.brand);
        put(10, &self.wikidata);
        for (k, v) in &self.names {
            put(11, k);
            put(12, v);
        }
        for (k, v) in &self.more {
            put(13, k);
            put(14, v);
        }
        b.push(0);
    }

    pub(crate) fn read_words(&mut self, b: &[u8], at: &mut usize) -> Result<()> {
        let mut key = String::new();
        loop {
            let tag = *b.get(*at).ok_or_else(|| broken("a place ends too early"))?;
            *at += 1;
            if tag == 0 {
                return Ok(());
            }
            let n = varint(b, at)? as usize;
            let v = b
                .get(*at..at.saturating_add(n))
                .ok_or_else(|| broken("a place ends too early"))?;
            *at += n;
            let v = String::from_utf8_lossy(v).into_owned();
            match tag {
                1 => self.name = v,
                2 => self.area = v,
                3 => self.street = v,
                4 => self.house = v,
                5 => self.postcode = v,
                6 => self.phone = v,
                7 => self.website = v,
                8 => self.hours = v,
                9 => self.brand = v,
                10 => self.wikidata = v,
                11 | 13 => key = v,
                12 => self.names.push((std::mem::take(&mut key), v)),
                14 => self.more.push((std::mem::take(&mut key), v)),
                // A newer app may write more. Old ones skip it.
                _ => {}
            }
        }
    }

    /// Writes the whole place. The kind is a number in a list that the file has itself.
    pub fn write(&self, kind: u64, b: &mut Vec<u8>) {
        b.extend(self.id.to_le_bytes());
        b.extend(((self.at.0 * 1e7).round() as i32).to_le_bytes());
        b.extend(((self.at.1 * 1e7).round() as i32).to_le_bytes());
        b.extend(self.flags.to_le_bytes());
        b.push((self.known.clamp(0.0, 1.0) * 255.0).round() as u8);
        put_varint(b, kind);
        self.write_words(b);
    }

    pub fn read(b: &[u8], at: &mut usize, list: &[Kind]) -> Result<Self> {
        let h: [u8; 21] = b
            .get(*at..at.saturating_add(21))
            .and_then(|h| h.try_into().ok())
            .ok_or_else(|| broken("a place ends too early"))?;
        *at += 21;
        let i = |a: usize| i32::from_le_bytes([h[a], h[a + 1], h[a + 2], h[a + 3]]);
        let kind = varint(b, at)? as usize;
        let mut p = Self {
            id: u64::from_le_bytes([h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7]]),
            at: (i(8) as f64 / 1e7, i(12) as f64 / 1e7),
            flags: i(16) as u32,
            known: h[20] as f32 / 255.0,
            kind: list.get(kind).copied().unwrap_or(kinds().other()),
            ..Self::default()
        };
        p.read_words(b, at)?;
        Ok(p)
    }
}

/// How many views a Wikidata item has, as how known it is. 100 views in QRank's list are nothing, 30 million are Paris.
pub fn known_of_views(views: u64) -> f32 {
    (((views.max(1) as f32).log10() - 2.0) / 5.5).clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_place_there_and_back() {
        let mut p = Place::new("Wenger's", "bakery", (77.219, 28.633));
        p.id = osm_id('n', 12345);
        p.names = vec![("hi".into(), "वेंगर्स".into()), ("alt".into(), "Wengers Deli".into())];
        p.more = vec![("cuisine".into(), "cake".into())];
        p.hours = "Mo-Sa 10:45-19:45".into();
        p.flags = 5 | flag::WEAK;
        p.known = 0.4;
        let mut b = vec![];
        p.write(7, &mut b);
        let mut list = vec![kinds().other(); 7];
        list.push(p.kind);
        let mut at = 0;
        let q = Place::read(&b, &mut at, &list).unwrap();
        assert_eq!(at, b.len());
        assert!((q.known - p.known).abs() < 0.01);
        assert_eq!(Place { known: p.known, ..q }, p);
        for n in 0..b.len() {
            assert!(Place::read(&b[..n], &mut 0, &list).is_err());
        }
    }

    #[test]
    fn tags_become_a_place() {
        let t = [
            ("amenity", "restaurant"),
            ("name", "Saravana Bhavan"),
            ("name:hi", "सरवण भवन"),
            ("diet:vegetarian", "only"),
            ("internet_access", "wlan"),
            ("opening_hours", "Mo-Su 08:00-22:30"),
            ("contact:phone", "+91 11 2334 7755"),
            ("cuisine", "south_indian"),
        ];
        let p = Place::from_tags(osm_id('n', 5), (77.0, 28.0), &t).unwrap();
        let k = kinds();
        assert_eq!(k.about(p.kind).id, "restaurant");
        assert!(p.flags & k.flag("vegetarian") > 0 && p.flags & k.flag("wifi") > 0 && p.flags & k.flag("vegan") == 0);
        assert_eq!(
            (p.phone.as_str(), p.more("cuisine")),
            ("+91 11 2334 7755", Some("south_indian"))
        );
        assert_eq!(p.name_in("hi"), "सरवण भवन");
        assert_eq!(p.name_in("fr"), "Saravana Bhavan");
    }

    #[test]
    fn the_kind_is_the_most_telling_tag() {
        let of = |t: &[(&str, &str)]| Place::from_tags(1, (0.0, 0.0), t).map(|p| kinds().about(p.kind).id.clone());
        let s = |s: &str| Some(s.to_owned());
        assert_eq!(
            of(&[("railway", "station"), ("station", "subway"), ("name", "x")]),
            s("metro")
        );
        assert_eq!(
            of(&[("railway", "station"), ("public_transport", "station"), ("name", "x")]),
            s("train")
        );
        assert_eq!(
            of(&[("amenity", "place_of_worship"), ("religion", "sikh")]),
            s("gurdwara")
        );
        assert_eq!(
            of(&[("amenity", "place_of_worship"), ("religion", "other"), ("name", "x")]),
            s("worship")
        );
        assert_eq!(of(&[("shop", "bubbles"), ("name", "x")]), s("shop"));
        assert_eq!(of(&[("office", "ngo"), ("name", "x")]), s("office"));
        assert_eq!(of(&[("amenity", "toilets")]), s("toilets"));
        assert_eq!(
            of(&[
                ("tourism", "attraction"),
                ("historic", "monument"),
                ("name", "India Gate")
            ]),
            s("sight")
        );
        assert_eq!(of(&[("highway", "residential"), ("name", "x")]), None);
        assert_eq!(of(&[("shop", "clothes")]), None);
        assert_eq!(of(&[("building", "yes"), ("name", "x")]), None);
    }

    #[test]
    fn views_become_how_known() {
        assert!(known_of_views(0) == 0.0 && known_of_views(30_000_000) > 0.97 && known_of_views(100_000) > 0.5);
    }
}
