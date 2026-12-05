"""Published scene namespaces must be inventoried without aliasing old recipes."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import capture
import desktop


class MatrixInventoryTests(unittest.TestCase):
    def baseline(self, path, ids):
        path.write_text('## 截图矩阵表\n' + '\n'.join(
            f'| {key} Scene | Trigger | 1400×900 | Default | prototype/app.js |'
            for key in ids), encoding='utf-8')

    def test_sparse_legacy_and_independent_namespaces_keep_all_rows(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'baseline.md'
            ids = ['SM-06', 'SM-160', 'SM-N-006', 'SM-V4-462']
            self.baseline(path, ids)
            self.assertEqual(list(capture.read_matrix(path)), ids)

    def test_duplicate_and_malformed_namespaced_rows_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'baseline.md'
            for ids in [['SM-N-001', 'SM-N-001'], ['SM-V4-invalid']]:
                self.baseline(path, ids)
                with self.assertRaises(ValueError):
                    capture.read_matrix(path)
            path.write_text('No screenshot matrix here')
            with self.assertRaisesRegex(ValueError, 'missing screenshot matrix'):
                capture.read_matrix(path)

    def test_namespaced_scenes_never_alias_a_numeric_recipe(self):
        self.assertEqual(capture.recipe_number('SM-06'), 6)
        self.assertEqual(capture.recipe_number('SM-190'), 190)
        for key in ['SM-N-006', 'SM-V4-006', 'SM-192', 'SM-0006']:
            with self.assertRaisesRegex(capture.Blocked, 'missing_capture_recipe'):
                capture.recipe_number(key)

    def test_runner_uses_selected_baseline_ids_and_rejects_other_commands(self):
        matrix = dict.fromkeys(['SM-160', 'SM-N-006', 'SM-V4-462'])
        ids = list(matrix)
        self.assertEqual(desktop.request_ids({'ids': ids}, matrix), ids)
        self.assertEqual(desktop.request_ids({'ids': []}, matrix), [])
        for job in [[], {'command': 'echo bad'}, {'ids': ids, 'shell': True},
                    {'ids': ['SM-159']}, {'ids': [1]}, {'ids': 'SM-160'}]:
            with self.assertRaises(ValueError):
                desktop.request_ids(job, matrix)

    def test_explicit_phone_scope_is_separate_from_missing_mac_driver(self):
        for viewport in ['Android430×1000', 'Android430×1000；390×844外壳回归']:
            scene = {'baseline_viewport': viewport}
            for target in ['proto', 'macos']:
                result = capture.planned_result('SM-V4-001', target, scene)
                self.assertIn('platform_out_of_scope', result['reason'])
            self.assertIsNone(capture.mac_scope_blocker('SM-72', scene))
        mixed = {'baseline_viewport': '双桌面1400×900；Android430×1000'}
        self.assertIn('missing_capture_recipe', capture.planned_result('SM-V4-001', 'macos', mixed)['reason'])

    def test_repreparing_refreshes_unattempted_scope_without_relabeling_actual_attempts(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output = root / 'baseline.md', root / 'shots'
            baseline.write_text('## 截图矩阵表\n| SM-N-006 Phone | Trigger | Android430×1000 | Default | prototype/app.js |')
            output.mkdir()
            attempted = {'status': 'blocked', 'reason': 'previous actual capture failure',
                         'attempted_at': '2026-12-01T00:00:00Z'}
            (output / 'manifest.json').write_text(json.dumps({
                'baseline_sha256': hashlib.sha256(baseline.read_bytes()).hexdigest(),
                'scenes': {'SM-N-006': {
                    'proto': attempted,
                    'macos': {'status': 'blocked', 'reason': 'missing_capture_recipe: old planner'}}}}))
            argv = ['capture.py', 'all', '--prepare-only', '--baseline', str(baseline), '--out', str(output)]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'):
                self.assertEqual(capture.main(), 1)
            result = json.loads((output / 'manifest.json').read_text())['scenes']['SM-N-006']
            self.assertEqual(result['proto'], attempted)
            self.assertIn('platform_out_of_scope', result['macos']['reason'])

    def test_prepare_only_keeps_existing_evidence_and_never_starts_gui(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output = root / 'baseline.md', root / 'shots'
            ids = ['SM-06', 'SM-N-006', 'SM-V4-462']
            self.baseline(baseline, ids)
            (output / 'proto').mkdir(parents=True)
            image = output / 'proto/SM-06.png'
            image.write_bytes(b'existing evidence must not be rewritten')
            previous = {'status': 'captured', 'path': 'proto/SM-06.png',
                        'artifacts': [{'sha256': hashlib.sha256(image.read_bytes()).hexdigest()}]}
            (output / 'manifest.json').write_text(json.dumps({
                'git_revision': 'previous-build',
                'baseline_sha256': hashlib.sha256(baseline.read_bytes()).hexdigest(),
                'scenes': {'SM-06': {'proto': previous}}}))
            argv = ['capture.py', 'all', '--prepare-only', '--baseline', str(baseline), '--out', str(output)]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'), \
                    patch.object(capture, 'Prototype') as browser, patch.object(capture, 'capture_mac') as app:
                self.assertEqual(capture.main(), 1)
                browser.assert_not_called()
                app.assert_not_called()
            result = json.loads((output / 'manifest.json').read_text())
            self.assertEqual(list(result['scenes']), ids)
            self.assertTrue(result['prepare_only'])
            self.assertEqual(result['scenes']['SM-06']['proto'], dict(previous, git_revision='previous-build'))
            self.assertEqual(hashlib.sha256(image.read_bytes()).hexdigest(), previous['artifacts'][0]['sha256'])
            for key in ids[1:]:
                for target in ['proto', 'macos']:
                    self.assertEqual(result['scenes'][key][target]['status'], 'blocked')
                    self.assertIn('missing_capture_recipe', result['scenes'][key][target]['reason'])

    def test_unmapped_capture_is_blocked_without_launching_either_app(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output = root / 'baseline.md', root / 'shots'
            self.baseline(baseline, ['SM-V4-006'])
            argv = ['capture.py', 'all', '--baseline', str(baseline), '--out', str(output)]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'), \
                    patch.object(capture, 'Prototype') as browser, patch.object(capture, 'capture_mac') as app:
                self.assertEqual(capture.main(), 1)
                browser.assert_not_called()
                app.assert_not_called()
            scenes = json.loads((output / 'manifest.json').read_text())['scenes']
            for target in ['proto', 'macos']:
                self.assertIn('missing_capture_recipe', scenes['SM-V4-006'][target]['reason'])
            self.assertFalse(list(output.rglob('*.png')))


if __name__ == '__main__':
    unittest.main()
