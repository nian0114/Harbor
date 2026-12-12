#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
version=20261202
name="llvm-mingw-${version}-ucrt-macos-universal"
sha=cbf33e0d169989c45f250c01e22f6db85471def1c53474a9b408419de2f2e4fa
cache="$root/.cache/windows-tools"
dest="$cache/$name"
mkdir -p "$cache"
if [[ ! -x "$dest/bin/x86_64-w64-mingw32-clang++" ]]; then
    tmp=$(mktemp -d "$cache/bootstrap.XXXXXX")
    trap 'rm -r "$tmp"' EXIT
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 300 \
        "https://github.com/mstorsjo/llvm-mingw/releases/download/$version/$name.tar.xz" \
        -o "$tmp/toolchain.tar.xz"
    (cd "$tmp" && printf '%s  toolchain.tar.xz\n' "$sha" | shasum -a 256 -c - >&2)
    tar -xf "$tmp/toolchain.tar.xz" -C "$tmp"
    test -x "$tmp/$name/bin/x86_64-w64-mingw32-clang++"
    mv "$tmp/$name" "$dest"
fi
printf '%s\n' "$dest"
