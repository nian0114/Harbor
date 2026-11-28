"""Window-only capture must preserve isolation and the AppKit coordinate system."""
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
try:
    from PIL import Image
except ImportError:
    Image = None

spec = importlib.util.spec_from_file_location('capture_panel', Path(__file__).resolve().parents[1] / 'capture.py')
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


@unittest.skipIf(Image is None, 'Pillow is needed for the optional desktop window compositor')
class NativePanelCaptureTests(unittest.TestCase):
    windows = [
        {'class': 'MainWindow', 'visible': True, 'number': 11, 'frame': '{{100, 200}, {100, 80}}'},
        {'class': 'NSSavePanel', 'visible': True, 'number': 22, 'frame': '{{120, 230}, {20, 10}}'},
        {'class': 'NSStatusBarWindow', 'visible': True, 'number': 33, 'frame': '{{100, 200}, {100, 80}}'},
    ]

    def dev(self, command):
        self.assertEqual(command, 'ui-windows')
        return json.dumps(self.windows)

    def test_only_app_main_and_panel_ids_are_captured_and_y_is_inverted(self):
        seen = []
        def screenshot(args, env):
            self.assertEqual(args[:4], ['/usr/sbin/screencapture', '-x', '-o', '-l'])
            seen.append(int(args[4]))
            size, color = ((200, 160), 'red') if args[4] == '11' else ((40, 20), 'blue')
            Image.new('RGB', size, color).save(args[5])
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'shot.png'
            with patch.object(capture, 'run', side_effect=screenshot):
                capture.capture_native_panel_from_desktop(self.dev, output, {})
            with Image.open(output) as result:
                self.assertEqual(result.size, (100, 80))
                self.assertEqual(result.getpixel((25, 45)), (0, 0, 255, 255))
                self.assertEqual(result.getpixel((25, 35)), (255, 0, 0, 255))
        self.assertEqual(seen, [11, 22])

    def test_remote_panel_family_image_is_already_in_the_main_window_frame(self):
        def screenshot(args, env):
            image = Image.new('RGB', (100, 80), 'green' if args[4] == '22' else 'red')
            image.save(args[5])
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'shot.png'
            with patch.object(capture, 'run', side_effect=screenshot):
                capture.capture_native_panel_from_desktop(self.dev, output, {})
            with Image.open(output) as result:
                self.assertEqual(result.getpixel((0, 0)), (0, 128, 0, 255))

    def test_permission_denial_is_propagated_without_a_full_display_fallback(self):
        def denied(args, env):
            self.assertIn('-l', args)
            self.assertNotIn('-R', args)
            raise capture.Blocked('screen capture denied')
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'shot.png'
            with patch.object(capture, 'run', side_effect=denied):
                with self.assertRaisesRegex(capture.Blocked, 'denied'):
                    capture.capture_native_panel_from_desktop(self.dev, output, {})
            self.assertFalse(output.exists())

    def test_native_menu_uses_only_the_apps_reported_popup_window(self):
        windows = [*self.windows, {'class':'NSPopupMenuWindow','visible':True,'number':44,
                                  'frame':'{{120,230},{20,10}}'}]
        seen = []
        def screenshot(args, env):
            seen.append(int(args[4]))
            Image.new('RGB', (100,80) if args[4]=='11' else (20,10),
                      'red' if args[4]=='11' else 'blue').save(args[5])
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)/'menu.png'
            with patch.object(capture, 'run', side_effect=screenshot):
                capture.capture_native_menu_from_desktop(lambda _: json.dumps(windows), output, {})
            with Image.open(output) as image:
                self.assertEqual(image.size, (100,80))
                self.assertEqual(image.getpixel((25,45)), (0,0,255,255))
        self.assertEqual(seen, [11,44])


@unittest.skipIf(Image is None, 'Pillow is needed for desktop color captures')
class NativeColorCaptureTests(unittest.TestCase):
    def test_main_window_only_retains_original_pixels_and_profile(self):
        from PIL import ImageCms
        profile = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
        calls = []
        def screenshot(args, env):
            calls.append(args)
            # An attached IME child expands the captured family unless -a is set.
            size = (200,160) if '-a' in args else (203,160)
            Image.new('RGB', size, (34, 41, 57)).save(args[-1], icc_profile=profile)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'native.png'
            dev = lambda _: json.dumps(NativePanelCaptureTests.windows)
            with patch.object(capture, 'run', side_effect=screenshot):
                window = capture.capture_native_window_from_desktop(dev, output, {})
            self.assertEqual(window['number'], 11)
            self.assertEqual(calls[0][calls[0].index('-l')+1], '11')
            self.assertIn('-a',calls[0])
            self.assertEqual(len(calls), 1)
            with Image.open(output) as image:
                self.assertEqual(image.size, (200, 160))
                self.assertEqual(image.getpixel((80, 60)), (34, 41, 57))
                self.assertEqual(image.info['icc_profile'], profile)

    def test_invalid_window_id_never_reaches_system_capture(self):
        with tempfile.TemporaryDirectory() as directory:
            dev = lambda _: json.dumps([{'class':'MainWindow','visible':True,'number':-1,'frame':'{{0,0},{10,10}}'}])
            with patch.object(capture, 'run') as run:
                with self.assertRaisesRegex(capture.Blocked, 'Invalid Harbor main window number'):
                    capture.capture_native_window_from_desktop(dev, Path(directory) / 'native.png', {})
                run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
