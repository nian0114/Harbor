"""A published main PNG can belong to a previous run until collection ends."""
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
try:
    from PIL import Image, ImageCms, ImageDraw
except ImportError:
    Image = None

spec = importlib.util.spec_from_file_location('native_colors', Path(__file__).resolve().parents[1] / 'native.py')
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)


@unittest.skipIf(Image is None, 'Pillow is needed for optional color verification')
class ColorVerificationTests(unittest.TestCase):
    def test_current_capture_is_used_even_if_the_published_png_is_stale(self):
        profile = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
        current = Image.new('RGB', (1400, 900), 'white')
        draw = ImageDraw.Draw(current)
        for x, y, color in [(800,20,'#222939'), (95,15,'#39415a'), (1300,700,'#edf1f4'),
                            (180,700,'#f7f9fb'), (180,82,'#e3e8ee')]:
            draw.rectangle((x-4,y-4,x+4,y+4), fill=color)
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            Image.new('RGB', current.size, 'magenta').save(out / 'SM-01.png')
            class Dev:
                def __call__(self, command):
                    self_test.assertTrue(command.startswith('snapshot-ui '))
                    current.save(command.partition(' ')[2], icc_profile=profile)
                    return 'overlays=0'
                def capture_native_window(self, path):
                    current.save(path, icc_profile=profile)
                    return {'class':'MainWindow','number':42,'frame':'{{0,0},{1400,900}}'}
            self_test = self
            result = native.verify_mac_colors(1, Dev(), out)
            self.assertEqual(result['source_srgb_appkit_and_profile_converted_system_window_colors'], 'passed')
            evidence = json.loads((out / 'SM-01-colors.json').read_text())
            self.assertEqual(len(evidence['samples']), 5)
            self.assertEqual(evidence['samples'][0]['appkit_rgb'], [34, 41, 57])
            with Image.open(out / 'SM-01.png') as old:
                self.assertEqual(old.getpixel((800,20)), (255, 0, 255))


if __name__ == '__main__':
    unittest.main()
