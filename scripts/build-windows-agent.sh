#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tools=$(bash "$root/scripts/bootstrap-windows-agent.sh")
out="$root/.cache/windows-agent"
mkdir -p "$out"
"$tools/bin/x86_64-w64-mingw32-clang++" -std=c++20 -O2 -Wall -Wextra -static \
    -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNOMINMAX \
    "$root/windows/agent/probe/main.cpp" -o "$out/HarborProbe.exe" \
    -ld3d11 -ldxgi -lmfplat -lmfuuid -lruntimeobject -lwtsapi32 -luser32 -ladvapi32 -lole32 -lwinmm
shasum -a 256 "$out/HarborProbe.exe"
