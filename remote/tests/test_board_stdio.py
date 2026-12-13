import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import harbor_board as board


class BoardStdioTests(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(home.cleanup)
        self.command = [sys.executable, "-I", board.__file__]
        self.bridge = subprocess.Popen(self.command + ["--stdio"], env=dict(os.environ, HOME=home.name),
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self.stop)
        ready = json.loads(board.read_frame(self.bridge.stdout.fileno()))
        self.assertEqual(ready["version"], 1)
        self.path = Path(ready["socket"])
        self.assertEqual(self.path.parent.parent, Path(home.name))
        self.assertEqual(self.path.parent.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)

    def stop(self):
        self.bridge.stdin.close()
        try:
            self.bridge.wait(timeout=3)
        finally:
            if self.bridge.poll() is None:
                self.bridge.kill()
                self.bridge.wait()
            self.bridge.stdout.close()

    def test_cli(self):
        for operation in ("hello", "pending", "post", "ack"):
            command = self.command + ["--socket", str(self.path), operation]
            expected = {"version": 1, "operation": operation}
            if operation == "ack":
                expected["id"] = str(uuid.uuid4())
                command.append(expected["id"])
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as client:
                if operation == "post":
                    expected["post"] = {"summary": "hello"}
                    client.stdin.write(json.dumps(expected["post"]).encode())
                    client.stdin.close()
                self.assertEqual(json.loads(board.read_frame(self.bridge.stdout.fileno())), expected)
                reply = board.frame(b'{"ok":true}')
                for part in (reply[:2], reply[2:6], reply[6:]):
                    self.bridge.stdin.write(part)
                    self.bridge.stdin.flush()
                self.assertEqual(client.wait(timeout=3), 0)
                self.assertEqual(json.loads(client.stdout.read()), {"ok": True})
        self.bridge.stdin.close()
        self.assertEqual(self.bridge.wait(timeout=3), 0)
        self.assertFalse(self.path.parent.exists())

    def test_disconnect_during_partial_request(self):
        with socket.socket(socket.AF_UNIX) as client:
            client.connect(str(self.path))
            client.sendall(board.frame(b"partial")[:-1])
            # Let the bridge enter the payload read before ending the SSH stream.
            time.sleep(0.1)
            self.bridge.stdin.close()
            self.assertEqual(self.bridge.wait(timeout=2), 0)
            self.assertFalse(self.path.parent.exists())
            self.assertEqual(self.bridge.stdout.read(), b"")

    def test_invalid_frames_never_reach_mac(self):
        for length in (0, board.LIMIT+1, 8):
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(2)
                client.connect(str(self.path))
                client.sendall(struct.pack("!I", length))
                client.shutdown(socket.SHUT_WR)
                self.assertEqual(client.recv(1), b"")
        self.bridge.stdin.close()
        self.assertEqual(self.bridge.wait(timeout=3), 0)
        self.assertEqual(self.bridge.stdout.read(), b"")


if __name__ == "__main__":
    unittest.main()
