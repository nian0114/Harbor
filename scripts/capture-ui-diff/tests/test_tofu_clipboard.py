"""TOFU copy evidence belongs to the visible copy control's native window."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('clipboard_test',Path(__file__).resolve().parents[1]/'clipboard_extras.py')
clipboard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(clipboard)


class TofuClipboardTests(unittest.TestCase):
    def test_background_fingerprint_is_not_the_modal_copy_value(self):
        fields = [{'text':'SHA256:background','window':1}, {'text':'SHA256:actual','window':2}]
        self.assertEqual(clipboard.actual_tofu_fingerprint(fields,[{'window':2}]),'SHA256:actual')

    def test_duplicate_labels_for_the_same_value_are_unambiguous(self):
        field = {'text':'SHA256:actual','window':2}
        self.assertEqual(clipboard.actual_tofu_fingerprint([field,dict(field)],[{'window':2}]),'SHA256:actual')

    def test_two_distinct_fingerprints_in_the_copy_window_are_rejected(self):
        fields = [{'text':'SHA256:first','window':2},{'text':'SHA256:second','window':2}]
        with self.assertRaisesRegex(RuntimeError,'Cannot identify'):
            clipboard.actual_tofu_fingerprint(fields,[{'window':2}])

    def test_missing_copy_control_is_not_accepted(self):
        with self.assertRaisesRegex(RuntimeError,'not visible'):
            clipboard.actual_tofu_fingerprint([{'text':'SHA256:value','window':1}],[])


if __name__ == '__main__':
    unittest.main()
