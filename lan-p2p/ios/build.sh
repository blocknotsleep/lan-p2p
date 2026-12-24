#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-simulator}" in
    simulator) sdk=iphonesimulator; destination='generic/platform=iOS Simulator'; triple=aarch64-apple-ios-sim ;;
    device) sdk=iphoneos; destination='generic/platform=iOS'; triple=aarch64-apple-ios ;;
    *) echo "Usage: $0 [simulator|device]" >&2; exit 2 ;;
esac
if ! test -f "../target/$triple/release/liblanp2p_ios.a"; then
    echo "Missing Rust library for $triple. Build it with ../scripts/ios-native.sh first." >&2
    exit 1
fi
args=()
if [[ $sdk == iphoneos ]]; then args+=(CODE_SIGNING_ALLOWED=NO); fi
xcodebuild -project LanP2P.xcodeproj -scheme LanP2P -configuration Debug \
    -sdk "$sdk" -destination "$destination" -derivedDataPath "$PWD/.build/DerivedData" \
    "${args[@]+"${args[@]}"}" build
