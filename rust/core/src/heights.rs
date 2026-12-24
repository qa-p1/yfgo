//! Heights of the ground from pictures: each colour is a height ("terrarium", as Mapterhorn and AWS have it). From them
//! come profiles, slopes and the lines of equal height.
use crate::mvt::{unworld, world, Kind, Maker, Value};
use crate::tiles::Tiles;
use crate::{bearing, go, metres, Error, Point, Result, EARTH};
use std::collections::HashMap;
use std::io::Cursor;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

/// Something that knows how high the ground is, in metres above the sea.
pub trait Ground: Sync {
    fn at(&self, p: Point) -> Option<f32>;
}

/// One piece as numbers, row by row from the north.
pub struct Square {
    pub side: usize,
    pub heights: Vec<f32>,
}

/// No picture of heights is larger than this on a side.
const MOST_SIDE: usize = 2048;
/// Pieces that stay unpacked: one of 512 by 512 is 1 MB.
const KEEP: usize = 48;

impl Square {
    /// From a PNG or WebP picture.
    pub fn read(b: &[u8]) -> Result<Self> {
        let bad = |e: &dyn std::fmt::Display| Error::Broken(format!("a picture of heights: {e}"));
        let (w, h, colors, step) = if b.starts_with(b"\x89PNG") {
            let mut d = png::Decoder::new(Cursor::new(b));
            d.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
            let mut r = d.read_info().map_err(|e| bad(&e))?;
            let (w, h) = (r.info().width as usize, r.info().height as usize);
            if w > MOST_SIDE || h > MOST_SIDE {
                return Err(bad(&"too large"));
            }
            let size = r.output_buffer_size().ok_or_else(|| bad(&"too large"))?;
            let mut out = vec![0; size];
            let i = r.next_frame(&mut out).map_err(|e| bad(&e))?;
            (w, h, out, i.color_type.samples())
        } else {
            let mut d = image_webp::WebPDecoder::new(Cursor::new(b)).map_err(|e| bad(&e))?;
            let (w, h) = (d.dimensions().0 as usize, d.dimensions().1 as usize);
            if w > MOST_SIDE || h > MOST_SIDE {
                return Err(bad(&"too large"));
            }
            let size = d.output_buffer_size().ok_or_else(|| bad(&"too large"))?;
            let mut out = vec![0; size];
            d.read_image(&mut out).map_err(|e| bad(&e))?;
            (w, h, out, if d.has_alpha() { 4 } else { 3 })
        };
        if w != h || w < 2 || step < 3 || colors.len() < w * h * step {
            return Err(bad(&"not a square in colours"));
        }
        let heights = colors
            .chunks_exact(step)
            .take(w * h)
            .map(|c| c[0] as f32 * 256.0 + c[1] as f32 + c[2] as f32 / 256.0 - 32_768.0)
            .collect();
        Ok(Self { side: w, heights })
    }

    /// `x` and `y` from 0 to 1 inside the piece. Values lie in the middle of their small squares.
    fn at(&self, x: f64, y: f64) -> f32 {
        let n = self.side;
        let part = |v: f64| {
            let v = (v * n as f64 - 0.5).clamp(0.0, (n - 1) as f64);
            let i = (v as usize).min(n - 2);
            (i, (v - i as f64) as f32)
        };
        let ((i, a), (j, b)) = (part(x), part(y));
        let h = |i: usize, j: usize| self.heights[j * n + i];
        let top = h(i, j) * (1.0 - a) + h(i + 1, j) * a;
        let low = h(i, j + 1) * (1.0 - a) + h(i + 1, j + 1) * a;
        top * (1.0 - b) + low * b
    }
}

type Key = (u8, u32, u32);
type Held = HashMap<Key, (u64, Option<Arc<Square>>)>;

/// Heights of all regions that have them, and pieces that the app loaded.
pub struct Heights {
    tiles: Option<Tiles>,
    /// Pieces with the time of their last use, and `None` for one that is not there.
    held: Mutex<(u64, Held)>,
    /// The deepest zoom that is looked at.
    zoom: u8,
}

