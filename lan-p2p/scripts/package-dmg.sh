#!/bin/bash
# Apple Silicon local distribution. Requires Python ds-store and mac-alias.
# An ad-hoc signature is not Developer ID signing or notarization.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
export PYTHONDONTWRITEBYTECODE=1
python3 -c 'from ds_store import DSStore; from mac_alias import Alias' || {
    echo "请先在当前 Python 环境安装 ds-store" >&2
    exit 1
}
name="局域互传"
version=$(plutil -extract CFBundleShortVersionString raw -o - macOS/Info.plist)
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - macOS/Info.plist)
base="lan-p2p-$version-macos-arm64"
out="$PWD/dist"
mkdir -p "$out" target/swift-modules
work=$(mktemp -d "${TMPDIR:-/tmp}/lan-p2p-package.XXXXXXXX")
work=$(cd "$work" && pwd -P)
mount="$work/volume"
mkdir -p "$mount"
attached=0
cleanup() {
    if [[ "$attached" = 1 ]]; then hdiutil detach "$mount" -quiet || return 1; fi
    # This path is exclusively the temporary directory created above.
    if [[ -n "$work" && "$work" = */lan-p2p-package.???????? ]]; then
        python3 -c 'import shutil,sys;shutil.rmtree(sys.argv[1])' "$work"
    fi
}
trap cleanup EXIT

