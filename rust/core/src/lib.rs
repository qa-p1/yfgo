//! All thinking about map data. No network and no clock of its own, so every part can be tested.
//! Points are `(lon, lat)` in degrees, distances in metres, times in seconds, moments in Unix seconds.
pub mod guide;
#[path = "match/mod.rs"]
pub mod matching;
pub mod route;
pub mod transit;
pub mod types;

pub use types::*;

/// The version that the app shows beside its own.
pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
