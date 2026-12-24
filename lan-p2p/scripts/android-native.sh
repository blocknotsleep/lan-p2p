#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-"$sdk/ndk/27.1.12297006"}
case "$(uname)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "请在 macOS 或 Linux 编译 Android 动态库" >&2; exit 1 ;;
esac
bin="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$host/bin"
export CC_aarch64_linux_android="$bin/aarch64-linux-android26-clang"
export CXX_aarch64_linux_android="$bin/aarch64-linux-android26-clang++"
export AR_aarch64_linux_android="$bin/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384"
export PATH="$sdk/cmake/3.22.1/bin:$PATH"
test -x "$CC_aarch64_linux_android" || { echo "请设置 ANDROID_NDK_HOME" >&2; exit 1; }
cargo build --locked --release --target aarch64-linux-android -p lan-p2p-android "$@"
dest=android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$dest"
cp "${CARGO_TARGET_DIR:-target}/aarch64-linux-android/release/liblanp2p.so" "$dest/"
