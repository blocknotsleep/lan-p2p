"""On a fresh read-only AVD, run python3 scripts/test-popup-batch.py emulator-5576."""
import argparse
import json
import os
import re
import runpy
import select
import subprocess
import tempfile
import time
import zipfile
from contextlib import ExitStack
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = "dev.lanp2p.sharefixture"
helpers = runpy.run_path(str(HERE / "test-target-picker.py"))
Phone, Desktop, find, require, APP = (helpers[k] for k in ("Phone", "Desktop", "find", "require", "APP"))


def build(root):
    sdk = Path(os.environ["ANDROID_HOME"])
    tools = sdk / "build-tools/35.0.0"
    jar = sdk / "platforms/android-35/android.jar"
    src = HERE / "share-fixture"
    apk = root / "source.apk"

    def run(*cmd):
        subprocess.run(cmd, cwd=root, check=True)

    run(tools / "aapt2", "link", "-I", jar, "--manifest", src / "AndroidManifest.xml", "-o", apk)
    run("javac", "--release", "8", "-cp", jar, "-d", root, src / "Source.java")
    run(tools / "d8", "--lib", jar, "--min-api", "26", "--output", root, *root.rglob("*.class"))
    with zipfile.ZipFile(apk, "a") as package:
        package.write(root / "classes.dex", "classes.dex", compress_type=zipfile.ZIP_DEFLATED)
    run("keytool", "-genkeypair", "-keystore", "temp.p12", "-storepass", "fixture",
        "-alias", "test", "-keyalg", "RSA", "-dname", "CN=Disposable fixture", "-validity", "1")
    run(tools / "apksigner", "sign", "--ks", "temp.p12", "--ks-pass", "pass:fixture", apk)
    run(tools / "apksigner", "verify", apk)
    return apk


def untouched(desktops):
    """A withheld approval prevents writes, so also check for pending offers."""
    for desk in desktops:
        require(not desk.files(), "File sent to an unselected computer")
        while select.select([desk.process.stdout], [], [], 0)[0]:
            data = os.read(desk.process.stdout.fileno(), 4096)
            require(data, "Desktop exited unexpectedly")
            desk.buffer += data
        require(all(json.loads(line)["type"] != "incoming" for line in desk.buffer.split(b"\n")[:-1]),
                "Unexpected offer to an unselected computer")


def exercise(phone, root, stack, screenshots):
    def capture(name):
        if screenshots:
            screenshots.mkdir(exist_ok=True, parents=True)
            with tempfile.TemporaryDirectory() as out:
                phone.adb("emu", "screenrecord", "screenshot", out)
                image, = Path(out).glob("*.png")
                (screenshots / f"android-popup-{name}.png").write_bytes(image.read_bytes())

    require(not phone.shell("pm", "list", "packages", SOURCE), "Fixture package already installed")
    require(b"Success" in phone.adb("install", str(build(root))), "Could not install the test source")
    stack.callback(phone.adb, "uninstall", SOURCE)
    desktops = [Desktop(root, n, stack) for n in ("Studio", "MacBook", "Office", "Lab", "Home")]
    phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity")
    for index, desk in enumerate(desktops):
        if index:
            phone.tap("target_pair")
        phone.tap("code")
        phone.pair(desk)
    phone.wait("all saved peers", lambda r: all(find(r, "target_name", d.name) for d in desktops))
    phone.shell("am", "force-stop", APP)
    phone.shell("am", "start", "-W", "-n", SOURCE + "/.Source")
    first = phone.wait("two files and five online computers",
                       lambda r: find(r, "target_close") and find(r, "target_file_name", "2 个文件")
                       and find(r, None, "5 台在线") and find(r, "target_list") and find(r, "target_name"))
    hidden = [d for d in desktops if not find(first, "target_name", d.name)]
    require(hidden, "Expected an offscreen computer on a phone-sized AVD")
    capture("before-swipe")
    left, top, right, bottom = map(int, re.findall(r"\d+", find(first, "target_list")["bounds"]))
    margin, y = (right - left) // 8, (top + bottom) // 2
    phone.shell("input", "swipe", right - margin, y, left + margin, y, 400)
    after = phone.wait("newly revealed computer", lambda r: find(r, "target_close")
                       and any(find(r, "target_name", d.name) for d in hidden))
    desktop = next(d for d in hidden if find(after, "target_name", d.name))
    capture("after-swipe")
    untouched(desktops)
    phone.tap("target_name", desktop.name)
    phone.wait("return to source before approval",
               lambda r: any(n.get("package") == SOURCE for n in r.iter("node")))
    print("Horizontal swipe and single-tap return to source OK", flush=True)
    services = phone.shell("dumpsys", "activity", "services", APP)
    require("SendService" in services and "isForeground=true" in services, "Missing foreground upload")
    samples = {"sample-a.bin": b"A" * 65536, "sample-b.bin": b"B" * 65537}
    for name, payload in samples.items():
        offer = desktop.event("incoming")
        require((offer["name"], offer["total"]) == (name, len(payload)), "Unexpected batch order or size")
        require(all(f.name != name for f in desktop.files()), "Received file without desktop approval")
        desktop.command("accept", job=str(offer["job"]))
        desktop.event("finished")
    files = desktop.files()
    require(len(files) == 2 and {f.name: f.read_bytes() for f in files} == samples, "Batch mismatch")
    time.sleep(1)
    untouched([d for d in desktops if d is not desktop])
    require("SendService" not in phone.shell("dumpsys", "activity", "services", APP), "Service still active")
    print("Multi-share returned to source, then both private files arrived in order with exact bytes.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial", choices=["emulator-5576"])
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        exercise(Phone(args.serial), Path(tmp), stack, args.screenshots)
