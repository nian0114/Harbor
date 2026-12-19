import runpy
import unittest
from pathlib import Path


verify = runpy.run_path(str(Path(__file__).parents[1] / 'benchmark-macos.py'))['cat_bytes_verified']


class CatByteTests(unittest.TestCase):
    def test_single_copy_is_distinct_from_three_copy_workload(self):
        sample = {'catBytes': 100, 'catBetweenMarkersBytes': 104,
                  'catBetweenMarkersCR': 6, 'catBetweenMarkersLF': 4}
        self.assertTrue(verify(sample, 100, 3, copies=1))
        self.assertFalse(verify(sample, 100, 3))
        self.assertFalse(verify(dict(sample, catBetweenMarkersBytes=103), 100, 3, copies=1))

    def test_three_copies_and_start_separator(self):
        for length in (301, 311, 312):
            sample = {'catBytes': 300, 'catBetweenMarkersBytes': length,
                      'catBetweenMarkersCR': length - 292, 'catBetweenMarkersLF': 10}
            self.assertTrue(verify(sample, 100, 3))
            self.assertFalse(verify(dict(sample, catBetweenMarkersLF=9), 100, 3))
            for delta in (-1, 1):
                sample['catBetweenMarkersBytes'] = length + delta
                self.assertFalse(verify(sample, 100, 3))

    def test_missing_or_inconsistent_evidence(self):
        self.assertFalse(verify({'catBytes': 300}, 100, 3))
        self.assertFalse(verify({'catBytes': 200, 'catBetweenMarkersBytes': 301}, 100, 3))
