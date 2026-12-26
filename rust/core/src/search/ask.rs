//! Sentences: "cafes within 5 minutes walk of a metro", "pharmacy open now on my way home", "khan market ke paas chai", "Shop
//! 12, 2nd floor, opposite PVR", "28.6129, 77.2295". A small grammar turns the words into a kind, limits, a place to look
//! at and an hour. There is no language model. What was understood comes back as chips, each of which can be taken away.
use crate::area::shape::Shape;
use crate::codes::{self, Link};
use crate::search::find::{Answer, Ask, Beside, Filter, Hit, Index};
use crate::search::kinds::{kinds, languages_at, Kind};
use crate::search::place::Place;
use crate::search::rank::{Query, Why};
use crate::search::words::plain;
use crate::{metres, Point, Stop};

/// One thing that was understood. Ask again with its `id` in [`Ask::without`] to take it away.
#[derive(Clone, Debug, PartialEq)]
pub struct Chip {
    pub id: String,
    /// `kind`, `flag`, `open`, `near`, `in`, `within`, `along`, `size`, `point`, `text`.
    pub what: &'static str,
    /// What to write on it: the title of the kind, the name of the filter or of the place. For `within`: `walk`, `ride`,
    /// `drive` (then `number` is minutes) or `metres`.
    pub text: String,
    /// Minutes, metres, square metres, or the hour of `open` in Unix seconds. 0 where there is none.
    pub number: f64,
}

/// Where the words say to look.
#[derive(Clone, Debug, PartialEq)]
struct Anchor {
    text: String,
    /// "in Jaipur" keeps to the inside, "near" does not.
    inside: bool,
}

#[derive(Clone, Debug, Default, PartialEq)]
struct Parsed {
    kind: Option<(Kind, String)>,
    flags: Vec<String>,
    /// `Some(None)`: now.
    open: Option<Option<Hour>>,
    /// Metres in a straight line, how it was said, the number that was said.
    within: Option<(f64, &'static str, f64)>,
    anchors: Vec<Anchor>,
    along: Option<String>,
    /// Square metres.
    size: Option<f64>,
    /// Words that are left: a name.
    rest: String,
}

/// "at 9 pm on sunday"
#[derive(Clone, Copy, Debug, PartialEq)]
struct Hour {
    /// Minutes after midnight.
    minute: i64,
    /// 0 is Monday.
    weekday: Option<i64>,
    /// Days from today.
    days: i64,
}

/// Words that say nothing about where or what.
const FILL: &str = " find show search get give tell looking look for any some the a an best good nice top great cheap cheapest \
    nearest closest please pls i im want need to go is are there where can we us my with that which has have having whats what \
    kahan kaha hai hain h mujhe muje koi dikhao dikha batao do chahiye chaiye accha achha acha acchi achhi sasta sasti sabse \
    ek ka ki ke ko se wala wali wale jo aur and or कहाँ कहां है हैं मुझे कोई दिखाओ दिखा बताओ चाहिए अच्छा अच्छी सस्ता सस्ती सबसे एक का की के को \
    से वाला वाली वाले जो और place places spot spots jagah जगह near ";
/// "Near me" and the like: no other place is meant.
const HERE: &str = " me here nearby yahan yaha yahin mere mera paas पास आसपास यहाँ यहां मेरे my location current location ";

fn in_list(list: &str, w: &str) -> bool {
    !w.is_empty() && list.contains(&format!(" {w} "))
}

/// What is looked for after a place: "ke paas".
const AFTER_NEAR: [&[&str]; 16] = [
    &["ke", "aas", "paas"],
    &["ke", "paas"],
    &["ke", "pas"],
    &["k", "paas"],
    &["ke", "nazdeek"],
    &["ke", "najdik"],
    &["ke", "samne"],
    &["ke", "saamne"],
    &["ke", "peeche"],
    &["के", "आस", "पास"],
    &["के", "आसपास"],
    &["के", "पास"],
    &["के", "नजदीक"],
    &["के", "सामने"],
    &["के", "पीछे"],
    &["se", "paas"],
];
const AFTER_IN: [&[&str]; 4] = [&["mein"], &["me"], &["में"], &["ke", "andar"]];
const BEFORE_NEAR: [&[&str]; 16] = [
    &["close", "to"],
    &["next", "to"],
    &["near", "to"],
    &["in", "front", "of"],
    &["across", "from"],
    &["around"],
    &["near"],
    &["nearby"],
    &["opposite"],
    &["opp"],
    &["behind"],
    &["beside"],
    &["besides"],
    &["from"],
    &["of"],
    &["at"],
];
const BEFORE_IN: [&[&str]; 3] = [&["inside"], &["within"], &["in"]];

fn number(w: &str) -> Option<f64> {
    if let Ok(v) = w.parse::<f64>() {
        return Some(v);
    }
    #[rustfmt::skip]
    const N: [(&str, f64); 40] = [
        ("one", 1.0),
        ("two", 2.0),
        ("three", 3.0),
        ("four", 4.0),
        ("five", 5.0),
        ("six", 6.0),
        ("seven", 7.0),
        ("eight", 8.0),
        ("nine", 9.0),
        ("ten", 10.0),
        ("fifteen", 15.0),
        ("twenty", 20.0),
        ("thirty", 30.0),
        ("half", 0.5),
        ("do", 2.0),
        ("teen", 3.0),
        ("char", 4.0),
        ("chaar", 4.0),
        ("paanch", 5.0),
        ("panch", 5.0),
        ("chhe", 6.0),
        ("saat", 7.0),
        ("aath", 8.0),
        ("nau", 9.0),
        ("das", 10.0),
        ("pandrah", 15.0),
        ("bees", 20.0),
        ("tees", 30.0),
        ("दो", 2.0),
        ("तीन", 3.0),
        ("चार", 4.0),
        ("पांच", 5.0),
        ("पाँच", 5.0),
        ("छह", 6.0),
        ("सात", 7.0),
        ("आठ", 8.0),
        ("दस", 10.0),
        ("पंद्रह", 15.0),
        ("बीस", 20.0),
        ("तीस", 30.0),
    ];
    N.iter().find(|n| n.0 == w).map(|n| n.1)
}

/// The tokens of a sentence, each used at most once.
struct Reader<'a> {
    w: Vec<&'a str>,
    used: Vec<bool>,
}

impl<'a> Reader<'a> {
    fn new(text: &'a str) -> Self {
        let w: Vec<&str> = text.split(' ').filter(|w| !w.is_empty()).collect();
        Self {
            used: vec![false; w.len()],
            w,
        }
    }
    fn is(&self, at: usize, words: &[&str]) -> bool {
        at + words.len() <= self.w.len()
            && words
                .iter()
                .enumerate()
                .all(|(k, x)| !self.used[at + k] && self.w[at + k] == *x)
    }
    /// The first place where one of these phrases stands.
    fn find(&self, phrases: &[&[&str]]) -> Option<(usize, usize)> {
        (0..self.w.len()).find_map(|i| phrases.iter().find(|p| self.is(i, p)).map(|p| (i, p.len())))
    }
    fn take(&mut self, from: usize, n: usize) {
        self.used[from..from + n].fill(true);
    }
    /// The words that follow and are not used yet.
    fn after(&self, from: usize) -> usize {
        self.used[from..].iter().take_while(|u| !**u).count()
    }
    fn before(&self, to: usize) -> usize {
        self.used[..to].iter().rev().take_while(|u| !**u).count()
    }
    fn text(&self, from: usize, n: usize) -> String {
        self.w[from..from + n].join(" ")
    }
}

