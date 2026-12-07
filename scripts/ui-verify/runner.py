#!/usr/bin/env python3
"""Unattended macOS Aqua desktop runner for Harbor automated UI verification.

Designed to be supervised by a user LaunchAgent (KeepAlive=true, Aqua session).
Only accepts strictly validated capture job descriptors under <out>/control/.
Never executes arbitrary shell commands.
"""
from __future__ import annotations

import argparse
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CAPTURE_DIR = ROOT / "scripts/capture-ui-diff"
sys.path.insert(0, str(CAPTURE_DIR))

from capture import read_matrix  # noqa: E402
from variant_capture import APP_THEMES  # noqa: E402


def validate_job(job: dict, matrix: dict) -> tuple[str, dict]:
    if not isinstance(job, dict):
        raise ValueError("Job must be a JSON object")
    mode = job.get("mode", "scenes")
    if mode == "scenes":
        allowed = {"mode", "ids", "include_prototype", "native_window"}
        extra = set(job) - allowed
        if extra:
            raise ValueError(f"Unexpected fields for scenes job: {sorted(extra)}")
        ids = job.get("ids", [])
        if not isinstance(ids, list) or not ids or any(not isinstance(i, str) or i not in matrix for i in ids):
            raise ValueError("Invalid scene IDs for baseline matrix")
        return "scenes", {
            "ids": ids,
            "include_prototype": bool(job.get("include_prototype", True)),
            "native_window": bool(job.get("native_window", True)),
        }
    if mode == "skin-sweep":
        allowed = {"mode", "themes", "include_prototype", "native_window", "live_cd139"}
        extra = set(job) - allowed
        if extra:
            raise ValueError(f"Unexpected fields for skin-sweep job: {sorted(extra)}")
        themes = job.get("themes", list(APP_THEMES.keys()))
        if not isinstance(themes, list) or not themes or any(t not in APP_THEMES for t in themes):
            raise ValueError("Invalid theme list for skin-sweep job")
        return "skin-sweep", {
            "themes": themes,
            "include_prototype": bool(job.get("include_prototype", True)),
            "native_window": bool(job.get("native_window", True)),
            "live_cd139": bool(job.get("live_cd139", True)),
        }
    raise ValueError(f"Unsupported job mode: {mode!r}")


def execute_job(mode: str, params: dict, *, app: Path, out: Path, baseline: Path, log_path: Path) -> dict:
    control = out / "control"
    if mode == "scenes":
        inc_flag = control / "include-prototype"
        nat_flag = control / "native-window"
        if params["include_prototype"]:
            inc_flag.touch()
        else:
            inc_flag.unlink(missing_ok=True)
        if params["native_window"]:
            nat_flag.touch()
        else:
            nat_flag.unlink(missing_ok=True)
        cmd = [
            sys.executable, str(CAPTURE_DIR / "capture.py"), "app", "--foreground",
            "--app", str(app), "--out", str(out), "--baseline", str(baseline),
            *params["ids"],
        ]
    else:
        target = "both" if params["include_prototype"] else "macos"
        cmd = [
            sys.executable, str(HERE / "skin_sweep.py"),
            "--app", str(app), "--out", str(out), "--target", target,
            "--themes", *params["themes"],
        ]
        if params["native_window"]:
            cmd.append("--native-window")
        if not params["live_cd139"]:
            cmd.append("--skip-live-cd139")

    t0 = time.monotonic()
    with log_path.open("w", encoding="utf-8") as log:
        proc = subprocess.run(cmd, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    return {
        "mode": mode,
        "exit_code": proc.returncode,
        "duration_seconds": round(time.monotonic() - t0, 2),
        "params": params,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=ROOT / ".cache/be49-ui-fixes/Harbor.app")
    parser.add_argument("--baseline", type=Path, default=ROOT / "docs/dev/ui-baseline.md")
    parser.add_argument("--out", type=Path, default=ROOT / ".shots/ui-verify")
    parser.add_argument("--idle-minutes", type=int, default=0, help="0 = run forever (LaunchAgent mode)")
    args = parser.parse_args()

    if sys.platform != "darwin":
        parser.error("macOS only")

    app = args.app.expanduser().resolve()
    out = args.out.expanduser().resolve()
    baseline = args.baseline.expanduser().resolve()
    matrix = read_matrix(baseline)

    control = out / "control"
    control.mkdir(parents=True, exist_ok=True)
    lock_file = (control / ".runner.lock").open("a")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        parser.error(f"A UI verification runner already owns {out}")

    ready_path = control / "ready.json"

    def write_ready():
        ready_path.write_text(json.dumps({
            "ready": True,
            "pid": os.getpid(),
            "app": str(app),
            "out": str(out),
            "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "modes": ["scenes", "skin-sweep"],
        }, indent=2) + "\n")

    write_ready()
    print(f"[ui-runner] ready pid={os.getpid()} out={out} app={app}", flush=True)
    deadline = None if args.idle_minutes <= 0 else time.monotonic() + args.idle_minutes * 60

    try:
        while deadline is None or time.monotonic() < deadline:
            if (control / "stop").exists():
                (control / "stop").unlink(missing_ok=True)
                break
            for req in sorted(control.glob("request-*.json")):
                running = req.with_suffix(".running")
                try:
                    req.replace(running)
                except FileNotFoundError:
                    continue
                res_path = req.with_name(req.stem.replace("request-", "result-", 1) + ".json")
                log_path = res_path.with_suffix(".log")
                try:
                    job = json.loads(running.read_text(encoding="utf-8"))
                    mode, params = validate_job(job, matrix)
                    binary = app / "Contents/MacOS/Harbor" if app.suffix == ".app" else app
                    if not binary.is_file():
                        raise FileNotFoundError(f"Harbor app missing: {app}")
                    result = execute_job(mode, params, app=app, out=out, baseline=baseline, log_path=log_path)
                except Exception as exc:
                    result = {"error": str(exc), "exit_code": 1}
                tmp_res = res_path.with_suffix(".tmp")
                tmp_res.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
                tmp_res.replace(res_path)
                running.unlink(missing_ok=True)
                if deadline is not None:
                    deadline = time.monotonic() + args.idle_minutes * 60
            time.sleep(0.3)
    finally:
        ready_path.unlink(missing_ok=True)
        lock_file.close()


if __name__ == "__main__":
    main()
