//! Links to a place from other map apps and chats.
use crate::codes::{decode_geohash, read};
use crate::Point;

#[derive(Clone, Debug, PartialEq)]
pub enum Link {
    /// A point, with the name that the link gives it, or an empty one.
    At(Point, String),
    /// Words to search for: the link has an address or a name and no point.
    Words(String),
    /// A thing in OpenStreetMap by its number (see [`crate::search::place::osm_id`]).
    Thing(u64),
    /// A short link. Only its server knows where it leads: it needs opening once, with the internet.
    Short(String),
}

fn hex(b: u8) -> Option<u8> {
    (b as char).to_digit(16).map(|d| d as u8)
}

/// `%2C` is a comma and `+` is a space.
fn plain(s: &str) -> String {
    let b = s.as_bytes();
    let (mut o, mut i) = (Vec::with_capacity(b.len()), 0);
    while i < b.len() {
        let two = (b[i] == b'%')
            .then(|| Some(hex(*b.get(i + 1)?)? << 4 | hex(*b.get(i + 2)?)?))
            .flatten();
        match two {
            Some(v) => {
                o.push(v);
                i += 2;
            }
            None if b[i] == b'+' => o.push(b' '),
            None => o.push(b[i]),
        }
        i += 1;
    }
    String::from_utf8_lossy(&o).trim().to_owned()
}

/// Two numbers at the start of a text, latitude first: "28.6,77.2,17z" and "loc:28.6,77.2".
fn two(s: &str) -> Option<Point> {
    let s = s.trim().trim_start_matches("loc:").trim_start();
    let mut n = s
        .split([',', '~', ' ', '/', ';', '_'])
        .filter(|p| !p.is_empty())
        .map(|p| {
            // "77.2295(India Gate)" and "17z" end where the number ends.
            let p = p.trim();
            let end = p
                .find(|c: char| !c.is_ascii_digit() && !matches!(c, '.' | '-' | '+'))
                .unwrap_or(p.len());
            let rest = &p[end..];
            (rest.is_empty() || rest.starts_with('('))
                .then(|| p[..end].parse::<f64>().ok())
                .flatten()
        });
    let (la, lo) = (n.next()??, n.next()??);
    ok(la, lo)
}

fn ok(la: f64, lo: f64) -> Option<Point> {
    (la.abs() <= 90.0 && lo.abs() <= 180.0 && la.is_finite() && lo.is_finite()).then_some((lo, la))
}

/// Finds a link in a text and reads it. A whole message works too: "I am here https://maps.app.goo.gl/x see you".
pub fn link(text: &str) -> Option<Link> {
    text.split_whitespace()
        .find_map(|w| one(w.trim_matches(|c: char| matches!(c, '<' | '>' | '(' | ')' | '"' | ',' | '.'))))
}

