//! Sentences: "cafes within 5 minutes walk of a metro", "pharmacy open now", "28.6129, 77.2295".
use crate::search::find::{Answer, Ask, Index};
use crate::Stop;

/// One thing that was understood. It can be taken away.
#[derive(Clone, Debug, PartialEq)]
pub struct Chip {
    pub text: String,
}

pub(crate) fn find(index: &Index, ask: &Ask, stop: &Stop) -> Answer {
    index.names(&ask.words, ask, ask.from(), stop)
}
