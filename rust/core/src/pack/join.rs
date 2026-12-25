//! Whether two places are the same one, told twice. OpenStreetMap and Overture both know the café on the corner, with
//! other words, a few metres apart.
use crate::search::kinds::{kinds, Kind};
use crate::search::words::{alike, changes, latin, plain};
use crate::search::Place;
use crate::{metres, Point};
use std::collections::HashMap;
use std::sync::OnceLock;

/// Names this alike are one name.
const ALIKE: f32 = 0.82;
/// Metres between two notes of one place.
const NEAR: f64 = 80.0;
/// The same, when the phone or the website is the same.
const NEAR_SURE: f64 = 200.0;

/// What is compared of a place.
#[derive(Clone, Debug)]
pub struct Key {
    pub at: Point,
    name: String,
    /// Without the words of the kind: "Wengers Bakery" is "wengers".
    short: String,
    kind: Kind,
    /// The kinds that its name speaks of.
    said: Vec<Kind>,
    phone: String,
    site: String,
    /// Which letters stand beside each other in the name, and in the short one.
    letters: (u128, u128),
}

/// One bit for each two letters that stand beside each other in a word.
fn letters(s: &str) -> u128 {
    s.as_bytes()
        .windows(2)
        .filter(|w| !w.contains(&b' '))
        .fold(0, |m, w| m | 1 << ((w[0] as u32 * 31 + w[1] as u32) & 127))
}

/// Two names cannot be much more alike than this: a changed letter changes two of these bits.
fn at_most(a: u128, b: u128, long: usize) -> f32 {
    let differ = (a & !b).count_ones().max((b & !a).count_ones());
    1.0 - (differ / 2) as f32 / long.max(3) as f32
}

impl Key {
    pub fn of(p: &Place) -> Self {
        let name = latin(&plain(&p.name)).into_owned();
        Self {
            at: p.at,
            letters: (letters(&name), letters(&without_kind(&name))),
            short: without_kind(&name),
            said: said(&name),
            name,
            kind: p.kind,
            phone: phone(&p.phone),
            site: site(&p.website),
        }
    }
}

/// Words that say what a place is and not which one, beside the first words of each kind in every language.
#[rustfmt::skip]
const COMMON: &[&str] = &[
    "the", "and", "of", "shri", "sri", "shree", "ltd", "pvt", "limited", "private", "company", "co", "inc", "llc", "llp",
    "gmbh", "restaurant", "restro", "cafe", "hotel", "hotels", "shop", "store", "stores", "retail", "outlet", "showroom",
    "boutique", "salon", "saloon", "parlour", "unisex", "house", "atm", "branch", "station", "centre", "center",
];

/// `thé` is tea in French, and "The" is nothing in English.
const SMALL: &[&str] = &["the", "and"];

/// The words that name a kind.
fn kind_words() -> &'static HashMap<String, Kind> {
    static W: OnceLock<HashMap<String, Kind>> = OnceLock::new();
    W.get_or_init(|| {
        let mut m = HashMap::new();
        for (k, a) in kinds().all() {
            for w in a.words.values().flat_map(|l| l.iter().take(2)) {
                let w = latin(&plain(w)).into_owned();
                // Longer than two letters: "te" is tea in one language and nothing in another.
                if w.len() > 2 && !w.contains(' ') && !SMALL.contains(&w.as_str()) {
                    m.entry(w).or_insert(k);
                }
            }
        }
        for (w, id) in [
            ("mandir", "temple"),
            ("masjid", "mosque"),
            ("cdm", "atm"),
            ("post", "post_office"),
            ("hospital", "hospital"),
        ] {
            if let Some(k) = kinds().named(id) {
                m.insert(w.into(), k);
            }
        }
        m
    })
}

