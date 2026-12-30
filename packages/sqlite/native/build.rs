//! A worker thread outlives the call that started it: on Linux the module is marked `nodelete`, so that `dlclose` (at
//! `lua_close`) cannot unload the code a detached worker still runs. (`hecate.core.require_native` keeps the module loaded
//! on the other platforms, which have no such linker flag.)

fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux") {
        println!("cargo:rustc-link-arg-cdylib=-Wl,-z,nodelete");
    }
}
