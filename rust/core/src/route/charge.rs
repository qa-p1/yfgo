//! What a vehicle uses, by weight, speed, climb and cold, and where to charge on a long trip.
use super::cost::{Fuel, Vehicle, VehicleKind};
use super::net::Net;
use super::Found;
use crate::{Error, Point, Result};
use serde::{Deserialize, Serialize};

/// The weather of the day, as far as it changes the use.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Weather {
    pub celsius: f32,
    /// Metres a second against the way, less than 0 from behind.
    pub wind: f32,
}

impl Default for Weather {
    fn default() -> Self {
        Self {
            celsius: 20.0,
            wind: 0.0,
        }
    }
}

/// A vehicle as physics sees it. The unit of its energy is a kWh, or a litre or kilogram for the ones that burn.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Car {
    /// Kilograms.
    pub mass: f64,
    /// Drag times the front, in square metres.
    pub drag: f64,
    pub roll: f64,
    /// What braking downhill brings back, from 0 to 1.
    pub back: f64,
    /// Watts for lights, screens and pumps.
    pub base: f64,
    /// Units for one kWh at the wheels.
    pub scale: f64,
    pub holds: f64,
    electric: bool,
}

const G: f64 = 9.81;
/// Joules in a kWh.
const KWH: f64 = 3.6e6;

impl Car {
    pub fn of(v: &Vehicle) -> Self {
        let electric = v.fuel == Fuel::Electric;
        let (mass, drag, roll, usual) = match v.kind {
            VehicleKind::Car => (1.6, 0.66, 0.010, (16.5, 7.0)),
            VehicleKind::Van => (2.4, 1.35, 0.010, (27.0, 9.5)),
            VehicleKind::Truck => (14.0, 5.2, 0.007, (110.0, 28.0)),
            VehicleKind::Bus => (13.0, 4.8, 0.008, (105.0, 28.0)),
            VehicleKind::Rickshaw => (0.7, 1.1, 0.014, (6.5, 3.5)),
            VehicleKind::Caravan => (2.9, 1.9, 0.011, (30.0, 11.0)),
            VehicleKind::Motorbike => (0.25, 0.42, 0.016, (6.0, 3.0)),
        };
        let mut c = Self {
            mass: if v.weight > 0.0 { v.weight as f64 } else { mass } * 1000.0,
            drag: if v.height > 0.0 && v.width > 0.0 && matches!(v.kind, VehicleKind::Truck | VehicleKind::Van) {
                v.height as f64 * v.width as f64 * 0.58
            } else {
                drag
            },
            roll,
            back: if electric { 0.62 } else { 0.0 },
            base: 350.0,
            scale: 1.0,
            holds: v.holds as f64,
            electric,
        };
        // The use that the person knows is for a usual mix on a flat, mild day. The physics is set to give just that.
        let want = match v.per_100 {
            p if p > 0.0 => p as f64,
            _ if electric => usual.0,
            _ => usual.1,
        };
        let mild = Weather::default();
        let mix =
            c.uses(40_000.0, 40_000.0 / 8.5, 0.0, 0.0, &mild) + c.uses(60_000.0, 60_000.0 / 25.0, 0.0, 0.0, &mild);
        c.scale = want / mix;
        c
    }

    /// The units used on a piece: metres, seconds, metres up and down. Less than 0 when more comes back than goes out.
    pub fn uses(&self, metres: f64, seconds: f64, up: f64, down: f64, w: &Weather) -> f64 {
        if metres <= 0.0 {
            return 0.0;
        }
        let t = w.celsius as f64;
        let speed = (metres / seconds.max(0.1)).clamp(0.5, 60.0);
        let air = 1.204 * 293.0 / (273.0 + t.clamp(-60.0, 60.0));
        let against = (speed + w.wind as f64).max(0.0);
        let drag = 0.5 * air * self.drag * against * against * metres;
        let roll = self.roll * (1.0 + (20.0 - t).clamp(0.0, 40.0) * 0.006) * self.mass * G * metres;
        // Every stop in a town costs a part of the speed that was gained. Slow driving stands for many stops.
        let stops = if speed < 14.0 { metres / 350.0 } else { metres / 8000.0 };
        let brake = 0.5 * self.mass * speed.max(8.0).powi(2) * stops * (1.0 - self.back * 0.8);
        // Heating takes much from a battery and nothing from an engine. Cooling takes from both.
        let warm = if self.electric {
            (17.0 - t).clamp(0.0, 40.0) * 120.0
        } else {
            0.0
        };
        let cool = (t - 24.0).clamp(0.0, 25.0) * 80.0;
        let level = (drag + roll + brake) / 0.88 + (self.base + warm + cool) * seconds;
        let lift = self.mass * G * (up / 0.88 - down * self.back);
        // Without a battery the way down can save what rolling takes and not more.
        let whole = if self.electric {
            level + lift
        } else {
            (level + lift - self.mass * G * down * 0.8).max(level * 0.15)
        };
        whole / KWH * self.scale
    }