/// Without the fill words at both ends: "a metro" is "metro".
fn trimmed(text: &str) -> String {
    let mut l: Vec<&str> = text.split(' ').collect();
    while l.len() > 1 && l.first().is_some_and(|w| in_list(FILL, w)) {
        l.remove(0);
    }
    while l.len() > 1
        && l.last()
            .is_some_and(|w| in_list(FILL, w) && !in_list(" place places ", w))
    {
        l.pop();
    }
    l.join(" ")
}

fn parse(text: &str, languages: &[&str]) -> Parsed {
    let mut p = Parsed::default();
    let mut r = Reader::new(text);
    let k = kinds();

    // On the way.
    let ways: [&[&str]; 14] = [
        &["on", "my", "way"],
        &["on", "the", "way"],
        &["along", "my", "way"],
        &["along", "the", "way"],
        &["along", "my", "route"],
        &["along", "the", "route"],
        &["on", "my", "route"],
        &["on", "route"],
        &["en", "route"],
        &["raste", "mein"],
        &["raste", "me"],
        &["raaste", "mein"],
        &["रास्ते", "में"],
        &["रस्ते", "में"],
    ];
    if let Some((i, n)) = r.find(&ways) {
        r.take(i, n);
        // In Hindi the target stands before: "ghar ke raste mein dawai".
        let hindi = !matches!(r.w[i], "on" | "along" | "en");
        let mut at = i + n;
        if r.is(at, &["to"]) {
            r.take(at, 1);
            at += 1;
        }
        let m = if hindi { 0 } else { r.after(at) };
        let stop = (0..m)
            .find(|j| matches!(r.w[at + j], "open" | "with" | "khula" | "within"))
            .unwrap_or(m);
        p.along = Some(trimmed(&r.text(at, stop)));
        r.take(at, stop);
        if hindi && i > 0 {
            let of = matches!(r.w[i - 1], "ke" | "के" | "k") as usize;
            let b = r.before(i - of);
            if of == 1 && b > 0 {
                p.along = Some(trimmed(&r.text(i - of - b, b)));
                r.take(i - of - b, b + of);
            }
        }
    }

    // "24 hours" is no walk of 24 hours.
    let always: [&[&str]; 7] = [
        &["24", "7"],
        &["24", "hours"],
        &["24", "hour"],
        &["24x7"],
        &["24h"],
        &["24", "ghante"],
        &["24", "घंटे"],
    ];
    if let Some((i, n)) = r.find(&always) {
        r.take(i, n);
        p.flags.push("always".into());
    }

    // Open, and when.
    let open: [&[&str]; 18] = [
        &["open", "right", "now"],
        &["open", "now"],
        &["now", "open"],
        &["still", "open"],
        &["currently", "open"],
        &["abhi", "khula"],
        &["abhi", "khuli"],
        &["abhi", "khule"],
        &["अभी", "खुला"],
        &["अभी", "खुली"],
        &["अभी", "खुले"],
        &["open"],
        &["khula"],
        &["khuli"],
        &["खुला"],
        &["खुली"],
        &["खुले"],
        &["geöffnet"],
    ];
    if r.w.len() > 1 {
        if let Some((i, n)) = r.find(&open) {
            r.take(i, n);
            for w in ["hua", "hui", "हुआ", "हुई"] {
                if r.is(i + n, &[w]) {
                    r.take(i + n, 1);
                }
            }
            p.open = Some(hour(&mut r));
        }
    }

    // "bigger than 5 football fields"
    let bigger: [&[&str]; 4] = [
        &["bigger", "than"],
        &["larger", "than"],
        &["more", "than"],
        &["at", "least"],
    ];
    if let Some((i, n)) = r.find(&bigger) {
        if let Some(v) = r.w.get(i + n).and_then(|w| number(w)) {
            let units: [(&[&str], f64); 13] = [
                (&["football", "fields"], 7_140.0),
                (&["football", "field"], 7_140.0),
                (&["football", "pitches"], 7_140.0),
                (&["soccer", "fields"], 7_140.0),
                (&["cricket", "grounds"], 16_000.0),
                (&["hectares"], 10_000.0),
                (&["hectare"], 10_000.0),
                (&["acres"], 4_046.86),
                (&["acre"], 4_046.86),
                (&["bigha"], 2_500.0),
                (&["square", "kilometres"], 1e6),
                (&["square", "km"], 1e6),
                (&["square", "metres"], 1.0),
            ];
            if let Some((u, m2)) = units.iter().find(|u| r.is(i + n + 1, u.0)) {
                p.size = Some(v * m2);
                r.take(i, n + 1 + u.len());
            }
        }
    }

    within(&mut r, &mut p);

    // The kind comes before the filters: "water" is no filter of "water park".
    // Places to look at. After "of" and "from" only when a distance was said.
    let far = p.within.is_some();
    for _ in 0..4 {
        if let Some((i, n)) = r
            .find(&BEFORE_NEAR)
            .filter(|&(i, _)| (far || !matches!(r.w[i], "of" | "from")) && (r.w[i] != "at" || i > 0))
        {
            let m = r.after(i + n);
            // The next "near" or "in" begins another place.
            let stop = (1..m)
                .find(|j| {
                    [&BEFORE_NEAR[..], &BEFORE_IN[..]]
                        .concat()
                        .iter()
                        .any(|b| r.is(i + n + j, b))
                })
                .unwrap_or(m);
            // "near" at the end, or before a word like "me".
            let text = trimmed(&r.text(i + n, stop));
            p.anchors.push(Anchor { text, inside: false });
            r.take(i, n + stop);
        } else {
            break;
        }
    }
    for _ in 0..2 {
        if let Some((i, n)) = r.find(&BEFORE_IN).filter(|(i, _)| *i > 0) {
            let m = r.after(i + n);
            if m == 0 {
                break;
            }
            p.anchors.push(Anchor {
                text: trimmed(&r.text(i + n, m)),
                inside: true,
            });
            r.take(i, n + m);
        } else {
            break;
        }
    }
    for (list, inside) in [(&AFTER_NEAR[..], false), (&AFTER_IN[..], true)] {
        if let Some((i, n)) = r.find(list).filter(|(i, _)| *i > 0) {
            let b = r.before(i);
            // "show me": no place stands before it.
            let text = trimmed(&r.text(i - b, b));
            if b == 0 || r.w[i] == "me" && in_list(" show give tell find get take let help ", r.w[i - 1]) {
                continue;
            }
            // "dhaba connaught place ke paas": what is looked for stands in front, when it does not come after.
            let words: Vec<&str> = r.w[i - b..i].to_vec();
            let skip = words.iter().take_while(|w| in_list(FILL, w)).count();
            let first = k.at_start(&words[skip..], languages).filter(|f| skip + f.1 < b);
            let later = (i + n..r.w.len())
                .any(|j| !r.used[j] && k.at_start(&r.w[j..], languages).is_some_and(|_| !in_list(FILL, r.w[j])));
            let own = first.filter(|_| !later).map_or(0, |f| skip + f.1);
            let text = if own > 0 {
                trimmed(&r.text(i - b + own, b - own))
            } else {
                text
            };
            p.anchors.push(Anchor { text, inside });
            r.take(i - b + own, b - own + n);
        }
    }
    p.anchors
        .retain(|a| !a.text.is_empty() && !a.text.split(' ').all(|w| in_list(HERE, w)));

    // Filters, the longest phrase first.
    for n in (1..=3).rev() {
        for i in 0..r.w.len() {
            if i + n > r.w.len() || r.used[i..i + n].iter().any(|u| *u) {
                continue;
            }
            if let Some(b) = k.flag_by_word(&r.text(i, n)) {
                let id = k.flags().get(b.trailing_zeros() as usize).map_or("", |f| f.id.as_str());
                p.flags.push(id.to_owned());
                r.take(i, n);
            }
        }
    }

    // What it is. The longest phrase that is a kind.
    let left: Vec<usize> = (0..r.w.len()).filter(|i| !r.used[*i]).collect();
    'kind: for n in (1..=4.min(left.len())).rev() {
        for s in left.windows(n) {
            if s[n - 1] - s[0] != n - 1 {
                continue;
            }
            let w = r.text(s[0], n);
            if n == 1 && in_list(FILL, &w) {
                continue;
            }
            if let Some(kind) = k.by_word(&w, languages) {
                p.kind = Some((kind, w));
                r.take(s[0], n);
                // "kitab ki dukan" and "coffee shop": the shop says nothing new.
                for i in s[0] + n..r.w.len().min(s[0] + n + 2) {
                    if !r.used[i] && in_list(" dukan dukaan dukaane shop shops store stores दुकान दुकानें ", r.w[i])
                    {
                        r.take(i, 1);
                    }
                }
                break 'kind;
            }
        }
    }
    let rest: Vec<&str> = (0..r.w.len())
        .filter(|i| !r.used[*i])
        .map(|i| r.w[i])
        .filter(|w| !in_list(FILL, w) && !in_list(HERE, w))
        .collect();
    p.rest = rest.join(" ");
    // "italian restaurant": the word belongs to the kind. "apollo pharmacy": a name, together with its kind.
    p
}

