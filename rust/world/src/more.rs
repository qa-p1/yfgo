//! The smaller open lists: villages, hills and postcodes of GeoNames, chargers of Open Charge Map, and what travellers wrote for
//! Wikivoyage. Each is one packed file that is read once from beginning to end.
use crate::places::Heap;
use crate::shops::{inside, Inside};
use crate::source::{again, Far};
use crate::{fail, Result};
use flate2::read::{DeflateDecoder, MultiGzDecoder};
use serde_json::Value;
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read};
use yfgo_core::search::place::flag;
use yfgo_core::search::{other_id, Place};
use yfgo_core::Point;

pub const GEONAMES: &str = "https://download.geonames.org/export/dump/allCountries.zip";
pub const POSTCODES: &str = "https://download.geonames.org/export/zip/allCountries.zip";
pub const CHARGERS: &str = "https://github.com/openchargemap/ocm-export/archive/refs/heads/main.tar.gz";
pub const TRAVEL: &str = "https://dumps.wikimedia.org/enwikivoyage/latest/enwikivoyage-latest-pages-articles.xml.bz2";

/// So many places go to the heap at once.
const MANY: usize = 20_000;

fn on_earth(at: Point) -> bool {
    at.0.abs() <= 180.0 && at.1.abs() <= 90.0 && at != (0.0, 0.0)
}

/// The largest file in a zip, line by line.
fn zipped_lines(name: &str, on: &mut dyn FnMut(&str) -> Result<()>) -> Result<()> {
    let far = Far::open(name)?;
    let f: Inside = inside(&far)?
        .into_iter()
        .filter(|f| !f.name.starts_with("readme"))
        .max_by_key(Inside::size)
        .ok_or_else(|| fail(format!("{name} is empty")))?;
    let (from, to) = f.body(&far)?;
    lines(
        BufReader::with_capacity(1 << 20, DeflateDecoder::new(far.stream(from, to))),
        on,
    )
}

fn lines(mut r: impl BufRead, on: &mut dyn FnMut(&str) -> Result<()>) -> Result<()> {
    let mut b = vec![];
    loop {
        b.clear();
        if r.read_until(b'\n', &mut b)? == 0 {
            return Ok(());
        }
        if let Ok(s) = std::str::from_utf8(&b) {
            on(s.trim_end_matches(['\n', '\r']))?;
        }
    }
}

/// Our kind for a class and code of GeoNames. What the map draws as a line or a surface, such as rivers, is left out, and so are
/// hotels: a booking page gave them once, and many are gone.
fn kind_of(class: &str, code: &str, people: u64) -> Option<&'static str> {
    Some(match (class, code) {
        ("P", "PPLQ" | "PPLH" | "PPLW" | "PPLCH") => return None,
        ("P", "PPLX") => "suburb",
        ("P", _) if people >= 100_000 => "city",
        ("P", "PPLC" | "PPLA") => "city",
        ("P", _) if people >= 10_000 => "town",
        ("P", _) => "village",
        ("T", "MT" | "PK" | "HLL" | "VLC") => "peak",
        ("T", "ISL") => "island",
        ("T", "BCH") => "beach",
        ("H", "LK" | "RSV" | "LGN") => "lake",
        ("H", "FLLS") => "waterfall",
        ("H", "SPNG") => "spring",
        ("L", "PRK") => "park",
        ("L", "RES" | "RESN" | "RESW") => "nature_reserve",
        ("L", "RESF") | ("V", "FRST") => "forest",
        ("S", c) => match c {
            "HUT" => "hut",
            "TMPL" => "temple",
            "MSQE" => "mosque",
            "CH" => "church",
            "SYG" => "synagogue",
            "SHRN" => "worship",
            "UNIV" => "university",
            "SCH" => "school",
            "HSP" => "hospital",
            "RSTN" => "train",
            "AIRP" => "airport",
            "MUS" => "museum",
            "MNMT" => "monument",
            "FT" | "CSTL" => "fort",
            "RUIN" | "ANS" => "ruins",
            "ZOO" => "zoo",
            "MALL" => "mall",
            "MKT" => "market",
            "LIBR" => "library",
            "STDM" => "stadium",
            "PO" => "post_office",
            "THTR" => "theatre",
            "GDN" => "garden",
            "CAVE" => "cave",
            "CMTY" => "cemetery",
            "PAL" | "HSTS" | "LTHSE" | "TOWR" => "sight",
            _ => return None,
        },
        _ => return None,
    })
}

