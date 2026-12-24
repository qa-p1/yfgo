//! What every long call and every error shares.
use flutter_rust_bridge::frb;

/// A flag that ends a long call. A newer request sets it for the one before.
#[frb(opaque)]
#[derive(Clone, Default)]
pub struct YfStop {
    pub(crate) inner: yfgo_core::Stop,
}

impl YfStop {
    #[frb(sync)]
    pub fn new() -> Self {
        Self::default()
    }
    #[frb(sync)]
    pub fn stop(&self) {
        self.inner.stop();
    }
    #[frb(sync)]
    pub fn stopped(&self) -> bool {
        self.inner.stopped()
    }
}

/// What went wrong. `code` is one of `file`, `broken`, `nothing`, `full`, `stopped`. The text is for the log, never for the
/// screen.
#[derive(Clone, Debug)]
pub struct YfError {
    pub code: String,
    pub text: String,
}

impl From<yfgo_core::Error> for YfError {
    fn from(e: yfgo_core::Error) -> Self {
        Self {
            code: e.code().into(),
            text: e.to_string(),
        }
    }
}

/// Bytes `from` to `to` (not included) of a file somewhere.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct YfRange {
    pub from: i64,
    pub to: i64,
}

pub(crate) fn ranges(l: Vec<std::ops::Range<u64>>) -> Vec<YfRange> {
    l.into_iter()
        .map(|r| YfRange {
            from: r.start as i64,
            to: r.end as i64,
        })
        .collect()
}