/// "within 5 minutes walk", "5 min drive", "under 2 km", "500 m"
fn within(r: &mut Reader, p: &mut Parsed) {
    for i in 0..r.w.len() {
        // "5min" and "2km" are one word.
        let (v, unit, n) = match number(r.w[i]) {
            _ if r.used[i] => continue,
            Some(v) => (v, r.w.get(i + 1).copied().unwrap_or(""), 2),
            None => {
                let end = r.w[i].bytes().take_while(|b| b.is_ascii_digit()).count();
                match r.w[i][..end].parse::<f64>() {
                    Ok(v) if end > 0 => (v, &r.w[i][end..], 1),
                    _ => continue,
                }
            }
        };
        let minutes = matches!(
            unit,
            "min" | "mins" | "minute" | "minutes" | "minuten" | "minutos" | "minat" | "mint" | "मिनट"
        );
        let hours = matches!(unit, "hour" | "hours" | "ghante" | "ghanta" | "घंटे" | "घंटा");
        let scale = match unit {
            "m" | "metre" | "metres" | "meter" | "meters" | "मीटर" => 1.0,
            "km" | "kms" | "kilometre" | "kilometres" | "kilometer" | "kilometers" | "किमी" | "किलोमीटर" => {
                1000.0
            }
            "mile" | "miles" | "mi" => 1609.34,
            "yards" | "yard" => 0.9144,
            "blocks" => 100.0,
            _ => 0.0,
        };
        if !minutes && !hours && scale == 0.0 || r.w.len() < 3 && n == 2 {
            continue;
        }
        let mut end = i + n;
        let mut how = "walk";
        while end < r.w.len() && !r.used[end] {
            match r.w[end] {
                "walk" | "walking" | "foot" | "paidal" | "पैदल" | "away" | "distance" | "ki" | "की" | "doori"
                | "दूरी" | "on" | "by" => {}
                "drive" | "driving" | "car" | "gaadi" | "गाड़ी" => how = "drive",
                "ride" | "cycling" | "cycle" | "bike" => how = "ride",
                "mein" | "me" | "में" | "per" | "pe" | "par" | "पर" | "ke" | "andar" | "के" | "अंदर" =>
                    {}
                _ => break,
            }
            end += 1;
        }
        // Streets are longer than the straight line. Metres a minute: 80, 230 and 400 on the street.
        let speed = match how {
            "drive" => 400.0 / 1.4,
            "ride" => 230.0 / 1.3,
            _ => 80.0 / 1.25,
        };
        p.within = Some(if scale > 0.0 {
            (v * scale, "metres", v * scale)
        } else {
            let v = if hours { v * 60.0 } else { v };
            (v * speed, how, v)
        });
        let mut from = i;
        while from > 0
            && !r.used[from - 1]
            && matches!(
                r.w[from - 1],
                "within" | "under" | "in" | "less" | "than" | "max" | "a" | "only" | "about"
            )
        {
            from -= 1;
        }
        r.take(from, end - from);
        return;
    }
}

/// After "open": "at 9 pm", "on sunday", "tomorrow", "late". Else now.
fn hour(r: &mut Reader) -> Option<Hour> {
    let mut h = Hour {
        minute: -1,
        weekday: None,
        days: 0,
    };
    const DAYS: [&[&str]; 7] = [
        &["monday", "mondays", "somvar", "सोमवार"],
        &["tuesday", "tuesdays", "mangalvar", "मंगलवार"],
        &["wednesday", "wednesdays", "budhvar", "बुधवार"],
        &["thursday", "thursdays", "guruvar", "गुरुवार"],
        &["friday", "fridays", "shukravar", "शुक्रवार"],
        &["saturday", "saturdays", "shanivar", "शनिवार"],
        &["sunday", "sundays", "ravivar", "itvar", "रविवार", "इतवार"],
    ];
    for i in 0..r.w.len() {
        if r.used[i] {
            continue;
        }
        let w = r.w[i];
        let mut n = 1;
        if let Some(d) = DAYS.iter().position(|d| d.contains(&w)) {
            h.weekday = Some(d as i64);
        } else if matches!(w, "tomorrow" | "kal" | "कल") {
            h.days = 1;
        } else if matches!(w, "tonight" | "late" | "night") {
            h.minute = h.minute.max(if w == "tonight" { 21 * 60 } else { 23 * 60 });
        } else {
            // "9 pm", "9pm", "21 30", "9 baje"
            let digits = w.bytes().take_while(|b| b.is_ascii_digit()).count();
            let Ok(v) = w[..digits].parse::<i64>() else { continue };
            let (mut end, mut min) = (&w[digits..], 0);
            if end.is_empty() {
                if let Some(m) = r.w.get(i + 1).and_then(|m| m.parse::<i64>().ok()).filter(|m| *m < 60) {
                    min = m;
                    n = 2;
                }
                if let Some(e) =
                    r.w.get(i + n)
                        .filter(|e| matches!(**e, "am" | "pm" | "baje" | "बजे" | "oclock" | "uhr"))
                {
                    end = e;
                    n += 1;
                }
            }
            let asked = i > 0 && matches!(r.w[i - 1], "at" | "till" | "until" | "after" | "by");
            let v = match end {
                "pm" if v < 12 => v + 12,
                "am" if v == 12 => 0,
                "am" | "pm" | "baje" | "बजे" | "oclock" | "uhr" => v,
                "" if asked => {
                    if v < 7 {
                        v + 12
                    } else {
                        v
                    }
                }
                _ => continue,
            };
            if v > 24 {
                continue;
            }
            h.minute = v * 60 + min;
        }
        r.take(i, n);
        if i > 0 && !r.used[i - 1] && matches!(r.w[i - 1], "at" | "on" | "till" | "until" | "after" | "by") {
            r.take(i - 1, 1);
        }
    }
    (h.minute >= 0 || h.weekday.is_some() || h.days > 0).then_some(Hour {
        minute: if h.minute < 0 { 12 * 60 } else { h.minute },
        ..h
    })
}