impl Heights {
    /// `files`: PMTiles with pictures. None is fine: then everything comes through [`Heights::give`].
    pub fn open(files: &[PathBuf], zoom: u8) -> Result<Self> {
        let tiles = if files.is_empty() {
            None
        } else {
            Some(Tiles::open(files)?)
        };
        let deepest = tiles.as_ref().and_then(Tiles::zoom).map(|z| z.1);
        Ok(Self {
            tiles,
            held: Mutex::new((0, HashMap::new())),
            zoom: deepest.unwrap_or(zoom).min(zoom).min(15),
        })
    }

    pub fn zoom(&self) -> u8 {
        self.zoom
    }

    /// A piece that the app loaded from the internet.
    pub fn give(&self, z: u8, x: u32, y: u32, picture: &[u8]) -> Result<()> {
        let s = Arc::new(Square::read(picture)?);
        self.hold((z, x, y), Some(s));
        Ok(())
    }

    fn hold(&self, k: Key, s: Option<Arc<Square>>) {
        let mut h = self.held.lock().unwrap_or_else(|p| p.into_inner());
        h.0 += 1;
        let now = h.0;
        h.1.insert(k, (now, s));
        if h.1.len() > KEEP * 4 {
            // The older half goes. Those that are not there weigh nothing, but their list must end too.
            let mut l: Vec<u64> = h.1.values().map(|v| v.0).collect();
            l.sort_unstable();
            let old = l[l.len() - KEEP];
            h.1.retain(|_, v| v.0 >= old);
        }
    }

    pub fn square(&self, z: u8, x: u32, y: u32) -> Option<Arc<Square>> {
        {
            let mut h = self.held.lock().unwrap_or_else(|p| p.into_inner());
            h.0 += 1;
            let now = h.0;
            if let Some(v) = h.1.get_mut(&(z, x, y)) {
                v.0 = now;
                return v.1.clone();
            }
        }
        let tiles = self.tiles.as_ref()?;
        let s = tiles
            .get(z, x, y)
            .and_then(|b| Square::read(&b).map_err(|e| log::warn!("{e}")).ok())
            .map(Arc::new);
        self.hold((z, x, y), s.clone());
        s
    }

    /// Which pieces the app must load and give before heights along a line are known, at the deepest zoom.
    pub fn missing(&self, line: &[Point]) -> Vec<(u8, u32, u32)> {
        let mut out: Vec<Key> = vec![];
        for p in walked(line, 1000.0) {
            let (x, y) = crate::mvt::piece(self.zoom, p.1);
            let k = (self.zoom, x, y);
            if !out.contains(&k) && self.at(p.1).is_none() {
                out.push(k);
            }
        }
        out
    }

    /// The lines of equal height in one piece of the map, as a vector piece with the layer `contours`: `ele` in metres, and
    /// `main` for every fifth line. `None` when no heights are known there.
    pub fn contours(&self, z: u8, x: u32, y: u32, step: f64) -> Option<Vec<u8>> {
        let n = 128usize;
        let side = 2f64.powi(z as i32);
        // One value more on each side, so that the lines of two pieces meet.
        let mut h = vec![0f32; (n + 1) * (n + 1)];
        let mut some = false;
        for j in 0..=n {
            for i in 0..=n {
                let w = (
                    (x as f64 + i as f64 / n as f64) / side,
                    (y as f64 + j as f64 / n as f64) / side,
                );
                let v = self.at(unworld((w.0.min(1.0 - 1e-12), w.1.min(1.0 - 1e-12))));
                some |= v.is_some();
                h[j * (n + 1) + i] = v.unwrap_or(f32::NAN);
            }
        }
        if !some || step <= 0.0 {
            return None;
        }
        let mut m = Maker::new();
        for (ele, line) in contour_lines(&h, n + 1, step) {
            let l: Vec<Point> = line
                .iter()
                .map(|p| unworld(((x as f64 + p.0 / n as f64) / side, (y as f64 + p.1 / n as f64) / side)))
                .collect();
            let tags = [
                ("ele", Value::Number(ele)),
                ("main", Value::Bool((ele / step).round() as i64 % 5 == 0)),
            ];
            m.put("contours", 0, Kind::Line, &[l], &tags, (z, x, y));
        }
        Some(m.finish())
    }

