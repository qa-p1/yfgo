//! How well a place fits: the words, how near it is for its kind, how known, whether it is yours, and the hour. The numbers
//! are those of `docs/spec.md`; the test set of 300 searches may change them.
use crate::search::kinds::{kinds, Kind};
use crate::search::words::{changes, latin, plain, sound, sounds, wrong};

/// The parts of the order. Together they are 1.
pub const WORDS: f32 = 0.46;
pub const NEAR: f32 = 0.22;
pub const KNOWN: f32 = 0.18;
pub const YOU: f32 = 0.09;
pub const NOW: f32 = 0.05;
/// What bus stops, gates, parking rows and offices lose unless somebody asks for them.
pub const NOISE: f32 = 0.15;
/// What is further away stands in the closed row.
pub const FAR: f64 = 150_000.0;
/// From here on a name is among the most known on earth.
pub const FAMOUS: f32 = 0.8;
/// Less alike than this is not shown.
pub const LEAST: f32 = 0.5;

/// Why a result is there. Each part from 0 to 1.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Why {
    pub words: f32,
    pub near: f32,
    pub known: f32,
    pub you: f32,
    pub now: f32,
}

impl Why {
    pub fn score(&self) -> f32 {
        self.words * WORDS + self.near * NEAR + self.known * KNOWN + self.you * YOU + self.now * NOW
    }
}

/// How near something is for its kind. A cafe fades after 1.5 km. People go further for what is famous, up to 40 km.
pub fn nearness(metres: f64, kind: Kind, known: f32) -> f32 {
    let reach = kinds().about(kind).reach;
    let wide = (reach * (1.0 + 8.0 * (known * known) as f64)).min(40_000.0).max(reach);
    (-metres / wide).exp() as f32
}

/// Whether a kind fits the hour (0 to 24, by the clock there).
pub fn hour_fits(kind: Kind, hour: f32) -> f32 {
    let a = kinds().about(kind);
    let good = match a.id.as_str() {
        "cafe" | "bakery" | "tea" => hour < 12.0 && hour > 5.0 || (15.0..19.0).contains(&hour),
        "restaurant" | "fast_food" => (11.5..15.0).contains(&hour) || hour > 18.5,
        "park" | "garden" | "playground" | "beach" | "trail" => (5.0..18.5).contains(&hour),
        "bar" | "nightclub" => !(4.0..18.0).contains(&hour),
        // At night, what somebody may need.
        "pharmacy" | "hospital" | "fuel" | "police" => !(7.0..21.0).contains(&hour),
        _ if a.group == "sight" => (6.0..18.0).contains(&hour),
        _ if a.group == "shop" => (10.0..20.0).contains(&hour),
        _ => return 0.5,
    };
    good as u8 as f32
}

/// Letters that sound or look alike share a bit, vowels have none, so two words that are close differ in few bits.
fn mask(w: &str) -> u32 {
    w.bytes().fold(0, |m, b| {
        m | match b {
            b'c' | b'k' | b'q' | b'x' => 1,
            b's' | b'z' => 2,
            b'v' | b'w' => 4,
            b'p' | b'f' => 8,
            b'g' | b'j' => 16,
            b'b' => 32,
            b'd' => 64,
            b't' => 128,
            b'l' => 256,
            b'm' => 512,
            b'n' => 1024,
            b'r' => 2048,
            b'0'..=b'9' => 1 << (12 + (b - b'0')),
            _ => 0,
        }
    })
}

/// Short forms that people type and signs do not have. What begins like the whole word is found without this list.
const SHORT: [(&str, &str); 14] = [
    ("hbf", "hauptbahnhof"),
    ("bhf", "bahnhof"),
    ("stn", "station"),
    ("rly", "railway"),
    ("intl", "international"),
    ("govt", "government"),
    ("bldg", "building"),
    ("blvd", "boulevard"),
    ("hwy", "highway"),
    ("mkt", "market"),
    ("rd", "road"),
    ("ngr", "nagar"),
    ("sbi", "state bank of india"),
    ("pnb", "punjab national bank"),
];

