"""New Tab scenes must retain focus and distinguish saved, empty and quick targets."""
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
from new_tab_capture import QUERIES


class NewTabCaptureTests(unittest.TestCase):
    def test_six_contracts_and_json_transport_keep_states_separate_from_legacy_local(self):
        matrix = capture.read_matrix(HERE.parents[1] / 'docs/dev/ui-baseline.md')
        browser = capture.Prototype.__new__(capture.Prototype)
        browser.mode = 'mac'; browser.process = Mock(stdin=io.StringIO())
        browser.receive = Mock(return_value={'ok': True})
        for key, state in zip(['SM-N-070','SM-N-071','SM-N-072','SM-N-073','SM-N-074','SM-N-075'],
                              ['initial','filtered','empty','quick-host','quick-user','focus']):
            self.assertEqual(capture.recipe_number(key, matrix[key], 'macos'), 81)
            self.assertEqual(capture.recipe_parameters(key), {'new_tab_state': state})
            self.assertTrue(capture.planned_result(key, 'macos', matrix[key])['reason'].startswith('not_attempted:'))
            self.assertIn('recipe_platform_unverified:', capture.planned_result(key, 'linux', matrix[key])['reason'])
            browser.capture(81, Path('/tmp/not-created.png'), new_tab_state=state)
        browser.capture(81, Path('/tmp/not-created.png'))
        rows = [json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual([row.get('newTabState') for row in rows], list(QUERIES) + [None])
        self.assertNotIn('newTabState', rows[-1])

    def fixture(self, *, failure=None):
        commands, hosts = [], []
        state = {'query': '', 'opened': False, 'selection': None}
        def cards():
            query = state['query']
            return [{'id':'new-tab-recent-' + host['id']} for host in hosts
                    if not query or query in host['name']]
        def dev(command):
            commands.append(command)
            if command.startswith('mkobj host|'):
                row = dict(part.split('=', 1) for part in command.split('|')[1:])
                row['id'] = 'host-' + str(len(hosts)); hosts.append(row)
                return 'OK id=' + row['id']
            if command == 'ui-click id=tab-new': state['opened'] = True
            if command.startswith('dialog-fill new-tab-search '):
                state['query'] = command.split(' ', 2)[2]
                state['selection'] = f'{{0, {len(state["query"])}}}'
            if command.startswith('postkey right --window '): state['selection'] = f'{{{len(state["query"])}, 0}}'
            if command == 'dialogs': return '[]'
            if command == 'ui-focus-info':
                selection = '{0, 0}' if failure == 'selection' and state['query'] else state['selection'] or '{0, 0}'
                return json.dumps({'id':'wrong-focus' if failure == 'focus' else 'new-tab-search', 'window':7, 'selection':selection})
            if command.startswith('ui-info '):
                selector = command.removeprefix('ui-info ')
                if selector == 'id=new-tab-page': return '[{}]' if state['opened'] else '[]'
                if selector == 'id=new-tab-search': return json.dumps([{'text':'stale' if failure == 'query' else state['query']}])
                if selector == 'class=NewTabCard': return json.dumps(cards())
                if selector == 'id=new-tab-empty': return '[{}]' if state['query'] == '???' else '[]'
                if selector == 'id=new-tab-quick-connect':
                    if 'new-host.example' not in state['query']: return '[]'
                    label = 'new-host.example · SSH ' + ('demo@' if 'demo@' in state['query'] and failure != 'user' else '') + 'new-host.example:2222'
                    return json.dumps([{'text':'new-host.example', 'label':label}])
            return 'OK'
        return dev, commands, hosts

    def wait(self, dev, command, predicate, timeout=6):
        value = dev(command)
        if not predicate(value): raise RuntimeError('Required state not reached: ' + command)
        return value

    def test_native_six_states_open_one_empty_tab_without_connecting_or_running_broad_checks(self):
        for state in QUERIES:
            with self.subTest(state=state), patch.object(native, 'wait_state', side_effect=self.wait):
                dev, commands, hosts = self.fixture()
                self.assertIsNone(native.mac_recipe(81, dev, Path('/tmp'), new_tab_state=state))
                self.assertEqual(commands.count('ui-click id=tab-new'), 1)
                self.assertEqual(len(hosts), 6)
                self.assertTrue(all(h['address'] == '127.0.0.1' for h in hosts))
                keypresses = [c for c in commands if c.startswith('postkey ')]
                self.assertEqual(keypresses, ['postkey right --window 7'] if QUERIES[state] else [])
                self.assertFalse(any(c.startswith(('connect ', 'newtab', 'type ', 'ui-click id=new-tab-recent-', 'ui-click id=new-tab-quick-connect')) for c in commands))
                before = len(commands)
                check = capture.complete_mac_capture(dev)
                self.assertEqual(check['status'], 'not_run')
                self.assertEqual(check['capture_state_checks']['new_tab_state'], state)
                self.assertTrue(all(c.startswith(('ui-info ', 'ui-focus-info', 'dialogs')) for c in commands[before:]))
                counts = {'initial':6, 'focus':6, 'filtered':1, 'empty':0, 'quick-host':0, 'quick-user':0}
                self.assertEqual(check['capture_state_checks']['saved_host_count'], counts[state])

    def test_native_rejects_wrong_focus_query_username_and_wrong_driver(self):
        for state, failure in [('focus','focus'), ('filtered','query'), ('quick-user','user'), ('filtered','selection')]:
            dev, _, _ = self.fixture(failure=failure)
            with self.subTest(state=state), patch.object(native, 'wait_state', side_effect=self.wait):
                with self.assertRaises(RuntimeError): native.mac_recipe(81, dev, Path('/tmp'), new_tab_state=state)
        for number, state in [(16,'initial'), (81,'unknown')]:
            dev = Mock()
            with self.assertRaises(ValueError): native.mac_recipe(number, dev, Path('/tmp'), new_tab_state=state)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'), 'Node is needed for actual prototype recipe execution')
    def test_prototype_queries_survive_render_replacing_the_input_and_require_automatic_focus(self):
        script = r'''
const fs=require('fs'),recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');global.palette=()=>{};
(async()=>{const results=[];
 for(const state of ['initial','filtered','empty','quick-host','quick-user','focus','missing-focus']) {
  const actions=[];let input,query='';
  global.S={hosts:[{name:'10.10.21.84',type:'ssh'},{name:'10.88.2.11',type:'ssh'},{name:'Local',type:'local'}]};
  global.document={activeElement:null,querySelector:s=>s==='#newTabSearch'?input:s==='.newtab-empty'&&query==='???'?{}:null,
   querySelectorAll:s=>{if(s!=='.newtab-host')throw Error('Unexpected selector');
    if(!query)return S.hosts.map(h=>({textContent:h.name}));
    if(query==='10.88')return [{textContent:'10.88.2.11'}];
    if(query==='???')return [];
    return [{textContent:'new-host.example SSH '+(query.includes('demo@')?'demo@':'')+'new-host.example:2222'}];}};
  function replace(){input={value:query,dispatchEvent(){query=this.value;actions.push(['query',query]);replace();}};
   if(state!=='missing-focus')document.activeElement=input;}
  global.$=s=>s.startsWith('#modeSwitch')?{click(){}}:document.querySelector(s);
  global.Event=class {};
  global.A={openNewTab(){actions.push(['new']);replace();}};
  let error=null;try{await recipe({id:81,mode:'mac',newTabState:state==='missing-focus'?'focus':state,advance:async()=>{}});}catch(e){error=String(e);}
  results.push({state,actions,error});
 }
 process.stdout.write(JSON.stringify(results));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result = subprocess.run([shutil.which('node'), '-e', script, str(HERE/'prototype.js')],
                                capture_output=True, text=True, check=True, timeout=10)
        rows = json.loads(result.stdout)
        self.assertTrue(all(r['error'] is None for r in rows[:6]), rows)
        for row in rows[:6]:
            self.assertEqual(row['actions'], [['new']] + ([['query', QUERIES[row['state']]]] if QUERIES[row['state']] else []))
        self.assertIn('automatically focus', rows[-1]['error'])


if __name__ == '__main__': unittest.main()
