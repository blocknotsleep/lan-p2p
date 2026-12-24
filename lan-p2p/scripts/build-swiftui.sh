#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release -p lan-p2p --locked "$@"
app="${LANP2P_APP_PATH:-dist/局域互传.app}"
out="$app/Contents"
cache="$PWD/target/swift-modules"
mkdir -p "$cache" target/AppIcon.iconset "$out"/{MacOS,Helpers,Resources}
xcrun swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macosx13.0 -module-cache-path "$cache" \
  macOS/Sources/*.swift -o "$out/MacOS/LanP2P"
xcrun swift -module-cache-path "$cache" macOS/MakeIcon.swift target/AppIcon.iconset
iconutil -c icns target/AppIcon.iconset -o "$out/Resources/AppIcon.icns"
cp macOS/Info.plist "$out/"
cp target/release/lan-p2p "$out/Helpers/lan-p2p"
plutil -lint "$out/Info.plist"
codesign --force -s - --identifier dev.lanp2p.engine "$out/Helpers/lan-p2p"
codesign --force -s - "$app"
codesign --verify --strict --deep "$app"
printf '已构建 %s\n' "$app"
