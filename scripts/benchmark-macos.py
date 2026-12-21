#!/usr/bin/env python3
"""Collect isolated full-app Release metrics from a normal macOS Terminal.

Explicit invocation opens a fresh Harbor window per sample. Existing Harbor
processes, windows, data and SSH sessions are never controlled. Requires a
prebuilt Release .app and an unlocked Keychain; no plaintext DEK override.
"""
import argparse
import ctypes
import json
import os
from pathlib import Path
import statistics
import shlex
import tempfile
import subprocess

ROOT = Path(__file__).resolve().parents[1]


class MachTimebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]


def host_time_seconds():
    """The same system-wide Mach host clock as Cocoa and MTLDrawable.

    macOS Python 3.9 time.monotonic() has a process-local epoch. Never subtract
    that value from a Swift process's uptime or a drawable's presentedTime.
    """
    library = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
    library.mach_absolute_time.restype = ctypes.c_uint64
    ratio = MachTimebase()
    if library.mach_timebase_info(ctypes.byref(ratio)) != 0 or not ratio.denom:
        raise RuntimeError('Could not read Mach host clock timebase')
    return library.mach_absolute_time() * ratio.numer / ratio.denom / 1_000_000_000


def cat_bytes_verified(sample, size, newlines, copies=3):
    # The fixture contains one CR per LF. Darwin PTYs can emit repeated
    # CRs before a single LF. Count LF and non-CR bytes independently.
    payload = copies * size
    actual = sample.get('catBetweenMarkersBytes')
    cr = sample.get('catBetweenMarkersCR')
    lf = sample.get('catBetweenMarkersLF')
    return (sample.get('catBytes') == payload and
            isinstance(actual, int) and isinstance(cr, int) and
            lf == copies * newlines + 1 and cr >= copies * newlines and
            actual - cr == payload - copies * newlines + 1)


