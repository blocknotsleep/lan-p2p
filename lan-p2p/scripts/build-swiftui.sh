#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release -p lan-p2p --locked "$@"
app="${LANP2P_APP_PATH:-dist/局域互传.app}"
out="$app/Contents"
appex="$out/PlugIns/LanP2PShare.appex"
cache="$PWD/target/swift-modules"
sign_id="${LANP2P_MAC_SIGN_ID:--}"

mkdir -p "$cache" target/AppIcon.iconset "$out"/{MacOS,Helpers,Resources} "$appex/Contents"/{MacOS,Resources}
xcrun swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macosx13.0 -module-cache-path "$cache" \
  macOS/Sources/*.swift -o "$out/MacOS/LanP2P"
xcrun swiftc -parse-as-library -application-extension -swift-version 5 -O -target arm64-apple-macosx13.0 -module-cache-path "$cache" \
  -module-name LanP2PShare -Xlinker -e -Xlinker _NSExtensionMain \
  macOS/ShareExtension/ShareViewController.swift -o "$appex/Contents/MacOS/LanP2PShare"
xcrun swift -module-cache-path "$cache" macOS/MakeIcon.swift target/AppIcon.iconset
iconutil -c icns target/AppIcon.iconset -o "$out/Resources/AppIcon.icns"
cp macOS/Info.plist "$out/"
cp target/release/lan-p2p "$out/Helpers/lan-p2p"
cp macOS/ShareExtension/Info.plist "$appex/Contents/"
cp "$out/Resources/AppIcon.icns" "$appex/Contents/Resources/"
plutil -lint "$out/Info.plist"
plutil -lint "$appex/Contents/Info.plist"
codesign --force -s "$sign_id" --identifier dev.lanp2p.engine "$out/Helpers/lan-p2p"
codesign --force -s "$sign_id" --entitlements macOS/ShareExtension/ShareExtension.entitlements "$appex"
codesign --force -s "$sign_id" "$app"
codesign --verify --strict --deep "$app"
printf '已构建 %s\n' "$app"
