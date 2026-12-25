//! Drives a way at the planned speed and prints every sentence with its second and metre, to read what a driver would hear:
//! `talk <folder with .rd5> <map.pmtiles> <language> <car|foot|bicycle|motorbike> LON,LAT LON,LAT`.
use std::sync::Arc;
use yfgo_core::guide::{Guide, Talk};
use yfgo_core::route::{along, seconds_along, FromMap, Roads, Trip, Wish};
use yfgo_core::{bearing, By, Fix, Stop, Tiles};

fn main() -> yfgo_core::Result<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let [roads, map, language, by, from, to] = a.as_slice() else {
        println!("talk ROADS MAP LANGUAGE BY FROM TO");
        return Ok(());
    };
    let point = |s: &str| {
        let mut n = s.split(',').filter_map(|x| x.parse::<f64>().ok());
        (n.next().unwrap_or(0.0), n.next().unwrap_or(0.0))
    };
    let by = match by.as_str() {
        "foot" => By::Walk,
        "bicycle" => By::Bike,
        "motorbike" => By::Motorbike,
        _ => By::Car,
    };
    let mut r = Roads::open(&[roads.into()])?;
    let m = Arc::new(FromMap::new(Tiles::open(&[map.into()])?, language));
    r.know(Some(m.clone()), Some(m));
    let ways = r.ways(&Trip::new(&[point(from), point(to)], by, Wish::Fast), &Stop::default())?;
    let Some(way) = ways.into_iter().next() else {
        return Ok(());
    };
    let talk = Talk::load(&std::fs::read_to_string(format!("assets/talk/{language}.json"))?)?;
    let (m, t, line) = (along(&way.line), seconds_along(&way), way.line.clone());
    let whole = t.last().copied().unwrap_or(0.0);
    println!(
        "{:.1} km, {:.0} min, {} steps",
        m.last().unwrap_or(&0.0) / 1000.0,
        whole / 60.0,
        way.steps.len()
    );
    let mut g = Guide::new(way, &talk);
    for s in 0..whole as usize + 5 {
        let i = t.partition_point(|x| *x <= s as f64).clamp(1, t.len() - 1);
        let k = ((s as f64 - t[i - 1]) / (t[i] - t[i - 1]).max(1e-6)).clamp(0.0, 1.0);
        let (p, q) = (line[i - 1], line[i]);
        let now = g.at(Fix {
            at: (p.0 + (q.0 - p.0) * k, p.1 + (q.1 - p.1) * k),
            when: 1000.0 + s as f64,
            off: 5.0,
            speed: ((m[i] - m[i - 1]) / (t[i] - t[i - 1]).max(1e-6)) as f32,
            heading: bearing(p, q) as f32,
        });
        if let Some(x) = now.say {
            println!(
                "{s:>5} s {:>6.0} m  {:<7} {}",
                now.gone,
                format!("{:?}", x.kind),
                x.text
            );
        }
    }
    Ok(())
}
