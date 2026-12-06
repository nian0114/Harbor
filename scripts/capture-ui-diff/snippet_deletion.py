"""Capture actual Snippet deletion phases in a disposable, initially empty Vault."""
import json
import re


def prepare_snippet_deletion(dev, state):
    from native import SNIPPET_CATALOG, wait_state
    if state not in ('delete-confirm', 'delete-undo', 'delete-restored'):
        raise ValueError('Unknown Snippet deletion phase')
    dev('select-sidebar 3')
    if json.loads(dev('snip-state')):
        raise RuntimeError('Snippet deletion requires a fresh isolated fixture')
    expected = []
    for index, (title, body, scope) in enumerate(SNIPPET_CATALOG):
        reply = dev(f'mkobj snippet|title={title}|body={body}|scope={scope}|order={index}#i')
        match = re.search(r'\bid=(\S+)', reply)
        if not match:
            raise RuntimeError('Snippet fixture write returned no object ID')
        expected.append({'id': match[1], 'title': title, 'scope': scope})
    normalize = lambda rows: sorted(rows, key=lambda row: row['id'])
    wait_state(dev, 'snip-state', lambda raw: normalize(json.loads(raw)) == normalize(expected))
    wait_state(dev, 'toast-state', lambda raw: not json.loads(raw), timeout=12)
    target = expected[0]
    remaining = expected[1:]
    dev('ui-click id=snip-del-' + target['id'])
    is_confirmation = lambda raw: any(row['kind'] == 'snip-del' for row in json.loads(raw))
    wait_state(dev, 'dialogs', is_confirmation)
    if normalize(json.loads(dev('snip-state'))) != normalize(expected):
        raise RuntimeError('Opening Snippet confirmation changed the catalog')
    if state != 'delete-confirm':
        dev('dialog-press 删除')
        wait_state(dev, 'dialogs', lambda raw: not is_confirmation(raw))
        wait_state(dev, 'snip-state', lambda raw: normalize(json.loads(raw)) == normalize(remaining))
        wait_state(dev, 'toast-state', lambda raw: any(row['actionEnabled'] for row in json.loads(raw)))
        if state == 'delete-restored':
            dev('ui-click id=toast-action')
            wait_state(dev, 'snip-state', lambda raw: normalize(json.loads(raw)) == normalize(expected))
            wait_state(dev, 'toast-state', lambda raw: not any(row['actionEnabled'] for row in json.loads(raw)))

    def verify():
        rows = json.loads(dev('snip-state'))
        required = remaining if state == 'delete-undo' else expected
        if normalize(rows) != normalize(required):
            raise RuntimeError('Snippet capture no longer matches its requested deletion phase')
        if is_confirmation(dev('dialogs')) != (state == 'delete-confirm'):
            raise RuntimeError('Snippet confirmation visibility differs from requested phase')
        if any(row['actionEnabled'] for row in json.loads(dev('toast-state'))) != (state == 'delete-undo'):
            raise RuntimeError('Snippet Undo availability differs from requested phase')
        return {'snippet_deletion_phase': state, 'snippet_count': len(rows),
                'restored_original_id': target['id'] if state == 'delete-restored' else None,
                'scope': 'read-only final state checks; visual and physical acceptance remain separate'}
    verify()
    dev.finalize_capture = lambda: {'capture_state_checks': verify()}
    dev.after_capture = verify
    return 'sheet' if state == 'delete-confirm' else None
