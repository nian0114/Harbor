"""Hosts search/list states through real UI controls and scoped hover hit tests."""
import json
import re


def prepare_host_theme(dev, theme, phase):
    from hosts_extras import seed_hosts, HOSTS
    from native import wait_state
    from variant_capture import APP_THEMES, HOST_LIST_VARIANTS, HOST_SEARCH_VARIANTS, select_app_theme
    if theme not in APP_THEMES or phase not in (*HOST_LIST_VARIANTS, *HOST_SEARCH_VARIANTS):
        raise ValueError('Unknown Hosts theme state')
    initial_tabs = [t['id'] for t in json.loads(dev('state'))['tabs']]
    select_app_theme(dev, theme)
    fixture = seed_hosts(dev)
    is_list = phase in HOST_LIST_VARIANTS
    dev('ui-click id=' + ('hosts-mode-list' if is_list else 'hosts-mode'))
    def info(selector): return json.loads(dev('ui-info ' + selector))
    def rect(raw):
        values = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', raw)]
        if len(values) != 4: raise RuntimeError('Invalid actual Hosts frame')
        return values
    def visible_ids():
        prefix = 'host-row-' if is_list else 'host-card-'
        return {row['id'].removeprefix(prefix) for row in info('class=' + ('HostRowView' if is_list else 'HostCard'))}
    expected_ids = set(fixture['host_ids'].values())
    wait_state(dev, 'ui-info class=HostsPage', lambda _: visible_ids() == expected_ids)
    hover_target = None
    search_window = None
    if not is_list:
        dev('ui-focus id=hosts-search')
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'hosts-search')
        focus = json.loads(dev('ui-focus-info'))
        search_window = focus.get('window')
        if focus.get('id') != 'hosts-search' or not search_window:
            raise RuntimeError('Cannot identify focused Hosts search window')
        if phase in ('no-match', 'clear-filter'):
            dev('dialog-fill hosts-search ???')
            wait_state(dev, 'ui-info id=hosts-empty-clear', lambda raw: len(json.loads(raw)) == 1)
            # AppKit can select the entire replacement string after dialog-fill.
            focus = json.loads(dev('ui-focus-info'))
            if focus.get('id') != 'hosts-search' or focus.get('window') != search_window:
                raise RuntimeError('Hosts search focus was lost after entry')
            if focus.get('selection') == '{0, 3}':
                dev(f'postkey right --window {search_window}')
            wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('selection') == '{3, 0}')
            if phase == 'clear-filter':
                dev('ui-click id=hosts-empty-clear')
                wait_state(dev, 'ui-info class=HostsPage', lambda _: visible_ids() == expected_ids)
    elif phase in ('row-hover', 'action-hover'):
        selector = 'id=host-row-' + fixture['host_ids']['h2']
        dev('ui-hover ' + selector)
        if phase == 'action-hover':
            row, = info(selector)
            x, y, width, height = rect(row['frame'])
            matches = []
            for button in info('class=HBtn'):
                if not row.get('window') or button.get('window') != row['window']: continue
                title = button.get('text', '').replace('\ufffc', '').strip()
                if title not in ('连接', 'Connect'): continue
                bx, by, bw, bh = rect(button['frame'])
                if x <= bx+bw/2 < x+width and by <= y+height/2 < by+bh:
                    matches.append((bx+bw/2-x, button, title))
            if len(matches) != 1: raise RuntimeError('Cannot identify the actual row connection button')
            offset, button, title = matches[0]
            reply = dev(f'ui-hover {selector} --at {offset} {height/2} --hit')
            if reply.removeprefix('OK ').strip() != 'target=HBtn':
                raise RuntimeError('capture_target_unavailable: DEBUG hover did not hit the row HBtn')
            hover_target = {'row_id': fixture['host_ids']['h2'], 'button_frame': button['frame'],
                            'button_text': title, 'window': row['window'], 'receipt': reply}

    def verify():
        expected = set() if phase == 'no-match' else expected_ids
        if visible_ids() != expected: raise RuntimeError('Hosts theme capture has the wrong visible identities')
        fields = info('id=hosts-search')
        if len(fields) != 1 or fields[0].get('text') != ('???' if phase == 'no-match' else ''):
            raise RuntimeError('Hosts search query differs from the requested state')
        clear = info('id=hosts-empty-clear')
        if bool(clear) != (phase == 'no-match'): raise RuntimeError('Hosts empty-state action visibility is wrong')
        if not is_list:
            focus = json.loads(dev('ui-focus-info'))
            if focus.get('id') != 'hosts-search' or focus.get('window') != search_window:
                raise RuntimeError('Hosts search focus was lost')
            if focus.get('selection') != ('{3, 0}' if phase == 'no-match' else '{0, 0}'):
                raise RuntimeError('Unexpected Hosts search selection: ' + str(focus.get('selection')))
        table = info('id=hosts-table')
        if bool(table) != is_list or is_list and table[0].get('rowCount') != 6:
            raise RuntimeError('Hosts grid/list mode differs from requested state')
        if is_list and sorted(row['text'] for row in info('class=HostTagLabel')) != sorted(host[6] for host in HOSTS):
            raise RuntimeError('Hosts list group tags differ from the fixture')
        if json.loads(dev('dialogs')) or info('id=host-drawer'):
            raise RuntimeError('Hosts hover unexpectedly opened a dialog or drawer')
        if [t['id'] for t in json.loads(dev('state'))['tabs']] != initial_tabs:
            raise RuntimeError('Hosts capture unexpectedly started a session')
        pages = info('class=HostsPage')
        if len(pages) != 1: raise RuntimeError('Hosts page is missing')
        return {'app_theme': theme, 'host_variant': phase, 'visible_count': len(expected),
                **({'selection': focus['selection'], 'search_window': search_window} if not is_list else {}),
                'query': fields[0]['text'], 'content_color': pages[0].get('backgroundColor'),
                'reference_content_color': APP_THEMES[theme][1], 'row_hover_target': hover_target,
                'scope': 'actual requested-state checks; colors/hover rendering/physical acceptance require image review'}
    verify()
    dev.finalize_capture = lambda: {'capture_state_checks': verify()}
    dev.after_capture = verify
    return None
