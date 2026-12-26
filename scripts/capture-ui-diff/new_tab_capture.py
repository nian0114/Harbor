"""New Tab states through real search controls, without starting connections."""
import json


QUERIES = {'initial': '', 'filtered': '10.88', 'empty': '???',
           'quick-host': 'new-host.example:2222',
           'quick-user': 'ssh demo@new-host.example:2222', 'focus': ''}


def prepare_new_tab(dev, state):
    from hosts_extras import seed_hosts
    from native import wait_state
    if state not in QUERIES:
        raise ValueError('Unknown New Tab state')
    fixture = seed_hosts(dev)
    dev('ui-click id=tab-new')
    wait_state(dev, 'ui-info id=new-tab-page', lambda raw: len(json.loads(raw)) == 1)
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'new-tab-search')
    query = QUERIES[state]
    if query:
        dev('dialog-fill new-tab-search ' + query)
        focus = json.loads(dev('ui-focus-info'))
        if focus.get('id') != 'new-tab-search' or not focus.get('window'):
            raise RuntimeError('New Tab search lost native input focus after entry')
        # dialog-fill replaces NSTextField.stringValue, which leaves the full
        # value selected on macOS. A real typed query leaves the insertion
        # point at the end, matching the prototype's programmatic fill state.
        dev('postkey right --window ' + str(focus['window']))
        from native import wait_state
        wait_state(dev, 'ui-focus-info', lambda raw: (
            json.loads(raw).get('id') == 'new-tab-search' and
            json.loads(raw).get('selection') == f'{{{len(query)}, 0}}'))
    expected = ({fixture['host_ids']['h2']} if state == 'filtered' else
                set() if state in ('empty', 'quick-host', 'quick-user') else set(fixture['host_ids'].values()))
    quick = state.startswith('quick-')

    def info(selector): return json.loads(dev('ui-info ' + selector))
    def ready():
        rows = info('class=NewTabCard')
        actual = {row['id'].removeprefix('new-tab-recent-') for row in rows
                  if row.get('id', '').startswith('new-tab-recent-')}
        return actual == expected and bool(info('id=new-tab-empty')) == (state == 'empty') and bool(info('id=new-tab-quick-connect')) == quick

    wait_state(dev, 'ui-info id=new-tab-page', lambda _: ready())

    def verify():
        fields = info('id=new-tab-search')
        if len(fields) != 1 or fields[0]['text'] != query or not ready():
            raise RuntimeError('New Tab query or visible results differ from the requested state')
        focus = json.loads(dev('ui-focus-info'))
        if focus.get('id') != 'new-tab-search':
            raise RuntimeError('New Tab search lost native input focus')
        if query and focus.get('selection') != f'{{{len(query)}, 0}}':
            raise RuntimeError('New Tab search still has a selected range: ' + str(focus.get('selection')))
        if quick:
            row = info('id=new-tab-quick-connect')[0]
            label = row.get('label', '')
            if row.get('text') != 'new-host.example' or 'new-host.example:2222' not in label or ('demo@' in label) != (state == 'quick-user'):
                raise RuntimeError('New Tab quick target has the wrong host, port or username')
        if json.loads(dev('dialogs')):
            raise RuntimeError('New Tab capture unexpectedly opened a connection or other dialog')
        return {'new_tab_state': state, 'query': query, 'saved_host_count': len(expected), 'quick_target_visible': quick,
                'search_focused': True, 'scope': 'read-only state checks; no host selected or connection started',
                'fixture': 'isolated six-host Vault; all addresses loopback, example IPs are names; no fabricated connection history'}

    verify()
    dev.finalize_capture = lambda: {'capture_state_checks': verify()}
    dev.after_capture = verify
    return None
