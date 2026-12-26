//! `yfgo-world <what> --to owner/repo@tag [--name value]...`, see `HELP`.
use std::collections::HashMap;
use std::path::PathBuf;
use yfgo_world::places::{Heap, Views};
use yfgo_world::release::To;
use yfgo_world::source::Far;
use yfgo_world::{
    copy, date, fail, foursquare, limits, list, metro, more, now, overture, places, plan, planet, routes, shops, small,
    Result,
};

const HELP: &str = "\
yfgo-world makes the monthly world files.

  plan    chooses the sources of this month and writes plan.json. Prints it, for the matrix of the workflow
  copy    --part N       one part of the planet map with its checksums
  routes                 all route files as one, with their list
  places  --work FOLDER  all places, joined, and the small world of the app
  limits  --work FOLDER  lanes, towns on signs, and limits of height, width, length and weight
  shrink  --from FILE --into FILE --many N   a small world with fewer places. Needs no --to
  metro   --from FOLDER --into FILE   the metro lines of the world from answers of Overpass, *.json. Needs no --to
  list                   world.json, when everything else is there

All take --to owner/repo@tag, with a token in GITHUB_TOKEN, or --to FOLDER.
Sources: --map --planet --overture --foursquare --shops --routes --qrank --geonames --postcodes --chargers --travel, each an address or a path. --size: bytes of a part. --threads.
--borders: assets/borders.zst";

struct Args(HashMap<String, String>);

impl Args {
    fn get<'a>(&'a self, k: &str, other: &'a str) -> &'a str {
        self.0.get(k).map_or(other, String::as_str)
    }
    fn number(&self, k: &str, other: u64) -> Result<u64> {
        match self.0.get(k) {
            Some(v) => v.parse().map_err(|_| fail(format!("--{k} must be a number"))),
            None => Ok(other),
        }
    }
}