    /// A picture (PNG, 256 by 256) that shows how steep the ground is: nothing below 20 degrees, then yellow, orange from
    /// 30, red from 35, violet from 40, dark from 45. Avalanches of snow begin mostly between 30 and 45.
    pub fn slopes(&self, z: u8, x: u32, y: u32) -> Option<Vec<u8>> {
        const N: usize = 256;
        let side = 2f64.powi(z as i32);
        let mut out = vec![0u8; N * N * 4];
        let mut some = false;
        for j in 0..N {
            for i in 0..N {
                let p = unworld((
                    (x as f64 + (i as f64 + 0.5) / N as f64) / side,
                    (y as f64 + (j as f64 + 0.5) / N as f64) / side,
                ));
                let Some((steep, _)) = slope(self, p) else { continue };
                some = true;
                let c: [u8; 4] = match steep {
                    s if s < 20.0 => continue,
                    s if s < 30.0 => [250, 224, 70, 110],
                    s if s < 35.0 => [245, 159, 0, 140],
                    s if s < 40.0 => [224, 49, 49, 150],
                    s if s < 45.0 => [156, 54, 181, 150],
                    _ => [60, 50, 70, 160],
                };
                out[(j * N + i) * 4..][..4].copy_from_slice(&c);
            }
        }
        if !some {
            return None;
        }
        let mut b = vec![];
        let mut e = png::Encoder::new(&mut b, N as u32, N as u32);
        e.set_color(png::ColorType::Rgba);
        e.set_depth(png::BitDepth::Eight);
        e.write_header().and_then(|mut w| w.write_image_data(&out)).ok()?;
        Some(b)
    }
}

impl Ground for Heights {
    fn at(&self, p: Point) -> Option<f32> {
        let (x, y) = world(p);
        // From the deepest piece that is there. Far from a region only shallow ones are.
        for z in (0..=self.zoom).rev() {
            let n = 2f64.powi(z as i32);
            let (a, b) = (x * n, y * n);
            if let Some(s) = self.square(z, a as u32, b as u32) {
                return Some(s.at(a.fract(), b.fract()));
            }
        }
        None
    }
}

/// How steep the ground is in degrees, and in which direction it falls.
pub fn slope(g: &dyn Ground, p: Point) -> Option<(f32, f32)> {
    let d = 15.0;
    let (kx, ky) = (
        EARTH.to_radians() * p.1.to_radians().cos().max(0.01),
        EARTH.to_radians(),
    );
    let h = |x: f64, y: f64| g.at((p.0 + x * d / kx, p.1 + y * d / ky));
    let (e, w, n, s) = (h(1.0, 0.0)?, h(-1.0, 0.0)?, h(0.0, 1.0)?, h(0.0, -1.0)?);
    let (dx, dy) = ((e - w) as f64 / (2.0 * d), (n - s) as f64 / (2.0 * d));
    let falls = (-dx).atan2(-dy).to_degrees().rem_euclid(360.0);
    Some((dx.hypot(dy).atan().to_degrees() as f32, falls as f32))
}

/// Points along a line, `step` metres apart, with how far each is from the start.
fn walked(line: &[Point], step: f64) -> Vec<(f64, Point)> {
    let mut out = vec![];
    let mut at = 0.0;
    for w in line.windows(2) {
        let long = metres(w[0], w[1]);
        let n = (long / step).ceil().clamp(1.0, 100_000.0) as usize;
        let b = bearing(w[0], w[1]);
        for i in 0..n {
            let m = long * i as f64 / n as f64;
            out.push((at + m, go(w[0], b, m)));
        }
        at += long;
    }
    if let Some(l) = line.last() {
        out.push((at, *l));
    }
    out
}

