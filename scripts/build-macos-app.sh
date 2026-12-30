#!/bin/bash
# Harbor macOS app 构建（在 Mac 上运行）：
#   scripts/build-macos-app.sh            # debug，native arch
#   scripts/build-macos-app.sh --release  # release，universal（arm64+x86_64）
# 产物：<repo>/.cache/macos-build/Harbor.app（ad-hoc 签名）
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${SRC_DIR:-$SCRIPT_ROOT}"
BUILD="${BUILD_DIR:-$SCRIPT_ROOT/.cache/macos-build}"
SYSROOT="${HARBOR_MACOS_SYSROOT:-$SCRIPT_ROOT/.cache/macos-sysroot}"
export HARBOR_MACOS_SYSROOT="$SYSROOT"
PKG="$SRC/macos"
APP="$BUILD/Harbor.app"
APP_MODE="${1:-}"

source "$SRC/scripts/env-macos.sh"

# 1. universal core 保持最新
bash "$SRC/scripts/build-macos-core.sh" "$SRC" "$BUILD" "${2:-${APP_MODE#--}}"

LINKTXT="$BUILD/link-line.txt"
LINK=$(tr '\n' ' ' < "$LINKTXT" | tr -d '\\' | tr ' ' '\n' | grep -v '^-pthread$' | tr '\n' ' ')

# 2. swift build
cd "$PKG"
if [ "$APP_MODE" = "--test" ]; then
    # swift test 也要链接 core：复用同一 link line。
    LINKF=$(for t in $LINK; do printf -- "-Xlinker %s " "$t"; done)
    swift test $LINKF
    exit $?
fi
if [ "$APP_MODE" = "--release" ]; then
    swift build -c release --product Harbor --arch x86_64 --arch arm64 \
        $(for t in $LINK; do printf -- "-Xlinker %s " "$t"; done)
    BIN="$(swift build -c release --product Harbor --arch x86_64 \
        --arch arm64 --show-bin-path)/Harbor"
else
    swift build --product Harbor \
        $(for t in $LINK; do printf -- "-Xlinker %s " "$t"; done)
    BIN="$(swift build --product Harbor --show-bin-path)/Harbor"
fi

# 3. 组装 .app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Harbor"
bash "$SRC/scripts/build-macos-proxy.sh" "$APP"

# 3.1 图标：同一 linux SVG → icns + 菜单栏模板 PNG（IconGen 纯 AppKit
# 工具，debug/native 构建即可，不进包体链接）。
swift build --product IconGen >/dev/null
ICONBIN=$(swift build --product IconGen --show-bin-path)/IconGen
"$ICONBIN" \
    "$SRC/linux/data/icons/hicolor/scalable/apps/dev.harbor.Harbor.svg" \
    "$APP/Contents/Resources"
rm -rf "$APP/Contents/Resources/AppIcon.iconset"

# 3.2 en 语言表：po/en.po → Resources/en.strings（OpenStep plist，
# HarborKit.Lang.loadEn 直接 NSDictionary 解析；msgfmt 不存在于 Mac）。
python3 "$SRC/scripts/po2strings.py" "$SRC/po/en.po" \
    "$APP/Contents/Resources/en.strings"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>dev.harbor.Harbor</string>
    <key>CFBundleName</key><string>Harbor</string>
    <key>CFBundleExecutable</key><string>Harbor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>0.1.0</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Harbor contributors</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
</dict>
</plist>
PLIST

# Verified host binaries plus auditable source; Linux artifacts can be prepared
# with build-persistent-hosts.py --linux before packaging a release.
python3 "$SRC/scripts/build-persistent-hosts.py" \
    --out "$APP/Contents/Resources/PersistentHost" \
    ${HARBOR_REQUIRE_LINUX_HOSTS:+--require-linux}

# 4. ad-hoc 签名（保留 Secure Enclave 所需的应用标识）
bash "$SRC/scripts/sign-macos-app.sh" "$APP"
echo "built: $BIN"
echo "app:   $APP"
