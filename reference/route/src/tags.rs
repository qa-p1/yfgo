//! What the numbers in a route file mean: `highway=residential`, `maxspeed=50` and so on.
use std::collections::HashMap;

/// One street's tags: (number of the key, number of the value). A value from 1000 up is (value - 1000) / 100.
pub type Tags = Vec<(u16, u32)>;

pub struct Words {
    keys: Vec<(String, Vec<String>)>,
    by_name: HashMap<String, u16>,
}

impl Words {
    /// The word list for streets that comes with BRouter's files. Its version must be the one in the file.
    pub fn streets() -> Self {
        let text = include_str!("lookups.dat");
        let mut w = Words {
            keys: vec![(
                "reversedirection".into(),
                vec![String::new(), "unknown".into(), "yes".into()],
            )],
            by_name: HashMap::new(),
        };
        let mut on = false;
        for line in text.lines() {
            if let Some(c) = line.strip_prefix("---context:") {
                on = c.trim() == "way";
            }
            let Some((key, rest)) = line
                .split_once(';')
                .filter(|_| on && !line.starts_with('#'))
            else {
                continue;
            };
            // "highway;0000360177 road yes": how often, the value, other names of it.
            let Some(value) = rest.split_whitespace().nth(1) else {
                continue;
            };
            let i = match w.by_name.get(key) {
                Some(&i) => i as usize,
                None => {
                    w.keys
                        .push((key.to_string(), vec![String::new(), "unknown".into()]));
                    w.by_name.insert(key.to_string(), w.keys.len() as u16 - 1);
                    w.keys.len() - 1
                }
            };
            w.keys[i].1.push(value.to_string());
        }
        w
    }

    pub const VERSION: u64 = 11;

    pub fn key(&self, name: &str) -> u16 {
        self.by_name.get(name).copied().unwrap_or(u16::MAX)
    }

    pub fn get<'a>(&'a self, tags: &Tags, key: &str) -> Option<&'a str> {
        let k = self.key(key);
        let v = tags.iter().find(|t| t.0 == k)?.1;
        self.keys[k as usize]
            .1
            .get(v as usize)
            .map(String::as_str)
            .filter(|v| !v.is_empty())
    }

    pub fn show(&self, tags: &Tags) -> String {
        tags.iter()
            .map(|&(k, v)| {
                let (name, values) = self
                    .keys
                    .get(k as usize)
                    .map(|k| (k.0.as_str(), k.1.as_slice()))
                    .unwrap_or(("?", &[]));
                if v >= 1000 {
                    format!("{name}={}", (v - 1000) as f32 / 100.0)
                } else {
                    format!(
                        "{name}={}",
                        values.get(v as usize).map(String::as_str).unwrap_or("?")
                    )
                }
            })
            .collect::<Vec<_>>()
            .join(" ")
    }
}

/// The stored number is rotated so that common values are short.
pub fn value(stored: u32) -> u32 {
    match stored {
        7 => 1,
        d if d < 7 => d + 2,
        d => d + 1,
    }
}