impl Hour {
    /// The next such moment at a place.
    fn unix(&self, now: i64, at: Point) -> i64 {
        let zone = crate::zones::offset(at, now) as i64;
        let today = (now + zone).div_euclid(86_400);
        // 1 January 1970 was a Thursday.
        let is = (today + 3).rem_euclid(7);
        let days = self.weekday.map_or(self.days, |w| (w - is).rem_euclid(7));
        let t = (today + days) * 86_400 + self.minute * 60 - zone;
        if t < now && days == 0 && self.days == 0 {
            t + if self.weekday.is_some() { 7 } else { 1 } * 86_400
        } else {
            t
        }
    }
}

/// What the words ask the app itself to do.
fn action(text: &str) -> &'static str {
    let t = trimmed(text);
    let is = |l: &[&str]| l.contains(&t.as_str()) || l.contains(&text);
    if is(&[
        "home",
        "go home",
        "take me home",
        "way home",
        "navigate home",
        "drive home",
        "ghar",
        "ghar chalo",
        "ghar jana",
        "ghar le chalo",
        "घर",
        "घर चलो",
        "घर जाना",
        "घर ले चलो",
        "nach hause",
        "zuhause",
        "casa",
        "a casa",
        "maison",
        "eve git",
    ]) {
        "home"
    } else if is(&[
        "work",
        "go to work",
        "take me to work",
        "navigate to work",
        "kaam",
        "daftar chalo",
        "काम",
        "arbeit",
        "trabajo",
        "travail",
    ]) {
        "work"
    } else if is(&[
        "where did i park",
        "did i park",
        "where is my car",
        "wheres my car",
        "my car",
        "find my car",
        "car",
        "parked car",
        "my parking",
        "where i parked",
        "meri gaadi",
        "meri gaadi kahan",
        "gaadi kahan",
        "gaadi",
        "meri car",
        "मेरी गाड़ी",
        "मेरी गाड़ी कहां",
        "गाड़ी कहां",
        "गाड़ी",
        "wo ist mein auto",
        "donde esta mi coche",
        "ou est ma voiture",
    ]) {
        "parked"
    } else {
        ""
    }
}

fn point_answer(index: &Index, at: Point, name: String, ask: &Ask) -> Answer {
    let me = ask.from();
    let mut place = Place::new(&name, "place", at);
    let a = index.at(at);
    place.street.clone_from(&a.street);
    place.house.clone_from(&a.house);
    place.area = a.line();
    if place.name.is_empty() {
        place.name = codes::write(at, codes::Form::Degrees);
    }
    let text = place.name.clone();
    let why = Why {
        words: 1.0,
        ..Why::default()
    };
    Answer {
        near: vec![Hit {
            place,
            metres: metres(me, at),
            more: vec![],
            why,
            beside: None,
        }],
        understood: vec![Chip {
            id: "point".into(),
            what: "point",
            text,
            number: 0.0,
        }],
        from: me,
        ..Answer::default()
    }
}

pub(crate) fn find(index: &Index, ask: &Ask, stop: &Stop) -> Answer {
    let me = ask.from();
    let raw = ask.words.trim();
    if raw.is_empty() {
        return Answer {
            from: me,
            ..Answer::default()
        };
    }
    match codes::link(raw) {
        Some(Link::At(p, name)) => return point_answer(index, p, name, ask),
        Some(Link::Words(w)) => {
            return find(
                index,
                &Ask {
                    words: w,
                    ..ask.clone()
                },
                stop,
            )
        }
        Some(Link::Thing(id)) => {
            if let Some(p) = index.by_id(id) {
                let mut a = point_answer(index, p.at, String::new(), ask);
                a.near[0].place = p;
                return a;
            }
            return Answer {
                from: me,
                link: Some(raw.to_owned()),
                ..Answer::default()
            };
        }
        Some(Link::Short(l)) => {
            return Answer {
                from: me,
                link: Some(l),
                ..Answer::default()
            }
        }
        None => {}
    }
    if let Some(p) = codes::read(raw, me) {
        return point_answer(index, p, String::new(), ask);
    }

    let text = plain(raw);
    // The shop and the floor say nothing that a map knows.
    let short: Vec<String> = raw
        .split([',', '\n'])
        .map(|p| bare(&plain(p)))
        .filter(|p| !p.is_empty())
        .collect();
    // A sentence that finds nothing may have been a name after all: "haat mahila" is no market for women.
    let mut look = None;
    let read = sentence(index, ask, &short.join(" "), me, stop).filter(|a| {
        if a.understood.iter().any(|c| c.what == "in") {
            look = unknown_there(a, me);
        }
        !(a.near.is_empty() && ask.without.is_empty() && a.target.is_none() && !stop.stopped()) || {
            let named = index.names(raw, ask, me, stop);
            !named.near.iter().any(|h| h.why.words >= 0.75)
        }
    });
    let mut answer = read.unwrap_or_else(|| {
        let mut a = index.names(raw, ask, me, stop);
        if !stop.stopped() {
            address(index, ask, raw, me, stop, &mut a);
        }
        a
    });
    answer.look = answer.look.or(look);
    if answer.understood.is_empty() && answer.look.is_none() && !stop.stopped() {
        in_town(index, ask, &text, me, stop, &mut answer);
    }
    answer.action = action(&text);
    let q = Query::new(raw);
    let mut pages: Vec<(f32, &str)> = ask
        .pages
        .iter()
        .map(|(id, words)| {
            (
                words.split(',').map(|w| q.fit(&plain(w))).fold(0.0, f32::max),
                id.as_str(),
            )
        })
        .filter(|p| p.0 >= 0.78 && text.chars().count() > 1)
        .collect();
    pages.sort_by(|a, b| b.0.total_cmp(&a.0));
    answer.pages = pages.into_iter().take(3).map(|p| p.1.to_owned()).collect();
    answer
}

/// So far away the places around the person do not have what is there.
const ELSEWHERE: f64 = 20_000.0;

/// Where to look when an answer about another town has nothing close to the middle of it: the places there are not in the files.
fn unknown_there(a: &Answer, me: Point) -> Option<Point> {
    let close = a.near.iter().any(|h| metres(h.place.at, a.from) < 3_000.0);
    (!close && metres(me, a.from) > 5_000.0).then_some(a.from)
}

