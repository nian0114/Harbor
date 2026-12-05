"""Scene evidence and opt-in component verification are independent results."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import capture
from workspace_extras import finalize_workspace_frame

try:
    from PIL import Image, ImageCms
except ImportError:
    Image = None


@unittest.skipIf(Image is None, 'Pillow is required for temporary PNG transport fixtures')
class CaptureVerificationScopeTests(unittest.TestCase):
    def test_default_capture_retains_scene_png_without_running_mutating_component_checks(self):
        def dev(_):
            raise AssertionError('No extra UI action is needed after the scene frame')
        dev.after_capture = Mock(side_effect=RuntimeError('one-pixel style mismatch'))

        def render(_, destination, data):
            Image.new('RGB', (1400, 900), 'white').save(destination)
            return {'verification': capture.complete_mac_capture(dev)}

        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'SM-N-009.png'
            result = capture.capture_one(97, output, render)
            self.assertEqual(result['status'], 'captured')
            self.assertEqual(result['verification']['status'], 'not_run')
            self.assertEqual(result['verification']['reason'], 'component_checks_not_requested')
            self.assertTrue(output.is_file())
        dev.after_capture.assert_not_called()

    def test_explicit_component_batch_keeps_strict_failure_and_success_results(self):
        def dev(_):
            raise AssertionError('Only the explicitly selected verifier is used')
        dev.finalize_capture = Mock(return_value={})
        dev.after_capture = Mock(side_effect=RuntimeError('one-pixel style mismatch'))

        def render(_, destination, data):
            Image.new('RGB', (1400, 900), 'white').save(destination)
            return {'verification': capture.complete_mac_capture(dev, verify_components=True)}

        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'SM-N-009.png'
            result = capture.capture_one(97, output, render)
            self.assertEqual(result['status'], 'blocked')
            self.assertIn('one-pixel style mismatch', result['reason'])
            self.assertFalse(output.exists())
        dev.finalize_capture.assert_called_once()
        dev.after_capture.assert_called_once()
        dev.after_capture = Mock(return_value={'selected_behavior': 'passed'})
        self.assertEqual(capture.complete_mac_capture(dev, verify_components=True),
                         {'status': 'passed', 'selected_behavior': 'passed'})

    def test_real_transition_finalizer_publishes_early_frame_without_component_checks(self):
        profile = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
        for size in ((1400, 900), (2800, 1800)):
            with self.subTest(size=size), tempfile.TemporaryDirectory() as directory:
                early, output = Path(directory) / 'early.png', Path(directory) / 'main.png'
                Image.new('RGB', size, 'blue').save(early, icc_profile=profile)
                Image.new('RGB', (1400, 900), 'red').save(output)

                def dev(_):
                    raise AssertionError('Frame finalization must not navigate the scene')
                dev.after_capture = Mock(side_effect=RuntimeError('not requested'))
                dev.finalize_capture = lambda: finalize_workspace_frame(early, output)
                result = capture.complete_mac_capture(dev)
                self.assertEqual(result['status'], 'not_run')
                self.assertTrue(result['transient_frame'])
                with Image.open(output) as image:
                    self.assertEqual(image.size, (1400, 900))
                    self.assertEqual(image.getpixel((700, 450)), (0, 0, 255))
                    self.assertEqual(image.info['icc_profile'], profile)
                dev.after_capture.assert_not_called()

    def test_missing_required_sample_frame_still_blocks_scene_capture(self):
        with tempfile.TemporaryDirectory() as directory:
            missing, output = Path(directory) / 'missing.png', Path(directory) / 'main.png'

            def dev(_):
                raise AssertionError('No UI action expected')
            dev.finalize_capture = lambda: finalize_workspace_frame(missing, output)
            dev.after_capture = Mock()

            def render(_, destination, data):
                Image.new('RGB', (1400, 900), 'white').save(destination)
                return {'verification': capture.complete_mac_capture(dev)}

            result = capture.capture_one(188, output, render)
            self.assertEqual(result['status'], 'blocked')
            self.assertFalse(output.exists())
            dev.after_capture.assert_not_called()


if __name__ == '__main__':
    unittest.main()
