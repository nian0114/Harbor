#!/usr/bin/env python3
"""Unattended master macOS UI verification gate for Harbor.

Runs deterministic headless checks + fixed 38-scene desktop visual verification
(32 core scenes + 6-skin orthogonal sweep + live C-D-139 focus check) with
machine-readable waivers and hard stopping criteria.

Exit codes:
  0  All enabled gates PASSED (waived native/engine diffs do not block)
  1  One or more required gates FAILED (see report.json / report.html)
  2  Headless gates passed, but desktop LaunchAgent runner is offline
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import html
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

import numpy as np
from PIL import Image
from scipy.ndimage import uniform_filter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

import check_tokens  # noqa: E402


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def run_cmd(cmd: list[str], *, env: dict | None = None, timeout: int = 600) -> dict:
    t0 = time.monotonic()
    try:
        proc = subprocess.run(
            cmd, cwd=ROOT, env=env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout,
        )
        return {
            "returncode": proc.returncode,
            "duration_seconds": round(time.monotonic() - t0, 2),
            "output": proc.stdout,
        }
    except subprocess.TimeoutExpired as exc:
        out = (exc.stdout or "") if isinstance(exc.stdout, str) else ""
        return {
            "returncode": 124,
            "duration_seconds": round(time.monotonic() - t0, 2),
            "output": out + f"\n[TIMEOUT after {timeout}s]",
        }


def parse_xctest_summary(output: str) -> dict:
    """Parse only the top-level XCTest summary line (avoid double-counting classes)."""
    lines = output.splitlines()
    target_line = None
    for idx, line in enumerate(lines):
        if ("Test Suite 'Selected tests'" in line or "Test Suite 'All tests'" in line) and (
            " passed at " in line or " failed at " in line
        ):
            if idx + 1 < len(lines) and "Executed " in lines[idx + 1]:
                target_line = lines[idx + 1]
    if target_line is None:
        for line in reversed(lines):
            if "Executed " in line and " tests, with " in line:
                target_line = line
                break
    executed = failed = skipped = 0
    if target_line:
        parts = target_line.split()
        try:
            i = parts.index("Executed")
            executed = int(parts[i + 1])
            w = parts.index("with")
            for tok_idx, tok in enumerate(parts[w + 1:]):
                if tok.startswith("failure"):
                    failed = int(parts[w + tok_idx])
                elif tok.startswith("skipped"):
                    skipped = int(parts[w + tok_idx])
        except (ValueError, IndexError):
            pass
    return {"executed": executed, "failed": failed, "skipped": skipped}


def stage_tokens() -> dict:
    t0 = time.monotonic()
    res = check_tokens.run_check()
    res["duration_seconds"] = round(time.monotonic() - t0, 3)
    return res


def stage_i18n() -> dict:
    res = run_cmd([sys.executable, str(ROOT / "scripts/check-i18n.py"), str(ROOT)], timeout=60)
    lines = [l.strip() for l in res["output"].splitlines() if l.strip()]
    return {
        "status": "passed" if res["returncode"] == 0 else "failed",
        "duration_seconds": res["duration_seconds"],
        "summary": " | ".join(lines[-4:]),
        "tail": res["output"][-2000:] if res["returncode"] != 0 else "",
    }


def find_meson() -> str | None:
    candidates = [
        shutil.which("meson"),
        str(Path.home() / ".local/harbor-macos/tools/venv/bin/meson"),
        "/opt/homebrew/bin/meson",
        "/usr/local/bin/meson",
    ]
    for c in candidates:
        if not c:
            continue
        try:
            if os.access(c, os.X_OK):
                return c
        except OSError:
            continue
    return None


def stage_core_tests(core_build: Path) -> dict:
    if not (core_build / "build.ninja").is_file():
        return {"status": "skipped", "reason": f"Core test build dir not found: {core_build}"}
    meson = find_meson()
    skip_env = {"ssh", "keys", "sftp", "pf", "rd", "test_rd"}
    if meson:
        listed = run_cmd([meson, "test", "-C", str(core_build), "--list"], timeout=30)
        if listed["returncode"] == 0:
            avail = [l.strip().split("/")[-1].strip() for l in listed["output"].splitlines() if l.strip()]
            selected = [t for t in avail if t not in skip_env]
            res = run_cmd(
                [meson, "test", "-C", str(core_build), "--print-errorlogs", *selected],
                timeout=180,
            )
            tail_lines = [l for l in res["output"].splitlines() if l.strip()][-12:]
            return {
                "status": "passed" if res["returncode"] == 0 else "failed",
                "runner": "meson",
                "duration_seconds": res["duration_seconds"],
                "selected": len(selected),
                "skipped_env_tests": sorted(t for t in avail if t in skip_env),
                "summary": "\n".join(tail_lines),
            }

    # Direct fallback: execute compiled C core test binaries inside core_build/core/tests
    tests_dir = core_build / "core/tests"
    if not tests_dir.is_dir():
        return {"status": "skipped", "reason": "meson unavailable and no compiled core/tests binaries found"}
    bins = sorted(
        p for p in tests_dir.iterdir()
        if p.is_file() and p.name.startswith("test_") and p.name not in skip_env and os.access(p, os.X_OK)
    )
    t0 = time.monotonic()
    passed = skipped = failed = 0
    failures = []
    for b in bins:
        r = run_cmd([str(b)], timeout=60)
        if r["returncode"] == 0:
            passed += 1
        elif r["returncode"] == 77:
            skipped += 1
        else:
            failed += 1
            failures.append(f"{b.name} (rc={r['returncode']}): {r['output'][-400:]}")
    return {
        "status": "passed" if failed == 0 else "failed",
        "runner": "direct-binaries",
        "duration_seconds": round(time.monotonic() - t0, 2),
        "selected": len(bins),
        "passed": passed,
        "skipped": skipped,
        "failed": failed,
        "failures": failures,
    }


def stage_swift_tests(build_dir: Path, suite: dict, *, all_app_tests: bool = False) -> dict:
    link_file = build_dir / "link-args.json"
    if not link_file.is_file():
        return {"status": "failed", "summary": f"Missing {link_file}; run scripts/build-macos-dev.py first"}
    link = [a for f in load_json(link_file) for a in ("-Xlinker", f)]
    base_cmd = [
        "/usr/bin/swift", "test",
        "--disable-sandbox",
        "--package-path", str(ROOT / "macos"),
        "--scratch-path", str(build_dir / "swift"),
        "--cache-path", str(build_dir / "swift-cache"),
        "--config-path", str(build_dir / "swift-config"),
        "--security-path", str(build_dir / "swift-security"),
        "-c", "debug",
    ]
    results = {}
    overall_ok = True

    with tempfile.TemporaryDirectory(prefix="harbor-ui-verify-swift-") as tmp:
        env = dict(
            os.environ,
            CLANG_MODULE_CACHE_PATH=str(build_dir / "clang-cache"),
            HARBOR_DATA_DIR=tmp,
            HARBOR_DEK_FILE="1",
            HARBOR_DEMO="1",
        )
        # 1. HarborTests (unit/model/theme/vault)
        r1 = run_cmd([*base_cmd, "--filter", "HarborTests", *link], env=env, timeout=300)
        s1 = parse_xctest_summary(r1["output"])
        ok1 = r1["returncode"] == 0
        overall_ok = overall_ok and ok1
        results["HarborTests"] = {
            "status": "passed" if ok1 else "failed",
            "duration_seconds": r1["duration_seconds"],
            **s1,
            "tail": "" if ok1 else r1["output"][-3000:],
        }

        # 2. HarborAppTests (P0/P1 & UI layout/form/theme suite or full target)
        app_filter = "HarborAppTests" if all_app_tests else suite["headless_test_gates"]["app_test_filter"]
        r2 = run_cmd([*base_cmd, "--filter", app_filter, *link], env=env, timeout=420)
        s2 = parse_xctest_summary(r2["output"])
        ok2 = r2["returncode"] == 0
        overall_ok = overall_ok and ok2
        results["HarborAppTests"] = {
            "status": "passed" if ok2 else "failed",
            "mode": "full" if all_app_tests else "focused-p0-p1-ui",
            "duration_seconds": r2["duration_seconds"],
            **s2,
            "tail": "" if ok2 else r2["output"][-3000:],
        }

    return {"status": "passed" if overall_ok else "failed", "targets": results}


def runner_status(out: Path) -> tuple[bool, dict | None]:
    ready = out / "control/ready.json"
    if not ready.is_file():
        return False, None
    try:
        info = load_json(ready)
        pid = int(info.get("pid", 0))
        if pid > 0:
            try:
                os.kill(pid, 0)
            except PermissionError:
                # Process exists in another session/sandbox (Aqua LaunchAgent)
                pass
        return bool(info.get("ready")), info
    except (OSError, ValueError, json.JSONDecodeError):
        return False, None


def submit_runner_job(out: Path, name: str, payload: dict, timeout: int = 360) -> dict:
    control = out / "control"
    control.mkdir(parents=True, exist_ok=True)
    req = control / f"request-{name}.json"
    res = control / f"result-{name}.json"
    res.unlink(missing_ok=True)
    tmp = req.with_suffix(".tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n")
    tmp.replace(req)

    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if res.is_file():
            data = load_json(res)
            res.unlink(missing_ok=True)
            return data
        time.sleep(0.4)
    return {"error": f"Timed out waiting for runner job {name} ({timeout}s)", "exit_code": 124}


def compute_ssim(a_gray: np.ndarray, b_gray: np.ndarray, win: int = 7) -> float:
    c1 = (0.01 * 255.0) ** 2
    c2 = (0.03 * 255.0) ** 2
    mu1 = uniform_filter(a_gray, size=win)
    mu2 = uniform_filter(b_gray, size=win)
    s1 = uniform_filter(a_gray * a_gray, size=win) - mu1 * mu1
    s2 = uniform_filter(b_gray * b_gray, size=win) - mu2 * mu2
    s12 = uniform_filter(a_gray * b_gray, size=win) - mu1 * mu2
    num = (2 * mu1 * mu2 + c1) * (2 * s12 + c2)
    den = (mu1 * mu1 + mu2 * mu2 + c1) * (s1 + s2 + c2)
    return float(np.mean(num / np.maximum(den, 1e-8)))


def load_rgb(path: Path) -> np.ndarray:
    with Image.open(path) as img:
        return np.asarray(img.convert("RGB"), dtype=np.float32)


def rgb_to_gray(arr: np.ndarray) -> np.ndarray:
    return 0.299 * arr[:, :, 0] + 0.587 * arr[:, :, 1] + 0.114 * arr[:, :, 2]


def analyze_image_pair(
    mac_path: Path,
    proto_path: Path | None,
    golden_path: Path | None,
    policy: dict,
    *,
    proto_waived: str | None = None,
    backdrop_diff_expected: bool = False,
) -> dict:
    info: dict = {"status": "passed", "issues": [], "warnings": []}
    if not mac_path.is_file():
        return {"status": "failed", "issues": [f"Missing macOS PNG: {mac_path.name}"], "warnings": []}

    mac = load_rgb(mac_path)
    h, w, _ = mac.shape
    info["size"] = [w, h]
    if (w, h) != (1400, 900):
        info["issues"].append(f"Expected 1400x900, got {w}x{h}")
    std = float(np.std(mac))
    info["stddev"] = round(std, 2)
    if std < policy["non_blank_min_stddev"]:
        info["issues"].append(f"Image appears blank/flat (stddev={std:.2f})")

    # Coarse Prototype vs APP structural/color check (handles font/CJK/native chrome differences gracefully)
    if proto_path and proto_path.is_file():
        proto = load_rgb(proto_path)
        if proto.shape == mac.shape:
            # Downsample 10x (140x90) for layout structure similarity (ignores subpixel font raster diffs)
            m_small = np.asarray(Image.fromarray(mac.astype(np.uint8)).resize((140, 90), Image.BILINEAR), dtype=np.float32)
            p_small = np.asarray(Image.fromarray(proto.astype(np.uint8)).resize((140, 90), Image.BILINEAR), dtype=np.float32)
            coarse_ssim = compute_ssim(rgb_to_gray(m_small), rgb_to_gray(p_small), win=5)
            # Regional average RGB delta: titlebar, sidebar, canvas
            tb_delta = float(np.linalg.norm(mac[:44, :, :].mean(axis=(0, 1)) - proto[:44, :, :].mean(axis=(0, 1))))
            sb_delta = float(np.linalg.norm(mac[44:, :200, :].mean(axis=(0, 1)) - proto[44:, :200, :].mean(axis=(0, 1))))
            cv_delta = float(np.linalg.norm(mac[44:, 200:, :].mean(axis=(0, 1)) - proto[44:, 200:, :].mean(axis=(0, 1))))
            info["proto_compare"] = {
                "coarse_ssim": round(coarse_ssim, 4),
                "titlebar_rgb_delta": round(tb_delta, 1),
                "sidebar_rgb_delta": round(sb_delta, 1),
                "canvas_rgb_delta": round(cv_delta, 1),
            }
            if not backdrop_diff_expected:
                if coarse_ssim < 0.55:
                    info["warnings"].append(f"Low coarse structural SSIM vs prototype ({coarse_ssim:.3f})")
                if cv_delta > 45.0:
                    info["warnings"].append(f"High canvas RGB delta vs prototype ({cv_delta:.1f})")
    elif proto_waived:
        info["proto_compare"] = {"waived": proto_waived}
    else:
        info["warnings"].append("Prototype reference PNG missing")

    # Golden same-app regression check (tight tolerance; catches unintended visual regressions automatically)
    if golden_path and golden_path.is_file():
        gold = load_rgb(golden_path)
        if gold.shape != mac.shape:
            info["issues"].append(f"Golden dimension mismatch: {gold.shape} vs {mac.shape}")
        else:
            g_ssim = compute_ssim(rgb_to_gray(mac), rgb_to_gray(gold), win=7)
            diff_mask = np.max(np.abs(mac - gold), axis=2) > 12.0
            changed_ratio = float(np.mean(diff_mask))
            info["golden_compare"] = {
                "ssim": round(g_ssim, 5),
                "changed_pixel_ratio": round(changed_ratio, 5),
            }
            if g_ssim < policy["golden_ssim_threshold"] or changed_ratio > policy["golden_max_changed_pixel_ratio"]:
                info["issues"].append(
                    f"Golden regression: ssim={g_ssim:.4f} (min {policy['golden_ssim_threshold']}), "
                    f"changed={changed_ratio:.3%} (max {policy['golden_max_changed_pixel_ratio']:.2%})"
                )

    if info["issues"]:
        info["status"] = "failed"
    elif info["warnings"]:
        info["status"] = "warn"
    return info


def stage_visual(
    out: Path,
    suite: dict,
    *,
    reuse_existing: bool,
    native_window: bool,
    update_golden: bool,
) -> dict:
    policy = suite["policy"]
    core_scenes = [
        s for s in suite["core_scenes"]
        if native_window or not s.get("requires_native_window", False)
    ]
    skipped_native_only = [
        s["id"] for s in suite["core_scenes"]
        if not native_window and s.get("requires_native_window", False)
    ]
    themes = suite["skin_sweep_themes"]
    live_checks = {}

    if not reuse_existing:
        online, rinfo = runner_status(out)
        if not online:
            return {
                "status": "runner_offline",
                "message": "Desktop LaunchAgent runner is not active. Install once with:\n"
                           "  bash scripts/ui-verify/install-launchagent.sh",
            }
        # 1. Capture ALL core scenes in ONE capture.py invocation (avoids re-archiving prior PNGs
        #    and reuses a single headless Chrome process for all prototype references).
        all_ids = [s["id"] for s in core_scenes]
        print(f"[visual] capturing {len(all_ids)} core scenes in one batch (native_window={native_window})...", flush=True)
        core_res = submit_runner_job(
            out,
            f"core-suite-{int(time.time())}",
            {
                "mode": "scenes",
                "ids": all_ids,
                "include_prototype": True,
                "native_window": native_window,
            },
            timeout=900,
        )
        print(f"[visual] core-suite finished: exit_code={core_res.get('exit_code')}, {core_res.get('duration_seconds')}s", flush=True)

        # 2. Run fast single-process 6-skin sweep + live C-D-139 verification AFTER core scenes
        #    so its PNGs sit cleanly alongside the core suite without being archived.
        print("[visual] submitting single-process 6-skin sweep + live C-D-139 check...", flush=True)
        sweep_res = submit_runner_job(
            out,
            f"skin-sweep-{int(time.time())}",
            {
                "mode": "skin-sweep",
                "themes": themes,
                "include_prototype": True,
                "native_window": native_window,
                "live_cd139": True,
            },
            timeout=180,
        )
        print(f"[visual] skin-sweep finished: exit_code={sweep_res.get('exit_code')}, {sweep_res.get('duration_seconds')}s", flush=True)

    # Read skin-sweep.json if available
    sweep_json = out / "skin-sweep.json"
    sweep_data = load_json(sweep_json) if sweep_json.is_file() else {}
    live_checks = sweep_data.get("live_checks", {})

    golden_dir = out / "golden"
    entries = []
    failed_count = warn_count = passed_count = 0

    # Evaluate 32 core scenes
    for item in core_scenes:
        sid = item["id"]
        mac_p = out / "macos" / f"{sid}.png"
        proto_p = out / "proto" / f"{sid}.png"
        gold_p = golden_dir / f"{sid}.png"
        analysis = analyze_image_pair(
            mac_p, proto_p, gold_p if gold_p.is_file() else None, policy,
            proto_waived=item.get("proto_waived"),
            backdrop_diff_expected=bool(item.get("backdrop_diff_expected", False)),
        )
        if analysis["status"] == "failed":
            failed_count += 1
        elif analysis["status"] == "warn":
            warn_count += 1
        else:
            passed_count += 1
        entries.append({
            "id": sid,
            "group": item["group"],
            "title": item["title"],
            "covers": item.get("covers", []),
            "mac_rel": f"macos/{sid}.png" if mac_p.is_file() else None,
            "proto_rel": f"proto/{sid}.png" if proto_p.is_file() else None,
            **analysis,
        })

    # Evaluate 6 skin sweep scenes (verify actual rendered canvas pixel color directly)
    expected_theme_bg = {
        "harbor-light": "#eff4f5",
        "nordic-mist": "#f3f6fa",
        "warm-sand": "#f3ede4",
        "midnight-slate": "#131a2b",
        "graphite-pro": "#17191e",
        "forest-night": "#111d18",
    }
    for theme in themes:
        sid = f"skin-{theme}"
        mac_p = out / "macos" / f"{sid}.png"
        proto_p = out / "proto" / f"{sid}.png"
        gold_p = golden_dir / f"{sid}.png"
        analysis = analyze_image_pair(
            mac_p, proto_p, gold_p if gold_p.is_file() else None, policy,
        )
        if mac_p.is_file() and theme in expected_theme_bg:
            with Image.open(mac_p) as img:
                r, g, b = img.convert("RGB").getpixel((1350, 860))
            actual_hex = f"#{r:02x}{g:02x}{b:02x}"
            exp_hex = expected_theme_bg[theme]
            er, eg, eb = int(exp_hex[1:3], 16), int(exp_hex[3:5], 16), int(exp_hex[5:7], 16)
            analysis["canvas_pixel"] = {"actual": actual_hex, "expected": exp_hex}
            if max(abs(r - er), abs(g - eg), abs(b - eb)) > 2:
                analysis["issues"].append(f"Rendered canvas background {actual_hex} != expected {exp_hex}")
                analysis["status"] = "failed"
        if analysis["status"] == "failed":
            failed_count += 1
        elif analysis["status"] == "warn":
            warn_count += 1
        else:
            passed_count += 1
        entries.append({
            "id": sid,
            "group": "skin-sweep",
            "title": f"皮肤正交抽样: {theme}",
            "covers": ["A-TOKEN"],
            "mac_rel": f"macos/{sid}.png" if mac_p.is_file() else None,
            "proto_rel": f"proto/{sid}.png" if proto_p.is_file() else None,
            **analysis,
        })

    # Check live C-D-139 check
    live_ok = True
    if live_checks:
        for cid, lres in live_checks.items():
            if lres.get("status") != "passed":
                live_ok = False

    # Optionally update Golden baseline when all captures are valid
    golden_updated = 0
    if update_golden and failed_count == 0:
        golden_dir.mkdir(parents=True, exist_ok=True)
        for e in entries:
            if e["mac_rel"]:
                src = out / e["mac_rel"]
                shutil.copyfile(src, golden_dir / f"{e['id']}.png")
                golden_updated += 1

    return {
        "status": "passed" if (failed_count == 0 and live_ok) else "failed",
        "total_scenes": len(entries),
        "skipped_native_only": skipped_native_only,
        "passed": passed_count,
        "warn": warn_count,
        "failed": failed_count,
        "golden_enabled": golden_dir.is_dir() and any(golden_dir.glob("*.png")),
        "golden_updated": golden_updated,
        "live_checks": live_checks,
        "scenes": entries,
    }


def render_html_report(report: dict, out: Path) -> Path:
    visual = report["stages"].get("visual", {})
    scenes = visual.get("scenes", [])
    waivers = report.get("waivers", {})

    cards_html = []
    for s in scenes:
        st = s["status"]
        badge_cls = {"passed": "ok", "warn": "warn", "failed": "fail"}.get(st, "warn")
        meta = []
        if "size" in s:
            meta.append(f"{s['size'][0]}×{s['size'][1]}")
        pc = s.get("proto_compare") or {}
        if "coarse_ssim" in pc:
            meta.append(f"proto-SSIM={pc['coarse_ssim']}")
            meta.append(f"canvasΔ={pc['canvas_rgb_delta']}")
        elif "waived" in pc:
            meta.append(f"proto waived ({pc['waived']})")
        gc = s.get("golden_compare") or {}
        if "ssim" in gc:
            meta.append(f"golden-SSIM={gc['ssim']}")
            meta.append(f"diff={gc['changed_pixel_ratio']:.2%}")
        notes = "".join(f"<div class='issue'>FAIL: {html.escape(x)}</div>" for x in s.get("issues", []))
        notes += "".join(f"<div class='warn-note'>WARN: {html.escape(x)}</div>" for x in s.get("warnings", []))
        proto_img = (
            f"<img loading='lazy' src='{html.escape(s['proto_rel'])}' alt='proto'>"
            if s.get("proto_rel")
            else "<div class='missing'>No prototype PNG</div>"
        )
        mac_img = (
            f"<img loading='lazy' src='{html.escape(s['mac_rel'])}' alt='macos'>"
            if s.get("mac_rel")
            else "<div class='missing'>No macOS PNG</div>"
        )
        cards_html.append(f"""
        <section class="card" data-status="{st}" data-group="{html.escape(s['group'])}">
          <div class="card-head">
            <div><span class="badge {badge_cls}">{st.upper()}</span> <b>{html.escape(s['id'])}</b> — {html.escape(s['title'])}</div>
            <div class="meta">{html.escape(' · '.join(meta))}</div>
          </div>
          {notes}
          <div class="pair">
            <figure><figcaption>Prototype (c6ddf1a)</figcaption>{proto_img}</figure>
            <figure><figcaption>macOS Harbor.app</figcaption>{mac_img}</figure>
          </div>
        </section>""")

    stage_rows = []
    for k, v in report["stages"].items():
        st = v.get("status", "unknown")
        stage_rows.append(f"<tr><td>{html.escape(k)}</td><td class='{st}'>{html.escape(st.upper())}</td><td>{html.escape(str(v.get('duration_seconds', '-')))}s</td></tr>")

    doc = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>Harbor macOS Automated UI Verification</title>
<style>
body{{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#11161d;color:#e5edf5;margin:0;padding:24px}}
h1{{margin:0 0 8px;font-size:20px}} .sub{{color:#8da0b5;font-size:13px;margin-bottom:20px}}
table{{border-collapse:collapse;margin-bottom:20px;font-size:13px}} td,th{{border:1px solid #263242;padding:6px 12px;text-align:left}}
.passed,.ok{{color:#34d399;font-weight:600}} .warn{{color:#fbbf24;font-weight:600}} .failed,.fail{{color:#f87171;font-weight:600}}
.filters{{display:flex;gap:8px;margin:16px 0}} .filters button{{background:#1d2633;color:#e5edf5;border:1px solid #304055;padding:6px 12px;border-radius:6px;cursor:pointer}}
.card{{background:#171e27;border:1px solid #263242;border-radius:10px;padding:14px;margin-bottom:16px}}
.card-head{{display:flex;justify-content:space-between;align-items:center;gap:12px;margin-bottom:10px;font-size:14px}}
.meta{{color:#93a6bc;font-size:12px;font-family:ui-monospace,monospace}}
.badge{{display:inline-block;padding:2px 7px;border-radius:4px;font-size:11px;margin-right:6px}}
.badge.ok{{background:rgba(52,211,153,.15)}} .badge.warn{{background:rgba(251,191,36,.15)}} .badge.fail{{background:rgba(248,113,113,.15)}}
.issue{{color:#fca5a5;font-size:12px;margin-bottom:6px}} .warn-note{{color:#fde68a;font-size:12px;margin-bottom:6px}}
.pair{{display:grid;grid-template-columns:1fr 1fr;gap:12px}} figure{{margin:0}} figcaption{{font-size:12px;color:#8da0b5;margin-bottom:4px}}
img{{width:100%;border-radius:6px;border:1px solid #2b384a;display:block}}
.missing{{padding:40px;text-align:center;color:#6c7d92;border:1px dashed #334358;border-radius:6px}}
</style></head><body>
<h1>Harbor macOS Automated UI Verification — <span class="{report['overall']}">{report['overall'].upper()}</span></h1>
<div class="sub">Generated {html.escape(report['generated_at'])} · Commit {html.escape(report['git_revision'])} · Waived P2 clusters: {len(waivers.get('waived_open_items', []))}</div>
<table><tr><th>Stage</th><th>Status</th><th>Duration</th></tr>{''.join(stage_rows)}</table>
<div class="filters">
  <button onclick="flt('all')">All ({len(scenes)})</button>
  <button onclick="flt('failed')">Failed ({visual.get('failed', 0)})</button>
  <button onclick="flt('warn')">Warn ({visual.get('warn', 0)})</button>
  <button onclick="flt('passed')">Passed ({visual.get('passed', 0)})</button>
</div>
{''.join(cards_html)}
<script>
function flt(s){{document.querySelectorAll('.card').forEach(c=>{{c.style.display=(s==='all'||c.dataset.status===s)?'':'none'}})}}
</script></body></html>"""
    html_path = out / "report.html"
    html_path.write_text(doc, encoding="utf-8")
    return html_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / ".shots/ui-verify")
    parser.add_argument("--build-dir", type=Path, default=ROOT / ".cache/be49-ui-fixes")
    parser.add_argument("--core-build", type=Path, default=ROOT / ".cache/ui-audit-core-tests")
    parser.add_argument("--skip-capture", action="store_true", help="Run headless gates only (tokens + i18n + core + swift)")
    parser.add_argument("--reuse-existing", action="store_true", help="Analyze existing PNGs in --out without recapturing")
    parser.add_argument("--skip-tests", action="store_true", help="Skip Core and Swift test stages (visual + tokens only)")
    parser.add_argument("--all-swift", action="store_true", help="Run all non-controller HarborAppTests instead of focused suite")
    parser.add_argument("--native-window", action="store_true", help="Use WindowServer screencapture (requires Screen Recording TCC permission; default uses sRGB snapshot-ui)")
    parser.add_argument("--update-golden", action="store_true", help="Lock verified macOS PNGs as golden regression baseline")
    args = parser.parse_args()

    out = args.out.expanduser().resolve()
    out.mkdir(parents=True, exist_ok=True)
    suite = load_json(HERE / "suite.json")
    waivers = load_json(HERE / "waivers.json")
    rev = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, text=True).strip()

    report: dict = {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "git_revision": rev,
        "suite": suite["name"],
        "waivers": waivers,
        "stages": {},
    }

    # Stage 1: CSS vs Swift Design Token Parity
    print("=== Stage 1/4: CSS-vs-Swift Design Token Parity ===", flush=True)
    t_res = stage_tokens()
    report["stages"]["tokens"] = t_res
    print(f"  tokens: {t_res['status'].upper()} ({t_res['app_tokens_checked']} app + {t_res['term_tokens_checked']} term tokens, {t_res['error_count']} errors)", flush=True)

    # Stage 2: i18n & C Core Tests
    if not args.skip_tests:
        print("=== Stage 2/4: i18n & Core C Tests ===", flush=True)
        i_res = stage_i18n()
        report["stages"]["i18n"] = i_res
        print(f"  i18n: {i_res['status'].upper()} ({i_res['duration_seconds']}s)", flush=True)

        c_res = stage_core_tests(args.core_build.resolve())
        report["stages"]["core_tests"] = c_res
        print(f"  core_tests: {c_res['status'].upper()} ({c_res.get('selected', 0)} suites)", flush=True)

        # Stage 3: Swift Unit & AppKit UI Tests
        print("=== Stage 3/4: Swift Unit & AppKit UI Tests ===", flush=True)
        s_res = stage_swift_tests(args.build_dir.resolve(), suite, all_app_tests=args.all_swift)
        report["stages"]["swift_tests"] = s_res
        for name, tres in s_res.get("targets", {}).items():
            print(f"  {name}: {tres['status'].upper()} (executed={tres['executed']}, skipped={tres['skipped']}, failed={tres['failed']}, {tres['duration_seconds']}s)", flush=True)

    # Stage 4: Visual Capture & Automated Diff
    if not args.skip_capture:
        print("=== Stage 4/4: Visual Capture & Automated Diff ===", flush=True)
        v_res = stage_visual(
            out, suite,
            reuse_existing=args.reuse_existing,
            native_window=args.native_window,
            update_golden=args.update_golden,
        )
        report["stages"]["visual"] = v_res
        if v_res["status"] == "runner_offline":
            print(f"  visual: RUNNER_OFFLINE\n{v_res['message']}", flush=True)
        else:
            print(
                f"  visual: {v_res['status'].upper()} "
                f"(passed={v_res['passed']}, warn={v_res['warn']}, failed={v_res['failed']}, "
                f"live_checks={ {k: v.get('status') for k, v in v_res.get('live_checks', {}).items()} })",
                flush=True,
            )

    statuses = [v.get("status") for v in report["stages"].values()]
    if "failed" in statuses:
        report["overall"] = "failed"
        rc = 1
    elif "runner_offline" in statuses:
        report["overall"] = "runner_offline"
        rc = 2
    else:
        report["overall"] = "passed"
        rc = 0

    (out / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    html_path = render_html_report(report, out)
    print(f"\n=== OVERALL: {report['overall'].upper()} ===", flush=True)
    print(f"  report.json: {out / 'report.json'}", flush=True)
    print(f"  report.html: {html_path}", flush=True)
    sys.exit(rc)


if __name__ == "__main__":
    main()