/// "Taj Mahal Agra", "Paris Eiffel Tower", "petrol pump Noida": a name or a kind, and the town it is in, without a word such
/// as "in". What is found there comes first, unless something here has exactly these words and is as known.
fn in_town(index: &Index, ask: &Ask, text: &str, me: Point, stop: &Stop, a: &mut Answer) {
    // What is known here by these words is meant: "Karol Bagh Metro".
    let first = a.near.first().map_or((0.0, 0.0), |h| (h.why.words, h.why.known));
    // So is a famous place far away. One that nobody knows may be a copy in the wrong street.
    let led = a.lead.as_ref().is_some_and(|h| h.why.known >= 0.3);
    if led || !ask.without.is_empty() || first.0 >= 0.95 && first.1 >= 0.3 {
        return;
    }
    let words: Vec<&str> = text.split(' ').filter(|w| !w.is_empty()).collect();
    if !(2..=9).contains(&words.len()) {
        return;
    }
    let mut parts = vec![];
    for behind in [true, false] {
        for k in (1..=3.min(words.len() - 1)).rev() {
            let cut = if behind { words.len() - k } else { k };
            let (l, r) = (words[..cut].join(" "), words[cut..].join(" "));
            parts.push(if behind { (l, r, behind) } else { (r, l, behind) });
        }
    }
    let mut languages: Vec<&str> = vec![ask.language.split(['-', '_']).next().unwrap_or("en"), "en", "hi"];
    languages.extend(languages_at(me));
    let found = parts
        .iter()
        .filter(|(head, town, _)| town.chars().count() > 2 && head.chars().count() > 1)
        .filter(|(_, town, _)| kinds().by_word(town, &languages).is_none())
        .find_map(|(head, town, behind)| index.town(town, me).map(|t| (head.clone(), town.as_str(), t, *behind)));
    let Some((head, said, town, behind)) = found else {
        if first.0 < 0.75 {
            in_street(index, ask, &parts, me, stop, a);
        }
        return;
    };
    let whole = Query::new(text);
    // Something here that is called exactly like all of it.
    let here = a
        .near
        .iter()
        .filter(|h| h.why.words >= 0.99 && whole.is_name(&plain(&h.place.name)))
        .map(|h| h.why.known)
        .fold(-1.0, f32::max);
    let id = kinds().about(town.kind).id.as_str();
    let wide = matches!(id, "state" | "country");
    let reach = match id {
        "city" => 45_000.0,
        "town" => 20_000.0,
        _ => 6_000.0,
    };
    let away = metres(me, town.at);
    let kind = kinds().by_word(&head, &languages);
    if let Some(k) = kind.filter(|_| !behind && first.0 >= 0.9) {
        // "New York Pizza" is a name that is here, and "Agra Fort" a sight that is there, whatever else has its name.
        if !matches!(kinds().about(k).group.as_str(), "sight" | "faith" | "nature" | "park") {
            return;
        }
    }
    if kind.is_some() && here < 0.0 && id != "country" {
        // A kind: the same as "petrol pump in Noida".
        let said = format!("{head} in {said}");
        if let Some(b) = sentence(index, ask, &said, me, stop) {
            let look = unknown_there(&b, me);
            if !b.near.is_empty() {
                *a = b;
            }
            a.look = look;
            return;
        }
    }
    let there = Ask { most: 8, ..ask.clone() };
    let names: Vec<String> = std::iter::once(&town.name)
        .chain(town.names.iter().map(|n| &n.1))
        .map(|n| plain(n))
        .chain([said.to_owned()])
        .filter(|n| n.chars().count() > 2)
        .collect();
    let from = if wide || away < ELSEWHERE { me } else { town.at };
    let mut found: Vec<Hit> = vec![];
    for name in [text, head.as_str()] {
        let b = index.names(name, &there, from, stop);
        let l = b.lead.into_iter().chain(b.near).chain(b.far).filter(|h| {
            h.why.words >= if name == text { 0.95 } else { 0.9 }
                && h.place.id != town.id
                && if wide {
                    let area = plain(&h.place.area);
                    names.iter().any(|n| area.contains(n.as_str()))
                } else {
                    metres(h.place.at, town.at) <= reach
                }
        });
        for mut h in l {
            if !found.iter().any(|f| f.place.id == h.place.id) {
                h.metres = metres(me, h.place.at);
                found.push(h);
            }
        }
    }
    // The one that everybody means first; the others as they came.
    let known = |h: &Hit| h.why.known;
    if let Some(i) = (0..found.len()).max_by(|x, y| known(&found[*x]).total_cmp(&known(&found[*y]))) {
        if known(&found[i]) >= known(&found[0]) + 0.15 {
            let h = found.remove(i);
            found.insert(0, h);
        }
    }
    let sure = found.first().is_some_and(|h| known(h) >= 0.3);
    if !sure && !wide && away > ELSEWHERE && here < 0.3 {
        a.look = Some(town.at);
    }
    let after = here >= 0.0 && found.first().is_some_and(|h| known(h) < here + 0.15);
    if found.is_empty() || after && away > ELSEWHERE {
        return;
    }
    let ids: Vec<_> = found.iter().map(|h| h.place.id).collect();
    a.near.retain(|h| !ids.contains(&h.place.id));
    a.far.retain(|h| !ids.contains(&h.place.id));
    if away < ELSEWHERE {
        found.truncate(3);
        // Something is called exactly like all of the words: it stays first.
        let to = usize::from(after && !a.near.is_empty());
        a.near.splice(to..to, found);
        a.near.truncate(ask.most);
    } else {
        let was = a.lead.replace(found.remove(0)).filter(|h| !ids.contains(&h.place.id));
        a.far.splice(0..0, found.into_iter().chain(was));
        a.far.truncate(ask.most);
    }
}

/// "Burger King Janpath", "Karim's Jama Masjid": a name and the street, station or sight around here that it is next to.
fn in_street(index: &Index, ask: &Ask, parts: &[(String, String, bool)], me: Point, stop: &Stop, a: &mut Answer) {
    for (head, beside, _) in parts
        .iter()
        .filter(|p| p.2 && p.0.chars().count() > 2 && p.1.chars().count() > 3)
    {
        let quick = Ask {
            only: Filter::default(),
            most: 6,
            when: 0,
            ..ask.clone()
        };
        let b = index.names(beside, &quick, me, stop);
        let there: Vec<Point> = b
            .near
            .iter()
            .filter(|h| h.why.words >= 0.95 && h.metres < 40_000.0)
            .map(|h| h.place.at)
            .take(4)
            .collect();
        let mut found: Vec<Hit> = vec![];
        for at in there {
            if stop.stopped() {
                return;
            }
            let l = index.names(head, &Ask { most: 6, ..ask.clone() }, at, stop).near;
            for mut h in l {
                if h.why.words >= 0.8
                    && metres(at, h.place.at) < 1_500.0
                    && !found.iter().any(|f| f.place.id == h.place.id)
                {
                    h.metres = metres(me, h.place.at);
                    h.more.clear();
                    found.push(h);
                }
            }
        }
        if !found.is_empty() {
            let ids: Vec<_> = found.iter().map(|h| h.place.id).collect();
            a.near.retain(|h| !ids.contains(&h.place.id));
            a.near.splice(0..0, found);
            a.near.truncate(ask.most);
            a.meant = None;
            return;
        }
    }
}