/// One line of `allCountries.txt`.
pub fn geoname(line: &str) -> Option<Place> {
    let f: Vec<&str> = line.split('\t').collect();
    let (id, name, plain, others) = (*f.first()?, *f.get(1)?, *f.get(2)?, *f.get(3)?);
    let at = (f.get(5)?.parse().ok()?, f.get(4)?.parse().ok()?);
    let people: u64 = f.get(14)?.parse().unwrap_or(0);
    let kind = kind_of(f.get(6)?, f.get(7)?, people)?;
    if !on_earth(at) || !(2..=100).contains(&name.chars().count()) || name.contains("(historical)") {
        return None;
    }
    // "Rāmpur" is how a library writes it. People there write "Rampur".
    let marks = name
        .chars()
        .any(|c| ('\u{100}'..'\u{250}').contains(&c) || ('\u{1e00}'..'\u{1f00}').contains(&c));
    let country = f.get(8).copied().unwrap_or("");
    let name = if marks && !plain.is_empty() && matches!(country, "IN" | "PK" | "BD" | "NP" | "LK" | "IR" | "AF" | "MM")
    {
        plain
    } else {
        name
    };
    let mut p = Place {
        id: other_id(&format!("geonames {id}")),
        flags: flag::WEAK,
        ..Place::new(name, kind, at)
    };
    // Those in other letters, for who types them. Of the many ways to spell it in Latin the search finds most by itself.
    p.names = others
        .split(',')
        .map(str::trim)
        .filter(|n| !n.is_ascii() && *n != name && n.chars().all(|c| c > '\u{36f}' || !c.is_alphabetic()))
        .filter(|n| (2..=60).contains(&n.chars().count()))
        .take(4)
        .map(|n| ("alt".into(), n.into()))
        .collect();
    if people > 0 {
        p.more.push(("population".into(), people.to_string()));
    }
    let high = f
        .get(15)
        .and_then(|h| h.parse::<i32>().ok())
        .filter(|h| kind == "peak" && *h > 0);
    if let Some(h) = high {
        p.more.push(("ele".into(), h.to_string()));
    }
    p.known = match people {
        0 => 0.01,
        n => ((n as f32).log10() * 0.06).clamp(0.02, 0.45),
    };
    Some(p)
}

pub fn geonames(name: &str, out: &Heap) -> Result<u64> {
    let (mut l, mut n) = (vec![], 0);
    zipped_lines(name, &mut |line| {
        l.extend(geoname(line));
        if l.len() >= MANY {
            n += l.len() as u64;
            out.put('g', &std::mem::take(&mut l))?;
        }
        Ok(())
    })?;
    out.put('g', &l)?;
    n += l.len() as u64;
    eprintln!("{n} places of GeoNames");
    Ok(n)
}

/// All rows of one postcode together: the middle of its places, and the names of the first ones.
#[derive(Default)]
struct Code {
    at: Point,
    many: f64,
    names: Vec<String>,
    town: String,
}

