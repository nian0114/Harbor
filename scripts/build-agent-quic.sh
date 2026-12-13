#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
sdk="$root/.cache/macos-sysroot"
tools=$(bash "$root/scripts/bootstrap-windows-agent.sh")
export PATH="$tools/bin:$sdk/tools/bin:$PATH"
cmake="$sdk/tools/CMake.app/Contents/bin/cmake"
out="$root/.cache/windows-agent"
mkdir -p "$out"
cd "$out"
version=1.26.0
archive="ngtcp2-$version.tar.bz2"
if [[ ! -f "$archive" ]]; then
    curl -fLSs --retry 2 "https://github.com/ngtcp2/ngtcp2/releases/download/v$version/$archive" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
shasum -a 256 -c <<SUMS
f7dd409e2cd0f1af4bc790be5e37f606c0e86b5f69929d12e215220ae14f20d9  $archive
603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a  $sdk/work/openssl-3.5.9.tar.gz
SUMS
tar -xjf "$archive"
win="$out/openssl-win-3.5.9"
cross=x86_64-w64-mingw32-
if [[ ! -f "$win/.complete" ]]; then
    (
        tar -xzf "$sdk/work/openssl-3.5.9.tar.gz"
        cd openssl-3.5.9
        perl Configure mingw64 no-shared no-tests no-asm no-module no-apps \
            --cross-compile-prefix="$cross" --prefix=C:/harbor --libdir=lib
        make -j6 build_libs
        mkdir -p "$win/lib"
        cp libcrypto.a libssl.a "$win/lib/"
        cp -R include "$win/"
        touch "$win/.complete"
    )
fi
for platform in mac windows; do
    flags=()
    if [[ $platform == mac ]]; then
        ssl="$sdk/$(uname -m)"
        flags+=(-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0)
    else
        ssl="$win"
        flags+=(-DLIB_EAY="$ssl/lib/libcrypto.a" -DSSL_EAY="$ssl/lib/libssl.a")
        flags+=(-DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER="${cross}clang"
                -DCMAKE_CXX_COMPILER="${cross}clang++" -DCMAKE_RC_COMPILER="${cross}windres")
    fi
    dest="$out/quic-$platform-$version"
    "$cmake" -S "ngtcp2-$version" -B "$dest/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$dest" \
        -DENABLE_LIB_ONLY=ON -DBUILD_TESTING=OFF -DENABLE_SHARED_LIB=OFF \
        -DOPENSSL_USE_STATIC_LIBS=TRUE -DOPENSSL_INCLUDE_DIR="$ssl/include" \
        -DOPENSSL_SSL_LIBRARY="$ssl/lib/libssl.a" -DOPENSSL_CRYPTO_LIBRARY="$ssl/lib/libcrypto.a" \
        "${flags[@]}"
    "$cmake" --build "$dest/build" --target install
    link=(-DNGTCP2_STATICLIB -I"$dest/include" -I"$ssl/include"
          "$dest/lib/libngtcp2_crypto_ossl.a" "$dest/lib/libngtcp2.a" "$ssl/lib/libssl.a" "$ssl/lib/libcrypto.a")
    check="$root/windows/agent/tests/quic_tls.c"
    client="$root/windows/agent/tests/quic_loopback.cpp"
    picture="$root/windows/agent/tests/picture.cpp"
    if [[ $platform == mac ]]; then
        /usr/bin/clang++ -std=c++20 -Wall -Wextra -Werror "$picture" -o "$dest/picture"
        "$dest/picture"
        /usr/bin/clang -mmacosx-version-min=13.0 "$check" "${link[@]}" -framework Security -framework CoreFoundation -o "$dest/check"
        "$dest/check"
        /usr/bin/clang++ -std=c++20 -mmacosx-version-min=13.0 "$client" "${link[@]}" -o "$dest/client"
        /usr/bin/clang++ -std=c++20 -mmacosx-version-min=13.0 -I"$root/core/include" \
            "$root/windows/agent/tests/agent_link.cpp" "${link[@]}" -o "$dest/agent-link"
    else
        link+=(-lws2_32 -lcrypt32 -lbcrypt -ladvapi32)
        "${cross}clang++" -std=c++20 -static "$picture" -o "$dest/picture.exe"
        "${cross}clang" -static "$check" "${link[@]}" -o "$dest/check.exe"
        "${cross}clang++" -std=c++20 -static "$client" "${link[@]}" -o "$dest/client.exe"
    fi
done
