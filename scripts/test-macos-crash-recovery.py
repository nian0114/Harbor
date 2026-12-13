"""Exercise the real debug app's SIGKILL recovery banner in an isolated store."""
import argparse
import base64
import contextlib
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import tempfile
import time
import uuid


def wait_for(process, probe, description):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise RuntimeError(f"Harbor exited during {description} ({process.returncode})")
        try:
            value = probe()
            if value:
                return value
        except (FileNotFoundError, ConnectionRefusedError):
            pass
        time.sleep(.1)
    raise TimeoutError(description)


def run(executable, root):
    env = dict(os.environ, HARBOR_DATA_DIR=str(root), HARBOR_DEK_FILE="1",
               HARBOR_DEV_ACTIONS="1", HARBOR_DEMO="1", HISTFILE="/dev/null")
    marker = uuid.uuid4().hex
    state = root / "session-state.json"

    def command(line):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(5)
            client.connect(str(root / "dev.sock"))
            client.sendall((line + "\n").encode())
            result = client.makefile("rb").readline()
            if not result or result.startswith(b"ERR"):
                raise RuntimeError(f"{line.split()[0]} failed: {result[:100]!r}")
            return result

    @contextlib.contextmanager
    def launch():
        process = subprocess.Popen([executable], env=env, stdout=subprocess.DEVNULL)
        try:
            wait_for(process, lambda: command("state"), "debug socket")
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()

    def layout(key):
        raw = state.read_bytes()
        if marker.encode() in raw:
            raise AssertionError("terminal content persisted in session layout")
        snapshot = json.loads(raw)
        if snapshot["clean_exit"]:
            raise AssertionError("running app marked clean")
        for window in snapshot.get(key, []):
            for tab in window["tabs"]:
                if len(tab["panes"]) == 2 and tab.get("split"):
                    return (tab["id"], tab["split"], tab["focusedPaneID"],
                            sorted(pane["id"] for pane in tab["panes"]))

    with launch() as first:
        command("newtab")
        script = f"printf '%s%s\\n' {marker[:16]} {marker[16:]}\n"
        command("type " + base64.b64encode(script.encode()).decode())
        wait_for(first, lambda: marker.encode() in command("state"), "terminal output")
        command("action split-right")
        before = wait_for(first, lambda: layout("windows"), "split checkpoint")
        first.kill()
        if first.wait(timeout=5) != -signal.SIGKILL:
            raise AssertionError("missing SIGKILL")
    with launch() as second:
        pending = wait_for(second, lambda: layout("pending_recovery_windows"), "pending recovery")
        if pending != before or layout("windows"):
            raise AssertionError("original split changed or opened before confirmation")
        command("ui-click session-recover")
        restored = wait_for(second, lambda: layout("windows"), "recovered split")
        if restored != before or layout("pending_recovery_windows"):
            raise AssertionError("restoration changed the split, IDs, focus or pending list")
    print("PASS: SIGKILL, explicit recovery, split, pane IDs, focus, terminal content exclusion")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="hb-recovery-", dir="/tmp") as directory:
        run(args.app.resolve() / "Contents/MacOS/Harbor", Path(directory))