fn without_kind(name: &str) -> String {
    let left: Vec<&str> = name
        .split(' ')
        .filter(|w| !COMMON.contains(w) && !kind_words().contains_key(*w))
        .collect();
    // "The Coffee Shop" has nothing else, so its own words must do.
    if left.iter().map(|w| w.len()).sum::<usize>() < 3 {
        name.into()
    } else {
        left.join(" ")
    }
}

/// What a name says the place is: "Palika Bazaar" is a market and "Palika Park" a park.
fn said(name: &str) -> Vec<Kind> {
    name.split(' ').filter_map(|w| kind_words().get(w).copied()).collect()
}

fn group(k: Kind) -> &'static str {
    let a = kinds().about(k);
    match (a.id.as_str(), a.group.as_str()) {
        // Too wide to say anything: every maker of lists uses them for what fits nowhere else.
        ("place" | "shop" | "office" | "sight" | "community_centre", _) => "",
        ("university" | "school", _) => "school",
        ("police", _) => "police",
        ("nightclub", _) => "food",
        (_, "stay") => "food",
        (_, "park" | "nature") => "park",
        (_, g) => g,
    }
}

/// How sure it is that two kinds are not the same thing.
fn against(a: Kind, b: Kind) -> bool {
    let (x, y) = (group(a), group(b));
    !x.is_empty() && !y.is_empty() && x != y
}

/// The last nine figures: with and without the number of the country it is the same phone.
fn phone(s: &str) -> String {
    let first = s.split([';', ',', '/']).next().unwrap_or("");
    let d: Vec<char> = first.chars().filter(char::is_ascii_digit).collect();
    if d.len() < 7 {
        return String::new();
    }
    d[d.len().saturating_sub(9)..].iter().collect()
}

fn site(s: &str) -> String {
    let s = s.trim().to_lowercase();
    let s = s.split("://").last().unwrap_or("");
    let s = s.strip_prefix("www.").unwrap_or(s);
    s.split(['?', '#']).next().unwrap_or("").trim_end_matches('/').into()
}

/// Things that stand beside a place of the same name and are not it: the cash machine of the bank, the parking of the mall.
fn stands_alone(k: &Key) -> &'static str {
    let mut all = k.said.iter().chain([&k.kind]).map(|k| kinds().about(*k).id.as_str());
    all.find(|id| {
        matches!(
            *id,
            "atm" | "parking" | "bicycle_parking" | "charging" | "metro_gate" | "bus_stop" | "toilets" | "post_box"
        )
    })
    .unwrap_or_default()
}

fn figures(s: &str) -> Vec<&str> {
    let mut v: Vec<&str> = s
        .split(|c: char| !c.is_ascii_digit())
        .filter(|w| !w.is_empty())
        .collect();
    v.sort_unstable();
    v
}

/// Whether each has a word that the other has nothing like: "Nitin Hardware" and "India Hardware".
fn own_words(a: &str, b: &str) -> bool {
    let alone = |a: &str, b: &str| {
        a.split(' ').any(|x| {
            x.len() > 1
                && b.split(' ').all(|y| {
                    let most = x.chars().count().max(y.chars().count());
                    changes(x, y, most) * 2 > most
                })
        })
    };
    alone(a, b) && alone(b, a)
}

