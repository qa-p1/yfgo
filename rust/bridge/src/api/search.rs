//! Search over the saved regions and the small world of the app.
use crate::api::area::read_shape;
use crate::api::sky::YfPieceAt;
use crate::api::stop::{YfError, YfStop};
use flutter_rust_bridge::frb;
use std::path::PathBuf;
use std::time::Duration;
use yfgo_core::search::{self, kinds};
use yfgo_core::Bounds;

/// The box of the map that is seen. `west` is more than `east` over the line of 180 degrees.
#[derive(Clone, Copy, Debug)]
pub struct YfBounds {
    pub west: f64,
    pub south: f64,
    pub east: f64,
    pub north: f64,
}

impl From<YfBounds> for Bounds {
    fn from(b: YfBounds) -> Self {
        Bounds {
            west: b.west,
            south: b.south,
            east: b.east,
            north: b.north,
        }
    }
}

impl From<Bounds> for YfBounds {
    fn from(b: Bounds) -> Self {
        Self {
            west: b.west,
            south: b.south,
            east: b.east,
            north: b.north,
        }
    }
}

#[derive(Clone, Debug)]
pub struct YfPlace {
    /// Stays the same over updates. Keep it with a saved place, together with `lon` and `lat`.
    pub id: i64,
    /// Empty for a toilet or a bench: show the title of its kind then.
    pub name: String,
    /// Language and name.
    pub names: Vec<(String, String)>,
    /// Such as `cafe`, see `yf_kinds`.
    pub kind: String,
    /// Phosphor icon, as in `yf_kit`.
    pub icon: String,
    /// `food`, `shop`, `sight`, `area` and so on.
    pub group: String,
    pub lon: f64,
    pub lat: f64,
    /// 0 to 1.
    pub known: f32,
    /// Such as `vegetarian`, `wheelchair`, `wifi`. What is not here is not known, not "no".
    pub flags: Vec<String>,
    pub area: String,
    pub street: String,
    pub house: String,
    pub postcode: String,
    pub phone: String,
    pub website: String,
    pub hours: String,
    pub brand: String,
    pub wikidata: String,
    /// Other facts, with the keys of OpenStreetMap: `cuisine`, `fee`, `ele`, `height`.
    pub more: Vec<(String, String)>,
    /// `openstreetmap` or `overture`.
    pub source: String,
    /// Facts that are from Overture although the place is from OpenStreetMap: `phone`, `website`, `address`.
    pub from_overture: Vec<String>,
}

pub(crate) fn place(p: search::Place) -> YfPlace {
    use search::place::flag;
    let k = kinds();
    let about = k.about(p.kind);
    let osm = p.is_osm();
    let from = [
        (flag::HOURS_OTHER, "hours"),
        (flag::PHONE_OVERTURE, "phone"),
        (flag::WEB_OVERTURE, "website"),
        (flag::ADDRESS_OVERTURE, "address"),
    ];
    YfPlace {
        id: p.id as i64,
        kind: about.id.clone(),
        icon: about.icon.clone(),
        group: about.group.clone(),
        lon: p.at.0,
        lat: p.at.1,
        known: p.known,
        flags: k
            .flags()
            .iter()
            .enumerate()
            .filter(|(i, _)| p.flags & 1 << i > 0)
            .map(|(_, f)| f.id.clone())
            .collect(),
        source: if osm { "openstreetmap" } else { "overture" }.into(),
        from_overture: from
            .iter()
            .filter(|f| osm && p.flags & f.0 > 0)
            .map(|f| f.1.to_owned())
            .collect(),
        name: p.name,
        names: p.names,
        area: p.area,
        street: p.street,
        house: p.house,
        postcode: p.postcode,
        phone: p.phone,
        website: p.website,
        hours: p.hours,
        brand: p.brand,
        wikidata: p.wikidata,
        more: p.more,
    }
}

/// Why a result is there, each part from 0 to 1.
#[derive(Clone, Copy, Debug)]
pub struct YfWhy {
    pub words: f32,
    pub near: f32,
    pub known: f32,
    pub you: f32,
    pub now: f32,
}

