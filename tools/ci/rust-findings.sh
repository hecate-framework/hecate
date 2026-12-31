#!/usr/bin/env bash
# The SARIF reports of `cargo audit` and `cargo deny` on every Rust crate of a checkout, as `check-findings` reads them.
# Usage: tools/ci/rust-findings.sh <checkout> <output directory>
# A finding does not make this script fail, and neither does a tool that cannot run: `check-findings` refuses the empty
# report that it leaves. Nothing about a finding is printed.
set -euo pipefail

checkout=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)

for manifest in "$checkout"/packages/*/native/Cargo.toml; do
  crate=$(dirname "$manifest")
  package=$(basename "$(dirname "$crate")")
  echo "checking the crate of $package"
  (cd "$crate" && cargo audit --format sarif > "$out/cargo-audit.$package.sarif") || true
  (cd "$crate" && cargo deny --format sarif check > "$out/cargo-deny.$package.sarif") || true
done
