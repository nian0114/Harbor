#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tools=$(bash "$root/scripts/bootstrap-windows-agent.sh")
out="$root/.cache/windows-agent"
mkdir -p "$out"
version=$(sed -n "s/^    version: '\\([0-9.]*\\)',/\\1/p" "$root/meson.build")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
stage=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -r "$stage"' EXIT
resource() {
    "$tools/bin/x86_64-w64-mingw32-windres" -O coff \
        "-DHB_FILE_VERSION=${version//./,},0" "-DHB_VERSION=$version" "-DHB_PRODUCT=$1" \
        "$root/windows/version.rc" -o "$2"
}
resource HarborProbe "$stage/version.o"
"$tools/bin/x86_64-w64-mingw32-clang++" -std=c++20 -O2 -Wall -Wextra -static \
    "-DHB_VERSION=\"$version\"" "$stage/version.o" \
    -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNOMINMAX \
    "$root/windows/agent/probe/main.cpp" -o "$stage/HarborProbe.exe" \
    -ld3d11 -ldxgi -lmfplat -lmfuuid -lruntimeobject -lwtsapi32 -luser32 -ladvapi32 -lole32 -lwinmm
mkdir "$stage/helper"
cp "$root/windows/helper/"*.go "$root/windows/helper/go.mod" "$root/windows/helper/go.sum" "$stage/helper/"
resource HarborHelper "$stage/helper/version_windows_amd64.syso"
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go -C "$stage/helper" build -trimpath \
    -ldflags "-X main.version=$version" -o "$stage/HarborHelper.exe" .
for name in HarborProbe HarborHelper; do
    mv "$stage/$name.exe" "$out/$name.exe"
done
cd "$out"
shasum -a 256 HarborProbe.exe HarborHelper.exe > SHA256SUMS
shasum -a 256 -c SHA256SUMS