def cat_timing_passed(sample):
    # FR-03 times visible rendering on the selected display. G2 separately
    # requires a 120 Hz display and a longer sustained workload.
    screens = [s for s in sample.get('screenSamples', []) if s.get('phase') in ('cat-start', 'cat-end')]
    display = sample.get('expectedDisplayID')
    return (sample.get('exitCode') == 0 and sample.get('catBytesVerified') is True and
            sample.get('catOccluded') is False and sample.get('catDisplayChanged') is False and
            display is not None and display > 0 and
            [s['phase'] for s in screens] == ['cat-start', 'cat-end'] and
            all(s.get('displayID') == display and s.get('windowOverlapFraction', 0) >= 0.99 for s in screens) and
            sample.get('catPresentation', {}).get('presentations', 0) > 0 and
            0 < sample.get('catSeconds', 0) <= sample.get('catPresentedSeconds', 0) <= 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=ROOT / '.cache/macos-build/Harbor.app')
    parser.add_argument('--output', type=Path, default=ROOT / '.cache/performance-macos')
    parser.add_argument('--runs', type=int, default=5)
    parser.add_argument('--cat-once', action='store_true', help='Read 100 MiB once for FR-03 timing')
    parser.add_argument('--core-benchmark', type=Path, help='Matching Release bench_vt binary for a nondefault app build directory')
    parser.add_argument('--share-server', help='Optional real relay; needs HARBOR_PERF_SHARE_TOKEN, _VK, _DEVICE in environment')
    parser.add_argument('--verify-metal', action='store_true', help='Run GPU pixel regressions first; missing Metal is a failure')
    parser.add_argument('--vt-only', action='store_true', help='Collect parser throughput without opening any GUI')
    args = parser.parse_args()
    if not 1 <= args.runs <= 30:
        parser.error('--runs must be 1..30')
    args.output = args.output.expanduser().resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    result = {'schema': 1, 'samples': [], 'acceptance': 'pending',
              'notes': ['Repeated process launches; filesystem caches are not purged. First sample is reported separately.',
                        'App local login-shell scenario; full-app physical footprint excludes shell/child processes.',
                        '120Hz acceptance requires an actual 120Hz display and continuous workload.',
                        'Two peers on one Mac through a real relay do not establish cross-device same-city G4 acceptance.']}
    bench = args.core_benchmark or ROOT / '.cache/macos-build' / (os.uname().machine+'-rel') / 'core/tests/bench_vt'
    if not bench.exists():
        parser.error("Build the Release core benchmark first: " + str(bench))
    if bench.exists():
        sample = subprocess.run([str(bench), '--json'], capture_output=True, text=True, check=True)
        result['vtParser'] = json.loads(sample.stdout)
    if args.verify_metal:
        build = ROOT / '.cache/macos-build'
        architecture = os.uname().machine
        core = build / architecture / 'core/libharbor-core.a'
        link_file = build / 'link-line.txt'
        if not core.exists() or not link_file.exists():
            parser.error('Build the debug native core before --verify-metal')
        flags = [flag for flag in shlex.split(link_file.read_text().replace(chr(92)+chr(10), ' '))
                 if flag != '-pthread' and 'libharbor-core' not in flag]
        command = ['swift', 'test', '--disable-sandbox', '--package-path', str(ROOT / 'macos'),
                   '--scratch-path', str(ROOT / '.cache/macos-renderer-tests'),
                   '--filter', 'TerminalMetalTests|TerminalGlyphRasterizerTests|TerminalFrameStatisticsTests']
        for flag in [str(core), *flags]: command += ['-Xlinker', flag]
        with tempfile.TemporaryDirectory(prefix='harbor-gpu-check-') as data:
            env = dict(os.environ, HARBOR_DATA_DIR=data, HARBOR_DEK_FILE='1', HARBOR_REQUIRE_METAL='1')
            with (args.output / 'gpu-tests.log').open('w') as log:
                completed = subprocess.run(command, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
        result['gpuPixelRegressionsPassed'] = completed.returncode == 0
        if completed.returncode:
            (args.output / 'summary.json').write_text(json.dumps(result, indent=2) + '\n')
            raise SystemExit('GPU regressions failed; inspect ' + str(args.output / 'gpu-tests.log'))
    if not args.vt_only:
        executable = args.app.expanduser().resolve() / 'Contents/MacOS/Harbor'
        if not executable.exists():
            parser.error('Release app does not exist: ' + str(executable))
        if args.share_server:
            for key in ['HARBOR_PERF_SHARE_TOKEN', 'HARBOR_PERF_SHARE_VK', 'HARBOR_PERF_SHARE_DEVICE']:
                if not os.environ.get(key):
                    parser.error('Missing ' + key)
        # 100 MiB, log-style 180-byte ASCII rows. Native bench separately includes
        # a short-line ANSI/CJK workload; do not conflate these workloads.
        fixture = args.output / 'cat-100MiB.txt'
        line = (b'Harbor throughput fixture: ' + b'0123456789abcdef' * 12)[:178] + b'\r\n'
        chunk = (line * 4096)
        remaining = 100 * 1024 * 1024
        fixture_size = remaining
        newlines = 0
        with fixture.open('wb') as stream:
            while remaining:
                value = chunk[:remaining]; stream.write(value); remaining -= len(value)
                newlines += value.count(b'\n')
        for i in range(args.runs):
            sample_dir = args.output / ('run-%02d' % (i + 1)); sample_dir.mkdir(exist_ok=True)
            report = sample_dir / 'report.json'
            data_dir = sample_dir / 'data'
            # Reuse each run's isolated directory on reruns to avoid accumulating
            # unnecessary Keychain entries; never use the user's normal vault.
            env = dict(os.environ, HARBOR_DATA_DIR=str(data_dir), HARBOR_PERF_FIXTURE=str(fixture))
            env['HARBOR_PERF_CAT_ONCE'] = '1' if args.cat_once else '0'
            env.pop('HARBOR_DEK_FILE', None); env.pop('HARBOR_DEV_ACTIONS', None)
            if args.share_server:
                env['HARBOR_PERF_SHARE_SERVER'] = args.share_server
            else:
                for key in list(env):
                    if key.startswith('HARBOR_PERF_SHARE_'): env.pop(key)
            report.unlink(missing_ok=True)
            with (sample_dir / 'process.log').open('wb') as log:
                env['HARBOR_PERF_LAUNCH_UPTIME'] = str(host_time_seconds())
                process = subprocess.Popen([str(executable), '--performance-report', str(report)], env=env, stdout=log, stderr=log)
                try:
                    code = process.wait(timeout=240)
                except subprocess.TimeoutExpired:
                    # Only this runner's child; existing app instances are untouched.
                    process.terminate()
                    try: process.wait(timeout=5)
                    except subprocess.TimeoutExpired: process.kill(); process.wait()
                    code = -1
            sample = json.loads(report.read_text()) if report.exists() else {'error': 'No report; inspect process.log'}
            sample['exitCode'] = code
            sample['catBytesVerified'] = cat_bytes_verified(sample, fixture_size, newlines, 1 if args.cat_once else 3)
            if args.cat_once:
                sample['fr03CatTimingPassed'] = cat_timing_passed(sample)
            result['samples'].append(sample)
            status = 'collected' if code == 0 else 'failed: ' + sample.get('error', 'process exit ' + str(code))
            print('run %d/%d: %s' % (i + 1, args.runs, status), flush=True)
        samples = result['samples']
        for key in ['launchToPresentedShellMs', 'shellRoundTripMs', 'catMiBPerSecond']:
            values = [s[key] for s in samples if key in s]
            if values:
                result[key] = {'first': values[0], 'median': statistics.median(values), 'max': max(values), 'count': len(values)}
        footprints = [s['idleMemory']['physicalFootprintBytes'] for s in samples if 'physicalFootprintBytes' in s.get('idleMemory', {})]
        if footprints: result['idleFootprintMaxMiB'] = max(footprints) / 1048576
        complete = len(samples) == args.runs
        eligible = complete and all(s.get('exitCode') == 0 for s in samples)
        result['criteria'] = {
            # A later cat/share failure does not invalidate earlier startup and
            # idle measurements. Missing or invalid samples still fail closed.
            'G1_local_shell_launch': complete and all(0 < s.get('launchToPresentedShellMs', float('inf')) <= 1500 for s in samples),
            'G6_app_idle_footprint': complete and len(footprints) == args.runs and 0 < min(footprints) <= max(footprints) <= 150 * 1048576,
            'G2_cat_120Hz': not args.cat_once and eligible and all(s.get('screenMaximumHz', 0) >= 120 and
                s.get('displayVerified') is True and
                s['catBytesVerified'] and
                s.get('catPresentation', {}).get('targetHz', 0) >= 120 and
                s.get('catMiBPerSecond', 0) * 1048576 >= 100000000 and
                s.get('catPresentation', {}).get('presentations', 0) >= 120 and
                s.get('catPresentation', {}).get('droppedRatio', 1) < .01 and
                s.get('catPresentation', {}).get('fps', 0) >= 118.8 for s in samples),
            'G4_cross_device_same_city': None,
        }
    (args.output / 'summary.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(args.output / 'summary.json')


if __name__ == '__main__':
    main()
