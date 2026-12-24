"""Smoke-test Open With against two disposable desktops on an empty, read-only API 35 AVD.

Start the AVD with -read-only -port 5576, install the 0.9.0 debug APK, then run
python3 scripts/test-target-picker.py emulator-5576. Use a fresh AVD session per run.
"""
import argparse
import json
import os
from pathlib import Path
import re
import select
import shlex
import subprocess as sp
import tempfile
import time
import uuid
from contextlib import ExitStack, contextmanager
from xml.etree import ElementTree as ET

CLI = Path(__file__).resolve().parents[1] / "target/release/lan-p2p"
APP = "dev.lanp2p.app"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


class Desktop:
    def __init__(self, root, name, stack):
        self.name = name
        self.inbox = root / (name + "-inbox")
        self.process = sp.Popen(
            [CLI, "--state", root / name, "desktop", "--name", name,
             "--bind", "127.0.0.1:0", "--inbox", self.inbox],
            stdin=sp.PIPE, stdout=sp.PIPE, bufsize=0,
        )
        stack.callback(self.stop)
        self.buffer = b""
        address = self.event("ready")["address"]
        self.address = "10.0.2.2:" + address.split(":")[-1]

    def command(self, op, **data):
        self.process.stdin.write((json.dumps(dict(op=op, **data)) + "\n").encode())

    def event(self, kind):
        deadline = time.monotonic() + 15
        while True:
            while b"\n" not in self.buffer:
                left = deadline - time.monotonic()
                require(left > 0 and select.select([self.process.stdout], [], [], left)[0],
                        f"{self.name}: no {kind} event")
                data = os.read(self.process.stdout.fileno(), 4096)
                require(data, f"{self.name}: desktop exited")
                self.buffer += data
            line, self.buffer = self.buffer.split(b"\n", 1)
            event = json.loads(line)
            require(event["type"] not in ("failed", "error"), f"{self.name}: desktop error")
            if event["type"] == kind:
                return event

    def files(self):
        return [path for path in self.inbox.rglob("*") if path.is_file()]

    def stop(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            try:
                self.process.wait(timeout=3)
            except sp.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.process.stdout.close()


def find(root, key, text=None):
    return next((node.attrib for node in root.iter("node")
                 if node.get("package") == APP
                 and (key is None or node.get("resource-id", "").split("/")[-1] == key)
                 and (text is None or node.get("text") == text
                      or (key and any(c.get("text") == text for c in node.iter("node"))))), None)


def selected(root, key):
    item = find(root, key) or {}
    return "true" in (item.get("checked"), item.get("selected"))


class Phone:
    def __init__(self, serial):
        require(re.fullmatch(r"emulator-[0-9]{4,5}", serial), "Explicit emulator-NNNN serial required")
        self.serial = serial
        port = serial.split("-")[1]
        processes = sp.check_output(["ps", "-axo", "command="], text=True).splitlines()
        require(any(("qemu-system-" in cmd or "/emulator " in cmd)
                    and " -read-only " in cmd + " " and f" -port {port} " in cmd + " "
                    for cmd in processes), "AVD must be started with -read-only and explicit -port")
        require(self.shell("getprop", "ro.kernel.qemu") == "1", "Not a QEMU emulator")
        require("versionName=0.9.0" in self.shell("dumpsys", "package", APP), "Install 0.9.0 first")
        require(self.shell("run-as", APP, "sh", "-c",
                           "if [ -e no_backup/p2p/peers.json ]; then echo paired; else echo fresh; fi") == "fresh",
                "Use a fresh disposable AVD without existing peers")

    def adb(self, *args, data=None):
        # Never include command arguments, screen contents or pairing codes in failures.
        try:
            result = sp.run(["adb", "-s", self.serial, *args], input=data, timeout=18,
                            stdout=sp.PIPE, stderr=sp.PIPE)
        except sp.TimeoutExpired:
            raise RuntimeError("ADB timed out") from None
        require(result.returncode == 0, "ADB failed during " + args[0] + " " + args[1].split()[0])
        return result.stdout

    def shell(self, *args):
        return self.adb("shell", shlex.join(map(str, args))).decode().strip()

    def wait(self, label, predicate, timeout=22):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            data = self.adb("exec-out", "uiautomator", "dump", "/dev/tty")
            if b"<hierarchy" in data and b"</hierarchy>" in data:
                root = ET.fromstring(data[data.index(b"<hierarchy"):data.rindex(b"</hierarchy>") + 12])
                if predicate(root):
                    return root
            time.sleep(0.25)
        raise RuntimeError("Timed out waiting for " + label)

    def tap(self, key=None, text=None):
        label = key or text
        root = self.wait(label, lambda r: find(r, key, text) and find(r, key, text)["enabled"] == "true")
        x, y, x2, y2 = map(int, re.findall(r"\d+", find(root, key, text)["bounds"]))
        self.shell("input", "tap", (x + x2) // 2, (y + y2) // 2)

    def pair(self, desk):
        desk.process.stdin.write(b'{"op":"invite"}\n')
        code = desk.event("invite")["code"]
        require(re.fullmatch(r"[0-9]{8}", code), "Invalid pairing code format")
        self.tap("code_host")
        self.shell("input", "keycombination", 113, 29)  # Ctrl+A replaces any previous host.
        self.shell("input", "text", desk.address)
        self.tap("code_digits")
        self.shell("input", "text", code)
        self.wait("pairing inputs", lambda r: find(r, "code_host", desk.address)
                  and find(r, "code_digits", code))
        self.tap("button1", "配对")
        desk.peer = desk.event("paired")["id"]
        print(desk.name, "paired", flush=True)

    @contextmanager
    def sample(self):
        name = "picker-" + uuid.uuid4().hex[:12] + ".bin"
        collection = "content://media/external_primary/downloads"
        self.shell("content", "insert", "--uri", collection, "--bind", "_display_name:s:" + name,
                   "--bind", "mime_type:s:application/octet-stream", "--bind", "relative_path:s:Download/")
        rows = self.shell("content", "query", "--uri", collection, "--projection", "_id",
                          "--where", f"_display_name='{name}'")
        ids = re.findall(r"_id=(\d+)", rows)
        require(len(ids) == 1, "Cannot identify test download")
        uri = collection + "/" + ids[0]
        try:
            # exec-in doesn't guarantee a completed ContentProvider write on EOF.
            # Stage and verify the exact bytes before dispatching the Android intent.
            body = (b"LAN P2P consent test. " * 40000) + b"final"
            staging = "/data/local/tmp/" + name
            with tempfile.TemporaryDirectory() as td:
                src = Path(td) / name
                src.write_bytes(body)
                self.adb("push", str(src), staging)
                try:
                    self.shell("sh", "-c", f"content write --uri {uri} < {staging}")
                    self.shell("sh", "-c", f"content read --uri {uri} > {staging}.check")
                    self.adb("pull", staging + ".check", str(src) + ".check")
                    require(Path(str(src) + ".check").read_bytes() == body,
                            "Test download differs after writing")
                finally:
                    self.shell("rm", "-f", staging, staging + ".check")
            yield name, uri, body
        finally:
            self.shell("content", "delete", "--uri", uri, "--where", f"_display_name='{name}'")

    def view(self, uri):
        self.shell("am", "start", "-W", "-a", "android.intent.action.VIEW",
                   "-d", uri, "-t", "application/octet-stream", "--grant-read-uri-permission", "-p", APP)

    def choose_document(self, filename):
        """Select only the named fixture in AOSP DocumentsUI."""
        def lookup(root, search=False):
            for node in root.iter("node"):
                if not node.get("package", "").endswith(".documentsui"):
                    continue
                if not search and node.get("text") == filename:
                    return node.attrib
                if search and (node.get("resource-id", "").endswith("/option_menu_search")
                               or node.get("content-desc") in ("Search", "搜索")):
                    return node.attrib

        def click(attrs):
            left, top, right, bottom = map(int, re.findall(r"\d+", attrs["bounds"]))
            self.shell("input", "tap", (left + right) // 2, (top + bottom) // 2)

        root = self.wait("system document picker", lambda r: lookup(r) or lookup(r, True))
        if not lookup(root):
            click(lookup(root, True))
            time.sleep(.6)
            self.shell("input", "text", filename)
            self.shell("input", "keyevent", "KEYCODE_ENTER")
            root = self.wait("test document", lookup)
        click(lookup(root))


def exercise(phone, root, stack, screenshots=None, picker=False):
    def capture(name):
        if screenshots:
            screenshots.mkdir(exist_ok=True, parents=True)
            # Use the local AVD display. Guest screencap can stay black just after a secure dialog.
            with tempfile.TemporaryDirectory() as out:
                phone.adb("emu", "screenrecord", "screenshot", out)
                image, = Path(out).glob("*.png")
                (screenshots / f"android-{name}.png").write_bytes(image.read_bytes())

    first = Desktop(root, "Desk-A", stack)
    second = Desktop(root, "Desk-B", stack)
    phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity")
    phone.wait("onboarding", lambda r: find(r, "code"))
    capture("welcome")
    phone.tap("code")
    phone.pair(first)
    phone.wait("one paired device", lambda r: find(r, "target_name", first.name))
    phone.tap("target_name", first.name)
    phone.wait("device actions", lambda r: find(r, None, "传输文件") and not find(r, "permission_auto"))
    capture("send")
    phone.shell("input", "keyevent", "KEYCODE_BACK")
    phone.tap("target_pair")
    phone.tap(text="输入配对码")
    phone.pair(second)

    def both(r):
        return find(r, "target_name", first.name) and find(r, "target_name", second.name)

    def popup(name):
        phone.wait("two online targets in popup", lambda r: both(r) and find(r, "target_file_name", name)
                   and find(r, "target_close") and not find(r, "transfer_tasks")
                   and not find(r, None, "确认发送"))

    def verify_inbox(filename, contents):
        listing = phone.shell("content", "query", "--uri", "content://media/external_primary/downloads",
                              "--projection", "_id", "--where", f"_display_name='{filename}'")
        keys = re.findall(r"_id=(\d+)", listing)
        require(len(keys) == 1, "Expected one received file in Downloads")
        uri = "content://media/external_primary/downloads/" + keys[0]
        require(phone.adb("exec-out", "content", "read", "--uri", uri) == contents, "Wrong inbox bytes")

    def offer(desk, label):
        name = label + "-" + uuid.uuid4().hex[:8] + ".txt"
        sample = root / name
        sample.write_bytes((label + " test").encode() * 2048)
        desk.command("offer", id=desk.peer, path=str(sample))
        desk.event("offered")
        return sample

    phone.wait("paired devices", both)
    capture("grid")
    with phone.sample() as (name, uri, body):
        # Check a cold start from outside our own task and keep the system Files
        # screen underneath the translucent popup, just as on a physical device.
        phone.shell("am", "force-stop", APP)
        launcher = phone.shell("cmd", "package", "resolve-activity", "--brief", "-a",
                               "android.intent.action.MAIN", "-c", "android.intent.category.APP_FILES")
        component = launcher.splitlines()[-1]
        require(".documentsui/" in component, "AOSP Files required for the origin check")
        phone.shell("am", "start", "-W", "-n", component, "-a", "android.intent.action.MAIN",
                    "-c", "android.intent.category.LAUNCHER")

        def in_files(r):
            return any(n.get("package", "").endswith(".documentsui") for n in r.iter("node"))

        phone.wait("Files visible before launching popup", in_files)
        phone.view(uri)
        popup(name)
        capture("popup")
        activities = phone.shell("dumpsys", "activity", "activities")
        require(APP + "/.SharePopupActivity" in activities and APP + "/.MainActivity" not in activities,
                "Only the share popup should launch")
        phone.tap("target_close")
        phone.wait("back to Files after close", in_files)
        require(not first.files() and not second.files(), "Closing the sheet sent a file")
        phone.view(uri)
        popup(name)
        phone.tap("target_name", first.name)
        incoming = first.event("incoming")
        require(incoming["name"] == name and incoming["total"] == len(body), "Bad offer")
        require(not first.files() and not second.files(), "Received bytes before approval")
        phone.wait("back to Files after one tap", in_files)
        print("Cold start, dismiss without sending, one tap and return to Files OK", flush=True)
        service = phone.shell("dumpsys", "activity", "services", APP)
        require("SendService" in service and "isForeground=true" in service, "No visible outbound service")
        phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity", "-a", APP + ".TRANSFERS")
        phone.wait("waiting for desktop approval", lambda r: find(r, "background_receive")
                   and find(r, None, name) and find(r, None, f"等待 {first.name} 接受"))
        capture("tasks")
        phone.shell("input", "keyevent", "KEYCODE_BACK")
        time.sleep(.6)
        phone.shell("input","keyevent","KEYCODE_HOME")
        first.command("accept", job=str(incoming["job"]))
        receipt = first.event("finished")
        paths = first.files()
        require(len(paths) == 1 and paths[0].name == name and paths[0].read_bytes() == body
                and not receipt["sending"] and not second.files(), "Wrong target, duplicate or corrupt file")
        require(re.fullmatch(r"\d{4}-\d{2}-\d{2}", paths[0].parent.name), "Expected daily folder")
        time.sleep(1)
        require("SendService" not in phone.shell("dumpsys", "activity", "services", APP),
                "Outbound service should stop")
        print("Android background upload, approval and local date folder OK",flush=True)

        phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity")
        phone.wait("return to devices without stale share", lambda r: both(r)
                   and find(r, "target_heading", "我的设备") and not find(r, "target_file_name"))
        sample = offer(first, "decline")
        phone.wait("incoming request", lambda r: find(r, "confirm_file_name", sample.name)
                   and find(r, "confirm_name", first.name))
        capture("ask")
        phone.tap(text="拒绝")
        first.event("declined")
        sample = offer(first, "approve")
        phone.wait("next request", lambda r: find(r, "confirm_file_name", sample.name))
        phone.tap(text="接受")
        first.event("finished")
        time.sleep(1)
        verify_inbox(sample.name, sample.read_bytes())
        print("Manual receive and decline from non-default peer OK", flush=True)

        def more_for_first(r):
            # Compose exposes the card's secondary action as a sibling semantics node.
            name = find(r, "target_name", first.name)
            if not name:
                return None
            x, y, x2, y2 = map(int, re.findall(r"\d+", name["bounds"]))
            for card in r.iter("node"):
                if not card.get("resource-id", "").endswith("/device_card"):
                    continue
                l, t, right, bottom = map(int, re.findall(r"\d+", card.get("bounds")))
                if l <= x <= x2 <= right and t <= y <= y2 <= bottom:
                    for more in r.iter("node"):
                        if not more.get("resource-id", "").endswith("/target_more"):
                            continue
                        a,b,c,d = map(int, re.findall(r"\d+", more.get("bounds")))
                        if l < (a+c)//2 < right and t < (b+d)//2 < bottom:
                            return more.attrib
            return None
        root_ui = phone.wait("device details", more_for_first)
        x,y,x2,y2 = map(int, re.findall(r"\d+",more_for_first(root_ui)["bounds"]))
        phone.shell("input", "tap", (x+x2)//2, (y+y2)//2)
        phone.wait("manual default", lambda r: selected(r, "permission_tap"))
        phone.tap("permission_auto")
        phone.wait("automatic selected", lambda r: selected(r, "permission_auto"))
        capture("details")
        phone.tap("permission_save")
        time.sleep(1)
        phone.shell("am","force-stop",APP)
        phone.shell("am","start","-W","-n",APP+"/.MainActivity")
        phone.wait("restored devices", both)
        auto = offer(first, "auto")
        first.event("finished")
        time.sleep(1)
        verify_inbox(auto.name, auto.read_bytes())
        manual = offer(second, "still-manual")
        phone.wait("other sender still requires approval", lambda r: find(r,"confirm_file_name", manual.name))
        phone.tap(text="拒绝")
        second.event("declined")
        print("Per-device automatic acceptance, restart and isolation OK", flush=True)

        # adb's am command does not add a ClipData grant for a URI extra. Supply
        # the grant via -d. SharePopupActivity still has to read the SEND stream extra.
        phone.shell("am", "start", "-W", "-a", "android.intent.action.SEND", "-t",
                    "application/octet-stream", "--eu", "android.intent.extra.STREAM", uri,
                    "--grant-read-uri-permission", "-d", uri, "-n", APP + "/.SharePopupActivity")
        phone.wait("Android share entry", lambda r: find(r, "target_file_name", name))
        print("System share reopens picker for selected file OK", flush=True)
        phone.wait("both targets before disconnect", both)
        first.stop()
        phone.wait("only Desk-B online", lambda r: find(r, "target_name", second.name)
                   and not find(r, "target_name", first.name), timeout=35)
        require(not second.files(), "Fallback sent a file to the default device")
        print("Offline target disappeared, no unintended send", flush=True)
        if picker:
            phone.tap("target_close")
            time.sleep(.6)
            phone.shell("am", "start", "-W", "-n", APP + "/.MainActivity")
            phone.wait("online peer", lambda r: find(r, "target_name", second.name)
                       and find(r, "target_state", "在线"))
            phone.tap("target_name", second.name)
            phone.tap("send")
            phone.choose_document(name)
            phone.wait("picked document and device", lambda r: find(r, "confirm_name", second.name)
                       and find(r, "confirm_file_name", name))
            phone.tap(text="确认发送")
            incoming = second.event("incoming")
            second.command("accept", job=str(incoming["job"]))
            second.event("finished")
            listing = second.files()
            require(len(listing) == 1 and listing[0].name == name and listing[0].read_bytes() == body,
                    "File from the document picker was not delivered correctly")
            print("Device card, Android document picker and confirmed delivery OK", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial", help="Explicit disposable emulator serial, e.g. emulator-5576")
    parser.add_argument("--screenshots", type=Path)
    parser.add_argument("--picker", action="store_true", help="Also exercise AOSP DocumentsUI")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        exercise(Phone(args.serial), Path(tmp), stack, args.screenshots, args.picker)