pub fn same(a: &Key, b: &Key) -> bool {
    let far = metres(a.at, b.at);
    if far > NEAR_SURE || a.name.is_empty() || b.name.is_empty() {
        return false;
    }
    let one = |a: &str, b: &str| !a.is_empty() && a == b;
    let sure = one(&a.phone, &b.phone) || one(&a.site, &b.site);
    if far > NEAR && !sure {
        return false;
    }
    if stands_alone(a) != stands_alone(b) {
        return false;
    }
    // "Gate 2" and "Gate 3" are nearly the same word and never the same place.
    let (fa, fb) = (figures(&a.name), figures(&b.name));
    if !fa.is_empty() && !fb.is_empty() && fa != fb {
        return false;
    }
    if a.name == b.name || a.name.replace(' ', "") == b.name.replace(' ', "") {
        return true;
    }
    // "Vee Bona" and "Vee Bona The Gift Junction".
    let (less, more) = if a.short.len() < b.short.len() { (a, b) } else { (b, a) };
    let starts = far <= NEAR / 2.0
        && (less.short.contains(' ') || less.short.len() > 5 && far <= 25.0)
        && more
            .short
            .strip_prefix(less.short.as_str())
            .is_some_and(|r| r.starts_with(' '))
        && !against(a.kind, b.kind);
    // Most neighbours have quite other names. That is seen without comparing them letter by letter.
    let most_short = at_most(a.letters.1, b.letters.1, a.short.len().max(b.short.len()));
    let most_whole = at_most(a.letters.0, b.letters.0, a.name.len().max(b.name.len()));
    if !starts && most_short.max(most_whole) <= if sure { 0.5 } else { ALIKE } {
        return false;
    }
    // The name says more about the kind than the list it is in.
    let of = |k: &Key| {
        let mut l: Vec<Kind> = k.said.iter().copied().filter(|k| !group(*k).is_empty()).collect();
        if l.is_empty() {
            l.push(k.kind);
        }
        l
    };
    let (ka, kb) = (of(a), of(b));
    if ka.iter().all(|x| kb.iter().all(|y| against(*x, *y))) {
        return false;
    }
    let short = alike(&a.short, &b.short);
    let whole = alike(&a.name, &b.name);
    let names = if short > 0.6 || whole > 0.9 {
        short.max(whole)
    } else {
        short
    };
    // Two words with nothing in common, unless it is one name written together: "Club House", "Clubhouse".
    let apart = own_words(&a.short, &b.short) && whole < 0.9;
    // A hotel and the restaurant in it have one phone, so the names must have something in common.
    (names > ALIKE && !apart) || (starts && fa == fb) || (sure && names > 0.5)
}

/// Places by where they are, to find those that may be the same.
#[derive(Default)]
pub struct Grid {
    squares: HashMap<(i32, i32), Vec<Quick>>,
    /// The same by the whole name, for squares that are full.
    named: HashMap<(i32, i32, u32), Vec<u32>>,
    keys: Vec<Key>,
}

/// Lists that know only the town put all of it on one point: hundreds of thousands of shops in the middle of a city. Of so many
/// in one square, the later ones are found by their whole name only.
const FULL: usize = 8000;
/// So many neighbours are compared letter by letter, those with the most similar letters.
const CLOSE: usize = 48;

/// Enough of a key to see that most of the neighbours are other places. In the middle of a large city there are thousands.
#[derive(Clone, Copy)]
struct Quick {
    at: (f32, f32),
    letters: (u128, u128),
    long: (u16, u16),
    /// Sums of phone and website, 0 for none.
    same: (u32, u32),
    /// The first letters of the short name.
    first: [u8; 4],
    i: u32,
}

fn sum(s: &str) -> u32 {
    if s.is_empty() {
        0
    } else {
        (crate::search::other_id(s) as u32).max(1)
    }
}

impl Quick {
    fn of(k: &Key, i: u32) -> Self {
        let mut first = [0; 4];
        first.iter_mut().zip(k.short.bytes()).for_each(|(f, b)| *f = b);
        let long = |s: &str| s.len().min(u16::MAX as usize) as u16;
        Self {
            at: (k.at.0 as f32, k.at.1 as f32),
            letters: k.letters,
            long: (long(&k.name), long(&k.short)),
            same: (sum(&k.phone), sum(&k.site)),
            first,
            i,
        }
    }

    fn may_be(&self, o: &Quick, wide: f32) -> bool {
        // A little more than 200 m, for what `f32` leaves out.
        if (self.at.1 - o.at.1).abs() > 0.0019 || (self.at.0 - o.at.0).abs() > wide {
            return false;
        }
        let one = |a: u32, b: u32| a != 0 && a == b;
        if self.first == o.first || one(self.same.0, o.same.0) || one(self.same.1, o.same.1) {
            return true;
        }
        self.most_alike(o) > ALIKE
    }

