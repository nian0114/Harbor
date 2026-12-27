"""Known Hosts desktop recipes; only disposable Vault data and real UI actions."""
import base64
from datetime import datetime
import json
from pathlib import Path
import re
import time


def prepare_known_scene(number, dev, data, *, search_query=None, app_theme=None, known_variant=None):
    if number % 2:
        raise RuntimeError('This Known Hosts scene targets Linux; macOS must use the preceding even ID')
    if search_query is not None and (number != 146 or not isinstance(search_query, str)):
        raise ValueError('Known Hosts query override requires the desktop empty-state recipe')
    from native import wait_state
    data = Path(data)
    if app_theme is not None or known_variant is not None:
        from variant_capture import APP_THEMES, KNOWN_VARIANTS, select_app_theme
        if number != 136 or app_theme not in APP_THEMES or known_variant not in KNOWN_VARIANTS:
            raise ValueError('Invalid Known Hosts theme state')
        select_app_theme(dev, app_theme)
    dev('select-sidebar 4')
    if app_theme is not None:
        wait_state(dev, 'ui-info class=KnownPage', lambda raw: len(json.loads(raw)) == 1)
    for row in json.loads(dev('known-state')):
        dev('known-del ' + row['id'])
    hosts = ['10.10.21.82', '10.10.21.84', '10.88.2.11', '10.87.102.179']
    dates = ['2026-09-18', '2026-10-02', '2026-10-14', '2026-11-01']
    lines = []
    for index, host in enumerate(hosts[:3]):
        blob = b'\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20' + bytes([index+1])*32
        lines.append(host + ' ssh-ed25519 ' + base64.b64encode(blob).decode())
    # Import-only scenes need no private key or local account lookup. Keep a
    # valid public key stable so fingerprints and evidence are reproducible.
    public = (Path(__file__).parent/'fixtures/known-hosts-ecdsa.pub').read_text()
    lines.append(hosts[3]+' '+' '.join(public.split()[:2]))
    path = data/'known_hosts-fixture';path.write_text('\n'.join(lines)+'\n')
    dev('known-import '+str(path))
    wait_state(dev,'known-state',lambda raw:len(json.loads(raw))==4)
    rows = json.loads(dev('known-state'))
    for host, date in zip(hosts,dates):
        item = next(row for row in rows if row['host']==host)
        # KnownPage displays local calendar dates. Local noon also avoids DST transitions.
        added = int(datetime.fromisoformat(date).replace(hour=12).timestamp()*1000)
        dev('setfield '+item['id']+'|added='+str(added)+'#i')
    # Let actual import feedback expire before any visual state is captured.
    wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=9)
    rows = json.loads(dev('known-state'));target = next(row for row in rows if row['host']=='10.88.2.11')
    action = (number-136)//2 if known_variant is None else {
        'grid': 0, 'card-hover': 10, 'list': 2, 'row-hover': 2, 'detail': 6}[known_variant]
    if action in (1,5):
        query = '10.88' if action==1 else ('no-such-host' if search_query is None else search_query)
        dev('ui-click id=known-search-toggle');dev('dialog-fill known-search '+query)
        wait_state(dev,'known-state',lambda raw:len(json.loads(raw))==(1 if action==1 else 0))
        # AppKit reports the editor's NSRange in UTF-16 code units.
        length = len(query.encode('utf-16-le')) // 2
        caret = f'{{{length}, 0}}'
        focus = json.loads(dev('ui-focus-info'))
        window = focus.get('window')
        if focus.get('id') != 'known-search' or not window:
            raise RuntimeError('Known Hosts search lost focus after entry')
        if length and focus.get('selection') == f'{{0, {length}}}':
            dev(f'postkey right --window {window}')
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('selection') == caret)

        def verify_search():
            current = json.loads(dev('ui-focus-info'))
            if current.get('id') != 'known-search' or current.get('window') != window:
                raise RuntimeError('Known Hosts search lost focus')
            if current.get('selection') != caret:
                raise RuntimeError('Unexpected Known Hosts search selection')
            matches = [row['host'] for row in json.loads(dev('known-state'))]
            if matches != ([target['host']] if action == 1 else []):
                raise RuntimeError('Unexpected Known Hosts search results')
            return {'query': query, 'selection': caret, 'search_window': window, 'matches': matches}

        verify_search()
        dev.finalize_capture = lambda: {'capture_state_checks': verify_search()}
    elif action==2:dev('ui-click id=known-view-toggle')
    elif action in (3,4):
        dev('ui-click id=known-sort')
        if action==4:dev('ui-click id=known-sort')
        ordered=json.loads(dev('known-state'))
        if [row['host'] for row in ordered] != (hosts[::-1] if action==3 else hosts):raise RuntimeError('Known Hosts date ordering did not change')
    elif action==6:
        dev('ui-click id=known-card-'+target['id'])
        wait_state(dev,'dialogs',lambda raw:any(d['kind']=='known-detail' for d in json.loads(raw)))
    elif action in (7,8):
        dev('ui-hover id=known-card-'+target['id']);time.sleep(.2)
        dev('ui-click id=known-delete-'+target['id'])
        wait_state(dev,'dialogs',lambda raw:any(d['kind']=='known-del' for d in json.loads(raw)))
        if action==8:
            dev('dialog-press 删除');wait_state(dev,'known-state',lambda raw:len(json.loads(raw))==3)
            wait_state(dev,'toast-state',lambda raw:any(row['actionEnabled'] for row in json.loads(raw)))
    elif action==9:
        dev('ui-click id=known-import')
        wait_state(dev,'dialogs',lambda raw:any(d['kind']=='known-import' for d in json.loads(raw)))
    elif action==10:
        dev('ui-hover id=known-card-'+target['id']);time.sleep(.22)
    elif action==11:
        dev('ui-click id=known-import');dev('dialog-fill known-import-text '+lines[2]);dev('ui-click id=known-import-submit')
        wait_state(dev,'dialogs',lambda raw:not json.loads(raw))
        wait_state(dev,'toast-state',lambda raw:any('未识别到新条目' in row['body'] for row in json.loads(raw)))
        if len(json.loads(dev('known-state')))!=4:raise RuntimeError('Duplicate import added a record')
    if known_variant == 'row-hover':
        wait_state(dev, 'ui-info class=KnownHostTableRowView', lambda raw: len(json.loads(raw)) == 4)
        dev('ui-hover class=KnownHostTableRowView')
    elif known_variant in ('grid', 'detail'):
        for row in rows:
            dev('ui-hover id=known-card-' + row['id'] + ' --leave')

    def verify_variant():
        visible = json.loads(dev('known-state'))
        if len(visible) != 4 or {row['host'] for row in visible} != set(hosts):
            raise RuntimeError('Known theme state lost fixture rows')
        page = json.loads(dev('ui-info class=KnownPage'))
        if len(page) != 1:
            raise RuntimeError('Known page is missing from the requested theme state')
        cards = json.loads(dev('ui-info class=KnownHostCard'))
        table = json.loads(dev('ui-info id=known-table'))
        in_list = known_variant in ('list', 'row-hover')
        if len(cards) != (0 if in_list else 4) or bool(table) != in_list:
            raise RuntimeError('Known grid/list state differs from requested variant')
        detail = any(row['kind'] == 'known-detail' for row in json.loads(dev('dialogs')))
        if detail != (known_variant == 'detail'):
            raise RuntimeError('Known detail visibility differs from requested variant')
        delete_alpha = None
        if known_variant == 'card-hover':
            buttons = json.loads(dev('ui-info id=known-delete-' + target['id']))
            delete_alpha = buttons[0].get('alpha', 0) if len(buttons) == 1 else 0
        return {'app_theme': app_theme, 'known_variant': known_variant,
                'theme_selection': 'requested via the existing appearance card; visual appearance still requires image review',
                'content_color': page[0].get('backgroundColor'),
                'reference_content_color': APP_THEMES[app_theme][1],
                'content_color_matches_reference': page[0].get('backgroundColor') == APP_THEMES[app_theme][1],
                'hover_delete_alpha': delete_alpha, 'known_count': 4,
                'row_hover_event': 'delivered to first actual table row; appearance pending image review' if known_variant == 'row-hover' else None,
                'scope': 'read-only requested-state checks; no pixel or physical acceptance'}
    def verify():
        if known_variant is not None:
            return verify_variant()
        if action==8:
            dev('ui-click id=toast-action');wait_state(dev,'known-state',lambda raw:len(json.loads(raw))==4)
            restored=json.loads(dev('known-state'))
            if not any(row['id']==target['id'] for row in restored):raise RuntimeError('Undo did not restore original trust identity')
        return {'known_hosts_real_import_filter_sort_detail_delete_undo': 'passed', 'known_scene_action':action}
    dev.after_capture=verify
    if known_variant is not None:
        verify_variant()
        dev.finalize_capture = lambda: {'capture_state_checks': verify_variant()}
    return {'known_hosts_fixture':{'hosts':hosts,'dates':dates,'transport':'local real import parser, no SSH connection','fingerprints':'computed by core from valid fixture public keys; prototype uses mock fingerprints','sync_state':'actual signed-out state, not mock enabled cloud sync'}}