/// The text with its short forms written out, when it has any.
fn spelled(text: &str) -> Option<String> {
    let whole = |w: &str| SHORT.iter().find(|s| s.0 == w).map(|s| s.1);
    let mut any = false;
    let l: Vec<&str> = text
        .split(' ')
        .map(|w| whole(w).inspect(|_| any = true).unwrap_or(w))
        .collect();
    any.then(|| l.join(" "))
}

/// Words that people add to a name, and that say little. A place without them is meant all the same.
const FILLER: [&str; 22] = [
    "shop", "store", "showroom", "dukan", "dukaan", "center", "centre", "company", "pvt", "ltd", "limited", "private",
    "the", "a", "and", "of", "at", "in", "on", "near", "ki", "ka",
];

struct Token {
    word: String,
    filler: bool,
    letters: usize,
    mask: u32,
    sound: String,
    sounds: String,
    wrong: usize,
    ascii: bool,
    /// Written in other letters by rule, so its vowels say little.
    loose: bool,
}

/// What somebody typed, made ready for comparing.
pub struct Query {
    /// Plain words.
    pub text: String,
    tokens: Vec<Token>,
    /// The last word may still be growing.
    open: bool,
    /// The same in Latin letters, when it was typed in others, or with its short forms written out.
    latin: Option<Box<Query>>,
    /// "rajiv chowk metro": the words without the kind, and the kinds that are meant.
    kinded: Option<Box<(Query, Vec<Kind>)>>,
}

impl Query {
    /// Looks for a word for a kind at the end or the beginning, beside a name.
    pub fn split_kind(&mut self, languages: &[&str], family: &dyn Fn(Kind) -> Vec<Kind>) {
        let l: Vec<&str> = self.text.split(' ').collect();
        for n in (1..=2.min(l.len().saturating_sub(1))).rev() {
            let at = l.len() - n;
            for (kind, name) in [(&l[at..], &l[..at]), (&l[..n], &l[n..])] {
                if let Some(k) = kinds().by_word(&kind.join(" "), languages) {
                    self.kinded = Some(Box::new((Query::new(&(name.join(" ") + " ")), family(k))));
                    return;
                }
            }
        }
    }

    pub fn name_part(&self) -> Option<&Query> {
        self.kinded.as_ref().map(|k| &k.0)
    }

    /// How well the name without the kind fits, for a place of that kind, and whether it is the whole name.
    pub fn fit_kinded(&self, key: &str, kind: Kind) -> Option<(f32, bool)> {
        let (q, l) = self.kinded.as_deref()?;
        let i = l.iter().position(|k| *k == kind)?;
        let is = q.is_name(key);
        Some((q.fit(key) * if i == 0 { 0.985 } else { 0.95 }, is))
    }

    pub fn new(typed: &str) -> Self {
        let text = plain(typed);
        let open = !typed.ends_with(' ');
        let mut q = Self::of(text, open, false);
        let l = latin(&q.text);
        if l != q.text {
            q.latin = Some(Box::new(Self::of(l.into_owned(), open, true)));
        } else if let Some(whole) = spelled(&q.text) {
            q.latin = Some(Box::new(Self::of(whole, open, false)));
        }
        q
    }

    fn of(text: String, open: bool, loose: bool) -> Self {
        let tokens = text
            .split(' ')
            .filter(|w| !w.is_empty())
            .map(|w| Token {
                letters: w.chars().count(),
                mask: mask(w),
                sound: sound(w),
                sounds: sounds(w),
                // A number is another number when one digit is another.
                wrong: if w.bytes().any(|b| b.is_ascii_digit()) {
                    0
                } else {
                    wrong(w)
                },
                ascii: w.is_ascii(),
                filler: FILLER.contains(&w),
                word: w.into(),
                loose,
            })
            .collect();
        Self {
            text,
            tokens,
            open,
            latin: None,
            kinded: None,
        }
    }

    pub fn is_empty(&self) -> bool {
        self.tokens.is_empty()
    }

    /// The words, with their sound and how many wrong letters each may have.
    pub fn words(&self) -> impl Iterator<Item = (&str, &str, usize)> {
        self.tokens.iter().map(|t| (t.word.as_str(), t.sound.as_str(), t.wrong))
    }

    pub fn is_open(&self) -> bool {
        self.open
    }

