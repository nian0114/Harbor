"""Run the loopback-only QUIC interoperability check after build-agent-quic.sh."""
from pathlib import Path
import argparse
import json
import os
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / ".cache/windows-agent/quic-mac-1.26.0/client"


def check(folder, pin, protocol, expected, client="client.der", fixture=None, split=False, stress=False):
    extra = [fixture] if fixture else []
    if split:
        extra.append("split")
    server = subprocess.Popen(["./listener",client,*extra], cwd=folder, stdout=subprocess.PIPE, text=True)
    try:
        port = int(server.stdout.readline())
        started = time.monotonic()
        env = os.environ.copy()
        env.pop("HARBOR_TEST_QUIC_LOSS", None)
        if stress:
            env["HARBOR_TEST_QUIC_LOSS"] = "1"
        result = subprocess.run([CLIENT, str(port), pin, protocol,*extra], cwd=folder, timeout=6,env=env)
        elapsed = (time.monotonic()-started)*1000
        if expected:
            result.check_returncode()
            if server.wait(timeout=3):
                raise RuntimeError(f"listener failed: {server.returncode}")
            print("split" if split else "ordered", f"{elapsed:.1f} ms",server.stdout.read().strip())
        elif result.returncode != 9:
            raise RuntimeError("unexpected result for rejected connection")
    finally:
        if server.poll() is None:
            server.terminate()
        server.wait(timeout=3)


def playback(folder, app, fixture, seconds):
    env = dict(os.environ, HARBOR_TEST_QUIC_PACED="1", HARBOR_VIDEO_JSON="1")
    env.pop("HARBOR_TEST_QUIC_LOSS",None)
    extra = [fixture,"split"]
    listener = subprocess.Popen(["./listener","client.der",*extra], cwd=folder,
                                stdout=subprocess.PIPE, bufsize=0, env=env)
    viewer = None
    try:
        port = int(listener.stdout.readline())
        viewer = subprocess.Popen([app.resolve()/"Contents/MacOS/Harbor","agent-video","--verify-pattern"],
                                  stdin=listener.stdout, stdout=subprocess.PIPE, env=env, text=True)
        listener.stdout.close()
        subprocess.run([CLIENT,str(port),"server.pem","harbor-test",*extra], cwd=folder,
                       env=env, check=True, timeout=seconds+9)
        output, _ = viewer.communicate(timeout=6)
        print(output,flush=True)
        if viewer.returncode or listener.wait(timeout=2):
            raise RuntimeError("QUIC playback failed")
        stats, video = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
        return (stats["sourceVerified"] and stats["measured"] >= (seconds-1)*120-60 and stats["fps"] >= 119.5
                and stats["longIntervalRatio"] < 0.01 and stats["lossRatio"] < 0.01
                and video["received"] == seconds*120 and video["rejectedPictures"] == 0
                and video["width"] == 1920 and video["height"] == 1080
                and video["visible"] and video["builtin"] and video["maxHz"] >= 120 and not video["lowPower"])
    finally:
        for process in (listener,viewer):
            if process and process.poll() is None:
                process.kill()
                process.wait()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app",type=Path)
    parser.add_argument("--seconds",type=int,choices=(6,60),default=6)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        def run(*args):
            subprocess.run(args, cwd=folder, check=True, stderr=subprocess.PIPE)

        run("swiftc", "-parse-as-library", ROOT / "macos/Tests/AgentQUIC/Listener.swift", "-o", "listener")
        for role in ("server", "client"):
            run("openssl", "req", "-new", "-x509", "-nodes", "-days", "1",
                "-newkey", "rsa:2048", "-keyout", role+".key", "-out", role+".pem",
                "-subj", "/CN=localhost")
            run("openssl", "x509", "-in", role+".pem", "-outform", "der", "-out", role+".der")
        run("openssl", "rsa", "-in", "server.key", "-outform", "der", "-out", "key.der")
        check(folder, "server.pem", "harbor-test", True)
        check(folder, "client.pem", "harbor-test", False)
        check(folder, "server.pem", "harbor-test", False, "server.der")
        check(folder, "server.pem", "invalid-test", False)
        fixture = Path(folder)/"video.hav2"
        if args.app:
            run("python3", ROOT/"scripts/test-agent-encoder.py","--fps","120","--seconds",str(args.seconds),"--output",fixture)
            results = [playback(folder,args.app,fixture,args.seconds) for _ in range(3)]
            if not all(results):
                raise RuntimeError(f"QUIC playback checks: {results}")
            return
        run("python3", ROOT/"scripts/test-agent-encoder.py", "--fps","120","--seconds","2","--output",fixture)
        for _ in range(3):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture)
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=True)
        for split in (False, True):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=split, stress=True)


if __name__ == "__main__":
    main()
