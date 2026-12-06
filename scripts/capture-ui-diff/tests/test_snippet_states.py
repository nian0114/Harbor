"""Default/new captures must not reuse a filtered list or mutate an existing draft."""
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
from capture import Prototype
import native


class SnippetStateTests(unittest.TestCase):
    def test_state_transport_preserves_explicit_variants_and_old_requests(self):
        browser = Prototype.__new__(Prototype)
        browser.mode = 'mac'; browser.process = Mock(stdin=io.StringIO())
        browser.receive = Mock(return_value={'ok': True})
        browser.capture(42, Path('/tmp/not-created.png'), snippet_state='default')
        browser.capture(43, Path('/tmp/not-created.png'), snippet_state='new')
        browser.capture(43, Path('/tmp/not-created.png'))
        rows = [json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual([row.get('snippetState') for row in rows], ['default', 'new', None])
        self.assertNotIn('snippetState', rows[-1])

    def test_native_new_and_default_routes_keep_all_three_snippets_without_sending_or_saving(self):
        for number, state in [(42, 'default'), (43, 'new')]:
            with self.subTest(state=state):
                commands, records = [], []
                def dev(command):
                    commands.append(command)
                    if command.startswith('mkobj snippet|'):
                        records.append(dict(part.split('=', 1) for part in command.split('|')[1:]))
                        return 'OK id=snippet-' + str(len(records))
                    if command == 'dialogs': return '[{"kind":"snip-edit"}]'
                    if command == 'ui-windows': return '[{"visible":true,"sheet":true}]'
                    if command == 'snip-state': return json.dumps(records)
                    if command.startswith('ui-info id=snip-'): return '[{"text":""}]'
                    return 'OK'
                result = native.mac_recipe(number, dev, Path('/tmp'), snippet_state=state)
                self.assertEqual(result, 'sheet' if state == 'new' else None)
                self.assertEqual([r['title'] for r in records], ['更新系统', 'Docker 清理', '跟踪日志'])
                self.assertEqual([r['scope'] for r in records], ['global', 'group:prod', 'global'])
                self.assertEqual(records[2]['body'], 'tail -f {{path}}')
                self.assertFalse(any(c.startswith(('dialog-fill ', 'snip-send ', 'ui-click id=snip-edit-', 'dialog-press ')) for c in commands))
                self.assertEqual('ui-click id=snip-new' in commands, state == 'new')
                with patch.object(native, 'verify_mac_behavior', side_effect=AssertionError('Legacy mutation must not run')):
                    self.assertEqual(dev.after_capture()['snippet_catalog_and_requested_state'], 'passed')
                if state == 'new':
                    for draft in ('[]', '[{"text":"existing draft"}]'):
                        def dirty(command):
                            return draft if command == 'ui-info id=snip-title' else dev(command)
                        with self.assertRaisesRegex(RuntimeError, 'draft field'):
                            native.verify_snippet_capture_state(dirty, 'new')
                records.pop()
                with self.assertRaisesRegex(RuntimeError, 'complete fixture catalog'): dev.after_capture()
        for number, state in [(42, 'new'), (43, 'default'), (38, 'new')]:
            dev = Mock()
            with self.assertRaises(ValueError): native.mac_recipe(number, dev, Path('/tmp'), snippet_state=state)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'), 'Node is needed for actual prototype recipe dispatch')
    def test_prototype_uses_new_action_and_unfiltered_list_but_preserves_legacy_edit_and_search(self):
        script = r'''
const fs=require('fs');
const recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');
global.palette=()=>{};global.$=()=>({click(){},getClientRects:()=>[1]});
(async()=>{
 const rows=[];
 for(const [id,snippetState] of [[42,null],[42,'default'],[43,null],[43,'new']]){
  const actions=[];
  global.A={section:v=>actions.push(['section',v]),filt:(k,v)=>actions.push(['filter',k,v]),
   editSnippet:v=>actions.push(['edit',v]),newSnippetModal:()=>actions.push(['new'])};
  await recipe({id,snippetState,mode:'mac',advance:async()=>{},findLines:[]});
  rows.push(actions);
 }
 let rejected=false;
 try{await recipe({id:43,snippetState:'default'});}catch{rejected=true;}
 process.stdout.write(JSON.stringify({rows,rejected}));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result = subprocess.run([shutil.which('node'), '-e', script, str(HERE/'prototype.js')],
                                capture_output=True, text=True, check=True, timeout=10)
        data = json.loads(result.stdout)
        self.assertEqual(data['rows'], [
            [['section', 'snippets'], ['filter', 'snip', 'Docker']],
            [['section', 'snippets'], ['filter', 'snip', '']],
            [['section', 'snippets'], ['edit', 's1']],
            [['section', 'snippets'], ['new']]])
        self.assertTrue(data['rejected'])


if __name__ == '__main__': unittest.main()