    /// What the battery can give on such a day.
    pub fn usable(&self, w: &Weather) -> f64 {
        if self.electric {
            self.holds * (1.0 - (20.0 - w.celsius as f64).clamp(0.0, 45.0) * 0.006)
        } else {
            self.holds
        }
    }
}

/// The energy of streets as the cost of a search.
#[derive(Clone, Copy, Debug)]
pub struct Drain {
    pub car: Car,
    pub weather: Weather,
    /// Count the way back too.
    pub there_and_back: bool,
}

impl Drain {
    pub fn least(&self) -> f32 {
        0.0
    }

    pub fn cost(&self, net: &Net, way: u32, seconds: f32) -> f32 {
        let s = &net.streets[(way >> 1) as usize];
        let (up, down) = if way & 1 == 0 { (s.up, s.down) } else { (s.down, s.up) };
        let (up, down) = (up as f64 / 10.0, down as f64 / 10.0);
        let one = |u, d| self.car.uses(s.long as f64, seconds as f64, u, d, &self.weather);
        // A search cannot count backwards, so a long way down is free but gives nothing.
        let mut e = one(up, down).max(0.0);
        if self.there_and_back {
            e += one(down, up).max(0.0);
        }
        e as f32
    }
}

/// Units used from the start to each point of the line.
pub fn use_along(f: &Found, car: &Car, w: &Weather) -> Vec<f64> {
    let along = super::along(&f.line);
    let mut out = vec![0.0; f.line.len()];
    let mut sum = 0.0;
    let known = f.heights.len() == f.line.len();
    let mut level = f.heights.first().copied().unwrap_or(0.0) as f64;
    let mut at = 0;
    for p in &f.pieces {
        for i in p.from as usize..p.to as usize {
            let m = along[i + 1] - along[i];
            let t = if p.metres > 0.0 { p.seconds * m / p.metres } else { 0.0 };
            // Heights shake, so a climb counts only when it is more than 2 m.
            let h = if known { f.heights[i + 1] as f64 } else { level };
            let d = if (h - level).abs() > 2.0 { h - level } else { 0.0 };
            if d != 0.0 {
                level = h;
            }
            sum += car.uses(m, t, d.max(0.0), (-d).max(0.0), w);
            out[i + 1] = sum;
            at = i + 1;
        }
    }
    out.iter_mut().skip(at + 1).for_each(|o| *o = sum);
    out
}

pub fn trip_use(f: &Found, car: &Car, w: &Weather) -> f64 {
    use_along(f, car, w).last().copied().unwrap_or(0.0)
}

/// A place to charge.
#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Charger {
    pub at: Point,
    /// The most that it gives, in kW.
    pub kw: f32,
    pub plugs: Vec<String>,
    /// For a kWh, when it is known.
    pub price: Option<f64>,
}

/// How somebody wants to charge.
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Charging {
    /// The charge at the start, and the lowest that is ever allowed, from 0 to 1.
    pub start: f64,
    pub lowest: f64,
    /// The charge that must be left at the target.
    pub arrive: f64,
    /// The most that the vehicle takes, in kW.
    pub most_kw: f32,
    pub weather: Weather,
}

impl Default for Charging {
    fn default() -> Self {
        Self {
            start: 0.8,
            lowest: 0.1,
            arrive: 0.1,
            most_kw: 100.0,
            weather: Weather::default(),
        }
    }
}

/// One stop to charge. Charges are from 0 to 1.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct ChargeStop {
    /// Which of the chargers.
    pub charger: usize,
    /// Metres from the start.
    pub metres: f64,
    pub come: f64,
    pub leave: f64,
    /// Seconds at the plug.
    pub seconds: f64,
    pub price: Option<f64>,
}

#[derive(Clone, PartialEq, Debug, Default, Serialize, Deserialize)]
pub struct ChargePlan {
    pub stops: Vec<ChargeStop>,
    /// The charge at the target.
    pub arrive: f64,
    /// Driving and charging.
    pub seconds: f64,
}

