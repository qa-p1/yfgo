//! Makes the test region of 6 by 6 km around Connaught Place from the data of the prototype:
//! `test_region <folder>`. Used by `tool/test_region.dart`.
// It makes data for tests, on the computer of a developer.
#![allow(clippy::expect_used, clippy::unwrap_used)]
#[path = "../tests/delhi/mod.rs"]
mod delhi;

use base64ish::decode;
use std::path::Path;
use yfgo_core::area::format::{unpack, Pack, Writer};
use yfgo_core::area::Shape;
use yfgo_core::pack::{self, cells};
use yfgo_core::route::{Packing, Part};
use yfgo_core::search::Builder;
use yfgo_core::Stop;

/// 24 December 2026.
const MADE: i64 = 1_798_070_400;

mod base64ish {
    /// Reads base64. The data is our own, so what is not a letter of it is skipped.
    pub fn decode(s: &str) -> Vec<u8> {
        let (mut out, mut n, mut bits) = (vec![], 0u32, 0);
        for c in s.bytes() {
            let v = match c {
                b'A'..=b'Z' => c - b'A',
                b'a'..=b'z' => c - b'a' + 26,
                b'0'..=b'9' => c - b'0' + 52,
                b'+' => 62,
                b'/' => 63,
                _ => continue,
            };
            n = n << 6 | v as u32;
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                out.push((n >> bits) as u8);
            }
        }
        out
    }
}

/// One height picture as Mapterhorn and the terrarium tiles have it: metres + 32768 in red, green and blue.
fn picture(h: impl Fn(u32, u32) -> f64) -> Vec<u8> {
    use std::io::Write;
    let mut raw = vec![];
    for y in 0..256 {
        raw.push(0);
        for x in 0..256 {
            let v = h(x, y) + 32768.0;
            raw.extend([(v / 256.0) as u8, (v % 256.0) as u8, ((v.fract()) * 256.0) as u8]);
        }
    }
    let mut z = flate2::write::ZlibEncoder::new(vec![], flate2::Compression::best());
    z.write_all(&raw).expect("in memory");
    let z = z.finish().expect("in memory");
    let mut out = b"\x89PNG\r\n\x1a\n".to_vec();
    let mut chunk = |name: &[u8], data: &[u8]| {
        out.extend((data.len() as u32).to_be_bytes());
        let mut c = flate2::Crc::new();
        c.update(name);
        c.update(data);
        out.extend(name);
        out.extend(data);
        out.extend(c.sum().to_be_bytes());
    };
    chunk(b"IHDR", &[0, 0, 1, 0, 0, 0, 1, 0, 8, 2, 0, 0, 0]);
    chunk(b"IDAT", &z);
    chunk(b"IEND", &[]);
    out
}

