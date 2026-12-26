//! Finding: first what is near, then by the dictionary what is anywhere, then in order. The rules are in `docs/spec.md`.
use crate::area::shape::Shape;
use crate::hours::{Hours, Open};
use crate::search::index::{File, Hot, Posting};
use crate::search::kinds::{kinds, languages_at, Kind};
use crate::search::place::{flag, Place, PlaceId};
use crate::search::rank::{hour_fits, nearness, Query, Why, FAMOUS, FAR, LEAST, NOISE};
use crate::search::words::plain;
use crate::{metres, nearest_on, Bounds, Error, Point, Result, Stop};
use std::collections::{HashMap, HashSet};
use std::ops::Range;
use std::path::PathBuf;
use std::time::{Duration, Instant};

/// A place that is the person's own: saved, visited or searched before.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Yours {
    pub id: PlaceId,
    /// The person's own word for it, such as "mum". Empty when it has none.
    pub name: String,
    pub at: Point,
    /// 0 to 1. Newer and more often is more.
    pub weight: f32,
}

/// What the results must be. Everything is allowed when it is empty.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Filter {
    /// Bits of `assets/kinds.json`, see [`crate::search::kinds::Kinds::flag`]. All of them must be there.
    pub flags: u32,
    /// Only what is known to be open at `Ask::when`.
    pub open: bool,
    pub kinds: Vec<Kind>,
    /// Only inside this.
    pub shape: Option<Shape>,
}

#[derive(Clone, Debug)]
pub struct Ask {
    pub words: String,
    pub me: Option<Point>,
    /// What the map shows.
    pub view: Bounds,
    /// When the person would be there, Unix seconds.
    pub when: i64,
    /// Of the app: `en`.
    pub language: String,
    pub yours: Vec<Yours>,
    pub only: Filter,
    /// How long it may take before it answers with the best so far.
    pub limit: Duration,
    /// How many rows.
    pub most: usize,
    /// The chips that were taken away, by their `id`.
    pub without: Vec<String>,
    /// Pages, tools and settings of the app: what the app calls it, and the words for it with commas between.
    pub pages: Vec<(String, String)>,
}

impl Default for Ask {
    fn default() -> Self {
        Self {
            words: String::new(),
            me: None,
            view: Bounds {
                west: -180.0,
                south: -85.0,
                east: 180.0,
                north: 85.0,
            },
            when: 0,
            language: "en".into(),
            yours: vec![],
            only: Filter::default(),
            limit: Duration::from_millis(400),
            most: 20,
            without: vec![],
            pages: vec![],
        }
    }
}

