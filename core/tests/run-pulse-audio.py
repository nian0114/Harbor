#!/usr/bin/env python3
"""Run audio checks against a private null sink, never the user's audio server."""
import os
import select
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def stop(process):
    if process is not None and process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def main():
    daemon = shutil.which("pulseaudio")
    recorder = shutil.which("parec")
    if not daemon or not recorder:
        print("SKIP: pulseaudio or parec test tool unavailable")
        return 77
    if len(sys.argv) < 3 or sys.argv[2] != "--private-bus":
        bus = shutil.which("dbus-run-session")
        if not bus:
            print("SKIP: dbus-run-session unavailable")
            return 77
        os.execv(bus, [bus, "--", sys.executable, str(Path(__file__).resolve()),
                      sys.argv[1], "--private-bus"])
    binary = str(Path(sys.argv[1]).resolve())
    env = os.environ.copy()
    prefix = Path(daemon).resolve().parent.parent
    modules = sorted((prefix / "lib").glob("pulse-*/modules"))
    private_libs = sorted((prefix / "lib").glob("*/pulseaudio"))
    if private_libs or modules:
        env["LD_LIBRARY_PATH"] = ":".join(map(str, private_libs + modules)) + ":" + env.get("LD_LIBRARY_PATH", "")
    with tempfile.TemporaryDirectory(prefix="harbor-pulse-") as directory:
        root = Path(directory)
        for name in ("runtime", "state", "config"):
            (root / name).mkdir(mode=0o700)
        env.update(PULSE_RUNTIME_PATH=str(root / "runtime"),
                   PULSE_STATE_PATH=str(root / "state"),
                   PULSE_CONFIG_PATH=str(root / "config"),
                   PULSE_SERVER="unix:" + str(root / "native"),
                   PULSE_SINK="harbor_test", PULSE_SOURCE="harbor_test.monitor")
        config = root / "daemon.pa"
        config.write_text(
            "load-module module-native-protocol-unix socket=" + str(root / "native") + " auth-anonymous=1\n"
            "load-module module-null-sink sink_name=harbor_test rate=48000 channels=2\n"
            "set-default-sink harbor_test\n")
        command = [daemon, "-n", "--daemonize=no", "--use-pid-file=no",
                   "--exit-idle-time=-1", "--disable-shm=yes", "--log-target=stderr", "-F", str(config)]
        if modules:
            command.append("--dl-search-path=" + str(modules[0]))
        process = None
        capture = None
        recovery = None
        with (root / "daemon.log").open("w+") as log:
            try:
                process = subprocess.Popen(command, env=env, stdout=log, stderr=log)
                deadline = time.monotonic() + 5
                while not (root / "native").exists():
                    if process.poll() is not None or time.monotonic() >= deadline:
                        raise RuntimeError("private PulseAudio daemon did not become ready")
                    time.sleep(0.02)
                result = subprocess.run([binary, "--server"], env=env, timeout=25)
                if result.returncode:
                    return result.returncode
                with (root / "monitor.pcm").open("wb") as pcm:
                    capture = subprocess.Popen(
                        [recorder, "--raw", "--format=s16le", "--rate=48000",
                         "--channels=2", "--device=harbor_test.monitor",
                         "--latency-msec=20"], env=env, stdout=pcm, stderr=log)
                    result = subprocess.run([binary, "--emit"], env=env, timeout=12)
                    if result.returncode:
                        return result.returncode
                    if capture.poll() is not None:
                        raise RuntimeError("null-sink monitor exited before sampling completed")
                    stop(capture)
                samples = (root / "monitor.pcm").read_bytes()
                # Known stereo S16LE values before/after mute bound the silence
                # interval. Startup or teardown silence cannot satisfy this gate.
                frames = [samples[i:i+4] for i in range(0, len(samples) - 3, 4)]
                before = [i for i, frame in enumerate(frames) if frame == b"\x20" * 4]
                after = [i for i, frame in enumerate(frames) if frame == b"\x40" * 4]
                if len(before) < 4800 or len(after) < 4800:
                    raise RuntimeError(f"PCM output missing: before={len(before)}, after={len(after)}")
                if before[-1] >= after[0]:
                    raise RuntimeError("stale PCM appeared after playback resumed")
                quiet = frames[before[-1]+1:after[0]]
                if len(quiet) < 19200 or any(frame != b"\0" * 4 for frame in quiet):
                    raise RuntimeError(f"mute output not silent for 400ms: {len(quiet)} frames")
                print(f"PulseAudio monitor: {len(before)} playback, {len(quiet)} silent, "
                      f"{len(after)} resumed stereo PCM frames")
                recovery = subprocess.Popen([binary, "--restart"], env=env,
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log)
                if not select.select([recovery.stdout], [], [], 6)[0] or \
                        recovery.stdout.readline() != b"restart-ready\n":
                    raise RuntimeError("audio recovery fixture did not become ready")
                stop(process)
                # Keep the server absent long enough for disconnect/retry callbacks.
                time.sleep(1.2)
                process = subprocess.Popen(command, env=env, stdout=log, stderr=log)
                deadline = time.monotonic() + 5
                while not (root / "native").exists():
                    if process.poll() is not None or time.monotonic() >= deadline:
                        raise RuntimeError("private PulseAudio daemon did not restart")
                    time.sleep(0.02)
                with (root / "recovery.pcm").open("wb") as pcm:
                    capture = subprocess.Popen(
                        [recorder, "--raw", "--format=s16le", "--rate=48000",
                         "--channels=2", "--device=harbor_test.monitor",
                         "--latency-msec=20"], env=env, stdout=pcm, stderr=log)
                    # Establish actual monitor output before starting the timed
                    # muted phase; daemon readiness alone does not imply the
                    # recorder has completed its own connection and buffering.
                    deadline = time.monotonic() + 5
                    while (root / "recovery.pcm").stat().st_size < 19200 * 4:
                        if capture.poll() is not None or time.monotonic() >= deadline:
                            raise RuntimeError("recovery monitor did not produce initial silence")
                        time.sleep(0.02)
                    recovery.stdin.write(b"restarted\n")
                    recovery.stdin.flush()
                    if recovery.wait(timeout=10):
                        raise RuntimeError("existing audio sink did not recover after server restart")
                    if capture.poll() is not None:
                        raise RuntimeError("recovery monitor exited before sampling completed")
                    stop(capture)
                samples = (root / "recovery.pcm").read_bytes()
                frames = [samples[i:i+4] for i in range(0, len(samples) - 3, 4)]
                recovered = [i for i, frame in enumerate(frames) if frame == b"\x60" * 4]
                if len(recovered) < 4800:
                    raise RuntimeError("restarted server produced no recovered PCM")
                quiet = frames[:recovered[0]]
                if len(quiet) < 19200 or any(frame != b"\0" * 4 for frame in quiet):
                    raise RuntimeError(f"restart silence invalid: {len(quiet)} frames, "
                                       f"{sum(frame != bytes(4) for frame in quiet)} nonzero")
                print(f"PulseAudio restart: {len(quiet)} silent, {len(recovered)} recovered PCM frames")
                return 0
            except (RuntimeError, subprocess.TimeoutExpired) as error:
                log.seek(0)
                print(str(error), file=sys.stderr)
                print(log.read()[-4000:], file=sys.stderr)
                return 1
            finally:
                stop(recovery)
                stop(capture)
                stop(process)


if __name__ == "__main__":
    sys.exit(main())
