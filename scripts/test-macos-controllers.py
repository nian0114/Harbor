#!/usr/bin/env python3
"""Run focused AppKit controller tests with an isolated .app identity.

UNUserNotificationCenter rejects the ordinary command-line xctest bundle.
This wrapper packages the active Xcode runner locally; it does not launch
Harbor or order a window. The selected tests control their own UI lifecycle.
Build Harbor first with scripts/build-macos-dev.py using the same build dir.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def run(command, *, env=None, capture=False):
    return subprocess.run(command, cwd=ROOT, env=env, text=True,
                          stdout=subprocess.PIPE if capture else None,
                          check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=ROOT / '.cache/macos-dev')
    parser.add_argument('--filter', required=True, help='Regular expression for HarborAppTests test names')
    args = parser.parse_args()
    try:
        pattern = re.compile(args.filter)
    except re.error as error:
        parser.error(str(error))
    build_dir = args.build_dir.resolve()
    link_file = build_dir / 'link-args.json'
    if not link_file.is_file():
        parser.error(f'{link_file} missing; build with scripts/build-macos-dev.py first')
    swift = run(['/usr/bin/xcrun', '--find', 'swift'], capture=True).stdout.strip()
    runner = Path(run(['/usr/bin/xcrun', '--find', 'xctest'], capture=True).stdout.strip()).resolve()
    common = ['--package-path', str(ROOT / 'macos'), '--scratch-path', str(build_dir / 'swift'),
              '--cache-path', str(build_dir / 'swift-cache'), '--config-path', str(build_dir / 'swift-config'),
              '--security-path', str(build_dir / 'swift-security'), '-c', 'debug']
    flags = json.loads(link_file.read_text())
    linker = [item for flag in flags for item in ['-Xlinker', flag]]
    with tempfile.TemporaryDirectory(prefix='harbor-controller-tests-') as data_dir:
        env = os.environ.copy()
        env.update(HARBOR_DATA_DIR=data_dir, HARBOR_DEK_FILE='1', HARBOR_DEMO='1')
        products = Path(run([swift, 'build', '--show-bin-path', *common], env=env, capture=True).stdout.strip())
        test_bundle = products / 'HarborAppTests.xctest'
        if not test_bundle.is_dir():
            test_bundle = products / 'HarborPackageTests.xctest'
        # SwiftPM does not track archives supplied via -Xlinker as build inputs.
        binary = test_bundle / 'Contents/MacOS' / test_bundle.stem
        if binary.is_file():
            built = binary.stat().st_mtime_ns
            if any(Path(flag).stat().st_mtime_ns > built for flag in flags
                   if flag.endswith('.a') and Path(flag).is_absolute()):
                binary.unlink()
        # Listing builds the test bundle without executing ordinary unhosted tests.
        listed = run([swift, 'test', 'list', *common, *linker], env=env, capture=True).stdout
        tests = [line.strip() for line in listed.splitlines()
                 if line.startswith('HarborAppTests.') and pattern.search(line)]
        if not tests:
            parser.error(f'No HarborAppTests cases matched {args.filter!r}')
        if not test_bundle.is_dir():
            parser.error(f'Test bundle missing: {test_bundle}')
        host = build_dir / 'controller-test-host/HarborControllerTests.app'
        executable = host / 'Contents/MacOS/HarborControllerTests'
        executable.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(runner, executable)
        run(["bash", ROOT / "scripts/build-macos-proxy.sh", host])
        (host / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleExecutable': executable.name, 'CFBundleIdentifier': 'io.harbor.controller-tests',
            'CFBundleName': 'Harbor Controller Tests', 'CFBundlePackageType': 'APPL',
            'CFBundleVersion': '1', 'LSUIElement': True,
        }))
        run(['/usr/bin/codesign', '--force', '--sign', '-', str(host)], env=env)
        # Preserve the frameworks normally resolved relative to Xcode's runner.
        frameworks = [str((runner.parent / relative).resolve())
                      for relative in ['../../Frameworks', '../../PrivateFrameworks']]
        env['DYLD_FRAMEWORK_PATH'] = ':'.join(frameworks + ([env['DYLD_FRAMEWORK_PATH']] if env.get('DYLD_FRAMEWORK_PATH') else []))
        env['DYLD_LIBRARY_PATH'] = str((runner.parent / '../../../usr/lib').resolve()) + (':' + env['DYLD_LIBRARY_PATH'] if env.get('DYLD_LIBRARY_PATH') else '')
        print(f'Running {len(tests)} selected controller test(s) in an isolated app host', flush=True)
        specs = [t.split('.', 1)[1] if t.startswith('HarborAppTests.') else t for t in tests]
        run([str(executable), '-XCTest', ','.join(specs), str(test_bundle)], env=env)


if __name__ == '__main__':
    main()
