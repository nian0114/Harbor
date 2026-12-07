#!/usr/bin/env python3
"""Deterministic CSS-vs-Swift Design Token contract checker.

Parses prototype/styles.css (6 app themes + 9 terminal themes) and verifies
every RGBA color token against macos/Sources/HarborKit/AppTheme.swift and
TermTheme.swift in < 0.1s with zero GUI dependency.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
CSS_PATH = ROOT / "prototype/styles.css"
APP_THEME_PATH = ROOT / "macos/Sources/HarborKit/AppTheme.swift"
TERM_THEME_PATH = ROOT / "macos/Sources/HarborKit/TermTheme.swift"

APP_THEME_SELECTORS = [
    ("harbor-light", r":root\s*\{(.*?)\n\}"),
    ("nordic-mist", r'body\[data-app-theme="nordic-mist"\]\s*\{(.*?)\n\}'),
    ("warm-sand", r'body\[data-app-theme="warm-sand"\]\s*\{(.*?)\n\}'),
    ("midnight-slate", r'body\[data-app-theme="midnight-slate"\]\s*\{(.*?)\n\}'),
    ("graphite-pro", r'body\[data-app-theme="graphite-pro"\]\s*\{(.*?)\n\}'),
    ("forest-night", r'body\[data-app-theme="forest-night"\]\s*\{(.*?)\n\}'),
]

TERM_THEME_SELECTORS = [
    ("harbor", r"(?m)^\.term-view\s*\{(\s*--t-bg:.*?)\n\}"),
    ("nord", r'body\[data-term-theme="nord"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("catppuccin", r'body\[data-term-theme="catppuccin"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("gruvbox", r'body\[data-term-theme="gruvbox"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("everforest", r'body\[data-term-theme="everforest"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("solarized", r'body\[data-term-theme="solarized"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("paper-warm", r'body\[data-term-theme="paper-warm"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("light", r'body\[data-term-theme="light"\]\s+\.term-view\s*\{(.*?)\n\}'),
    ("ubuntu", r'body\[data-term-theme="ubuntu"\]\s+\.term-view\s*\{(.*?)\n\}'),
]


def parse_css_color(raw: str):
    val = raw.strip()
    if val == "transparent":
        return (0, 0, 0, 0.0)
    m = re.fullmatch(r"#([0-9a-fA-F]{6})", val)
    if m:
        hx = int(m.group(1), 16)
        return ((hx >> 16) & 0xFF, (hx >> 8) & 0xFF, hx & 0xFF, 1.0)
    m = re.fullmatch(r"#([0-9a-fA-F]{3})", val)
    if m:
        s = m.group(1)
        return (int(s[0] * 2, 16), int(s[1] * 2, 16), int(s[2] * 2, 16), 1.0)
    m = re.fullmatch(
        r"rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([0-9]*\.?[0-9]+)\s*\)", val
    )
    if m:
        return (int(m.group(1)), int(m.group(2)), int(m.group(3)), float(m.group(4)))
    return None


def parse_css_vars(block: str) -> dict[str, tuple[int, int, int, float]]:
    clean = re.sub(r"/\*.*?\*/", "", block, flags=re.S)
    tokens: dict[str, tuple[int, int, int, float]] = {}
    for m in re.finditer(r"--([a-z0-9-]+)\s*:\s*([^;]+);", clean):
        name, val = m.group(1), m.group(2).strip()
        if name in ("switch-off", "switch-off-hover"):
            colors = re.findall(r"#[0-9a-fA-F]{3,6}|rgba\([^)]+\)", val)
            if len(colors) >= 2:
                c0 = parse_css_color(colors[0])
                c1 = parse_css_color(colors[1])
                if c0 and c1:
                    tokens[f"{name}-top"] = c0
                    tokens[f"{name}-bottom"] = c1
            continue
        if name.startswith("shadow-") or name == "titlebar-tab-shadow":
            m_rgba = re.search(r"rgba\([^)]+\)", val)
            if m_rgba:
                c = parse_css_color(m_rgba.group(0))
                if c:
                    tokens[f"{name}-color"] = c
            continue
        c = parse_css_color(val)
        if c is not None:
            tokens[name] = c
    return tokens


def parse_swift_rgba(expr: str) -> tuple[int, int, int, float] | None:
    s = expr.strip()
    m = re.fullmatch(r"\.init\(\s*(?:0x([0-9a-fA-F]{6})|(\d+))\s*(?:,\s*([0-9]*\.?[0-9]+)\s*)?\)", s)
    if m:
        hx = int(m.group(1), 16) if m.group(1) is not None else int(m.group(2))
        a = float(m.group(3)) if m.group(3) is not None else 1.0
        return ((hx >> 16) & 0xFF, (hx >> 8) & 0xFF, hx & 0xFF, a)
    m = re.fullmatch(
        r"Theme\.RGBA\(\s*(?:0x([0-9a-fA-F]{6})|(\d+))\s*(?:,\s*([0-9]*\.?[0-9]+)\s*)?\)", s
    )
    if m:
        hx = int(m.group(1), 16) if m.group(1) is not None else int(m.group(2))
        a = float(m.group(3)) if m.group(3) is not None else 1.0
        return ((hx >> 16) & 0xFF, (hx >> 8) & 0xFF, hx & 0xFF, a)
    return None


def parse_swift_app_themes(text: str):
    roles: dict[str, str] = {}
    m_roles = re.search(r"public static let roles:\[String:String\]\s*=\s*\[(.*?)\n\s*\]", text, re.S)
    if m_roles:
        for rm in re.finditer(r'"([^"]+)"\s*:\s*"([^"]+)"', m_roles.group(1)):
            roles[rm.group(1)] = rm.group(2)

    themes: dict[str, dict[str, tuple[int, int, int, float]]] = {}
    for tm in re.finditer(r'AppTheme\(id:"([^"]+)"[^[]*colors:\[(.*?)\n\s*\]\)', text, re.S):
        tid, body = tm.group(1), tm.group(2)
        cmap: dict[str, tuple[int, int, int, float]] = {}
        for cm in re.finditer(r'"([^"]+)"\s*:\s*([^,\n]+(?:,\s*[0-9.]+)?)', body):
            # Re-match full .init(...) safely
            pass
        for cm in re.finditer(r'"([^"]+)"\s*:\s*(\.init\([^)]+\)|Theme\.RGBA\([^)]+\))', body):
            rgba = parse_swift_rgba(cm.group(2))
            if rgba is not None:
                cmap[cm.group(1)] = rgba
        themes[tid] = cmap
    return roles, themes


def parse_swift_term_themes(text: str):
    themes: dict[str, dict[str, tuple[int, int, int, float]]] = {}
    for tm in re.finditer(r'TermTheme\(id:"([^"]+)"(.*?ansi:\[[^\]]+\])\s*\)', text, re.S):
        tid, body = tm.group(1), tm.group(2)
        fields: dict[str, tuple[int, int, int, float]] = {}
        for field in ("bg", "fg", "cursor", "dim", "bar", "line", "border", "title", "muted"):
            fm = re.search(rf"\b{field}\s*:\s*(\.init\([^)]+\))", body)
            if fm:
                rgba = parse_swift_rgba(fm.group(1))
                if rgba:
                    fields[field] = rgba
        am = re.search(r"ansi:\[(.*?)\]", body, re.S)
        if am:
            ansi = [parse_swift_rgba(x) for x in re.findall(r"\.init\([^)]+\)", am.group(1))]
            if len(ansi) == 16 and all(ansi):
                fields["ansi_red"] = ansi[1]
                fields["ansi_green"] = ansi[2]
                fields["ansi_yellow"] = ansi[3]
                fields["ansi_blue"] = ansi[4]
                fields["ansi_cyan"] = ansi[6]
                fields["ansi_bright"] = ansi[15]
        themes[tid] = fields
    return themes


def rgba_equal(a: tuple[int, int, int, float], b: tuple[int, int, int, float]) -> bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and math.isclose(a[3], b[3], abs_tol=1e-4)


def run_check() -> dict:
    css = CSS_PATH.read_text(encoding="utf-8")
    app_swift = APP_THEME_PATH.read_text(encoding="utf-8")
    term_swift = TERM_THEME_PATH.read_text(encoding="utf-8")

    # 1. Parse CSS app themes with :root inheritance
    css_app: dict[str, dict[str, tuple[int, int, int, float]]] = {}
    root_vars: dict[str, tuple[int, int, int, float]] = {}
    for tid, pattern in APP_THEME_SELECTORS:
        m = re.search(pattern, css, re.S)
        if not m:
            raise RuntimeError(f"Missing CSS app theme block for {tid}")
        parsed = parse_css_vars(m.group(1))
        if tid == "harbor-light":
            root_vars = dict(parsed)
            css_app[tid] = dict(parsed)
        else:
            merged = dict(root_vars)
            merged.update(parsed)
            css_app[tid] = merged

    roles, swift_app = parse_swift_app_themes(app_swift)
    errors: list[str] = []
    checked_app = 0

    for tid, css_map in css_app.items():
        if tid not in swift_app:
            errors.append(f"AppTheme missing theme '{tid}'")
            continue
        smap = swift_app[tid]
        for key, expected in sorted(css_map.items()):
            checked_app += 1
            if key not in smap:
                errors.append(f"AppTheme[{tid}] missing token '{key}' (CSS={expected})")
                continue
            actual = smap[key]
            if not rgba_equal(expected, actual):
                errors.append(
                    f"AppTheme[{tid}].{key} mismatch: CSS={expected} vs Swift={actual}"
                )
        for role, target in sorted(roles.items()):
            if target not in smap:
                errors.append(f"AppTheme[{tid}] role '{role}' -> missing target '{target}'")

    # 2. Parse CSS terminal themes & compare against TermTheme.swift
    css_term: dict[str, dict[str, tuple[int, int, int, float]]] = {}
    for tid, pattern in TERM_THEME_SELECTORS:
        m = re.search(pattern, css, re.S)
        if not m:
            raise RuntimeError(f"Missing CSS terminal theme block for {tid}")
        css_term[tid] = parse_css_vars(m.group(1))

    swift_term = parse_swift_term_themes(term_swift)
    term_field_map = {
        "t-bg": "bg",
        "t-bar": "bar",
        "t-line": "line",
        "t-border": "border",
        "t-fg": "fg",
        "t-bright": "ansi_bright",
        "t-green": "cursor",
        "t-dim": "dim",
        "t-muted": "muted",
        "t-title": "title",
        "t-cyan": "ansi_cyan",
        "t-yellow": "ansi_yellow",
        "t-red": "ansi_red",
        "t-blue": "ansi_blue",
    }
    checked_term = 0
    for tid, css_map in css_term.items():
        if tid not in swift_term:
            errors.append(f"TermTheme missing theme '{tid}'")
            continue
        smap = swift_term[tid]
        for css_key, swift_key in sorted(term_field_map.items()):
            checked_term += 1
            expected = css_map.get(css_key)
            actual = smap.get(swift_key)
            if expected is None or actual is None:
                errors.append(f"TermTheme[{tid}].{css_key}->{swift_key} missing (CSS={expected}, Swift={actual})")
            elif not rgba_equal(expected, actual):
                errors.append(
                    f"TermTheme[{tid}].{css_key}->{swift_key} mismatch: CSS={expected} vs Swift={actual}"
                )

    return {
        "status": "passed" if not errors else "failed",
        "app_themes": len(css_app),
        "term_themes": len(css_term),
        "app_tokens_checked": checked_app,
        "term_tokens_checked": checked_term,
        "role_mappings_checked": len(roles) * len(css_app),
        "error_count": len(errors),
        "errors": errors,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="Print JSON output")
    args = parser.parse_args()
    result = run_check()
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(
            f"[tokens] {result['status'].upper()}: "
            f"{result['app_themes']} app themes ({result['app_tokens_checked']} tokens, "
            f"{result['role_mappings_checked']} roles), "
            f"{result['term_themes']} term themes ({result['term_tokens_checked']} tokens), "
            f"{result['error_count']} errors"
        )
        for err in result["errors"][:30]:
            print(f"  - {err}")
    sys.exit(0 if result["status"] == "passed" else 1)


if __name__ == "__main__":
    main()