/// Postcodes of the world as places: "110001" goes to New Delhi.
pub fn postcodes(name: &str, out: &Heap) -> Result<u64> {
    let mut codes: HashMap<(String, String), Code> = HashMap::new();
    zipped_lines(name, &mut |line| {
        let f: Vec<&str> = line.split('\t').collect();
        let get = |i: usize| f.get(i).copied().unwrap_or("").trim();
        let (Ok(lat), Ok(lon)) = (get(9).parse::<f64>(), get(10).parse::<f64>()) else {
            return Ok(());
        };
        if !on_earth((lon, lat)) || !(3..=12).contains(&get(1).len()) {
            return Ok(());
        }
        let c = codes.entry((get(0).into(), get(1).into())).or_default();
        // A row far from the others of its code is a slip.
        if c.many > 0.0 && ((c.at.0 / c.many - lon).abs() > 0.8 || (c.at.1 / c.many - lat).abs() > 0.8) {
            return Ok(());
        }
        c.at = (c.at.0 + lon, c.at.1 + lat);
        c.many += 1.0;
        if c.names.len() < 3 && !get(2).is_empty() {
            c.names.push(get(2).into());
        }
        if c.town.is_empty() {
            c.town = [5, 3].into_iter().map(get).find(|t| !t.is_empty()).unwrap_or("").into();
        }
        Ok(())
    })?;
    let l: Vec<Place> = codes
        .into_iter()
        .map(|((country, code), c)| {
            let mut area = c.names;
            if !area.contains(&c.town) && !c.town.is_empty() {
                area.push(c.town);
            }
            Place {
                id: other_id(&format!("postcode {country} {code}")),
                area: area.join(", "),
                known: 0.1,
                ..Place::new(&code, "postcode", (c.at.0 / c.many, c.at.1 / c.many))
            }
        })
        .collect();
    l.chunks(MANY).try_for_each(|c| out.put('g', c))?;
    eprintln!("{} postcodes", l.len());
    Ok(l.len() as u64)
}

/// The files of a tar archive, one after the other.
fn tar(mut r: impl Read, on: &mut dyn FnMut(&str, &[u8]) -> Result<()>) -> Result<()> {
    let (mut head, mut b) = ([0u8; 512], vec![]);
    loop {
        if let Err(e) = r.read_exact(&mut head) {
            return if e.kind() == std::io::ErrorKind::UnexpectedEof {
                Ok(())
            } else {
                Err(e.into())
            };
        }
        let text = |a: usize, b: usize| {
            let t = head[a..b].split(|c| *c == 0).next().unwrap_or(&[]);
            String::from_utf8_lossy(t).trim().to_owned()
        };
        let (name, size) = (text(0, 100), text(124, 136));
        if name.is_empty() {
            return Ok(());
        }
        let size = u64::from_str_radix(&size, 8).map_err(|_| fail("the archive is broken"))?;
        b.clear();
        (&mut r).take(size.next_multiple_of(512)).read_to_end(&mut b)?;
        b.truncate(size as usize);
        if matches!(head[156], b'0' | 0) {
            on(&name, &b)?;
        }
    }
}

/// Who gave a charger to Open Charge Map, and allows everybody to use it. The others do not say so, or not for apps.
const OPEN: [i64; 40] = [
    1, 2, 18, 19, 24, 25, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 50, 51,
    52, 53, 54, 55, 56, 57, 59, 60, 61, 62, 63,
];

fn plug(id: i64) -> Option<&'static str> {
    Some(match id {
        1 => "type1",
        25 | 1036 => "type2",
        32 => "type1_combo",
        33 => "type2_combo",
        2 => "chademo",
        27 | 30 => "nacs",
        28 => "schuko",
        1038 | 1039 => "gb_ac",
        1040 => "gb_dc",
        3 | 29 | 1043 | 16 | 23 => "socket",
        _ => return None,
    })
}

