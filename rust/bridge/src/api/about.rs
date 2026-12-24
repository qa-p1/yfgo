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
