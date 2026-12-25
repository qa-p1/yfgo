//! Foursquare's open list of places, from an open copy of its parquet files: 100 million, many of them old. What somebody
//! looked at in the last years is a place that nobody is sure of. What is older only completes the places of other lists.
use crate::overture::{between, each, row, text};
use crate::places::Heap;
use crate::source::{again, agent};
use crate::{fail, Result};
use arrow_array::cast::AsArray;
use arrow_array::types::Float64Type;
use arrow_array::RecordBatch;
use yfgo_core::search::place::flag;
use yfgo_core::search::{kinds, other_id, Kind, Place};

pub const COPY: &str = "https://data.source.coop/fused/";

/// Seen in this year or later it can be a place by itself.
const LOOKED: &str = "2020";

const COLUMNS: [&str; 13] = [
    "fsq_place_id",
    "name",
    "latitude",
    "longitude",
    "address",
    "locality",
    "postcode",
    "date_refreshed",
    "date_closed",
    "tel",
    "website",
    "instagram",
    "fsq_category_labels",
];

/// Homes of people, and what the map itself has better.
const NOT: [&str; 5] = [
    "Home (private)",
    "> Road",
    "States and Municipalities",
    "Event >",
    "> Intersection",
];

fn list(query: &str) -> Result<String> {
    again("the list of Foursquare", &mut || {
        let mut r = agent().get(format!("{COPY}?list-type=2&{query}")).call()?;
        if r.status() != 200 {
            return Err(fail(format!("status {}", r.status())));
        }
        Ok(r.body_mut().read_to_string()?)
    })
}

/// The newest copy that has places, such as `fsq-os-places/2025-02-06/places/`.
pub fn newest() -> Result<String> {
    let l = list("prefix=fsq-os-places/&delimiter=/")?;
    let mut days: Vec<&str> = between(&l, "<Prefix>fsq-os-places/", "/</Prefix>").collect();
    days.sort_unstable();
    for d in days.into_iter().rev().filter(|d| d.starts_with("20")) {
        let p = format!("fsq-os-places/{d}/places/");
        if list(&format!("prefix={p}&max-keys=20"))?.contains(".parquet</Key>") {
            return Ok(p);
        }
    }
    Err(fail("the copy of Foursquare is empty"))
}

/// The files of a copy, or all parquet files of a folder here.
pub fn files(copy: &str) -> Result<Vec<String>> {
    if std::path::Path::new(copy).is_dir() {
        return crate::overture::files(copy);
    }
    let l = list(&format!("prefix={copy}&max-keys=1000"))?;
    let l: Vec<String> = between(&l, "<Key>", "</Key>")
        .filter(|k| k.ends_with(".parquet"))
        .map(|k| format!("{COPY}{k}"))
        .collect();
    if l.is_empty() {
        return Err(fail(format!("{copy} has no places")));
    }
    Ok(l)
}

/// "Men's Store" is "mens_store" in the lists of kinds, and "Café" is "cafe".
fn plain(label: &str) -> String {
    let mut out = String::new();
    for c in label.trim().chars() {
        match c {
            'é' | 'è' => out.push('e'),
            '\'' | '’' => {}
            c if c.is_ascii_alphanumeric() => out.push(c.to_ascii_lowercase()),
            _ if out.ends_with('_') || out.is_empty() => {}
            _ => out.push('_'),
        }
    }
    out.trim_end_matches('_').into()
}

/// "Dining and Drinking > Restaurant > Indian Restaurant", from its finest word to its widest.
pub fn kind_of(label: &str) -> Kind {
    let k = kinds();
    label
        .rsplit('>')
        .map(|w| k.of_overture(&plain(w)))
        .find(|f| *f != k.other())
        .unwrap_or(k.other())
}

/// The places of one batch: those somebody looked at lately, and the old ones.
pub fn places(b: &RecordBatch) -> (Vec<Place>, Vec<Place>) {
    let col = |n: &str| b.column_by_name(n).map(|c| c.as_ref());
    let number = |n: &str, i: usize| {
        col(n)
            .and_then(|c| c.as_primitive_opt::<Float64Type>())
            .filter(|c| arrow_array::Array::is_valid(c, i))
            .map(|c| c.value(i))
    };
    let (mut new, mut old) = (vec![], vec![]);
    for i in 0..b.num_rows() {
        let get = |n: &str| text(col(n), i);
        let name = get("name");
        if !get("date_closed").is_empty() || !(2..=120).contains(&name.chars().count()) {
            continue;
        }
        let (Some(lon), Some(lat)) = (number("longitude", i), number("latitude", i)) else {
            continue;
        };
        if lon.abs() > 180.0 || lat.abs() > 90.0 || lon == 0.0 && lat == 0.0 {
            continue;
        }
        let labels: Vec<&str> = row(col("fsq_category_labels"), i)
            .map(|(l, r)| r.map(|j| text(Some(l), j)).collect())
            .unwrap_or_default();
        if labels.iter().any(|l| NOT.iter().any(|n| l.contains(n))) {
            continue;
        }
        let other = kinds().other();
        let kind = labels.iter().map(|l| kind_of(l)).find(|k| *k != other).unwrap_or(other);
        let site = get("website");
        let mut p = Place {
            id: other_id(get("fsq_place_id")),
            name: name.into(),
            kind,
            at: (lon, lat),
            phone: get("tel").into(),
            website: site.into(),
            street: get("address").into(),
            area: get("locality").into(),
            postcode: get("postcode").into(),
            flags: flag::WEAK,
            ..Place::default()
        };
        let who = get("instagram");
        if !who.is_empty() {
            p.more.push(("contact:instagram".into(), who.into()));
        }
        for (has, f) in [
            (!p.phone.is_empty(), flag::PHONE_OVERTURE),
            (!p.website.is_empty(), flag::WEB_OVERTURE),
            (!p.street.is_empty(), flag::ADDRESS_OVERTURE),
        ] {
            p.flags |= if has { f } else { 0 };
        }
        p.known = p.completeness();
        if get("date_refreshed") >= LOOKED {
            // Without a kind, a phone and a street a name on the map helps nobody.
            if kind != other || !p.phone.is_empty() || !p.street.is_empty() {
                new.push(p);
            }
        } else if !p.phone.is_empty() || !p.website.is_empty() {
            old.push(p);
        }
    }
    (new, old)
}

pub fn read(files: &[String], threads: usize, out: &Heap) -> Result<u64> {
    each("Foursquare", &COLUMNS, files, threads, &|b| {
        let (new, old) = places(b);
        out.put('f', &new)?;
        out.put('x', &old)?;
        Ok(new.len() + old.len())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn labels_become_kinds() {
        let id = |l: &str| kinds().about(kind_of(l)).id.as_str();
        for (l, k) in [
            ("Dining and Drinking > Restaurant > Indian Restaurant", "restaurant"),
            ("Dining and Drinking > Cafe, Coffee, and Tea House > Café", "cafe"),
            ("Travel and Transportation > Fuel Station", "fuel"),
            ("Health and Medicine > Physician > Doctor's Office", "doctor"),
            (
                "Business and Professional Services > Health and Beauty Service > Hair Salon",
                "hairdresser",
            ),
            ("Retail > Fashion Retail > Men's Store", "shop"),
            ("Travel and Transportation > Lodging > Hotel", "hotel"),
            ("Community and Government > Spiritual Center > Temple", "temple"),
            ("Something > New", "place"),
        ] {
            assert_eq!(id(l), k, "{l}");
        }
    }
}