/// One charger. `who`: the names of the companies, by their number.
pub fn charger(v: &Value, who: &HashMap<i64, String>) -> Option<Place> {
    let v = v.get(0).unwrap_or(v);
    let a = &v["AddressInfo"];
    let at = (a["Longitude"].as_f64()?, a["Latitude"].as_f64()?);
    // 100 is planned, 150 not used any more, 200 removed.
    let gone = matches!(v["StatusTypeID"].as_i64(), Some(100 | 150 | 200 | 210));
    if !on_earth(at) || gone || !OPEN.contains(&v["DataProviderID"].as_i64()?) {
        return None;
    }
    let text = |v: &Value| v.as_str().unwrap_or("").trim().chars().take(200).collect::<String>();
    let by = v["OperatorID"]
        .as_i64()
        .and_then(|o| who.get(&o))
        .cloned()
        .unwrap_or_default();
    let title = text(&a["Title"]);
    let name = if title.chars().count() > 1 { title } else { by.clone() };
    let mut p = Place {
        id: other_id(&format!("ocm {}", v["ID"].as_i64()?)),
        street: text(&a["AddressLine1"]),
        area: text(&a["Town"]),
        postcode: text(&a["Postcode"]),
        ..Place::new(&name, "charging", at)
    };
    let mut plugs: Vec<(&str, i64)> = vec![];
    let mut power = 0.0f64;
    for c in v["Connections"].as_array().into_iter().flatten() {
        let many = c["Quantity"].as_i64().unwrap_or(1).clamp(1, 200);
        power = power.max(c["PowerKW"].as_f64().unwrap_or(0.0));
        if let Some(k) = c["ConnectionTypeID"].as_i64().and_then(plug) {
            match plugs.iter_mut().find(|p| p.0 == k) {
                Some(p) => p.1 += many,
                None => plugs.push((k, many)),
            }
        }
    }
    for (k, n) in plugs {
        p.more.push((format!("socket:{k}"), n.to_string()));
    }
    let mut more = |k: &str, v: String| {
        if !v.is_empty() {
            p.more.push((k.into(), v));
        }
    };
    if power > 0.0 && power < 2000.0 {
        more("charging_station:output", format!("{power} kW"));
    }
    more("operator", by);
    more("charge", text(&v["UsageCost"]));
    more(
        "capacity",
        v["NumberOfPoints"]
            .as_i64()
            .filter(|n| *n > 0)
            .map(|n| n.to_string())
            .unwrap_or_default(),
    );
    p.flags |= if p.street.is_empty() { 0 } else { flag::ADDRESS_OVERTURE };
    p.known = p.completeness();
    Some(p)
}

pub fn chargers(name: &str, out: &Heap) -> Result<u64> {
    // GitHub packs this file when it is asked for and does not say how long it is, so it is read from the start.
    let (mut l, mut n) = (vec![], 0u64);
    let mut who: HashMap<i64, String> = HashMap::new();
    let mut raw: Vec<Value> = vec![];
    again("the list of chargers", &mut || {
        raw.clear();
        who.clear();
        tar(
            MultiGzDecoder::new(BufReader::with_capacity(1 << 20, crate::source::whole(name)?)),
            &mut |file, b| {
                if file.ends_with("referencedata.json") {
                    let v: Value = serde_json::from_slice(b)?;
                    for o in v["Operators"].as_array().into_iter().flatten() {
                        if let (Some(i), Some(t)) = (o["ID"].as_i64(), o["Title"].as_str()) {
                            // 1 and 45 are "unknown" and "somebody at home".
                            if !matches!(i, 1 | 45) && !t.starts_with('(') {
                                who.insert(i, t.trim().into());
                            }
                        }
                    }
                } else if file.contains("/OCM-") {
                    raw.extend(serde_json::from_slice::<Value>(b).ok());
                }
                Ok(())
            },
        )
    })?;
    for v in &raw {
        l.extend(charger(v, &who));
        if l.len() >= MANY {
            n += l.len() as u64;
            out.put('c', &std::mem::take(&mut l))?;
        }
    }
    out.put('c', &l)?;
    n += l.len() as u64;
    eprintln!("{n} chargers of Open Charge Map");
    if n < 1000 {
        return Err(fail("the list of chargers is nearly empty"));
    }
    Ok(n)
}

/// `{{see|name=…}}` and its sisters in a page of Wikivoyage, with everything inside, also other braces.
fn templates(text: &str) -> Vec<&str> {
    let (b, mut out, mut open) = (text.as_bytes(), vec![], vec![]);
    let mut i = 0;
    while i + 1 < b.len() {
        match &b[i..i + 2] {
            b"{{" => {
                open.push(i + 2);
                i += 2;
            }
            b"}}" => {
                if let (Some(from), true) = (open.pop(), open.is_empty()) {
                    out.extend(text.get(from..i));
                }
                i += 2;
            }
            _ => i += 1,
        }
    }
    out
}

