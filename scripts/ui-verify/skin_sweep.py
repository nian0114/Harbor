#!/usr/bin/env python3
"""Single-process 6-skin orthogonal sweep + live C-D-139 real-window check.

Launches Harbor.app ONCE (instead of 96 cold starts) to capture all 6 app skins
on the Hosts list page and verify C-D-139 live focus preservation during a real
Vault snippet update on both Snippets and Shell History.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
CAPTURE_DIR = ROOT / "scripts/capture-ui-diff"
sys.path.insert(0, str(CAPTURE_DIR))

from capture import (  # noqa: E402
    CHROME,
    Prototype,
    app_env,
    capture_native_window_from_desktop,
    ensure_mac_foreground,
    run as capture_run,
    verify_mac_bundle_signature,
    wait_for,
)
from hosts_extras import seed_hosts  # noqa: E402
from native import wait_state  # noqa: E402
from variant_capture import APP_THEMES, select_app_theme  # noqa: E402


def sample_canvas_hex(png_path: Path) -> str:
    """Sample actual rendered canvas background RGB from bottom-right empty area."""
    from PIL import Image
    with Image.open(png_path) as img:
        rgb = img.convert("RGB")
        w, h = rgb.size
        r, g, b = rgb.getpixel((min(w - 40, 1350), min(h - 40, 860)))
        return f"#{r:02x}{g:02x}{b:02x}"


def hex_close(a: str | None, b: str | None, tol: int = 2) -> bool:
    if not a or not b or not a.startswith("#") or not b.startswith("#"):
        return False
    ra, ga, ba = int(a[1:3], 16), int(a[3:5], 16), int(a[5:7], 16)
    rb, gb, bb = int(b[1:3], 16), int(b[3:5], 16), int(b[5:7], 16)
    return abs(ra - rb) <= tol and abs(ga - gb) <= tol and abs(ba - bb) <= tol


def run_macos_sweep(binary: Path, out: Path, themes: list[str], *, native_window: bool, run_live_cd139: bool) -> dict:
    macos_dir = out / "macos"
    macos_dir.mkdir(parents=True, exist_ok=True)
    bundle = binary.parent.parent.parent
    result: dict = {"skins": {}, "live_checks": {}}

    with tempfile.TemporaryDirectory(prefix="harbor-ui-verify-sweep-") as tmp:
        data = Path(tmp)
        (data / "language").write_text("zh_CN\n", encoding="utf-8")
        env = app_env(data)
        verify_mac_bundle_signature(bundle, env)

        def dev(command: str) -> str:
            verb, _, rest = command.partition(" ")
            if verb == "dialog-fill":
                field, _, text = rest.partition(" ")
                rest = field + " " + base64.b64encode(text.encode()).decode()
            reply = capture_run([str(ROOT / "scripts/dev-mac.sh"), verb, rest], env)
            if not reply or reply.startswith("ERR") or "\nTIMEOUT" in reply:
                raise RuntimeError(f"dev.sock {command}: {reply or 'no response'}")
            if verb in ("ui-click", "ui-menu"):
                time.sleep(0.12)
            if verb == "activate":
                ensure_mac_foreground(
                    bundle,
                    lambda: json.loads(dev("ui-focus-info")),
                    lambda: capture_run([str(ROOT / "scripts/dev-mac.sh"), "activate"], env),
                    env,
                )
            return reply.removeprefix("OK ")

        def snap(dest: Path) -> None:
            dest.unlink(missing_ok=True)
            if native_window:
                capture_native_window_from_desktop(dev, dest, env)
            else:
                dev(f"snapshot-ui {dest}")
            if not dest.is_file() or dest.stat().st_size == 0:
                raise RuntimeError(f"Empty capture output: {dest}")

        with (data / "app.log").open("w+b") as logs:
            arguments = [
                "-NSNavLastRootDirectory", str(data),
                "-NSNavLastCurrentDirectory", str(data),
            ]
            if bundle.suffix == ".app":
                cmd = [
                    "/usr/bin/open", "-n", "-W",
                    "--stdout", str(data / "app.log"),
                    "--stderr", str(data / "app.log"),
                ]
                for key in (
                    "HARBOR_DATA_DIR", "HARBOR_DEMO", "HARBOR_DEV_ACTIONS",
                    "HARBOR_DEK_FILE", "HARBOR_CAPTURE_PANEL_DIR",
                    "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "ZDOTDIR",
                ):
                    cmd.extend(["--env", f"{key}={env[key]}"])
                cmd.extend([str(bundle), "--args", *arguments])
            else:
                cmd = [str(binary), *arguments]

            proc = subprocess.Popen(
                cmd, cwd=ROOT, env=env,
                stdin=subprocess.DEVNULL, stdout=logs, stderr=subprocess.STDOUT,
            )
            app_pid = None
            try:
                def ready() -> bool:
                    nonlocal app_pid
                    if proc.poll() is not None:
                        raise RuntimeError(f"Harbor exited early: rc={proc.returncode}")
                    if not (data / "dev.sock").exists():
                        return False
                    state = json.loads(dev("state"))
                    if not state:
                        return False
                    app_pid = int(state.get("pid", 0)) or None
                    return True

                wait_for(ready, "Harbor dev.sock did not become ready")
                dev("resize 1400 900")
                dev("activate")

                # Seed 6 realistic loopback hosts ONCE for all 6 skins
                fixture = seed_hosts(dev)
                expected_ids = set(fixture["host_ids"].values())

                for theme in themes:
                    if theme not in APP_THEMES:
                        raise ValueError(f"Unknown app theme: {theme}")
                    select_app_theme(dev, theme)
                    dev("select-sidebar 0")
                    dev("ui-click id=hosts-mode-list")
                    wait_state(
                        dev,
                        "ui-info class=HostRowView",
                        lambda raw: {r["id"].removeprefix("host-row-") for r in json.loads(raw)} == expected_ids,
                    )
                    time.sleep(0.18)
                    expected_bg = APP_THEMES[theme][1].lower()
                    dest = macos_dir / f"skin-{theme}.png"
                    snap(dest)
                    actual_bg = sample_canvas_hex(dest)
                    result["skins"][theme] = {
                        "status": "captured",
                        "path": str(dest.relative_to(out)),
                        "sha256": hashlib.sha256(dest.read_bytes()).hexdigest(),
                        "content_color": actual_bg,
                        "expected_content_color": expected_bg,
                        "color_match": hex_close(actual_bg, expected_bg, tol=2),
                    }

                # Live real-window C-D-139 verification (Snippets + Shell History)
                if run_live_cd139:
                    select_app_theme(dev, "harbor-light")
                    result["live_checks"]["C-D-139"] = verify_live_cd139(dev)
            finally:
                try:
                    dev("quit-force")
                except Exception:
                    pass
                if app_pid:
                    try:
                        os.kill(app_pid, 15)
                    except OSError:
                        pass
                try:
                    proc.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    proc.kill()
    return result


def verify_live_cd139(dev) -> dict:
    """Verify real-window search focus & query preservation across Vault refresh."""
    checks = {}
    dev("select-sidebar 3")
    wait_state(dev, "ui-info id=snip-search", lambda raw: len(json.loads(raw)) == 1)

    # 1. Snippets subpage
    dev("ui-focus id=snip-search")
    wait_state(dev, "ui-focus-info", lambda raw: json.loads(raw).get("id") == "snip-search")
    dev("dialog-fill snip-search retained")
    wait_state(dev, "ui-info id=snip-search", lambda raw: json.loads(raw)[0].get("text") == "retained")

    b_title = base64.b64encode(b"retained live snippet").decode()
    b_body = base64.b64encode(b"echo retained_live").decode()
    created_id = dev(f"snippet-new {b_title} {b_body} global").strip()
    time.sleep(0.25)

    focus_after = json.loads(dev("ui-focus-info")).get("id")
    text_after = json.loads(dev("ui-info id=snip-search"))[0].get("text")
    card_present = len(json.loads(dev(f"ui-info id=snip-card-{created_id}"))) == 1
    checks["snippets"] = {
        "passed": focus_after == "snip-search" and text_after == "retained" and card_present,
        "focus_after": focus_after,
        "text_after": text_after,
        "incoming_card_visible": card_present,
        "created_id": created_id,
    }

    # 2. Shell History subpage
    dev("ui-click id=snip-hist")
    wait_state(dev, "ui-info id=hist-search", lambda raw: len(json.loads(raw)) == 1)
    dev("ui-focus id=hist-search")
    wait_state(dev, "ui-focus-info", lambda raw: json.loads(raw).get("id") == "hist-search")
    dev("dialog-fill hist-search retained")
    wait_state(dev, "ui-info id=hist-search", lambda raw: json.loads(raw)[0].get("text") == "retained")

    b_title2 = base64.b64encode(b"retained history trigger").decode()
    b_body2 = base64.b64encode(b"echo trigger").decode()
    dev(f"snippet-new {b_title2} {b_body2} global")
    time.sleep(0.25)

    h_focus = json.loads(dev("ui-focus-info")).get("id")
    h_text = json.loads(dev("ui-info id=hist-search"))[0].get("text")
    checks["history"] = {
        "passed": h_focus == "hist-search" and h_text == "retained",
        "focus_after": h_focus,
        "text_after": h_text,
    }
    passed = checks["snippets"]["passed"] and checks["history"]["passed"]
    return {"status": "passed" if passed else "failed", "details": checks}


def run_proto_sweep(out: Path, themes: list[str]) -> dict:
    proto_dir = out / "proto"
    proto_dir.mkdir(parents=True, exist_ok=True)
    result: dict = {}
    with ExitStack() as stack:
        driver = Prototype(stack, CHROME, "mac", foreground=False)
        for theme in themes:
            dest = proto_dir / f"skin-{theme}.png"
            dest.unlink(missing_ok=True)
            driver.capture(5, dest, app_theme=theme, host_variant="group-tag")
            result[theme] = {
                "status": "captured",
                "path": str(dest.relative_to(out)),
                "sha256": hashlib.sha256(dest.read_bytes()).hexdigest(),
            }
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=ROOT / ".cache/macos-dev/Harbor.app")
    parser.add_argument("--out", type=Path, default=ROOT / ".shots/ui-verify")
    parser.add_argument("--themes", nargs="+", default=list(APP_THEMES.keys()))
    parser.add_argument("--target", choices=("both", "macos", "proto"), default="both")
    parser.add_argument("--native-window", action="store_true")
    parser.add_argument("--skip-live-cd139", action="store_true")
    args = parser.parse_args()

    out = args.out.expanduser().resolve()
    out.mkdir(parents=True, exist_ok=True)
    summary: dict = {"themes": args.themes, "macos": {}, "proto": {}, "live_checks": {}}

    if args.target in ("both", "proto"):
        summary["proto"] = run_proto_sweep(out, args.themes)

    if args.target in ("both", "macos"):
        app = args.app.expanduser().resolve()
        binary = app / "Contents/MacOS/Harbor" if app.suffix == ".app" else app
        if not binary.is_file():
            raise SystemExit(f"Harbor binary not found: {binary}")
        mac_res = run_macos_sweep(
            binary, out, args.themes,
            native_window=args.native_window,
            run_live_cd139=not args.skip_live_cd139,
        )
        summary["macos"] = mac_res["skins"]
        summary["live_checks"] = mac_res["live_checks"]

    (out / "skin-sweep.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n")
    ok_skins = all(v.get("status") == "captured" and v.get("color_match", True) for v in summary["macos"].values())
    ok_live = all(v.get("status") == "passed" for v in summary["live_checks"].values())
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    sys.exit(0 if (ok_skins and ok_live) else 1)


if __name__ == "__main__":
    main()
