#!/bin/sh
# Builds and packages the Linux release INSIDE a container (run by .github/workflows/release.yml with `docker run`, the
# checkout mounted at /work; it also runs on a developer machine with docker, same result):
#
#   docker run --rm -v "$PWD:/work" -w /work -e CI=true -e RELEASE_VERSION=0.1.0-1 almalinux:8 sh tools/ci/release-linux-build.sh glibc
#   docker run --rm -v "$PWD:/work" -w /work -e CI=true -e RELEASE_VERSION=0.1.0-1 alpine:3.20  sh tools/ci/release-linux-build.sh musl
#   docker run --rm -v "$PWD:/work" -w /work -e CI=true -e RELEASE_VERSION=0.1.0-1 almalinux:8 sh tools/ci/release-linux-build.sh rocks-glibc
#
# glibc (AlmaLinux 8, glibc 2.28, the floor of the release: older than every supported Debian, Ubuntu and RHEL): the
#   dynamic executable, then the archive, the .deb, the .rpm and the Arch package, all of that one executable.
# natives-musl (Alpine 3.20): the native modules of the rocks (`build-native`) built against musl, collected under
#   .hecate/release/natives-musl/ (`hecate/<package>/<module>.so`), to ship in the Linux binary rocks beside the glibc builds: LuaRocks
#   names a Linux rock `linux-<cpu>` whatever the libc, and `core.require_native` falls back to the `_musl` file (OQ-166).
# rocks-glibc (the same AlmaLinux 8 image): the binary rocks of the packages with a native module (`pack-rock`, with
#   `--max-glibc=2.28`: a module that needs a newer glibc fails the task), instead of the executable, with the musl builds of
#   `natives-musl` (`--musl-dir`; REQUIRE_MUSL=1 makes their absence an error). Output: .hecate/release/rocks/.
# musl (Alpine 3.20): the executable linked statically (`build-cli --static`), then the .apk.
#
# The logic is in the tasks (`build-cli`, `package-cli`); this script only provisions the container. Output:
# .hecate/release/dist-<flavour>/ (the packages and their .sha256). Environment: RELEASE_VERSION (X.Y.Z[pre]-R, required),
# HOST_UID and HOST_GID (optional: who owns the files written under .hecate/ when the script ends).
set -eu

flavour="${1:?usage: release-linux-build.sh glibc|musl|rocks-glibc|natives-musl}"
# The base system of the flavour: the rocks are built on the one of the glibc executable and the musl natives on the one of
# the musl executable; each shares the toolchain directory of its base.
case "$flavour" in
  rocks-glibc) base=glibc ;;
  natives-musl) base=musl ;;
  *) base="$flavour" ;;
esac
: "${RELEASE_VERSION:?RELEASE_VERSION is required}"
root=$(pwd)
toolchain="$root/.hecate/toolchain-$base"
build="$root/.hecate/release/build-$flavour"
dist="$root/.hecate/release/dist-$flavour"

if [ -n "${HOST_UID:-}" ]; then
  # The mounted checkout belongs to the runner user, the container runs as root: give the new files back.
  trap 'chown -R "$HOST_UID:${HOST_GID:-$HOST_UID}" "$root/.hecate" 2>/dev/null || true' EXIT
fi

case "$flavour" in
  glibc|rocks-glibc)
    # `--allowerasing`: the image may carry curl-minimal, which conflicts with curl.
    dnf -y install --allowerasing gcc make cmake git curl tar gzip unzip which binutils findutils diffutils zstd rpm-build ca-certificates
    ;;
  musl|natives-musl)
    # bash: the bootstrap script is a bash script; linux-headers: libuv.
    apk add --no-cache build-base cmake git curl tar gzip unzip bash binutils zstd linux-headers ca-certificates coreutils findutils
    # The Rust encoder is linked into a static executable together with the system musl: it must not carry its own
    # libc (rustc's musl targets default to crt-static, which bundles one into a staticlib).
    export RUSTFLAGS="-C target-feature=-crt-static"
    ;;
  *) echo "unknown flavour: $flavour" >&2; exit 2 ;;
esac

# The checkout is owned by another user than root.
git config --global --add safe.directory '*'

