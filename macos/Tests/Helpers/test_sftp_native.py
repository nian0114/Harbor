"""Exercise the native helper against OpenSSH's local SFTP subsystem."""
import json
import os
import pwd
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = (Path(__file__).parents[2] / "Sources/Harbor/SftpNative.swift").read_text().split('##"""\n')[1].split('\n"""##')[0]
SERVER = next((p for p in ["/usr/libexec/sftp-server", "/usr/lib/openssh/sftp-server",
                           "/usr/libexec/openssh/sftp-server"] if Path(p).exists()), None)


class NativeTransfer(unittest.TestCase):
    openssh = False

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = dict(os.environ)
        self.env["PATH"] = f"{self.root}:/opt/homebrew/opt/coreutils/libexec/gnubin:/opt/homebrew/opt/findutils/libexec/gnubin:/opt/homebrew/bin:" + self.env["PATH"]
        if subprocess.call(["bash", "-c", "(( BASH_VERSINFO[0] >= 4 )) && stat -c %s / >/dev/null"],
                           env=self.env) != 0:
            self.skipTest("requires Bash 4 and GNU stat")
        wrapper = self.root / "sftp"
        # Substitute the transport only. Keep OpenSSH's batch parsing and real SFTP I/O.
        if self.openssh:
            try:
                pwd.getpwuid(os.getuid())
            except KeyError:
                self.skipTest("OpenSSH requires a local user record")
            wrapper.write_text(f'#!/bin/sh\nwhile [ "$1" != -b ]; do shift; done\nexec {shutil.which("sftp")} -D {SERVER} -b "$2" local\n')
        else:
            wrapper.write_text("""#!/usr/bin/env python3
import os, shlex, shutil, sys
assert "-oStrictHostKeyChecking=yes" in sys.argv
assert "-oIdentityAgent=none" in sys.argv
with open(sys.argv[sys.argv.index("-b")+1]) as batch:
    for line in batch:
        args = shlex.split(line)
        if args[0] == "put":
            (shutil.copytree if "R" in args[1] else shutil.copy2)(*args[2:])
            if os.getenv("CORRUPT"):
                with open(args[3], "ab") as f:
                    f.write(b"!")
        else:
            assert args[0] == "mkdir"
            os.mkdir(args[1])
""")
        wrapper.chmod(0o700)
        self.src = self.root / "source file"
        self.dst = self.root / "target file"

    def launch(self, role):
        p = subprocess.Popen(["bash", "-c", SCRIPT], env=self.env, text=True,
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        def cleanup():
            p.stdin.close()
            p.wait(timeout=5)
            p.stdout.close()
        self.addCleanup(cleanup)
        p.stdin.write(f"{role}\n{self.src}\n{self.dst}\n{'a'*64}\n0\n{int(self.src.is_dir())}\n")
        if role == "send":
            p.stdin.write("localhost\ntest\n22\nunused\n")
        p.stdin.flush()
        return p

    def transfer(self):
        receiver = self.launch("receive")
        self.assertEqual(json.loads(receiver.stdout.readline())["type"], "native_ready")
        sender = self.launch("send")
        for p in (sender, receiver):
            self.assertEqual(p.wait(timeout=10), 0)
            self.assertEqual(json.loads(p.stdout.readlines()[-1])["type"], "native_done")
        self.assertFalse(list(self.root.glob(".harbor-*")))

    def test_file(self):
        self.src.write_bytes(os.urandom(12345))
        self.dst.write_bytes(b"old")
        self.transfer()
        self.assertEqual(self.src.read_bytes(), self.dst.read_bytes())

    def test_cancel(self):
        receiver = self.launch("receive")
        self.assertEqual(json.loads(receiver.stdout.readline())["type"], "native_ready")
        receiver.stdin.write('{"cancel":true}\n')
        receiver.stdin.flush()
        self.assertNotEqual(receiver.wait(timeout=5), 0)
        self.assertFalse(list(self.root.glob(".harbor-*")))

    def test_checksum_failure(self):
        if self.openssh:
            self.skipTest("requires simulated corruption")
        self.src.write_bytes(b"new")
        self.dst.write_bytes(b"old")
        self.env["CORRUPT"] = "1"
        receiver = self.launch("receive")
        self.assertEqual(json.loads(receiver.stdout.readline())["type"], "native_ready")
        self.assertEqual(self.launch("send").wait(timeout=10), 0)
        self.assertNotEqual(receiver.wait(timeout=10), 0)
        self.assertEqual(json.loads(receiver.stdout.readlines()[-1])["code"], "checksum_mismatch")
        self.assertEqual(self.dst.read_bytes(), b"old")

    def test_directory(self):
        if subprocess.call(["find", ".", "-maxdepth", "0", "-printf", ""], env=self.env) != 0:
            self.skipTest("requires GNU find")
        self.src.mkdir()
        (self.src / "empty").mkdir()
        (self.src / "nested").write_bytes(b"hello")
        self.transfer()
        self.assertEqual((self.dst / "nested").read_bytes(), b"hello")
        self.assertTrue((self.dst / "empty").is_dir())


@unittest.skipUnless(SERVER and shutil.which("sftp"), "requires OpenSSH")
class OpenSSHTransfer(NativeTransfer):
    openssh = True


if __name__ == "__main__":
    unittest.main()