/// The share of its best power that a battery takes at a charge from 0 to 1.
fn takes(charge: f64) -> f64 {
    match charge {
        c if c < 0.5 => 1.0,
        c if c < 0.8 => 1.0 - (c - 0.5) * 1.6,
        c => (0.52 - (c - 0.8) * 2.1).max(0.1),
    }
}

/// Seconds to charge from one level to another.
pub fn charge_seconds(from: f64, to: f64, holds: f64, kw: f64, w: &Weather) -> f64 {
    let slow = 1.0 - (15.0 - w.celsius as f64).clamp(0.0, 35.0) * 0.012;
    let steps = 40;
    let step = (to - from).max(0.0) / steps as f64;
    let sum: f64 = (0..steps).map(|i| step / takes(from + step * (i as f64 + 0.5))).sum();
    sum * holds / (kw * slow).max(0.5) * 3600.0
}

/// A stop that could be made: where it is along the way, what it adds, and how fast it charges.
#[derive(Clone, Copy, Debug)]
pub struct Near {
    pub charger: usize,
    pub metres: f64,
    /// Units used from the start of the way to here.
    pub used: f64,
    /// Seconds from the start of the way to here.
    pub seconds: f64,
    /// Units and seconds from the way to the charger. The same again back.
    pub side: (f64, f64),
    pub kw: f64,
    pub price: Option<f64>,
}

/// Minutes that are lost at each stop, for parking and the plug.
const PLUG: f64 = 240.0;

/// The quickest stops for a way: never under the lowest charge, and enough at the end. The stops must be in the order of the
/// way. Nothing when it cannot be done.
pub fn best_stops(near: &[Near], used: f64, seconds: f64, holds: f64, c: &Charging) -> Option<ChargePlan> {
    if holds <= 0.0 {
        return None;
    }
    let level = |x: f64| (x * 100.0).floor().clamp(0.0, 100.0) as usize;
    // Best time to be at a charger with a charge of so many whole percent, and how it came to be.
    type From = Option<(usize, usize, f64)>;
    #[derive(Clone, Copy)]
    struct At {
        time: f64,
        charge: f64,
        from: From,
    }
    let mut at: Vec<Vec<Option<At>>> = vec![vec![None; 101]; near.len()];
    let mut end: Option<(f64, f64, From)> = None;
    let (lowest, arrive) = (c.lowest.clamp(0.0, 0.9), c.arrive.clamp(0.0, 0.95).max(c.lowest));
    let start = c.start.clamp(0.0, 1.0);
    // Arrivals from the start.
    let left = start - used / holds;
    if left >= arrive {
        end = Some((seconds, left, None));
    }
    for (j, n) in near.iter().enumerate() {
        let left = start - (n.used + n.side.0) / holds;
        if left >= lowest {
            at[j][level(left)] = Some(At {
                time: n.seconds + n.side.1,
                charge: left,
                from: None,
            });
        }
    }
    for i in 0..near.len() {
        let n = near[i];
        for l in 0..=100 {
            let Some(here) = at[i][l] else { continue };
            if end.is_some_and(|e| here.time >= e.0) {
                continue;
            }
            // Leave with just enough for one of the next stops or the end, or with 80 or 100 percent.
            let go = |to: f64, targets: &mut dyn FnMut(f64, f64)| {
                let to = to.max(here.charge);
                if to <= 1.0 {
                    let t = charge_seconds(here.charge, to, holds, n.kw, &c.weather);
                    targets(to, here.time + PLUG + t);
                }
            };
            #[allow(clippy::needless_range_loop)] // the last number is the end of the way
            for j in i + 1..=near.len() {
                let (need, drive, least) = match near.get(j) {
                    Some(m) => (
                        m.used - n.used + n.side.0 + m.side.0,
                        m.seconds - n.seconds + n.side.1 + m.side.1,
                        lowest,
                    ),
                    None => (used - n.used + n.side.0, seconds - n.seconds + n.side.1, arrive),
                };
                let need = need / holds;
                for to in [need + least + 1e-9, 0.8, 1.0] {
                    if to < need + least {
                        continue;
                    }
                    go(to, &mut |leave, time| {
                        let (left, time) = (leave - need, time + drive);
                        if left < least {
                            return;
                        }
                        let from = Some((i, l, leave));
                        if j == near.len() {
                            if end.is_none_or(|e| time < e.0) {
                                end = Some((time, left, from));
                            }
                        } else {
                            let slot = &mut at[j][level(left)];
                            if slot.is_none_or(|s| time < s.time) {
                                *slot = Some(At {
                                    time,
                                    charge: left,
                                    from,
                                });
                            }
                        }
                    });
                }
            }
        }
    }
    let (time, left, mut from) = end?;
    let mut stops = vec![];
    while let Some((i, l, leave)) = from {
        let a = at[i][l]?;
        let n = near[i];
        stops.push(ChargeStop {
            charger: n.charger,
            metres: n.metres,
            come: a.charge,
            leave,
            seconds: charge_seconds(a.charge, leave, holds, n.kw, &c.weather),
            price: n.price.map(|p| p * (leave - a.charge) * holds),
        });
        from = a.from;
    }
    stops.reverse();
    Some(ChargePlan {
        stops,
        arrive: left,
        seconds: time,
    })
}

