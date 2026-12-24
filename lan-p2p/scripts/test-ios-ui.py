"""SwiftUI smoke test on an explicitly named disposable iOS 18 simulator."""
import argparse
import json
import re
import runpy
import shutil
import subprocess as sp
import tempfile
import uuid
import xml.etree.ElementTree as ET
from contextlib import ExitStack
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios"
Desktop = runpy.run_path(str(ROOT / "scripts/test-target-picker.py"))["Desktop"]
TEST_ID = "710000000000000000000001"


def output(*args):
    return sp.check_output(args, text=True).strip()


def project(root, address, code):
    folder = root / "ios"
    shutil.copytree(IOS, folder, ignore=shutil.ignore_patterns(".build", "xcuserdata"))
    (root / "target").symlink_to(ROOT / "target", target_is_directory=True)
    source = folder / "Tests/UIFlow.swift"
    with source.open("a") as file:
        file.write('\nprivate enum TemporaryPeer {\n')
        file.write(f'    static let address = "{address}"\n    static let code = "{code}"\n}}\n')
    proj = folder / "LanP2P.xcodeproj"
    pbx = proj / "project.pbxproj"
    text = pbx.read_text()
    text = text.replace("targets = (", f"targets = ({TEST_ID}, ", 1)
    text = text.replace("children = (", "children = (710000000000000000000002, ", 1)
    text = text.replace("objects = {", """objects = {
        710000000000000000000001 = {isa = PBXNativeTarget; buildConfigurationList = 710000000000000000000006;
          buildPhases = (710000000000000000000004); buildRules = (); dependencies = (710000000000000000000008);
          name = UIFlow; productName = UIFlow; productReference = 710000000000000000000005;
          productType = "com.apple.product-type.bundle.ui-testing"; };
        710000000000000000000002 = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Tests/UIFlow.swift; sourceTree = "<group>"; };
        710000000000000000000003 = {isa = PBXBuildFile; fileRef = 710000000000000000000002; };
        710000000000000000000004 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (710000000000000000000003); runOnlyForDeploymentPostprocessing = 0; };
        710000000000000000000005 = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = UIFlow.xctest; sourceTree = BUILT_PRODUCTS_DIR; };
        710000000000000000000006 = {isa = XCConfigurationList; buildConfigurations = (710000000000000000000007); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; };
        710000000000000000000007 = {isa = XCBuildConfiguration; name = Debug; buildSettings = {
          GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 16.0; PRODUCT_BUNDLE_IDENTIFIER = dev.lanp2p.UIFlow;
          PRODUCT_NAME = UIFlow; SWIFT_VERSION = 5.0; TEST_TARGET_NAME = LanP2P; TARGETED_DEVICE_FAMILY = "1,2";
        }; };
        710000000000000000000008 = {isa = PBXTargetDependency; target = A10000000000000000000004; targetProxy = 710000000000000000000009; };
        710000000000000000000009 = {isa = PBXContainerItemProxy; containerPortal = A10000000000000000000001;
          proxyType = 1; remoteGlobalIDString = A10000000000000000000004; remoteInfo = LanP2P; };
    """, 1)
    pbx.write_text(text)
    scheme = proj / "xcshareddata/xcschemes/LanP2P.xcscheme"
    xml = ET.parse(scheme)
    for action in [xml.find("./TestAction"), xml.find("./LaunchAction")]:
        action.set("selectedDebuggerIdentifier", "")
        action.set("selectedLauncherIdentifier", "Xcode.IDEFoundation.Launcher.PosixSpawn")
    entries = xml.find("./BuildAction/BuildActionEntries")
    entry = ET.SubElement(entries, "BuildActionEntry", buildForTesting="YES", buildForRunning="NO",
                          buildForArchiving="NO", buildForAnalyzing="NO", buildForProfiling="NO")
    test = ET.SubElement(ET.SubElement(xml.find("./TestAction"), "Testables"), "TestableReference", skipped="NO")
    for parent in [entry, test]:
        ET.SubElement(parent, "BuildableReference", BuildableIdentifier="primary", BlueprintIdentifier=TEST_ID,
                      BuildableName="UIFlow.xctest", BlueprintName="UIFlow", ReferencedContainer="container:LanP2P.xcodeproj")
    xml.write(scheme, encoding="UTF-8", xml_declaration=True)
    return proj


def run(udid, screenshots, root, stack):
    devices = json.loads(output("xcrun", "simctl", "list", "devices", "available", "-j"))["devices"]
    if not any(device["udid"] == udid and device["name"].startswith("LanP2P-iOS09-")
               and device["state"] == "Booted" and runtime.endswith(tuple(f"iOS-18-{n}" for n in range(10)))
               for runtime, group in devices.items() for device in group):
        raise SystemExit("Expected a booted LanP2P-iOS09- disposable iOS 18 simulator")
    desktop = Desktop(root, "Studio", stack)
    address = "127.0.0.1:" + desktop.address.rsplit(":", 1)[1]
    desktop.command("invite")
    code = desktop.event("invite")["code"]
    if not re.fullmatch("[0-9]{8}", code) or not re.fullmatch(r"127\.0\.0\.1:\d+", address):
        raise RuntimeError("Invalid invitation")
    target = project(root, address, code)
    result = root / "Flow.xcresult"
    proc = sp.run(["xcodebuild", "test", "-project", target, "-scheme", "LanP2P",
                   "-destination", f"platform=iOS Simulator,id={udid}", "-derivedDataPath", root / "DerivedData",
                   "-parallel-testing-enabled", "NO", "-resultBundlePath", result, "-quiet"],
                  cwd=root, stdout=sp.PIPE, stderr=sp.STDOUT, text=True, timeout=180)
    if proc.returncode:
        errors = [line.replace(code, "[hidden]") for line in proc.stdout.splitlines()
                  if "error:" in line.lower() or "failed" in line.lower() or "assert" in line.lower()]
        raise SystemExit("\n".join(line[:300] for line in errors[-12:]) or "XCUITest failed")
    desktop.event("paired")
    if screenshots:
        runner = Path(output("xcrun", "simctl", "get_app_container", udid,
                             "dev.lanp2p.UIFlow.xctrunner", "data"))
        screenshots.mkdir(parents=True, exist_ok=True)
        for title in ("ios-welcome", "ios-devices", "ios-details", "ios-send"):
            filename = title + ".png"
            shutil.copyfile(runner / "Documents" / filename, screenshots / filename)
    print("SwiftUI pairing, online device, permission controls and send sheet passed.")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("udid", type=uuid.UUID)
    args.add_argument("--screenshots", type=Path)
    opts = args.parse_args()
    with tempfile.TemporaryDirectory(prefix="lan-ios-ui-") as temp, ExitStack() as stack:
        run(str(opts.udid).upper(), opts.screenshots, Path(temp), stack)