/// Reads the words as a sentence. `None` when they are a name, or say something that cannot be found.
fn sentence(index: &Index, ask: &Ask, text: &str, me: Point, stop: &Stop) -> Option<Answer> {
    if !text.contains(' ') {
        return None;
    }
    let mut languages: Vec<&str> = vec![ask.language.split(['-', '_']).next().unwrap_or("en"), "en", "hi"];
    languages.extend(languages_at(me));
    let mut p = parse(text, &languages);
    let without = |id: &str| ask.without.iter().any(|w| w == id);
    if without("open") {
        p.open = None;
    }
    if without("within") {
        p.within = None;
    }
    if without("near") {
        p.anchors.clear();
    }
    if without("along") {
        p.along = None;
    }
    if without("size") {
        p.size = None;
    }
    p.flags.retain(|f| !without(&format!("flag:{f}")));
    let limited =
        p.open.is_some() || p.within.is_some() || !p.anchors.is_empty() || p.along.is_some() || p.size.is_some();
    if p.kind.is_none() && p.rest.is_empty() && !limited && p.flags.is_empty() {
        return None;
    }
    let mut name = p.rest.clone();
    match &p.kind {
        // "apollo pharmacy open now" and "park hotel near me": the kind is a part of the name.
        Some((_, w)) if !p.rest.is_empty() => {
            let whole = plain(text);
            name = if whole.find(w.as_str()) < whole.find(p.rest.as_str()) {
                format!("{w} {}", p.rest)
            } else {
                format!("{} {w}", p.rest)
            };
            if !limited && p.flags.is_empty() {
                return None;
            }
        }
        // "chai" alone, or "good chai": searching for the word does it all.
        Some(_) if !limited && p.flags.is_empty() && ask.without.is_empty() => return None,
        None if !limited => return None,
        // Only "opposite PVR": an address, and the hint is all there is.
        None if p.rest.is_empty() && p.flags.is_empty() && p.open.is_none() && p.within.is_none() => return None,
        _ => {}
    }
    // A place that is called exactly like this is what they mean: "Food in the City".
    if ask.without.is_empty() {
        let quick = Ask {
            most: 3,
            only: Filter::default(),
            ..ask.clone()
        };
        let names = index.names(text, &quick, me, stop);
        let q = Query::new(text);
        if names.near.iter().any(|h| q.is_name(&plain(&h.place.name))) {
            return None;
        }
    }

    let mut chips = vec![];
    let mut chip = |id: &str, what, text: &str, number| {
        chips.push(Chip {
            id: id.into(),
            what,
            text: text.into(),
            number,
        });
    };
    let mut only = ask.only.clone();
    let mut from = me;
    let mut when = ask.when;
    let mut beside: Option<Vec<Place>> = None;

    if let Some((k, _)) = p.kind.as_ref().filter(|_| p.rest.is_empty()) {
        chip("kind", "kind", kinds().title(*k, &ask.language), 0.0);
    } else if !name.is_empty() {
        chip("text", "text", &name, 0.0);
    }
    for f in &p.flags {
        only.flags |= kinds().flag(f);
        chip(&format!("flag:{f}"), "flag", f, 0.0);
    }

    // Where: the first of the places that can be found. "Opposite PVR, near gate 4" has two chances.
    let mut found = p.anchors.is_empty();
    for a in &p.anchors {
        if let Some(k) = kinds().by_word(&a.text, &languages) {
            if !a.inside {
                let filter = Filter {
                    kinds: near_kinds(k),
                    ..Filter::default()
                };
                let l: Vec<Place> = index
                    .around_with(me, &filter, 25_000.0, 400, 0)
                    .into_iter()
                    .map(|p| p.1)
                    .collect();
                if !l.is_empty() {
                    chip("near", "near", kinds().title(k, &ask.language), 0.0);
                    beside = Some(l);
                    found = true;
                    break;
                }
            }
        }
        let own = ask
            .yours
            .iter()
            .find(|y| !y.name.is_empty() && Query::new(&a.text).fit(&plain(&y.name)) >= 0.9);
        let place = own
            .map(|y| Place::new(&y.name, "place", y.at))
            .or_else(|| anchor(index, ask, a, me, stop));
        if let Some(place) = place {
            from = place.at;
            chip("near", if a.inside { "in" } else { "near" }, &place.name, 0.0);
            let id = kinds().about(place.kind).id.as_str();
            let area = match id {
                "city" => 15_000.0,
                "town" => 6_000.0,
                "suburb" | "village" => 1_800.0,
                _ => 0.0,
            };
            if a.inside && area > 0.0 && p.within.is_none() {
                only.shape = Some(Shape::Circle { at: from, metres: area });
            }
            found = true;
            break;
        }
    }
    if !found {
        return None;
    }
    if let Some((m, how, n)) = p.within {
        chip("within", "within", how, n);
        if beside.is_none() {
            only.shape = Some(Shape::Circle { at: from, metres: m });
        }
    }
    if let Some(h) = &p.open {
        only.open = true;
        let at = h.map(|h| h.unix(ask.when, from));
        when = at.unwrap_or(when);
        chip(
            "open",
            "open",
            if at.is_some() { "at" } else { "now" },
            at.unwrap_or(0) as f64,
        );
    }
    if let Some(m2) = p.size {
        chip("size", "size", "", m2);
    }
    let mut target = None;
    if let Some(to) = &p.along {
        // The app has the real way. Until it is there, a band along the straight line is a fair guess.
        let home = matches!(to.as_str(), "" | "home" | "ghar" | "घर");
        let word = if home { "home" } else { to.as_str() };
        let own = ask
            .yours
            .iter()
            .find(|y| Query::new(word).fit(&plain(&y.name)) >= 0.9)
            .map(|y| (y.name.clone(), y.at));
        let place = own.or_else(|| {
            let a = Anchor {
                text: to.clone(),
                inside: false,
            };
            (!home)
                .then(|| anchor(index, ask, &a, me, stop))
                .flatten()
                .map(|p| (p.name, p.at))
        });
        chip("along", "along", place.as_ref().map_or(word, |p| &p.0), 0.0);
        if let Some((_, at)) = place {
            only.shape = Some(Shape::Band {
                line: vec![me, at],
                metres: 1_200.0,
                stops: vec![],
            });
            target = Some(at);
        }
    }

    let word = match (&p.kind, p.rest.is_empty()) {
        (Some((_, w)), true) => w.clone(),
        _ => name.clone(),
    };
    let most = if beside.is_some() || p.size.is_some() {
        400
    } else {
        ask.most
    };
    let next = Ask {
        only: only.clone(),
        when,
        most,
        ..ask.clone()
    };
    let mut a = if word.is_empty() || (p.kind.is_some() && p.rest.is_empty()) {
        // A kind: all of them around, and not only those with the word in their name.
        kind_answer(index, &next, p.kind.as_ref().map(|k| k.0), from, stop)
    } else {
        index.names(&word, &next, from, stop)
    };
    if let Some(l) = beside {
        let most = p.within.map_or(500.0, |w| w.0);
        a.near.retain_mut(|h| {
            let best = l
                .iter()
                .filter(|b| b.id != h.place.id)
                .map(|b| (metres(b.at, h.place.at), b))
                .min_by(|a, b| a.0.total_cmp(&b.0));
            h.beside = best.map(|(metres, b)| Beside {
                name: b.name.clone(),
                at: b.at,
                metres,
            });
            best.is_some_and(|b| b.0 <= most)
        });
    }
    if let Some(m2) = p.size {
        // What has no known size is left out, and the chip says why the list is short.
        a.near.retain(|h| {
            h.place
                .more("area")
                .and_then(|v| v.parse::<f64>().ok())
                .is_some_and(|v| v >= m2)
        });
    }
    a.near.truncate(ask.most);
    // With a limit, what lies elsewhere is not an answer.
    a.far.clear();
    a.lead = None;
    a.understood = chips;
    a.from = from;
    a.target = target;
    Some(a)
}

/// Around a "metro" may be a gate or a station, around a "station" both kinds of stations.
fn near_kinds(k: Kind) -> Vec<Kind> {
    let also: &[&str] = match kinds().about(k).id.as_str() {
        "metro" => &["metro_gate"],
        "train" => &["metro"],
        "worship" => &["temple", "mosque", "church", "gurdwara"],
        "park" => &["garden"],
        _ => &[],
    };
    std::iter::once(k)
        .chain(also.iter().filter_map(|a| kinds().named(a)))
        .collect()
}

fn kind_answer(index: &Index, ask: &Ask, kind: Option<Kind>, from: Point, stop: &Stop) -> Answer {
    match kind {
        Some(k) => {
            let word = kinds().title(k, "en").to_owned();
            let mut a = index.names(&word, ask, from, stop);
            // Names that only sound like the kind are not of it.
            let family = crate::search::find::family(k);
            a.near
                .retain(|h| family.contains(&h.place.kind) || h.why.words >= 0.95 && h.place.kind == k);
            a.kinds.clear();
            a
        }
        // "vegan near me": any kind with these filters.
        None => {
            let l = index.around_with(from, &ask.only, 25_000.0, ask.most, ask.when);
            let near = l
                .into_iter()
                .map(|(metres, place)| Hit {
                    why: Why {
                        words: 1.0,
                        near: 1.0,
                        known: place.known,
                        ..Why::default()
                    },
                    place,
                    metres,
                    more: vec![],
                    beside: None,
                })
                .collect();
            Answer {
                near,
                from,
                ..Answer::default()
            }
        }
    }
}

