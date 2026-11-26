"""A late shell-history write must not turn a valid PNG into a blocked scene."""
import errno
import importlib.util
import os
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import zlib

sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location('capture', Path(__file__).resolve().parents[1] / 'capture.py')
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


def png():
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1400, 900, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress((b'\0' + b'\0' * (1400 * 3)) * 900)) + chunk(b'IEND', b''))


class CleanupTests(unittest.TestCase):
    def test_late_history_write_preserves_captured_result_and_removes_directory(self):
        original = os.rmdir
        raced = []
        def rmdir(path, *args, **kwargs):
            directory = Path(path)
            if not raced and directory.name.startswith('hb-shot-'):
                raced.append(directory)
                (directory / '.zsh_history').write_text('isolated capture history\n')
            return original(path, *args, **kwargs)
        with tempfile.TemporaryDirectory() as outer:
            output = Path(outer) / 'macos/SM-01.png'
            output.parent.mkdir()
            image = png()
            def render(_, destination, data):
                destination.write_bytes(image)
                return {}
            with patch.object(os, 'rmdir', side_effect=rmdir):
                result = capture.capture_one(1, output, render)
            self.assertEqual(result['status'], 'captured')
            self.assertEqual(output.read_bytes(), image)
            self.assertTrue(raced)
            self.assertFalse(raced[0].exists())

    def test_permission_failure_is_reported_instead_of_accepted(self):
        original = os.rmdir
        directories = []
        def rmdir(path, *args, **kwargs):
            if Path(path).name.startswith('hb-shot-'):
                directories.append(Path(path))
                raise PermissionError(errno.EACCES, 'capture cleanup denied', str(path))
            return original(path, *args, **kwargs)
        with tempfile.TemporaryDirectory() as outer:
            output = Path(outer) / 'macos/SM-01.png'
            output.parent.mkdir()
            def render(_, destination, data):
                destination.write_bytes(png())
                return {}
            try:
                with patch.object(os, 'rmdir', side_effect=rmdir):
                    result = capture.capture_one(1, output, render)
                self.assertEqual(result['status'], 'blocked')
                self.assertIn('capture cleanup denied', result['reason'])
                self.assertFalse(output.exists())
            finally:
                for directory in directories:
                    if directory.exists(): shutil.rmtree(directory)


if __name__ == '__main__':
    unittest.main()
