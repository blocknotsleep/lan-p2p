"""Run against the release CLI on loopback. Uses a temporary directory and about 1.1 GiB."""
import concurrent.futures
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import time

CLI = Path(__file__).resolve().parents[1] / "target/release/lan-p2p"


def run(state, *args, data=None):
    return subprocess.run(
        [CLI, "--state", state, *args], input=data, stdout=subprocess.PIPE,
        check=True, timeout=180
    ).stdout


def digest(path):
    with path.open("rb") as stream:
        result = hashlib.sha256()
        while chunk := stream.read(1024 * 1024):
            result.update(chunk)
        return result.digest()


def test(root):
    host = root / "host"
    inbox = root / "inbox"
    with subprocess.Popen(
        [CLI, "--state", host, "serve", "--bind", "127.0.0.1:0", "--inbox", inbox],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
    ) as listener:
        try:
            addr = listener.stderr.readline().decode().split()[1]
            phones = [root / str(i) for i in range(3)]
            for i, phone in enumerate(phones):
                ticket = run(host, "invite", addr, "--text-only")
                run(phone, "pair", "--name", "Phone" + str(i), data=ticket)
            video = root / "sample.bin"
            with video.open("wb") as out:
                out.write(os.urandom(1024 * 1024))
                out.truncate(1024**3)
            started = time.monotonic()
            run(phones[0], "send", video)
            print("1 GiB local elapsed", round(time.monotonic() - started, 2), "s", flush=True)
            assert digest(video) == digest(next(inbox.glob("*/sample.bin")))
            print("1 GiB SHA-256 OK", flush=True)
            small = root / "concurrent.bin"
            small.write_bytes(os.urandom(16 * 1024 * 1024))
            with concurrent.futures.ThreadPoolExecutor(3) as pool:
                list(pool.map(lambda phone: run(phone, "send", small), phones))
            result = list(inbox.glob("*/concurrent*.bin"))
            assert len(result) == 3 and all(digest(i) == digest(small) for i in result)
            print("3 clients x 16 MiB SHA-256 OK", flush=True)
        finally:
            listener.terminate()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        test(Path(directory))
