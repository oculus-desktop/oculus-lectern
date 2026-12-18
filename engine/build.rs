// Give the cdylib a SONAME, so the UI records "liblectern_engine.so" rather than a build-tree path.
fn main() {
    println!("cargo:rustc-cdylib-link-arg=-Wl,-soname,liblectern_engine.so");
}
