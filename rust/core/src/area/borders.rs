//! Countries and states with their borders, to save one of them or to colour it on the map.
//!
//! `assets/borders.zst` was made on 24 December 2026 from Overture's divisions (from OpenStreetMap, ODbL), with borders
//! right to about one kilometre. A piece of land that two countries claim is in both, so nobody misses a part of a map.
use crate::area::format::{broken, varint};
use crate::area::Shape;
use crate::{Bounds, Point, Result};
use std::io::Read;

pub struct Land {
    /// `IN`, or `IN-DL` for a state.
    pub code: String,
    /// The country of a state. Empty for a country.
    pub country: String,
    /// In its own language.
    pub name: String,
    pub names: Vec<(String, String)>,
    pub rings: Vec<Vec<Point>>,
}

impl Land {
    pub fn name_in(&self, language: &str) -> &str {
        let find = |l: &str| self.names.iter().find(|n| n.0 == l).map(|n| n.1.as_str());
        let short = language.split(['-', '_']).next().unwrap_or("en");
        find(short).or_else(|| find("en")).unwrap_or(&self.name)
    }

    pub fn shape(&self) -> Shape {
        Shape::Borders {
            rings: self.rings.clone(),
        }
    }

    /// Square kilometres, quickly.
    pub fn km2(&self) -> f64 {
        let all: Vec<f64> = self.rings.iter().map(|r| crate::geo::area(r) / 1e6).collect();
        let Some(big) = (0..all.len()).max_by(|a, b| all[*a].total_cmp(&all[*b])) else {
            return 0.0;
        };
        let main = &self.rings[big];
        let in_main = |p: Point| {
            let edges = main.iter().zip(main.iter().cycle().skip(1));
            edges
                .filter(|(a, b)| (a.1 > p.1) != (b.1 > p.1) && p.0 < a.0 + (p.1 - a.1) / (b.1 - a.1) * (b.0 - a.0))
                .count()
                % 2
                == 1
        };
        // What lies inside the largest piece of land is a hole in it, such as Lesotho.
        let hole = |i: usize| i != big && self.rings[i].first().is_some_and(|p| in_main(*p));
        (0..all.len()).map(|i| if hole(i) { -all[i] } else { all[i] }).sum()
    }

    pub fn bounds(&self) -> Option<Bounds> {
        self.shape().bounds()
    }
}

pub struct Lands {
    list: Vec<Land>,
}

/// Steps in one degree.
const FINE: f64 = 2000.0;

impl Lands {
    pub fn read(packed: &[u8]) -> Result<Self> {
        let mut b = vec![];
        zstd::Decoder::new(packed)
            .and_then(|d| d.take(64 << 20).read_to_end(&mut b))
            .map_err(|e| broken(&format!("the borders: {e}")))?;
        let b = b.as_slice();
        if b.get(..4) != Some(b"YFBR") || b.get(4) != Some(&1) {
            return Err(broken("these are no borders"));
        }
        let mut at = 5;
        fn word(b: &[u8], at: &mut usize) -> Result<String> {
            let n = varint(b, at)? as usize;
            let w = b
                .get(*at..at.saturating_add(n))
                .ok_or_else(|| broken("the borders end too early"))?;
            *at += n;
            Ok(String::from_utf8_lossy(w).into_owned())
        }
        let step = |at: &mut usize| -> Result<i64> {
            let v = varint(b, at)?;
            Ok((v >> 1) as i64 ^ -((v & 1) as i64))
        };
        let n = varint(b, &mut at)?;
        let mut list = vec![];
        for _ in 0..n {
            let (code, country, name) = (word(b, &mut at)?, word(b, &mut at)?, word(b, &mut at)?);
            let names = (0..varint(b, &mut at)?)
                .map(|_| Ok((word(b, &mut at)?, word(b, &mut at)?)))
                .collect::<Result<_>>()?;
            let mut rings = vec![];
            for _ in 0..varint(b, &mut at)? {
                let (mut x, mut y) = (0i64, 0i64);
                let ring = (0..varint(b, &mut at)?)
                    .map(|_| {
                        x = x.wrapping_add(step(&mut at)?);
                        y = y.wrapping_add(step(&mut at)?);
                        Ok((x as f64 / FINE, y as f64 / FINE))
                    })
                    .collect::<Result<_>>()?;
                rings.push(ring);
            }
            let country = if country == code { String::new() } else { country };
            list.push(Land {
                code,
                country,
                name,
                names,
                rings,
            });
        }
        Ok(Self { list })
    }

    pub fn get(&self, code: &str) -> Option<&Land> {
        self.list.iter().find(|l| l.code == code)
    }

    /// All countries, by their name in a language.
    pub fn countries(&self, language: &str) -> Vec<&Land> {
        self.sorted(language, "")
    }

