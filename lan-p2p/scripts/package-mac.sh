#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
apk=android/app/build/outputs/apk/debug/app-debug.apk
test "$(uname -s)-$(uname -m)" = Darwin-arm64 || { echo "请使用 Apple Silicon Mac 打包"; exit 1; }
test -x target/release/lan-p2p && test -s "$apk" || { echo "请先编译 CLI 和 APK"; exit 1; }
mac_version=$(target/release/lan-p2p --version | awk '{print $2}')
version=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["elements"][0]["versionName"])' "$(dirname "$apk")/output-metadata.json")
out="${LANP2P_DIST:-dist}"
app="$out/局域互传.app"
codesign --verify --deep --strict "$app"
test "$("$app/Contents/Helpers/lan-p2p" --version)" = "lan-p2p $mac_version"
base="lan-p2p-$version-arm64-debug.apk"
mkdir -p "$out"
cp target/release/lan-p2p scripts/启动互传.command "$out/"
cp "$apk" "$out/$base"
cp docs/ANDROID_TEST.md "$out/测试指南.md"
cd "$out"
shasum -a 256 lan-p2p "$base" 启动互传.command 测试指南.md 局域互传.app/Contents/{Info.plist,Helpers/lan-p2p,MacOS/LanP2P,Resources/AppIcon.icns,_CodeSignature/CodeResources} > SHA256SUMS
python3 - "lan-p2p-$version-mac-android.zip" lan-p2p "$base" 启动互传.command 测试指南.md SHA256SUMS 局域互传.app <<'PY'
from pathlib import Path
import sys, zipfile
paths = sys.argv[2:-1] + sorted(str(f) for f in Path(sys.argv[-1]).rglob("*") if f.is_file() and f.name != ".DS_Store")
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as bundle:
    for path in paths:
        bundle.write(path)
with zipfile.ZipFile(sys.argv[1]) as bundle:
    assert bundle.namelist() == paths and bundle.testzip() is None
    assert (bundle.getinfo("局域互传.app/Contents/MacOS/LanP2P").external_attr >> 16) & 0o111
    assert (bundle.getinfo("启动互传.command").external_attr >> 16) & 0o111
PY
shasum -a 256 -c SHA256SUMS
