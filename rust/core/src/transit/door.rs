//! Real ways to and from the stops, in place of guesses from the straight line.
use super::{Part, Ride, Times};
use crate::route::{Roads, Trip, Wish};
use crate::{By, Point, Result, Stop};
use std::collections::HashMap;

/// Metres, seconds and the line of a walk.
type Walk = Option<(f64, i64, Vec<Point>)>;

impl Times {
    /// Rides whose walks are real ways over the streets. A walk that no street file covers keeps its guess. A ride that cannot be
    /// caught with the real walk is left out, and a later one takes its place.
    pub fn plan_on(&self, trip: &Trip, roads: &mut Roads, stop: &Stop) -> Result<Vec<Ride>> {
        let mut known: HashMap<[u64; 5], Walk> = HashMap::new();
        let mut ask = trip.clone();
        for round in 0..3 {
            let mut out = vec![];
            let mut late = 0;
            for mut r in self.plan(&ask) {
                let last = r.parts.len() - 1;
                for i in [0, last] {
                    real(&mut r.parts[i], i == 0, roads, trip, &mut known, stop)?;
                }
                r.leave = r.parts[0].leave;
                r.arrive = r.parts[last].arrive;
                r.walk_metres = r.parts.iter().filter(|p| p.by == By::Walk).map(|p| p.metres).sum();
                let fits = if trip.extra.ride.arrive_by {
                    r.arrive <= trip.when
                } else {
                    r.leave >= trip.when
                };
                if fits {
                    out.push(r);
                } else if trip.extra.ride.arrive_by {
                    late = late.max(r.arrive - trip.when);
                } else {
                    late = late.max(trip.when - r.leave);
                }
            }
            // All of them were too close: ask again for what the real walks need.
            if !out.is_empty() || late == 0 || round == 2 {
                return Ok(out);
            }
            ask.when += if trip.extra.ride.arrive_by {
                -late - 30
            } else {
                late + 30
            };
        }
        Ok(vec![])
    }
}

fn real(
    p: &mut Part,
    first: bool,
    roads: &mut Roads,
    trip: &Trip,
    known: &mut HashMap<[u64; 5], Walk>,
    stop: &Stop,
) -> Result<()> {
    if p.vehicle.is_some() || crate::metres(p.from, p.to) < 15.0 {
        return Ok(());
    }
    let by = match (p.by, trip.extra.ride.wheels) {
        (By::Walk, true) => By::Wheels,
        (b, _) => b,
    };
    let key = [
        p.from.0.to_bits(),
        p.from.1.to_bits(),
        p.to.0.to_bits(),
        p.to.1.to_bits(),
        by as u64,
    ];
    let walk = match known.get(&key) {
        Some(w) => w.clone(),
        None => {
            let mut t = Trip::new(
                &[p.from, p.to],
                by,
                if trip.wish == Wish::NoSteps {
                    trip.wish
                } else {
                    Wish::Fast
                },
            );
            t.extra.most = 1;
            let w = match roads.ways(&t, stop) {
                Ok(l) => l.into_iter().next().map(|f| {
                    let mut line = f.line;
                    line.insert(0, p.from);
                    line.push(p.to);
                    let off = f.off_start + f.off_end;
                    (f.metres + off, (f.seconds + off / 1.3) as i64, line)
                }),
                Err(crate::Error::Stopped) => return Err(crate::Error::Stopped),
                Err(_) => None,
            };
            known.insert(key, w.clone());
            w
        }
    };
    if let Some((metres, seconds, line)) = walk {
        // Locking a bicycle takes its time too.
        let seconds = seconds + if by == By::Bike { 120 } else { 0 };
        p.metres = metres;
        p.line = line;
        if first {
            p.leave = p.arrive - seconds;
        } else {
            p.arrive = p.leave + seconds;
        }
    }
    Ok(())
}
