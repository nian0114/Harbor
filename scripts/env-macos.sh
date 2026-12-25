# Harbor macOS 构建环境（在 Mac 上 source，支持 bash / zsh，全相对仓库定位）。
# 用法:  source scripts/env-macos.sh
# sysroot 由 scripts/bootstrap-macos.sh 生成，默认位于 <repo>/.cache/macos-sysroot。
if [ -n "${ZSH_VERSION:-}" ]; then
    _hb_script="$(eval 'printf "%s" "${(%):-%x}"')"
else
    _hb_script="${BASH_SOURCE[0]:-$0}"
fi
HARBOR_ROOT="$(cd "$(dirname "$_hb_script")/.." && pwd)"
unset _hb_script

HARBOR_MACOS_SYSROOT="${HARBOR_MACOS_SYSROOT:-$HARBOR_ROOT/.cache/macos-sysroot}"
export HARBOR_ROOT HARBOR_MACOS_SYSROOT

_tools="$HARBOR_MACOS_SYSROOT/tools"
case ":$PATH:" in
    *":$_tools/venv/bin:"*) ;;
    *) PATH="$_tools/venv/bin:$_tools/CMake.app/Contents/bin:$_tools/bin:$PATH" ;;
esac
export PATH

# pkgconf 默认看本机架构前缀；交叉构建走 macos/meson/*.ini
_hb_arch="$(uname -m)"
export PKG_CONFIG_LIBDIR="$HARBOR_MACOS_SYSROOT/$_hb_arch/lib/pkgconfig"
unset PKG_CONFIG_PATH _hb_arch _tools 2>/dev/null || true

export MACOSX_DEPLOYMENT_TARGET=13.0
