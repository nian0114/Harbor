"""Exercise the real recipe/transport paths; no GUI or accepted PNGs are created."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from capture import Prototype
from native import mac_recipe


class SearchParameterTests(unittest.TestCase):
    def test_proto_wire_sends_query_as_json_data_and_keeps_legacy_requests(self):
        browser = Prototype.__new__(Prototype)
        browser.mode = 'mac'
        browser.process = Mock(stdin=io.StringIO())
        browser.receive = Mock(return_value={'ok': True})
        query = '??? {literal} 中文 "\\'
        browser.capture(97, Path('/tmp/not-created.png'), search_query=query)
        browser.capture(97, Path('/tmp/not-created.png'))
        requests = [json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual(requests[0]['searchQuery'], query)
        self.assertNotIn('searchQuery', requests[1])
        self.assertEqual([request['mode'] for request in requests], ['mac', 'mac'])

    def test_native_recipes_send_exact_queries_without_expanding_query_braces(self):
        expected = {6: 'search ', 97: 'dialog-fill kc-search ',
                    98: 'dialog-fill fwd-search ', 99: 'dialog-fill snip-search ',
                    146: 'dialog-fill known-search '}
        for number, prefix in expected.items():
            for query in ('???', '??? {literal} 中文 "\\', '🌊'):
                with self.subTest(number=number, query=query), tempfile.TemporaryDirectory() as directory:
                    calls, rows = [], []
                    length = len(query.encode('utf-16-le')) // 2
                    focus = {'id': 'known-search', 'selection': f'{{0, {length}}}', 'window': 12}

                    def dev(command):
                        calls.append(command)
                        if command == 'ui-focus-info':
                            return json.dumps(focus)
                        if command == 'postkey right --window 12':
                            focus['selection'] = f'{{{length}, 0}}'
                        if command == 'known-state':
                            return json.dumps(rows)
                        if command == 'toast-state':
                            return '[]'
                        if command.startswith('known-import '):
                            rows.extend({'id': str(index), 'host': line.split()[0]}
                                        for index, line in enumerate(Path(command[13:]).read_text().splitlines()))
                        if command.startswith('dialog-fill known-search '):
                            rows.clear()
                        return 'OK id=disposable'

                    mac_recipe(number, dev, Path(directory), search_query=query)
                    self.assertIn(prefix + query, calls)
                    if number == 146:
                        self.assertIn('postkey right --window 12', calls)
                        self.assertEqual(dev.finalize_capture()['capture_state_checks']['selection'], f'{{{length}, 0}}')
                        focus['selection'] = f'{{0, {length}}}'
                        with self.assertRaisesRegex(RuntimeError, 'selection'):
                            dev.finalize_capture()
                    self.assertFalse(any('no-match-ui-capture' in call or 'no-such-host' in call for call in calls))
        with self.assertRaisesRegex(ValueError, 'not supported'):
            mac_recipe(38, lambda _: None, Path('/tmp'), search_query='???')

    @unittest.skipUnless(shutil.which('node'), 'Node is required for the prototype recipe driver')
    def test_actual_prototype_recipe_uses_query_for_each_page_and_opens_known_search(self):
        # Minimal action/field endpoints inspect commands from prototype.js,
        # not a duplicate of its scene selection logic or a pixel renderer.
        harness = r'''
const fs = require('fs');
const recipe = eval('(' + fs.readFileSync(process.argv[1], 'utf8') + ')');
global.palette = () => {};
global.Event = class {};
const results = [];
(async () => {
  for (const id of [6,97,98,99,101,146]) {
    for (const searchQuery of [null, '??? {literal} 中文 "\\']) {
      const actions = [], fields = new Map();
      global.A = {section: value => actions.push(['section', value]),
        filt: (key, value) => actions.push(['filter', key, value]),
        knownSearchToggle: () => actions.push(['known-search-open'])};
      global.$ = selector => {
        if (!fields.has(selector)) fields.set(selector, {value: '', click() {},
          dispatchEvent() { actions.push(['input', selector, this.value]); },
          getClientRects: () => [1]});
        return fields.get(selector);
      };
      await recipe({id, mode:'mac', advance:async()=>{}, findLines:[], searchQuery});
      results.push({id, searchQuery, actions});
    }
  }
  process.stdout.write(JSON.stringify(results));
})().catch(error => { console.error(error); process.exit(1); });
'''
        result = subprocess.run([shutil.which('node'), '-e', harness, str(HERE / 'prototype.js')],
                                capture_output=True, text=True, timeout=10, check=True)
        rows = json.loads(result.stdout)
        self.assertEqual(len(rows), 12)
        for row in rows:
            expected = row['searchQuery']
            if expected is None:
                expected = 'no-such-host' if row['id'] == 146 else 'no-match-ui-capture'
            action = next(action for action in row['actions'] if action[0] in ('input', 'filter'))
            self.assertEqual(action[-1], expected)
            if row['id'] == 146:
                self.assertIn(['known-search-open'], row['actions'])


if __name__ == '__main__':
    unittest.main()