/// Heights along a line with at most `most` points: metres from the start, metres above the sea.
pub fn profile(g: &dyn Ground, line: &[Point], most: usize) -> Vec<(f64, f32)> {
    let long: f64 = line.windows(2).map(|w| metres(w[0], w[1])).sum();
    let step = (long / most.max(2) as f64).max(10.0);
    let mut l: Vec<(f64, f32)> = walked(line, step)
        .into_iter()
        .filter_map(|(m, p)| Some((m, g.at(p)?)))
        .collect();
    if l.len() > most.max(2) {
        let n = l.len();
        let most = most.max(2);
        l = (0..most).map(|i| l[i * (n - 1) / (most - 1)]).collect();
    }
    l
}

/// Metres up and down along a profile. Steps of less than 3 m are the grain of the pictures.
pub fn climb(p: &[(f64, f32)]) -> (f64, f64) {
    let (mut up, mut down) = (0.0, 0.0);
    let Some(mut last) = p.first().map(|p| p.1) else {
        return (0.0, 0.0);
    };
    for (_, h) in p {
        let d = (h - last) as f64;
        if d.abs() >= 3.0 {
            if d > 0.0 {
                up += d;
            } else {
                down -= d;
            }
            last = *h;
        }
    }
    (up, down)
}

/// A line in steps of the square of values that it was made from.
type Line = Vec<(f64, f64)>;

