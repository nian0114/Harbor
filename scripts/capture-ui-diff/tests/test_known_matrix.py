"""The new published scene IDs cannot alias old supplemental recipes."""
import importlib.util
from pathlib import Path
import tempfile
import sys
import unittest

HERE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(HERE))
spec=importlib.util.spec_from_file_location('known_capture',HERE/'capture.py')
capture=importlib.util.module_from_spec(spec);spec.loader.exec_module(capture)

class KnownMatrixTests(unittest.TestCase):
    def matrix(self, count, skip=None):
        return '## 截图矩阵表\n'+'\n'.join(f'| SM-{n:02d} Scene | Trigger | 1400×900 | Default | prototype/app.js |' for n in range(1,count+1) if n!=skip)
    def test_old_and_extended_matrices_are_valid_but_holes_are_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/'baseline.md'
            for count in [135,159,191]:
                path.write_text(self.matrix(count));self.assertEqual(len(capture.read_matrix(path)),count)
            path.write_text(self.matrix(159,138))
            with self.assertRaises(ValueError):capture.read_matrix(path)
    def test_mac_cannot_capture_a_linux_only_known_scene(self):
        for number in range(136,192):
            reason=capture.app_blocker(number,'macos')
            self.assertEqual(reason is None,number%2==0)
