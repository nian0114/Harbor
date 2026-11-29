"""Undo acceptance follows the restored file, not the number of visible rows."""
import importlib.util
from pathlib import Path
import unittest

spec=importlib.util.spec_from_file_location('native_undo',Path(__file__).resolve().parents[1]/'native.py')
native=importlib.util.module_from_spec(spec);spec.loader.exec_module(native)


class UndoFileIdentityTests(unittest.TestCase):
    def test_restored_file_passes_with_parent_and_other_rows(self):
        entries=[{'path':'/fixture','directory':True},
                 {'path':'/fixture/left/notes.md','directory':False},
                 {'path':'/fixture/left/other.txt','directory':False}]
        self.assertTrue(native.sftp_file_visible(entries,Path('/fixture/left/notes.md')))

    def test_same_name_at_another_path_does_not_pass(self):
        self.assertFalse(native.sftp_file_visible([{'path':'/other/notes.md','directory':False}],'/fixture/left/notes.md'))

    def test_directory_or_missing_entry_does_not_pass(self):
        self.assertFalse(native.sftp_file_visible([{'path':'/fixture/left/notes.md','directory':True}],'/fixture/left/notes.md'))
        self.assertFalse(native.sftp_file_visible([],'/fixture/left/notes.md'))


if __name__ == '__main__':
    unittest.main()