/// The parts between the bars, but not those inside of a link or other braces.
fn fields(t: &str) -> Vec<&str> {
    let (mut deep, mut from, mut out) = (0i32, 0, vec![]);
    for (i, c) in t.bytes().enumerate() {
        match c {
            b'{' | b'[' => deep += 1,
            b'}' | b']' => deep -= 1,
            b'|' if deep == 0 => {
                out.extend(t.get(from..i));
                from = i + 1;
            }
            _ => {}
        }
    }
    out.extend(t.get(from..));
    out
}

/// Wiki text as plain text: "[[Agra|the city]]" is "the city", "{{INR|50}}" is "50 INR".
pub fn plain_wiki(t: &str) -> String {
    let mut s = t.replace("'''", "").replace("''", "");
    while let Some(a) = s.find("<!--") {
        let end = s[a..].find("-->").map_or(s.len(), |e| a + e + 3);
        s.replace_range(a..end, "");
    }
    // From the inside to the outside.
    for _ in 0..200 {
        let Some(end) = s.find("}}") else { break };
        let Some(from) = s[..end].rfind("{{") else {
            s.replace_range(end..end + 2, "");
            continue;
        };
        let l: Vec<String> = s[from + 2..end].split('|').map(|x| x.trim().to_owned()).collect();
        let first = l.get(1).cloned().unwrap_or_default();
        let name = l[0].as_str();
        let new = match name {
            _ if first.is_empty() || first.contains('=') => String::new(),
            "km" | "m" | "ft" | "mi" | "kg" | "in" | "cm" => format!("{first} {name}"),
            "C" | "F" => format!("{first} °{name}"),
            "convert" => format!("{first} {}", l.get(2).cloned().unwrap_or_default()),
            _ if name.len() == 3 && name.bytes().all(|b| b.is_ascii_uppercase()) => format!("{first} {name}"),
            "station" | "lang" | "ill" | "marker" => l.last().cloned().unwrap_or_default(),
            _ => String::new(),
        };
        s.replace_range(from..end + 2, &new);
    }
    for _ in 0..200 {
        let Some(end) = s.find("]]") else { break };
        let Some(from) = s[..end].rfind("[[") else {
            s.replace_range(end..end + 2, "");
            continue;
        };
        let inner = s[from + 2..end].to_owned();
        let file = inner.starts_with("File:") || inner.starts_with("Image:");
        let new = if file {
            ""
        } else {
            inner.rsplit('|').next().unwrap_or("")
        };
        s.replace_range(from..end + 2, new);
    }
    // "[https://… words]", and tags such as <br />.
    let (mut out, mut tag) = (String::with_capacity(s.len()), false);
    for w in s.replace("&nbsp;", " ").chars() {
        match w {
            '<' => tag = true,
            '>' if tag => {
                tag = false;
                out.push(' ');
            }
            _ if !tag => out.push(w),
            _ => {}
        }
    }
    let l: Vec<&str> = out
        .split_whitespace()
        .filter(|w| !w.trim_start_matches('[').starts_with("http"))
        .map(|w| w.trim_matches(['[', ']']))
        .collect();
    l.join(" ").replace(" ,", ",").replace(" .", ".")
}

/// At most so many letters, ended after a whole sentence when there is one.
fn short(t: &str, most: usize) -> String {
    if t.chars().count() <= most {
        return t.into();
    }
    let cut: String = t.chars().take(most).collect();
    match cut.rfind(". ").filter(|i| *i > most / 3) {
        Some(i) => cut[..=i].into(),
        None => format!("{}…", cut.rsplit_once(' ').map_or(cut.as_str(), |c| c.0)),
    }
}

