//! One route file: 5 by 5 degrees of the world, cut into small cells that are read one at a time.
use crate::bits::Bits;
use crate::tags::{value, Tags};
use std::fs::File;
use std::io::{Error, ErrorKind, Read, Result, Seek, SeekFrom};
use std::path::Path;
use std::rc::Rc;

/// A point as the files keep it: millionths of a degree, counted from 180 west and 90 south.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, PartialOrd, Ord)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

impl Point {
    pub fn new(lon: f64, lat: f64) -> Self {
        Self {
            x: ((lon + 180.0) * 1e6).round() as i32,
            y: ((lat + 90.0) * 1e6).round() as i32,
        }
    }
    pub fn lon(self) -> f64 {
        self.x as f64 / 1e6 - 180.0
    }
    pub fn lat(self) -> f64 {
        self.y as f64 / 1e6 - 90.0
    }
    pub fn metres_to(self, o: Point) -> f64 {
        let c = (self.lat().to_radians() + o.lat().to_radians()) / 2.0;
        ((self.x - o.x) as f64 * 0.111_320 * c.cos()).hypot((self.y - o.y) as f64 * 0.110_574)
    }
}

/// "You may not turn from `from` to `to` here", or with `only`: "you must".
#[derive(Clone, Debug)]
pub struct Turn {
    pub only: bool,
    pub not_for_bikes: bool,
    pub not_for_cars: bool,
    pub from: Point,
    pub to: Point,
}

/// What the files say where the height is not known.
pub const NO_HEIGHT: i32 = i16::MIN as i32;

#[derive(Debug)]
pub struct Street {
    pub a: Point,
    pub b: Point,
    pub tags: Rc<Tags>,
    /// The bends between `a` and `b`, with the height in quarter metres. [`NO_HEIGHT`] where none is known.
    pub bends: Vec<(Point, i32)>,
    pub height_a: i32,
}

#[derive(Default, Debug)]
pub struct Cell {
    pub streets: Vec<Street>,
    /// (crossing, the crossing in another cell where the street is kept)
    pub elsewhere: Vec<(Point, Point)>,
    pub turns: Vec<(Point, Turn)>,
    pub heights: Vec<(Point, i32)>,
}

enum Tree {
    Fork(Box<Tree>, Box<Tree>),
    Leaf(Option<Rc<Tags>>),
}

impl Tree {
    fn read(b: &mut Bits, depth: u32) -> Result<Tree> {
        if depth > 64 {
            return Err(broken("the tag tree has no end"));
        }
        if b.bit() {
            return Ok(Tree::Fork(
                Box::new(Tree::read(b, depth + 1)?),
                Box::new(Tree::read(b, depth + 1)?),
            ));
        }
        let (mut tags, mut key) = (Tags::new(), 0u32);
        loop {
            let step = b.number();
            if step == 0 {
                break;
            }
            key += step;
            let v = b.number();
            tags.push((key as u16, value(v)));
            if tags.len() > 400 {
                return Err(broken("too many tags"));
            }
        }
        Ok(Tree::Leaf((!tags.is_empty()).then(|| Rc::new(tags))))
    }
    fn next(&self, b: &mut Bits) -> Option<Rc<Tags>> {
        match self {
            Tree::Fork(l, r) => if b.bit() { r } else { l }.next(b),
            Tree::Leaf(t) => t.clone(),
        }
    }
}

fn broken(why: &str) -> Error {
    Error::new(ErrorKind::InvalidData, why)
}

pub struct RouteFile {
    file: File,
    degrees: [u64; 25],
    /// Cells per degree.
    pub cells: i32,
    index: Vec<Option<Vec<u32>>>,
}

impl RouteFile {
    /// `E75_N25.rd5` for Delhi.
    pub fn name(p: Point) -> String {
        let (x, y) = (
            p.x.div_euclid(5_000_000) * 5 - 180,
            p.y.div_euclid(5_000_000) * 5 - 90,
        );
        format!(
            "{}{}_{}{}.rd5",
            if x < 0 { 'W' } else { 'E' },
            x.abs(),
            if y < 0 { 'S' } else { 'N' },
            y.abs()
        )
    }

    pub fn open(path: &Path) -> Result<Self> {
        let mut file = File::open(path)?;
        let mut head = [0u8; 200];
        file.read_exact(&mut head)?;
        let mut degrees = [0u64; 25];
        for (i, d) in degrees.iter_mut().enumerate() {
            let v = u64::from_be_bytes(
                head[i * 8..i * 8 + 8]
                    .try_into()
                    .map_err(|_| broken("header"))?,
            );
            if i == 0 && v >> 48 != crate::tags::Words::VERSION {
                return Err(broken("this route file needs another word list"));
            }
            *d = v & 0xffff_ffff_ffff;
        }
        // The end says when it was made and how finely it is cut.
        let mut tail = [0u8; 12];
        file.seek(SeekFrom::Start(degrees[24]))?;
        let cells = match file.read_exact(&mut tail) {
            Err(_) => 80,
            Ok(()) => {
                let sum = u32::from_be_bytes([tail[8], tail[9], tail[10], tail[11]]);
                if sum == check(&head) {
                    80
                } else if sum ^ 2 == check(&head) {
                    32
                } else {
                    return Err(broken("the header does not add up"));
                }
            }
        };
        Ok(Self {
            file,
            degrees,
            cells,
            index: vec![None; 25],
        })
    }

    fn cell_size(&self) -> i32 {
        1_000_000 / self.cells
    }

    pub fn cell_of(&self, p: Point) -> (i32, i32) {
        (p.x / self.cell_size(), p.y / self.cell_size())
    }

