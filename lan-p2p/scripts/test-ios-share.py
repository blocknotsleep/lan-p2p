"""Run a SwiftUI extension model + Rust transfer smoke test in a disposable iOS simulator."""
from contextlib import ExitStack
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import json
import os
import plistlib
import runpy
import subprocess as sp
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios"
Desktop = runpy.run_path(str(ROOT / "scripts/test-target-picker.py"))["Desktop"]


def build(root, appid):
    app = root / "ShareFixture.app"
    app.mkdir()
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": appid, "CFBundleName": "ShareFixture", "CFBundleExecutable": "ShareFixture",
        "CFBundleDisplayName": "分享测试", "CFBundleVersion": "1", "CFBundleShortVersionString": "1",
        "MinimumOSVersion": "16.0", "UILaunchScreen": {}, "CFBundlePackageType": "APPL",
        "NSLocalNetworkUsageDescription": "测试临时电脑连接", "NSBonjourServices": ["_lanp2p._tcp"]
    }))
    sdk = sp.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    sp.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-parse-as-library", "-sdk", sdk,
            "-target", "arm64-apple-ios16.0-simulator", "-import-objc-header", IOS / "Sources/LPBridge.h",
            *[IOS / "Sources" / f"{file}.swift" for file in ("Native", "History", "PeerDiscovery", "PeerArt", "BackgroundUpload")],
            IOS / "ShareExtension/ShareViewController.swift", IOS / "Tests/ShareFixture.swift",
            ROOT / "target/aarch64-apple-ios-sim/release/liblanp2p_ios.a", "-framework", "Security",
            "-framework", "SystemConfiguration", "-o", app / "ShareFixture"], check=True)
    sp.run(["codesign", "--force", "--sign","-",app],check=True)
    return app


def run(serial, root, stack, shots):
    def sim(*args):
        return sp.check_output(["xcrun","simctl",*args],text=True,timeout=60).strip()

    devices = json.loads(sim("list","devices","-j"))["devices"]
    assert any(d["state"] == "Booted" and d["udid"] == serial and d["name"].startswith("LanP2P-iOS09-")
               for entries in devices.values() for d in entries), "Use a disposable LanP2P-iOS09-* simulator"
    appid = "dev.lanp2p.fixture.x" + uuid.uuid4().hex[:12]
    sim("install", serial, build(root,appid))
    stack.callback(sim, "uninstall", serial, appid)
    docs = Path(sim("get_app_container",serial,appid,"data")) / "Documents"
    docs.mkdir(exist_ok=True)
    desks = [Desktop(root, name, stack) for name in ("Studio","MacBook","Office","Lab","Home")]
    tokens = []
    for computer in desks:
        computer.command("invite")
        tokens.append(computer.event("invite")["token"])
    (docs / "invitations").write_text(json.dumps(tokens))
    samples = {"log.txt":b"Local file test\n"*320, "recording.bin":os.urandom(2*1024*1024+247)}
    for name, data in samples.items():
        (docs / name).write_bytes(data)
    sim("launch",serial,appid,"-AppleLanguages","(zh-Hans)")

    def wait(key):
        end = time.monotonic() + 35
        while time.monotonic() < end:
            if (docs / "failed").exists():
                raise RuntimeError("Fixture failed at " + (docs/"failed").read_text())
            if (docs/key).exists():
                return
            time.sleep(.15)
        raise RuntimeError("Timed out at " + key)

    wait("ready")
    for desktop in desks:
        desktop.peer = desktop.event("paired")["id"]
        assert not desktop.files()
    print("Five invitations paired, per-peer preferences isolated, all authenticated online", flush=True)
    if shots:
        shots.mkdir(exist_ok=True,parents=True)
        time.sleep(.7)
        sim("io",serial,"screenshot",shots/"ios-share.png")
    (docs/"select").touch()
    dest = desks[0]
    for i,(name,data) in enumerate(samples.items()):
        event = dest.event("incoming")
        assert event["name"] == name and event["total"] == len(data)
        assert len(dest.files()) == i
        if i == 0 and shots:
            time.sleep(.5)
            sim("io",serial,"screenshot",shots/"ios-sharing.png")
        dest.command("accept",job=str(event["job"]))
        dest.event("finished")
    wait("delivered")
    assert {f.name:f.read_bytes() for f in dest.files()} == samples
    assert len(dest.files()) == len(samples) and not any(d.files() for d in desks[1:])
    print("Two NSItemProvider uploads, no duplicate delivery, ordered receipts, history and exact bytes OK", flush=True)
    sample = root / "received.txt"
    sample.write_bytes(b"to iPhone\n"*3000)
    dest.command("offer",id=dest.peer,path=str(sample))
    dest.event("offered")
    (docs/"receive").touch()
    wait("passed")
    assert (docs/"已接收"/sample.name).read_bytes() == sample.read_bytes()
    print("Mac to iOS received bytes, storage and local history OK",flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("udid")
    parser.add_argument("--screenshots",type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as tmp, ExitStack() as stack:
        run(args.udid,Path(tmp),stack,args.screenshots)
