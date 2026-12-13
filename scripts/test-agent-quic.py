"""Run the loopback-only QUIC interoperability check after build-agent-quic.sh."""
from pathlib import Path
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


def main():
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
        run("python3", ROOT/"scripts/test-agent-encoder.py", "--fps","120","--seconds","2","--output",fixture)
        for _ in range(3):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture)
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=True)
        for split in (False, True):
            check(folder, "server.pem", "harbor-test", True, fixture=fixture, split=split, stress=True)


if __name__ == "__main__":
    main()
