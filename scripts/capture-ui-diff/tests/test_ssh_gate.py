"""Holding bytes must expose real handshake state and release/close cleanly."""
import importlib.util
from pathlib import Path
import socket
import threading
import unittest

spec = importlib.util.spec_from_file_location('ssh_fixtures', Path(__file__).resolve().parents[1]/'fixtures.py')
fixtures = importlib.util.module_from_spec(spec);spec.loader.exec_module(fixtures)


class SSHGateTests(unittest.TestCase):
    def test_hold_release_transports_original_bytes_and_close_unblocks_waiters(self):
        with socket.socket() as listener:
            listener.bind(('127.0.0.1',0));listener.listen()
            def serve():
                with listener.accept()[0] as upstream:
                    upstream.sendall(b'SSH-2.0-real-fixture\r\n')
                    upstream.settimeout(2)
                    try:upstream.recv(64)
                    except OSError:pass
            thread=threading.Thread(target=serve);thread.start()
            gate=fixtures.Gate(listener.getsockname()[1],hold=True)
            try:
                with socket.create_connection(('127.0.0.1',gate.port),timeout=2) as client:
                    client.settimeout(.1)
                    with self.assertRaises(socket.timeout):client.recv(64)
                    gate.release();client.settimeout(2)
                    self.assertEqual(client.recv(64),b'SSH-2.0-real-fixture\r\n')
                    client.sendall(b'done')
            finally:gate.close();thread.join(timeout=3)
            self.assertFalse(thread.is_alive())
        with socket.socket() as listener:
            listener.bind(('127.0.0.1',0));listener.listen()
            gate=fixtures.Gate(listener.getsockname()[1],hold=True)
            try:
                with socket.create_connection(('127.0.0.1',gate.port),timeout=2) as client:
                    with listener.accept()[0]:
                        gate.close();client.settimeout(2)
                        self.assertEqual(client.recv(64),b'')
            finally:gate.close()


if __name__ == '__main__':unittest.main()
