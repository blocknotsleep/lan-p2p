"""Exercise the real iOS share sheet through a disposable file source on a dedicated simulator."""
import argparse
from contextlib import ExitStack
from pathlib import Path
import hashlib
import json
import os
import plistlib
import runpy
import select
import signal
import shutil
import subprocess as sp
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
U = runpy.run_path(str(ROOT / "scripts/test-ios-ui.py"))
SRC = "dev.lanp2p.ios.fixture"
HOST = "dev.lanp2p.ios"


def sim(*args):
    return sp.check_output(["xcrun", "simctl", *args], text=True, timeout=60).strip()


def source(root):
    app = root / "Source.app"
    app.mkdir()
    (app / "Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleExecutable="Source", CFBundleName="Source", CFBundleDisplayName="文件测试",
        CFBundleIdentifier=SRC, CFBundlePackageType="APPL", CFBundleVersion="1",
        CFBundleShortVersionString="1", MinimumOSVersion="16.0", UILaunchScreen={})))
    sdk = U["output"]("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    sp.run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-parse-as-library",
            "-target", "arm64-apple-ios16.0-simulator", "-sdk", sdk, ROOT / "ios/Tests/DocumentSource.swift",
            "-o", app / "Source"],check=True)
    sp.run(["codesign","-f","-s","-",app],check=True)
    return app


def untouched(desktops):
    for desk in desktops:
        assert not desk.files(), "Unexpected file on " + desk.name
        while select.select([desk.process.stdout], [], [], 0)[0]:
            block = os.read(desk.process.stdout.fileno(), 4096)
            assert block, "Temporary desktop exited"
            desk.buffer += block
        assert not any(json.loads(line)["type"] == "incoming" for line in desk.buffer.split(b"\n")[:-1]), \
            "Unexpected request on " + desk.name


def wait_for_swipe(udid, desktops, run, proc, deadline):
    # Resolve the test runner's container after its launch: old installations
    # can have stale screenshots and markers. Each test has a unique nonce.
    while time.monotonic() < deadline and proc.poll() is None:
        result = sp.run(["xcrun", "simctl", "get_app_container", udid, "dev.lanp2p.UIFlow.xctrunner", "data"],
                        stdout=sp.PIPE, stderr=sp.DEVNULL, text=True, timeout=15)
        if result.returncode == 0:
            directory = Path(result.stdout.strip()) / "Documents"
            target = directory / (run + ".target")
            if target.is_file():
                chosen = target.read_text()
                assert chosen in desktops, "Unknown receiver selected in the share sheet"
                untouched(desktops.values())
                (directory / (run + ".ready")).write_text("ok")
                print("Swipe made no offers. Tapping previously offscreen device", chosen, flush=True)
                return desktops[chosen]
        time.sleep(.5)
    return None