#[derive(Clone, Debug)]
pub struct YfHit {
    pub place: YfPlace,
    /// From where the search ranks (`YfAnswer::from_lon`).
    pub metres: f64,
    /// The numbers of the other branches of a chain, near first.
    pub more: Vec<i64>,
    pub why: YfWhy,
    /// "Cafes near a metro": the metro, and how far it is.
    pub beside: Option<YfBeside>,
}

#[derive(Clone, Debug)]
pub struct YfBeside {
    pub name: String,
    pub lon: f64,
    pub lat: f64,
    pub metres: f64,
}

fn hit(h: search::Hit) -> YfHit {
    YfHit {
        place: place(h.place),
        metres: h.metres,
        more: h.more.into_iter().map(|i| i as i64).collect(),
        beside: h.beside.map(|b| YfBeside {
            name: b.name,
            lon: b.at.0,
            lat: b.at.1,
            metres: b.metres,
        }),
        why: YfWhy {
            words: h.why.words,
            near: h.why.near,
            known: h.why.known,
            you: h.why.you,
            now: h.why.now,
        },
    }
}

/// A place that is the person's own.
#[derive(Clone, Debug)]
pub struct YfYours {
    /// 0 when it is no known place, such as a point on the map.
    pub id: i64,
    /// The person's own word: "mum". Empty when there is none.
    pub name: String,
    pub lon: f64,
    pub lat: f64,
    /// 0 to 1, more for newer and more often.
    pub weight: f32,
}

#[derive(Clone, Debug, Default)]
pub struct YfFilter {
    /// All of them must be true: `vegetarian`, `wheelchair`.
    pub flags: Vec<String>,
    /// Only what is known to be open at `when`.
    pub open: bool,
    /// Empty: all kinds.
    pub kinds: Vec<String>,
    /// Only inside this, as `YfShape::to_json` gives it.
    pub shape: Option<String>,
}

impl YfFilter {
    pub(crate) fn core(self) -> search::Filter {
        let k = kinds();
        search::Filter {
            flags: self.flags.iter().fold(0, |b, f| b | k.flag(f)),
            open: self.open,
            kinds: self.kinds.iter().filter_map(|n| k.named(n)).collect(),
            shape: self.shape.and_then(|s| read_shape(&s).ok()),
        }
    }
}

#[derive(Clone, Debug)]
pub struct YfAsk {
    pub words: String,
    /// Longitude and latitude of the person, where known.
    pub me: Option<(f64, f64)>,
    pub view: YfBounds,
    /// When they would be there, Unix seconds.
    pub when: i64,
    /// Of the app: `en`.
    pub language: String,
    pub yours: Vec<YfYours>,
    pub only: YfFilter,
    /// The chips that were taken away (`YfChip::id`).
    pub without: Vec<String>,
    /// Pages, tools and settings of the app: your name for it, and the words for it with commas between.
    pub pages: Vec<(String, String)>,
    /// Milliseconds. 400 is good while typing.
    pub limit: u32,
    pub most: u32,
}

/// One thing that was understood of a sentence. Ask again with its `id` in `without` to take it away.
#[derive(Clone, Debug)]
pub struct YfChip {
    pub id: String,
    /// `kind`, `flag`, `open`, `near`, `in`, `within`, `along`, `size`, `point` or `text`.
    pub what: String,
    /// The title of the kind, the id of the flag, the name of the place. For `within`: `walk`, `ride`, `drive` or `metres`. For
    /// `open`: `now` or `at`.
    pub text: String,
    /// `within`: minutes or metres. `size`: square metres. `open` with `at`: Unix seconds.
    pub number: f64,
}

#[derive(Clone, Debug)]
pub struct YfAnswer {
    /// Something famous far away that is meant all the same. It stands above everything.
    pub lead: Option<YfHit>,
    /// Kinds to show as one row each.
    pub kinds: Vec<YfKind>,
    pub near: Vec<YfHit>,
    /// The closed row "Somewhere else".
    pub far: Vec<YfHit>,
    pub understood: Vec<YfChip>,
    /// Set when nothing was found: a spelling that finds something.
    pub meant: Option<String>,
    pub from_lon: f64,
    pub from_lat: f64,
    /// It ended at the time limit.
    pub cut: bool,
    /// What the words ask the app to do: `home`, `work`, `parked`. Empty when they look for a place.
    pub action: String,
    /// With an `along` chip: where the way leads. Work out the way, then ask `near` with a band around it.
    pub target: Option<(f64, f64)>,
    /// Of `YfAsk::pages`, the best first.
    pub pages: Vec<String>,
    /// A link that must be opened once to see where it leads.
    pub link: Option<String>,
    /// The words name a town whose places are not here: load those around this point and ask again.
    pub look: Option<(f64, f64)>,
}

