"""The SM-80 canvas must contain an actual narrow window without width scaling."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
try:
    from PIL import Image
except ImportError:
    Image = None
spec = importlib.util.spec_from_file_location('capture_narrow', Path(__file__).resolve().parents[1] / 'capture.py')
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


@unittest.skipIf(Image is None, 'Pillow is needed for the narrow-window compositor')
class NarrowCaptureTests(unittest.TestCase):
    def test_native_and_retina_windows_remain_nine_hundred_points_wide(self):
        for scale in (1, 2):
            with self.subTest(scale=scale), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'narrow.png'
                Image.new('RGB', (900*scale, 900*scale), 'red').save(path)
                capture.compose_narrow_mac_capture(path)
                with Image.open(path) as result:
                    self.assertEqual(result.size, (1400, 900))
                    self.assertEqual(result.getpixel((249, 450)), (237, 241, 244))
                    self.assertEqual(result.getpixel((250, 450)), (255, 0, 0))
                    self.assertEqual(result.getpixel((1149, 450)), (255, 0, 0))
                    self.assertEqual(result.getpixel((1150, 450)), (237, 241, 244))

    def test_a_window_that_refuses_to_shrink_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'too-wide.png'
            Image.new('RGB', (1012, 900), 'red').save(path)
            with self.assertRaises(capture.Blocked):
                capture.compose_narrow_mac_capture(path)


if __name__ == '__main__':
    unittest.main()
