"""Check background upload on a fresh API 35 read-only AVD with the debug APK.

    python3 scripts/test-popup-large.py emulator-5576
"""
import argparse
from contextlib import ExitStack
import hashlib
from pathlib import Path
import re
import runpy
import tempfile
import time

fixture = runpy.run_path(str(Path(__file__).with_name("test-popup-batch.py")))
Phone, Desktop, APP, SOURCE, build, find, require = (
    fixture[k] for k in ("Phone", "Desktop", "APP", "SOURCE", "build", "find", "require"))
MIB = 1 << 20
SIZE = 256 * MIB
NAME = "recording-256MiB.bin"


def expected_sha256():
    digest = hashlib.sha256()
    block = bytearray(range(256)) * (MIB // 256)
    for i in range(SIZE // MIB):
        block[:4] = i.to_bytes(4, "big")
        digest.update(block)
    return digest.hexdigest()


def exercise(phone, root, stack):
    def foreground():
        services = phone.shell("dumpsys", "activity", "services", APP)
        require("SendService" in services and "isForeground=true" in services,
                "SendService must be in foreground")

    def active():
        tasks = phone.shell("dumpsys", "activity", "activities")
        require(not any("Hist #" in line and APP + "/.MainActivity" in line
                        for line in tasks.splitlines()), "Opened main screen")
        return next((line for line in tasks.splitlines() if "topResumedActivity=" in line), "")

    def screen_off():
        return "mWakefulness=Asleep" in phone.shell("dumpsys", "power")

    print("Android", phone.shell("getprop", "ro.build.version.release"),
          phone.shell("getprop", "ro.product.cpu.abi"), phone.serial)
    require(not phone.shell("pm", "list", "packages", SOURCE), "Fixture package already installed")
    require(b"Success" in phone.adb("install", str(build(root))), "Could not install share source")
    stack.callback(phone.adb, "uninstall", SOURCE)
    desktop = Desktop(root, "Studio", stack)
    phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity")
    phone.tap("code")
    phone.pair(desktop)
    phone.wait("saved peer", lambda r: find(r, "target_name", desktop.name))
    phone.shell("am", "force-stop", APP)
    phone.shell("am", "start", "-W", "-n", SOURCE + "/.Source", "--ez", "large", "true")
    popup = phone.wait("single-file share popup", lambda r: find(r, "target_file_name", NAME)
                       and find(r, "target_close") and find(r, "target_name", desktop.name))
    require(APP + "/.SharePopupActivity" in active(), "Not on the share popup")
    bounds = find(popup, "target_name", desktop.name)["bounds"]
    left, top, right, bottom = map(int, re.findall(r"\d+", bounds))
    tapped = time.monotonic()
    phone.shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    while SOURCE + "/.Source" not in active():
        require(time.monotonic() - tapped < 5, "Did not return to source after one tap")
        time.sleep(.08)
    print(f"Source resumed after one tap within {time.monotonic() - tapped:.3f}s, no main screen")
    incoming = desktop.event("incoming")
    received = time.monotonic()
    require((incoming["name"], incoming["total"]) == (NAME, SIZE), "Wrong file or size")
    foreground()
    phone.shell("input", "keyevent", "KEYCODE_HOME")
    require(SOURCE not in active(), "Source still visible after HOME")
    stack.callback(phone.shell, "input", "keyevent", "KEYCODE_WAKEUP")
    phone.shell("input", "keyevent", "KEYCODE_SLEEP")
    time.sleep(max(0, 6 - (time.monotonic() - received)))
    require(screen_off(), "Screen did not turn off")
    foreground()
    require(not desktop.files(), "Received file before approval")
    start = time.monotonic()
    print(f"HOME and screen off, foreground service still active after {start - received:.2f}s")
    desktop.command("accept", job=str(incoming["job"]))
    checked = False
    while True:
        event = desktop.event("progress")
        done = event["done"]
        if not checked and SIZE // 4 <= done < SIZE:
            foreground()
            require(screen_off(), "Screen woke during upload")
            active()
            checked = True
            print(f"Screen off, SendService in foreground at {done / MIB:.1f} MiB")
        if done == SIZE:
            break
        require(time.monotonic() - start < 180, "Transfer timed out")
    require(checked, "No intermediate progress")
    finished = desktop.event("finished")
    seconds = time.monotonic() - start
    require(not finished["sending"] and screen_off(), "Expected receipt with screen off")
    print(f"{SIZE} bytes in {seconds:.3f}s, {SIZE / MIB / seconds:.2f} MiB/s on emulator loopback")
    files = desktop.files()
    require(len(files) == 1 and files[0].name == NAME and files[0].stat().st_size == SIZE,
            "Missing, duplicate or truncated file")
    digest = hashlib.sha256()
    with files[0].open("rb") as stream:
        for block in iter(lambda: stream.read(MIB), b""):
            digest.update(block)
    require(digest.hexdigest() == expected_sha256(), "SHA-256 mismatch")
    print("SHA-256 matched", digest.hexdigest())
    for _ in range(25):
        if "SendService" not in phone.shell("dumpsys", "activity", "services", APP):
            break
        time.sleep(.2)
    else:
        raise RuntimeError("SendService still active")
    print("SendService stopped automatically")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial", choices=["emulator-5576"])
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        exercise(Phone(args.serial), Path(tmp), stack)
