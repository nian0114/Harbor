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
clang++ -std=c++20 -Wall -Wextra -Werror "$root/windows/agent/tests/window_identity.cpp" -o "$stage/identity"
"$stage/identity"
clang++ -std=c++20 -Wall -Wextra -Werror "$root/windows/agent/tests/session_policy.cpp" -o "$stage/session-policy"
"$stage/session-policy"
if command -v glslangValidator >/dev/null; then
    "$stage/identity" --shader | glslangValidator --stdin -D -V -S vert -e vertex -o "$stage/hdr-vertex.spv"
    "$stage/identity" --shader | glslangValidator --stdin -D -V -S frag -e pixel -o "$stage/hdr-pixel.spv"
fi
clang++ -std=c++20 -Wall -Wextra -Werror -I"$root/core/include" -I"$root/core/src" \
    "$root/windows/agent/tests/pairing.cpp" -o "$stage/pairing"
"$stage/pairing"
clang++ -std=c++20 -Wall -Wextra -Werror "$root/windows/agent/tests/hav2.cpp" -o "$stage/hav2"
"$stage/hav2"
clang++ -std=c++20 -Wall -Wextra -Werror "$root/windows/agent/probe/tests/cadence.cpp" -o "$stage/cadence"
"$stage/cadence"
clang++ -std=c++20 -Wall -Wextra -Werror "$root/windows/agent/probe/tests/gpu_usage.cpp" -o "$stage/gpu-usage"
"$stage/gpu-usage"
resource HarborAgent "$stage/agent.o"
ssl="$out/openssl-win-3.5.9"
quic="$out/quic-windows-1.26.0"
if [[ ! -f "$ssl/.complete" || ! -f "$quic/lib/libngtcp2_crypto_ossl.a" ]]; then
    bash "$root/scripts/build-agent-quic.sh"
fi
"$tools/bin/x86_64-w64-mingw32-clang++" -std=c++20 -O2 -Wall -Wextra -static \
    -municode -mwindows "$stage/agent.o" "-DHB_VERSION=\"$version\"" \
    -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNOMINMAX \
    -DNGTCP2_STATICLIB -I"$quic/include" -I"$root/core/include" -I"$ssl/include" \
    "$root/windows/agent/app/main.cpp" -o "$stage/HarborAgent.exe" \
    "$quic/lib/libngtcp2_crypto_ossl.a" "$quic/lib/libngtcp2.a" \
    "$ssl/lib/libssl.a" "$ssl/lib/libcrypto.a" -lws2_32 -lcrypt32 -lbcrypt -ladvapi32 \
    -ld3d11 -ldxgi -lmfplat -lmfuuid -lruntimeobject -lwtsapi32 -luser32 -ldwmapi -lgdi32 -lole32
resource HarborProbe "$stage/version.o"
"$tools/bin/x86_64-w64-mingw32-clang++" -std=c++20 -O2 -Wall -Wextra -static \
    "-DHB_VERSION=\"$version\"" "$stage/version.o" \
    -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNOMINMAX \
    "$root/windows/agent/probe/main.cpp" -o "$stage/HarborProbe.exe" \
    -ld3d11 -ldxgi -lmfplat -lmfuuid -lruntimeobject -lwtsapi32 -luser32 -lgdi32 -ladvapi32 -lole32 -lwinmm -lpdh
mkdir "$stage/helper"
cp "$root/windows/helper/"*.go "$root/windows/helper/go.mod" "$root/windows/helper/go.sum" "$stage/helper/"
resource HarborHelper "$stage/helper/version_windows_amd64.syso"
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go -C "$stage/helper" build -trimpath \
    -ldflags "-X main.version=$version" -o "$stage/HarborHelper.exe" .
for name in HarborAgent HarborProbe HarborHelper; do
    mv "$stage/$name.exe" "$out/$name.exe"
done
cd "$out"
shasum -a 256 HarborAgent.exe HarborProbe.exe HarborHelper.exe > SHA256SUMS
shasum -a 256 -c SHA256SUMS
