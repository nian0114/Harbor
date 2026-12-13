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
        # A killed instance cannot unlink its socket. Its PTY children may
        # still hold the listener while the new instance starts.
        (root / "dev.sock").unlink(missing_ok=True)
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
        return {window["id"]: (window.get("selectedTabID"), [
            (tab["id"], tab.get("split"), tab.get("focusedPaneID"),
             sorted(pane["id"] for pane in tab["panes"]))
            for tab in window["tabs"]])
            for window in snapshot.get(key, []) if window["tabs"]}

    def checkpoint(key, count):
        windows = layout(key)
        if len(windows) != count:
            return None
        directions = []
        for selected, tabs in windows.values():
            for tab, split, focus, panes in tabs:
                if selected == tab and split and len(panes) == 2 and focus in panes:
                    directions.append(split["horizontal"])
        if (sorted(directions) == ([True] if count == 1 else [False, True])
                and any(len(tabs) >= 2 for _, tabs in windows.values())):
            return windows

    with launch() as first:
        command("newtab")
        command("newtab")
        script = f"printf '%s%s\\n' {marker[:16]} {marker[16:]}\n"
        command("type " + base64.b64encode(script.encode()).decode())
        wait_for(first, lambda: marker.encode() in command("state"), "terminal output")
        command("action split-right")
        wait_for(first, lambda: checkpoint("windows", 1), "horizontal split")
        command("action new-window")
        wait_for(first, lambda: command("newtab-secondary").strip() == b"OK", "secondary terminal")
        command("action split-down")
        before = wait_for(first, lambda: checkpoint("windows", 2), "two split windows")
        first.kill()
        if first.wait(timeout=5) != -signal.SIGKILL:
            raise AssertionError("missing SIGKILL")
    with launch() as second:
        pending = wait_for(second, lambda: checkpoint("pending_recovery_windows", 2), "pending recovery")
        active = layout("windows")
        def tab_ids(windows):
            return {tab[0] for _, tabs in windows.values() for tab in tabs}

        if pending != before or set(before).intersection(active) or tab_ids(before).intersection(tab_ids(active)):
            raise AssertionError("original split changed or opened before confirmation")
        command("ui-click session-recover")
        restored = wait_for(second, lambda: checkpoint("windows", 2), "recovered windows")
        if restored != before or layout("pending_recovery_windows"):
            raise AssertionError("restoration changed the split, IDs, focus or pending list")
    print("PASS: SIGKILL, explicit recovery, two windows, splits, tab and pane IDs, focus, terminal content exclusion")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="hb-recovery-", dir="/tmp") as directory:
        run(args.app.resolve() / "Contents/MacOS/Harbor", Path(directory))