    fn most_alike(&self, o: &Quick) -> f32 {
        let long = |a: u16, b: u16| a.max(b) as usize;
        at_most(self.letters.0, o.letters.0, long(self.long.0, o.long.0)).max(at_most(
            self.letters.1,
            o.letters.1,
            long(self.long.1, o.long.1),
        ))
    }

    /// For the order when there are too many: one phone or website is worth more than any letters.
    fn alike(&self, o: &Quick) -> f32 {
        let one = |a: u32, b: u32| (a != 0 && a == b) as u8 as f32;
        self.most_alike(o) + one(self.same.0, o.same.0) + one(self.same.1, o.same.1)
    }
}

/// Side of a square in degrees: about 220 m from north to south.
const SIDE: f64 = 0.002;

fn square(at: Point) -> (i32, i32) {
    // Squares get wider in degrees towards the poles, so two neighbours are always enough.
    let y = (at.1 / SIDE).floor();
    let wide = SIDE / (y * SIDE).to_radians().cos().max(0.01);
    ((at.0 / wide).floor() as i32, y as i32)
}

impl Grid {
    pub fn put(&mut self, k: Key) -> usize {
        let (i, sq) = (self.keys.len(), square(k.at));
        let l = self.squares.entry(sq).or_default();
        if l.len() < FULL {
            l.push(Quick::of(&k, i as u32));
        }
        self.named.entry((sq.0, sq.1, sum(&k.name))).or_default().push(i as u32);
        self.keys.push(k);
        i
    }

