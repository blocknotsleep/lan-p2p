#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export IPHONEOS_DEPLOYMENT_TARGET=16.0
for target in aarch64-apple-ios-sim aarch64-apple-ios; do
  cargo build --locked --release --target "$target" -p lan-p2p-ios "$@"
  test -s "${CARGO_TARGET_DIR:-target}/$target/release/liblanp2p_ios.a"
done
