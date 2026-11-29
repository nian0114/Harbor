"""Capture acceptance must require real faint cells and rendered colours."""
import copy
import importlib.util
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('native_faint', Path(__file__).resolve().parents[1] / 'native.py')
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)


class TerminalFaintTests(unittest.TestCase):
    def style(self, light=False):
        fg, bg, rendered = (([28,35,51], [247,249,251], [126.55,131.3,141]) if light else
                            ([219,228,245], [10,15,30], [124.95,132.15,148.25]))
        rgba = lambda values: [v/255 for v in values]+[1]
        return {'dimCells':11, 'defaultForeground':rgba(fg), 'semanticDim':rgba([139,150,173]),
                'renderedRuns':[{'text':'VTSTYLE dim','foreground':rgba(rendered),'background':rgba(bg)}]}

    def test_real_faint_passes_on_dark_and_light_without_requiring_semantic_token_equality(self):
        for light in (False,True):
            with self.subTest(light=light):
                style = self.style(light)
                self.assertNotEqual(style['renderedRuns'][0]['foreground'],style['semanticDim'])
                self.assertEqual(native.verify_live_ansi_faint(style)['status'],'passed')

    def test_missing_core_attribute_fails_even_when_the_rendered_colour_matches(self):
        style = self.style(); style['dimCells'] = 0
        with self.assertRaisesRegex(RuntimeError,'no Core DIM'):
            native.verify_live_ansi_faint(style)

    def test_unmodified_or_darkened_light_foreground_fails(self):
        for foreground in ([28/255,35/255,51/255], [15.4/255,19.25/255,28.05/255]):
            style = self.style(True); style['renderedRuns'][0]['foreground'] = foreground+[1]
            with self.assertRaisesRegex(RuntimeError,'contrast'):
                native.verify_live_ansi_faint(style)

    def test_a_declared_token_without_a_visible_fixture_fails(self):
        style = copy.deepcopy(self.style()); style['renderedRuns'] = []
        with self.assertRaisesRegex(RuntimeError,'not visible'):
            native.verify_live_ansi_faint(style)


if __name__ == '__main__':
    unittest.main()