fn one(raw: &str) -> Option<Link> {
    let lower = raw.to_ascii_lowercase();
    if lower.starts_with("geo:") {
        return geo(&raw[4..]);
    }
    let rest = lower
        .find("://")
        .filter(|i| *i < 12)
        .map(|i| &raw[i + 3..])
        .or_else(|| {
            // Without https in front, only for well known names.
            [
                "maps.app.goo.gl/",
                "goo.gl/",
                "maps.google.",
                "www.google.",
                "google.com/maps",
                "maps.apple.com/",
                "osm.org/",
                "www.openstreetmap.org/",
                "openstreetmap.org/",
                "omaps.app/",
                "waze.com/",
                "plus.codes/",
            ]
            .iter()
            .any(|n| lower.starts_with(n))
            .then_some(raw)
        })?;
    let scheme = lower.split("://").next().unwrap_or("");
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let host = rest[..end].to_ascii_lowercase();
    let host = host
        .split('@')
        .next_back()
        .unwrap_or("")
        .split(':')
        .next()
        .unwrap_or("");
    let host = host.trim_start_matches("www.").trim_start_matches("m.");
    let (path_query, fragment) = rest[end..].split_once('#').unwrap_or((&rest[end..], ""));
    let (path, query) = path_query.split_once('?').unwrap_or((path_query, ""));
    let q: Vec<(String, String)> = query
        .split('&')
        .chain(fragment.split('&'))
        .filter_map(|p| p.split_once('='))
        .map(|(k, v)| (k.to_ascii_lowercase(), plain(v)))
        .collect();
    let get = |k: &str| {
        q.iter()
            .find(|p| p.0 == k)
            .map(|p| p.1.as_str())
            .filter(|v| !v.is_empty())
    };
    let point = |keys: &[&str]| keys.iter().find_map(|k| two(get(k)?));
    let words = |keys: &[&str]| keys.iter().find_map(|k| get(k)).map(|w| Link::Words(w.to_owned()));
    let name = |keys: &[&str]| {
        keys.iter()
            .find_map(|k| get(k))
            .filter(|w| two(w).is_none())
            .unwrap_or("")
            .to_owned()
    };
    let is = |h: &str| host == h || host.ends_with(&format!(".{h}"));

    // Those that say nothing without their server.
    if matches!(
        host,
        "maps.app.goo.gl"
            | "goo.gl"
            | "g.co"
            | "share.google"
            | "maps.apple"
            | "bit.ly"
            | "tinyurl.com"
            | "t.co"
            | "g.page"
            | "her.is"
            | "kko.to"
            | "naver.me"
    ) || host == "maps.apple.com" && path.starts_with("/p/")
        || host == "maps.google.com" && query.starts_with("cid=")
    {
        return Some(Link::Short(if lower.contains("://") {
            raw.to_owned()
        } else {
            format!("https://{raw}")
        }));
    }
    if host.starts_with("google.") || host.starts_with("maps.google.") || host.contains(".google.") {
        // A consent page has the real link inside.
        if let Some(inner) = get("continue").or_else(|| get("url")).filter(|u| u.starts_with("http")) {
            return one(inner);
        }
        if !path.starts_with("/maps") && !host.starts_with("maps.") {
            return None;
        }
        return google(path, &rest[end..], &q);
    }
    if is("apple.com") && host.starts_with("maps") {
        if let Some(p) = point(&["coordinate", "ll", "q", "daddr", "address"]) {
            return Some(Link::At(p, name(&["name", "q", "address"])));
        }
        return words(&["q", "address", "daddr", "name"])
            .or_else(|| Some(Link::At(point(&["center", "sll", "near"])?, String::new())));
    }
    if is("openstreetmap.org") || host == "osm.org" || is("openstreetmap.de") {
        return osm(path, fragment, &q);
    }
    if matches!(host, "omaps.app" | "ge0.me" | "comaps.at") || matches!(scheme, "om" | "ge0" | "cm") && !host.is_empty()
    {
        let own = matches!(scheme, "om" | "ge0" | "cm");
        let mut parts = if own { rest } else { path }
            .split(['/', '?'])
            .filter(|p| !p.is_empty());
        let code = parts.next()?;
        if let Some(p) = point(&["ll"]) {
            return Some(Link::At(p, name(&["n"])));
        }
        return Some(Link::At(
            ge0(code)?,
            parts.next().map(|n| plain(n).replace('_', " ")).unwrap_or_default(),
        ));
    }
    if is("waze.com") || scheme == "waze" {
        if let Some(p) = point(&["ll", "latlng"]).or_else(|| two(get("to")?.trim_start_matches("ll."))) {
            return Some(Link::At(p, name(&["q"])));
        }
        if let Some(h) = path.strip_prefix("/ul/h").or(get("h")) {
            return decode_geohash(h).map(|p| Link::At(p, String::new()));
        }
        return words(&["q"]);
    }
    if is("bing.com") {
        if let Some(sp) = get("sp").and_then(|s| s.strip_prefix("point.")) {
            let label = sp.splitn(3, '_').nth(2).unwrap_or("").split('_').next().unwrap_or("");
            return Some(Link::At(two(sp)?, label.to_owned()));
        }
        return words(&["where1", "q"]).or_else(|| Some(Link::At(point(&["cp"])?, String::new())));
    }
    if is("here.com") {
        if let Some(p) = path
            .split("/l/")
            .nth(1)
            .or_else(|| path.split("/r/").nth(1))
            .and_then(two)
        {
            return Some(Link::At(p, name(&["title", "q"])));
        }
        return Some(Link::At(point(&["map"])?, String::new()));
    }
    if host.starts_with("yandex.") || host.contains(".yandex.") {
        // Yandex writes longitude first.
        let turned = |k: &str| {
            two(get(k)?.split('~').next()?).map(|(a, b)| (b, a)).or_else(|| {
                let v = get(k)?;
                let mut n = v.split(',').map(|p| p.parse::<f64>());
                let (lo, la) = (n.next()?.ok()?, n.next()?.ok()?);
                ok(la, lo)
            })
        };
        let whatshere = get("whatshere[point]").and_then(|_| turned("whatshere[point]"));
        if let Some(p) = whatshere.or_else(|| turned("pt")) {
            return Some(Link::At(p, String::new()));
        }
        return words(&["text"]).or_else(|| Some(Link::At(turned("ll")?, String::new())));
    }
    if is("osmand.net") {
        let both = || ok(get("lat")?.parse().ok()?, get("lon")?.parse().ok()?);
        return point(&["pin", "finish"])
            .or_else(both)
            .map(|p| Link::At(p, name(&["name"])));
    }
    if host == "plus.codes" {
        let code = plain(&path[1..].replace('+', "%2B"));
        return read(&code, (0.0, 0.0)).map(|p| Link::At(p, String::new()));
    }
    if is("mapy.cz") || is("mapy.com") {
        let v = |k: &str| get(k)?.parse::<f64>().ok();
        return ok(v("y")?, v("x")?).map(|p| Link::At(p, String::new()));
    }
    // Any other site with a plain pair of numbers for a place.
    let pair = |a: &str, b: &str| ok(get(a)?.parse().ok()?, get(b)?.parse().ok()?);
    pair("mlat", "mlon")
        .or_else(|| pair("lat", "lon"))
        .or_else(|| pair("lat", "lng"))
        .or_else(|| pair("latitude", "longitude"))
        .or_else(|| point(&["ll", "latlng", "coordinates"]))
        .map(|p| Link::At(p, name(&["name", "title", "q"])))
}