    /// Reads one cell. An empty one has no streets.
    pub fn cell(&mut self, (cx, cy): (i32, i32)) -> Result<Cell> {
        let n = self.cells;
        let (dx, dy) = (cx / n, cy / n);
        let deg = (dx % 5 * 5 + dy % 5) as usize;
        let start = if deg == 0 { 200 } else { self.degrees[deg - 1] };
        if start == self.degrees[deg] {
            return Ok(Cell::default());
        }
        let count = (n * n) as usize;
        if self.index[deg].is_none() {
            let mut b = vec![0u8; count * 4];
            self.file.seek(SeekFrom::Start(start))?;
            self.file.read_exact(&mut b)?;
            self.index[deg] = Some(
                b.chunks(4)
                    .map(|c| u32::from_be_bytes([c[0], c[1], c[2], c[3]]))
                    .collect(),
            );
        }
        let ix = self.index[deg].as_ref().ok_or_else(|| broken("index"))?;
        let i = ((cy - n * dy) * n + cx - n * dx) as usize;
        let from = if i == 0 { count as u32 * 4 } else { ix[i - 1] };
        let size = ix[i].saturating_sub(from) as usize;
        if size < 5 {
            return Ok(Cell::default());
        }
        let mut data = vec![0u8; size];
        self.file.seek(SeekFrom::Start(start + from as u64))?;
        self.file.read_exact(&mut data)?;
        let (body, sum) = data.split_at(size - 4);
        if check(body) ^ 2 != u32::from_be_bytes([sum[0], sum[1], sum[2], sum[3]]) {
            return Err(broken("a part of this route file is damaged"));
        }
        decode(body, cx * self.cell_size(), cy * self.cell_size())
    }
}

fn decode(body: &[u8], x0: i32, y0: i32) -> Result<Cell> {
    let b = &mut Bits::new(body);
    let ways = Tree::read(b, 0)?;
    let nodes = Tree::read(b, 0)?;
    let [near, height, far_x, far_y, bend] =
        [b.number(), b.number(), b.number(), b.number(), b.number()];
    let count = b.noisy(5) as usize;
    if count > 200_000 {
        return Err(broken("too many crossings"));
    }
    let mut ids = vec![0u32; count];
    b.sorted(&mut ids, 29, 0);
    let at: Vec<Point> = ids
        .iter()
        .map(|&id| {
            let (mut x, mut y) = (0, 0);
            for i in 0..15 {
                x |= ((id >> (2 * i)) & 1) << i;
                y |= ((id >> (2 * i + 1)) & 1) << i;
            }
            Point {
                x: x0 + x as i32,
                y: y0 + y as i32,
            }
        })
        .collect();
    b.noisy(10);
    let mut cell = Cell::default();
    let mut h = 0;
    for n in 0..count {
        let p = at[n];
        let mut what = b.number();
        if what == 13 {
            continue;
        }
        let mut except = 0;
        while what != 0 {
            let bits = b.noisy(5);
            match what {
                2 => except = b.bounded(1023),
                1 => {
                    let only = b.bit();
                    let mut q = || {
                        let (x, y) = (b.difference(10), b.difference(10));
                        Point {
                            x: p.x + x,
                            y: p.y + y,
                        }
                    };
                    let (from, to) = (q(), q());
                    cell.turns.push((
                        p,
                        Turn {
                            only,
                            not_for_bikes: except & 1 != 0,
                            not_for_cars: except & 2 != 0,
                            from,
                            to,
                        },
                    ));
                    except = 0;
                }
                _ => (0..bits).for_each(|_| {
                    b.bit();
                }),
            }
            what = b.number();
        }
        h = (h + b.difference(height)) as i16 as i32;
        cell.heights.push((p, h));
        nodes.next(b);
        for _ in 0..b.noisy(1) {
            let other = n as i32 + b.difference(near);
            let (to, back) = if other != n as i32 {
                (
                    *at.get(other as usize)
                        .ok_or_else(|| broken("a street leads nowhere"))?,
                    false,
                )
            } else {
                let back = b.bit();
                let (x, y) = (b.difference(far_x), b.difference(far_y));
                (
                    Point {
                        x: p.x + x,
                        y: p.y + y,
                    },
                    back,
                )
            };
            let tags = ways.next(b);
            if back {
                cell.elsewhere.push((p, to));
                continue;
            }
            let mut bends = Vec::new();
            let (mut q, mut e, mut left) = (p, h, b.number() as i32 + 1);
            while left > 1 {
                q.x += b.predicted((to.x - q.x) / left);
                q.y += b.predicted((to.y - q.y) / left);
                e = (e + b.difference(bend)) as i16 as i32;
                bends.push((q, e));
                left -= 1;
            }
            if let Some(tags) = tags {
                cell.streets.push(Street {
                    a: p,
                    b: to,
                    tags,
                    bends,
                    height_a: h,
                });
            }
        }
    }
    if b.position().div_ceil(8) != body.len() {
        return Err(broken("a part of this route file was not read to its end"));
    }
    Ok(cell)
}

/// CRC-32 as BRouter writes it, without the last flip of all bits.
fn check(data: &[u8]) -> u32 {
    static TABLE: std::sync::OnceLock<[u32; 256]> = std::sync::OnceLock::new();
    let t = TABLE.get_or_init(|| {
        std::array::from_fn(|i| {
            (0..8).fold(i as u32, |c, _| {
                if c & 1 == 1 {
                    0xedb8_8320 ^ c >> 1
                } else {
                    c >> 1
                }
            })
        })
    });
    data.iter()
        .fold(!0u32, |c, &b| t[((c ^ b as u32) & 255) as usize] ^ c >> 8)
}
