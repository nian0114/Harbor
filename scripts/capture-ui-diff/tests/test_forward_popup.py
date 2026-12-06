"""A closed forwarding form cannot satisfy an expanded native popup scene."""
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import native
from native import mac_recipe


class ForwardPopupTests(unittest.TestCase):
    def test_forward_type_popup_requires_the_actual_tracking_menu(self):
        expected = ['Local (-L)', 'Remote (-R)', 'Dynamic SOCKS5 (-D)']
        calls = []

        def dev(command):
            calls.append(command)
            if command == 'ui-info class=ForwardForm': return '[{}]'
            if command == 'ui-windows':
                return json.dumps([{'visible': True, 'sheet': True}] + (
                    [{'class': 'NSPopupMenuWindow', 'visible': True}]
                    if 'ui-pointer-click id=fwdf-kind' in calls else []))
            if command == 'ui-info id=fwdf-kind': return json.dumps([{'items': expected}])
            if command == 'ui-menu-info': return json.dumps([{'title': title} for title in expected])
            return 'OK'

        self.assertEqual(mac_recipe(41, dev, Path('/tmp'), popup_control='fwdf-kind'), 'menu')
        self.assertLess(calls.index('ui-windows'), calls.index('activate'))
        self.assertLess(calls.index('activate'), calls.index('ui-pointer-click id=fwdf-kind'))
        self.assertEqual(calls[-2:], ['ui-menu-info', 'ui-windows'])
        self.assertFalse(any(command.startswith(('ui-select ', 'fwd-add ', 'fwd-sw ', 'ui-menu ')) for command in calls))

        original_wait = native.wait_state
        def fast_wait(dev, command, predicate, timeout=6):
            return original_wait(dev, command, predicate, timeout=.001)
        with patch.object(native, 'wait_state', side_effect=fast_wait):
            def closed(command):
                return '[]' if command == 'ui-menu-info' else dev(command)
            with self.assertRaisesRegex(RuntimeError, 'ui-menu-info'):
                mac_recipe(41, closed, Path('/tmp'), popup_control='fwdf-kind')
            def invisible(command):
                return '[{"visible":true,"sheet":true}]' if command == 'ui-windows' else dev(command)
            with self.assertRaisesRegex(RuntimeError, 'ui-windows'):
                mac_recipe(41, invisible, Path('/tmp'), popup_control='fwdf-kind')
        for number, control in [(38, 'fwdf-kind'), (41, 'another-control')]:
            never_called = Mock()
            with self.assertRaises(ValueError): mac_recipe(number, never_called, Path('/tmp'), popup_control=control)
            never_called.assert_not_called()


if __name__ == '__main__':
    unittest.main()