    /// The nearest one that is the same as this.
    pub fn same(&self, k: &Key) -> Option<usize> {
        let mine = Quick::of(k, 0);
        let wide = (0.0019 / k.at.1.to_radians().cos().max(0.01)) as f32;
        let (mut near, mut name): (Vec<&Quick>, Vec<u32>) = (vec![], vec![]);
        let full_name = sum(&k.name);
        for up in -1..=1 {
            let row = square((k.at.0, k.at.1 + up as f64 * SIDE));
            for x in row.0 - 1..=row.0 + 1 {
                let l = self.squares.get(&(x, row.1)).map_or(&[][..], |l| l);
                near.extend(l.iter().filter(|q| mine.may_be(q, wide)));
                if l.len() >= FULL {
                    let there = self.named.get(&(x, row.1, full_name));
                    name.extend(there.into_iter().flatten().take(CLOSE));
                }
            }
        }
        if near.len() > CLOSE {
            near.select_nth_unstable_by(CLOSE, |a, b| mine.alike(b).total_cmp(&mine.alike(a)));
            near.truncate(CLOSE);
        }
        let mut best: Option<(f64, usize)> = None;
        for i in near.iter().map(|q| q.i).chain(name) {
            let o = &self.keys[i as usize];
            let d = metres(k.at, o.at);
            if best.is_none_or(|b| d < b.0) && same(k, o) {
                best = Some((d, i as usize));
            }
        }
        best.map(|b| b.1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{file, Dice};

    fn key(name: &str, kind: &str, at: Point, phone: &str, site: &str) -> Key {
        Key::of(&Place {
            phone: phone.into(),
            website: site.into(),
            ..Place::new(name, kind, at)
        })
    }

    /// 200 pairs of central Delhi that are one place and 200 that are two, read and sorted by hand. One name of each pair
    /// is from OpenStreetMap, the other from Overture.
    #[test]
    fn four_hundred_pairs_of_delhi() {
        let text = std::fs::read_to_string(file("pairs.tsv")).unwrap();
        let (mut lost, mut mixed, mut n) = (vec![], vec![], 0);
        for l in text.lines() {
            let c: Vec<&str> = l.split('\t').collect();
            let d: f64 = c[1].parse().unwrap();
            let a = key(c[2], c[3], (77.2, 28.6), "", "");
            let b = key(c[4], c[5], (77.2, 28.6 + d / 111_320.0), "", "");
            n += 1;
            assert_eq!(same(&a, &b), same(&b, &a), "{l}");
            match (c[0] == "same", same(&a, &b)) {
                (true, false) => lost.push(l),
                (false, true) => mixed.push(l),
                _ => {}
            }
        }
        assert_eq!(n, 400);
        assert!(mixed.len() <= 1, "{mixed:#?}");
        assert!(lost.len() <= 7, "{lost:#?}");
    }

    #[test]
    fn a_phone_or_a_website_reaches_further() {
        let far = (77.2, 28.6 + 150.0 / 111_320.0);
        let a = key(
            "Big Chill",
            "cafe",
            (77.2, 28.6),
            "+91 11 4175 7588",
            "https://www.bigchill.in/",
        );
        assert!(!same(&a, &key("The Big Chill Cafe", "restaurant", far, "", "")));
        assert!(same(
            &a,
            &key("The Big Chill Cafe", "restaurant", far, "011-41757588", "")
        ));
        assert!(same(
            &a,
            &key("The Big Chill Cafe", "restaurant", far, "", "http://bigchill.in")
        ));
        assert!(!same(&a, &key("Mango Tree", "restaurant", far, "011-41757588", "")));
        let further = (77.2, 28.6 + 250.0 / 111_320.0);
        assert!(!same(&a, &key("Big Chill", "cafe", further, "011-41757588", "")));
    }

    #[test]
    fn the_grid_finds_what_looking_at_all_finds() {
        let mut r = Dice(5);
        for y in [0.0, 28.6, -45.0, 78.2] {
            let mut g = Grid::default();
            let mut all = vec![];
            for _ in 0..400 {
                let wide = 0.012 / f64::cos(f64::to_radians(y));
                let k = key(
                    ["Moon", "Sun Bar", "Star Cafe"][r.below(3) as usize],
                    "cafe",
                    (10.0 + wide * r.part(), y + 0.012 * r.part()),
                    ["", "12345678"][r.below(2) as usize],
                    "",
                );
                let near = all
                    .iter()
                    .filter(|o| same(&k, o))
                    .map(|o: &Key| metres(o.at, k.at))
                    .fold(f64::INFINITY, f64::min);
                match g.same(&k) {
                    Some(i) => assert!((metres(g.keys[i].at, k.at) - near).abs() < 1e-6),
                    None => assert!(near.is_infinite()),
                }
                g.put(k.clone());
                all.push(k);
            }
        }
    }

    #[test]
    fn a_heap_on_one_point_takes_no_hours() {
        // As lists of whole countries have them: every shop of a town in its middle.
        let (first, last) = (
            ["casa", "taller", "tienda", "salon", "clinica", "bar"],
            ["maria", "garcia", "lopez", "luna"],
        );
        let (mut dice, mut grid) = (Dice(7), Grid::default());
        let start = std::time::Instant::now();
        let mut n = 0;
        for i in 0..30_000 {
            let (a, b) = (first[dice.below(6) as usize], last[dice.below(4) as usize]);
            let k = key(&format!("{a} {b} {i}"), "shop", (-99.13, 19.43), "", "");
            if grid.same(&k).is_none() {
                grid.put(k);
                n += 1;
            }
        }
        // The figures say that they are others.
        assert_eq!(n, 30_000);
        let late = key("Casa Maria 29999 Norte", "shop", (-99.13, 19.43), "", "");
        grid.put(late.clone());
        assert_eq!(grid.same(&late), Some(30_000), "the last one is found by its name");
        assert!(start.elapsed().as_secs() < 120, "{:?}", start.elapsed());
    }
}