def exercise(udid, root, stack, capture, small=False, swipe=False):
    devices = json.loads(sim("list","devices","-j"))["devices"]
    if not any(d["state"] == "Booted" and d["udid"] == udid and d["name"].startswith("LanP2P-iOS09-")
               for items in devices.values() for d in items):
        raise SystemExit("Expected a dedicated booted LanP2P-iOS09-* simulator")
    sim("install", udid, ROOT/"ios/.build/DerivedData/Build/Products/Debug-iphonesimulator/LanP2P.app")
    group = Path(sim("get_app_container",udid,HOST,"group.dev.lanp2p.ios"))
    state = group / "Library/Application Support/LanP2P"
    previous = set((state/"History").glob("*.json"))
    sim("install",udid,source(root))
    stack.callback(sim, "uninstall", udid, SRC)
    names = ["Studio", "MacBook", "Office", "Lab", "Home"] if swipe else ["测试机的 MacBook Pro"]
    desktops = {name: U["Desktop"](root, name, stack) for name in names}
    for desktop in desktops.values():
        desktop.command("invite")
        token = desktop.event("invite")["token"]
        sp.run([ROOT/"target/release/lan-p2p","--state",state,"pair","--name","Simulator"],
               input=token+"\n",text=True,check=True,stdout=sp.DEVNULL)
        desktop.event("paired")
    print("Test-only app group paired to", len(desktops), "temporary desktop(s)", flush=True)
    project = U["project"](root, "localhost", "")
    flow = (ROOT/"ios/Tests/ShareSheetFlow.swift").read_text()
    if small:
        flow = flow.replace("private let small = false", "private let small = true")
    if swipe:
        run = uuid.uuid4().hex
        flow = flow.replace('private let swipeRun = ""', f'private let swipeRun = "{run}"')
    (root/"ios/Tests/UIFlow.swift").write_text(flow)
    log = stack.enter_context((root/"test.log").open("w"))
    started_at = time.time()
    proc = sp.Popen(["xcodebuild","test","-project",project,"-scheme","LanP2P",
                     "-destination","platform=iOS Simulator,id="+udid,"-derivedDataPath",root/"DerivedData",
                     "-parallel-testing-enabled","NO","-resultBundlePath",root/"Results.xcresult","-quiet"],
                    cwd=root, stdout=log,stderr=sp.STDOUT)
    stack.callback(lambda: proc.terminate() if proc.poll() is None else None)
    deadline = time.monotonic() + 180
    start = None
    left_before_body = False
    completed = False
    if swipe:
        desktop = wait_for_swipe(udid, desktops, run, proc, deadline)
    while desktop is not None and time.monotonic() < deadline and not completed:
        if not select.select([desktop.process.stdout], [], [], .3)[0] and not desktop.buffer:
            if proc.poll() is not None and (start is None or time.monotonic()-start > 50):
                break
            continue
        if start is None:
            try:
                e = desktop.event("incoming")
            except RuntimeError:
                continue
            expected = 65536 if small else 256 * 1024 * 1024
            assert e["total"] == expected and not desktop.files()
            time.sleep(1.5)
            desktop.command("accept",job=str(e["job"]))
            start = time.monotonic()
            if small:
                desktop.event("finished")
                completed = True
                break
            print("Accepted 256 MiB after manual approval", flush=True)
            try:
                desktop.event("reserved")
                print("Issued upload ticket", flush=True)
                # Pause just the isolated local receiver after approval. Even
                # on loopback we can prove the sheet closes before body transfer.
                desktop.process.send_signal(signal.SIGSTOP)
                try:
                    runner = Path(sim("get_app_container",udid,"dev.lanp2p.UIFlow.xctrunner","data")) / "Documents"
                    pause = time.monotonic()
                    while time.monotonic() - pause < 12:
                        marker = runner / "dismissed"
                        if marker.exists() and marker.stat().st_mtime > time.time() - (time.monotonic() - start + 1):
                            left_before_body = not desktop.files()
                            print("Returned to source then Home while receiver still paused",flush=True)
                            time.sleep(1.5)
                            break
                        time.sleep(.15)
                finally:
                    desktop.process.send_signal(signal.SIGCONT)
            except RuntimeError:
                break
        else:
            try:
                desktop.event("finished")
                completed = True
                print("Received HTTPS upload after %.2f s" % (time.monotonic()-start),flush=True)
            except RuntimeError as exc:
                print(exc,flush=True)
                if "desktop error" in str(exc):
                    break
    proc.wait(timeout=90)
    runner = Path(sim("get_app_container",udid,"dev.lanp2p.UIFlow.xctrunner","data")) / "Documents"
    if capture:
        capture.mkdir(exist_ok=True, parents=True)
        for image in runner.glob("live-*.png"):
            if image.stat().st_mtime >= started_at:
                prefix = "ios-swipe-" if swipe else "ios-popup-" if small else "ios-large-"
                shutil.copyfile(image, capture / (prefix + image.name[5:]))
    if proc.returncode:
        for line in (root/"test.log").read_text().splitlines():
            if "error:" in line or "failed" in line:
                print(line[:185])
    if small:
        assert proc.returncode == 0 and completed
        files = desktop.files()
        assert len(files) == 1 and files[0].read_bytes() == bytes([0x53]) * 65536
        if swipe:
            untouched(d for d in desktops.values() if d is not desktop)
            print("Only", desktop.name, "received the 64 KiB sample, the other four saw no request.")
        print("System sheet: host stayed terminated, one file verified, source returned to foreground")
        return
    assert proc.returncode == 0 and left_before_body, "The share extension did not dismiss before the transfer"
    print("Verified return to source, then Home",flush=True)
    listing = desktop.files()
    assert completed and len(listing) == 1, "Incomplete or duplicate delivery"
    digest = hashlib.sha256()
    for index in range(256):
        digest.update(bytes([index]) * 1024**2)
    with listing[0].open("rb") as data:
        assert hashlib.file_digest(data, "sha256").digest() == digest.digest()
    print("Confirmed 256 MiB and exact SHA-256 on Mac")
    for _ in range(100):
        fresh = set((state/"History").glob("*.json")) - previous
        if fresh:
            break
        time.sleep(.2)
    assert any(json.loads(path.read_text()).get("name") == "Recording.bin" for path in fresh), "No iOS receipt"
    uploads = state.parent / "SystemUploads"
    assert not list(uploads.glob("*/body")), "Staged file left behind"
    print("iOS validated the HTTPS receipt, updated history and removed the staged file")


if __name__=="__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("udid")
    args.add_argument("--screenshots",type=Path)
    args.add_argument("--share-only",action="store_true",help="Check the sheet while the main app is terminated")
    args.add_argument("--swipe", action="store_true", help="Check swipe and one-tap send with five desktops (implies --share-only)")
    opts=args.parse_args()
    with tempfile.TemporaryDirectory(prefix="lan-ios-upload-") as tmp, ExitStack() as stack:
        exercise(opts.udid,Path(tmp),stack,opts.screenshots,opts.share_only or opts.swipe,opts.swipe)