    /// The same with spaces where they were left out: "rajmahal" is "raj mahal" where both are words. `has` tells whether
    /// there is such a word, or one that begins like it.
    pub fn parted(&self, has: &dyn Fn(&str, bool) -> bool) -> Option<Query> {
        if !self.text.is_ascii() || self.tokens.len() > 3 {
            return None;
        }
        let mut any = false;
        let last = self.tokens.len().saturating_sub(1);
        let l: Vec<String> = self
            .tokens
            .iter()
            .enumerate()
            .map(|(k, t)| {
                let open = k == last && self.open;
                if t.letters < 6 || t.letters > 60 || has(&t.word, open) {
                    return t.word.clone();
                }
                let parts = part(&t.word, open, has);
                any |= parts.is_some();
                parts.map_or_else(|| t.word.clone(), |p| p.join(" "))
            })
            .collect();
        any.then(|| Self::of(l.join(" "), self.open, false))
    }

    pub fn latin(&self) -> Option<&Query> {
        self.latin.as_deref()
    }

    /// How well the names of a place fit, 0 to 1. `key` has one plain name in each line, the main one first.
    pub fn fit(&self, key: &str) -> f32 {
        let mut best = 0.0f32;
        for (i, line) in key.split('\n').enumerate() {
            let f = self.line(line) * if i == 0 { 1.0 } else { 0.985 };
            best = best.max(f);
            if best >= 1.0 {
                return best;
            }
        }
        if let Some(l) = &self.latin {
            best = best.max(l.fit(key) * 0.97);
        }
        best
    }

    /// Whether every word stands in one of the names as it was typed, not only one that looks or sounds like it.
    pub fn is_in(&self, key: &str) -> bool {
        let last = self.tokens.len().saturating_sub(1);
        let all = |l: &str| {
            self.tokens.iter().enumerate().all(|(k, t)| {
                let open = k == last && self.open;
                t.filler || l.split(' ').any(|w| w == t.word || open && w.starts_with(&t.word))
            }) || self.joined(l) > 0.0
                || !self.text.is_ascii() && l.contains(&self.text)
        };
        key.split('\n').any(all) || self.latin.as_ref().is_some_and(|l| l.is_in(key))
    }

    /// Whether one of the names is exactly what was typed.
    pub fn is_name(&self, key: &str) -> bool {
        key.split('\n').any(|l| l == self.text) || self.latin.as_ref().is_some_and(|l| l.is_name(key))
    }

    fn line(&self, line: &str) -> f32 {
        if line.is_empty() || self.tokens.is_empty() {
            return 0.0;
        }
        if line == self.text {
            return 1.0;
        }
        // Without spaces: 大学 is a word inside 北京大学.
        if !self.text.is_ascii() && self.tokens.len() == 1 {
            if let Some(at) = line.find(&self.text) {
                return if at == 0 { 0.92 } else { 0.8 };
            }
        }
        let n = self.tokens.len();
        let (mut sum, mut letters, mut weakest) = (0.0f32, 0.0f32, 1.0f32);
        // Where each word was found, to see whether they stand in a row.
        let (mut row, mut first, mut last) = (true, usize::MAX, usize::MAX);
        let mut whole = true;
        let real = self.tokens.iter().filter(|t| !t.filler).count();
        for (k, t) in self.tokens.iter().enumerate() {
            let end = k + 1 == n && self.open;
            let (mut best, mut at) = (0.0f32, usize::MAX);
            for (i, w) in line.split(' ').enumerate() {
                let v = t.like(w, end);
                // The one that goes on where the last word was found is taken when two are the same.
                let goes_on = last != usize::MAX && i == last + 1;
                if v > best || v == best && v > 0.0 && goes_on {
                    (best, at) = (v, i);
                }
            }
            if best == 0.0 && t.filler && real > 0 {
                // It costs a little, so that a name with it comes first.
                whole = false;
                letters += t.letters as f32 * 0.3;
                continue;
            }
            if best < 1.0 {
                whole = whole && best >= 0.9;
            }
            row = row && at != usize::MAX && (last == usize::MAX || at == last + 1);
            if first == usize::MAX {
                first = at;
            }
            last = at;
            weakest = weakest.min(best);
            sum += best * t.letters as f32;
            letters += t.letters as f32;
        }
        // Of one or two words each must be there somehow; of more, one may be wrong.
        if weakest == 0.0 && real.max(1) < 3 {
            return self.joined(line);
        }
        let mean = sum / letters.max(1.0);
        let words = line.split(' ').count();
        let base = if row && first == 0 && words == n && whole {
            // The same words, with a letter that sounds the same, or the last one not finished.
            if self.open && line.len() > self.text.len() + 1 && line.starts_with(&self.text) {
                0.92
            } else {
                1.0
            }
        } else if row && first == 0 {
            // A word that only sounds like it, in front, is less than exactly the word further back.
            if weakest < 1.0 {
                0.87
            } else {
                0.92
            }
        } else if row {
            0.8
        } else {
            0.76
        };
        (base * mean).min(0.99)
    }