echo "::group::Lua toolchain"
if [ ! -x "$toolchain/bin/lua" ]; then
  bash tools/bootstrap/bootstrap.sh --prefix "$toolchain"
fi
export PATH="$toolchain/bin:$PATH"
export LUA_DIR="$toolchain"
echo "::endgroup::"

echo "::group::Rust toolchain"
if ! command -v rustup >/dev/null 2>&1 && [ ! -x "$HOME/.cargo/bin/rustup" ]; then
  # rustup-init is pinned: a version and the sha256 of the executable of each host (published next to it by the Rust
  # project, copied here), never the unversioned `sh.rustup.rs` script run unchecked.
  rustup_version=1.28.2
  # An Alpine host (musl) cannot run the executable built for glibc ("not found": no loader), so the musl build is used.
  libc=gnu
  if ls /lib/ld-musl-*.so.1 >/dev/null 2>&1; then libc=musl; fi
  case "$(uname -m)-$libc" in
    x86_64-gnu) rustup_triple=x86_64-unknown-linux-gnu; rustup_sha256=20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c ;;
    aarch64-gnu | arm64-gnu) rustup_triple=aarch64-unknown-linux-gnu; rustup_sha256=e3853c5a252fca15252d07cb23a1bdd9377a8c6f3efa01531109281ae47f841c ;;
    x86_64-musl) rustup_triple=x86_64-unknown-linux-musl; rustup_sha256=e6599a1c7be58a2d8eaca66a80e0dc006d87bbcf780a58b7343d6e14c1605cb2 ;;
    aarch64-musl | arm64-musl) rustup_triple=aarch64-unknown-linux-musl; rustup_sha256=a97c8f56d7462908695348dd8c71ea6740c138ce303715793a690503a94fc9a9 ;;
    *) echo "no pinned rustup-init for $(uname -m) ($libc)" >&2; exit 1 ;;
  esac
  # The download is retried: a reset by the server (seen on 2026-12-05) must not fail a release build.
  # A loop and not `curl --retry-all-errors`: the curl of AlmaLinux 8 (7.61) does not know that option.
  mkdir -p "$root/.hecate"
  rustup_init="$root/.hecate/rustup-init"
  attempt=1
  until curl --proto '=https' --tlsv1.2 -sSf "https://static.rust-lang.org/rustup/archive/${rustup_version}/${rustup_triple}/rustup-init" -o "$rustup_init"; do
    if [ "$attempt" -ge 5 ]; then echo "cannot download rustup" >&2; exit 1; fi
    attempt=$((attempt + 1))
    sleep 5
  done
  if [ "$(sha256sum "$rustup_init" | cut -d' ' -f1)" != "$rustup_sha256" ]; then
    echo "checksum mismatch for rustup-init ${rustup_version} (${rustup_triple})" >&2
    exit 1
  fi
  chmod +x "$rustup_init"
  "$rustup_init" -y --profile minimal --default-toolchain none
fi
. "$HOME/.cargo/env"
# The toolchain pinned by rust-toolchain.toml, which cargo would not pick up from the repository root.
(cd packages/json/native && rustup toolchain install)
RUSTUP_TOOLCHAIN=$(sed -n 's/^channel *= *"\(.*\)"/\1/p' packages/json/native/rust-toolchain.toml)
export RUSTUP_TOOLCHAIN
cargo --version
echo "::endgroup::"

cc --version | head -n 1

