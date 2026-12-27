"""Known Hosts import scenes must work without an SSH daemon or account lookup."""
import base64
import hashlib
from datetime import datetime
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from known_extras import prepare_known_scene


class KnownFixtureTests(unittest.TestCase):
    def test_public_fixture_is_a_valid_p256_point_with_a_stable_fingerprint(self):
        public = (HERE / 'fixtures/known-hosts-ecdsa.pub').read_text()
        kind, encoded, _ = public.split()
        self.assertEqual(kind, 'ecdsa-sha2-nistp256')
        wire = base64.b64decode(encoded, validate=True)
        fields, offset = [], 0
        while offset < len(wire):
            length, = struct.unpack('>I', wire[offset:offset+4])
            offset += 4
            fields.append(wire[offset:offset+length])
            offset += length
        self.assertEqual(offset, len(wire))
        self.assertEqual(fields[:2], [b'ecdsa-sha2-nistp256', b'nistp256'])
        self.assertEqual(len(fields), 3)
        self.assertEqual(len(fields[2]), 65)
        self.assertEqual(fields[2][0], 4)
        x, y = int.from_bytes(fields[2][1:33], 'big'), int.from_bytes(fields[2][33:], 'big')
        prime = int('FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF', 16)
        coefficient = int('5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B', 16)
        self.assertTrue(0 < x < prime and 0 < y < prime)
        self.assertEqual((y*y - x*x*x + 3*x - coefficient) % prime, 0)
        fingerprint = base64.b64encode(hashlib.sha256(wire).digest()).decode().rstrip('=')
        self.assertEqual(fingerprint, 'lOZq8ohu58Nuy5PNLVXHbkdOl64Cp9NnJPvq2vRNP6E')

    def test_grid_and_list_import_identical_public_keys_without_subprocesses(self):
        imports = []
        for scene in (136, 140):
            with tempfile.TemporaryDirectory() as directory:
                rows = []
                added = []

                def dev(command):
                    if command == 'known-state':
                        return json.dumps(rows)
                    if command == 'toast-state':
                        return '[]'
                    if command.startswith('setfield '):
                        millis = int(command.split('|added=')[1].removesuffix('#i'))
                        added.append(datetime.fromtimestamp(millis / 1000).isoformat())
                    if command.startswith('known-import '):
                        source = Path(command.removeprefix('known-import '))
                        self.assertTrue(source.is_relative_to(Path(directory)))
                        imports.append(source.read_text())
                        rows.extend({'id': str(index), 'host': line.split()[0]}
                                    for index, line in enumerate(imports[-1].splitlines()))
                    return 'OK'

                with patch('subprocess.run', side_effect=AssertionError('Import scenes must not spawn ssh-keygen')):
                    result = prepare_known_scene(scene, dev, directory)
                    self.assertEqual(dev.after_capture()['known_scene_action'], (scene-136)//2)
                self.assertEqual(len(rows), 4)
                self.assertEqual(added, [date + 'T12:00:00' for date in result['known_hosts_fixture']['dates']])
                self.assertEqual(result['known_hosts_fixture']['transport'], 'local real import parser, no SSH connection')
                self.assertFalse(list(Path(directory).glob('known-ecdsa*')))
        self.assertEqual(imports[0], imports[1])
        self.assertTrue(imports[0].splitlines()[-1].startswith('10.87.102.179 ecdsa-sha2-nistp256 '))


if __name__ == '__main__':
    unittest.main()
