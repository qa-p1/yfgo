//! Any shape, any size: which pieces of a map file lie inside a shape, how many bytes they are, and which bytes to ask for.
//! The whole planet is one file; nothing but the wanted pieces is ever loaded.
pub mod format;

pub use format::{number, Entry, Head, Pack, Writer};