/// The chargers beside a way that the vehicle can use, the quickest of those that lie close together, at most 80.
pub fn near_way(f: &Found, v: &Vehicle, chargers: &[Charger], c: &Charging, used: &[f64]) -> Vec<Near> {
    let along = super::along(&f.line);
    let time = super::seconds_along(f);
    let whole = along.last().copied().unwrap_or(0.0);
    let per_metre = used.last().copied().unwrap_or(0.0).max(0.0) / whole.max(1.0);
    let index = crate::route::Finder::new(&f.line, 3_000.0);
    let mut out: Vec<Near> = vec![];
    for (i, ch) in chargers.iter().enumerate() {
        let fits = v.plugs.is_empty() || ch.plugs.is_empty() || ch.plugs.iter().any(|p| v.plugs.contains(p));
        if !fits || ch.kw <= 0.0 {
            continue;
        }
        let Some((off, _, k, part)) = index.nearest(&f.line, ch.at) else {
            continue;
        };
        if off > 3_000.0 {
            continue;
        }
        let part_of = |l: &[f64]| l[k] + (l[(k + 1).min(l.len() - 1)] - l[k]) * part;
        let road = off * 1.4;
        out.push(Near {
            charger: i,
            metres: part_of(&along),
            used: part_of(used),
            seconds: part_of(&time),
            side: (road * per_metre * 1.2, road / 9.0),
            kw: ch.kw.min(c.most_kw) as f64,
            price: ch.price,
        });
    }
    out.sort_by(|a, b| a.metres.total_cmp(&b.metres));
    // One stretch of the way keeps its two best.
    let step = (whole / 40.0).max(3_000.0);
    let worth = |n: &Near| n.kw / (1.0 + n.side.1 / 600.0);
    let mut kept: Vec<Near> = vec![];
    for n in out {
        let same: Vec<usize> = (0..kept.len())
            .filter(|&i| (kept[i].metres / step) as u64 == (n.metres / step) as u64)
            .collect();
        if same.len() < 2 {
            kept.push(n);
        } else if let Some(&w) = same
            .iter()
            .min_by(|&&a, &&b| worth(&kept[a]).total_cmp(&worth(&kept[b])))
        {
            if worth(&n) > worth(&kept[w]) {
                kept.remove(w);
                kept.push(n);
            }
        }
    }
    kept
}

