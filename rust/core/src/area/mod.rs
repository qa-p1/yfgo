//! Any shape, any size: which pieces of a map file lie inside a shape, how many bytes they are, and which bytes to ask for.
//! The whole planet is one file; nothing but the wanted pieces is ever loaded.
pub mod borders;
pub mod format;
pub mod kept;
pub mod shape;
pub mod sums;
pub mod write;

pub use format::{number, Entry, Head, Pack, Writer};
pub use kept::{pieces, ranges, Kept, Pieces, Source, Step};
pub use shape::Shape;
pub use write::{changed, write_region, Go, Job, Plan, Progress};
