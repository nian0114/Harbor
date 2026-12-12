#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1/Contents/Helpers"
xcrun clang -Os -fobjc-arc -framework AppKit -arch arm64 -arch x86_64 \
    -mmacosx-version-min=12.0 "$root/macos/RemoteAppProxy/main.m" \
    -o "$1/Contents/Helpers/RemoteAppProxy"
/usr/bin/codesign --force --sign - "$1/Contents/Helpers/RemoteAppProxy"
