#!/bin/bash -eu
# ClusterFuzzLite build step (ADR 0034): builds every `cargo-fuzz` target of the repository and copies the binaries to $OUT.
# A package with fuzz targets adds its native crate (the directory that holds `fuzz/`) to CRATES. The C targets of `json`
# (`decode`, `decode_limits`) and `http` (`parse`) are listed in C_TARGETS as `<package>:<target>`: each is the file
# `packages/<package>/csrc/fuzz/<target>.c`, which includes the module's own source, linked with the static Lua library of
# the toolchain, the extra sources of `extra_sources.txt` beside it and the seeds of `seeds/` (the same files that
# `lua tools/run.lua fuzz` builds and runs).
CRATES="packages/net/native"
C_TARGETS="json:decode json:decode_limits http:parse"

export LUA_LIB=/opt/hecate-toolchain/lib
# The pinned stable toolchain of packages/net/native/rust-toolchain.toml cannot build a fuzz target: cargo-fuzz needs nightly.
export RUSTUP_TOOLCHAIN=nightly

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

# The C targets: $CC, $CFLAGS (the sanitizer of the run) and $LIB_FUZZING_ENGINE are those that ClusterFuzzLite sets.
for entry in $C_TARGETS; do
  package="${entry%%:*}"
  name="${entry##*:}"
  directory="$SRC/hecate/packages/$package/csrc/fuzz"
  extra=""
  if [ -f "$directory/extra_sources.txt" ]; then
    for source in $(cat "$directory/extra_sources.txt"); do extra="$extra $SRC/hecate/packages/$package/$source"; done
  fi
  # shellcheck disable=SC2086
  $CC $CFLAGS -std=c11 -I/opt/hecate-toolchain/include -o "$OUT/${package}_${name}" "$directory/$name.c" $extra \
    /opt/hecate-toolchain/lib/liblua.a $LIB_FUZZING_ENGINE -lm -ldl
  if [ -d "$directory/seeds" ] && [ -n "$(ls -A "$directory/seeds")" ]; then
    (cd "$directory/seeds" && zip -q -r "$OUT/${package}_${name}_seed_corpus.zip" .)
  fi
done
