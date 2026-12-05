"""The capture Vault needs a valid host graph, not fake tunnel UI flags."""
from collections import Counter
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from hosts_extras import seed_hosts
from native import fixture_provenance


class HostsFixtureTests(unittest.TestCase):
    def test_fixture_preserves_two_real_tunnel_references_and_all_group_members(self):
        commands, records = [], {}

        def dev(command):
            commands.append(command)
            if command.startswith('mkobj host|'):
                identifier = f'host-{len(records)+1}'
                records[identifier] = dict(field.split('=', 1) for field in command.split('|')[1:])
                return 'MKOBJ-RESULT id=' + identifier + ' type=host'
            return 'OK'

        result = seed_hosts(dev)
        self.assertEqual(len(records), 6)
        self.assertEqual(Counter(row['group'] for row in records.values()), {'prod': 2, 'lab': 3, 'local': 1})
        self.assertEqual({row['address'] for row in records.values()}, {'127.0.0.1'})
        tunnel_hosts = [row for row in records.values() if row.get('tunnel') == 'ssh']
        self.assertEqual(len(tunnel_hosts), 2)
        edges = {row['name']: records[row['via']]['name'] for row in tunnel_hosts}
        self.assertEqual(edges, {'home-win (RDP)': '10.87.102.179', 'lab-vnc (VNC)': '10.10.21.84'})
        self.assertTrue(all(records[row['via']]['proto'] == 'ssh' for row in tunnel_hosts))
        self.assertEqual({row['name']: row['port'] for row in tunnel_hosts},
                         {'home-win (RDP)': '3389#i', 'lab-vnc (VNC)': '5901#i'})
        self.assertEqual(records[result['host']]['name'], '10.88.2.11')
        self.assertEqual(commands[-3:], ['select-sidebar 0', 'host-sel ' + result['host'], 'select-sidebar 0'])
        self.assertTrue(all(command.startswith(('mkobj host|', 'select-sidebar ', 'host-sel ')) for command in commands))
        provenance = fixture_provenance(7)
        self.assertTrue(any('127.0.0.1' in row.get('endpoints', '') for row in provenance))
        self.assertTrue(any('no successful' in row.get('history', '') for row in provenance))

    def test_missing_object_id_stops_before_any_dependent_host_or_ui_selection(self):
        dev = Mock(return_value='ERR write failed')
        with self.assertRaisesRegex(RuntimeError, 'object ID'):
            seed_hosts(dev)
        self.assertEqual(dev.call_count, 1)


if __name__ == '__main__':
    unittest.main()
