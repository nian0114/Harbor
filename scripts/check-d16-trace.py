#!/usr/bin/env python3
"""Check macOS requirements against the inclusive prototype revision range."""
import argparse
from collections import Counter
import os
from pathlib import Path
import re
import subprocess

FIRST = "ab87a43c264deda88e6c633c4379aaf507a11c52"
LAST = "d16a114b48748339dafc88415e3a7b28bdc4d6bf"
RECORD = Path(__file__).resolve().parents[1] / "docs/dev/macos-d16-implementation.md"
STATES = ("待实现", "实现中", "已实现待验证", "验证通过", "外部条件阻塞")


def audit(document, revisions):
    start, end = "<!-- d16-trace -->", "<!-- /d16-trace -->"
    if document.count(start) != 1 or document.count(end) != 1:
        raise ValueError("expected exactly one d16 trace table")
    lines = document.split(start)[1].split(end)[0].strip().splitlines()
    rows = {}
    for line in lines[2:]:
        fields = [s.strip() for s in line.strip("|").split("|")]
        if len(fields) != 8 or not all(fields):
            raise ValueError(f"incomplete row: {line}")
        rev, item, fr, implementation, prototype, tests, devices, state = fields
        if rev not in revisions:
            raise ValueError(f"unknown revision: {rev}")
        if not re.fullmatch(r"FR-[0-9]{2}", fr) or state not in STATES:
            raise ValueError(f"invalid FR or status: {line}")
        if item in rows:
            raise ValueError(f"duplicate item: {item}")
        rows[item] = (rev, state)
    missing = set(revisions) - {rev for rev, _ in rows.values()}
    if missing or not rows:
        raise ValueError("missing revisions: " + ", ".join(sorted(missing)))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=os.environ.get(
        "HARBOR_PROTOTYPE_REPO", Path.home() / "Documents/Qoder/2026-11-17/adf6368b"))
    parser.add_argument("--record", type=Path, default=RECORD)
    args = parser.parse_args()
    try:
        refs = subprocess.check_output(["git", "-C", str(args.source), "rev-list",
                                        "--reverse", f"{FIRST}^..{LAST}"], text=True).splitlines()
        revisions = [ref[:7] for ref in refs]
        if len(set(revisions)) != len(refs):
            raise ValueError("ambiguous short hash")
        rows = audit(args.record.read_text(encoding="utf-8"), revisions)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    for ref in revisions:
        counts = Counter(state for rev, state in rows.values() if rev == ref)
        print(ref, " ".join(f"{s}={counts[s]}" for s in STATES if counts[s]))
    counts = Counter(state for _, state in rows.values())
    total = len(rows)
    done = counts["验证通过"]
    implemented = done + counts["已实现待验证"]
    print(f"{len(refs)} commits, {total} items, implemented {implemented}/{total} "
          f"({implemented/total:.1%}), verified {done}/{total} ({done/total:.1%})")


if __name__ == "__main__":
    main()