    /// Countries and states whose name, or a word of it, begins with these letters: the best first, large before small.
    pub fn find(&self, words: &str, language: &str, most: usize) -> Vec<&Land> {
        use crate::search::words::plain;
        let q = plain(words);
        if q.is_empty() {
            return vec![];
        }
        let fits = |name: &str| {
            let n = plain(name);
            match () {
                _ if n == q => Some(0),
                _ if n.starts_with(&q) => Some(1),
                _ if n.split(' ').any(|w| w.starts_with(&q)) => Some(2),
                _ => None,
            }
        };
        let mut out: Vec<(i32, &Land)> = self
            .list
            .iter()
            .filter_map(|l| {
                let f = [fits(l.name_in(language)), fits(l.name_in("en"))];
                // A country before a state that fits as well.
                Some((f.into_iter().flatten().min()? * 2 + !l.country.is_empty() as i32, l))
            })
            .collect();
        out.sort_by(|a, b| a.0.cmp(&b.0).then(b.1.km2().total_cmp(&a.1.km2())));
        out.into_iter().take(most).map(|l| l.1).collect()
    }

    pub fn states(&self, country: &str, language: &str) -> Vec<&Land> {
        if country.is_empty() {
            return vec![];
        }
        self.sorted(language, country)
    }

    fn sorted(&self, language: &str, country: &str) -> Vec<&Land> {
        let mut l: Vec<&Land> = self.list.iter().filter(|l| l.country == country).collect();
        l.sort_by_cached_key(|l| crate::search::words::plain(l.name_in(language)));
        l
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all() -> Lands {
        let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/borders.zst");
        Lands::read(&std::fs::read(p).unwrap()).unwrap()
    }

    #[test]
    fn names_are_found_by_their_beginning() {
        let l = all();
        let first = |w: &str, lang: &str| l.find(w, lang, 5).first().map(|l| l.code.clone()).unwrap_or_default();
        assert_eq!(first("himach", "en"), "IN-HP");
        assert_eq!(first("Nepal", "en"), "NP");
        assert_eq!(first("GEORGIA", "en"), "GE", "the country before the state");
        assert_eq!(first("भारत", "hi"), "IN");
        assert_eq!(first("pradesh", "en").split('-').next(), Some("IN"));
        assert!(l.find("xyzzy", "en", 5).is_empty() && l.find(" ", "en", 5).is_empty());
    }

    #[test]
    fn countries_and_states() {
        let l = all();
        let c = l.countries("en");
        assert!(c.len() > 230, "{}", c.len());
        assert!(c.windows(2).all(|w| w[0].code != w[1].code));
        assert_eq!(l.get("IN").unwrap().name_in("hi"), "भारत");
        assert_eq!(l.get("DE").unwrap().name_in("en"), "Germany");
        assert_eq!(l.states("US", "en").len(), 51);
        assert!(l.states("IN", "en").len() >= 36);
        assert_eq!(l.states("IN", "en")[0].name_in("en"), "Andaman and Nicobar Islands");
        // Square kilometres as in books, within a few percent.
        for (code, km2) in [
            ("IN", 3_166_414.0),
            ("DE", 357_592.0),
            ("CH", 41_285.0),
            ("IN-DL", 1_484.0),
            ("ZA", 1_221_037.0),
            ("US-CO", 269_601.0),
        ] {
            let got = l.get(code).unwrap().shape().km2();
            assert!((l.get(code).unwrap().km2() / got - 1.0).abs() < 0.02, "{code}");
            assert!((got / km2 - 1.0).abs() < 0.035, "{code} {got}");
        }
    }

    #[test]
    fn points_are_in_their_country() {
        let l = all();
        for (code, p) in [
            ("IN", (77.2, 28.6)),
            ("IN", (74.8, 34.08)),
            ("IN-RJ", (75.79, 26.91)),
            ("FR", (2.35, 48.85)),
            ("FJ", (178.4, -18.0)),
            ("FJ", (-179.9, -16.8)),
            ("RU", (-175.0, 66.5)),
            ("PS", (35.2, 31.9)),
        ] {
            assert!(l.get(code).unwrap().shape().has(p), "{code} {p:?}");
        }
        assert!(!l.get("IN").unwrap().shape().has((67.0, 24.86)));
        // Lesotho lies inside South Africa and is no part of it.
        assert!(!l.get("ZA").unwrap().shape().has((28.3, -29.6)));
    }

    #[test]
    fn damaged_borders_are_an_error() {
        assert!(Lands::read(b"").is_err());
        assert!(Lands::read(b"YFBR").is_err());
        assert!(Lands::read(&zstd::encode_all(&b"YFBR\x01\x05\x02IN"[..], 1).unwrap()).is_err());
    }
}