/// Lines of equal height through a square of `n` by `n` values, joined where they meet.
pub fn contour_lines(h: &[f32], n: usize, step: f64) -> Vec<(f64, Line)> {
    // Each short line goes from one side of a small square to another. A side is known by its number.
    let mut by_height: HashMap<i64, Vec<(usize, usize)>> = HashMap::new();
    let at = |i: usize, j: usize| h[j * n + i];
    let flat = |i: usize, j: usize| (j * n + i) * 2;
    for j in 0..n.saturating_sub(1) {
        for i in 0..n - 1 {
            let c = [at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)];
            if c.iter().any(|v| !v.is_finite()) {
                continue;
            }
            let (lo, hi) = c.iter().fold((f32::MAX, f32::MIN), |m, v| (m.0.min(*v), m.1.max(*v)));
            let first = (lo as f64 / step).floor() as i64 + 1;
            let last = (hi as f64 / step).floor() as i64;
            // Sides: top, right, low, left. The number is the point it begins at, and one more when it goes down.
            let sides = [flat(i, j), flat(i + 1, j) + 1, flat(i, j + 1), flat(i, j) + 1];
            for k in first..=last.min(first + 2000) {
                let v = (k as f64 * step) as f32;
                let up: Vec<bool> = c.iter().map(|c| *c >= v).collect();
                let cut: Vec<usize> = (0..4).filter(|s| up[*s] != up[(s + 1) % 4]).collect();
                let l = by_height.entry(k).or_default();
                match cut.as_slice() {
                    [a, b] => l.push((sides[*a], sides[*b])),
                    [_, _, _, _] => {
                        // A saddle: the middle says which corners belong together.
                        let middle = c.iter().sum::<f32>() / 4.0 >= v;
                        if middle == up[0] {
                            l.extend([(sides[0], sides[1]), (sides[2], sides[3])]);
                        } else {
                            l.extend([(sides[3], sides[0]), (sides[1], sides[2])]);
                        }
                    }
                    _ => {}
                }
            }
        }
    }
    let mut heights: Vec<i64> = by_height.keys().copied().collect();
    heights.sort_unstable();
    let mut out = vec![];
    for k in heights {
        let v = k as f64 * step;
        let point = |side: usize| {
            let (i, j) = (side / 2 % n, side / 2 / n);
            let down = side % 2 == 1;
            let (a, b) = (at(i, j) as f64, if down { at(i, j + 1) } else { at(i + 1, j) } as f64);
            let t = if b != a {
                ((v - a) / (b - a)).clamp(0.0, 1.0)
            } else {
                0.5
            };
            if down {
                (i as f64, j as f64 + t)
            } else {
                (i as f64 + t, j as f64)
            }
        };
        let short = &by_height[&k];
        let mut ends: HashMap<usize, Vec<usize>> = HashMap::new();
        for (i, s) in short.iter().enumerate() {
            ends.entry(s.0).or_default().push(i);
            ends.entry(s.1).or_default().push(i);
        }
        let mut used = vec![false; short.len()];
        // Open lines first, from their ends, then rings.
        let order = (0..short.len())
            .filter(|i| ends[&short[*i].0].len() == 1 || ends[&short[*i].1].len() == 1)
            .chain(0..short.len());
        for i in order.collect::<Vec<_>>() {
            if used[i] {
                continue;
            }
            used[i] = true;
            let (mut a, mut b) = short[i];
            if ends[&b].len() == 1 {
                std::mem::swap(&mut a, &mut b);
            }
            let mut l = vec![point(a), point(b)];
            while let Some(&next) = ends[&b].iter().find(|x| !used[**x]) {
                used[next] = true;
                b = if short[next].0 == b {
                    short[next].1
                } else {
                    short[next].0
                };
                l.push(point(b));
            }
            out.push((v, l));
        }
    }
    out
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::testing::{file, folder};

    /// Real heights around a place, from the terrarium pictures of AWS (SRTM, GMTED and others), half the mean and half the
    /// highest of each small square.
    pub struct Grid {
        west: f64,
        north: f64,
        step: f64,
        wide: usize,
        high: usize,
        v: Vec<i16>,
    }

    impl Grid {
        pub fn open(name: &str) -> Self {
            let b = zstd::decode_all(std::fs::File::open(file(&format!("ground/{name}.zst"))).unwrap()).unwrap();
            let f = |a: usize| f64::from_le_bytes(b[a..a + 8].try_into().unwrap());
            let n = |a: usize| u16::from_le_bytes(b[a..a + 2].try_into().unwrap()) as usize;
            let (wide, high) = (n(28), n(30));
            let mut v = vec![0i16; wide * high];
            for j in 0..high {
                let mut last = 0i16;
                for i in 0..wide {
                    let a = 32 + (j * wide + i) * 2;
                    last += i16::from_le_bytes(b[a..a + 2].try_into().unwrap());
                    v[j * wide + i] = last;
                }
            }
            Self {
                west: f(4),
                north: f(12),
                step: f(20),
                wide,
                high,
                v,
            }
        }
    }

    impl Ground for Grid {
        fn at(&self, p: Point) -> Option<f32> {
            let (x, y) = (
                (p.0 - self.west) / self.step - 0.5,
                (self.north - p.1) / self.step - 0.5,
            );
            if x < 0.0 || y < 0.0 || x >= (self.wide - 1) as f64 || y >= (self.high - 1) as f64 {
                return None;
            }
            let (i, j) = (x as usize, y as usize);
            let h = |i: usize, j: usize| self.v[j * self.wide + i] as f64 * 2.0;
            let (a, b) = (x.fract(), y.fract());
            let top = h(i, j) * (1.0 - a) + h(i + 1, j) * a;
            let low = h(i, j + 1) * (1.0 - a) + h(i + 1, j + 1) * a;
            Some((top * (1.0 - b) + low * b) as f32)
        }
    }

    /// Ground that is worked out by a rule.
    pub struct Rule<F: Fn(Point) -> f32 + Sync>(pub F);
    impl<F: Fn(Point) -> f32 + Sync> Ground for Rule<F> {
        fn at(&self, p: Point) -> Option<f32> {
            Some((self.0)(p))
        }
    }

    #[test]
    fn a_real_picture() {
        // Piece 9/365/209 has Shimla and the snow behind it.
        let b = std::fs::read(file("heights.png")).unwrap();
        let s = Square::read(&b).unwrap();
        assert_eq!((s.side, s.heights.len()), (256, 65_536));
        let h = Heights::open(&[], 9).unwrap();
        let shimla = (77.1734, 31.1048);
        assert!(h.at(shimla).is_none());
        assert_eq!(h.missing(&[shimla, shimla]).len(), 1);
        let (x, y) = crate::mvt::piece(9, shimla);
        h.give(9, x, y, &b).unwrap();
        assert!((1900.0..2300.0).contains(&h.at(shimla).unwrap()), "{:?}", h.at(shimla));
        assert!(h.missing(&[shimla, shimla]).is_empty());
        assert!(Square::read(&b[..2000]).is_err() && Square::read(b"RIFF").is_err() && Square::read(b"").is_err());
        let t = h.contours(11, x * 4 + 1, y * 4 + 1, 100.0).unwrap();
        let l = &crate::mvt::read(&t, 11, x * 4 + 1, y * 4 + 1, &[]).unwrap()[0];
        assert!(l.features.len() > 10);
        for f in &l.features {
            let ele = l.number(f, "ele").unwrap();
            for p in f.parts.iter().flatten() {
                assert!((h.at(*p).unwrap() as f64 - ele).abs() < 60.0);
            }
        }
        assert!(h.slopes(10, x * 2, y * 2).unwrap().starts_with(b"\x89PNG"));
        assert!(h.contours(9, 0, 0, 100.0).is_none() && h.slopes(9, 0, 0).is_none());
    }

    #[test]
    fn heights_from_a_file() {
        let to = folder("heights").join("h.pmtiles");
        let mut w = crate::area::Writer::new(
            &to,
            (0, 9),
            [-180.0, -85.0, 180.0, 85.0],
            2,
            crate::area::Pack::Plain,
            "{}",
        )
        .unwrap();
        w.put(9, 365, 209, &std::fs::read(file("heights.png")).unwrap())
            .unwrap();
        w.finish().unwrap();
        let h = Heights::open(&[to], 12).unwrap();
        assert_eq!(h.zoom(), 9);
        assert!(h.at((77.1734, 31.1048)).is_some());
        assert!(h.at((10.0, 10.0)).is_none());
    }

    #[test]
    fn slopes_and_profiles_of_a_plane() {
        // It rises 100 m on every kilometre to the east.
        let g = Rule(|p: Point| ((p.0 - 7.0) * EARTH.to_radians() * 46f64.to_radians().cos() * 0.1) as f32);
        let (s, d) = slope(&g, (7.1, 46.0)).unwrap();
        assert!((s - 5.71).abs() < 0.05 && (d - 270.0).abs() < 0.5, "{s} {d}");
        let l = [(7.0, 46.0), (7.1, 46.0)];
        let p = profile(&g, &l, 100);
        assert!(p.len() <= 100 && p[0].1.abs() < 0.5);
        let long = metres(l[0], l[1]);
        assert!((p.last().unwrap().0 - long).abs() < 0.1);
        let (up, down) = climb(&p);
        assert!((up - long * 0.1).abs() < 6.0 && down == 0.0);
        assert!(profile(&g, &[], 10).is_empty() && climb(&[]) == (0.0, 0.0));
    }

    #[test]
    fn contour_lines_of_a_hill_are_circles() {
        let n = 101;
        let h: Vec<f32> = (0..n * n)
            .map(|k| {
                let (x, y) = ((k % n) as f64 - 50.0, (k / n) as f64 - 50.0);
                (500.0 - 10.0 * x.hypot(y)) as f32
            })
            .collect();
        let l = contour_lines(&h, n, 100.0);
        // 100, 200, 300 and 400 are closed. Lower ones are cut by the edge.
        for k in [100.0, 200.0, 300.0, 400.0] {
            let here: Vec<_> = l.iter().filter(|l| l.0 == k).collect();
            assert_eq!(here.len(), 1, "{k}");
            let c = &here[0].1;
            assert_eq!(c.first(), c.last());
            let r = (500.0 - k) / 10.0;
            assert!(c.iter().all(|p| ((p.0 - 50.0).hypot(p.1 - 50.0) - r).abs() < 0.1));
        }
        assert_eq!(l.iter().filter(|l| l.0 == -100.0).count(), 4);
        assert!(contour_lines(&[1.0; 25], 5, 10.0).is_empty());
        assert!(contour_lines(&[f32::NAN; 25], 5, 10.0).is_empty());
    }
}
