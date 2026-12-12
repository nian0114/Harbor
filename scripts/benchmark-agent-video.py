"""Exercise the Go video encoder and Harbor's Metal viewer over local TCP."""
import argparse
import os
from pathlib import Path
import socket
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--fps", type=int, default=120)
    parser.add_argument("--seconds", type=int, default=9)
    parser.add_argument("--version", type=int, choices=(1, 2), default=1)
    parser.add_argument("--height", type=int, choices=(720, 1080))
    parser.add_argument("--resize-at", type=int, default=0)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as directory:
        agent = Path(directory) / "agent"
        subprocess.run(["go", "build", "-o", agent, "."], cwd=root/"windows/agent", check=True)
        with socket.create_server(("127.0.0.1", 0)) as listener:
            sender = socket.create_connection(listener.getsockname())
            receiver, peer = listener.accept()
            if peer != sender.getsockname():
                raise RuntimeError("unexpected loopback peer")
        with sender, receiver:
            sender.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            viewer = subprocess.Popen([args.app/"Contents/MacOS/Harbor", "agent-video",
                                       "--verify-pattern"], stdin=receiver,
                                      env={**os.environ, "HARBOR_VIDEO_TARGET_FPS": str(args.fps)})
            receiver.close()
            try:
                subprocess.run([agent, "-source", "pattern", "-fps", str(args.fps),
                                "-seconds", str(args.seconds), "-version", str(args.version),
                                "-height", str(args.height or 0), "-resize-at", str(args.resize_at)],
                               stdout=sender, check=True,
                               timeout=args.seconds+15)
                sender.close()
                if viewer.wait(timeout=6):
                    raise RuntimeError("viewer failed")
            finally:
                if viewer.poll() is None:
                    viewer.kill()
                    viewer.wait()


if __name__ == "__main__":
    main()
