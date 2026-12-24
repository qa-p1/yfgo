//! cargo run --release --example size -- <file or https address> lon,lat lon,lat lon,lat ...
//! Two points are a box, more are a shape.
use std::io::{Error, Read, Result};
use yfgo_area::{head, pieces, ranges, Shape, Source};

struct Web(String, u32);
impl Source for Web {
    fn read(&mut self, from: u64, len: u64) -> Result<Vec<u8>> {
        self.1 += 1;
        let mut r = ureq::get(&self.0)
            .header("Range", format!("bytes={from}-{}", from + len - 1))
            .call()
            .map_err(Error::other)?;
        if r.status() != 206 {
            return Err(Error::other("this server does not send parts of a file"));
        }
        let mut b = vec![];
        r.body_mut().as_reader().take(len).read_to_end(&mut b)?;
        Ok(b)
    }
}

fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    let mut a = std::env::args().skip(1);
    let from = a.next().ok_or("a file or an address")?;
    let mut shape: Shape = a
        .filter_map(|p| {
            let (x, y) = p.split_once(',')?;
            Some((x.parse().ok()?, y.parse().ok()?))
        })
        .collect();
    if let [(x0, y0), (x1, y1)] = shape[..] {
        shape = vec![(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    }
    let t = std::time::Instant::now();
    let mut web = Web(from.clone(), 0);
    let mut file;
    let s: &mut dyn Source = if from.starts_with("http") {
        &mut web
    } else {
        file = std::fs::File::open(&from)?;
        &mut file
    };
    let p = pieces(s, &shape, 15)?;
    let h = head(s)?;
    let r = ranges(&p.entries, h.data, 20_000, 16_000_000);
    println!("{} pieces, {:.2} MB, read {:.2} MB to know that, {} requests to load it with {:.2} MB, {:.1} s", p.entries.len(), p.bytes as f64 / 1e6, p.asked as f64 / 1e6, r.len(), r.iter().map(|r| r.end - r.start).sum::<u64>() as f64 / 1e6, t.elapsed().as_secs_f32());
    Ok(())
}
