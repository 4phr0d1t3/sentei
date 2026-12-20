//! `cargo run -p sentei-ffi --bin uniffi-bindgen -- generate ...`: writes the
//! Swift side of the bindings from the compiled library.

fn main() {
    uniffi::uniffi_bindgen_main();
}
