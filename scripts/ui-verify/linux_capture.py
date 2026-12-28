#!/usr/bin/env python3
"""Finite Linux GTK/Xvfb screenshot runner using suite.json scene IDs."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import signal
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
SUITE = ROOT / "scripts/ui-verify/suite.json"
THEMES = ["harbor-light", "nordic-mist", "warm-sand", "midnight-slate", "graphite-pro", "forest-night"]
SCENE_SECTIONS = {
    # Navigation smoke only: list modes, New Tab and Sessions need drivers.
    "SM-N-001": "hosts", "SM-N-008": "keys", "SM-N-013": "snippets",
    "SM-N-015": "known_hosts", "SM-N-022": "share", "SM-62": "appearance",
}


def provenance() -> dict:
    def git(*args):
        return subprocess.run(["git", *args], cwd=ROOT, text=True,
                              capture_output=True, check=True).stdout.rstrip("\n")
    return {"commit": git("rev-parse", "HEAD"),
            "worktree_status": git("status", "--porcelain"),
            "diff_stat": git("diff", "--stat")}


def exit_code(report: dict, smoke_only: bool) -> int:
    items = list(report["scenes"].values()) + list(report["skin_sweep"].values())
    if not items or any(v["status"] != "captured" for v in items):
        return 1
    # A PNG alone proves neither the requested state nor visual correctness.
    return 0 if smoke_only or all(v.get("acceptance") == "passed" for v in items) else 1


def run_capture(binary: Path, data: Path, output: Path, theme: str, section: str) -> dict:
    output.unlink(missing_ok=True)
    viewport = json.loads(SUITE.read_text(encoding="utf-8"))["viewport"]
    # Apply capture settings after the shared runner isolates HOME and D-Bus.
    cmd = [str(ROOT / "linux/tests/run-gtk.sh"), "env", "G_DEBUG=fatal-warnings",
           f"HARBOR_DATA_DIR={data.resolve()}", "HARBOR_DEV_ACTIONS=1",
           f"HARBOR_CAPTURE_THEME={theme}",
           f"HARBOR_CAPTURE_SIZE={viewport['width']}x{viewport['height']}",
           str(binary.resolve()), f"--section={section}", f"--screenshot={output.resolve()}",
           "--screenshot-delay=1800"]
    started = time.monotonic()
    proc = subprocess.Popen(cmd, cwd=ROOT, text=True, start_new_session=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        log, _ = proc.communicate(timeout=30)
        code = proc.returncode
    except subprocess.TimeoutExpired:
        # A wrapper may already have exited while Xvfb still holds the pipe.
        for sig in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(proc.pid, sig)
            except ProcessLookupError:
                break
            if sig == signal.SIGTERM:
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    pass
        log, _ = proc.communicate()
        code = 124
    size = output.stat().st_size if output.is_file() else 0
    dimensions = None
    if size > 1024:
        with output.open("rb") as image:
            header = image.read(24)
        if header.startswith(b"\x89PNG\r\n\x1a\n") and header[12:16] == b"IHDR":
            dimensions = struct.unpack(">II", header[16:24])
    okay = code == 0 and dimensions == (viewport["width"], viewport["height"])
    return {"status": "captured" if okay else "failed", "dimensions": dimensions,
            "returncode": code, "duration_seconds": round(time.monotonic()-started, 2),
            "bytes": size, "command": cmd, "output_tail": log[-1500:]}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/linux/harbor")
    parser.add_argument("--out", type=Path, default=ROOT / ".shots/ui-verify/linux")
    parser.add_argument("--scene", action="append", help="suite.json scene ID; repeatable")
    parser.add_argument("--skins", action="store_true", help="capture all six application skins")
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--smoke-only", action="store_true",
                        help="check capture only, without claiming scene acceptance")
    args = parser.parse_args()
    if not args.skip_build:
        build = subprocess.run(["ninja", "-C", str(ROOT / "build")], cwd=ROOT)
        if build.returncode:
            return build.returncode
    if not args.binary.is_file():
        parser.error(f"missing Linux client binary: {args.binary}")
    suite = json.loads(SUITE.read_text(encoding="utf-8"))
    selected = args.scene or [s["id"] for s in suite["core_scenes"]]
    known = {s["id"]: s for s in suite["core_scenes"]}
    unknown = sorted(set(selected) - known.keys())
    if unknown:
        parser.error("unknown suite scene IDs: " + ", ".join(unknown))
    args.out.mkdir(parents=True, exist_ok=True)
    report = {"schema_version": 2, "suite": suite["name"], "platform": "linux-gtk4",
              "generated_at": datetime.now(timezone.utc).isoformat(), "source": provenance(),
              "mode": "capture-smoke" if args.smoke_only else "acceptance",
              "scenes": {}, "skin_sweep": {}, "blocked_scenes": []}
    for sid in selected:
        scene = known[sid]
        section = SCENE_SECTIONS.get(sid)
        if section is None:
            report["scenes"][sid] = {"status": "blocked", "reason": "no reviewed Linux fixture/driver for this prototype state"}
            report["blocked_scenes"].append(sid)
            continue
        target = args.out / f"{sid}.png"
        with tempfile.TemporaryDirectory(prefix="harbor-ui-") as temp:
            result = run_capture(args.binary, Path(temp) / "data", target, "harbor-light", section)
        report["scenes"][sid] = {"title": scene["title"], "prototype_scene": sid,
                                 "section": section, "image": target.name,
                                 "acceptance": "unverified", **result}
    if args.skins:
        sweep_dir = args.out / "skins"
        sweep_dir.mkdir(exist_ok=True)
        for skin in THEMES:
            target = sweep_dir / f"{skin}.png"
            with tempfile.TemporaryDirectory(prefix="harbor-skin-") as temp:
                data = Path(temp) / "data"
                result = run_capture(args.binary, data, target, skin, "appearance")
                if result["status"] == "captured":
                    # Theme injection is not a pixel/color assertion.
                    result["theme_id"] = skin
            report["skin_sweep"][skin] = {"image": str(target.relative_to(args.out)),
                                          "acceptance": "unverified", **result}
    report["summary"] = {"captured": sum(v.get("status") == "captured" for v in report["scenes"].values()),
                         "failed": sum(v.get("status") == "failed" for v in report["scenes"].values()),
                         "skin_failed": sum(v.get("status") != "captured" for v in report["skin_sweep"].values()),
                         "blocked": len(report["blocked_scenes"]),
                         "skin_captured": sum(v.get("status") == "captured" for v in report["skin_sweep"].values())}
    (args.out / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    html = ["<!doctype html><meta charset='utf-8'><title>Harbor Linux UI Verify</title>",
            "<h1>Harbor Linux UI Verify</h1>",
            "<p>Capture only: fixture, behavior and visual acceptance remain unverified.</p>",
            f"<p>{report['summary']}</p>"]
    for sid, item in report["scenes"].items():
        html.append(f"<h2>{sid}: {item.get('title', '')} — {item['status']}</h2>")
        if item.get("image"):
            html.append(f"<img width='700' src='{item['image']}'>")
    (args.out / "report.html").write_text("\n".join(html) + "\n", encoding="utf-8")
    print(json.dumps(report["summary"], ensure_ascii=False))
    return exit_code(report, args.smoke_only)


if __name__ == "__main__":
    sys.exit(main())
