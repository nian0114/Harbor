"""A successful activation command is insufficient evidence of real focus."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock,patch

spec = importlib.util.spec_from_file_location('capture_focus',Path(__file__).resolve().parents[1]/'capture.py')
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


class ForegroundCaptureTests(unittest.TestCase):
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