    /// "mcdonalds" and "mc donalds", "conn aught" and "connaught".
    fn joined(&self, line: &str) -> f32 {
        if self.tokens.len() > 3 {
            return 0.0;
        }
        let a: String = self.tokens.iter().map(|t| t.word.as_str()).collect();
        if a.len() < 5 {
            return 0.0;
        }
        let words: Vec<&str> = line.split(' ').collect();
        let mut best = 0.0f32;
        for from in 0..words.len() {
            let mut b = String::new();
            for w in &words[from..] {
                if b.len() >= a.len() || !a.starts_with(&b) {
                    break;
                }
                b.push_str(w);
            }
            let fits = if b == a {
                0.9
            } else if b.starts_with(&a) {
                0.85
            } else {
                continue;
            };
            best = best.max(if from == 0 { fits } else { fits * 0.88 });
        }
        best
    }
}

/// A text without spaces as the fewest words that there are, none shorter than two letters. The last one may go on.
fn part(text: &str, open: bool, has: &dyn Fn(&str, bool) -> bool) -> Option<Vec<String>> {
    let n = text.len();
    // For each place in the text: the fewest words up to it, and where the last of them begins.
    let mut way: Vec<Option<(usize, usize)>> = vec![None; n + 1];
    way[0] = Some((0, 0));
    for end in 2..=n {
        for from in (0..=end - 2).rev() {
            let Some((many, _)) = way[from] else { continue };
            if from == 0 && end == n || way[end].is_some_and(|w| w.0 <= many + 1) || end - from > 24 {
                continue;
            }
            // Words of two letters are too many to mean much: they cost as much as two.
            let cost = many + if end - from < 3 { 2 } else { 1 };
            if way[end].is_none_or(|w| w.0 > cost) && has(&text[from..end], open && end == n && end - from > 2) {
                way[end] = Some((cost, from));
            }
        }
    }
    let mut out = vec![];
    let mut at = n;
    while at > 0 {
        let from = way[at]?.1;
        out.push(text[from..at].to_owned());
        at = from;
    }
    out.reverse();
    (out.len() < 9).then_some(out)
}

