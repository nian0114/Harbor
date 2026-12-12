"""Exercise HAV2 feedback over one bidirectional loopback connection."""
import argparse
import json
import math
import os
from pathlib import Path
import socket
import subprocess
import tempfile


def run(tool, app, seconds, loss):
    corrupt = 0 if loss else 121
    env = dict(os.environ, HARBOR_VIDEO_JSON="1", HARBOR_VIDEO_FEEDBACK="1",
               HARBOR_VIDEO_CORRUPT=str(corrupt), HARBOR_VIDEO_LOSS=str(loss),
               HARBOR_VIDEO_JITTER="12")
    with socket.create_server(("127.0.0.1", 0)) as listener:
        sender = socket.create_connection(listener.getsockname())
        receiver, peer = listener.accept()
        if peer != sender.getsockname():
            raise RuntimeError("unexpected loopback peer")
    with sender, receiver:
        for sock in (sender, receiver):
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        viewer = subprocess.Popen([app/"Contents/MacOS/Harbor", "agent-video", "--verify-pattern"],
                                  stdin=receiver, stdout=subprocess.PIPE, text=True, env=env)
        receiver.close()
        try:
            result = subprocess.run([tool, "-", "120", str(seconds), "40", "0"], stdout=sender,
                                    stderr=subprocess.PIPE, text=True, env=env, timeout=seconds*2+10)
            sender.close()
            output, _ = viewer.communicate(timeout=8)
            if result.returncode or viewer.returncode:
                raise RuntimeError(result.stderr + output)
        finally:
            if viewer.poll() is None:
                viewer.kill()
                viewer.wait()
    report = {"lossPercent": loss}
    for line in (result.stderr + output).splitlines():
        if line.startswith("{"):
            report.update(json.loads(line))
    times = sorted(report["recoveryMS"])
    print(json.dumps(report), flush=True)
    if (not times or min(times) < 0 or report["pendingRecoveries"] or
            report["rejectedPictures"] != int(bool(corrupt)) or
            report["idrRequests"] != report["forced"] or report["forced"] != len(times) or
            report["received"] != seconds*120 or report["dropped"] != seconds*120*loss//100 or
            not report["sourceVerified"] or not report["visible"]):
        raise RuntimeError("incomplete recovery")
    print(f"loss={loss}% recoveries={len(times)} p95={times[math.ceil(.95*len(times))-1]:.2f} "
          f"max={max(times):.2f} ms", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--seconds", type=int, default=5)
    args = parser.parse_args()
    if not 5 <= args.seconds <= 3600 or args.seconds % 5:
        parser.error("use a multiple of five seconds between 5 and 3600")
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        tool = Path(temp)/"encode"
        subprocess.run(["clang", "-O2", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                        "-mmacosx-version-min=13.0", "-framework", "VideoToolbox",
                        "-framework", "CoreVideo", "-framework", "CoreMedia", "-framework",
                        "Foundation", root/"macos/Tests/AgentVideoEncoder/main.m", "-o", tool],
                       check=True)
        for loss in (0, 1, 3, 5):
            run(tool, args.app, args.seconds, loss)


if __name__ == "__main__":
    main()
