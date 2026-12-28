#!/usr/bin/env python3
"""Check Linux CSS declares all required app/terminal theme token blocks."""
from __future__ import annotations

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
STYLE = ROOT / "linux/data/style.css"
sys.path.insert(0, str(ROOT / "scripts/ui-verify"))
import check_tokens as prototype_tokens
APP_IDS = ("harbor-light", "nordic-mist", "warm-sand", "midnight-slate",
           "graphite-pro", "forest-night")
TERM_IDS = ("harbor", "nord", "catppuccin", "gruvbox", "everforest",
            "solarized", "paper-warm", "light")
REQUIRED_APP = ("bg", "surface", "surface-2", "text", "text-2", "text-3",
                "line", "blue", "green", "red", "accent-hover")


def main() -> int:
    text = STYLE.read_text(encoding="utf-8")
    app: dict[str, set[str]] = {}
    errors: list[str] = []
    prototype_css = (ROOT / "prototype/styles.css").read_text(encoding="utf-8")
    for tid in APP_IDS:
        path = ROOT / f"linux/data/theme-{tid}.css"
        if path.exists():
            theme_text = path.read_text(encoding="utf-8")
            app[tid] = set(re.findall(r"@define-color\s+hb_sem_([a-z0-9_]+)\s+", theme_text))
            app[tid] = {name.replace("_", "-") for name in app[tid]}
            linux_colors = {}
            for name, raw in re.findall(r"@define-color\s+hb_token_([a-z0-9_]+)\s+([^;]+);", theme_text):
                value = prototype_tokens.parse_css_color(raw.strip())
                if value is not None:
                    linux_colors[name.replace("_", "-")] = value
            selector = next(pattern for name, pattern in prototype_tokens.APP_THEME_SELECTORS
                            if name == tid)
            proto_match = re.search(selector, prototype_css, re.S)
            if not proto_match:
                errors.append(f"app theme {tid}: missing prototype selector")
            else:
                proto_colors = prototype_tokens.parse_css_vars(proto_match.group(1))
                if not proto_colors:
                    errors.append(f"app theme {tid}: empty prototype colors")
                for key, expected in proto_colors.items():
                    actual = linux_colors.get(key)
                    if actual is None:
                        errors.append(f"app theme {tid}: prototype token {key} is missing")
                    elif not prototype_tokens.rgba_equal(expected, actual):
                        errors.append(f"app theme {tid}: token {key} differs from prototype ({actual} != {expected})")
    # Each typed palette must agree with all 14 prototype color variables.
    term_c = (ROOT / "linux/src/hb-term-theme.c").read_text(encoding="utf-8")
    palettes = dict(re.findall(r'\.id\s*=\s*"([\w-]+)"\s*,([^{}]*\.ansi\s*=\s*\{[^}]*\})', term_c))
    selectors = dict(prototype_tokens.TERM_THEME_SELECTORS)
    for tid in TERM_IDS:
        match = re.search(selectors[tid], prototype_css, re.S)
        if not match or tid not in palettes:
            errors.append(f"terminal theme {tid}: missing prototype or Linux palette")
            continue
        expected = prototype_tokens.parse_css_vars(match.group(1))
        body, ansi = palettes[tid].split(".ansi")
        colors = dict(re.findall(r"\.(\w+)\s*=\s*C\(0x([\da-fA-F]{6})\)", body))
        entries = re.findall(r"C\(0x([\da-fA-F]{6})\)", ansi)
        if len(entries) != 16:
            errors.append(f"terminal theme {tid}: expected 16 ANSI entries")
            continue
        checks = [(key, colors.get(key)) for key in
                  ("bg", "bar", "line", "border", "fg", "green", "dim", "muted", "title")]
        checks.append(("green", colors.get("cursor")))
        checks.extend((key, entries[index]) for index, key in
                      [(1, "red"), (2, "green"), (3, "yellow"), (4, "blue"), (6, "cyan"), (15, "bright")])
        for key, value in checks:
            actual = prototype_tokens.parse_css_color("#" + (value or ""))
            target = expected.get("t-" + key)
            if not actual or not target or not prototype_tokens.rgba_equal(actual, target):
                errors.append(f"terminal theme {tid}: t-{key} Linux {actual}, prototype {target}")

    source_text = text + "\n" + "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "linux/data").glob("theme-*.css"))
    forbidden_fonts = re.findall(r"(?i)\b(?:PingFang|Menlo|SF\s+Mono)\b", source_text)
    if forbidden_fonts:
        errors.append("Linux CSS contains macOS-specific font names: " +
                      ", ".join(sorted(set(forbidden_fonts))))
    for tid in APP_IDS:
        missing = set(REQUIRED_APP) - app.get(tid, set())
        if missing:
            errors.append(f"app theme {tid}: missing tokens {', '.join(sorted(missing))}")
    if errors:
        print("Linux CSS token parity: FAIL")
        print("\n".join(f"  - {e}" for e in errors))
        return 1
    print("Linux CSS token parity: PASS (6 app skins, 8 terminal themes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