fn main() -> yfgo_core::Result<()> {
    let to = std::env::args().nth(1).unwrap_or_else(|| "test/region/delhi".into());
    let to = Path::new(&to);
    std::fs::create_dir_all(to)?;
    let bounds = [77.165, 28.575, 77.275, 28.665];

    let mut w = Writer::new(
        &to.join("map.pmtiles"),
        (0, 15),
        bounds,
        1,
        Pack::Gzip,
        r#"{"attribution":"© OpenStreetMap"}"#,
    )?;
    let mut tiles: Vec<(u64, u8, u32, u32, Vec<u8>)> = vec![];
    for t in delhi::data("tiles.json").as_array().expect("a list") {
        let n = |i: usize| t[i].as_u64().expect("a number") as u32;
        let raw = decode(t[3].as_str().expect("base64"));
        unpack(&raw, Pack::Gzip, 64 << 20)?; // it must be whole
        tiles.push((
            yfgo_core::area::format::number(n(0) as u8, n(1), n(2)),
            n(0) as u8,
            n(1),
            n(2),
            raw,
        ));
    }
    tiles.sort_by_key(|t| t.0);
    for (_, z, x, y, b) in &tiles {
        w.put(*z, *x, *y, b)?;
    }
    w.finish()?;

    let heights = delhi::data("heights.json");
    let (n, grid) = (heights["n"].as_u64().expect("a number") as usize, &heights["h"]);
    let at = |lon: f64, lat: f64| {
        let fx = ((lon - bounds[0]) / (bounds[2] - bounds[0]) * (n - 1) as f64).clamp(0.0, (n - 1) as f64 - 1e-6);
        let fy = ((bounds[3] - lat) / (bounds[3] - bounds[1]) * (n - 1) as f64).clamp(0.0, (n - 1) as f64 - 1e-6);
        let g = |x: usize, y: usize| grid[y][x].as_f64().unwrap_or(215.0);
        let (x, y, u, v) = (fx as usize, fy as usize, fx.fract(), fy.fract());
        let top = g(x, y) * (1.0 - u) + g(x + 1, y) * u;
        let low = g(x, y + 1) * (1.0 - u) + g(x + 1, y + 1) * u;
        top * (1.0 - v) + low * v
    };
    let mut w = Writer::new(
        &to.join("heights.pmtiles"),
        (10, 12),
        bounds,
        2,
        Pack::Plain,
        r#"{"encoding":"terrarium"}"#,
    )?;
    let mut l = vec![];
    for z in 10u8..=12 {
        let k = (1u32 << z) as f64;
        let x = |lon: f64| ((lon + 180.0) / 360.0 * k) as u32;
        let y = |lat: f64| ((1.0 - lat.to_radians().tan().asinh() / std::f64::consts::PI) / 2.0 * k) as u32;
        for tx in x(bounds[0])..=x(bounds[2]) {
            for ty in y(bounds[3])..=y(bounds[1]) {
                l.push((yfgo_core::area::format::number(z, tx, ty), z, tx, ty));
            }
        }
    }
    l.sort_unstable();
    for (_, z, x, y) in l {
        let k = (1u32 << z) as f64;
        w.put(
            z,
            x,
            y,
            &picture(|px, py| {
                let lon = (x as f64 + (px as f64 + 0.5) / 256.0) / k * 360.0 - 180.0;
                let m = std::f64::consts::PI * (1.0 - 2.0 * (y as f64 + (py as f64 + 0.5) / 256.0) / k);
                at(lon, m.sinh().atan().to_degrees())
            }),
        )?;
    }
    w.finish()?;

    let raw = std::fs::read(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/files/E75_N25.rd5"))?;
    let square = vec![
        (77.18, 28.59),
        (77.255, 28.59),
        (77.255, 28.66),
        (77.18, 28.66),
        (77.18, 28.59),
    ];
    let part = Part {
        name: "E75_N25.rd5".into(),
        from: 0,
        size: raw.len() as u64,
    };
    let mut p = Packing::new(&[part], &[square], &to.join("routes.rd5s"))?;
    while !p.wants().is_empty() {
        for (from, size) in p.wants() {
            p.give(from, &raw[from as usize..(from + size) as usize])?;
        }
    }
    p.finish(&Stop::new())?;

    // The places go in the way they come from the world files, so the same code joins them.
    let shape = Shape::square(bounds[0], bounds[1], bounds[2], bounds[3]);
    let mut w = cells::Writer::new(std::fs::File::create(to.join("cells"))?);
    let l = delhi::places();
    for (cell, places) in cells::by_cell(l.clone()) {
        w.put(cell, &places)?;
    }
    let list = cells::List::read(&w.finish(MADE)?)?;
    let folder = to.join("work");
    let mut load = cells::Load::begin(&folder, &list, &shape)?;
    let all = std::fs::read(to.join("cells"))?;
    for r in load.left() {
        load.give(r.start, &all[r.start as usize..r.end as usize])?;
    }
    let map = yfgo_core::tiles::File::open(&to.join("map.pmtiles"))?;
    let work = pack::Work {
        map: &map,
        places: Some((&list, &load)),
        shape: &shape,
        made: MADE,
    };
    let n = pack::make_index(&work, &to.join("places.yfs"), &Stop::new(), &mut |_| {})?;
    std::fs::remove_dir_all(&folder)?;
    std::fs::remove_file(to.join("cells"))?;

    let mut b = Builder::new(&to.join("world.yfs"))?;
    delhi::world().iter().try_for_each(|p| b.put(p))?;
    b.finish(MADE, &Stop::new())?;
    println!("{} places, {n} places and streets in the index", l.len());
    Ok(())
}
