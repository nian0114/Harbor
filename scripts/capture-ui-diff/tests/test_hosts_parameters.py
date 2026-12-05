"""Exercise Hosts actions and JSON transport without creating accepted evidence."""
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


class HostsParameterTests(unittest.TestCase):
    def test_prototype_wire_keeps_group_and_sort_as_explicit_parameters(self):
        browser = Prototype.__new__(Prototype)
        browser.mode = 'mac'
        browser.process = Mock(stdin=io.StringIO())
        browser.receive = Mock(return_value={'ok': True})
        browser.capture(7, Path('/tmp/not-created.png'), host_group='tun')
        browser.capture(8, Path('/tmp/not-created.png'), host_sort='name')
        browser.capture(7, Path('/tmp/not-created.png'))
        rows = [json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual(rows[0]['hostGroup'], 'tun')
        self.assertEqual(rows[1]['hostSort'], 'name')
        self.assertNotIn('hostGroup', rows[2]); self.assertNotIn('hostSort', rows[2])

    def test_native_recipe_uses_real_chip_and_menu_actions_for_every_supported_value(self):
        groups = {'all': '全部', 'prod': 'prod', 'lab': 'lab', 'local': 'local', 'tun': 'SSH 隧道'}
        sorts = {'name': '按名称', 'recent': '按最近连接', 'type': '按协议'}
        for number, option, choices in [(7, 'host_group', groups), (8, 'host_sort', sorts)]:
            for key, label in list(choices.items()) + [(None, 'prod' if number == 7 else '按协议')]:
                with self.subTest(option=option, key=key), tempfile.TemporaryDirectory() as directory:
                    calls = []

                    def dev(command):
                        calls.append(command)
                        if command == 'ui-menu-info': return '[{"title":"actual menu endpoint"}]'
                        return f'OK id=host-{len(calls)}'

                    mac_recipe(number, dev, Path(directory), **({option: key} if key is not None else {}))
                    expected = 'ui-click id=chip-' + label if number == 7 else 'ui-menu ' + label
                    self.assertEqual(calls[-1], expected)
                    self.assertEqual(sum(call.startswith('mkobj host|') for call in calls), 6)
                    if number == 8:
                        self.assertIn('ui-click id=hosts-sort', calls)
                        self.assertIn('ui-menu-info', calls)

    def test_invalid_values_or_other_pages_are_rejected_before_ui_actions(self):
        for number, options in [(7, {'host_group': 'missing'}), (8, {'host_sort': 'missing'}),
                                (38, {'host_group': 'prod'}), (38, {'host_sort': 'name'})]:
            dev = Mock()
            with self.assertRaises(ValueError): mac_recipe(number, dev, Path('/tmp'), **options)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'), 'Node is required for prototype recipe actions')
    def test_actual_prototype_driver_selects_one_requested_value_and_keeps_legacy_sequence(self):
        script = r'''
const fs = require('fs');
const recipe = eval('(' + fs.readFileSync(process.argv[1], 'utf8') + ')');
global.palette = () => {}; global.$ = () => ({click(){}});
const rows = [];
(async () => {
  for (const [id, option, values] of [[7,'hostGroup',['all','prod','lab','local','tun',null]],
                                    [8,'hostSort',['name','recent','type',null]]]) {
    for (const value of values) {
      const actions = [];
      global.A = {hostTagSet: value => actions.push(value), hostSortSet: value => actions.push(value)};
      await recipe({id, mode:'mac', findLines:[], advance:async()=>{}, [option]:value});
      rows.push({id,value,actions});
    }
  }
  process.stdout.write(JSON.stringify(rows));
})().catch(error => {console.error(error);process.exit(1);});
'''
        result = subprocess.run([shutil.which('node'), '-e', script, str(HERE / 'prototype.js')],
                                capture_output=True, text=True, check=True, timeout=10)
        rows = json.loads(result.stdout)
        self.assertEqual(len(rows), 10)
        for row in rows:
            expected = [row['value']] if row['value'] is not None else (
                ['lab', 'local', 'tun', 'prod'] if row['id'] == 7 else ['name', 'recent', 'type'])
            self.assertEqual(row['actions'], expected)


if __name__ == '__main__':
    unittest.main()
