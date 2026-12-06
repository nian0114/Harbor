"""Deletion captures must observe separate confirmation, deleted and restored states."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import unittest
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import capture
import native


class SnippetDeletionCaptureTests(unittest.TestCase):
    def test_published_contracts_dispatch_distinct_phases_without_aliasing_old_scene(self):
        matrix = capture.read_matrix(HERE.parents[1] / 'docs/dev/ui-baseline.md')
        browser = capture.Prototype.__new__(capture.Prototype)
        browser.mode = 'mac'; browser.process = Mock(stdin=io.StringIO())
        browser.receive = Mock(return_value={'ok': True})
        for key, state in [('SM-N-256', 'delete-confirm'), ('SM-N-257', 'delete-undo'),
                           ('SM-N-258', 'delete-restored')]:
            self.assertEqual(capture.recipe_number(key, matrix[key], 'macos'), 90)
            self.assertEqual(capture.recipe_parameters(key), {'snippet_state': state})
            self.assertTrue(capture.planned_result(key, 'macos', matrix[key])['reason'].startswith('not_attempted:'))
            self.assertIn('recipe_platform_unverified:', capture.planned_result(key, 'linux', matrix[key])['reason'])
            changed = dict(matrix[key], trigger='different flow')
            self.assertIn('capture_recipe_baseline_mismatch:', capture.planned_result(key, 'macos', changed)['reason'])
            browser.capture(90, Path('/tmp/not-written.png'), snippet_state=state)
        requests = [json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual([r['snippetState'] for r in requests], ['delete-confirm', 'delete-undo', 'delete-restored'])
        self.assertEqual(capture.recipe_parameters('SM-90'), {})

    def fixture(self, *, new_identity=False):
        rows, deleted, commands = [], [], []
        state = {'dialog': False, 'undo': False}
        def dev(command):
            commands.append(command)
            if command == 'snip-state': return json.dumps(rows)
            if command == 'dialogs': return json.dumps([{'kind': 'snip-del'}] if state['dialog'] else [])
            if command == 'toast-state': return json.dumps([{'actionEnabled': True}] if state['undo'] else [])
            if command.startswith('mkobj snippet|'):
                data = dict(part.split('=', 1) for part in command.split('|')[1:])
                row = {'id': 'id-' + str(len(rows)), 'title': data['title'], 'scope': data['scope']}
                rows.append(row)
                return 'OK id=' + row['id']
            if command.startswith('ui-click id=snip-del-'): state['dialog'] = True
            elif command == 'dialog-press 删除':
                self.assertTrue(state['dialog'])
                state['dialog'] = False; state['undo'] = True
                deleted[:] = [rows.pop(0)]
            elif command == 'ui-click id=toast-action':
                self.assertTrue(state['undo'])
                restored = dict(deleted[0])
                if new_identity: restored['id'] = 'incorrect-recreated-id'
                rows.insert(0, restored); state['undo'] = False
            return 'OK'
        return dev, rows, commands

    def wait(self, dev, command, predicate, timeout=6):
        value = dev(command)
        if not predicate(value): raise RuntimeError('Requested state was not reached: ' + command)
        return value

    def test_native_phases_never_confirm_or_undo_before_the_requested_frame(self):
        for phase, count in [('delete-confirm', 3), ('delete-undo', 2), ('delete-restored', 3)]:
            with self.subTest(phase=phase), patch.object(native, 'wait_state', side_effect=self.wait):
                dev, rows, commands = self.fixture()
                surface = native.mac_recipe(90, dev, Path('/tmp'), snippet_state=phase)
                self.assertEqual(surface, 'sheet' if phase == 'delete-confirm' else None)
                self.assertEqual(len(rows), count)
                self.assertEqual(commands.count('dialog-press 删除'), int(phase != 'delete-confirm'))
                self.assertEqual(commands.count('ui-click id=toast-action'), int(phase == 'delete-restored'))
                self.assertFalse(any(c.startswith('snip-send ') for c in commands))
                checks = dev.finalize_capture()['capture_state_checks']
                self.assertEqual(checks['snippet_deletion_phase'], phase)
                self.assertEqual(checks['restored_original_id'], 'id-0' if phase == 'delete-restored' else None)
                self.assertEqual(dev.after_capture(), checks)
                rows.pop()
                with self.assertRaisesRegex(RuntimeError, 'requested deletion phase'): dev.finalize_capture()

    def test_native_rejects_recreated_identity_and_wrong_recipe_before_capture(self):
        dev, _, _ = self.fixture(new_identity=True)
        with patch.object(native, 'wait_state', side_effect=self.wait):
            with self.assertRaisesRegex(RuntimeError, 'snip-state'):
                native.mac_recipe(90, dev, Path('/tmp'), snippet_state='delete-restored')
        for number, phase in [(42, 'delete-confirm'), (90, 'default'), (90, 'unknown')]:
            never = Mock()
            with self.assertRaises(ValueError): native.mac_recipe(number, never, Path('/tmp'), snippet_state=phase)
            never.assert_not_called()

    @unittest.skipUnless(shutil.which('node'), 'Node is needed to exercise the actual recipe function')
    def test_prototype_phases_drive_confirm_and_real_undo_button_and_reject_missing_undo(self):
        script = r'''
const fs=require('fs'),recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');
global.palette=()=>{};
(async()=>{
 const results=[];
 for(const phase of ['delete-confirm','delete-undo','delete-restored','missing-undo']) {
  const initial=[{id:'s1',title:'更新系统',body:'echo 你好',scope:'global'},{id:'s2',title:'Other'}];
  global.S={snippets:structuredClone(initial)};
  const actions=[];let dialog=false,undo=false,removed;
  global.$=()=>({click(){}});
  global.A={section:v=>actions.push(['section',v]),delSnippet:id=>{dialog=true;actions.push(['delete',id]);},
   confirmOk:()=>{dialog=false;removed=S.snippets.shift();undo=true;actions.push(['confirm']);}};
  global.document={querySelector:s=>s==='#modalRoot .btn.danger'?(dialog?{}:null):
   s==='#toastStack .toast-act'&&undo&&phase!=='missing-undo'?{click(){S.snippets.unshift(removed);undo=false;actions.push(['undo']);}}:null};
  let error=null;
  try {await recipe({id:90,mode:'mac',snippetState:phase==='missing-undo'?'delete-undo':phase,advance:async()=>{}});}
  catch(e){error=String(e);}
  results.push({phase,actions,ids:S.snippets.map(s=>s.id),error});
 }
 process.stdout.write(JSON.stringify(results));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result = subprocess.run([shutil.which('node'), '-e', script, str(HERE/'prototype.js')],
                                capture_output=True, text=True, check=True, timeout=10)
        rows = json.loads(result.stdout)
        self.assertTrue(all(r['error'] is None for r in rows[:3]), rows)
        base = [['section', 'snippets'], ['delete', 's1']]
        self.assertEqual([r['actions'] for r in rows[:3]], [base, base + [['confirm']], base + [['confirm'], ['undo']]])
        self.assertEqual([r['ids'] for r in rows[:3]], [['s1', 's2'], ['s2'], ['s1', 's2']])
        self.assertIn('no Undo action', rows[-1]['error'])


if __name__ == '__main__': unittest.main()
