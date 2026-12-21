import runpy
import unittest
from pathlib import Path


benchmark = runpy.run_path(str(Path(__file__).parents[1] / 'benchmark-macos.py'))
verify = benchmark['cat_bytes_verified']


class CatByteTests(unittest.TestCase):
    def test_timing_requires_presented_frame_after_marker(self):
        check = benchmark['cat_timing_passed']
        screens = [dict(phase=p, displayID=2, windowOverlapFraction=1, modeHz=60)
                   for p in ('cat-start', 'cat-end')]
        sample = dict(exitCode=0, catBytesVerified=True, expectedDisplayID=2, catSeconds=1.9,
                      catOccluded=False, catDisplayChanged=False,
                      screenSamples=screens, catPresentation=dict(presentations=114))
        self.assertFalse(check(sample))
        self.assertFalse(check(dict(sample, catPresentedSeconds=1.8)))
        self.assertTrue(check(dict(sample, catPresentedSeconds=2)))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2, catOccluded=True)))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2, catDisplayChanged=True)))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2.01)))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2, expectedDisplayID=3)))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2, screenSamples=screens[:1])))
        self.assertFalse(check(dict(sample, catPresentedSeconds=2, catPresentation={})))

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
