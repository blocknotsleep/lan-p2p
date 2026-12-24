"""Package Apple Silicon simulator app and an Xcode project with both Rust libraries."""
from pathlib import Path
import plistlib
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[1]
ios = root / "ios"
dist = root / "dist"
dist.mkdir(exist_ok=True)
products = ios / ".build/DerivedData/Build/Products"


def validate(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    extension = app / "PlugIns/LanP2PShare.appex"
    extra = plistlib.loads((extension / "Info.plist").read_bytes())
    assert extra["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.share-services"
    assert extra["LanP2PAppGroup"] == info["LanP2PAppGroup"]
    assert extra["CFBundleVersion"] == info["CFBundleVersion"]
    return info["CFBundleShortVersionString"]


def pack(path, files):
    with ZipFile(path, "w", ZIP_DEFLATED) as bundle:
        for file, relative in files:
            bundle.write(file, relative)
    with ZipFile(path) as bundle:
        assert bundle.testzip() is None
        print(path.name, len(bundle.namelist()), "files")


sim = products / "Debug-iphonesimulator/LanP2P.app"
version = validate(sim)
assert validate(products / "Debug-iphoneos/LanP2P.app") == version
base = f"lan-p2p-{version}-ios"
pack(dist / (base + "-simulator.zip"),
     [(f, f.relative_to(sim.parent)) for f in sorted(sim.rglob("*"))
      if f.is_file() and f.name != ".DS_Store"])

# Only public project inputs and compiled libraries. No user profiles or Xcode caches.
files = [ios / name for name in [
    "App.xcconfig", "Info.plist", "LanP2P.entitlements", "README.md", "build.sh",
    "LanP2P.xcodeproj/project.pbxproj",
    "LanP2P.xcodeproj/xcshareddata/xcschemes/LanP2P.xcscheme"]]
for directory in ["Sources", "ShareExtension"]:
    files.extend(f for f in sorted((ios / directory).rglob("*")) if f.suffix in {".h", ".swift", ".plist"})
files.extend(f for f in sorted((ios / "Assets.xcassets").rglob("*")) if f.suffix in {".json", ".png"})
for triple in ["aarch64-apple-ios-sim", "aarch64-apple-ios"]:
    files.append(root / "target" / triple / "release/liblanp2p_ios.a")
pack(dist / (base + "-xcode.zip"), [(f, f.relative_to(root)) for f in files])
