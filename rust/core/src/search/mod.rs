//! Finding places.
pub mod ask;
pub mod build;
pub mod find;
pub mod index;
pub mod kinds;
pub mod place;
pub mod rank;
pub mod words;

pub use build::{Builder, Street};
pub use find::{Address, Answer, Ask, Filter, Hit, Index, Yours};
pub use kinds::{kinds, Kind};
pub use place::{Place, PlaceId};
pub use rank::Why;