/// One entry of a travel guide. `page`: the title of the page that it is on.
pub fn listing(t: &str, page: &str) -> Option<Place> {
    let l = fields(t);
    let what = l.first()?.trim().to_lowercase();
    let m: HashMap<&str, &str> = l[1..]
        .iter()
        .filter_map(|f| f.split_once('='))
        .map(|(k, v)| (k.trim(), v.trim()))
        .filter(|(_, v)| !v.is_empty())
        .collect();
    let get = |k: &str| m.get(k).copied().unwrap_or("");
    let kind = match what.as_str() {
        "see" => "sight",
        "eat" => "restaurant",
        "drink" => "bar",
        "sleep" => "hotel",
        "buy" => "shop",
        "do" => "place",
        "listing" => match get("type") {
            "see" => "sight",
            "eat" => "restaurant",
            "drink" => "bar",
            "sleep" => "hotel",
            "buy" => "shop",
            _ => "place",
        },
        _ => return None,
    };
    let at = (get("long").parse().ok()?, get("lat").parse().ok()?);
    let name = plain_wiki(get("name"));
    if !on_earth(at) || !(2..=100).contains(&name.chars().count()) {
        return None;
    }
    let mut p = Place {
        id: other_id(&format!("voyage {page} {name}")),
        street: short(&plain_wiki(get("address")), 160),
        phone: get("phone").into(),
        wikidata: Some(get("wikidata"))
            .filter(|w| w.starts_with('Q'))
            .unwrap_or("")
            .into(),
        website: Some(get("url")).filter(|u| u.starts_with("http")).unwrap_or("").into(),
        ..Place::new(&name, kind, at)
    };
    let alt = plain_wiki(get("alt"));
    if (2..=60).contains(&alt.chars().count()) {
        p.names.push(("alt".into(), alt));
    }
    for (k, v, most) in [
        ("voyage", get("content"), 420),
        ("voyage:price", get("price"), 120),
        ("voyage:hours", get("hours"), 120),
        ("voyage:way", get("directions"), 160),
    ] {
        let v = short(&plain_wiki(v), most);
        if v.chars().count() > 2 {
            p.more.push((k.into(), v));
        }
    }
    p.more.push(("voyage:page".into(), page.into()));
    for (has, f) in [
        (!p.phone.is_empty(), flag::PHONE_OVERTURE),
        (!p.website.is_empty(), flag::WEB_OVERTURE),
        (!p.street.is_empty(), flag::ADDRESS_OVERTURE),
    ] {
        p.flags |= if has { f } else { 0 };
    }
    // Somebody thought that a traveller should know it.
    p.known = (p.completeness() + if kind == "sight" { 0.12 } else { 0.05 }).min(0.3);
    Some(p)
}

fn unescaped(t: &str) -> String {
    t.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&amp;", "&")
}

pub fn travel(name: &str, out: &Heap) -> Result<u64> {
    let far = Far::open(name)?;
    let r = BufReader::with_capacity(1 << 20, bzip2::read::MultiBzDecoder::new(far.stream(0, far.size)));
    let (mut l, mut n) = (vec![], 0);
    let (mut title, mut text, mut inside) = (String::new(), String::new(), false);
    lines(r, &mut |line| {
        if let Some(t) = line.trim().strip_prefix("<title>") {
            title = unescaped(t.trim_end_matches("</title>"));
        }
        if let Some(i) = line.find("<text") {
            inside = true;
            text.clear();
            text.push_str(line[i..].split_once('>').map_or("", |t| t.1));
        } else if inside {
            text.push('\n');
            text.push_str(line);
        }
        if inside && line.contains("</text>") {
            inside = false;
            // "User:" and "Wikivoyage:" pages are talk between writers.
            if !title.contains(':') {
                let whole = unescaped(&text);
                l.extend(templates(&whole).into_iter().filter_map(|t| listing(t, &title)));
            }
            if l.len() >= MANY {
                n += l.len() as u64;
                out.put('w', &std::mem::take(&mut l))?;
            }
        }
        Ok(())
    })?;
    out.put('w', &l)?;
    n += l.len() as u64;
    eprintln!("{n} places of Wikivoyage");
    Ok(n)
}