fn google(path: &str, whole: &str, q: &[(String, String)]) -> Option<Link> {
    let get = |k: &str| {
        q.iter()
            .find(|p| p.0 == k)
            .map(|p| p.1.as_str())
            .filter(|v| !v.is_empty())
    };
    // The pin of the place itself is better than the middle of the map. The last one is the place that is open.
    let pin = || {
        let whole = plain(&whole.replace('+', "%2B"));
        let at = whole.rfind("!3d")?;
        let rest = &whole[at + 3..];
        let (la, rest) = rest.split_once("!4d")?;
        let lo: String = rest
            .chars()
            .take_while(|c| c.is_ascii_digit() || matches!(c, '.' | '-'))
            .collect();
        ok(la.parse().ok()?, lo.parse().ok()?)
    };
    let parts: Vec<String> = path.split('/').filter(|p| !p.is_empty()).map(plain).collect();
    let after = |w: &str| {
        parts
            .iter()
            .position(|p| p == w)
            .and_then(|i| parts.get(i + 1))
            .filter(|p| !p.starts_with('@'))
    };
    let place = after("place").cloned().unwrap_or_default();
    let label = if two(&place).is_some() || read(&place, (0.0, 0.0)).is_some() {
        String::new()
    } else {
        place.clone()
    };
    if let Some(p) = pin() {
        return Some(Link::At(p, label));
    }
    if let Some(p) = read(&place, (0.0, 0.0)) {
        return Some(Link::At(p, label));
    }
    for k in [
        "q",
        "query",
        "destination",
        "daddr",
        "ll",
        "center",
        "viewpoint",
        "cbll",
        "sll",
    ] {
        let Some(v) = get(k) else { continue };
        if let Some(p) = two(v).or_else(|| read(v, (0.0, 0.0)).filter(|_| v.contains('+') || v.contains('°'))) {
            // "28.6,77.2(India Gate)"
            let name = v
                .split_once('(')
                .map(|n| n.1.trim_end_matches(')').to_owned())
                .unwrap_or_default();
            return Some(Link::At(p, name));
        }
        if matches!(k, "q" | "query" | "destination" | "daddr") {
            return Some(Link::Words(v.to_owned()));
        }
    }
    // Directions: the last stop is where it leads.
    if let Some(i) = parts.iter().position(|p| p == "dir") {
        let to = parts[i + 1..]
            .iter()
            .rfind(|p| !p.starts_with(['@', 'd', '!']) || p.contains(' ') || p.contains(','));
        if let Some(to) = to.filter(|t| !t.starts_with('@') && !t.starts_with("data=")) {
            return Some(two(to).map_or_else(|| Link::Words(to.clone()), |p| Link::At(p, String::new())));
        }
    }
    let middle = parts.iter().find_map(|p| two(p.strip_prefix('@')?));
    if let Some(s) = after("search") {
        if let Some(p) = two(s) {
            return Some(Link::At(p, String::new()));
        }
        return Some(Link::Words(s.clone()));
    }
    match middle {
        Some(p) => Some(Link::At(p, label)),
        None if !label.is_empty() => Some(Link::Words(label)),
        None => None,
    }
}