impl super::Roads {
    /// A way with the stops to charge on it. The charge is counted again on the real way to and from each charger, so it never
    /// goes under the lowest one that was set.
    pub fn charged(
        &mut self,
        trip: &super::Trip,
        chargers: &[Charger],
        c: &Charging,
        stop: &crate::Stop,
    ) -> Result<(Found, ChargePlan)> {
        let v = trip.vehicle.clone().unwrap_or(Vehicle {
            fuel: Fuel::Electric,
            holds: 50.0,
            ..Default::default()
        });
        let car = Car::of(&v);
        let holds = car.usable(&c.weather);
        let mut trip = trip.clone();
        trip.extra.most = 1;
        trip.vehicle = Some(v.clone());
        let plain = self.ways(&trip, stop)?.remove(0);
        let used = use_along(&plain, &car, &c.weather);
        let near = near_way(&plain, &v, chargers, c, &used);
        let along = super::along(&plain.line);
        let ends: Vec<f64> = plain.legs.iter().map(|l| along[l.to as usize]).collect();
        // What is planned from the straight numbers can be a little too little on the real way. Then it is planned with more.
        let mut more = 0.0;
        for _ in 0..8 {
            let safe = Charging {
                lowest: c.lowest + more,
                arrive: c.arrive.max(c.lowest) + more,
                ..c.clone()
            };
            let all = used.last().copied().unwrap_or(0.0);
            let Some(plan) = best_stops(&near, all, plain.seconds, holds, &safe) else {
                break;
            };
            // The chargers go between the stops of the trip.
            let mut stops = vec![trip.stops[0]];
            let mut silent = vec![false];
            let mut which = vec![None];
            let mut next = plan.stops.iter().enumerate().peekable();
            for (i, &end) in ends.iter().enumerate() {
                while let Some((n, s)) = next.next_if(|(_, s)| s.metres <= end || i + 1 == ends.len()) {
                    stops.push(chargers[s.charger].at);
                    silent.push(false);
                    which.push(Some(n));
                }
                stops.push(trip.stops[i + 1]);
                silent.push(trip.extra.silent.get(i + 1).copied().unwrap_or(false));
                which.push(None);
            }
            let mut real = trip.clone();
            real.stops = stops;
            real.extra.silent = silent;
            let found = if plan.stops.is_empty() {
                plain.clone()
            } else {
                self.ways(&real, stop)?.remove(0)
            };
            match counted(&found, &plan, &which, &car, holds, c, chargers) {
                Ok(p) => return Ok((found, p)),
                Err(short) => more += short + 0.01,
            }
        }
        Err(Error::Nothing("there are not enough chargers on this way".into()))
    }
}

/// Goes along the real way and counts the charge. Tells how much was missing when it fell too low.
fn counted(
    f: &Found,
    plan: &ChargePlan,
    which: &[Option<usize>],
    car: &Car,
    holds: f64,
    c: &Charging,
    chargers: &[Charger],
) -> std::result::Result<ChargePlan, f64> {
    let used = use_along(f, car, &c.weather);
    let along = super::along(&f.line);
    let mut out = ChargePlan {
        seconds: f.seconds,
        ..Default::default()
    };
    let mut charge = c.start;
    let mut from = 0;
    for (i, l) in f.legs.iter().enumerate() {
        let to = l.to as usize;
        // The lowest point can be on the way, before a slope down.
        let low = used[from..=to].iter().fold(0.0f64, |m, u| m.max(u - used[from]));
        let least = if i + 1 == f.legs.len() {
            c.arrive.max(c.lowest)
        } else {
            c.lowest
        };
        let left = charge - (used[to] - used[from]) / holds;
        let short = (least - left).max(c.lowest - (charge - low / holds));
        if short > 1e-9 {
            return Err(short);
        }
        charge = left.min(1.0);
        from = to;
        if let Some(s) = which.get(i + 1).copied().flatten().and_then(|n| plan.stops.get(n)) {
            let leave = s.leave.max(charge);
            let kw = chargers[s.charger].kw.min(c.most_kw) as f64;
            let seconds = charge_seconds(charge, leave, holds, kw, &c.weather);
            out.stops.push(ChargeStop {
                charger: s.charger,
                metres: along[to],
                come: charge,
                leave,
                seconds,
                price: chargers[s.charger].price.map(|p| p * (leave - charge) * holds),
            });
            out.seconds += seconds + PLUG;
            charge = leave;
        }
    }
    out.arrive = charge;
    Ok(out)
}

/// One fill of the fuel book.
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Fill {
    /// Kilometres on the clock.
    pub km: f64,
    pub units: f64,
    pub money: f64,
    /// Whether it was filled to the top.
    pub full: bool,
}