impl Token {
    /// How alike this typed word and a word of a name are. `end`: the typed word may go on.
    fn like(&self, w: &str, end: bool) -> f32 {
        if w == self.word {
            return 1.0;
        }
        if w.starts_with(&self.word) {
            return if end {
                1.0
            } else if self.letters > 2 {
                0.9
            } else {
                0.0
            };
        }
        if self.wrong == 0 || w.is_ascii() != self.ascii {
            return 0.0;
        }
        let m = mask(w);
        let near = (m ^ self.mask).count_ones() as usize <= 2 * self.wrong;
        let mut best = 0.0f32;
        if near {
            let n = w.chars().count();
            if n.abs_diff(self.letters) <= self.wrong {
                let d = changes(&self.word, w, self.wrong);
                if d <= self.wrong {
                    best = (1.0 - d as f32 / n.max(self.letters) as f32).powf(1.4);
                }
            }
            // Two sounds alone are too little when the letters say something else: lodi is lodhi, but not lady.
            let fits = self.sound.len() > 2
                || self.sound.len() == 2
                    && n.abs_diff(self.letters) < 2
                    && (self.loose || best > 0.0 && changes(&self.word, w, 1) < 2);
            if best < 0.9 && self.ascii && fits && sound(w) == self.sound && sounds(w) == self.sounds {
                best = 0.9;
            }
        }
        // The word is not finished and has a wrong letter: compare with the beginning.
        if end && best == 0.0 && self.letters > 3 && w.len() > self.word.len() {
            if (self.mask & !m).count_ones() as usize > self.wrong {
                return 0.0;
            }
            let mut d = self.wrong + 1;
            for cut in [self.letters, self.letters + 1, self.letters - 1] {
                if let Some((i, _)) = w.char_indices().nth(cut) {
                    d = d.min(changes(&self.word, &w[..i], self.wrong));
                }
            }
            if d <= self.wrong {
                best = (1.0 - d as f32 / self.letters as f32).powf(1.4) * 0.97;
            }
        }
        best
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fit(q: &str, name: &str) -> f32 {
        let p = crate::search::Place::new(name, "cafe", (0.0, 0.0));
        Query::new(q).fit(&crate::search::build::key(&p))
    }

    #[test]
    fn the_steps_of_the_rule() {
        assert_eq!(fit("india gate", "India Gate"), 1.0);
        assert!((fit("india", "India Gate") - 0.92).abs() < 0.01);
        assert!((fit("gate", "India Gate") - 0.8).abs() < 0.01);
        assert!((fit("gate india", "India Gate") - 0.76).abs() < 0.01);
        assert!((fit("ind", "India Gate") - 0.92).abs() < 0.01);
        assert_eq!(fit("park", "India Gate"), 0.0);
    }

    #[test]
    fn one_wrong_letter_in_four_is_fine() {
        for (q, n) in [
            ("indai gate", "India Gate"),
            ("conaught plase", "Connaught Place"),
            ("jndia gate", "India Gate"),
            ("lodi", "Lodhi Garden"),
            ("starbuks", "Starbucks"),
            ("humayuns tom", "Humayun's Tomb"),
            ("safdarjang", "Safdarjung Tomb"),
            ("mc donalds", "McDonald's"),
            ("mcdonalds", "Mc Donalds"),
            ("agresen ki baol", "Agrasen ki Baoli"),
            ("конаут плейс", "Connaught Place"),
        ] {
            let f = fit(q, n);
            assert!(f >= LEAST, "{q} {n} {f}");
        }
        for (q, n) in [
            ("bank", "Park"),
            ("metro", "Bistro Bar"),
            ("12", "13"),
            ("sector 12", "Sector 13"),
        ] {
            assert!(fit(q, n) < LEAST, "{q} {n} {}", fit(q, n));
        }
    }

    #[test]
    fn better_words_are_never_less() {
        for (q, better, worse) in [
            ("central park", "Central Park", "Central Park Hotel"),
            ("central park", "Central Park Hotel", "Hotel Central Park"),
            ("khan market", "Khan Market", "Police Post, Khan Market"),
            ("delhi", "Delhi", "Delhi Gate"),
            ("jan", "Janpath", "Hotel Janpath"),
            ("connaught", "Connaught Place", "Conaught Hotel"),
        ] {
            assert!(
                fit(q, better) > fit(q, worse),
                "{q}: {} {}",
                fit(q, better),
                fit(q, worse)
            );
        }
    }

    #[test]
    fn it_is_always_between_0_and_1() {
        let mut r = crate::testing::Dice(3);
        let mut w = |n: u64| {
            (0..1 + r.below(n))
                .filter_map(|_| {
                    char::from_u32([97, 0x915, 0x643, 0x4e2d, 0x30ab, 32][r.below(6) as usize] + r.below(9) as u32)
                })
                .collect::<String>()
        };
        for _ in 0..20_000 {
            let (a, b) = (w(12), w(20));
            let f = fit(&a, &b);
            assert!((0.0..=1.0).contains(&f), "{a} {b} {f}");
        }
    }

    #[test]
    fn hours_and_distance() {
        let k = |id| kinds().named(id).unwrap();
        assert!(nearness(1500.0, k("cafe"), 0.0) < 0.37 && nearness(1500.0, k("sight"), 0.0) > 0.88);
        assert_eq!((hour_fits(k("cafe"), 8.0), hour_fits(k("cafe"), 23.0)), (1.0, 0.0));
        assert!((WORDS + NEAR + KNOWN + YOU + NOW - 1.0).abs() < 1e-6);
    }
}