fn osm(path: &str, fragment: &str, q: &[(String, String)]) -> Option<Link> {
    let get = |k: &str| q.iter().find(|p| p.0 == k).map(|p| p.1.as_str());
    let n = |k: &str| get(k)?.parse::<f64>().ok();
    if let (Some(la), Some(lo)) = (n("mlat"), n("mlon")) {
        return ok(la, lo).map(|p| Link::At(p, String::new()));
    }
    let mut parts = path.split('/').filter(|p| !p.is_empty());
    match parts.next() {
        Some("go") => return go(parts.next()?).map(|p| Link::At(p, String::new())),
        Some(t @ ("node" | "way" | "relation")) => {
            let id: u64 = parts.next()?.parse().ok()?;
            return Some(Link::Thing(crate::search::place::osm_id(t.chars().next()?, id)));
        }
        Some("search") if get("query").is_some() => {
            let w = get("query")?;
            return Some(two(w).map_or_else(|| Link::Words(w.to_owned()), |p| Link::At(p, String::new())));
        }
        Some("directions") => {
            if let Some(p) = get("route")
                .and_then(|r| two(r.split(';').next_back()?))
                .or_else(|| two(get("to")?))
            {
                return Some(Link::At(p, String::new()));
            }
        }
        _ => {}
    }
    // #map=17/28.61290/77.22950
    let map = fragment.split('&').find_map(|p| p.strip_prefix("map="))?;
    let mut n = map.split('/').skip(1).map(|p| p.parse::<f64>());
    ok(n.next()?.ok()?, n.next()?.ok()?).map(|p| Link::At(p, String::new()))
}

