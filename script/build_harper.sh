#!/usr/bin/env bash
#
# Builds Harper (https://github.com/automattic/harper, Apache 2.0) into an arm64
# static library for Pluck: Vendor/Harper/lib/libharper_ffi.a with its C header and
# module map in Vendor/Harper/include. Needs Rust (`brew install rustup && rustup-init`,
# or https://rustup.rs) with the aarch64-apple-darwin target.
#
#   ./script/build_harper.sh          build if the library is missing or out of date
#   ./script/build_harper.sh --force  always rebuild

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="$ROOT/Vendor/HarperFFI"
OUT="$ROOT/Vendor/Harper"
LIB="$OUT/lib/libharper_ffi.a"
export PATH="/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

if [[ "${1:-}" != "--force" && -f "$LIB" && "$LIB" -nt "$CRATE/Cargo.toml" && "$LIB" -nt "$CRATE/Cargo.lock" \
      && -z "$(find "$CRATE/src" -type f -newer "$LIB" -print -quit)" ]]; then
    exit 0
fi
command -v cargo >/dev/null || { echo "Rust is needed to build Harper: brew install rustup && rustup-init" >&2; exit 1; }
rustup target add aarch64-apple-darwin >/dev/null 2>&1 || true

export MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --release --locked --manifest-path "$CRATE/Cargo.toml" --target aarch64-apple-darwin
mkdir -p "$OUT/lib" "$OUT/include"
cp "$CRATE/target/aarch64-apple-darwin/release/libharper_ffi.a" "$LIB"
echo "Built $LIB ($(du -h "$LIB" | cut -f1))"
