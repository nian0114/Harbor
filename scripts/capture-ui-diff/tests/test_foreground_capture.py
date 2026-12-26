"""A successful activation command is insufficient evidence of real focus."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock,patch

spec = importlib.util.spec_from_file_location('capture_focus',Path(__file__).resolve().parents[1]/'capture.py')
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


class ForegroundCaptureTests(unittest.TestCase):
    def test_isolated_mac_launch_uses_the_prototype_language(self):
        class LaunchObserved(Exception):
            pass

        with tempfile.TemporaryDirectory() as directory:
            data = Path(directory)
            binary = data / 'Harbor.app/Contents/MacOS/Harbor'

            def observe(command, **kwargs):
                self.assertEqual(kwargs['env']['HARBOR_DATA_DIR'], str(data))
                self.assertTrue((data / 'language').is_file())
                self.assertEqual((data / 'language').read_text().strip(), 'zh_CN')
                raise LaunchObserved

            with patch.dict(sys.modules, {'native': Mock()}), \
                    patch.object(capture, 'verify_mac_bundle_signature'), \
                    patch.object(capture.subprocess, 'Popen', side_effect=observe):
                for foreground in (True, False):
                    with self.subTest(foreground=foreground), self.assertRaises(LaunchObserved):
                        (data / 'language').unlink(missing_ok=True)
                        capture.capture_mac(81, binary, data, data / 'shot.png', foreground)

    def test_already_active_key_window_needs_no_external_activation(self):
        activate = Mock()
        with patch.object(capture,'run') as run:
            capture.ensure_mac_foreground(Path('/unused'),lambda:{'appActive':True,'keyWindow':True},activate,{})
            run.assert_not_called();activate.assert_not_called()

    def test_retries_exact_bundle_until_app_and_window_are_both_active(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle=Path(directory)/'Harbor.app';bundle.mkdir()
            read=Mock(side_effect=[{'appActive':True,'keyWindow':False},{'appActive':True,'keyWindow':True}])
            activate=Mock()
            with patch.object(capture,'run') as run,patch.object(capture.time,'sleep'):
                capture.ensure_mac_foreground(bundle,read,activate,{})
                run.assert_called_once_with(['/usr/bin/open','-a',str(bundle)],{})
                activate.assert_called_once()

    def test_command_success_cannot_substitute_for_actual_app_activation(self):
        read=Mock(return_value={'appActive':False,'keyWindow':True})
        with patch.object(capture,'run'),patch.object(capture.time,'sleep'):
            with self.assertRaisesRegex(capture.Blocked,'actual active/key'):
                capture.ensure_mac_foreground(Path('/unused'),read,lambda:None,{})
        self.assertEqual(read.call_count,12)


if __name__ == '__main__':
    unittest.main()