impl Ask {
    /// Where to rank from: the person while they are on the screen, else the middle of the map.
    pub fn from(&self) -> Point {
        match self.me {
            Some(me) if self.view.has(me) => me,
            _ => self.view.middle(),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Hit {
    pub place: Place,
    /// From where the search ranks.
    pub metres: f64,
    /// The other branches of a chain, near first.
    pub more: Vec<PlaceId>,
    pub why: Why,
    /// "Cafes near a metro": the metro that it is near.
    pub beside: Option<Beside>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Beside {
    pub name: String,
    pub at: Point,
    pub metres: f64,
}

#[derive(Clone, Debug, Default)]
pub struct Answer {
    /// Somewhere far away that is meant all the same: "paris". It stands above everything.
    pub lead: Option<Hit>,
    /// Kinds that the words may mean. Each is one row that opens to all of them.
    pub kinds: Vec<Kind>,
    pub near: Vec<Hit>,
    /// The closed row "Somewhere else".
    pub far: Vec<Hit>,
    /// What was understood of a sentence.
    pub understood: Vec<crate::search::ask::Chip>,
    /// A spelling that would find something, when nothing was found.
    pub meant: Option<String>,
    /// Where it ranked from. Another place than the person's when the words named one.
    pub from: Point,
    /// It ended at the time limit, so there may be more.
    pub cut: bool,
    /// What the words ask the app itself to do: `home`, `work`, `parked`, or nothing.
    pub action: &'static str,
    /// With an `along` chip: where the way leads. The app works out the way and asks again with a band around it.
    pub target: Option<Point>,
    /// A link that needs opening once to see where it leads.
    pub link: Option<String>,
    /// Pages of the app that the words mean, by the names in [`Ask::pages`].
    pub pages: Vec<String>,
    /// The words name a town, and what they want there is not in these files. With the places around this point it may be.
    pub look: Option<Point>,
}

/// Where a point is, in words. What is not known is empty.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Address {
    pub house: String,
    pub street: String,
    /// The quarter.
    pub area: String,
    pub city: String,
    /// Two letters.
    pub country: String,
    /// Metres to the street, and 0 without one.
    pub metres: f64,
}

impl Address {
    /// The house and the street as people there write them: "12 Janpath", "Hauptstraße 5".
    pub fn door(&self) -> String {
        const NUMBER_AFTER: [&str; 33] = [
            "DE", "AT", "CH", "NL", "BE", "IT", "ES", "PT", "PL", "CZ", "SK", "HU", "SI", "HR", "RS", "BA", "ME", "MK",
            "BG", "RO", "GR", "TR", "RU", "UA", "BY", "SE", "NO", "DK", "FI", "IS", "BR", "AR", "ID",
        ];
        match (self.house.is_empty(), self.street.is_empty()) {
            (true, _) => self.street.clone(),
            (_, true) => self.house.clone(),
            _ if NUMBER_AFTER.contains(&self.country.as_str()) => format!("{} {}", self.street, self.house),
            _ => format!("{} {}", self.house, self.street),
        }
    }

    /// In one line: "12 Janpath, Connaught Place, New Delhi", "Hauptstraße 5, Berlin".
    pub fn line(&self) -> String {
        let street = self.door();
        let mut l: Vec<&str> = vec![];
        for p in [street.as_str(), &self.area, &self.city] {
            if !p.is_empty() && !l.contains(&p) {
                l.push(p);
            }
        }
        l.join(", ")
    }
}

/// All indexes together: the regions, and the small world of the app.
pub struct Index {
    files: Vec<File>,
}

/// A place on its way through the ranking.
struct Cand {
    file: usize,
    i: u32,
    hot: Hot,
    metres: f64,
    /// Exactly the name that was typed.
    exact: bool,
    /// Its words only look or sound like those that were typed.
    loose: bool,
    why: Why,
    score: f32,
}

/// Metres or a share of the reach, then the file and the place in it.
type Spot = (f64, usize, u32);
/// A row: the one that is shown, and the others of its chain.
type Row = (Cand, Vec<Spot>);

fn f_known(f: &File, i: u32) -> f32 {
    f.hot(i).known
}

/// So many places around are compared letter by letter.
const AROUND: usize = 40_000;
/// So many words may begin with what is typed.
const BEGIN: usize = 1_000;
/// So many of the wide search are compared.
const WIDE: usize = 4_000;
/// From here on the words are in the name and do not only look alike.
const NAMED: f32 = 0.7;
/// For several words that are exactly the name.
const WHOLE: f32 = 0.08;
/// What a place loses whose words only look or sound like what was typed.
const LOOSE: f32 = 0.16;
/// Known enough that its name means it for those who live here.
const KNOWN_HERE: f32 = 0.35;
/// A well-known town this near is meant by its name, and so is what is among the most known on earth.
const SAME_LAND: f64 = 1_500_000.0;
/// What a place that few people know loses with the distance.
const AWAY: f32 = 0.12;
/// So many places with the very words are enough.
const PLENTY: usize = 8;
/// What a place loses that only one list knows.
const UNSURE: f32 = 0.03;

/// Kinds that people also mean with a kind.
pub(crate) fn family(k: Kind) -> Vec<Kind> {
    let also: &[&str] = match kinds().about(k).id.as_str() {
        "tea" => &["cafe"],
        "cafe" => &["tea"],
        "restaurant" => &["fast_food"],
        "park" => &["garden"],
        "market" => &["mall"],
        "hospital" => &["clinic"],
        "doctor" => &["clinic"],
        "sight" => &["monument", "fort", "ruins", "viewpoint", "museum"],
        "monument" => &["fort", "ruins"],
        "supermarket" => &["convenience"],
        "hotel" => &["guest_house", "hostel"],
        "train" => &["metro"],
        "worship" => &["temple", "mosque", "church", "gurdwara", "synagogue"],
        "city" => &["town"],
        _ => &[],
    };
    std::iter::once(k)
        .chain(also.iter().filter_map(|a| kinds().named(a)))
        .collect()
}

/// The place as one string, so that the same one from two files is seen.
fn same_place(a: &Hot, a_key: &str, b: &Hot, b_key: &str) -> bool {
    let first = |k: &str| k.split('\n').next().unwrap_or("").to_owned();
    let area = kinds().about(a.kind).group == "area" && kinds().about(b.kind).group == "area";
    metres(a.at, b.at) < if area { 30_000.0 } else { 1_500.0 } && first(a_key) == first(b_key) && !a_key.is_empty()
}

/// Whether a name without its spaces begins like this, from its beginning or from one of its words on.
fn same_squeezed(line: &str, text: &str) -> bool {
    if line.len() < text.len() {
        return false;
    }
    let starts = std::iter::once(0).chain(line.match_indices(' ').map(|m| m.0 + 1));
    starts.into_iter().any(|at| {
        let mut l = line[at..].bytes().filter(|b| *b != b' ');
        text.bytes().all(|b| l.next() == Some(b))
    })
}

impl Index {
    /// Opens the indexes, the most wanted first: of a place that two of them have, the first one is shown. One that is
    /// broken is left out, so that it does not take search away from the others.
    pub fn open(files: &[PathBuf]) -> Result<Self> {
        let mut list = vec![];
        let mut first = None;
        for f in files {
            match File::open(f) {
                Ok(f) => list.push(f),
                Err(e) => {
                    log::warn!("a search index was left out: {}", e.code());
                    first.get_or_insert(e);
                }
            }
        }
        match first {
            Some(e) if list.is_empty() => Err(e),
            _ => Ok(Self { files: list }),
        }
    }

    pub fn files(&self) -> &[File] {
        &self.files
    }

    /// How many places there are in all of them.
    pub fn len(&self) -> usize {
        self.files.iter().map(|f| f.len() as usize).sum()
    }

    pub fn is_empty(&self) -> bool {
        self.files.iter().all(File::is_empty)
    }

    /// Finds what the words mean. A sentence is understood first, and what was understood is in `understood`.
    pub fn find(&self, ask: &Ask, stop: &Stop) -> Answer {
        crate::search::ask::find(self, ask, stop)
    }

    /// Finds names and kinds, without reading the words as a sentence.
    pub(crate) fn names(&self, words: &str, ask: &Ask, from: Point, stop: &Stop) -> Answer {
        let end = Instant::now().checked_add(ask.limit);
        let late = || stop.stopped() || end.is_some_and(|e| Instant::now() >= e);
        let mut q = Query::new(words);
        let mut answer = Answer {
            from,
            ..Answer::default()
        };
        if q.is_empty() {
            return answer;
        }
        let near_by = languages_at(from);
        let mut languages: Vec<&str> = vec![ask.language.split(['-', '_']).next().unwrap_or("en"), "en"];
        languages.extend(near_by);
        let is_kind = kinds().by_word(&q.text, &languages);
        if is_kind.is_none() {
            q.split_kind(&languages, &family);
        }
        if q.text.chars().count() > 1 || !q.text.is_ascii() {
            answer.kinds = kinds().starting(&q.text, &languages);
            // Offices and gates are no row that anybody wants while typing.
            answer
                .kinds
                .retain(|k| kinds().about(*k).group != "noise" || Some(*k) == is_kind);
            answer.kinds.truncate(3);
            if let Some(k) = is_kind.filter(|k| !answer.kinds.contains(k)) {
                answer.kinds.insert(0, k);
            }
        }
        let mut wanted: Vec<Kind> = is_kind.map(family).unwrap_or_default();
        wanted.truncate(8);

        let mut found: Vec<Cand> = vec![];
        for (n, file) in self.files.iter().enumerate() {
            // Words of two letters begin thousands of others: look at everything around instead. Longer ones are found
            // quicker in the dictionary, also with wrong letters.
            let many = q
                .words()
                .last()
                .is_some_and(|w| q.is_open() && file.beginning(w.0, BEGIN).len() == BEGIN);
            if many || !wanted.is_empty() {
                self.around(n, file, &q, ask, from, &wanted, many, &late, &mut found);
            }
            if late() {
                break;
            }
            self.wide(n, file, &q, ask, from, &wanted, &late, &mut found);
        }
        answer.cut = late();
        if stop.stopped() {
            return answer;
        }
        self.order(&mut answer, found, &q, ask, from, is_kind.is_some(), stop);
        self.own(&mut answer, &q, ask, from);
        if answer.near.is_empty() && answer.far.is_empty() && answer.lead.is_none() {
            // Offered only when it leads to something: all of its words are known, so this looks no further by itself.
            answer.meant = self.spelling(&q).filter(|m| {
                let a = self.names(m, ask, from, stop);
                a.lead.iter().chain(&a.near).chain(&a.far).any(|h| h.why.words >= 0.75)
            });
        }
        answer
    }

    fn allowed(&self, only: &Filter, hot: &Hot) -> bool {
        hot.flags & only.flags == only.flags
            && (only.kinds.is_empty() || only.kinds.contains(&hot.kind))
            && only.shape.as_ref().is_none_or(|s| s.has(hot.at))
    }

    fn cand(&self, file: usize, i: u32, q: &Query, ask: &Ask, from: Point, wanted: &[Kind]) -> Option<Cand> {
        let f = &self.files[file];
        let hot = f.hot(i);
        if !self.allowed(&ask.only, &hot) {
            return None;
        }
        let key = f.key(i);
        let mut words = q.fit(key);
        let mut exact = words >= 1.0 || words > 0.98 && q.is_name(key);
        if let Some((w, is)) = q.fit_kinded(key, hot.kind).filter(|w| w.0 > words) {
            words = w;
            exact = exact || is;
        }
        let d = metres(from, hot.at);
        // "park" asks for parks, and only here. Hotels with that name come after them.
        let asked = wanted.iter().position(|k| *k == hot.kind).filter(|_| d <= FAR);
        // What stands in one list alone is seen on the map from close by, so it is found by its name, too, with any of its
        // words. Who asks for all cafes sees them after the others.
        let unsure = hot.flags & flag::WEAK > 0;
        let weak = unsure && asked.is_some() && words < NAMED;
        if weak && hot.known <= 0.025 {
            return None;
        }
        match asked {
            _ if weak => words = words.max(0.82),
            Some(0) => words = words.max(0.95),
            Some(_) => words = words.max(0.86),
            None => {}
        }
        if words < LEAST {
            return None;
        }
        let why = Why {
            words,
            near: nearness(d, hot.kind, if asked.is_some() { 0.0 } else { hot.known }),
            known: hot.known,
            you: 0.0,
            now: 0.0,
        };
        let mut score = why.score();
        // After some kilometres `nearness` is nothing for a shop, and 3 km would be as good as 20.
        // The first two are left to `nearness`: a street is as long as that.
        let away = (d - 2_000.0).max(0.0);
        score -= AWAY * (1.0 - (-away / 8_000.0).exp() as f32) * (1.0 - hot.known);
        if unsure && words < 0.9 {
            score -= UNSURE;
        }
        // Several words that are the whole name leave no doubt: "Sarojini Nagar Market" is not the quarter without the market.
        if exact && q.words().count() > 1 {
            score += WHOLE;
        }
        // However known something is, it comes after what really has these words.
        let loose = asked.is_none() && !q.is_in(key) && !q.name_part().is_some_and(|n| n.is_in(key));
        if loose {
            // Who writes "lodi" or "conaught place" means what everybody knows, also with a shop of that spelling.
            let known = if words >= NAMED { hot.known } else { 0.0 };
            score -= LOOSE * (1.0 - ((known - 0.4) / 0.2).clamp(0.0, 1.0));
        }
        if asked.is_none() && kinds().about(hot.kind).group == "noise" {
            score -= NOISE;
        }
        Some(Cand {
            file,
            i,
            hot,
            metres: d,
            exact,
            loose,
            why,
            score,
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn around(
        &self,
        n: usize,
        file: &File,
        q: &Query,
        ask: &Ask,
        from: Point,
        wanted: &[Kind],
        names: bool,
        late: &dyn Fn() -> bool,
        found: &mut Vec<Cand>,
    ) {
        let mut seen = 0usize;
        let mut good = 0;
        file.rings(from, 60_000.0, &mut |_, ranges| {
            for i in ranges.iter().cloned().flatten() {
                seen += 1;
                if seen.is_multiple_of(256) && late() || seen > AROUND {
                    return false;
                }
                if names || wanted.contains(&file.hot(i).kind) {
                    if let Some(c) = self.cand(n, i, q, ask, from, wanted) {
                        good += 1;
                        found.push(c);
                    }
                }
            }
            // Rings further out hold nothing better once there are plenty of them.
            good < 1_500
        });
    }

    /// "rajmahalhotel": names that are the same without their spaces. They begin with a word that the text begins with, so
    /// only the places with such a word are looked at.
    #[allow(clippy::too_many_arguments)]
    fn squeezed(
        &self,
        n: usize,
        file: &File,
        q: &Query,
        ask: &Ask,
        from: Point,
        wanted: &[Kind],
        late: &dyn Fn() -> bool,
        found: &mut Vec<Cand>,
    ) {
        let text = q.text.as_str();
        if text.contains(' ') || !(6..=90).contains(&text.chars().count()) {
            return;
        }
        let mut seen = HashSet::new();
        for (end, _) in text.char_indices().skip(1).take(24) {
            let Some(p) = file.word(&text[..end]) else { continue };
            let mut steps = 0u32;
            file.each(p, None, &mut |i| {
                steps += 1;
                if file.key(i).split('\n').any(|l| same_squeezed(l, text)) && seen.insert(i) {
                    found.extend(self.cand(n, i, q, ask, from, wanted));
                }
                steps < 400_000 && seen.len() < 500 && !(steps.is_multiple_of(256) && late())
            });
        }
    }

    /// Finds the words in the dictionary, and with them places that are not around.
    #[allow(clippy::too_many_arguments)]
    fn wide(
        &self,
        n: usize,
        file: &File,
        q: &Query,
        ask: &Ask,
        from: Point,
        wanted: &[Kind],
        late: &dyn Fn() -> bool,
        found: &mut Vec<Cand>,
    ) {
        self.squeezed(n, file, q, ask, from, wanted, late, found);
        let have: HashSet<u32> = found.iter().filter(|c| c.file == n).map(|c| c.i).collect();
        let whole = q;
        let has = |w: &str, open: bool| file.word(w).is_some() || open && !file.beginning(w, 1).is_empty();
        let parted = q.parted(&has);
        for q in std::iter::once(q)
            .chain(q.latin())
            .chain(q.name_part())
            .chain(parted.as_ref())
        {
            if late() {
                return;
            }
            let last = q.words().count().saturating_sub(1);
            // The lists of each word: exactly it, words that begin with it, that sound like it, that are nearly it.
            let mut lists: Vec<(Vec<Posting>, usize)> = q
                .words()
                .enumerate()
                .map(|(k, (w, sound, wrong))| {
                    let open = k == last && q.is_open();
                    let mut l: Vec<Posting> = file.word(w).into_iter().collect();
                    let letters = w.chars().count();
                    if open {
                        l.extend(
                            file.beginning(w, if letters > 1 { BEGIN } else { 200 })
                                .into_iter()
                                .map(|b| b.1),
                        );
                    }
                    if sound.len() > 1 && !w.bytes().any(|b| b.is_ascii_digit()) {
                        l.extend(file.sounding(sound, 60).into_iter().map(|b| b.1));
                    }
                    if wrong > 0 && w.is_ascii() {
                        l.extend({
                            let mut near = file.nearly(w, wrong, open && letters > 3, 3_000);
                            near.sort_by_key(|n| n.1);
                            near.into_iter().take(400).map(|b| b.2)
                        });
                    }
                    let mut seen = HashSet::new();
                    l.retain(|p| seen.insert(*p));
                    let many = l.iter().map(|p| file.many(*p)).sum();
                    (l, many)
                })
                .collect();
            // "mcdonalds" typed as two words, or the other way round.
            if last == 1 {
                let joined: String = q.words().map(|w| w.0).collect();
                if let Some(p) = file.word(&joined) {
                    lists.iter_mut().for_each(|l| {
                        l.0.push(p);
                        l.1 += file.many(p);
                    });
                }
            }
            lists.sort_by_key(|l| l.1);
            if lists.len() > 3 {
                // One word of many may be wrong altogether: leave out the one that nobody has.
                lists.retain(|l| l.1 > 0);
            }
            let Some((rarest, many)) = lists.first() else { continue };
            // The best so far by nearness and fame, before their names are compared.
            let mut best: Vec<(f32, u32)> = vec![];
            let mut steps = 0u32;
            let put = |i: u32, best: &mut Vec<(f32, u32)>| {
                let h = file.hot(i);
                let s = nearness(metres(from, h.at), h.kind, h.known) * 0.22 + h.known * 0.3;
                best.push((s, i));
                if best.len() >= WIDE * 4 {
                    best.select_nth_unstable_by(WIDE, |a, b| b.0.total_cmp(&a.0));
                    best.truncate(WIDE);
                }
            };
            let others: Option<Vec<u32>> = lists.get(1).filter(|_| *many > WIDE).map(|(l, m)| {
                let mut o = Vec::with_capacity((*m).min(1_000_000));
                for p in l {
                    file.each(*p, None, &mut |i| {
                        o.push(i);
                        o.len() < 1_500_000
                    });
                }
                o.sort_unstable();
                o
            });
            // A word that very many places have: the best known ones, and those within some hours.
            let near: Option<Vec<Range<u32>>> = (*many > 100_000 && others.is_none()).then(|| {
                file.inside(&Shape::Circle {
                    at: from,
                    metres: 60_000.0,
                })
            });
            for p in rarest {
                if near.is_some() {
                    file.best(*p).into_iter().for_each(|i| put(i, &mut best));
                }
                file.each(*p, near.as_deref(), &mut |i| {
                    steps += 1;
                    if others.as_ref().is_none_or(|o| o.binary_search(&i).is_ok()) {
                        put(i, &mut best);
                    }
                    !(steps.is_multiple_of(256) && late())
                });
            }
            best.sort_unstable_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
            best.dedup_by_key(|b| b.1);
            best.truncate(WIDE);
            for (k, (_, i)) in best.into_iter().enumerate() {
                if k % 256 == 255 && late() {
                    return;
                }
                if !have.contains(&i) {
                    let part = whole.name_part().is_some_and(|p| std::ptr::eq(p, q));
                    let q = if part { whole } else { q };
                    found.extend(self.cand(n, i, q, ask, from, wanted));
                }
            }
        }
    }

    /// Puts what was found in order: chains together, far things away from near ones, a famous name first.
    #[allow(clippy::too_many_arguments)]
    fn order(
        &self,
        answer: &mut Answer,
        mut found: Vec<Cand>,
        q: &Query,
        ask: &Ask,
        from: Point,
        is_kind: bool,
        stop: &Stop,
    ) {
        for c in found.iter_mut() {
            let key = self.files[c.file].key(c.i);
            for y in &ask.yours {
                let own = !y.name.is_empty() && q.fit(&plain(&y.name)) >= 0.9;
                let same = y.id != 0 && metres(y.at, c.hot.at) < 80.0 && self.id(c) == y.id;
                if same {
                    c.score += 0.09 * y.weight.clamp(0.0, 1.0);
                    c.why.you = c.why.you.max(y.weight.clamp(0.0, 1.0));
                    if own {
                        c.exact = true;
                    }
                }
            }
            c.exact = c.exact && !key.is_empty();
        }
        found.sort_unstable_by(|a, b| b.score.total_cmp(&a.score).then(a.metres.total_cmp(&b.metres)));
        // The same place twice, from the two ways of searching or from two files. The first file wins.
        let mut unique: Vec<Cand> = vec![];
        let mut seen = HashSet::new();
        let mut names: HashMap<&str, Vec<usize>> = HashMap::new();
        for c in found {
            if !seen.insert((c.file, c.i)) {
                continue;
            }
            let key = self.files[c.file].key(c.i);
            let first = key.split('\n').next().unwrap_or("");
            if self.files.len() > 1 && !first.is_empty() {
                let l = names.entry(first).or_default();
                let twin = l.iter().copied().find(|&k| {
                    let o: &Cand = &unique[k];
                    o.file != c.file && same_place(&o.hot, self.files[o.file].key(o.i), &c.hot, key)
                });
                if let Some(k) = twin {
                    let o = &mut unique[k];
                    // How known it is comes from the one that knows more.
                    let known = o.hot.known.max(c.hot.known);
                    o.score += 0.18 * (known - o.why.known);
                    o.why.known = known;
                    if c.file < o.file {
                        (o.file, o.i, o.hot) = (c.file, c.i, Hot { known, ..c.hot });
                    }
                    continue;
                }
                l.push(unique.len());
            }
            unique.push(c);
            if unique.len() > 4000 {
                break;
            }
        }
        drop(names);

        let (mut near, mut far): (Vec<Cand>, Vec<Cand>) = unique.into_iter().partition(|c| c.metres <= FAR);
        // The hour, and whether it is open, for those that have a chance.
        near.sort_unstable_by(|a, b| b.score.total_cmp(&a.score));
        let hour = |at: Point| {
            let s = ask.when + crate::zones::offset(at, ask.when) as i64;
            s.rem_euclid(86_400) as f32 / 3600.0
        };
        let here = hour(from);
        let look = if ask.only.open { 400 } else { 60 };
        let mut open: HashMap<(usize, u32), Open> = HashMap::new();
        if ask.when != 0 {
            for c in near.iter_mut().take(look) {
                if stop.stopped() {
                    return;
                }
                let state = self.open_at(c.file, c.i, ask.when);
                open.insert((c.file, c.i), state.unwrap_or(Open::Maybe));
                let is = match state {
                    Some(Open::Yes) => 1.0,
                    Some(Open::No) => 0.0,
                    _ => 0.5,
                };
                c.why.now = 0.5 * is + 0.5 * hour_fits(c.hot.kind, here);
                c.score += 0.05 * c.why.now;
            }
        }
        if ask.only.open {
            near.retain(|c| open.get(&(c.file, c.i)) == Some(&Open::Yes));
        }
        near.sort_by(|a, b| b.score.total_cmp(&a.score));
        // With enough that really have these words, unknown ones that only sound like them are noise.
        if near.iter().filter(|c| !c.loose).count() >= PLENTY {
            near.retain(|c| !c.loose || c.hot.known >= 0.2);
        } else if near.iter().any(|c| !c.loose && c.why.words >= NAMED) {
            near.retain(|c| !c.loose || c.hot.known >= 0.2 || c.why.words >= NAMED);
        }

        // Chains: same name and group. The nearest that is open stands for all.
        let is_open = |c: &Cand| open.get(&(c.file, c.i)) != Some(&Open::No);
        let near = self.chains(near, &is_open, ask.most);
        // With something good here, far away only names that really fit are worth a row.
        if near.iter().any(|(c, _)| c.why.words >= 0.75) {
            far.retain(|c| c.why.words >= 0.8);
        }
        // "Cook Islands" is nothing for "book land": far away a wrong letter is fine in a name that everybody knows.
        let least = if q.words().count() == 1 { 0.85 } else { 0.78 };
        far.retain(|c| !c.loose || c.exact || c.why.words >= 0.93 || c.hot.known >= 0.6 && c.why.words >= least);
        // The word for a kind means the ones here, not a village in Kansas.
        if is_kind {
            far.retain(|c| c.exact && c.hot.known >= 0.5);
        }
        let exact_here = near.iter().any(|(c, _)| c.exact);
        // A stall called "Taj Mahal" does not hide the one that everybody means.
        let known_here = near.iter().any(|(c, _)| c.exact && c.hot.known >= KNOWN_HERE);
        // Exactly the name of a known place comes before a more famous one that only sounds like it: Tokyo and Togo.
        let meant = |c: &Cand| c.exact && c.hot.known >= 0.5;
        let words = |c: &Cand| c.why.words * 0.5 + c.hot.known + meant(c) as u8 as f32;
        far.sort_by(|a, b| words(b).total_cmp(&words(a)).then(a.metres.total_cmp(&b.metres)));
        let mut far = self.chains(far, &|_| true, ask.most.min(12));
        // Far away leads only with exactly its name, among the most known on earth, and when nothing here has that name.
        // A name that is only known does so when what is here merely looks like it. Or when there is nothing here at all.
        let alike_here = near.iter().any(|(c, _)| c.why.words > 0.9);
        let is_area = |c: &Cand| kinds().about(c.hot.kind).group == "area";
        let leads = far.first().is_some_and(|(c, _)| {
            c.exact && c.hot.known >= FAMOUS && !exact_here
                || c.exact
                    && !known_here
                    && c.metres < SAME_LAND
                    && (c.hot.known >= FAMOUS || c.hot.known >= 0.6 && is_area(c))
                || meant(c) && !alike_here
                || near.is_empty() && c.why.words >= 0.9
        });
        let lead = leads.then(|| far.remove(0));
        answer.lead = lead.and_then(|c| self.hit(c));
        answer.near = near.into_iter().filter_map(|c| self.hit(c)).collect();
        answer.far = far.into_iter().filter_map(|c| self.hit(c)).collect();
    }

    /// Places with a word of the person's own, such as "mum", come first.
    fn own(&self, answer: &mut Answer, q: &Query, ask: &Ask, from: Point) {
        let mut l: Vec<(f32, &Yours)> = ask
            .yours
            .iter()
            .filter(|y| !y.name.is_empty())
            .map(|y| (q.fit(&plain(&y.name)), y))
            .filter(|y| y.0 >= 0.75)
            .collect();
        l.sort_by(|a, b| a.0.total_cmp(&b.0));
        for (words, y) in l {
            let mut place = self.place(y.id, y.at).unwrap_or(Place {
                id: y.id,
                ..Place::new(&y.name, "place", y.at)
            });
            if place.name != y.name {
                // Shown with the name that they know, and the real one is still there.
                place
                    .names
                    .push(("alt".into(), std::mem::replace(&mut place.name, y.name.clone())));
            }
            answer.near.retain(|h| y.id == 0 || h.place.id != y.id);
            let metres = metres(from, y.at);
            let why = Why {
                words,
                near: nearness(metres, place.kind, place.known),
                known: place.known,
                you: 1.0,
                now: 0.0,
            };
            answer.near.insert(
                0,
                Hit {
                    metres,
                    why,
                    more: vec![],
                    place,
                    beside: None,
                },
            );
        }
    }

    /// A town, state or country with exactly this name in any language, the most known one. A quarter or a village only when
    /// it is around, because nobody means one elsewhere without saying more. `name` is plain.
    pub(crate) fn town(&self, name: &str, me: Point) -> Option<Place> {
        let word = name.split(' ').max_by_key(|w| w.len())?;
        let mut best: Option<(f32, usize, u32)> = None;
        for (n, f) in self.files.iter().enumerate() {
            let Some(p) = f.word(word) else { continue };
            let mut steps = 0u32;
            f.each(p, None, &mut |i| {
                steps += 1;
                let h = f.hot(i);
                let rank = match kinds().about(h.kind).id.as_str() {
                    "city" | "state" | "country" if h.known >= 0.3 => 0.1 + h.known,
                    "town" if h.known >= 0.3 || metres(me, h.at) < FAR => h.known,
                    "suburb" | "village" if metres(me, h.at) < 40_000.0 => h.known - 0.2,
                    _ => return steps < 400_000,
                };
                if best.is_none_or(|b| rank > b.0) && f.key(i).split('\n').any(|l| l == name) {
                    best = Some((rank, n, i));
                }
                steps < 400_000
            });
        }
        best.and_then(|(_, n, i)| {
            self.files[n].place(i).map(|p| Place {
                known: f_known(&self.files[n], i),
                ..p
            })
        })
    }

    fn id(&self, c: &Cand) -> PlaceId {
        self.files[c.file].id(c.i)
    }

    fn open_at(&self, file: usize, i: u32, when: i64) -> Option<Open> {
        let p = self.files[file].place(i)?;
        if p.hours.is_empty() {
            return None;
        }
        Hours::read(&p.hours, p.at).ok().map(|h| h.is_open(when))
    }

    fn chains(&self, l: Vec<Cand>, is_open: &dyn Fn(&Cand) -> bool, most: usize) -> Vec<Row> {
        let mut out: Vec<Row> = vec![];
        let mut at: HashMap<(String, &str), usize> = HashMap::new();
        for c in l {
            let key = self.files[c.file].key(c.i);
            let name = key.split('\n').next().unwrap_or("");
            let group = kinds().about(c.hot.kind).group.as_str();
            // A station with a point for each line, or a quarter that is in the map twice, is one thing and no chain.
            let same = match group {
                "move" => 600.0,
                "sight" | "park" | "public" | "faith" => 300.0,
                "area" if kinds().about(c.hot.kind).id != "street" => 6_000.0,
                _ => 0.0,
            };
            let twice = |o: &Cand| {
                metres(o.hot.at, c.hot.at) < same
                    && kinds().about(o.hot.kind).group == group
                    && (group != "area" || o.hot.kind == c.hot.kind)
                    && self.files[o.file].key(o.i).split('\n').next() == Some(name)
            };
            if same > 0.0 && !name.is_empty() && out.iter().any(|(o, _)| twice(o)) {
                continue;
            }
            // "Berlin Central Station" is a station and, a few steps away, a sight. The one that says what it is stays.
            let bare = |o: &Cand| kinds().about(o.hot.kind).id == "sight";
            let other = |o: &Cand| {
                bare(o) != bare(&c)
                    && metres(o.hot.at, c.hot.at) < 150.0
                    && self.files[o.file].key(o.i).split('\n').next() == Some(name)
            };
            if !name.is_empty() && group != "area" {
                if let Some((o, _)) = out.iter_mut().find(|(o, _)| other(o)) {
                    if bare(o) {
                        *o = Cand {
                            score: o.score.max(c.score),
                            ..c
                        };
                    }
                    continue;
                }
            }
            // Two towns with one name are two towns, and what has no name is no chain.
            let single = name.is_empty() || matches!(group, "area" | "nature");
            if !single {
                if let Some(&k) = at.get(&(name.to_owned(), group)) {
                    let (first, more) = &mut out[k];
                    let better =
                        is_open(&c) && !is_open(first) || is_open(&c) == is_open(first) && c.metres < first.metres;
                    if better {
                        more.push((first.metres, first.file, first.i));
                        let score = first.score.max(c.score);
                        *first = Cand { score, ..c };
                    } else {
                        more.push((c.metres, c.file, c.i));
                    }
                    continue;
                }
                if out.len() < most {
                    at.insert((name.to_owned(), group), out.len());
                }
            }
            if out.len() < most {
                out.push((c, vec![]));
            }
        }
        out.iter_mut().for_each(|c| c.1.sort_by(|a, b| a.0.total_cmp(&b.0)));
        out
    }

    fn hit(&self, (c, more): Row) -> Option<Hit> {
        let mut place = self.files[c.file].place(c.i)?;
        place.known = c.why.known;
        self.say_where(&mut place, c.metres > FAR);
        Some(Hit {
            place,
            metres: c.metres,
            more: more.into_iter().map(|(_, f, i)| self.files[f].id(i)).collect(),
            why: c.why,
            beside: None,
        })
    }

    /// Fills in the quarter and the city, where the data does not say them.
    fn say_where(&self, p: &mut Place, far: bool) {
        if !p.area.is_empty() || far || kinds().about(p.kind).group == "area" && kinds().about(p.kind).id != "suburb" {
            return;
        }
        let (area, city) = self.areas(p.at);
        let l: Vec<&str> = [&area, &city]
            .into_iter()
            .map(|s| s.as_str())
            .filter(|s| !s.is_empty() && *s != p.name)
            .collect();
        p.area = l.join(", ");
    }

    /// The quarter and the town that a point is in: the nearest, where a large town reaches further than a small one.
    fn areas(&self, at: Point) -> (String, String) {
        let id = |k: Kind| kinds().about(k).id.as_str();
        let (mut quarter, mut town): (Option<Spot>, Option<Spot>) = (None, None);
        for (n, f) in self.files.iter().enumerate() {
            for (d, i) in f.areas_near(at, 45_000.0) {
                let h = f.hot(i);
                let (reach, slot) = match id(h.kind) {
                    "suburb" => (3_000.0, &mut quarter),
                    "city" => (15_000.0 + 25_000.0 * h.known as f64, &mut town),
                    "town" => (6_000.0, &mut town),
                    "village" => (2_500.0, &mut town),
                    _ => continue,
                };
                let far = d / reach;
                if far < 1.0 && slot.is_none_or(|s| far < s.0) {
                    *slot = Some((far, n, i));
                }
            }
        }
        let name = |s: Option<Spot>| {
            s.and_then(|(_, n, i)| self.files[n].place(i))
                .map(|p| p.name)
                .unwrap_or_default()
        };
        (name(quarter), name(town))
    }

    /// Places of some kinds around a point, the nearest first. All kinds when none is named; places without a name count
    /// too, such as a toilet.
    pub fn near(&self, at: Point, only: &[Kind], within: f64, most: usize) -> Vec<Place> {
        let filter = Filter {
            kinds: only.to_vec(),
            ..Filter::default()
        };
        self.around_with(at, &filter, within, most, 0)
            .into_iter()
            .map(|p| p.1)
            .collect()
    }

    /// The same with all filters. `when`: only used with `filter.open`. Gives metres and place.
    pub fn around_with(&self, at: Point, filter: &Filter, within: f64, most: usize, when: i64) -> Vec<(f64, Place)> {
        let mut out: Vec<(f64, Place)> = vec![];
        let mut found: Vec<Spot> = vec![];
        for (n, f) in self.files.iter().enumerate() {
            let mut here: Vec<(f64, u32)> = vec![];
            f.rings(at, within, &mut |r, ranges| {
                for i in ranges.iter().cloned().flatten() {
                    let h = f.hot(i);
                    if h.flags & flag::WEAK > 0 && filter.kinds.is_empty() || !self.allowed(filter, &h) {
                        continue;
                    }
                    let d = metres(at, h.at);
                    if d <= within {
                        here.push((d, i));
                    }
                }
                // Some more than asked, because closed ones and twins fall out.
                here.iter().filter(|x| x.0 <= r).count() < most * if filter.open { 6 } else { 2 }
            });
            here.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
            found.extend(here.into_iter().map(|(d, i)| (d, n, i)));
        }
        found.sort_by(|a, b| a.0.total_cmp(&b.0));
        for (d, n, i) in found {
            if out.len() >= most {
                break;
            }
            if filter.open && self.open_at(n, i, when) != Some(Open::Yes) {
                continue;
            }
            let Some(p) = self.files[n].place(i) else { continue };
            let twin = (self.files.len() > 1).then(|| {
                out.iter_mut().find(|(_, o)| {
                    metres(o.at, p.at) < 60.0 && o.kind == p.kind && (o.id == p.id || plain(&o.name) == plain(&p.name))
                })
            });
            match twin.flatten() {
                // Of a place that is there twice the better known one stays, with what only the other one knows.
                Some((far, o)) if p.known > o.known => {
                    let less = std::mem::replace(o, p);
                    o.learn(less);
                    *far = d;
                }
                Some((_, o)) => o.learn(p),
                None => out.push((d, p)),
            }
        }
        out.sort_by(|a, b| a.0.total_cmp(&b.0));
        out
    }

    /// How many places the filter lets through, inside its shape.
    pub fn count(&self, only: &Filter, stop: &Stop) -> usize {
        let mut n = 0;
        for (k, f) in self.files.iter().enumerate() {
            let ranges = match &only.shape {
                Some(s) => f.inside(s),
                None => std::iter::once(0..f.len()).collect(),
            };
            for (step, i) in ranges.into_iter().flatten().enumerate() {
                if step % 256 == 255 && stop.stopped() {
                    return n;
                }
                let h = f.hot(i);
                // The first file counts where two have the same area.
                if h.flags & flag::WEAK > 0 || !self.allowed(only, &h) {
                    continue;
                }
                let twin = || k > 0 && self.files[..k].iter().any(|o| !o.areas_near(h.at, 5_000.0).is_empty());
                n += !twin() as usize;
            }
        }
        n
    }

    /// The most known places in a box: what the map shows before the hundredth shop.
    pub fn known_in(&self, b: crate::Bounds, least: f32, most: usize) -> Vec<Place> {
        let shape = Shape::square(b.west, b.south, b.east, b.north);
        let mut l: Vec<(f32, usize, u32)> = vec![];
        for (f, file) in self.files.iter().enumerate() {
            for i in file.inside(&shape).into_iter().flatten() {
                let h = file.hot(i);
                let area = matches!(kinds().about(h.kind).group.as_str(), "area" | "noise");
                if h.known >= least && !area {
                    l.push((h.known, f, i));
                }
            }
        }
        l.sort_by(|a, b| b.0.total_cmp(&a.0));
        let mut seen = std::collections::HashSet::new();
        l.into_iter()
            .filter(|(_, f, i)| seen.insert(self.files[*f].id(*i)))
            .take(most)
            .filter_map(|(_, f, i)| self.files[f].place(i))
            .collect()
    }

    /// What the map shows between the signs that it has itself: businesses of the lists, spread over the box, those one can be
    /// surest of first. The closer the map, the less sure they may be. Gives the best first.
    pub fn on_map(&self, b: crate::Bounds, zoom: f64, hide: &[Kind], most: usize) -> Vec<Place> {
        if zoom < 14.6 || b.east <= b.west || b.north <= b.south {
            return vec![];
        }
        const WIDE: usize = 9;
        const HIGH: usize = 14;
        let each = (most * 2).div_ceil(WIDE * HIGH).max(2);
        let shape = Shape::square(b.west, b.south, b.east, b.north);
        let mut cells: Vec<Vec<(f32, usize, u32)>> = vec![vec![]; WIDE * HIGH];
        for (f, file) in self.files.iter().enumerate() {
            for i in file.inside(&shape).into_iter().flatten() {
                // The map has those of OpenStreetMap.
                if file.id(i) >> 63 == 0 {
                    continue;
                }
                let h = file.hot(i);
                let kind = kinds().about(h.kind);
                if h.kind == kinds().other()
                    || matches!(kind.group.as_str(), "area" | "noise")
                    || hide.contains(&h.kind)
                    || !shape.has(h.at)
                {
                    continue;
                }
                let weak = h.flags & flag::WEAK > 0;
                // A phone or a website says that somebody keeps the entry.
                let kept = h.known > 0.025;
                if weak && zoom < if kept { 15.6 } else { 16.8 } {
                    continue;
                }
                let wanted = match kind.group.as_str() {
                    "sight" | "stay" => 0.08,
                    "food" => 0.06,
                    "shop" | "health" => 0.03,
                    _ => 0.0,
                };
                let score = h.known + wanted + if weak { 0.0 } else { 0.1 };
                let x = ((h.at.0 - b.west) / (b.east - b.west) * WIDE as f64) as usize;
                let y = ((h.at.1 - b.south) / (b.north - b.south) * HIGH as f64) as usize;
                let c = &mut cells[y.min(HIGH - 1) * WIDE + x.min(WIDE - 1)];
                let at = c.partition_point(|o| o.0 >= score);
                if at < each {
                    c.insert(at, (score, f, i));
                    c.truncate(each);
                }
            }
        }
        // The best of each part of the box before the second best of one.
        let mut l: Vec<(usize, (f32, usize, u32))> =
            cells.into_iter().flat_map(|c| c.into_iter().enumerate()).collect();
        l.sort_by(|a, b| a.0.cmp(&b.0).then(b.1 .0.total_cmp(&a.1 .0)));
        let mut seen = std::collections::HashSet::new();
        l.into_iter()
            .filter(|(_, (_, f, i))| seen.insert(self.files[*f].id(*i)))
            .filter_map(|(_, (_, f, i))| self.files[f].place(i))
            .filter(|p| p.name.chars().filter(|c| c.is_alphabetic()).count() > 2 && !p.name.contains('_'))
            .take(most)
            .collect()
    }

    /// The most known places that Wikidata has, the best one first: whose stories and pictures are worth saving.
    pub fn famous(&self, most: usize) -> Vec<Place> {
        let mut l: Vec<(f32, usize, u32)> = vec![];
        for (f, file) in self.files.iter().enumerate() {
            l.extend((0..file.len()).map(|i| (file.hot(i).known, f, i)));
        }
        l.sort_by(|a, b| b.0.total_cmp(&a.0));
        // Only a part of the known ones is in Wikidata, so more are looked at.
        let mut seen = std::collections::HashSet::new();
        l.into_iter()
            .take(most.saturating_mul(12))
            .filter_map(|(_, f, i)| self.files[f].place(i))
            .filter(|p| p.wikidata.len() > 1 && seen.insert(p.wikidata.clone()))
            .take(most)
            .collect()
    }

    /// A place by its number alone. Looks at all of them, some milliseconds for a country.
    pub fn by_id(&self, id: PlaceId) -> Option<Place> {
        self.files
            .iter()
            .find_map(|f| (0..f.len()).find(|&i| f.id(i) == id).and_then(|i| f.place(i)))
    }

    /// Places by their numbers, wherever they are: the branches of a chain.
    pub fn by_ids(&self, ids: &[PlaceId]) -> Vec<Place> {
        let mut left: HashSet<PlaceId> = ids.iter().copied().collect();
        let mut out = vec![];
        for f in &self.files {
            for i in 0..f.len() {
                if left.is_empty() {
                    return out;
                }
                if left.contains(&f.id(i)) {
                    if let Some(mut p) = f.place(i) {
                        self.say_where(&mut p, false);
                        left.remove(&p.id);
                        out.push(p);
                    }
                }
            }
        }
        out
    }

    /// One place by its number, near where it was. For saved places after an update.
    pub fn place(&self, id: PlaceId, at: Point) -> Option<Place> {
        self.files.iter().find_map(|f| {
            let ranges = f.inside(&Shape::Circle { at, metres: 300.0 });
            ranges
                .into_iter()
                .flatten()
                .find(|&i| f.id(i) == id)
                .and_then(|i| f.place(i))
                .map(|mut p| {
                    self.say_where(&mut p, false);
                    p
                })
        })
    }

    /// The lines of a street by its number, near where it was.
    pub fn street_lines(&self, id: PlaceId, at: Point) -> Vec<Vec<Point>> {
        let mut out = vec![];
        for f in &self.files {
            for i in f.streets_near(at) {
                if f.id(i) == id {
                    out.extend(f.street(i).map(|s| s.1.lines).unwrap_or_default());
                }
            }
        }
        out
    }

    /// Where a point is, in words.
    pub fn at(&self, at: Point) -> Address {
        let mut a = Address {
            country: crate::zones::country(at).into(),
            ..Address::default()
        };
        let mut best = 200.0;
        let mut house = 40.0;
        for f in &self.files {
            for i in f.streets_near(at) {
                let Some((p, s)) = f.street(i) else { continue };
                let d = s
                    .lines
                    .iter()
                    .filter_map(|l| nearest_on(l, at))
                    .map(|n| n.0)
                    .fold(f64::MAX, f64::min);
                if d < best {
                    best = d;
                    if house >= 40.0 {
                        a.street = p.name.clone();
                    }
                    a.metres = d;
                }
                for (n, q) in &s.houses {
                    let d = metres(*q, at);
                    if d < house {
                        house = d;
                        a.house = n.clone();
                        a.street = p.name.clone();
                    }
                }
            }
        }
        (a.area, a.city) = self.areas(at);
        a
    }

    /// The street "Janpath" and the house 12 in it, near a point: the place of the house, or of the street without it.
    pub fn house(&self, street: &str, house: &str, near: Point) -> Option<Place> {
        let q = Query::new(&format!("{street} "));
        let kind = kinds().named("street")?;
        let want = plain(house).replace(' ', "");
        let ask = Ask {
            only: Filter {
                kinds: vec![kind],
                ..Filter::default()
            },
            ..Ask::default()
        };
        let mut found = vec![];
        for (n, file) in self.files.iter().enumerate() {
            self.wide(n, file, &q, &ask, near, &[], &|| false, &mut found);
            self.around(n, file, &q, &ask, near, &[], true, &|| false, &mut found);
        }
        found.retain(|c| c.why.words > 0.75 && c.metres < FAR);
        found.sort_by(|a, b| b.score.total_cmp(&a.score));
        // A street is cut into parts at the edges of the region's pieces, so ask several.
        for c in found.iter().take(12) {
            let Some((p, s)) = self.files[c.file].street(c.i) else {
                continue;
            };
            let hit = s.houses.iter().find(|h| plain(&h.0).replace(' ', "") == want);
            if let Some((n, at)) = hit {
                let mut p = Place {
                    id: crate::search::place::other_id(&format!("house {} {n}", p.id)),
                    name: format!("{n} {}", p.name),
                    names: vec![],
                    kind: kinds().named("house")?,
                    at: *at,
                    house: n.clone(),
                    street: p.name.clone(),
                    ..p
                };
                let country = crate::zones::country(*at).into();
                p.name = Address {
                    house: n.clone(),
                    street: p.street.clone(),
                    country,
                    ..Address::default()
                }
                .line();
                self.say_where(&mut p, false);
                return Some(p);
            }
        }
        None
    }

    /// A spelling that is in the dictionary, for words that found nothing.
    fn spelling(&self, q: &Query) -> Option<String> {
        let mut out = vec![];
        let mut changed = false;
        for (w, _, wrong) in q.words() {
            let best = self
                .files
                .iter()
                .flat_map(|f| {
                    let l = if f.word(w).is_some() {
                        vec![(w.to_owned(), 0, 1)]
                    } else {
                        vec![]
                    };
                    let near = f
                        .nearly(w, wrong + 1, false, 200)
                        .into_iter()
                        .map(|(n, d, p)| (n, d, f.many(p)));
                    l.into_iter().chain(near).collect::<Vec<_>>()
                })
                .min_by_key(|(_, d, many)| (*d, usize::MAX - many))?;
            changed |= best.0 != w;
            out.push(best.0);
        }
        changed.then(|| out.join(" "))
    }

    /// Checks that a file can be used, for one that came from somebody else.
    pub fn check(file: &std::path::Path) -> Result<()> {
        let f = File::open(file)?;
        for i in 0..f.len() {
            if f.place(i).is_none() {
                return Err(Error::Broken("a place in the search index is damaged".into()));
            }
        }
        Ok(())
    }
}