fn run() -> Result<()> {
    let mut a = std::env::args().skip(1);
    let what = a.next().unwrap_or_default();
    let mut m = HashMap::new();
    while let Some(k) = a.next() {
        let k = k
            .strip_prefix("--")
            .ok_or_else(|| fail(format!("{k} is not known")))?
            .to_owned();
        let v = a.next().ok_or_else(|| fail(format!("--{k} needs a value")))?;
        m.insert(k, v);
    }
    let a = Args(m);
    if what.is_empty() || what == "help" {
        println!("{HELP}");
        return Ok(());
    }
    if what == "shrink" {
        let many = a.number("many", small::MANY as u64)? as usize;
        let n = small::shrink(a.get("from", "").as_ref(), a.get("into", "").as_ref(), many, now())?;
        println!("{n} places");
        return Ok(());
    }
    if what == "metro" {
        let mut l = vec![];
        for f in std::fs::read_dir(a.get("from", ""))? {
            let f = f?.path();
            if f.extension().is_some_and(|e| e == "json") {
                let v = serde_json::from_slice::<serde_json::Value>(&std::fs::read(&f)?);
                l.push(v.map_err(|e| fail(format!("{}: {e}", f.display())))?);
            }
        }
        let (lines, stations) = metro::metro(&l, a.get("into", "").as_ref())?;
        println!("{lines} lines, {stations} stations");
        return Ok(());
    }
    let to = To::open(a.0.get("to").ok_or_else(|| fail("--to is missing"))?)?;
    let threads = a.number(
        "threads",
        std::thread::available_parallelism().map_or(4, |n| n.get() as u64),
    )? as usize;
    let the_plan = plan(
        &to,
        a.get("map", "https://build.protomaps.com"),
        a.get(
            "planet",
            "https://osm-planet-us-west-2.s3.dualstack.us-west-2.amazonaws.com",
        ),
        a.0.get("overture").map(String::as_str),
        (
            a.0.get("foursquare").map(String::as_str),
            a.0.get("shops").map(String::as_str),
        ),
        a.number("size", 1_900_000_000)?,
    )?;
    let size = the_plan["part"].as_u64().ok_or_else(|| fail("the plan is broken"))?;
    let of = |v: &serde_json::Value| -> Result<String> {
        v.as_str().map(String::from).ok_or_else(|| fail("the plan is broken"))
    };
    match what.as_str() {
        "plan" => println!("{the_plan}"),
        "copy" => {
            let n = a.number("part", u64::MAX)?;
            let far = Far::open(&of(&the_plan["map"]["from"])?)?;
            if Some(far.size) != the_plan["map"]["size"].as_u64() {
                return Err(fail("the planet map is not the one of the plan any more"));
            }
            copy::copy(&far, n, size, "map", &to)?;
        }
        "routes" => routes::routes(a.get("routes", "https://brouter.de/brouter/segments4/"), size, &to)?,
        "places" => {
            let there = to.list()?;
            // "--again yes" makes them anew, such as after a list was added.
            let again = a.get("again", "") == "yes";
            if !again && there.contains_key("places.list") && there.contains_key("world-small.yfs") {
                println!("the places are there");
                return Ok(());
            }
            let work = PathBuf::from(a.get("work", "world-work"));
            std::fs::create_dir_all(&work)?;
            let views = Views::read(&Far::open(
                a.get("qrank", "https://qrank.toolforge.org/download/qrank.csv.gz"),
            )?)?;
            let heap = Heap::new(&work.join("heap"), 1 << 30)?;
            planet::read(&Far::open(&of(&the_plan["planet"])?)?, &work, threads, &heap)?;
            // Much of the time is waiting for the server, so more threads than cores.
            overture::read(&overture::files(&of(&the_plan["overture"])?)?, threads * 3, &heap)?;
            shops::read(&of(&the_plan["shops"])?, threads * 3, &heap)?;
            foursquare::read(&foursquare::files(&of(&the_plan["foursquare"])?)?, threads * 3, &heap)?;
            more::read(
                [
                    a.get("geonames", more::GEONAMES),
                    a.get("postcodes", more::POSTCODES),
                    a.get("chargers", more::CHARGERS),
                    a.get("travel", more::TRAVEL),
                ],
                &heap,
            )?;
            let out = work.join("out");
            let _ = std::fs::remove_dir_all(&out);
            let made = now();
            places::write(&heap, &views, &out, size, made, threads)?;
            let n = small::places(
                &out.join("famous"),
                a.get("borders", "assets/borders.zst").as_ref(),
                &work.join("small.yfs"),
                made,
            )?;
            println!("{n} places in the small world");
            let mut far = Far::open(&of(&the_plan["map"]["from"])?)?;
            let z = small::map(&mut far, &work.join("small.pmtiles"), a.number("small", 18_000_000)?)?;
            println!("the small map goes to zoom {z}");
            // A run before may have left more parts than there are now.
            for n in there.keys().filter(|n| n.starts_with("places.")) {
                to.remove(n)?;
            }
            to.put_file("world-small.pmtiles", &work.join("small.pmtiles"))?;
            for i in 0.. {
                let f = out.join(format!("places.{i:03}"));
                if !f.exists() {
                    break;
                }
                to.put_file(&format!("places.{i:03}"), &f)?;
            }
            to.put_file("places.list", &out.join("places.list"))?;
            to.put_file("world-small.yfs", &work.join("small.yfs"))?;
        }
        "limits" => {
            let there = to.list()?;
            if there.contains_key("limits.list") {
                println!("the limits are there");
                return Ok(());
            }
            let work = PathBuf::from(a.get("work", "world-work"));
            let out = work.join("limits-out");
            let _ = std::fs::remove_dir_all(&out);
            limits::make(&Far::open(&of(&the_plan["planet"])?)?, &work, &out, size, threads)?;
            for n in there.keys().filter(|n| n.starts_with("limits.")) {
                to.remove(n)?;
            }
            for i in 0.. {
                let f = out.join(format!("limits.{i:03}"));
                if !f.exists() {
                    break;
                }
                to.put_file(&format!("limits.{i:03}"), &f)?;
            }
            to.put_file("limits.list", &out.join("limits.list"))?;
        }
        "list" => {
            let v = list::list(&to, &the_plan, &date(now()))?;
            to.put_bytes("world.json", serde_json::to_vec_pretty(&v)?)?;
            println!("{v}");
        }
        _ => return Err(fail(format!("{what} is not known\n\n{HELP}"))),
    }
    Ok(())
}

fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{e}");
            std::process::ExitCode::FAILURE
        }
    }
}
