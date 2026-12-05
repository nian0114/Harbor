"""The capture gate must accept current roles and reject retired metrics."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('native_vault_metrics', Path(__file__).resolve().parents[1] / 'native.py')
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)


class VaultMetricsTests(unittest.TestCase):
    def telemetry(self):
        return {
            'VWrappingLabel': [{'monospace': False, 'fontSize': 12,
                               'minimumLineHeight': 19.1875, 'maximumLineHeight': 19.1875}],
            'VTableCard': [{'class': 'VTableCard', 'masksToBounds': False,
                            'shadowRadius': 1, 'shadowColorAlpha': .05,
                            'shadowOpacity': 1, 'contentClipped': True}],
            'NSTextField': [{'text': 'SHA256:public-fixture', 'fontSize': 12.5,
                             'monospace': True, 'textColor': '#1c2333'}],
        }

    def verify(self, rows):
        def dev(command):
            self.assertTrue(command.startswith('ui-info class='))
            return json.dumps(rows.get(command.partition('class=')[2], []))
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            result = native.verify_mac_vault_components(38, dev, out=out)
            saved = json.loads((out / 'SM-38-components.json').read_text())
            self.assertEqual(saved['cards'], rows['VTableCard'])
            return result

    def test_current_classic_metrics_survive_the_real_component_gate(self):
        self.assertEqual(self.verify(self.telemetry()), {
            'shared_component_colors_text_metrics_and_unclipped_shadows': 'passed'})

    def test_retired_or_proportional_fingerprint_is_not_accepted(self):
        for change in [{'fontSize': 13}, {'monospace': False}]:
            rows = self.telemetry()
            rows['NSTextField'][0].update(change)
            with self.assertRaisesRegex(RuntimeError, '12.5pt/text mono'):
                self.verify(rows)

    def test_retired_shadow_and_missing_content_clip_are_still_rejected(self):
        for change in [{'shadowRadius': 2}, {'masksToBounds': True}, {'contentClipped': False}]:
            rows = self.telemetry()
            rows['VTableCard'][0].update(change)
            with self.assertRaises(RuntimeError):
                self.verify(rows)

    def test_computed_css_height_cannot_replace_the_used_layout_stride(self):
        rows = self.telemetry()
        rows['VWrappingLabel'][0].update(minimumLineHeight=19.2, maximumLineHeight=19.2)
        with self.assertRaisesRegex(RuntimeError, 'explicit line height'):
            self.verify(rows)


if __name__ == '__main__':
    unittest.main()