#[derive(Clone, Debug)]
pub struct YfKind {
    pub id: String,
    pub title: String,
    pub icon: String,
    pub group: String,
}

fn address(a: search::Address) -> YfAddress {
    YfAddress {
        door: a.door(),
        line: a.line(),
        house: a.house,
        street: a.street,
        area: a.area,
        city: a.city,
        country: a.country,
    }
}

fn kind(k: search::Kind, language: &str) -> YfKind {
    let a = kinds().about(k);
    YfKind {
        id: a.id.clone(),
        title: kinds().title(k, language).into(),
        icon: a.icon.clone(),
        group: a.group.clone(),
    }
}

/// All kinds of places with their words in a language.
#[frb(sync)]
pub fn yf_kinds(language: String) -> Vec<YfKind> {
    kinds().all().map(|(k, _)| kind(k, &language)).collect()
}

#[derive(Clone, Debug)]
pub struct YfFlag {
    pub id: String,
    pub icon: String,
}

/// All filters: `vegetarian`, `halal`, `wheelchair` and so on.
#[frb(sync)]
pub fn yf_flags() -> Vec<YfFlag> {
    kinds()
        .flags()
        .iter()
        .map(|f| YfFlag {
            id: f.id.clone(),
            icon: f.icon.clone(),
        })
        .collect()
}

/// The house and the street of a place in the order of its country: "1535 Broadway", "Hauptstraße 5".
#[frb(sync)]
pub fn yf_door(house: String, street: String, lon: f64, lat: f64) -> String {
    let country = yfgo_core::zones::country((lon, lat)).into();
    search::Address {
        house,
        street,
        country,
        ..Default::default()
    }
    .door()
}

#[derive(Clone, Debug)]
pub struct YfAddress {
    pub house: String,
    pub street: String,
    pub area: String,
    pub city: String,
    /// Two letters.
    pub country: String,
    /// The house and the street, as people there write them.
    pub door: String,
    /// All of it in one line.
    pub line: String,
}

#[derive(Clone, Debug)]
pub struct YfNear {
    pub place: YfPlace,
    pub metres: f64,
}

/// The search indexes of all regions, and the small world.
#[frb(opaque)]
pub struct YfIndex {
    inner: search::Index,
}

impl YfIndex {
    /// Opens `places.yfs` files, regions first and the small world of the app last. One that is broken is left out.
    pub fn open(files: Vec<String>) -> Result<YfIndex, YfError> {
        let files: Vec<PathBuf> = files.into_iter().map(Into::into).collect();
        Ok(Self {
            inner: search::Index::open(&files)?,
        })
    }

    #[frb(sync)]
    pub fn count(&self) -> i64 {
        self.inner.len() as i64
    }

    /// Finds what the words mean. A new letter should stop the search before.
    pub fn find(&self, ask: YfAsk, stop: &YfStop) -> YfAnswer {
        let language = ask.language.clone();
        let a = self.inner.find(
            &search::Ask {
                words: ask.words,
                me: ask.me,
                view: ask.view.into(),
                when: ask.when,
                language: ask.language,
                yours: ask
                    .yours
                    .into_iter()
                    .map(|y| search::Yours {
                        id: y.id as u64,
                        name: y.name,
                        at: (y.lon, y.lat),
                        weight: y.weight,
                    })
                    .collect(),
                only: ask.only.core(),
                without: ask.without,
                pages: ask.pages,
                limit: Duration::from_millis(ask.limit as u64),
                most: ask.most as usize,
            },
            &stop.inner,
        );
        YfAnswer {
            lead: a.lead.map(hit),
            kinds: a.kinds.into_iter().map(|k| kind(k, &language)).collect(),
            near: a.near.into_iter().map(hit).collect(),
            far: a.far.into_iter().map(hit).collect(),
            understood: a
                .understood
                .into_iter()
                .map(|c| YfChip {
                    id: c.id,
                    what: c.what.into(),
                    text: c.text,
                    number: c.number,
                })
                .collect(),
            meant: a.meant,
            from_lon: a.from.0,
            from_lat: a.from.1,
            cut: a.cut,
            action: a.action.into(),
            link: a.link,
            target: a.target,
            pages: a.pages,
            look: a.look,
        }
    }

