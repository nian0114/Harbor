#!/usr/bin/env python3
"""Reject macOS packages linked against a stale FreeRDP without VideoToolbox."""

import argparse
from pathlib import Path
import subprocess
import sys


def check(binary: Path) -> list[str]:
    architectures = subprocess.check_output(["lipo", "-archs", str(binary)], text=True).split()
    errors = []
    for arch in architectures:
        libraries = subprocess.check_output(["otool", "-arch", arch, "-L", str(binary)], text=True)
        symbols = subprocess.check_output(["nm", "-arch", arch, "-U", str(binary)], text=True)
        names = {line.split()[-1] for line in symbols.splitlines() if line.split()}
        for framework in ("VideoToolbox", "CoreMedia", "CoreVideo"):
            if f"/{framework}.framework/" not in libraries:
                errors.append(f"{arch}: missing {framework} framework")
        for symbol in ("_g_Subsystem_VideoToolbox", "_freerdp_videotoolbox_available", "_freerdp_videotoolbox_frames"):
            if symbol not in names:
                errors.append(f"{arch}: missing decoder symbol {symbol}")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    errors = check(args.binary)
    if errors:
        print("VideoToolbox package guard failed:\n" + "\n".join(errors), file=sys.stderr)
        print("Rebuild the macOS sysroot, refresh Meson dependency caches, and relink the app.", file=sys.stderr)
        return 1
    print("VideoToolbox package guard passed for every architecture (linkage only; runtime decoding is tested separately).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
