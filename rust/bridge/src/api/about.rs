use flutter_rust_bridge::frb;

/// The version of the core.
#[frb(sync)]
pub fn core_version() -> String {
    yfgo_core::version().into()
}

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Bytes that are free where a folder is, and how large that disk is. Null when the system does not say.
#[frb(sync)]
pub fn yf_free_space(folder: String) -> Option<YfSpace> {
    let p = std::path::Path::new(&folder);
    Some(YfSpace {
        free: fs4::available_space(p).ok()? as i64,
        all: fs4::total_space(p).ok()? as i64,
    })
}

pub struct YfSpace {
    pub free: i64,
    pub all: i64,
}
