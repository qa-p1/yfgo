//! What the numbers in a route file mean: `highway=residential`, `maxspeed=50` and so on.
use std::collections::HashMap;
use std::sync::OnceLock;

/// One street's tags: (number of the key, number of the value). A value from 1000 up is (value - 1000) / 100.
pub type Tags = Vec<(u16, u32)>;

pub struct Words {
    keys: Vec<(String, Vec<String>)>,
    by_name: HashMap<String, u16>,
}

impl Words {
    pub const VERSION: u64 = 11;

    /// The word list for streets that comes with BRouter's files. Its version must be the one in the file.
    pub fn streets() -> &'static Self {
        static W: OnceLock<Words> = OnceLock::new();
        W.get_or_init(|| Self::read("way", "reversedirection"))
    }

    /// The same for crossings and other points on a street.
    pub fn crossings() -> &'static Self {
        static W: OnceLock<Words> = OnceLock::new();
        W.get_or_init(|| Self::read("node", "nodeaccessgranted"))
    }

    fn read(part: &str, first: &str) -> Self {
        let text = include_str!("lookups.dat");
        let mut w = Words {
            keys: vec![(first.into(), vec![String::new(), "unknown".into(), "yes".into()])],
            by_name: HashMap::new(),
        };
        let mut on = false;
        for line in text.lines() {
            if let Some(c) = line.strip_prefix("---context:") {
                on = c.trim() == part;
            }
            let Some((key, rest)) = line.split_once(';').filter(|_| on && !line.starts_with('#')) else {
                continue;
            };
            // "highway;0000360177 road yes": how often, the value, other names of it.
            let Some(value) = rest.split_whitespace().nth(1) else {
                continue;
            };
            let i = match w.by_name.get(key) {
                Some(&i) => i as usize,
                None => {
                    w.keys.push((key.to_string(), vec![String::new(), "unknown".into()]));
                    w.by_name.insert(key.to_string(), w.keys.len() as u16 - 1);
                    w.keys.len() - 1
                }
            };
            w.keys[i].1.push(value.to_string());
        }
        w
    }

    pub fn key(&self, name: &str) -> u16 {
        self.by_name.get(name).copied().unwrap_or(u16::MAX)
    }

    pub fn get<'a>(&'a self, tags: &[(u16, u32)], key: &str) -> Option<&'a str> {
        let k = self.key(key);
        let v = tags.iter().find(|t| t.0 == k)?.1;
        self.keys
            .get(k as usize)?
            .1
            .get(v as usize)
            .map(String::as_str)
            .filter(|v| !v.is_empty())
    }

    /// The numbers for words, in the order the files need. Words that are not in the list are left out.
    pub fn tags(&self, words: &[(&str, &str)]) -> Tags {
        let mut t: Tags = words
            .iter()
            .filter_map(|(k, v)| {
                let k = self.key(k);
                let v = self.keys.get(k as usize)?.1.iter().position(|x| x == v)?;
                Some((k, v as u32))
            })
            .collect();
        t.sort_unstable();
        t.dedup_by_key(|t| t.0);
        t
    }

    pub fn show(&self, tags: &[(u16, u32)]) -> String {
        let one = |&(k, v): &(u16, u32)| {
            let empty = (String::from("?"), vec![]);
            let (name, values) = self.keys.get(k as usize).unwrap_or(&empty);
            if v >= 1000 {
                format!("{name}={}", (v - 1000) as f32 / 100.0)
            } else {
                format!("{name}={}", values.get(v as usize).map(String::as_str).unwrap_or("?"))
            }
        };
        tags.iter().map(one).collect::<Vec<_>>().join(" ")
    }
}

/// The stored number is rotated so that common values are short.
pub fn value(stored: u32) -> u32 {
    match stored {
        7 => 1,
        d if d < 7 => d + 2,
        d => d.saturating_add(1),
    }
}

/// The other way around.
pub fn stored(value: u32) -> u32 {
    match value {
        0 | 1 => 7,
        v if v < 9 => v - 2,
        v => v - 1,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stored_numbers_go_both_ways() {
        (1..2000).for_each(|v| assert_eq!(value(stored(v)), v));
        (0..2000).for_each(|v| assert_eq!(stored(value(v)), v));
    }

    #[test]
    fn words_become_numbers_and_words_again() {
        let w = Words::streets();
        let t = w.tags(&[("maxspeed", "60"), ("highway", "primary"), ("nothing", "x")]);
        assert_eq!(t.len(), 2);
        assert_eq!(w.get(&t, "highway"), Some("primary"));
        assert_eq!(w.get(&t, "maxspeed"), Some("60"));
        let c = Words::crossings();
        assert_eq!(
            c.get(&c.tags(&[("highway", "traffic_signals")]), "highway"),
            Some("traffic_signals")
        );
    }
}
