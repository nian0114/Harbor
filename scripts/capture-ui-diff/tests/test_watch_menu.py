"""Monitor scenes must enter the selected tab's own context menu."""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import native


class WatchMenuTests(unittest.TestCase):
    def test_monitor_and_tester_use_selected_tab_and_enabled_custom_item(self):
        for scene in (23, 24):
            with self.subTest(scene=scene):
                commands = []
                dialogs = []

                def dev(command):
                    commands.append(command)
                    if command == 'state':
                        return json.dumps({'sel': 1, 'tabs': [{}, {'id': 'selected', 'running': True},
                                                             {'id': 'other', 'running': True}]})
                    if command == 'ui-info id=tab-selected':
                        return json.dumps([{'window': 7, 'frame': '{{120, 800}, {155, 34}}'}])
                    if command == 'ui-info class=VMenuItem':
                        return json.dumps([{'id': 'vmenu-item-0', 'text': '关闭标签页', 'enabled': True},
                                           {'id': 'vmenu-item-8', 'text': '会话监控', 'enabled': True}])
                    if command == 'ui-click id=vmenu-item-8':
                        dialogs.append({'kind': 'watch'})
                    elif command == 'ui-click id=watch-rule-tester':
                        self.assertEqual(dialogs, [{'kind': 'watch'}])
                        dialogs.append({'kind': 'watch-rule-tester'})
                    elif command == 'dialogs':
                        return json.dumps(dialogs)
                    elif command == 'ui-windows':
                        return json.dumps([{'visible': True, 'sheet': True}])
                    elif command not in ('newtab', 'ui-pointer-phase right-down 7 197.5 817.0',
                                         'ui-pointer-phase right-up 7 197.5 817.0'):
                        self.fail('Unexpected monitor command ' + command)
                    return 'OK'

                self.assertEqual(native.mac_recipe(scene, dev, None), 'sheet')
                self.assertEqual([cmd for cmd in commands if cmd.startswith('ui-pointer-phase')], [
                    'ui-pointer-phase right-down 7 197.5 817.0', 'ui-pointer-phase right-up 7 197.5 817.0'])
                self.assertEqual(dialogs[-1]['kind'], 'watch' if scene == 23 else 'watch-rule-tester')

    def test_native_photo_gate_checks_defaults_controls_and_dialog_stack(self):
        from watch_extras import verify_watch_capture
        controls = {'enabled': False, 'focus-dnd': True, 'signal-1': True, 'signal-4': True,
                    'signal-2': True, 'signal-8': False, 'signal-32': True, 'signal-16': True}
        def fixture(scene=23, changes=None):
            dialogs = [{'kind': 'watch'}] + ([{'kind': 'watch-rule-tester'}] if scene == 24 else [])
            values = {'dialogs': json.dumps(dialogs), 'watch-state': json.dumps(
                {'ssh': False, 'defaultLocal': False, 'enabled': False, 'signals': 55}),
                'ui-info id=watch-rule-test-text': json.dumps([{}] if scene == 24 else []),
                'ui-info id=watch-rules': '[]'}
            values.update(changes or {})
            values.update({'ui-info id=watch-' + key: json.dumps([{'on': value}])
                           for key, value in controls.items()})
            return lambda command: values[command]
        for scene in (23, 24):
            with self.subTest(scene=scene):
                result = verify_watch_capture(scene, fixture(scene))
                self.assertEqual(result['surface'], 'watch' if scene == 23 else 'watch-with-rule-editor')
                self.assertFalse(result['enabled'])
                self.assertTrue(result['terminal_notify'])
        bad = [
            (23, {'watch-state': json.dumps({'ssh': False, 'defaultLocal': False, 'enabled': True, 'signals': 55})}),
            (23, {'dialogs': json.dumps([{'kind': 'watch-rule-tester'}])}),
            (24, {'ui-info id=watch-rule-test-text': '[]'}),
        ]
        for scene, changes in bad:
            with self.subTest(scene=scene, changes=changes), self.assertRaises(RuntimeError):
                verify_watch_capture(scene, fixture(scene, changes))
