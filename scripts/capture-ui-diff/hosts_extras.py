"""Prototype-shaped host records in the isolated capture Vault, never real endpoints."""
import re


HOSTS = (
    ('h1', '10.10.21.84', 'x', 22, 'ssh', 'ubuntu', 'prod', None),
    ('h2', '10.88.2.11', 'nian', 22, 'ssh', 'ubuntu', 'prod', None),
    ('h3', '10.87.102.179', 'root', 22, 'ssh', 'generic', 'lab', None),
    ('h4', 'Local', 'nian', 0, 'local', 'local', 'local', None),
    ('h5', 'home-win (RDP)', 'nian', 3389, 'rdp', 'rdp', 'lab', 'h3'),
    ('h6', 'lab-vnc (VNC)', '', 5901, 'vnc', 'vnc', 'lab', 'h1'),
)


def seed_hosts(dev):
    identifiers = {}
    for alias, name, user, port, proto, os_key, group, via in HOSTS:
        fields = [f'name={name}', 'address=127.0.0.1', f'user={user}', f'port={port}#i',
                  f'proto={proto}', f'os={os_key}', f'group={group}']
        if via:
            fields += ['tunnel=ssh', 'via=' + identifiers[via]]
        response = dev('mkobj host|' + '|'.join(fields))
        match = re.search(r'\bid=(\S+)', response)
        if not match:
            raise RuntimeError('Capture host fixture did not return an object ID: ' + response)
        identifiers[alias] = match[1]
    # Refresh HostStore and close the drawer via the existing normal routes.
    dev('select-sidebar 0')
    dev('host-sel ' + identifiers['h2'])
    dev('select-sidebar 0')
    return {'host': identifiers['h2'], 'host_ids': identifiers}