if [ "$flavour" = natives-musl ]; then
  # Every package with a native module, built against musl and copied to one tree with the layout of `package.cpath`.
  natives="$root/.hecate/release/natives-musl"
  rm -rf "$natives"
  mkdir -p "$natives"
  luaver=$(lua -e 'io.write(_VERSION:match("%d+%.%d+"))')
  for package in net json doc http postgresql mysql sqlite; do
    echo "::group::build-native $package (musl)"
    if [ -f "packages/$package/native/rust-toolchain.toml" ]; then
      (cd "packages/$package/native" && rustup toolchain install)
      RUSTUP_TOOLCHAIN=$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "packages/$package/native/rust-toolchain.toml")
      export RUSTUP_TOOLCHAIN
    fi
    lua tools/run.lua build-native "$package"
    echo "::endgroup::"
  done
  (cd "$root/.hecate/rocks/lib/lua/$luaver" && find hecate -name '*.so' | while read -r file; do
    mkdir -p "$natives/$(dirname "$file")"
    cp "$file" "$natives/$file"
  done)
  find "$natives" -name '*.so' | sort
  [ -n "$(find "$natives" -name '*.so')" ] || { echo "no musl native module was built" >&2; exit 1; }
  # Each module loads into the interpreter of this system (Lua on musl): what the fallback of `core.require_native` relies on.
  # A native module may require Lua modules of its package when it opens (the decoder of `json` takes its markers): the
  # sources of the checkout are on the path.
  lua_path=""
  for dir in "$root"/packages/*/src; do lua_path="$lua_path$dir/?.lua;$dir/?/init.lua;"; done
  for module in hecate.net.tls_native hecate.json.native hecate.json.encoder_native hecate.doc.native hecate.http.native hecate.postgresql.native hecate.mysql.native hecate.sqlite.native; do
    lua -e "package.path = '$lua_path' .. package.path; package.cpath = '$natives/?.so'; assert(require('$module'))"
    echo "loads: $module"
  done
  exit 0
fi

if [ "$flavour" = rocks-glibc ]; then
  # Every package with a native module: Rust (`net`, `json`, `doc`, `postgresql`, `mysql`, `sqlite`; each pins its own toolchain) and C (`http`).
  rocks="$root/.hecate/release/rocks"
  rm -rf "$rocks"
  # The musl builds (job `natives-musl`) go in the same rock; the release requires them, a developer may leave them out.
  musl_arg=""
  if [ -d "$root/.hecate/release/natives-musl" ]; then
    musl_arg="--musl-dir=$root/.hecate/release/natives-musl"
  elif [ "${REQUIRE_MUSL:-}" = 1 ]; then
    echo "REQUIRE_MUSL is set and .hecate/release/natives-musl is missing" >&2
    exit 1
  fi
  for package in net json doc http postgresql mysql sqlite; do
    echo "::group::pack-rock $package"
    if [ -f "packages/$package/native/rust-toolchain.toml" ]; then
      (cd "packages/$package/native" && rustup toolchain install)
      RUSTUP_TOOLCHAIN=$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "packages/$package/native/rust-toolchain.toml")
      export RUSTUP_TOOLCHAIN
    fi
    # shellcheck disable=SC2086
    lua tools/run.lua pack-rock "$package" "--version=$RELEASE_VERSION" --max-glibc=2.28 "--out=$rocks" $musl_arg
    echo "::endgroup::"
  done
  ls -l "$rocks"
  exit 0
fi

echo "::group::build-cli"
static=""
if [ "$flavour" = musl ]; then static="--static"; fi
# shellcheck disable=SC2086
lua tools/run.lua build-cli --strict $static "--output=$build/hecate"
echo "::endgroup::"

# The executable must run in the container that built it (package-cli runs it to print the completions).
"$build/hecate" version
if command -v readelf >/dev/null 2>&1; then readelf -d "$build/hecate" | grep NEEDED || echo "no shared library needed"; fi

rm -rf "$dist"
if [ "$flavour" = glibc ]; then
  # The default of --max-glibc is the floor (2.28): a newer symbol version fails the task.
  lua tools/run.lua package-cli "--version=$RELEASE_VERSION" "--exe=$build/hecate" "--out=$dist"
  # The Arch package is x86_64 only (arm64 is the separate community port Arch Linux ARM); deb and rpm are built on both.
  formats="deb rpm archlinux"
  case "$(uname -m)" in aarch64|arm64) formats="deb rpm" ;; esac
  for format in $formats; do
    lua tools/run.lua package-cli "--version=$RELEASE_VERSION" "--exe=$build/hecate" "--out=$dist" "--format=$format"
  done
  rpm -qp --info "$dist"/*.rpm
  rpm -qp --list "$dist"/*.rpm
  rpm -qp --requires "$dist"/*.rpm
else
  lua tools/run.lua package-cli "--version=$RELEASE_VERSION" "--exe=$build/hecate" "--out=$dist" --format=apk --max-glibc=none
fi
ls -l "$dist"