/// The place that stands for "near Khan Market" or "in Jaipur".
fn anchor(index: &Index, ask: &Ask, a: &Anchor, me: Point, stop: &Stop) -> Option<Place> {
    let quick = Ask {
        only: Filter::default(),
        most: 8,
        when: 0,
        ..ask.clone()
    };
    let found = index.names(&a.text, &quick, me, stop);
    let is_area = |h: &Hit| kinds().about(h.place.kind).group == "area";
    let good = |h: &&Hit| h.why.words >= 0.7;
    let near = || found.near.iter().filter(good);
    let far = || found.lead.iter().chain(&found.far).filter(|h| h.why.words >= 0.98);
    let pick = if a.inside {
        near()
            .find(|h| is_area(h) && h.why.words >= 0.9)
            .or_else(|| far().find(|h| is_area(h)))
            .or_else(|| near().next())
    } else {
        found.lead.iter().chain(near()).next()
    };
    pick.or_else(|| far().next()).map(|h| h.place.clone())
}

/// "Shop 12, 2nd floor, opposite PVR, near gate 4", "12 Janpath, New Delhi 110001". Puts what it finds first.
fn address(index: &Index, ask: &Ask, raw: &str, me: Point, stop: &Stop, a: &mut Answer) {
    let has_number = raw.chars().any(|c| c.is_numeric());
    let parts: Vec<String> = raw
        .split([',', '\n', ';'])
        .map(plain)
        .map(|p| bare(&p))
        .filter(|p| !p.is_empty())
        .collect();
    if parts.is_empty() || !has_number && parts.len() < 2 {
        return;
    }
    let exact = a.near.first().is_some_and(|h| h.why.words >= 0.99) || a.lead.is_some();
    if exact {
        return;
    }
    // The town or quarter among the last parts moves the point to look from.
    let mut from = me;
    let mut town = None;
    if parts.len() > 1 {
        for p in parts[1..].iter().rev() {
            let at = Anchor {
                text: p.clone(),
                inside: true,
            };
            if let Some(x) = anchor(index, ask, &at, from, stop)
                .filter(|x| kinds().about(x.kind).group == "area" && kinds().about(x.kind).id != "street")
            {
                from = x.at;
                town = Some(x.name);
            }
        }
    }
    let mut first: Option<Hit> = None;
    let mut chips = vec![];
    let hit = |place: Place, words: f32| Hit {
        metres: metres(from, place.at),
        why: Why {
            words,
            near: 1.0,
            known: place.known,
            ..Why::default()
        },
        place,
        more: vec![],
        beside: None,
    };
    // A number beside a street: "12 janpath", "janpath 12", "12, janpath".
    for (i, p) in parts.iter().enumerate() {
        let w: Vec<&str> = p.split(' ').collect();
        let is_number = |w: &str| w.len() <= 6 && w.bytes().next().is_some_and(|b| b.is_ascii_digit()) && w.is_ascii();
        let pair = if w.len() > 1 && is_number(w[0]) {
            Some((w[1..].join(" "), w[0]))
        } else if w.len() > 1 && is_number(w[w.len() - 1]) {
            Some((w[..w.len() - 1].join(" "), w[w.len() - 1]))
        } else if w.len() == 1 && is_number(w[0]) {
            parts.get(i + 1).map(|s| (s.clone(), w[0]))
        } else {
            None
        };
        if let Some(place) = pair.and_then(|(s, n)| index.house(&s, n, from)) {
            first = Some(hit(place, 1.0));
            break;
        }
    }
    // Else the first part that has a name, near the town that was said. Then what it is opposite of.
    if first.is_none() && (parts.len() > 1 || bare(&plain(raw)) != plain(raw)) {
        for p in &parts {
            let mut words = p.as_str();
            for b in BEFORE_NEAR
                .iter()
                .filter(|b| b.len() == 1 && !matches!(b[0], "of" | "from"))
            {
                words = words
                    .strip_prefix(b[0])
                    .filter(|r| r.starts_with(' '))
                    .unwrap_or(words)
                    .trim_start();
            }
            if town.as_deref().is_some_and(|t| plain(t) == words) && parts.len() > 1 {
                continue;
            }
            let quick = Ask {
                most: 3,
                when: 0,
                ..ask.clone()
            };
            let found = index.names(words, &quick, from, stop);
            if let Some(h) = found.near.into_iter().next().filter(|h| h.why.words >= 0.78) {
                chips.push(Chip {
                    id: "near".into(),
                    what: "near",
                    text: h.place.name.clone(),
                    number: 0.0,
                });
                first = Some(h);
                break;
            }
        }
    }
    if let Some(h) = first {
        a.near.retain(|o| o.place.id != h.place.id);
        a.near.insert(0, h);
        a.near.truncate(ask.most.max(1));
        a.understood = chips;
        a.meant = None;
    }
}