/// The short links of OpenStreetMap can be read without its server.
fn go(code: &str) -> Option<Point> {
    const L: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_@";
    let (mut x, mut y, mut z) = (0u64, 0u64, 0u32);
    for c in code.bytes() {
        let c = if c == b'~' { b'@' } else { c };
        if matches!(c, b'-' | b'=') {
            continue;
        }
        let t = L.iter().position(|l| *l == c)?;
        for b in [5, 3, 1] {
            x = x << 1 | (t >> b & 1) as u64;
            y = y << 1 | (t >> (b - 1) & 1) as u64;
        }
        z += 3;
        if z > 30 {
            break;
        }
    }
    if z < 6 {
        return None;
    }
    let all = (1u64 << z) as f64;
    ok(
        (y as f64 + 0.5) / all * 180.0 - 90.0,
        (x as f64 + 0.5) / all * 360.0 - 180.0,
    )
}

/// The short codes of Organic Maps and Maps.me.
fn ge0(code: &str) -> Option<Point> {
    const L: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let code = code.as_bytes();
    // The first sign is the zoom.
    let signs = code.get(1..code.len().min(10)).filter(|s| s.len() >= 4)?;
    let (mut la, mut lo, mut shift) = (0u64, 0u64, 30u32);
    for c in signs {
        let v = L.iter().position(|l| l == c)? as u64;
        shift -= 3;
        la |= ((v >> 5 & 1) << 2 | (v >> 3 & 1) << 1 | v >> 1 & 1) << shift;
        lo |= ((v >> 4 & 1) << 2 | (v >> 2 & 1) << 1 | v & 1) << shift;
    }
    if shift > 0 {
        la += 1 << (shift - 1);
        lo += 1 << (shift - 1);
    }
    ok(
        la as f64 / ((1u64 << 30) - 1) as f64 * 180.0 - 90.0,
        lo as f64 / (1u64 << 30) as f64 * 360.0 - 180.0,
    )
}

