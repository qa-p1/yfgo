//! All thinking about map data. No network and no clock of its own, so every part can be tested.
//! Points are `(lon, lat)` in degrees, distances in metres, times in seconds, moments in Unix seconds.
pub mod area;
pub mod codes;
pub mod drawn;
pub mod files;
pub mod geo;
pub mod guide;
pub mod heights;
pub mod holidays;
pub mod hours;
pub mod link;
pub mod make;
mod many;
#[path = "match/mod.rs"]
pub mod matching;
pub mod mvt;
pub mod omt;
pub mod pack;
pub mod route;
pub mod search;
pub mod sign;
pub mod sky;
#[cfg(test)]
mod testing;
pub mod tiles;
pub mod transit;
pub mod types;
pub mod view;
pub mod visits;
pub mod zones;

pub use tiles::Tiles;
pub use types::*;

/// The version that the app shows beside its own.
pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
