#!/bin/sh
# Builds the Rust library for iPhone (target/aarch64-apple-ios/release/
# libsentei_ffi.a) and writes its Swift side to ios/Generated (not kept in
# git). Run it on a Mac before XcodeGen: Xcode links the library and compiles
# the generated Swift with the app.
set -eu
cd "$(dirname "$0")/.."

# Same as the app's deployment target in ios/project.yml.
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --release --locked --target aarch64-apple-ios -p sentei-ffi

# The bindings come from the metadata inside the library. The generator runs
# on the Mac itself, as a debug build: quick to compile, and it is not shipped.
out=ios/Generated
rm -rf "$out"
mkdir -p "$out"
cargo run --locked -p sentei-ffi --bin uniffi-bindgen -- generate \
  --library target/aarch64-apple-ios/release/libsentei_ffi.a \
  --language swift \
  --out-dir "$out"
# Swift finds a C module by this name in its include paths.
mv "$out/sentei_ffiFFI.modulemap" "$out/module.modulemap"