/// Without the shop, the floor and the postcode, which no map knows: "shop no 12 2nd floor" is nothing.
fn bare(p: &str) -> String {
    let w: Vec<&str> = p.split(' ').collect();
    let mut keep: Vec<&str> = vec![];
    let mut i = 0;
    while i < w.len() {
        let is = |k: usize, l: &[&str]| w.get(k).is_some_and(|x| l.contains(x));
        if is(
            i,
            &[
                "shop",
                "flat",
                "unit",
                "suite",
                "room",
                "apartment",
                "apt",
                "dukan",
                "stall",
                "cabin",
                "दुकान",
                "फ्लैट",
            ],
        ) {
            let no = is(i + 1, &["no", "number", "nr", "नंबर"]) as usize;
            if w.get(i + 1 + no)
                .is_some_and(|x| x.chars().any(|c| c.is_ascii_digit()) || x.len() == 1)
            {
                i += 2 + no;
                continue;
            }
        }
        let floors = ["floor", "manzil", "मंजिल", "stock", "etage", "piso"];
        if is(i + 1, &floors) || is(i, &floors) && w.get(i + 1).is_some_and(|x| x.bytes().all(|b| b.is_ascii_digit())) {
            i += 2;
            continue;
        }
        // A postcode of India or a five digit one, when it is not the first thing.
        if (keep.len() + i > 0) && matches!(w[i].len(), 5 | 6) && w[i].bytes().all(|b| b.is_ascii_digit()) {
            i += 1;
            continue;
        }
        if is(i, &["india", "भारत"]) && w.len() == 1 {
            i += 1;
            continue;
        }
        keep.push(w[i]);
        i += 1;
    }
    keep.join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(t: &str) -> Parsed {
        parse(&plain(t), &["en", "hi"])
    }

    /// A short text for what was understood.
    fn say(t: &str) -> String {
        let p = p(t);
        let mut o = vec![];
        if let Some((k, _)) = &p.kind {
            o.push(kinds().about(*k).id.clone());
        }
        if !p.rest.is_empty() {
            o.push(format!("'{}'", p.rest));
        }
        o.extend(p.flags.iter().map(|f| format!("+{f}")));
        match p.open {
            Some(None) => o.push("open".into()),
            Some(Some(h)) => o.push(format!(
                "open@{}:{:02}{}{}",
                h.minute / 60,
                h.minute % 60,
                h.weekday.map_or(String::new(), |w| format!("d{w}")),
                if h.days > 0 { "+1" } else { "" }
            )),
            None => {}
        }
        if let Some((_, how, n)) = p.within {
            o.push(format!("{n}{how}"));
        }
        if let Some(m) = p.size {
            o.push(format!("{m}m2"));
        }
        for a in &p.anchors {
            o.push(format!("{}:{}", if a.inside { "in" } else { "near" }, a.text));
        }
        if let Some(a) = &p.along {
            o.push(format!("along:{a}"));
        }
        o.join(" ")
    }

    #[test]
    fn sixty_sentences_in_english_hindi_and_mixed() {
        let mut wrong = vec![];
        for (t, want) in [
            // English
            ("cafes within 5 minutes walk of a metro", "cafe 5walk near:metro"),
            ("cafes within 5 min walk of a metro", "cafe 5walk near:metro"),
            ("pharmacy open now on my way home", "pharmacy open along:home"),
            ("parks bigger than 5 football fields", "park 35700m2"),
            ("pharmacy open now", "pharmacy open"),
            ("coffee near khan market", "cafe near:khan market"),
            ("cafe in Jaipur", "cafe in:jaipur"),
            ("toilets near India Gate", "toilets near:india gate"),
            (
                "vegan restaurants in connaught place",
                "restaurant +vegan in:connaught place",
            ),
            ("pure veg restaurant near me", "restaurant +vegetarian"),
            ("find me a good hotel near the airport", "hotel near:airport"),
            ("atm nearby", "atm"),
            ("atm within 500 m", "atm 500metres"),
            ("atms within 2km of red fort", "atm 2000metres near:red fort"),
            ("free parking near lodhi garden", "parking +free near:lodhi garden"),
            ("wheelchair accessible museum", "museum +wheelchair +wheelchair"),
            ("restaurant open at 11 pm", "restaurant open@23:00"),
            ("bakery open on sunday", "bakery open@12:00d6"),
            ("supermarket open tomorrow", "supermarket open@12:00+1"),
            ("bar open late", "bar open@23:00"),
            ("gym open 24 hours", "gym +always open"),
            ("petrol pump on the way to agra", "fuel along:agra"),
            ("toilet along my route", "toilets along:"),
            ("dominos near khan market", "'dominos' near:khan market"),
            ("starbucks open now", "'starbucks' open"),
            ("where can i get chai near me", "tea"),
            ("dog friendly cafe with wifi", "cafe +dogs +wifi"),
            ("halal food in old delhi", "restaurant +halal in:old delhi"),
            ("10 minute drive to a hospital", "hospital 10drive"),
            (
                "restaurants 15 min drive from connaught place",
                "restaurant 15drive near:connaught place",
            ),
            ("rooftop bar in hauz khas", "bar +outdoor in:hauz khas"),
            ("quiet library near jnu", "library +quiet near:jnu"),
            ("ev charging near cyber city", "charging near:cyber city"),
            (
                "hotels next to new delhi railway station",
                "hotel near:new delhi railway station",
            ),
            ("parks larger than 2 hectares near me", "park 20000m2"),
            // Hindi, in its own letters
            ("कनॉट प्लेस के पास कैफे", "cafe near:कनॉट प्लेस"),
            ("जयपुर में होटल", "hotel in:जयपुर"),
            ("अभी खुला मेडिकल", "pharmacy open"),
            ("मेट्रो के पास चाय की दुकान", "tea near:मेट्रो"),
            ("मेरे पास एटीएम", "atm"),
            ("5 मिनट में शौचालय", "toilets 5walk"),
            ("इंडिया गेट के पास पार्किंग", "parking near:इंडिया गेट"),
            ("रास्ते में पेट्रोल पंप", "fuel along:"),
            ("शाकाहारी रेस्टोरेंट", "restaurant +vegetarian"),
            ("मुझे अस्पताल चाहिए", "hospital"),
            ("खान मार्केट में किताब की दुकान", "books in:खान मार्केट"),
            ("घर के रास्ते में दवाई", "pharmacy along:घर"),
            // Hindi in Latin letters, and mixed
            ("khan market ke paas chai", "tea near:khan market"),
            ("metro ke paas chai", "tea near:metro"),
            ("mere paas atm", "atm"),
            ("jaipur mein hotel", "hotel in:jaipur"),
            ("delhi me hotel", "hotel in:delhi"),
            ("abhi khula dawai ki dukan", "pharmacy open"),
            ("dawai ki dukan abhi khuli", "pharmacy open"),
            ("raste mein petrol pump", "fuel along:"),
            ("ghar ke raste mein dawai", "pharmacy along:ghar"),
            ("5 minute mein toilet", "toilets 5walk"),
            (
                "sabse accha dhaba connaught place ke paas",
                "restaurant near:connaught place",
            ),
            ("koi mandir india gate ke aas paas", "temple near:india gate"),
            (
                "pure veg khana near karol bagh",
                "restaurant +vegetarian near:karol bagh",
            ),
            ("2 km ke andar petrol pump", "fuel 2000metres"),
            ("raat ko 11 baje khula restaurant", "restaurant 'raat' open@11:00"),
        ] {
            if say(t) != want {
                wrong.push(format!("{t}: {} and not {want}", say(t)));
            }
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    #[test]
    fn names_stay_names() {
        for (t, rest) in [
            ("connaught place", "connaught"),
            ("rajiv chowk gate no 7", "rajiv chowk no 7"),
        ] {
            assert_eq!(p(t).rest, rest);
            assert!(p(t).anchors.is_empty() && p(t).open.is_none() && p(t).within.is_none());
        }
    }

    #[test]
    fn what_the_app_does_itself() {
        for (t, a) in [
            ("home", "home"),
            ("take me home", "home"),
            ("घर", "home"),
            ("ghar chalo", "home"),
            ("where did i park", "parked"),
            ("Where did I park?", "parked"),
            ("meri gaadi kahan hai", "parked"),
            ("work", "work"),
            ("home depot", ""),
            ("car wash", ""),
        ] {
            assert_eq!(action(&plain(t)), a, "{t}");
        }
    }

    #[test]
    fn the_shop_and_the_floor_fall_out() {
        assert_eq!(bare("shop no 12"), "");
        assert_eq!(bare("2nd floor"), "");
        assert_eq!(bare("flat 4b sunrise apartments"), "sunrise apartments");
        assert_eq!(bare("new delhi 110001"), "new delhi");
        assert_eq!(bare("shop for kids"), "shop for kids");
        assert_eq!(bare("12 janpath"), "12 janpath");
    }

    #[test]
    fn an_hour_is_the_next_one() {
        // Thursday, 24 December 2026, 15:00 in Delhi.
        let (now, delhi) = (20_811 * 86_400 + 9 * 3600 + 1800, (77.2, 28.6));
        let h = |minute, weekday, days| Hour { minute, weekday, days }.unix(now, delhi) - now;
        assert_eq!(h(23 * 60, None, 0), 8 * 3600);
        assert_eq!(h(9 * 60, None, 0), 18 * 3600);
        assert_eq!(h(12 * 60, Some(6), 0), 3 * 86_400 - 3 * 3600);
        assert_eq!(h(12 * 60, None, 1), 21 * 3600);
    }

    #[test]
    fn any_words_are_no_crash() {
        let mut r = crate::testing::Dice(3);
        let l: Vec<&str> = "near in of the metro 5 min km open at 9 pm on my way home ke paas mein me में के पास khan bigger than football fields cafe within to from free raste a . , ".split(' ').collect();
        for _ in 0..30_000 {
            let t: Vec<&str> = (0..r.below(9)).map(|_| l[r.below(l.len() as u64) as usize]).collect();
            p(&t.join(" "));
            bare(&plain(&t.join(" ")));
        }
    }
}
