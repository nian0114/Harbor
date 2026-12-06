"""Source-equivalent published scenes retain their IDs and driver provenance."""
import hashlib
import json
import shutil
import subprocess
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import capture

try:
    from PIL import Image
except ImportError:
    Image = None


class SceneBindingTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'Node is needed for actual recipe dispatch')
    def test_shared_reference_opens_page_without_logout(self):
        script = r'''
const fs=require('fs');const recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');
global.palette=()=>{};global.$=()=>({click(){}});
const actions=[];global.A={section:name=>actions.push(name),doLogout:()=>{throw Error('Unrelated Vault wipe');}};
recipe({id:102,mode:'mac',findLines:[],advance:async()=>{}})
 .then(()=>process.stdout.write(JSON.stringify(actions)))
 .catch(e=>{console.error(e);process.exit(1)});
'''
        result=subprocess.run([shutil.which('node'),'-e',script,str(HERE/'prototype.js')],
                              capture_output=True,text=True,check=True,timeout=10)
        self.assertEqual(json.loads(result.stdout),['shared'])

    def test_only_explicit_contracts_can_use_a_shared_driver(self):
        for key, expected in [('SM-N-001', 4), ('SM-N-002', 5), ('SM-N-008', 38),
                              ('SM-N-003', 6), ('SM-N-004', 16), ('SM-N-009', 97), ('SM-N-012', 98),
                              ('SM-N-013', 42), ('SM-N-014', 99), ('SM-N-019', 146),
                              ('SM-N-015', 136), ('SM-N-016', 140), ('SM-N-018', 138), ('SM-N-021', 101), ('SM-N-022', 102),
                              ('SM-N-054', 7), ('SM-N-055', 7), ('SM-N-056', 7),
                              ('SM-N-057', 7), ('SM-N-058', 7), ('SM-N-059', 8),
                              ('SM-N-060', 8), ('SM-N-061', 8), ('SM-N-164', 39), ('SM-N-167', 41), ('SM-N-168', 41),
                              ('SM-N-169', 43), ('SM-N-170', 43), ('SM-N-171', 148), ('SM-N-176', 154),
                              ('SM-N-259', 150), ('SM-N-260', 152), ('SM-N-266', 83), ('SM-N-267', 84),
                              ('SM-N-268', 85), ('SM-N-296', 158)]:
            scene = dict(capture.SCENE_BINDINGS[key])
            self.assertEqual(capture.recipe_number(key, scene, 'macos'), expected)
            result = capture.planned_result(key, 'macos', scene)
            self.assertTrue(result['reason'].startswith('capture_fixture_incomplete:' if key == 'SM-N-060' else 'not_attempted:'))
            self.assertEqual(result['recipe_binding']['driver_scene_id'], f'SM-{expected:02d}')
            for field in ['title', 'trigger', 'baseline_viewport', 'theme']:
                changed = dict(scene, **{field: 'changed contract'})
                self.assertIn('capture_recipe_baseline_mismatch', capture.planned_result(key, 'macos', changed)['reason'])
        self.assertFalse(capture.has_recipe('SM-N-006', {}, 'macos'))

    def test_other_platform_does_not_inherit_a_macos_binding(self):
        key = 'SM-N-008'
        self.assertIn('recipe_platform_unverified', capture.planned_result(key, 'linux', capture.SCENE_BINDINGS[key])['reason'])

    @unittest.skipIf(Image is None, 'Pillow is needed for archived transport fixtures')
    def test_failed_recapture_archives_previous_images_and_verdict_before_replacing_current_state(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);baseline=root/'baseline.md';output=root/'shots';app=root/'Harbor'
            key='SM-N-008';scene=capture.SCENE_BINDINGS[key]
            baseline.write_text('## 截图矩阵表\n| '+' | '.join([
                key+' '+scene['title'],scene['trigger'],scene['baseline_viewport'],scene['theme'],'prototype/app.js'])+' |\n')
            app.write_text('mock executable, never launched');app.chmod(0o700)
            (output/'macos').mkdir(parents=True)
            old=output/'macos'/f'{key}.png';Image.new('RGB',(1400,900),'white').save(old)
            companion=output/'macos'/f'{key}.png.sheet.png';Image.new('RGB',(520,400),'gray').save(companion)
            expected={file.name:hashlib.sha256(file.read_bytes()).hexdigest() for file in [old,companion]}
            previous={'status':'captured','path':f'macos/{key}.png','attempted_at':'2026-12-01T00:00:00Z'}
            (output/'manifest.json').write_text(json.dumps({'baseline_sha256':hashlib.sha256(baseline.read_bytes()).hexdigest(),
                'scenes':{key:{'macos':previous}}}))
            argv=['capture.py','app',key,'--baseline',str(baseline),'--out',str(output),'--app',str(app)]
            with patch.object(sys,'argv',argv),patch.object(capture,'PLATFORM','macos'), \
                    patch.object(capture,'capture_mac',side_effect=capture.Blocked('capture failed after old evidence existed')):
                self.assertEqual(capture.main(),1)
            current=json.loads((output/'manifest.json').read_text())
            self.assertEqual(current['scenes'][key]['macos']['status'],'blocked')
            self.assertFalse(old.exists());self.assertFalse(companion.exists())
            archive=output/current['previous_attempt_archive']
            archived=json.loads((archive/'manifest.json').read_text())
            self.assertEqual(archived['scenes'][key]['macos'],previous)
            for name,sha in expected.items():self.assertEqual(hashlib.sha256((archive/'macos'/name).read_bytes()).hexdigest(),sha)

    @unittest.skipIf(Image is None, 'Pillow is needed for mock transport PNGs')
    def test_explicit_reference_marker_pairs_a_desktop_app_job_and_keeps_default_app_only(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output, app = root/'baseline.md', root/'shots', root/'Harbor'
            key='SM-N-004'; scene=capture.SCENE_BINDINGS[key]
            baseline.write_text('## 截图矩阵表\n| '+' | '.join([
                key+' '+scene['title'],scene['trigger'],scene['baseline_viewport'],scene['theme'],'prototype/app.js'])+' |\n')
            app.write_text('mock executable, never launched');app.chmod(0o700)
            def render(number, destination, **parameters):
                self.assertEqual(number,16)
                self.assertEqual(parameters,{'session_state':'empty'})
                Image.new('RGB',(1400,900),'white').save(destination)
                return {'transport':'mock; not real GUI acceptance'}
            def native(number,binary,data,destination,foreground,**parameters):
                return render(number,destination,**parameters)
            browser=Mock();browser.capture.side_effect=render
            argv=['capture.py','app',key,'--baseline',str(baseline),'--out',str(output),'--app',str(app)]
            with patch.object(sys,'argv',argv),patch.object(capture,'PLATFORM','macos'), \
                    patch.object(capture,'Prototype',return_value=browser) as factory, \
                    patch.object(capture,'capture_mac',side_effect=native):
                self.assertEqual(capture.main(),0)
                factory.assert_not_called()
                manifest=json.loads((output/'manifest.json').read_text())
                self.assertFalse(manifest['paired_reference_requested'])
                self.assertNotIn('proto',manifest['scenes'][key])
                marker=output/'control/include-prototype';marker.parent.mkdir();marker.touch()
                self.assertEqual(capture.main(),0)
                factory.assert_called_once()
            manifest=json.loads((output/'manifest.json').read_text())
            self.assertTrue(manifest['paired_reference_requested'])
            for target in ['proto','macos']:self.assertEqual(manifest['scenes'][key][target]['status'],'captured')

    @unittest.skipIf(Image is None, 'Pillow is needed for the mock transport PNG')
    def test_native_popup_does_not_launch_chrome_or_substitute_the_closed_form(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output, app = root / 'baseline.md', root / 'shots', root / 'Harbor'
            key = 'SM-N-168'; scene = capture.SCENE_BINDINGS[key]
            baseline.write_text('## 截图矩阵表\n| ' + ' | '.join([
                key + ' ' + scene['title'], scene['trigger'], scene['baseline_viewport'], scene['theme'], 'prototype/app.js']) + ' |\n')
            app.write_text('mock executable, never launched'); app.chmod(0o700)

            def native(number, binary, data, destination, foreground, **parameters):
                self.assertEqual(number, 41)
                self.assertEqual(parameters, {'popup_control': 'fwdf-kind'})
                Image.new('RGB', (1400, 900), 'white').save(destination)
                return {'transport': 'mock native transport; no real menu image'}

            argv = ['capture.py', 'all', '--baseline', str(baseline), '--out', str(output), '--app', str(app)]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'), \
                    patch.object(capture, 'Prototype') as browser, patch.object(capture, 'capture_mac', side_effect=native):
                self.assertEqual(capture.main(), 1)
                browser.assert_not_called()
            result = json.loads((output / 'manifest.json').read_text())['scenes'][key]
            self.assertIn('native_popup_capture_unavailable:', result['proto']['reason'])
            self.assertFalse((output / 'proto' / (key + '.png')).exists())
            self.assertEqual(result['macos']['recipe_binding']['parameters'], {'popup_control': 'fwdf-kind'})

    @unittest.skipIf(Image is None, 'Pillow is needed for the mock transport PNG')
    def test_dispatch_initializes_browser_and_keeps_published_png_names(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output, app = root / 'baseline.md', root / 'shots', root / 'Harbor'
            cases = {'SM-N-008': (38, {}), 'SM-N-009': (97, {'search_query': '???'}),
                     'SM-N-058': (7, {'host_group': 'tun'}), 'SM-N-059': (8, {'host_sort': 'name'}),
                     'SM-N-167': (41, {}), 'SM-N-267': (84, {}),
                     'SM-N-004': (16, {'session_state': 'empty'}),
                     'SM-N-013': (42, {'snippet_state': 'default'}),
                     'SM-N-169': (43, {'snippet_state': 'new'}),
                     'SM-N-266': (83, {}), 'SM-N-268': (85, {}), 'SM-N-022': (102, {})}
            keys = list(cases)
            expected_parameters = {number: parameters for number, parameters in cases.values()}
            baseline.write_text('## 截图矩阵表\n' + '\n'.join('| ' + ' | '.join([
                key + ' ' + capture.SCENE_BINDINGS[key]['title'], capture.SCENE_BINDINGS[key]['trigger'],
                capture.SCENE_BINDINGS[key]['baseline_viewport'], capture.SCENE_BINDINGS[key]['theme'],
                'prototype/app.js']) + ' |' for key in keys))
            app.write_text('mock executable, never launched'); app.chmod(0o700)
            (output / 'proto').mkdir(parents=True)
            old = output / 'proto/SM-38.png'
            old.write_bytes(b'old evidence')
            old_sha = hashlib.sha256(old.read_bytes()).hexdigest()
            verify_requested = False

            def proto(number, destination, **parameters):
                self.assertIn(number, expected_parameters)
                self.assertEqual(parameters, expected_parameters[number])
                Image.new('RGB', (1400, 900), 'white').save(destination)
                return {'transport': 'mock CDP for dispatcher regression only'}

            def native(number, binary, data, destination, foreground, **parameters):
                self.assertIn(number, expected_parameters)
                expected = dict(expected_parameters[number])
                if verify_requested:
                    expected['verify_components'] = True
                self.assertEqual(parameters, expected)
                self.assertEqual(binary, app.resolve())
                Image.new('RGB', (1400, 900), 'black').save(destination)
                return {'transport': 'mock native transport for dispatcher regression only'}

            browser = Mock(); browser.capture.side_effect = proto
            argv = ['capture.py', 'all', '--baseline', str(baseline), '--out', str(output), '--app', str(app)]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'), \
                    patch.object(capture, 'Prototype', return_value=browser) as factory, \
                    patch.object(capture, 'capture_mac', side_effect=native):
                self.assertEqual(capture.main(), 0)
                factory.assert_called_once()
                verify_requested = True
                sys.argv.append('--verify-components')
                self.assertEqual(capture.main(), 0)
            self.assertEqual(hashlib.sha256(old.read_bytes()).hexdigest(), old_sha)
            manifest = json.loads((output / 'manifest.json').read_text())
            self.assertTrue(manifest['component_verification_requested'])
            scenes = manifest['scenes']
            self.assertEqual(list(scenes), keys)
            for key in keys:
                for target in ['proto', 'macos']:
                    result = scenes[key][target]
                    self.assertEqual(result['status'], 'captured')
                    self.assertEqual(result['path'], f'{target}/{key}.png')
                    self.assertEqual(result['recipe_binding']['scene_id'], key)
                    self.assertEqual(result['recipe_binding']['driver_scene_id'], f'SM-{cases[key][0]:02d}')
                    self.assertEqual(result['recipe_binding']['parameters'], cases[key][1])

    @unittest.skipIf(Image is None, 'Pillow is needed for the mock transport PNG')
    def test_missing_history_is_blocked_before_app_launch_without_hiding_proto(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, output = root / 'baseline.md', root / 'shots'
            key = 'SM-N-060'
            scene = capture.SCENE_BINDINGS[key]
            baseline.write_text('## 截图矩阵表\n| ' + ' | '.join([
                key + ' ' + scene['title'], scene['trigger'], scene['baseline_viewport'], scene['theme'], 'prototype/app.js']) + ' |\n')

            def proto(number, destination, **parameters):
                self.assertEqual(number, 8)
                self.assertEqual(parameters, {'host_sort': 'recent'})
                Image.new('RGB', (1400, 900), 'white').save(destination)
                return {'transport': 'mock only'}

            browser = Mock(); browser.capture.side_effect = proto
            argv = ['capture.py', 'all', '--baseline', str(baseline), '--out', str(output),
                    '--app', str(root / 'never-launched')]
            with patch.object(sys, 'argv', argv), patch.object(capture, 'PLATFORM', 'macos'), \
                    patch.object(capture, 'Prototype', return_value=browser), \
                    patch.object(capture, 'capture_mac') as native:
                self.assertEqual(capture.main(), 1)
                native.assert_not_called()
            result = json.loads((output / 'manifest.json').read_text())['scenes'][key]
            self.assertEqual(result['proto']['status'], 'captured')
            self.assertIn('capture_fixture_incomplete:', result['macos']['reason'])
            self.assertFalse((output / f'macos/{key}.png').exists())


if __name__ == '__main__':
    unittest.main()