/// Units and money for 100 km, from full to full, so that a half fill between does no harm. Needs two full ones.
pub fn learnt_use(fills: &[Fill]) -> Result<(f64, f64)> {
    let mut l: Vec<&Fill> = fills.iter().filter(|f| f.km.is_finite() && f.units > 0.0).collect();
    l.sort_by(|a, b| a.km.total_cmp(&b.km));
    let first = l.iter().position(|f| f.full);
    let last = l.iter().rposition(|f| f.full);
    let (Some(a), Some(b)) = (first, last) else {
        return Err(Error::Nothing("two full fills are needed".into()));
    };
    let km = l[b].km - l[a].km;
    if km <= 0.0 {
        return Err(Error::Nothing("two full fills are needed".into()));
    }
    let (units, money) = l[a + 1..=b]
        .iter()
        .fold((0.0, 0.0), |s, f| (s.0 + f.units, s.1 + f.money));
    Ok((units / km * 100.0, money / km * 100.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn car() -> Vehicle {
        Vehicle {
            fuel: Fuel::Electric,
            per_100: 17.0,
            holds: 60.0,
            weight: 1.9,
            ..Default::default()
        }
    }

    #[test]
    fn the_use_is_the_one_that_is_known_and_grows_with_speed_cold_and_climb() {
        let c = Car::of(&car());
        let mild = Weather::default();
        let mix =
            c.uses(40_000.0, 40_000.0 / 8.5, 0.0, 0.0, &mild) + c.uses(60_000.0, 60_000.0 / 25.0, 0.0, 0.0, &mild);
        assert!((mix - 17.0).abs() < 1e-6);
        let hundred = |kmh: f64, up: f64, down: f64, t: f32| {
            let w = Weather { celsius: t, wind: 0.0 };
            c.uses(100_000.0, 100_000.0 / (kmh / 3.6), up, down, &w)
        };
        assert!(hundred(130.0, 0.0, 0.0, 20.0) > hundred(90.0, 0.0, 0.0, 20.0) * 1.4);
        assert!(hundred(90.0, 0.0, 0.0, -10.0) > hundred(90.0, 0.0, 0.0, 20.0) * 1.15);
        // 1,000 m up is 1.9 t lifted: about 5 kWh at the wheels. The way down gives more than half of it back.
        let up = hundred(90.0, 1000.0, 0.0, 20.0) - hundred(90.0, 0.0, 0.0, 20.0);
        let down = hundred(90.0, 0.0, 0.0, 20.0) - hundred(90.0, 0.0, 1000.0, 20.0);
        assert!((4.0..8.0).contains(&up), "{up}");
        assert!(down > up * 0.4 && down < up, "{down} {up}");
    }

    #[test]
    fn stops_never_go_under_the_lowest_charge_and_take_the_least_time() {
        // 600 km with 18 kWh for 100 km, a charger each 60 km.
        let holds = 60.0;
        let near: Vec<Near> = (1..10)
            .map(|i| Near {
                charger: i,
                metres: i as f64 * 60_000.0,
                used: i as f64 * 10.8,
                seconds: i as f64 * 2400.0,
                side: (0.1, 60.0),
                kw: if i % 3 == 0 { 100.0 } else { 40.0 },
                price: Some(20.0),
            })
            .collect();
        for (start, lowest, arrive) in [(0.9, 0.1, 0.1), (0.5, 0.15, 0.4), (1.0, 0.05, 0.2)] {
            let c = Charging {
                start,
                lowest,
                arrive,
                ..Default::default()
            };
            let p = best_stops(&near, 108.0, 24_000.0, holds, &c).unwrap();
            let (mut charge, mut used, mut off) = (start, 0.0, 0.0);
            for s in &p.stops {
                let n = near.iter().find(|n| n.charger == s.charger).unwrap();
                charge -= (n.used - used + off + n.side.0) / holds;
                assert!((charge - s.come).abs() < 1e-6 && charge >= lowest - 1e-9, "{charge}");
                assert!(s.leave <= 1.0 && s.leave >= charge);
                (charge, used, off) = (s.leave, n.used, n.side.0);
            }
            charge -= (108.0 - used + off) / holds;
            assert!((charge - p.arrive).abs() < 1e-6 && charge >= arrive - 1e-9);
            // The quick ones are worth it.
            assert!(p.stops.iter().filter(|s| s.charger % 3 == 0).count() * 2 >= p.stops.len());
        }
        let none = Charging {
            start: 0.15,
            lowest: 0.1,
            ..Default::default()
        };
        assert!(best_stops(&near, 108.0, 24_000.0, holds, &none).is_none());
    }

    #[test]
    fn the_use_from_five_fills() {
        let f = |km, units, full| Fill {
            km,
            units,
            money: units * 100.0,
            full,
        };
        let l = [
            f(1000.0, 30.0, true),
            f(1400.0, 28.0, true),
            f(1700.0, 10.0, false),
            f(2000.0, 32.0, true),
            f(2500.0, 35.0, true),
        ];
        let (units, money) = learnt_use(&l).unwrap();
        assert!((units - 7.0).abs() < 1e-9 && (money - 700.0).abs() < 1e-6);
        assert!(learnt_use(&l[..1]).is_err());
    }
}