export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target/dmg}"
export RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=${LAN_DMG_TEMP:-$work}=/build/tmp"
cargo build --locked --release --frozen -p lan-p2p
engine="$CARGO_TARGET_DIR/release/lan-p2p"
test "$("$engine" --version)" = "lan-p2p $version"
app="$work/$name.app"
contents="$app/Contents"
appex="$contents/PlugIns/LanP2PShare.appex"
sign_id="${LANP2P_MAC_SIGN_ID:--}"
mkdir -p "$contents"/{MacOS,Helpers,Resources} "$appex/Contents"/{MacOS,Resources} "$work/AppIcon.iconset"
xcrun swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macosx13.0 \
    -module-cache-path "$PWD/target/swift-modules" macOS/Sources/*.swift -o "$contents/MacOS/LanP2P"
xcrun swiftc -parse-as-library -application-extension -swift-version 5 -O -target arm64-apple-macosx13.0 \
    -module-cache-path "$PWD/target/swift-modules" -module-name LanP2PShare -Xlinker -e -Xlinker _NSExtensionMain \
    macOS/ShareExtension/ShareViewController.swift -o "$appex/Contents/MacOS/LanP2PShare"
xcrun swift -module-cache-path "$PWD/target/swift-modules" macOS/MakeIcon.swift "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$contents/Resources/AppIcon.icns"
cp macOS/Info.plist "$contents/"
cp "$engine" "$contents/Helpers/lan-p2p"
cp macOS/ShareExtension/Info.plist "$appex/Contents/"
cp "$contents/Resources/AppIcon.icns" "$appex/Contents/Resources/"
chmod -R a+rX,go-w "$app"
codesign --force -s "$sign_id" --identifier dev.lanp2p.engine "$contents/Helpers/lan-p2p"
codesign --force -s "$sign_id" --entitlements macOS/ShareExtension/ShareExtension.entitlements "$appex"
codesign --force -s "$sign_id" "$app"
codesign --verify --deep --strict "$app"

xcrun swift -module-cache-path "$PWD/target/swift-modules" macOS/InstallerBackground.swift "$work" "$version" "$minimum"
tiffutil -cathidpicheck "$work/install-1.tiff" "$work/install-2.tiff" -out "$work/install.tiff"
hdiutil create -size 48m -fs HFS+ -volname "$name" "$work/installer.dmg"
hdiutil attach -nobrowse -noautoopen -noverify -mountpoint "$mount" "$work/installer.dmg"
attached=1
ditto --noextattr --noacl "$app" "$mount/$name.app"
ln -s /Applications "$mount/Applications"
mkdir "$mount/.background"
cp "$work/install.tiff" "$mount/.background/install.tiff"
cp "$contents/Resources/AppIcon.icns" "$mount/.VolumeIcon.icns"
SetFile -a C "$mount"
python3 - "$mount" <<'PY'
import sys
from pathlib import Path
from ds_store import DSStore
from mac_alias import Alias
root = Path(sys.argv[1])
alias = Alias.for_file(str(root / ".background/install.tiff"))
# Do not embed the builder's temporary mount path.
alias.volume.posix_path = "/Volumes/局域互传".encode("utf-8")
with DSStore.open(str(root/".DS_Store"),"w+") as finder:
    finder["."]["vSrn"] = ("long",1)
    finder["."]["vstl"] = ("type",b"icnv")
    finder["."]["bwsp"] = dict(ShowStatusBar=False, ShowToolbar=False, ShowTabView=False,
        ShowSidebar=False, ShowPathbar=False, ContainerShowSidebar=False, PreviewPaneVisibility=False,
        WindowBounds="{{180, 150}, {580, 324}}", SidebarWidth=0)
    finder["."]["icvp"] = dict(viewOptionsVersion=1, backgroundType=2,
        backgroundImageAlias=alias.to_bytes(), arrangement="none", iconSize=100.0,
        gridOffsetX=0.0, gridOffsetY=0.0, gridSpacing=100.0, labelOnBottom=True,
        textSize=14.0, showItemInfo=False, showIconPreview=False,
        scrollPositionX=0.0, scrollPositionY=0.0)
    finder["局域互传.app"]["Iloc"]=(155,167)
    finder["Applications"]["Iloc"]=(425,167)
PY
chmod 644 "$mount/.DS_Store" "$mount/.VolumeIcon.icns" "$mount/.background/install.tiff"
hdiutil detach "$mount"
attached=0
hdiutil convert "$work/installer.dmg" -format UDZO -imagekey zlib-level=9 -o "$work/$base.dmg"
hdiutil verify "$work/$base.dmg"
mkdir -p "$mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/$base.dmg"
attached=1
installed="$mount/$name.app"
codesign --verify --strict --deep "$installed"
test "$(readlink "$mount/Applications")" = "/Applications"
test "$("$installed/Contents/Helpers/lan-p2p" --version)" = "lan-p2p $version"
python3 - "$mount" <<'PY'
import sys, os, pathlib, plistlib
from ds_store import DSStore
from mac_alias import Alias
d=pathlib.Path(sys.argv[1])
assert {f.name for f in d.iterdir() if not f.name.startswith(".")} == {"局域互传.app","Applications"}
with DSStore.open(str(d/".DS_Store"),"r") as finder:
    assert finder["Applications"]["Iloc"]==(425,167)
    assert finder["局域互传.app"]["Iloc"]==(155,167)
    alias=Alias.from_bytes(finder["."]["icvp"]["backgroundImageAlias"])
    assert b"install.tiff" in alias.to_bytes() and (d/".background/install.tiff").is_file()
a=d/"局域互传.app"
expected={"Contents/Info.plist","Contents/MacOS/LanP2P","Contents/Helpers/lan-p2p",
          "Contents/Resources/AppIcon.icns","Contents/_CodeSignature/CodeResources",
          "Contents/PlugIns/LanP2PShare.appex/Contents/Info.plist",
          "Contents/PlugIns/LanP2PShare.appex/Contents/MacOS/LanP2PShare",
          "Contents/PlugIns/LanP2PShare.appex/Contents/Resources/AppIcon.icns",
          "Contents/PlugIns/LanP2PShare.appex/Contents/_CodeSignature/CodeResources"}
assert {p.relative_to(a).as_posix() for p in a.rglob("*") if p.is_file()} == expected
for f in [a,*a.rglob("*")]:
    assert not f.is_symlink()
    mode=f.stat().st_mode
    assert mode & 0o004 and not mode & 0o022, f
    if f.is_dir() or f.name in ("LanP2P","lan-p2p","LanP2PShare"):
        assert mode & 0o001, f
    if f.is_file():
        assert os.fsencode(pathlib.Path.home()) not in f.read_bytes(), f
print("DMG read-only validation passed: Finder layout, permissions, bundle contents, helper and signatures")
PY
ditto "$installed" "$work/copy/$name.app"
codesign --verify --deep --strict "$work/copy/$name.app"
hdiutil detach "$mount"
attached=0
mv -f "$work/$base.dmg" "$out/$base.dmg"
cd "$out"
shasum -a 256 "$base.dmg" > "$base.dmg.sha256"
shasum -a 256 -c "$base.dmg.sha256"
ls -lh "$base.dmg"
