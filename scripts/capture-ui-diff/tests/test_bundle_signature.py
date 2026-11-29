import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec=importlib.util.spec_from_file_location('capture_signature',Path(__file__).resolve().parents[1]/'capture.py')
capture=importlib.util.module_from_spec(spec);spec.loader.exec_module(capture)


class BundleSignatureTests(unittest.TestCase):
    def test_bundle_must_pass_complete_signature_verification(self):
        with patch.object(capture,'run') as run:
            capture.verify_mac_bundle_signature(Path('/tmp/Harbor.app'),{})
            run.assert_called_once_with(['/usr/bin/codesign','--verify','--deep','--strict','/tmp/Harbor.app'],{})
        with patch.object(capture,'run',side_effect=capture.Blocked('resources not sealed')):
            with self.assertRaisesRegex(capture.Blocked,'re-sign the complete bundle'):
                capture.verify_mac_bundle_signature(Path('/tmp/Harbor.app'),{})

    def test_raw_executable_mode_does_not_require_a_bundle(self):
        with patch.object(capture,'run') as run:
            capture.verify_mac_bundle_signature(Path('/tmp/build'),{})
            run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