/// All of them. One list less is no reason to have no world: what cannot be read is said and left out.
pub fn read(names: [&str; 4], out: &Heap) -> Result<()> {
    type Read = fn(&str, &Heap) -> Result<u64>;
    let all: [(&str, Read); 4] = [
        ("GeoNames", geonames),
        ("the postcodes", postcodes),
        ("Open Charge Map", chargers),
        ("Wikivoyage", travel),
    ];
    std::thread::scope(|s| {
        for ((what, f), name) in all.into_iter().zip(names) {
            s.spawn(move || {
                if let Err(e) = f(name, out) {
                    println!("::warning::{what} is not in this world: {e}");
                }
            });
        }
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use yfgo_core::search::kinds;

    #[test]
    fn a_line_of_geonames() {
        let l = "1258795\tRāmpur\tRampur\tRampur,रामपुर,Ramapura\t28.8\t79.02\tP\tPPLA2\tIN\t\t36\t\t\t\t296418\t\t194\tAsia/Kolkata\t2024-01-01";
        let p = geoname(l).unwrap();
        assert_eq!((p.name.as_str(), kinds().about(p.kind).id.as_str()), ("Rampur", "city"));
        assert_eq!(p.names, [("alt".to_owned(), "रामपुर".to_owned())]);
        assert!(p.flags & flag::WEAK > 0 && p.known > 0.3);
        assert!(geoname(&l.replace("PPLA2", "PPLQ")).is_none());
    }

    #[test]
    fn wiki_text_becomes_plain() {
        for (a, b) in [
            (
                "Around '''[[Agra|the city]]''', {{INR|50}}.",
                "Around the city, 50 INR.",
            ),
            (
                "[https://x.y the page] and {{km|5|x}}<!-- no --> on<br />foot",
                "the page and 5 km on foot",
            ),
            ("[[File:A.jpg|thumb|x]]Old {{foo|a=b}}fort", "Old fort"),
            ("}} ]] {{", "{{"),
        ] {
            assert_eq!(plain_wiki(a), b);
        }
    }

    #[test]
    fn an_entry_of_a_guide() {
        let page = "x {{see\n| name=Red Fort | alt=Lal Qila | lat=28.6562 | long=77.2410 | hours=Tu-Su 09:30-16:30 | price={{INR|35}} \
            | wikidata=Q45957 | content=A [[Mughal Empire|Mughal]] fort. {{foo}}Go early.}} {{sleep|name=No place}}";
        let l: Vec<Place> = templates(page)
            .into_iter()
            .filter_map(|t| listing(t, "Delhi"))
            .collect();
        assert_eq!(l.len(), 1);
        let p = &l[0];
        assert_eq!((p.name.as_str(), p.wikidata.as_str()), ("Red Fort", "Q45957"));
        assert_eq!(p.more("voyage"), Some("A Mughal fort. Go early."));
        assert_eq!(p.more("voyage:price"), Some("35 INR"));
        assert_eq!(p.more("voyage:page"), Some("Delhi"));
    }

    #[test]
    fn a_charger_and_who_allows_it() {
        let v: Value = serde_json::from_str(
            r#"{"ID":5,"DataProviderID":1,"OperatorID":7,"UsageCost":"18 INR/kWh","StatusTypeID":50,"NumberOfPoints":3,
            "AddressInfo":{"Title":"Mall","AddressLine1":"Ring Road","Town":"Delhi","Latitude":28.5,"Longitude":77.2},
            "Connections":[{"ConnectionTypeID":33,"PowerKW":60,"Quantity":2},{"ConnectionTypeID":25,"PowerKW":7.4}]}"#,
        )
        .unwrap();
        let who = HashMap::from([(7, "Volt".to_owned())]);
        let p = charger(&v, &who).unwrap();
        assert_eq!(p.more("socket:type2_combo"), Some("2"));
        assert_eq!(p.more("charging_station:output"), Some("60 kW"));
        assert_eq!(p.more("operator"), Some("Volt"));
        let mut not = v.clone();
        not["DataProviderID"] = 26.into();
        assert!(charger(&not, &who).is_none());
        let mut gone = v;
        gone["StatusTypeID"] = 150.into();
        assert!(charger(&gone, &who).is_none());
    }
}
