#!/bin/bash
# Reproducible, rootless USB HID / external PCSC reader backend for macOS.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SYSROOT="${HARBOR_MACOS_SYSROOT:-$ROOT/.cache/macos-sysroot}"
WORK="$SYSROOT/work/fido2"
CMAKE="$SYSROOT/tools/CMake.app/Contents/bin/cmake"
if [ ! -x "$CMAKE" ]; then
    printf 'Missing CMake at %s\nRun HARBOR_MACOS_SYSROOT=%q bash %q first.\n' \
        "$CMAKE" "$SYSROOT" "$ROOT/scripts/bootstrap-macos.sh" >&2
    exit 1
fi
mkdir -p "$WORK"
fetch() {
    local name="$1" url="$2" sum="$3"
    if ! [ -f "$WORK/$name" ] || ! echo "$sum  $WORK/$name" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl -fL --retry 3 --connect-timeout 20 "$url" -o "$WORK/$name"
    fi
    echo "$sum  $WORK/$name" | shasum -a 256 -c -
}
fetch libfido2-1.15.0.tar.gz https://developers.yubico.com/libfido2/Releases/libfido2-1.15.0.tar.gz abaab1318d21d262ece416fb8a7132fa9374bda89f6fa52b86a98a2f5712b61e
fetch libcbor-0.11.0.tar.gz https://github.com/PJK/libcbor/archive/refs/tags/v0.11.0.tar.gz 89e0a83d16993ce50651a7501355453f5250e8729dfc8d4a251a78ea23bb26d7
tar -xzf "$WORK/libfido2-1.15.0.tar.gz" -C "$WORK"
tar -xzf "$WORK/libcbor-0.11.0.tar.gz" -C "$WORK"
export PATH="$SYSROOT/tools/bin:$PATH"
for ARCH in arm64 x86_64; do
    PREFIX="$SYSROOT/$ARCH"
    export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
    "$CMAKE" -S "$WORK/libcbor-0.11.0" -B "$WORK/cbor-$ARCH" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
        -DBUILD_SHARED_LIBS=OFF -DWITH_EXAMPLES=OFF -DWITH_TESTS=OFF -DSANITIZE=OFF
    "$CMAKE" --build "$WORK/cbor-$ARCH" --parallel 4
    "$CMAKE" --install "$WORK/cbor-$ARCH"
    "$CMAKE" -S "$WORK/libfido2-1.15.0" -B "$WORK/fido-$ARCH" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
        -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_STATIC_LIBS=ON -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF \
        -DBUILD_TOOLS=OFF -DBUILD_MANPAGES=OFF -DUSE_PCSC=ON
    "$CMAKE" --build "$WORK/fido-$ARCH" --parallel 4
    "$CMAKE" --install "$WORK/fido-$ARCH"
    # Upstream's static pc omits platform libraries and libcbor. Keep the
    # link closure explicit so clean machines can build the app and tests.
    cat > "$PREFIX/lib/pkgconfig/libfido2.pc" <<'PC'
prefix=${pcfiledir}/../..
libdir=${prefix}/lib
includedir=${prefix}/include
Name: libfido2
Description: FIDO2 USB HID and PCSC backend
Version: 1.15.0
Requires.private: libcrypto libcbor zlib
Libs: -L${libdir} -lfido2
Libs.private: -framework IOKit -framework CoreFoundation -framework PCSC
Cflags: -I${includedir}
PC
    python3 - "$PREFIX/lib/pkgconfig/libcbor.pc" <<'PYPC'
import sys
from pathlib import Path
p=Path(sys.argv[1]);p.write_text('\n'.join('prefix=${pcfiledir}/../..' if line.startswith('prefix=') else line for line in p.read_text().splitlines())+'\n')
PYPC
done
mkdir -p "$SYSROOT/universal/lib/pkgconfig" "$SYSROOT/universal/include"
for LIB in fido2 cbor; do
    lipo -create "$SYSROOT/arm64/lib/lib$LIB.a" "$SYSROOT/x86_64/lib/lib$LIB.a" -output "$SYSROOT/universal/lib/lib$LIB.a"
done
cp "$SYSROOT/arm64/lib/pkgconfig/libfido2.pc" "$SYSROOT/arm64/lib/pkgconfig/libcbor.pc" "$SYSROOT/universal/lib/pkgconfig/"
cp "$SYSROOT/arm64/include/cbor.h" "$SYSROOT/universal/include/"
cp -R "$SYSROOT/arm64/include/cbor" "$SYSROOT/universal/include/"
cp "$SYSROOT/arm64/include/fido.h" "$SYSROOT/universal/include/"
cp -R "$SYSROOT/arm64/include/fido" "$SYSROOT/universal/include/"

touch "$SYSROOT/fido2-1.15.0-cbor-0.11.0.stamp"
