#!/bin/bash
# 在 Mac 上构建 universal libharbor-core.a（本机架构 native + 另一架构 cross）。
#
#   scripts/build-macos-core.sh [SRC_DIR] [BUILD_DIR]
#
# 默认全部位于仓库内相对路径：SRC_DIR=<repo>，BUILD_DIR=<repo>/.cache/macos-build。
# 产物：$BUILD_DIR/universal/libharbor-core.a + $BUILD_DIR/link-line.txt
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$SCRIPT_ROOT}"
BUILD="${2:-$SCRIPT_ROOT/.cache/macos-build}"
SYSROOT="${HARBOR_MACOS_SYSROOT:-$SCRIPT_ROOT/.cache/macos-sysroot}"
# 第三参 release：release 目录 + -Db_ndebug（产物 NDEBUG，测试钩子
# 与 [sftpdbg] 不进发布二进制）；否则沿用既有 debug 目录。
SUF=""
if [ "${3:-}" = "release" ]; then
    SUF="-rel"
fi

if [ ! -f "$SYSROOT/fido2-1.15.0-cbor-0.11.0.stamp" ]; then
    HARBOR_MACOS_SYSROOT="$SYSROOT" bash "$SRC/scripts/bootstrap-macos-fido2.sh"
fi
source "$SRC/scripts/env-macos.sh"

# rsync 从 Linux 同步来的 mtime 可能比本机时钟快几十秒 → ninja
# clock-skew 报错；仅对源码（不含 .git/.cache/.shots）归一 mtime。
find "$SRC/core" "$SRC/meson.build" "$SRC/meson_options.txt" \
    -type f -exec touch {} + 2>/dev/null || true

UNILIB="$BUILD/universal"
mkdir -p "$UNILIB"

# 本机架构 native 构建，另一架构走 cross file（Intel/Apple Silicon 通用）。
HOST_ARCH=$(uname -m)
for A in x86_64 arm64; do
    D="$BUILD/$A$SUF"
    if [ ! -f "$D/build.ninja" ]; then
        if [ "$A" = "$HOST_ARCH" ]; then
            meson setup "$D" "$SRC" \
                -Dlinux=false -Dserver=false -Dtests=true \
                --pkg-config-path "$SYSROOT/$A/lib/pkgconfig" \
                ${SUF:+-Dbuildtype=release -Db_ndebug=true}
        else
            sed -e "s|@HARBOR_MACOS_SYSROOT@|$SYSROOT|g" \
                "$SRC/macos/meson/darwin-$A.ini.in" > "$BUILD/darwin-$A.ini"
            meson setup "$D" "$SRC" \
                --cross-file "$BUILD/darwin-$A.ini" \
                -Dlinux=false -Dserver=false -Dtests=true \
                ${SUF:+-Dbuildtype=release -Db_ndebug=true}
        fi
    fi
    ninja -C "$D"
done

# -------------------------------------------------------------- universal

lipo -create "$BUILD/x86_64$SUF/core/libharbor-core.a" \
             "$BUILD/arm64$SUF/core/libharbor-core.a" \
     -output "$UNILIB/libharbor-core.a"
lipo -info "$UNILIB/libharbor-core.a"

# Swift app（M1）需要的完整静态链接行：以 universal 前缀的 .pc
# 做 pkgconf --static 闭包解析（含 Requires.private/Libs.private
# 的 -framework/-l 项），免得手工列表漏包。
# pkgconf --libs 逐 token 改写：universal 里存在 .a 的 -lfoo 换成全路径；
# -L 与 -framework/系统 -l 原样保留（bash3.2 兼容：不在 $() 里写注释）。
rewrite_tokens() {
    local tok n
    while read -r tok; do
        case "$tok" in
        -L*)
            printf '%s\n' "$tok" ;;
        -l*)
            n="${tok#-l}"
            if [ -f "$SYSROOT/universal/lib/lib$n.a" ]; then
                printf '%s\n' "$SYSROOT/universal/lib/lib$n.a"
            else
                printf '%s\n' "$tok"
            fi ;;
        *)
            printf '%s\n' "$tok" ;;
        esac
    done
}
DEPLIBS=$(PKG_CONFIG_LIBDIR="$SYSROOT/universal/lib/pkgconfig" \
    "$SYSROOT/tools/bin/pkgconf" --static --libs \
    libsodium vterm libssh2 libcrypto libfido2 libvncclient \
    freerdp-client3 winpr3 2>/dev/null | tr -s ' ' '\n' | \
    rewrite_tokens | paste -sd' ' -)
{
    echo "$UNILIB/libharbor-core.a \\"
    echo "$DEPLIBS -lsqlite3 -framework AudioToolbox"
} > "$BUILD/link-line.txt"
cat "$BUILD/link-line.txt"