    /// The nearest places of some kinds, for the emergency row, Around me, reminders and the 15 minute check.
    pub fn near(&self, lon: f64, lat: f64, only: YfFilter, within: f64, most: u32, when: i64) -> Vec<YfNear> {
        self.inner
            .around_with((lon, lat), &only.core(), within, most as usize, when)
            .into_iter()
            .map(|(metres, p)| YfNear {
                place: place(p),
                metres,
            })
            .collect()
    }

    /// How many places of these kinds lie inside a shape.
    pub fn count_inside(&self, only: YfFilter, stop: &YfStop) -> i64 {
        self.inner.count(&only.core(), &stop.inner) as i64
    }

    /// The most known places in a box, for the map. `least`: 0 to 1.
    pub fn known_in(&self, bounds: YfBounds, least: f32, most: u32) -> Vec<YfPlace> {
        let b = yfgo_core::Bounds {
            west: bounds.west,
            south: bounds.south,
            east: bounds.east,
            north: bounds.north,
        };
        self.inner
            .known_in(b, least, most as usize)
            .into_iter()
            .map(place)
            .collect()
    }

    /// Businesses for the map between the signs that it has itself, spread over the box, the best first. `without`: kinds that are switched off.
    pub fn on_map(&self, bounds: YfBounds, zoom: f64, without: Vec<String>, most: u32) -> Vec<YfPlace> {
        let b = yfgo_core::Bounds {
            west: bounds.west,
            south: bounds.south,
            east: bounds.east,
            north: bounds.north,
        };
        let hide: Vec<_> = without.iter().filter_map(|k| search::kinds().named(k)).collect();
        self.inner
            .on_map(b, zoom, &hide, most as usize)
            .into_iter()
            .map(place)
            .collect()
    }

    /// The most known places that Wikidata has, the best one first.
    pub fn famous(&self, most: u32) -> Vec<YfPlace> {
        self.inner.famous(most as usize).into_iter().map(place).collect()
    }

    /// Where a point is, in words.
    pub fn at(&self, lon: f64, lat: f64) -> YfAddress {
        address(self.inner.at((lon, lat)))
    }

    /// The same where no streets are saved: the street and the house come from the piece of the map that the point lies in.
    pub fn at_on(&self, lon: f64, lat: f64, piece: YfPieceAt) -> YfAddress {
        let mut a = self.inner.at((lon, lat));
        if a.street.is_empty() {
            let found = yfgo_core::pack::pieces::street_at(&piece.bytes, piece.z, piece.x, piece.y, (lon, lat));
            if let Ok(Some((street, house, metres))) = found {
                (a.street, a.house, a.metres) = (street, house, metres);
            }
        }
        address(a)
    }

    /// The lines of a street (`kind` is `street`) by its number, to draw it.
    pub fn street_lines(&self, id: i64, lon: f64, lat: f64) -> Vec<Vec<(f64, f64)>> {
        self.inner.street_lines(id as u64, (lon, lat))
    }

    /// Places by their numbers, such as the branches of a chain.
    pub fn places(&self, ids: Vec<i64>) -> Vec<YfPlace> {
        let ids: Vec<u64> = ids.into_iter().map(|i| i as u64).collect();
        self.inner.by_ids(&ids).into_iter().map(place).collect()
    }

    /// A place by its number, near where it was.
    pub fn place(&self, id: i64, lon: f64, lat: f64) -> Option<YfPlace> {
        self.inner.place(id as u64, (lon, lat)).map(place)
    }
}

/// Reads every place once, for an index from somebody else.
pub fn yf_check_index(file: String) -> Result<(), YfError> {
    Ok(search::Index::check(&PathBuf::from(file))?)
}
