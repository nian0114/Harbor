#!/usr/bin/env python3
"""Build a native debug Harbor.app from this checkout, with optional Swift tests."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent.parent
DEPENDENCIES = (
    "libsodium", "vterm", "libssh2", "libcrypto", "libfido2", "libvncclient",
    "freerdp-client3", "winpr3",
)


def run(argv, env, *, capture=False):
    argv = [str(a) for a in argv]
    print("+ " + shlex.join(argv), flush=True)
    result = subprocess.run(argv, cwd=ROOT, env=env, check=True,
                            stdout=subprocess.PIPE if capture else None,
                            text=True)
    return result.stdout.strip() if capture else None


def build(args, build_dir, env, arch):
    prefix = args.sysroot / arch
    pcdir = prefix / "lib/pkgconfig"
    if not pcdir.is_dir():
        raise RuntimeError(f"缺少本机依赖目录：{pcdir}；请先配置 scripts/bootstrap-macos.sh 的依赖。")
    if not (prefix / "lib/pkgconfig/libfido2.pc").exists():
        raise RuntimeError("Missing FIDO2 backend: run scripts/bootstrap-macos-fido2.sh with the same HARBOR_MACOS_SYSROOT.")
    # env-macos.sh defaults to Intel; this entry point always builds the host arch.
    env["PKG_CONFIG_LIBDIR"] = str(pcdir)
    env.pop("PKG_CONFIG_SYSROOT_DIR", None)
    env.pop("PKG_CONFIG_PATH", None)
    env["CLANG_MODULE_CACHE_PATH"] = str(build_dir / "clang-cache")
    tools = {}
    for name in ("meson", "ninja", "pkgconf", "swift", "codesign", "plutil"):
        tools[name] = shutil.which(name, path=env["PATH"])
        if not tools[name]:
            raise RuntimeError(f"缺少构建工具：{name}（不会自动安装依赖）。")

    core = build_dir / "core"
    setup = [tools["meson"], "setup"]
    if (core / "meson-private/coredata.dat").exists():
        setup += ["--reconfigure"]
    run(setup + [core, ROOT, "-Dlinux=false", "-Dserver=false", "-Dtests=false",
                 "-Dbuildtype=debug", "-Db_ndebug=false"], env)
    run([tools["meson"], "compile", "-C", core], env)

    # Parse pkgconf as shell tokens, then pass argv directly to Swift. No eval or
    # whitespace splitting of paths; preserve repeated static-library dependencies.
    flags = shlex.split(run([tools["pkgconf"], "--static", "--libs", *DEPENDENCIES],
                            env, capture=True))
    search_dirs = [Path(t[2:]) for t in flags if t.startswith("-L")]
    link = [str(core / "core/libharbor-core.a")]
    framework_name = False
    for token in flags:
        if token == "-pthread":
            # Compiler-driver option; Apple's linker accepts -lpthread instead.
            continue
        if framework_name:
            link.append(token)
            framework_name = False
            continue
        if token == "-framework":
            framework_name = True
        if token.startswith("-l"):
            # Prefer the static archive selected by pkgconf. System-only libraries
            # (sqlite3/zlib/pthread, etc.) remain SDK linker flags when absent.
            archive = next((p / f"lib{token[2:]}.a" for p in search_dirs
                            if (p / f"lib{token[2:]}.a").is_file()), None)
            if archive:
                token = str(archive)
        link.append(token)
    link.append("-lsqlite3")
    link += ["-framework", "AudioToolbox"]
    (build_dir / "link-args.json").write_text(json.dumps(link, indent=2) + "\n")
    swift = ["--package-path", str(ROOT / "macos"),
             "--scratch-path", str(build_dir / "swift"),
             "--cache-path", str(build_dir / "swift-cache"),
             "--config-path", str(build_dir / "swift-config"),
             "--security-path", str(build_dir / "swift-security"),
             "-c", "debug"]
    # SwiftPM does not track archives supplied via -Xlinker, and Xcode-backed
    # incremental builds can reuse Swift objects importing a previous C layout.
    # Invalidate compiled Swift products whenever the native ABI or archive
    # changes; otherwise a successful build can still contain the old core.
    native_hash = hashlib.sha256()
    for path in [core / "core/libharbor-core.a", *sorted((ROOT / "core/include").rglob("*.h")),
                 ROOT / "macos/Sources/CHarbor/shim.h", ROOT / "macos/Sources/CHarbor/module.modulemap"]:
        native_hash.update(str(path).encode())
        native_hash.update(path.read_bytes())
    fingerprint = native_hash.hexdigest() + "\n"
    stamp = build_dir / "swift-native-inputs.sha256"
    if not stamp.is_file() or stamp.read_text() != fingerprint:
        run([tools["swift"], "package", "--package-path", ROOT / "macos",
             "--scratch-path", build_dir / "swift", "clean"], env)
        stamp.write_text(fingerprint)
    linker = [arg for token in link for arg in ("-Xlinker", token)]
    if args.test:
        # Real user Vault and Keychain must never be test fixtures.
        with tempfile.TemporaryDirectory(prefix="harbor-build-test-") as data:
            test_env = dict(env, HARBOR_DATA_DIR=data, HARBOR_DEK_FILE="1")
            run([tools["swift"], "test", *swift, *linker], test_env)
    run([tools["swift"], "build", *swift, "--product", "Harbor", *linker], env)
    bin_dir = Path(run([tools["swift"], "build", *swift, "--show-bin-path"],
                       env, capture=True))
    run([tools["swift"], "build", *swift, "--product", "IconGen"], env)

    # Sign a complete staging bundle before replacing the last working build.
    app = build_dir / "Harbor.app"
    with tempfile.TemporaryDirectory(prefix=".app-stage-", dir=build_dir) as stage:
        staged = Path(stage) / "Harbor.app"
        contents = staged / "Contents"
        resources = contents / "Resources"
        resources.mkdir(parents=True)
        (contents / "MacOS").mkdir()
        shutil.copy2(bin_dir / "Harbor", contents / "MacOS/Harbor")
        run(["bash", ROOT / "scripts/build-macos-proxy.sh", staged], env)
        run([bin_dir / "IconGen",
             ROOT / "linux/data/icons/hicolor/scalable/apps/dev.harbor.Harbor.svg",
             resources], env)
        shutil.rmtree(resources / "AppIcon.iconset", ignore_errors=True)
        run([sys.executable, ROOT / "scripts/po2strings.py", ROOT / "po/en.po",
             resources / "en.strings"], env)
        version = re.search(r"version:\s*'([^']+)'", (ROOT / "meson.build").read_text())[1]
        plist = {
            "CFBundleIdentifier": "dev.harbor.Harbor",
            "CFBundleName": "Harbor",
            "CFBundleExecutable": "Harbor",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
            "CFBundleIconFile": "AppIcon",
            "LSMinimumSystemVersion": "13.0",
            "LSApplicationCategoryType": "public.app-category.utilities",
            "NSHumanReadableCopyright": "Copyright © 2026 Harbor contributors",
            "NSHighResolutionCapable": True,
            "CFBundleDevelopmentRegion": "zh-Hans",
            "CFBundleLocalizations": ["zh-Hans", "en"],
        }
        (contents / "Info.plist").write_bytes(plistlib.dumps(plist))
        run([tools["plutil"], "-lint", contents / "Info.plist", resources / "en.strings"], env)
        run(["/bin/bash", ROOT / "scripts/sign-macos-app.sh", staged], env)
        previous = Path(stage) / "previous.app"
        if app.exists():
            app.rename(previous)
        try:
            staged.rename(app)
        except OSError:
            if previous.exists():
                previous.rename(app)
            raise
    print(f"\n编译完成（debug / {arch}）：{app}")
    print("启动：" + shlex.join(["open", str(app)]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true", help="先在隔离数据目录运行 Swift 测试")
    parser.add_argument("--build-dir", type=Path, default=ROOT / ".cache/macos-dev",
                        help="构建及 APP 输出目录（默认：项目 .cache/macos-dev）")
    parser.add_argument("--sysroot", type=Path,
                        default=Path(os.environ.get("HARBOR_MACOS_SYSROOT", str(ROOT / ".cache/macos-sysroot"))),
                        help="现有 macOS 依赖目录（默认：项目 .cache/macos-sysroot，不会自动下载或安装）")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        parser.error("此脚本仅用于 macOS 本机 debug 构建。")
    arch = platform.machine()
    if arch not in ("arm64", "x86_64"):
        parser.error(f"不支持的本机架构：{arch}")
    args.sysroot = args.sysroot.expanduser().resolve()
    build_dir = args.build_dir.expanduser().resolve()
    if build_dir == ROOT or ROOT.is_relative_to(build_dir):
        parser.error("构建目录不能是源码根目录或它的父目录。")
    build_dir.mkdir(parents=True, exist_ok=True)
    with (build_dir / ".build.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError(f"已有编译使用此目录：{build_dir}") from None
        initial_env = dict(os.environ, HARBOR_MACOS_SYSROOT=str(args.sysroot))
        raw = subprocess.check_output(
            ["/bin/bash", "-c", 'source "$1"; env -0', "harbor-build", str(ROOT / "scripts/env-macos.sh")],
            env=initial_env)
        env = dict(item.decode().split("=", 1) for item in raw.split(b"\0") if item)
        build(args, build_dir, env, arch)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        print(f"编译失败：{error}", file=sys.stderr)
        sys.exit(1)
