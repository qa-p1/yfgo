//! yfgo-route <folder with .rd5 files> <lon,lat> <lon,lat> [car|bike|walk] [fast|short|quiet]
use std::path::Path;
use yfgo_route::{
    file::Point,
    network::Network,
    travel::{By, Wish},
};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let p = |s: &str| -> Option<Point> {
        let (x, y) = s.split_once(',')?;
        Some(Point::new(x.parse().ok()?, y.parse().ok()?))
    };
    let (Some(folder), Some(from), Some(to)) = (
        a.first(),
        a.get(1).and_then(|s| p(s)),
        a.get(2).and_then(|s| p(s)),
    ) else {
        eprintln!("yfgo-route <folder> <lon,lat> <lon,lat> [car|bike|walk] [fast|short|quiet]");
        std::process::exit(2);
    };
    let by = match a.get(3).map(String::as_str) {
        Some("bike") => By::Bike,
        Some("walk") => By::Walk,
        _ => By::Car,
    };
    let wish = match a.get(4).map(String::as_str) {
        Some("short") => Wish::Short,
        Some("quiet") => Wish::Quiet,
        _ => Wish::Fast,
    };
    let t = std::time::Instant::now();
    let mut n = Network::new(Path::new(folder));
    let Some(f) = n.find(from, to, by, wish)? else {
        println!("no way");
        return Ok(());
    };
    println!(
        "{:.2} km, {:.0} min, {:.0} m up, {} streets, looked at {}, {} ms",
        f.metres / 1000.0,
        f.seconds / 60.0,
        f.climb,
        f.steps.len(),
        f.looked_at,
        t.elapsed().as_millis()
    );
    let (first, mid) = (f.steps[0], f.steps[f.steps.len() / 2]);
    for s in [first, mid] {
        println!("  {}", n.words.show(&n.streets[s.street as usize].tags));
    }
    let t = std::time::Instant::now();
    println!(
        "again in {} ms",
        n.find(from, to, by, wish)?
            .map(|_| t.elapsed().as_millis())
            .unwrap_or(0)
    );
    Ok(())
}
