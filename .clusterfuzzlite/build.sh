#!/bin/bash -eu
# ClusterFuzzLite build step (ADR 0034): builds every `cargo-fuzz` target of the repository and copies the binaries to $OUT.
# A package with fuzz targets adds its native crate (the directory that holds `fuzz/`) to CRATES. The C targets of `http` and
# `json` are not part of it yet (they need the C toolchain of `lua tools/run.lua fuzz`).
CRATES="packages/net/native"

export LUA_LIB=/opt/hecate-toolchain/lib
# The pinned stable toolchain of packages/net/native/rust-toolchain.toml cannot build a fuzz target: cargo-fuzz needs nightly.
export RUSTUP_TOOLCHAIN=nightly
# The builder links with GNU ld, which reads a static library once, from left to right: the `-llua` that the build script of
# the fuzz crate emits comes before the libraries that need the Lua symbols and pulls nothing. Link arguments given to rustc
# come after them: repeat the library there (the repository's own fuzz build uses the linker of Rust, which has no such order).
export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-L$LUA_LIB -C link-arg=-llua -C link-arg=-lm -C link-arg=-ldl"

for crate in $CRATES; do
  (
    cd "$SRC/hecate/$crate"
    cargo fuzz build -O
    # One binary per [[bin]] of the fuzz crate (the first `name` of the manifest is the package), written by cargo-fuzz to
    # fuzz/target/<triple>/release/.
    for bin in $(sed -n 's/^name = "\(.*\)"$/\1/p' fuzz/Cargo.toml | tail -n +2); do
      cp "fuzz/target/x86_64-unknown-linux-gnu/release/$bin" "$OUT/"
    done
  )
done
