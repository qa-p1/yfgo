//! Makes small worlds of streets for tests, as real `.rd5` files.
use crate::route::file::{write_file, Cell, Crossing, Spot, Street, Turn, NO_HEIGHT, NO_TAGS};
use crate::route::tags::{Tags, Words};
use crate::Point;
use std::collections::HashMap;
use std::path::{Path, PathBuf};

type Word = (&'static str, &'static str);

#[derive(Default)]
pub struct Town {
    cells: HashMap<(i32, i32), Cell>,
    tags: HashMap<((i32, i32), Tags), u32>,
    nodes: HashMap<Spot, (i16, Vec<Word>)>,
    made: std::collections::HashSet<Spot>,
}

const SIZE: i32 = 12_500;

fn home(s: Spot) -> (i32, i32) {
    (s.x / SIZE, s.y / SIZE)
}

impl Town {
    /// What stands at a crossing. Must be said before the streets that touch it.
    pub fn node(&mut self, at: Point, metres: f64, tags: &[(&'static str, &'static str)]) {
        self.nodes.insert(Spot::of(at), ((metres * 4.0) as i16, tags.to_vec()));
    }

    fn crossing(&mut self, s: Spot) {
        if !self.made.insert(s) {
            return;
        }
        let (height, words) = self.nodes.get(&s).cloned().unwrap_or((NO_HEIGHT, vec![]));
        let c = self.cells.entry(home(s)).or_default();
        let t = Words::crossings().tags(&words);
        let tags = if t.is_empty() {
            NO_TAGS
        } else if let Some(i) = c.node_tags.iter().position(|x| *x == t) {
            i as u32
        } else {
            c.node_tags.push(t);
            c.node_tags.len() as u32 - 1
        };
        c.crossings.push(Crossing { at: s, height, tags });
    }

    /// A street from its first to its last point. Points between are only bends.
    pub fn street(&mut self, line: &[Point], words: &[(&str, &str)]) {
        let l: Vec<Spot> = line.iter().map(|&p| Spot::of(p)).collect();
        let (a, b) = (l[0], l[l.len() - 1]);
        self.crossing(a);
        self.crossing(b);
        let t = Words::streets().tags(words);
        assert_eq!(t.len(), words.len(), "{words:?}");
        let h = home(a);
        let c = self.cells.entry(h).or_default();
        let tags = *self.tags.entry((h, t.clone())).or_insert_with(|| {
            c.tags.push(t);
            c.tags.len() as u32 - 1
        });
        let first = c.bends.len();
        c.bends.extend(l[1..l.len() - 1].iter().map(|&p| (p, NO_HEIGHT)));
        let bends = first..c.bends.len();
        c.streets.push(Street { a, b, tags, bends });
        if home(b) != h {
            self.cells.entry(home(b)).or_default().elsewhere.push((b, a));
        }
    }

    pub fn no_turn(&mut self, at: Point, from: Point, to: Point) {
        let t = Turn {
            only: false,
            not_for_bikes: false,
            not_for_cars: false,
            from: Spot::of(from),
            to: Spot::of(to),
        };
        self.cells
            .entry(home(Spot::of(at)))
            .or_default()
            .turns
            .push((Spot::of(at), t));
    }

    pub fn write(&self, dir: &Path) {
        std::fs::create_dir_all(dir).unwrap();
        let mut files: Vec<(i32, i32)> = self.cells.keys().map(|c| (c.0 / 400 * 5, c.1 / 400 * 5)).collect();
        files.sort_unstable();
        files.dedup();
        for f in files {
            self.write_some(dir, f);
        }
    }

    /// Only the file with this corner, counted in degrees from 180 west and 90 south.
    pub fn write_some(&self, dir: &Path, f: (i32, i32)) {
        std::fs::create_dir_all(dir).unwrap();
        {
            let corner = Spot {
                x: f.0 * 1_000_000,
                y: f.1 * 1_000_000,
            };
            let name = crate::route::file::RouteFile::name(corner);
            std::fs::write(dir.join(name), write_file(&self.cells, f, 80)).unwrap();
        }
    }
}

/// A folder that goes away with the test.
pub struct Folder(pub PathBuf);

impl Folder {
    pub fn new(name: &str) -> Self {
        let p = std::env::temp_dir().join(format!("yfgo-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        Self(p)
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}