/// `geo:28.6129,77.2295?q=28.6129,77.2295(India Gate)&z=17`, `geo:0,0?q=Janpath 12`
fn geo(rest: &str) -> Option<Link> {
    let (at, query) = rest.split_once('?').unwrap_or((rest, ""));
    let q = query
        .split('&')
        .find_map(|p| p.strip_prefix("q="))
        .map(plain)
        .filter(|q| !q.is_empty());
    let point = two(at.split(';').next()?);
    if let Some(q) = q {
        let (words, label) = q
            .split_once('(')
            .map_or((q.as_str(), ""), |(a, b)| (a, b.trim_end_matches(')')));
        if let Some(p) = two(words) {
            return Some(Link::At(p, label.trim().to_owned()));
        }
        return match point.filter(|p| *p != (0.0, 0.0)) {
            Some(p) => Some(Link::At(
                p,
                if words.is_empty() {
                    label.to_owned()
                } else {
                    words.trim().to_owned()
                },
            )),
            None => Some(Link::Words(words.trim().to_owned())),
        };
    }
    point.map(|p| Link::At(p, String::new()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::metres;

    const GATE: Point = (77.2295, 28.6129);

    #[test]
    fn links_that_hold_the_point() {
        for (l, name) in [
            // Google Maps
            ("https://www.google.com/maps/place/India+Gate/@28.61,77.22,17z/data=!3m1!4b1!4m6!3m5!1s0x390ce2daa9eb4d0b:0x717971125923e5d!8m2!3d28.6129!4d77.2295!16zL20vMDJ0NjQ0?entry=ttu", "India Gate"),
            ("https://www.google.com/maps/@28.6129,77.2295,17z", ""),
            ("https://www.google.co.in/maps/@28.6129,77.2295,15.5z?hl=hi", ""),
            ("https://maps.google.com/?q=28.6129,77.2295", ""),
            ("https://maps.google.com/maps?q=28.6129%2C77.2295&z=17&hl=en", ""),
            ("http://maps.google.com/maps?q=loc:28.6129,77.2295(India+Gate)", "India Gate"),
            ("https://www.google.com/maps/search/?api=1&query=28.6129%2C77.2295", ""),
            ("https://www.google.com/maps/dir/?api=1&destination=28.6129,77.2295&travelmode=walking", ""),
            ("https://www.google.com/maps/dir/28.6315,77.2167/28.6129,77.2295/", ""),
            ("https://www.google.com/maps/search/28.6129,+77.2295?entry=tts", ""),
            ("https://www.google.com/maps/place/28%C2%B036'46.4%22N+77%C2%B013'46.2%22E/@28.61,77.22,17z", ""),
            ("https://maps.google.com/?ll=28.6129,77.2295&z=14", ""),
            ("https://consent.google.com/m?continue=https://www.google.com/maps/@28.6129,77.2295,17z&gl=DE", ""),
            // Apple Maps
            ("https://maps.apple.com/?ll=28.6129,77.2295&q=India%20Gate", "India Gate"),
            ("https://maps.apple.com/?q=28.6129,77.2295", ""),
            ("http://maps.apple.com/?daddr=28.6129,77.2295&dirflg=w", ""),
            ("https://maps.apple.com/place?coordinate=28.6129,77.2295&name=India%20Gate", "India Gate"),
            // OpenStreetMap
            ("https://www.openstreetmap.org/?mlat=28.6129&mlon=77.2295#map=17/28.6129/77.2295", ""),
            ("https://www.openstreetmap.org/#map=17/28.6129/77.2295&layers=T", ""),
            ("https://www.openstreetmap.org/directions?engine=osrm_car&route=28.63,77.21;28.6129,77.2295", ""),
            // WhatsApp sends a link of Google Maps, with words around it
            ("Location: https://maps.google.com/maps?q=28.612900,77.229500&z=17&hl=en", ""),
            // geo:
            ("geo:28.6129,77.2295", ""),
            ("geo:28.6129,77.2295;u=35", ""),
            ("geo:28.6129,77.2295?z=17", ""),
            ("geo:0,0?q=28.6129,77.2295(India+Gate)", "India Gate"),
            ("geo:28.6129,77.2295?q=India%20Gate", "India Gate"),
            // Others
            ("https://waze.com/ul?ll=28.6129,77.2295&navigate=yes", ""),
            ("https://www.waze.com/live-map/directions?to=ll.28.6129%2C77.2295", ""),
            ("https://bing.com/maps/default.aspx?cp=28.6129~77.2295&lvl=16", ""),
            ("https://bing.com/maps/?sp=point.28.6129_77.2295_India%20Gate", "India Gate"),
            ("https://share.here.com/l/28.6129,77.2295,India%20Gate?p=yes", ""),
            ("https://wego.here.com/?map=28.6129,77.2295,15,normal", ""),
            ("https://yandex.com/maps/?ll=77.2295%2C28.6129&z=16", ""),
            ("https://yandex.ru/maps/?pt=77.2295,28.6129&z=16", ""),
            ("https://osmand.net/map?pin=28.6129,77.2295#16/28.6/77.2", ""),
            ("https://osmand.net/go?lat=28.6129&lon=77.2295&z=16", ""),
            ("https://example.org/show?lat=28.6129&lon=77.2295", ""),
            ("om://map?v=1&ll=28.6129,77.2295&n=India%20Gate", "India Gate"),
        ] {
            match link(l) {
                Some(Link::At(p, n)) => {
                    assert!(metres(p, GATE) < 5.0, "{l} {p:?}");
                    assert_eq!(n, name, "{l}");
                }
                o => panic!("{l} {o:?}"),
            }
        }
    }

    #[test]
    fn links_with_words() {
        for (l, w) in [
            (
                "https://www.google.com/maps/search/?api=1&query=India+Gate+New+Delhi",
                "India Gate New Delhi",
            ),
            (
                "https://www.google.com/maps/dir//India+Gate,+New+Delhi",
                "India Gate, New Delhi",
            ),
            ("https://maps.google.com/?q=India+Gate", "India Gate"),
            ("https://www.google.com/maps/place/India+Gate", "India Gate"),
            (
                "https://maps.apple.com/?address=12%20Janpath,%20New%20Delhi",
                "12 Janpath, New Delhi",
            ),
            ("geo:0,0?q=12+Janpath", "12 Janpath"),
            ("https://www.openstreetmap.org/search?query=india%20gate", "india gate"),
        ] {
            assert_eq!(link(l), Some(Link::Words(w.into())), "{l}");
        }
    }

    #[test]
    fn short_links_need_opening_once() {
        for l in [
            "https://maps.app.goo.gl/AbC123xyz",
            "https://goo.gl/maps/xyz",
            "https://maps.apple.com/p/abcdef",
            "https://maps.apple/p/x",
            "https://g.co/kgs/abc",
        ] {
            assert_eq!(link(l), Some(Link::Short(l.into())), "{l}");
        }
        assert_eq!(
            link("maps.app.goo.gl/AbC"),
            Some(Link::Short("https://maps.app.goo.gl/AbC".into()))
        );
        assert_eq!(
            link("I am here: https://maps.app.goo.gl/AbC."),
            Some(Link::Short("https://maps.app.goo.gl/AbC".into()))
        );
    }

    #[test]
    fn short_links_that_can_be_read_here() {
        // From the wiki of OpenStreetMap: 51.510772, 0.054931 at zoom 16 is 0EEQjE--.
        let Some(Link::At(p, _)) = link("https://osm.org/go/0EEQjE--") else {
            panic!()
        };
        assert!(metres(p, (0.0549, 51.5108)) < 400.0, "{p:?}");
        let Some(Link::At(p, n)) = link("https://omaps.app/o4B4pYZsRs/Zoo_Zürich") else {
            panic!()
        };
        // From the tests of ge0: o4B4pYZsRs is 47.38479, 8.56999 or close to it.
        assert!(metres(p, (8.574, 47.385)) < 1_500.0 && n == "Zoo Zürich", "{p:?} {n}");
        assert_eq!(
            link("https://www.openstreetmap.org/node/561299050"),
            Some(Link::Thing(1 << 44 | 561299050))
        );
        assert_eq!(
            link("https://www.openstreetmap.org/way/99"),
            Some(Link::Thing(2 << 44 | 99))
        );
        let h = crate::codes::geohash(GATE, 9);
        let Some(Link::At(p, _)) = link(&format!("https://waze.com/ul/h{h}")) else {
            panic!()
        };
        assert!(metres(p, GATE) < 5.0);
        let Some(Link::At(p, _)) = link(&format!(
            "https://plus.codes/{}",
            crate::codes::write(GATE, crate::codes::Form::Plus)
        )) else {
            panic!()
        };
        assert!(metres(p, GATE) < 11.0);
    }

    #[test]
    fn other_links_are_nothing() {
        for l in [
            "https://www.google.com/search?q=india+gate",
            "https://example.org/",
            "hello world",
            "https://",
            "://",
            "geo:",
            "geo:abc",
            "https://en.wikipedia.org/wiki/India_Gate",
            "geo:91,200",
        ] {
            assert_eq!(link(l), None, "{l}");
        }
    }

    #[test]
    fn nonsense_never_crashes() {
        let mut r = crate::testing::Dice(2);
        let signs: Vec<char> = "abc0159.,-+%!@/?&=#:()~_ é3d4d".chars().collect();
        for _ in 0..40_000 {
            let t: String = (0..r.below(40))
                .map(|_| signs[r.below(signs.len() as u64) as usize])
                .collect();
            for h in [
                "https://www.google.com/maps/",
                "https://osm.org/go/",
                "https://omaps.app/",
                "geo:",
                "https://maps.apple.com/?",
                "https://bing.com/maps?sp=point.",
                "https://yandex.ru/maps/?ll=",
            ] {
                let _ = link(&format!("{h}{t}"));
            }
        }
    }
}
