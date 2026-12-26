import json
from pathlib import Path
import re
import time


NO_MATCH = "no-match-ui-capture"
SNIPPET_CATALOG = (('更新系统', 'sudo apt update && sudo apt upgrade -y', 'global'),
                   ('Docker 清理', 'docker system prune -af --volumes', 'group:prod'),
                   ('跟踪日志', 'tail -f {{path}}', 'global'))
MAC_NATIVE_EQUIVALENTS = {54, 72, 79}  # macOS equivalents retain the original Android reference in provenance.


def section(index, *commands, sheet=False):
    return (f"select-sidebar {index}", *commands, *(('sheet',) if sheet else ()))


LOCAL = ("newtab", "wait-local")
WORKSPACE = (*LOCAL, "action split-right", "wait-workspace")
SFTP = ("tab-sel 1", "fixture-files")
SSH_LOG = ("ssh-fixture", "trust-fixture", "ssh-connect", "wait-ssh",
           r"type exit\n", "wait-ended", "select-sidebar 5")
MAC = {
    1: ("seed-hosts",),
    4: ("seed-hosts", "mode grid"),
    5: ("seed-hosts", "mode list"),
    6: ("seed-hosts", f"search {NO_MATCH}"),
    7: ("seed-hosts", "click chip-prod"),
    9: ("seed-hosts", "host-sel {host}"),
    11: ("click hosts-new", "sheet"),
    12: ("seed-hosts", "host-sel {host}", "click drawer-edit", "sheet"),
    16: LOCAL,
    17: (*LOCAL, r"type echo Analyzing repository...; sleep 10\n", "wait-output Analyzing repository..."),
    22: (*LOCAL, r"type exit\n", "wait-ended"),
    25: (*LOCAL, "fixture-find", "find-open", "find-type Harbor"),
    26: (*LOCAL, "fixture-find", "find-open", "find-type Harbor", "find-next"),
    27: WORKSPACE,
    28: (*WORKSPACE, "action focus-mode"),
    29: (*WORKSPACE, "enable-broadcast"),
    30: (*WORKSPACE, "seed-snippet", "assist on", "click assist-tab-snip"),
    31: (*WORKSPACE, "assist on", "click assist-tab-theme"),
    32: (*WORKSPACE, "assist on", "click assist-tab-auto"),
    33: (*LOCAL, "share-dialog", "sheet"),
    36: section(6, "click share-join-open", "sheet"),
    38: section(1, "seed-key"),
    39: section(1, "click kc-gen", "wait-dialog kgen", sheet=True),
    40: section(2, "seed-forward", "fwd-sw 0 on"),
    41: section(2, "click fwd-new", "wait-view ForwardForm", sheet=True),
    42: section(3, "seed-snippet", "dialog-fill snip-search Harbor"),
    43: section(3, "seed-snippet", "click snip-edit-{snippet}", "wait-dialog snip-edit", sheet=True),
    44: section(4, "ui-click id=known-more", "ui-click text=从文件导入…", "wait-open-panel"),
    46: (*SSH_LOG, "verify-log-export", "click logs-csv", "wait-save-panel"),
    47: ("seed-hosts", "tab-sel 1", "wait-view SftpHostRow"),
    49: (*SFTP, "local-pane 0 left", "local-pane 1 right"),
    54: (*SFTP, "ssh-fixture-target", "seed-target-options", "tab-sel 1", "local-pane 0 left",
         "select-note", "sftp-op 0 copy", "wait-dialog sftp-target", "sheet"),
    50: (*SFTP, "local-pane 0 left", "sftp-hidden 0 off", "filter-ui"),
    51: (*SFTP, "local-pane 0 left", "select-note", "sftp-op 0 rename", "sheet"),
    52: (*SFTP, "local-pane 0 left", "select-note"),
    53: ("seed-hosts", *SFTP, "local-pane 0 left", "wait-view SftpHostRow", f"sftp-filter 0 {NO_MATCH}"),
    56: (*SFTP, "local-pane 0 left", "local-pane 1 right", "select-note", "sftp-op 0 copy", "wait-transfer"),
    62: section(7),
    63: ("set theme light", *section(7)),
    64: (*LOCAL, "set theme ubuntu"),
    65: (*LOCAL, "set theme solarized"),
    66: ("set font_size 20", "set line_height 2.0", *section(7)),
    67: ("rdp-fixture", "trust-fixture", "vnc-fixture", "seed-palette-local", "pal-open"),
    68: ("pal-open", f"pal-type {NO_MATCH}"),
    70: ("seed-hosts", "click bell"),
    72: (*WORKSPACE, "newtab", "wait-local", "select-sidebar 9"),
    79: (*section(8), "recovery-fixture", "wait-dialog recovery-words", "sheet"),
    80: ("seed-hosts", "resize 900 900"),
    81: ("new-tab-page", "wait-view NewTabPage"),
    92: (*SFTP, "local-pane 0 left", "select-note", "sftp-op 0 rename", "sheet"),
    93: (*SFTP, "local-pane 0 left", "sftp-op 0 mkdir", "sheet"),
    94: (*SFTP, "local-pane 0 left", "select-note", "sftp-op 0 chmod", "sheet"),
    95: (*SFTP, "local-pane 0 left", "sftp-sel 0 0", "sftp-op 0 delete", "sheet"),
    96: (*SFTP, "local-pane 0 left", "sftp-op 0 selectall"),
    97: section(1, "seed-key", f"dialog-fill kc-search {NO_MATCH}"),
    98: section(2, "seed-forward", f"dialog-fill fwd-search {NO_MATCH}"),
    99: section(3, "seed-snippet", f"dialog-fill snip-search {NO_MATCH}"),
    100: section(4, "ui-click id=known-search-toggle", f"dialog-fill known-search {NO_MATCH}", "wait-toast-idle"),
    101: (*SSH_LOG, f"dialog-fill logs-search {NO_MATCH}", "wait-toast-idle"),
    102: section(6),
    112: (*LOCAL, "seed-variable", "snip-send {snippet}", "sheet"),
    120: ("seed-hosts", "host-sel {host}", "click drawer-dup"),
    121: ("import-config",),
    130: ("set font_size 20", "set line_height 2.0", "set theme solarized", "setbool autocomplete 1",
          *section(7), "click appearance-reset", "wait-view SftpToast"),
}

# These scenes use existing socket commands and real local terminal events.
MAC.update({
    18: ("watch-local", "task-ok", "wait-badge"),
    20: ("watch-local", "task-fail", "wait-badge"),
    23: (*LOCAL, "open-watch", "sheet"),
    24: (*LOCAL, "open-watch", "click watch-rule-tester", "wait-dialog watch-rule-tester", "sheet"),
    69: ("watch-local", "terminal-notification", "click bell", "wait-notification"),
    83: section(1, "click kc-menu", "wait-view VMenuItem"),
    84: section(2, "click fwd-menu", "wait-view VMenuItem"),
    85: section(3, "click snip-menu", "wait-view VMenuItem"),
    87: ("ssh-fixture", "trust-fixture", "ssh-connect", "wait-ssh", "select-sidebar 0",
         "host-sel {ssh_host}", "click drawer-del", "wait-dialog host-del", "sheet"),
    88: (*section(1), "seed-key", "delete-key", "wait-dialog kdel", "sheet"),
    89: ("ssh-fixture", "trust-fixture", "select-sidebar 2", "seed-forward-real", "fwd-sw 0 on",
         "wait-forward-listening", "delete-forward", "wait-dialog fwd-del", "sheet"),
    90: (*section(3), "seed-snippet", "delete-snippet", "wait-dialog snip-del", "sheet"),
    91: (*section(4), "seed-known", "ui-click id=known-view-toggle", "click known-del", "wait-dialog known-del", "sheet"),
    95: (*SFTP, "local-pane 0 left", "select-note", "sftp-op 0 delete", "wait-dialog sftp-deldir", "sheet"),
    113: (*section(1), "seed-key", "copy-key", "wait-view SftpToast"),
    116: (*LOCAL, "task-with-watch-off", "verify-no-notification"),
    133: ("watch-local", "terminal-notification", "click bell", "click notif-readall", "terminal-notification", "wait-notification"),
    135: (*SFTP, "local-pane 0 left", "select-note", "sftp-op 0 delete", "wait-dialog sftp-deldir", "dialog-press 删除", "wait-view SftpToast"),
})

MAC.update({
    13: ("ssh-fixture", "ssh-connect", "wait-dialog tofu", "sheet"),
    14: ("ssh-fixture-delay", "trust-fixture", "ssh-connect", "wait-connection"),
    15: ("ssh-fixture", "trust-fixture", "ssh-connect", "wait-ssh", "ssh-motd"),
    40: ("ssh-fixture", "trust-fixture", "select-sidebar 2", "seed-forward-real", "fwd-sw 0 on", "wait-forward-listening"),
    48: ("ssh-fixture-delay", "trust-fixture", "tab-sel 1", "ssh-sftp", "wait-sftp-connection"),
    55: (*SFTP, "ssh-fixture-throttle", "trust-fixture", "tab-sel 1", "ssh-sftp", "wait-sftp", "transfer-fixture", "wait-running-transfer"),
    59: ("vnc-fixture", "vnc-connect", "wait-vnc"),
    114: ("ssh-fixture-delay", "trust-fixture", "tab-sel 1", "ssh-sftp", "wait-sftp-connection", "click sftp-hidelog-0"),
    115: (*LOCAL, r"type exit\n", "wait-ended", "click ws-reconn", "wait-local"),
})

MAC.update({
    8: ("seed-hosts", "click hosts-sort", "wait-native-menu", "menu-pick 按协议"),
    45: (*SSH_LOG, "remember-latest-log", "ui-ax-press id=logs-sort"),
    82: ("click hosts-import", "wait-native-menu"),
    109: section(1, "click kc-menu", "wait-view VMenuItem", "ui-click id=vmenu-item-1", "wait-open-panel"),
    110: section(3, "click snip-menu", "wait-view VMenuItem", "ui-click id=vmenu-item-1", "wait-open-panel"),
    111: section(4, "ui-click id=known-import", "wait-dialog known-import"),
    122: ("click hosts-import", "wait-native-menu", "menu-pick 导出 JSON…", "wait-save-panel"),
    123: section(1, "seed-key", "click kc-menu", "wait-view VMenuItem", "ui-click id=vmenu-item-2", "wait-save-panel"),
    124: section(2, "seed-forward", "click fwd-menu", "wait-view VMenuItem", "ui-click id=vmenu-item-3", "wait-save-panel"),
    125: ("ssh-fixture", "trust-fixture", "select-sidebar 2", "seed-forward-real", "click fwd-menu", "wait-view VMenuItem", "ui-click id=vmenu-item-1", "wait-forward-listening"),
    126: section(1, "ui-click text=Certificate", "wait-view SftpToast"),
    134: ("watch-local", "force-focus auto", "setbool watch_focus_dnd 0", "terminal-notification", "wait-system-banner"),
})

MAC.update({
    57: ("rdp-fixture-delayed", "trust-fixture", "rdp-connect", "wait-rdp-connecting"),
    58: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp"),
    60: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp", "click rd-more", "wait-native-menu", "menu-pick 发送 Win", "wait-rdp-menu"),
    61: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp", "click rd-quality", "wait-native-menu", "menu-pick 高清", "wait-rdp-quality"),
    117: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp", "click rd-quality", "wait-native-menu", "menu-pick 高清", "wait-rdp-quality"),
    118: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp", "rd-type whoami", "postkey return", "wait-rdp-input"),
    127: ("rdp-fixture", "trust-fixture", "rdp-connect", "wait-rdp", "select-sidebar 5"),
})


MAC_BLOCKED = dict.fromkeys(
    (34, 35, 37, 103, 104, 105, 106, 107, 108, 128, 129),
    "本轮按用户决定暂缺本地同步/共享测试服务；需服务后再执行账号与共享场景",
)



def fixture_provenance(n):
    if 160 <= n <= 191:
        return [{"scope":"99ea8d6 native Workspace/Tab; disposable Local/OpenSSH sessions; real controls and motion"}]
    if 136 <= n <= 159:
        return [{"scope":"Known Hosts desktop redesign; isolated real Vault records and import parser; no sync service"}]
    steps = MAC[n]
    fixtures = []
    if 'seed-hosts' in steps:
        fixtures.append({'scope': 'six prototype-shaped isolated Vault hosts with real tunnel references',
                         'endpoints': '127.0.0.1 only; names, users, ports and groups are display fixtures',
                         'history': 'no successful remote connections or connection history are fabricated'})
    if n == 79:
        fixtures.append({'platform_variant':'macOS recovery sheet at 1400x900; SM-79 remains an Android prototype reference',
                         'scope':'disposable BIP39 words and an isolated named pasteboard; no authenticated account service'})
    if n == 72:
        fixtures.append({'platform_variant': 'macOS Sessions list, approved for this version',
                         'prototype_reference': 'SM-72 is an Android reference; macOS now has its own public Sessions navigation'})
    if n == 102:
        fixtures.append({'scope': 'actual signed-out Shared page and local empty-state component',
                         'limitation': 'prototype Pixel peer is demo content; authenticated discovery and real peer service remain unaccepted'})
    if n == 54:
        fixtures.append({'platform_variant': 'macOS native transfer target picker',
                         'prototype_reference': 'SM-54 is an Android reference; this capture exercises the macOS entry'})
    if n == 80:
        fixtures.append({'viewport': [900, 900], 'canvas': [1400, 900],
                         'composition': 'actual narrow window centered without scaling, matching prototype iframe'})
    if any(step.startswith(('ssh-fixture', 'rdp-fixture')) for step in steps):
        fixtures.append({"transport": "SSH/SFTP", "server": "macOS OpenSSH",
                         "scope": "loopback, disposable keys and data"})
    if 'vnc-fixture' in steps:
        fixtures.append({"transport": "RFB 3.8", "server": "local capture fixture",
                         "remote_content": "synthetic framebuffer"})
    if any(step.startswith('rdp-fixture') for step in steps):
        fixtures.append({"transport": "RDP over SSH", "server": "FreeRDP TLS capture fixture",
                         "remote_content": "synthetic framebuffer and input feedback",
                         "limitation": "NLA and remote operating system behavior are not exercised"})
    return fixtures


def wait_state(dev, command, predicate, timeout=6):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        state = dev(command)
        if predicate(state):
            return state
        time.sleep(0.08)
    raise RuntimeError(f"{command} did not reach the required state; last={state[:1000]}")


def verify_snippet_capture_state(dev, state):
    rows = json.loads(dev('snip-state'))
    if sorted((row.get('title'), row.get('scope')) for row in rows) != sorted(
            (title, scope) for title, _, scope in SNIPPET_CATALOG):
        raise RuntimeError('Snippet capture no longer shows the complete fixture catalog')
    if state == 'new':
        for field in ('snip-title', 'snip-body'):
            controls = json.loads(dev('ui-info id=' + field))
            if len(controls) != 1 or controls[0].get('text') != '':
                raise RuntimeError('New snippet capture has a nonempty or missing draft field: ' + field)
    return {'snippet_catalog_and_requested_state': 'passed',
            'scope': 'read-only capture state checks; no send/save/edit lifecycle exercised'}


def verify_sessions_empty_capture(dev):
    empty = json.loads(dev('ui-info id=sessions-empty'))
    cards = json.loads(dev('ui-info class=SessionCard'))
    if len(empty) != 1 or cards:
        raise RuntimeError('Sessions capture requires the actual empty state and no session cards')
    return {'actual_sessions_empty_state': 'passed',
            'scope': 'read-only state check; actual rendering and interaction require image review'}


def mac_recipe(n, dev, data, *, search_query=None, host_group=None, host_sort=None, popup_control=None, snippet_state=None, session_state=None, new_tab_state=None, app_theme=None, known_variant=None, host_variant=None):
    if app_theme is not None or known_variant is not None or host_variant is not None:
        from variant_capture import APP_THEMES, KNOWN_VARIANTS, SNIPPET_VARIANTS, HOST_LIST_VARIANTS, HOST_SEARCH_VARIANTS
        if app_theme not in APP_THEMES or not (
                n == 136 and known_variant in KNOWN_VARIANTS and host_variant is None or
                n == 42 and known_variant is None and host_variant is None and snippet_state in SNIPPET_VARIANTS or
                known_variant is None and snippet_state is None and (
                    n == 4 and host_variant in HOST_SEARCH_VARIANTS or n == 5 and host_variant in HOST_LIST_VARIANTS)):
            raise ValueError('Theme variants require an explicit matching compound state')
    if new_tab_state is not None and (n != 81 or new_tab_state not in (
            'initial', 'filtered', 'empty', 'quick-host', 'quick-user', 'focus')):
        raise ValueError('New Tab state requires its explicit New Tab recipe')
    if session_state is not None and (n != 16 or session_state != 'empty'):
        raise ValueError('Session state requires the Sessions empty-page recipe')
    if snippet_state is not None and not (app_theme is not None and n == 42) and (n, snippet_state) not in (
            (42, 'default'), (43, 'new'), (90, 'delete-confirm'), (90, 'delete-undo'), (90, 'delete-restored')):
        raise ValueError('Snippet state requires its matching page, form or deletion recipe')
    if popup_control is not None and (n != 41 or popup_control != 'fwdf-kind'):
        raise ValueError('Popup capture requires the forwarding type control')
    if search_query is not None and (n not in (6, 97, 98, 99, 101, 146) or not isinstance(search_query, str)):
        raise ValueError('Search query override is not supported for this capture recipe')
    dev.capture_query = NO_MATCH if search_query is None else search_query
    group_labels = {'all': '全部', 'prod': 'prod', 'lab': 'lab', 'local': 'local', 'tun': 'SSH 隧道'}
    sort_labels = {'name': '按名称', 'recent': '按最近连接', 'type': '按协议'}
    if host_group is not None and (n != 7 or host_group not in group_labels):
        raise ValueError('Host group override requires a supported Hosts chip recipe')
    if host_sort is not None and (n != 8 or host_sort not in sort_labels):
        raise ValueError('Host sort override requires a supported Hosts sort recipe')
    if host_variant is not None:
        from host_theme_capture import prepare_host_theme
        return prepare_host_theme(dev, app_theme, host_variant)
    if app_theme is not None and n == 42:
        from snippet_theme_capture import prepare_snippet_theme
        return prepare_snippet_theme(dev, data, app_theme, snippet_state)
    if new_tab_state is not None:
        from new_tab_capture import prepare_new_tab
        return prepare_new_tab(dev, new_tab_state)
    if n == 90 and snippet_state is not None:
        from snippet_deletion import prepare_snippet_deletion
        return prepare_snippet_deletion(dev, snippet_state)
    if n == 81 or 160 <= n <= 191:
        from workspace_extras import prepare_workspace_scene
        return prepare_workspace_scene(n,dev,data)
    if 136 <= n <= 159:
        from known_extras import prepare_known_scene
        return prepare_known_scene(n, dev, data, search_query=search_query, app_theme=app_theme, known_variant=known_variant)
    variables = {}
    dev.after_capture = lambda: (verify_sessions_empty_capture(dev) if session_state is not None else
                                 verify_snippet_capture_state(dev, snippet_state) if snippet_state is not None
                                 else verify_mac_behavior(n, dev, data, variables))
    def object_id(raw):
        match = re.search(r"\bid=(\S+)", raw)
        if not match:
            raise RuntimeError('Object command returned no ID: ' + raw)
        return match[1]
    def emit_terminal(text):
        # printf interprets octal escapes in the shell; dev-mac.sh owns wire b64.
        dev("type " + text + r"\n")
    def terminal_notification():
        emit_terminal(r"printf '\033]777;notify;Harbor capture;Task completed\007'")
        wait_state(dev, 'notifs', lambda raw: bool(json.loads(raw)))

    steps = MAC[n]
    if snippet_state == 'default':
        steps = section(3, 'seed-snippet-catalog')
    elif snippet_state == 'new':
        steps = section(3, 'seed-snippet-catalog', 'click snip-new', 'wait-dialog snip-edit', sheet=True)
    elif session_state == 'empty':
        steps = section(9, 'wait-view SessionsPage')
    for command in steps:
        if command == 'click chip-prod' and host_group is not None:
            command = 'click chip-' + group_labels[host_group]
        if command == 'menu-pick 按协议' and host_sort is not None:
            command = 'menu-pick ' + sort_labels[host_sort]
        if command == "sheet":
            # Older native sheets are not registered in the HModal registry.
            wait_state(dev, 'ui-windows', lambda raw: any(
                window.get('visible') and window.get('sheet') for window in json.loads(raw)))
            if popup_control is None:
                return "sheet"
            variables['surface'] = 'sheet'
            continue
        if command == "recovery-fixture":
            if dev("dev-words-random").strip() != "disposable recovery fixture":raise RuntimeError("Recovery fixture was not created")
        elif command == "open-watch":
            from watch_extras import open_watch, verify_watch_capture
            open_watch(dev)
            dev.finalize_capture = lambda: {'capture_state_checks': verify_watch_capture(n, dev)}
        elif command == "watch-local":
            dev('setbool watch_default_local 1')
            dev('setbool watch_focus_dnd 1')
            dev('force-focus on')
            dev('newtab')
            wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][-1].get('running'))
        elif command == 'terminal-notification':
            terminal_notification()
        elif command == 'wait-notification':
            wait_state(dev, 'notifs', lambda raw: bool(json.loads(raw)))
        elif command == 'wait-toast-idle':
            wait_state(dev, 'toast-state', lambda raw: not json.loads(raw), timeout=12)
        elif command in ('task-ok', 'task-fail'):
            status = '0' if command == 'task-ok' else '1'
            command = 'sleep 5.3' if status == '0' else "sh -c 'sleep 5.3; exit 1'"
            import shlex
            markers=r"\033]133;A\007\033]133;B\007"+command+r"\033]133;C\007"
            finish = r'''; hb_watch_exit=$?; printf '\033]133;D;%s\007' "$hb_watch_exit"'''
            emit_terminal("printf "+shlex.quote(markers)+"; "+command+finish)
        elif command == 'wait-badge':
            wait_state(dev, 'watch-badge', lambda raw: 'none' not in raw)
        elif command == 'task-with-watch-off':
            emit_terminal(r"printf '\033]777;notify;Harbor capture;Task completed\007'")
            time.sleep(.3)
        elif command == 'verify-no-notification':
            if json.loads(dev('notifs')):
                raise RuntimeError('Watch-off scene unexpectedly produced a notification')
        elif command.startswith('wait-dialog '):
            kind = command.split(' ',1)[1]
            wait_state(dev, 'dialogs', lambda raw: any(d['kind']==kind for d in json.loads(raw)))
        elif command.startswith('wait-view '):
            cls = command.split(' ',1)[1]
            wait_state(dev, 'ui-info class='+cls, lambda raw: bool(json.loads(raw)))
            if cls == 'SftpToast':
                wait_state(dev, 'toast-state', lambda raw: bool(json.loads(raw)) and
                           all(s['age'] >= .31 for s in json.loads(raw)))
                variables['surface'] = 'screen'
        elif command == 'delete-key':
            dev('kc-sel ' + variables['key'])
            dev('ui-click id=kc-del-' + variables['key'])
        elif command == 'copy-key':
            dev('kc-sel ' + variables['key'])
            dev('ui-click id=kc-copy-' + variables['key'])
        elif command == 'delete-forward':
            # Locate the actual generated rule ID using the existing state hook.
            dev('ui-click id=fwd-del-' + variables['forward'])
        elif command == 'delete-snippet':
            dev('select-sidebar 3')
            dev('ui-click id=snip-del-' + variables['snippet'])
        elif command == 'seed-known':
            variables['known'] = object_id(dev('mkobj known|host=capture.invalid|keytype=ssh-ed25519|fingerprint=SHA256:ui-capture'))
            dev('select-sidebar 4')
        elif command == 'select-note':
            # Resolve the actual path instead of assuming dot-file visibility or row zero.
            entries=json.loads(dev('sftp-entries 0'))
            index=next(row['index'] for row in entries if row['name']=='notes.md')
            dev('sftp-sel 0 '+str(index))
        elif command == 'wait-system-banner':
            status=dev('notif-auth')
            if 'notDetermined' in status:
                print('SM-134 waiting for macOS notification authorization (up to 60s)', flush=True)
                deadline = time.monotonic() + 60
                while 'notDetermined' in status and time.monotonic() < deadline:
                    time.sleep(.2)
                    status = dev('notif-auth')
            if 'authorized' not in status and 'provisional' not in status:
                raise RuntimeError('notification-permission-required: '+status)
            time.sleep(1)
            variables['surface']='notification'
        elif command == 'wait-native-menu':
            wait_state(dev,'ui-menu-info',lambda raw:bool(json.loads(raw)))
            variables['surface']='menu'
        elif command.startswith('menu-pick '):
            dev('ui-menu '+command.split(' ',1)[1])
            variables.pop('surface',None)
        elif command in ('wait-open-panel','wait-save-panel'):
            cls='NSOpenPanel' if command=='wait-open-panel' else 'NSSavePanel'
            wait_state(dev, 'ui-windows', lambda raw: any(
                window.get('visible') and window.get('class') == cls for window in json.loads(raw)))
            time.sleep(.8)
            dev('ui-panel-directory ' + str(data))
            time.sleep(.6)
            wait_state(dev, 'ui-panel-path', lambda raw: Path(raw).resolve() == data.resolve())
            time.sleep(.4)
            variables['surface']='screen'
        elif command == 'seed-forward-real':
            variables['forward']=dev('fwd-add dynamic 127.0.0.1 0 - 0 '+variables['ssh_host']).strip()
        elif command == 'wait-forward-listening':
            wait_state(dev,'fwd-mgr',lambda raw:'listen' in raw.lower() or 'running' in raw.lower())
        elif command.startswith('rdp-fixture'):
            from fixtures import RDP,SSH,Gate
            remote=RDP(data);dev.resources.callback(remote.close);remote.start()
            server=SSH(data);dev.resources.callback(server.close);server.start()
            port=server.port
            if command.endswith('delayed'):
                gate=Gate(port,delay=3);dev.resources.callback(gate.close);port=gate.port
            variables['ssh_server']=server;variables['ssh_port']=port
            variables['ssh_host']=object_id(dev(f'mkobj host|name=RDP SSH fixture|proto=ssh|address=127.0.0.1|port={port}#i|user={server.user}|auth=key|identity_file={server.key}'))
            variables['rdp_server']=remote
            variables['rdp_host']=object_id(dev(f"mkobj host|name=Local RDP fixture|proto=rdp|address=127.0.0.1|port={remote.port}#i|user=capture|os=rdp|tunnel=ssh|via={variables['ssh_host']}"))
            dev('setsecret '+variables['rdp_host']+'|password|capture')
            dev('select-sidebar 0')
        elif command == 'rdp-connect':
            wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
            dev('host-sel '+variables['rdp_host']);dev('ui-click id=drawer-connect')
        elif command == 'wait-rdp-connecting':
            wait_state(dev,'rd',lambda raw:json.loads(raw).get('useTunnel') and not json.loads(raw).get('connected'))
        elif command == 'wait-rdp':
            deadline=time.monotonic()+18
            while time.monotonic()<deadline:
                state=json.loads(dev('rd'))
                if state.get('connected') and state.get('fbW',0)>0:break
                dialogs=json.loads(dev('dialogs'))
                if any(d['kind']=='rd-cert' for d in dialogs):
                    # Only this locally generated fixture certificate is accepted.
                    dev('dialog-press 信任此证书')
                if state.get('errorShown'):
                    variables['rdp_server'].log.flush()
                    variables['rdp_server'].log.seek(0)
                    serverlog=variables['rdp_server'].log.read()[-3000:]
                    raise RuntimeError('RDP fixture connection failed: '+str(state)+'; server='+serverlog)
                time.sleep(.1)
            else:raise RuntimeError('RDP fixture did not reach a rendered desktop')
        elif command == 'wait-rdp-quality':
            wait_state(dev,'rd',lambda raw:json.loads(raw).get('quality')==2 and json.loads(raw).get('connected'))
        elif command == 'wait-rdp-menu':
            deadline=time.monotonic()+4
            while not variables['rdp_server'].menu and time.monotonic()<deadline:time.sleep(.1)
            if not variables['rdp_server'].menu:raise RuntimeError('RDP server did not receive the Windows key')
            time.sleep(.3)
        elif command == 'wait-rdp-input':
            deadline=time.monotonic()+4
            while variables['rdp_server'].last!='whoami' and time.monotonic()<deadline:time.sleep(.1)
            if variables['rdp_server'].last!='whoami':raise RuntimeError('RDP server did not receive whoami + Enter')
            time.sleep(.3)
        elif command.startswith('ssh-fixture'):
            from fixtures import SSH, Gate
            server=SSH(data, sftp_directory=data/'target' if command.endswith('target') else None)
            dev.resources.callback(server.close)
            server.start()
            port=server.port
            if command != 'ssh-fixture':
                gate=Gate(port,delay=3 if command.endswith(('delay', 'target')) else 0,
                          interval=.03 if command.endswith('throttle') else 0)
                variables['ssh_gate'] = gate
                dev.resources.callback(gate.close)
                port=gate.port
            variables['ssh_server']=server
            variables['ssh_port']=port
            variables['ssh_host']=object_id(dev(f'mkobj host|name=Local SSH fixture|proto=ssh|address=127.0.0.1|port={port}#i|user={server.user}|auth=key|identity_file={server.key}|os=ubuntu'))
            dev('select-sidebar 0')
        elif command == 'seed-target-options':
            variables['invalid_targets'] = []
            for name, proto, address in [('Not an SSH target', 'rdp', '192.0.2.1'),
                                          ('Not a saved local target', 'local', ''),
                                          ('Missing SSH address', 'ssh', '')]:
                variables['invalid_targets'].append(object_id(dev(f'mkobj host|name={name}|proto={proto}|address={address}')))
        elif command == 'trust-fixture':
            path=data/'fixture_known_hosts'
            path.write_text(f"[127.0.0.1]:{variables['ssh_port']} {variables['ssh_server'].public}\n")
            dev('select-sidebar 4');dev('known-import '+str(path))
            # Import reports success in a sheet. It belongs to fixture setup,
            # and must not obscure the target SSH/RDP state or its cert prompt.
            dialogs=json.loads(dev('dialogs'))
            if any(d['kind']=='known-import' for d in dialogs):
                dev('dialog-press 关闭')
                wait_state(dev,'dialogs',lambda raw:not any(d['kind']=='known-import' for d in json.loads(raw)))
            if n in (40,125):wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
            dev('select-sidebar 0')
        elif command == 'ssh-connect':
            if n in (14, 15):
                # Fixture preparation feedback must expire before the timed
                # handshake starts, so it cannot obscure connection chrome.
                wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
            dev('connect '+variables['ssh_host'])
        elif command == 'wait-connection':
            wait_state(dev,'ui-info class=SSHConnectionPage',lambda raw:bool(json.loads(raw)))
        elif command == 'wait-ssh':
            wait_state(dev,'gridinfo',lambda raw:bool(re.search(r'nonblank=[1-9]',raw)))
        elif command == 'ssh-motd':
            emit_terminal("printf 'Harbor isolated SSH fixture\\nAuthenticated over loopback OpenSSH\\n'")
        elif command == 'ssh-sftp':
            if n in (48,114):wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
            dev('sftp-pick 0 '+variables['ssh_host'])
        elif command == 'wait-sftp-connection':
            wait_state(dev,'sftp',lambda raw:'state=conn' in raw)
        elif command == 'wait-sftp':
            wait_state(dev,'sftp',lambda raw:'pane0: state=browse' in raw)
        elif command == 'transfer-fixture':
            # Let the real Known Hosts setup receipt expire before starting
            # the timed upload; it is not part of the transfer scene.
            wait_state(dev, 'toast-state', lambda raw:not json.loads(raw), timeout=10)
            file=data/'left'/'payload.bin'
            with file.open('wb') as f:f.truncate(16*1024*1024)
            dev('sftp-cd 0 '+str(data/'right'))
            dev('sftp-pick 1 local');dev('sftp-cd 1 '+str(data/'left'))
            dev('sftp-filter 1 payload.bin');dev('sftp-sel 1 0');dev('sftp-op 1 copy')
        elif command == 'wait-running-transfer':
            wait_state(dev,'sftp',lambda raw:':run:' in raw)
            wait_state(dev,'ui-info class=TransferProgressView',
                       lambda raw:any(.03 <= row['fraction'] < .95 for row in json.loads(raw)))
        elif command == 'vnc-fixture':
            from fixtures import VNC
            server=VNC();dev.resources.callback(server.close)
            variables['vnc_server'] = server
            variables['vnc_host']=object_id(dev(f'mkobj host|name=Local VNC fixture|proto=vnc|address=127.0.0.1|port={server.port}#i|os=vnc'))
            dev('select-sidebar 0')
        elif command == 'vnc-connect':
            dev('host-sel '+variables['vnc_host']);dev('click drawer-connect')
        elif command == 'wait-vnc':
            wait_state(dev,'rd',lambda raw:json.loads(raw).get('connected') and json.loads(raw).get('fbW',0)>0)
        elif command == "seed-new-tab-invalids":
            variables['invalid_new_tab_targets'] = []
            for spec in ['name=Saved Local|proto=local', 'name=Invalid SSH|proto=ssh|address=',
                         'name=Invalid port|proto=ssh|address=127.0.0.1|port=65536#i',
                         'name=Missing tunnel|proto=rdp|address=127.0.0.1|tunnel=ssh|via=missing']:
                variables['invalid_new_tab_targets'].append(object_id(dev('mkobj host|' + spec)))
        elif command == "seed-palette-local":
            variables['local_host'] = object_id(dev('mkobj host|name=Palette Local fixture|proto=local|os=local'))
        elif command == "seed-hosts":
            from hosts_extras import seed_hosts
            variables.update(seed_hosts(dev))
        elif command == 'seed-snippet-catalog':
            variables['snippets'] = [object_id(dev(f'mkobj snippet|title={title}|body={body}|scope={scope}|order={index}#i'))
                                    for index, (title, body, scope) in enumerate(SNIPPET_CATALOG)]
            dev('select-sidebar 3')
        elif command in {"seed-snippet", "seed-variable"}:
            body = "tail -f {{path}}" if command == "seed-variable" else "printf 'Harbor demo\\n'"
            title = "Harbor Demo"
            if n == 43:
                # Pair the real edit route with the prototype's existing item.
                title, body = "更新系统", "sudo apt update && sudo apt upgrade -y"
            response = dev(f"mkobj snippet|title={title}|body={body}|scope=global")
            variables["snippet"] = re.search(r"\bid=(\S+)", response)[1]
        elif command == "seed-key":
            variables['key'] = dev("kc-gen ed25519 harbor-demo").strip()
            dev('select-sidebar 1')
        elif command == "seed-forward":
            variables['forward'] = dev("fwd-add dynamic 127.0.0.1 0 - 0 -").strip()
        elif command == "remember-latest-log":
            rows = json.loads(dev('logs-state'))
            if not rows:
                raise RuntimeError('Expected a real connection log before filtering')
            variables['latest_log'] = rows[0]['id']
        elif command == "filter-ui":
            (data / 'left/z-other.txt').write_text('filter fixture\n')
            dev('sftp-op 0 refresh')
            wait_state(dev, 'sftp', lambda raw: 'shown=2' in raw.split('pane1:')[0])
            dev('click sftp-filter-0')
            dev('dialog-fill sftp-filterfield-0 notes')
            wait_state(dev, 'sftp', lambda raw: "filter='notes'" in raw and 'shown=1' in raw.split('pane1:')[0])
        elif command == "fixture-files":
            for side in ("left", "right"):
                (data / side).mkdir()
            (data / "left/notes.md").write_text("Harbor capture fixture\n", encoding="utf-8")
            (data / "left/.hidden").touch()
        elif command.startswith("local-pane "):
            _, pane, side = command.split()
            dev(f"sftp-pick {pane} local")
            dev(f"sftp-cd {pane} {data / side}")
            wait_state(dev, "sftp", lambda raw: str(data / side) in raw)
        elif command == "wait-transfer":
            wait_state(dev, "sftp", lambda raw: "done" in raw)
        elif command == "wait-local":
            wait_state(dev, "state", lambda raw: json.loads(raw)["tabs"][-1].get("running", False))
        elif command == "wait-ended":
            wait_state(dev, "state", lambda raw: not json.loads(raw)["tabs"][-1].get("running"))
        elif command.startswith("wait-output "):
            wait_state(dev, "gridinfo", lambda raw: command[12:28] in raw)
        elif command == "wait-workspace":
            wait_state(dev, "ws-state", lambda raw: raw.startswith("panes=2 "))
            # Wait for shell startup, before capturing an input authorization.
            wait_state(dev, "ws-state", lambda raw: ":connecting" not in raw and ":ended" not in raw)
            time.sleep(0.3)
        elif command == "enable-broadcast":
            dev('action broadcast')
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'broadcast-targets' for d in json.loads(raw)))
            dev('dialog-press 开启广播')
            wait_state(dev, 'ws-state', lambda raw: 'broadcast=1' in raw and 'targets=2' in raw)
        elif command == "fixture-find":
            dev(r"type echo Harbor Alpha; echo Harbor Bravo\n")
            wait_state(dev, "gridinfo", lambda raw: "Harbor Bravo" in raw)
        elif command == "verify-log-export":
            variables["export_verification"] = verify_mac_log_export(dev, data)
        elif command == "import-config":
            config = data / "ssh-config"
            config.write_text("Host web-01.prod\n  HostName 127.0.0.1\n  User demo\n", encoding="utf-8")
            dev(f"import-sshcfg {config}")
            wait_state(dev, "hosts", lambda raw: "web-01.prod" in raw)
            wait_state(dev, 'toast-state', lambda raw: any('已导入' in row['body'] and config.name in row['body'] for row in json.loads(raw)))
        else:
            actual=command.format(**variables)
            if search_query is not None:
                actual = actual.replace(NO_MATCH, search_query)
            if actual.startswith('click '):actual='ui-click id='+actual[6:]
            dev(actual)
    if session_state is not None:
        verify_sessions_empty_capture(dev)
    if popup_control is not None:
        controls = json.loads(dev('ui-info id=' + popup_control))
        if len(controls) != 1 or len(controls[0].get('items', [])) != 3:
            raise RuntimeError('Forwarding type popup did not expose its three choices')
        expected = controls[0]['items']
        dev('activate')
        dev('ui-pointer-click id=' + popup_control)
        wait_state(dev, 'ui-menu-info', lambda raw: [row.get('title') for row in json.loads(raw)] == expected)
        wait_state(dev, 'ui-windows', lambda raw: any(
            row.get('visible') and row.get('class') == 'NSPopupMenuWindow' for row in json.loads(raw)))
        return 'menu'
    return variables.get('surface')


def verify_mac_behavior(n, dev, data, variables):
    clipboard_evidence = {}
    if n == 13:
        from clipboard_extras import verify_fingerprint_copy
        clipboard_evidence = verify_fingerprint_copy(dev)
    terminal_style_evidence = verify_mac_terminal_style(n,dev,data) if n in (15,16,22,25,26,63,64,65) else {}
    modal_evidence = verify_mac_modal_geometry(n, dev) if n in (11, 12, 13, 33, 36, 39, 41) else {}
    component_evidence = verify_mac_vault_components(n, dev) if n in (13, 38, 40, 62) else {}
    color_evidence = verify_mac_colors(n, dev) if n in (1, 16, 63, 64, 65) else {}
    toast_evidence = verify_mac_toast_presentation(n, dev)
    terminal_evidence = verify_mac_terminal_accessibility(n, dev, data) if n in (16, 25, 27) else {}
    prompt_evidence = verify_mac_prompt_keys(n, dev, data, variables) if n in (92, 93, 112) else {}
    field_evidence = verify_mac_form_fields(n, dev) if n in (9, 11, 12, 39, 41) else {}
    sftp_visual_evidence = verify_mac_sftp_visuals(n, dev, data) if n in (49, 55, 56) else {}
    workspace_evidence = verify_mac_workspace_chrome(n, dev, data) if n in (27, 28, 29, 30, 31, 32) else {}
    share_evidence = verify_mac_share_lifecycle(n, dev) if n in (33, 36) else {}
    result = _verify_mac_behavior(n, dev, data, variables)
    result.update(terminal_style_evidence)
    result.update(clipboard_evidence)
    result.update(share_evidence)
    result.update(workspace_evidence)
    result.update(component_evidence)
    result.update(modal_evidence)
    result.update(color_evidence)
    result.update(toast_evidence)
    result.update(terminal_evidence)
    result.update(prompt_evidence)
    result.update(field_evidence)
    result.update(sftp_visual_evidence)
    if n in (59, 118):
        result.update(verify_mac_desktop_focus(n, dev, data, variables))
    if n in (9, 23, 25, 33, 67, 69):
        result.update(verify_mac_overlay_behavior(n, dev, data, variables))
    if n in (87, 88, 89, 90, 91):
        result.update(verify_mac_deletion_behavior(n, dev, data, variables))
    if n == 126:
        result.update(verify_mac_toast_lifecycle(dev))
    if n == 12:
        result.update(verify_mac_host_write_results(dev, data))
    if n == 68:
        result.update(verify_mac_palette_layout_and_toggle(dev, data))
    if n in (51, 93, 94):
        result.update(verify_mac_sftp_operation_results(n, dev, data))
    if n == 113:
        result.update(verify_mac_public_key_copy(dev, data, variables))
    if n in (46, 122, 123, 124):
        result.update(verify_mac_export_panel(n, dev, data))
    if n in (4, 45, 69):
        result.update(verify_mac_action_affordances(n, dev, data))
    if n == 80:
        result.update(verify_mac_responsive_layout(dev, data))
        result.update(verify_mac_account_extras(dev, data))
    if n in (31, 32, 62, 63, 64, 65, 66, 130):
        result.update(verify_mac_appearance(n, dev, data))
    if n in (6, 47, 53, 70, 97, 98, 99, 100, 101, 102):
        result.update(verify_mac_empty_states(n, dev))
    if n in (1,16,18,20,81):
        result.update(verify_mac_window_chrome(n,dev))
    if n in (82,83,84,85):
        result.update(verify_mac_menu(n,dev))
    if n in (1,7,80):
        result.update(verify_mac_sidebar(n,dev))
    if n in (4,5,7,8,9,12,120):
        result.update(verify_mac_hosts(n,dev,data))
    if n in (38,42,44,45,97,99,100,101):
        result.update(verify_mac_tool_pages(n,dev,data,variables))
    if n in (18,69,70,133):
        result.update(verify_mac_notification_panel(n,dev))
    if n in (57,58,59,60,61,117,118):
        result.update(verify_mac_remote_chrome(n,dev,data,variables))
    if n in (40,41,84,98,125):
        result.update(verify_mac_forward_chrome(n,dev,data))
    if n in (47,48,49,55):
        from sftp_extras import verify_sftp_chrome
        result.update(verify_sftp_chrome(n,dev,data,variables))
    if n == 14:
        from connection_extras import verify_mac_ssh_connection
        result.update(verify_mac_ssh_connection(dev,data,variables))
    if n == 25:
        result.update(verify_mac_find_bar(dev,data))
    if n in (38,79):
        from clipboard_extras import verify_copy_extras
        result.update(verify_copy_extras(n,dev,data,variables))
    if n in (17,18,20,23,24,116):
        from watch_extras import verify_watch
        result.update(verify_watch(n, dev, data))
    return result


def verify_mac_find_bar(dev, data):
    import shlex
    from find_extras import capture_prototype_find
    root = Path(__file__).resolve().parents[2]
    out = root/'.shots/ui-fixes-macos/macos'
    info = lambda selector:json.loads(dev('ui-info '+selector))
    rect = lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    state = json.loads(dev('state'))
    index = next(i for i,t in enumerate(state['tabs']) if t['running'] and t.get('cols',0)>0)
    dev('tab-sel '+str(index));dev('resize 1400 900');dev('activate')
    wait_state(dev,'state',lambda raw:json.loads(raw)['appActive'])
    # Existing overlay regressions may finish on the Vault tab. Return to the real PTY.
    if info('id=find-field'):dev('find-close')
    lines = json.loads((root/'scripts/capture-ui-diff/fixtures/find-lines.json').read_text())
    script = data/'find-lines.py'
    script.write_text('import sys\nsys.stdout.write('+repr('\x1b[3J\x1b[2J\x1b[H'+'\r\n'.join(lines)+'\r\n')+')\nsys.stdout.flush()\n')
    dev('type python3 '+shlex.quote(str(script))+r'\n')
    wait_state(dev,'gridinfo',lambda raw:'Harbor Charlie' in raw)
    ready,received = data/'find-key-ready',data/'find-key-received'
    reader = data/'find-await.py'
    append_flag,reset_flag = data/'find-append',data/'find-reset'
    updates = [(str(append_flag),'Harbor Delta\r\n'),(str(reset_flag),'\x1b[3J\x1b[2J\x1b[H'+'\r\n'.join(lines)+'\r\n')]
    reader.write_text('import os,tty,termios,sys,time,threading\nold=termios.tcgetattr(0)\ntty.setraw(0)\n'
        +'def output_updates():\n'
        +'    for flag,text in '+repr(updates)+':\n'
        +'        while not os.path.exists(flag): time.sleep(.01)\n'
        +'        sys.stdout.write(text);sys.stdout.flush()\n'
        +'threading.Thread(target=output_updates,daemon=True).start()\n'
        +'open('+repr(str(ready))+',"w").write("ready")\n'
        +'value=os.read(0,1)\ntermios.tcsetattr(0,termios.TCSADRAIN,old)\n'
        +'open('+repr(str(received))+',"wb").write(value)\n')
    dev('type python3 '+shlex.quote(str(reader))+r'\n');wait_state(dev,'state',lambda _:ready.exists())
    number = next(w['number'] for w in json.loads(dev('ui-windows')) if w['class']=='MainWindow' and w['visible'])
    key = lambda name:dev('postkey '+name+' --window '+str(number))
    def focus(selector):
        dev('ui-focus '+selector)
        wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('id')==selector.removeprefix('id='))
    def count(value):wait_state(dev,'find-count',lambda raw:raw==value)
    def sample(name):
        box = info('id=find-input-box')[0]
        path = out/('MAC-FIND-'+name+'.png');dev('snapshot-ui '+str(path))
        row={'name':name,'path':str(path.relative_to(root)),'box':box,
             'bar':info('id=find-bar')[0],'field':info('id=find-field')[0],
             'count':info('id=find-count')[0],'buttons':info('class=FindIconButton')}
        evidence['samples'].append(row);return row
    evidence={'fixture':lines,'samples':[],'keyboard':[],'scope':'real PTY with shared four-line fixture'}
    key('cmd+f');wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('id')=='find-field')
    for char in '  harbor  ':key('space' if char==' ' else char)
    count('1/3')
    for theme in ('harbor','ubuntu','solarized','light'):
        dev('set theme '+theme);focus('id=find-field')
        suffix = 'focused' if theme=='harbor' else theme
        row=sample(suffix)
        if row['box']['borderColor']!='#2f7cf6' or row['box']['shadowOpacity']!=0 or row['box']['animationKeys']:
            raise RuntimeError('Find focus lacks an immediate blue border without a halo')
        if rect(row['bar']['frame'])[3]!=42 or rect(row['box']['frame'])[2:]!=[340,27]:
            raise RuntimeError('Find bar/input does not use actual 42/340x27 geometry')
        if row['field']['fontSize']!=12.5 or row['count']['fontSize']!=11.5 or row['count']['text']!='1/3':
            raise RuntimeError('Shared fixture count or find text size differs')
        dev('ui-focus class=TerminalView')
        wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('class')=='TerminalView')
        blurred=sample('blurred' if theme=='harbor' else theme+'-blurred')
        expected={'harbor':'#242f4a','ubuntu':'#632653','solarized':'#11525f','light':'#d4dae3'}[theme]
        if blurred['box']['borderColor']!=expected:raise RuntimeError('Blur did not restore active theme border')
        for button in (('find-prev','find-next','find-close') if theme=='harbor' else ('find-next',)):
            dev('ui-hover id='+button)
            hovered=sample('hover-'+button.removeprefix('find-') if theme=='harbor' else theme+'-hover-next')
            line={'harbor':'#1a2338','ubuntu':'#4d1a3f','solarized':'#0a4552','light':'#e2e7ee'}[theme]
            actual=next(v for v in hovered['buttons'] if v['id']==button)
            if actual['backgroundColor']!=line or actual['animationKeys']:raise RuntimeError('Find icon hover is not immediate theme-line paint')
            dev('ui-hover id='+button+' --leave')
        focus('id=find-field')
    dev('set theme harbor')
    append_flag.write_text('append');count('1/4');sample('live-output')
    reset_flag.write_text('reset');count('1/3');sample('live-reset')
    evidence['live_count_transitions']=['1/3','1/4','1/3']
    key('return');count('2/3');evidence['keyboard'].append('Enter:2/3')
    key('shift+return');count('1/3');evidence['keyboard'].append('Shift-Enter:1/3')
    key('shift+return');count('3/3');sample('keyboard-wrap')
    key('return');count('1/3');evidence['keyboard'].append('wrap:3/3→1/3')
    for name,query,expected in [('no-match','no-match-fixture','0/0'),('whitespace','   ','0/0'),('long-query','a'*257,'查询过长')]:
        dev('dialog-fill find-field '+query);count(expected);sample(name)
    dev('dialog-fill find-field   harbor  ');count('1/3')
    # Every close must consume its key before the real raw PTY reads it.
    for close in ('escape','button','button-focus-escape'):
        if close=='button':dev('ui-click id=find-close')
        elif close=='button-focus-escape':
            focus('id=find-next');key('space');count('2/3');key('escape')
        else:key('escape')
        wait_state(dev,'ui-info id=find-field',lambda raw:not json.loads(raw))
        wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('class')=='TerminalView')
        if received.exists():raise RuntimeError('Find navigation/close leaked a byte into the raw PTY')
        evidence['keyboard'].append(close+':closed and terminal focused')
        if close!='button-focus-escape':
            key('cmd+f');wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('id')=='find-field')
            dev('dialog-fill find-field harbor');count('1/3')
    path=out/'MAC-FIND-closed-focus.png';dev('snapshot-ui '+str(path));evidence['closed_screenshot']=str(path.relative_to(root))
    key('1');wait_state(dev,'state',lambda _:received.exists())
    if received.read_bytes()!=b'1':raise RuntimeError('First post-close key did not reach the real PTY')
    evidence['first_post_close_byte']='31 hex (digit 1)'
    evidence['prototype']=capture_prototype_find(out.parent/'proto')
    (out/'MAC-FIND-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'find_bar_real_keyboard_focus_theme_hover_and_shared_row_counts':'passed','find_bar_extra_images':len(evidence['samples'])+1}


def verify_live_ansi_faint(style):
    """Require the real Core bit and rendered foreground, not a declared token."""
    if style.get('dimCells', 0) <= 0:
        raise RuntimeError('Real SGR2 output has no Core DIM cells')
    run = next((row for row in style['renderedRuns'] if 'VTSTYLE dim' in row['text']), None)
    if run is None:
        raise RuntimeError('Real SGR2 fixture is not visible in rendered terminal rows')
    fg = style['defaultForeground'][:3]
    bg = run['background'][:3]
    expected = [b+(f-b)*.55 for f,b in zip(fg,bg)]
    actual = run['foreground'][:3]
    if len(actual) != 3 or len(expected) != 3 or any(abs(a-e)>1e-7 for a,e in zip(actual,expected)):
        raise RuntimeError('Actual ANSI faint foreground lost background-relative contrast: '+str(run))
    return {'status':'passed', 'dimCells':style['dimCells'], 'foreground':actual,
            'expected':expected, 'background':bg, 'retainedContrast':.55,
            'semanticDim':style['semanticDim'], 'scope':'actual SGR2; semantic token equality is not asserted'}


def verify_mac_terminal_style(n, dev, data):
    """Real PTY/VT rows and native chrome; keep demo output out of acceptance."""
    import math
    import shlex
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info '+selector))
    terms = info('class=TerminalView')
    if not terms: raise RuntimeError('No real terminal or VT preview found')
    for terminal in terms:
        if terminal['fontSize'] != 13 or terminal['lineHeight'] != 1.5:
            raise RuntimeError('Startup terminal defaults differ from 13/1.5')
        if terminal['cellHeight'] != math.ceil(terminal['naturalFontHeight']*1.5):
            raise RuntimeError('Terminal stopped following actual native font metrics')
    evidence = {'metrics': terms, 'samples': [],
                'scope': 'real terminal defaults, ANSI colors and VT-row overlays; semantic demo dim is not SGR2'}
    if n == 63:
        evidence['preview_only'] = True
        (out/(key+'-terminal-style.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        return {'terminal_native_metrics_reverified':'passed','terminal_style_scope':'Paper Light settings preview; live Paper Light additionally exercised in SM-16'}
    status = {name:info('id=terminal-status-'+name)[0] for name in ('state','term','encoding','watch','scrollback')}
    if any(row['fontSize'] != 11.5 for row in status.values()): raise RuntimeError('Status text is not 11.5pt')
    if status['term']['text'] != 'xterm-256color' or status['encoding']['text'] != 'UTF-8':
        raise RuntimeError('Status no longer describes the real terminal encoding')
    rect = lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    if rect(info('id=terminal-status')[0]['frame'])[3] != 25: raise RuntimeError('Native status bar height changed')
    evidence['status'] = status
    evidence['initial_style'] = json.loads(dev('terminal-style'))
    if (evidence['initial_style']['paddingX'],evidence['initial_style']['paddingY']) != (16,14):
        raise RuntimeError('Real terminal insets are not 14x16')
    if n == 22 and '会话已结束' not in status['state']['text']: raise RuntimeError('Ended terminal status falsely reports connected')
    if n in (16,64,65):
        script = data/'terminal-style.py'
        payload = '\x1b[?25l'+''.join(f'VTSTYLE {i:03d} history\r\n' for i in range(90))
        payload += ('\x1b[31mVTSTYLE red\x1b[0m\r\n'
                    '\x1b[38;2;12;34;56mVTSTYLE truecolor\x1b[0m\r\n'
                    '\x1b[2mVTSTYLE dim\x1b[0m\r\n'
                    'VTSTYLE same VTSTYLE twice\r\nVTSTYLE unicode 中文🙂e\u0301\r\nVTSTYLE END\r\n')
        script.write_text('import sys\nsys.stdout.write('+repr(payload)+')\nsys.stdout.flush()\n')
        dev('type python3 '+shlex.quote(str(script))+r'\n')
        wait_state(dev,'gridinfo',lambda raw:'VTSTYLE END' in raw)
        def sample(suffix):
            style = json.loads(dev('terminal-style'))
            path = out/(key+'-terminal-style-'+suffix+'.png');dev('snapshot-ui '+str(path))
            evidence['samples'].append({'name':suffix,'style':style,'path':str(path.relative_to(out.parents[2]))})
            return style
        base = sample('ansi-base')
        evidence['ansi_faint'] = {'initial_theme':verify_live_ansi_faint(base)}
        if base['scrollback'] <= 0 or rect(base['thumbSlot'])[2] != 9 or rect(base['thumbPaint'])[2] != 5:
            raise RuntimeError('History thumb lost 9pt slot/5pt painted content')
        red = next(row for row in base['renderedRuns'] if 'VTSTYLE red' in row['text'])
        rgb = next(row for row in base['renderedRuns'] if 'VTSTYLE truecolor' in row['text'])
        ansi_red = {'harbor':'ff7b72', 'ubuntu':'cc0000', 'solarized':'dc322f'}[{16:'harbor',64:'ubuntu',65:'solarized'}[n]]
        if any(abs(value-expected/255)>1e-7 for value,expected in zip(red['foreground'][:3],bytes.fromhex(ansi_red))):
            raise RuntimeError('Search/terminal theme lost explicit ANSI red')
        if any(abs(value-expected/255)>1e-7 for value,expected in zip(rgb['foreground'][:3],(12,34,56))):
            raise RuntimeError('Terminal lost truecolor output')
        dev('find-open');dev('find-type VTSTYLE')
        wait_state(dev,'find-count',lambda raw:raw=='1/96')
        first = sample('find-first')
        if first['findCount'] != 96 or len([row for row in first['matchingRows'] if row['state']==2]) != 1:
            raise RuntimeError('Find count/current row does not use actual VT rows')
        dev('find-next');wait_state(dev,'find-count',lambda raw:raw=='2/96');sample('find-next')
        dev('find-prev');dev('find-prev');wait_state(dev,'find-count',lambda raw:raw=='96/96');last=sample('find-last')
        if last['scrollOffset'] >= first['scrollOffset']: raise RuntimeError('Current search row did not scroll toward real history tail')
        if n == 16:
            import io
            from PIL import Image, ImageCms
            native = out/(key+'-terminal-style-screen-native.png')
            window = dev.capture_native_window(native)
            source = Image.open(native)
            profile = source.info.get('icc_profile')
            srgb = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
            original = ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
            converted = ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB').resize((1400,900),Image.Resampling.LANCZOS)
            converted.save(out/(key+'-terminal-style-screen-srgb.png'),icc_profile=srgb.tobytes())
            frame = rect(info('class=TerminalView')[0]['frame'])
            samples = []
            for state, alpha in ((1,.16),(2,.42)):
                row = next(row for row in last['matchingRows'] if row['state']==state)
                x,y,w,h = rect(row['rect'])
                point = [round(frame[0]+x+w-20),round(900-frame[1]-frame[3]+y+h/2)]
                actual = converted.getpixel(tuple(point))
                expected = [round(fg*alpha+bg*(1-alpha)) for fg,bg in zip((240,161,58),(10,15,30))]
                samples.append({'state':state,'point':point,'expected_srgb':expected,'native_srgb':actual})
                if any(abs(a-b)>3 for a,b in zip(actual,expected)):
                    raise RuntimeError('Native window row highlight differs from CSS alpha: '+str(samples[-1]))
            evidence['native_window'] = {'window':window,'profile':ImageCms.getProfileDescription(original).strip(),'samples':samples}
        dev('find-close');sample('find-cleared')
        if n == 16:
            dev('set theme light');dev('find-open');dev('find-type VTSTYLE');dev('find-prev')
            wait_state(dev,'find-count',lambda raw:raw=='96/96');paper=sample('paper-light-find')
            evidence['ansi_faint']['paper_light'] = verify_live_ansi_faint(paper)
            dev('find-close');dev('set theme harbor')
        evidence['ansi_dim_scope'] = 'Real Core DIM and 55% foreground/background contrast verified; semantic token equality is not asserted'
    elif n in (25,26):
        style = evidence['initial_style']
        if style['findCount'] <= 0 or not style['matchingRows']: raise RuntimeError('Find scene has no actual highlighted VT rows')
    (out/(key+'-terminal-style.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'terminal_native_metrics_status_and_vt_row_style':'passed',
            'terminal_style_samples':len(evidence['samples']),
            'ansi_faint':evidence.get('ansi_faint',{'status':'not exercised by this scene'}),
            'ansi_dim_boundary':'fixed semantic dim tokens remain distinct from ANSI faint'}


def verify_mac_share_lifecycle(n, dev):
    """Signed-out/off evidence only. Live owner/viewer scenes still need the server."""
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    evidence = {'samples': [], 'scope': 'signed-out/off only; no owner/viewer success is fabricated'}
    if n == 36:
        before = len(json.loads(dev('state'))['tabs'])
        field = info('id=join-code')[0]
        if field['fontSize'] != 16 or info('id=modal-title')[0]['text'] != '加入共享会话':
            raise RuntimeError('Sharing join lost its baseline title or sixteen-point code field')
        dev('ui-focus id=join-code')
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'join-code')
        entered = ''
        for character in '123 456':
            dev('postkey ' + ('space' if character == ' ' else character))
            entered += character
            wait_state(dev, 'ui-info id=join-code', lambda raw: json.loads(raw)[0]['text'] == entered)
        field = info('id=join-code')[0]
        if field['text'] != '123 456' or field['fontSize'] != 16 or field.get('editorFontSize') != 16 or field.get('editorKern') != 4:
            raise RuntimeError('Pairing code editing changed the text or font')
        sample = out / 'SM-36-share-code-focus.png'; dev('snapshot-ui ' + str(sample))
        evidence['pairing_field'] = field
        evidence['pairing_screenshot'] = str(sample.relative_to(out.parents[2]))
        dev('dialog-fill join-code ')
        dev('ui-click id=share-join-confirm')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        raw = wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'err' and row['title'] == '加入失败' for row in json.loads(raw)))
        toasts = json.loads(raw)
        if not any(row['kind'] == 'err' and row['ttl'] == 6 and '需要链接和配对码' in row['body'] for row in toasts):
            raise RuntimeError('Invalid sharing join has no actual six-second failure feedback')
        if len(json.loads(dev('state'))['tabs']) != before:
            raise RuntimeError('Invalid sharing input opened a viewer tab')
        path = out / 'SM-36-share-invalid-join.png'; dev('snapshot-ui ' + str(path))
        evidence['toasts'] = toasts; evidence['screenshot'] = str(path.relative_to(out.parents[2]))
        (out / 'SM-36-share-lifecycle.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
        return {'invalid_share_join_actual_error_six_second_toast_without_viewer': 'passed'}
    before = len(json.loads(dev('state'))['tabs'])
    for name, close in [('done', 'ui-click id=share-done'), ('x', 'ui-click id=modal-close'), ('escape', 'postkey escape')]:
        hint = info('id=share-lifecycle-hint')
        if not hint or info('id=share-mode-row') or info('id=share-stop'):
            raise RuntimeError('Off sharing must retain the hint and hide mode/stop controls')
        if not info('id=share-done') or not info('id=modal-close'):
            raise RuntimeError('Sharing sheet has no separate Done and close actions')
        if info('id=share-enable')[0]['enabled']:
            raise RuntimeError('Signed-out sharing switch must remain disabled')
        path = out / ('SM-33-share-off-' + name + '.png')
        dev('snapshot-ui ' + str(path))
        evidence['samples'].append({'name': name, 'hint': hint, 'modal': info('class=HModal'),
            'screenshot': str(path.relative_to(out.parents[2]))})
        dev(close)
        wait_state(dev, 'ui-info class=HModal', lambda raw: not json.loads(raw))
        wait_state(dev, 'ui-windows', lambda raw: not any(w['visible'] and w['sheet'] for w in json.loads(raw)))
        if len(json.loads(dev('state'))['tabs']) != before:
            raise RuntimeError('Closing sharing dialog changed the live session set')
        dev('share-dialog')
        wait_state(dev, 'ui-info id=share-done', lambda raw: bool(json.loads(raw)))
    (out / 'SM-33-share-lifecycle.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
    return {'share_off_blue_hint_hidden_permissions_and_three_safe_closes': 'passed',
        'share_live_server_verification': 'blocked: missing test service'}


def verify_mac_forward_chrome(n,dev,data):
    import sqlite3,socket
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos';key=f'SM-{n:02}'
    info=lambda selector:json.loads(dev('ui-info '+selector))
    rect=lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    evidence={'samples':[]}
    def sample(name):
        layout = json.loads(dev('ui-layout'))  # Flush pending layout before reading frames.
        rows = info('class=ForwardTableRow')
        headers = [rect(row['frame']) for row in rows if row['header']]
        if len(headers) != 1:
            raise RuntimeError('Expected one forwarding table header')
        left, _, width, _ = headers[0]
        # FR-06 reserves the last three columns even when the first four shrink.
        if width <= 312 or left + width > layout['viewportWidth'] - 17:
            raise RuntimeError('Forward table does not fit the actual viewport')
        text = [82, width * .20, width * .22, max(76, width * .58 - 394)]
        scale = (width - 312) / sum(text)
        expected = [value * scale for value in text] + [88, 94, 130]
        for row in rows:
            columns=list(map(rect,row['columns']))
            if len(columns)!=7:raise RuntimeError('Forward table has no seven-column layout')
            x, _, w, _ = rect(row['frame'])
            if abs(x - left) > .5 or abs(w - width) > .5 or row['actionClipped']:
                raise RuntimeError('Forward row is misaligned or clips its action area')
            origin = 0
            for index, (column, target) in enumerate(zip(columns, expected)):
                if abs(column[0] - origin) > .5 or abs(column[2] - target) > .5:
                    raise RuntimeError(f'Forward column {index} violates FR-06: {column}')
                origin += target
        state={'layout':layout,'rows':rows,'bindings':info('class=NSTextField')}
        path=out/(key+'-forward-'+name+'.png');dev('snapshot-ui '+str(path))
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))});return state
    dev('select-sidebar 2')
    # Menus are tested above through their normal entries; start this section on the table.
    if info('class=VMenuItem'):dev('postkey escape')
    sample('table')
    for width in (900,640,1400):
        dev(f'resize {width} 900');sample('width-'+str(width))
    if n==41:
        def count():
            with sqlite3.connect(str(data/'vault.db')) as db:return db.execute("SELECT count(*) FROM objects WHERE type='forward' AND tombstone=0").fetchone()[0]
        before=count()
        for close in ('ui-click id=modal-close','postkey escape','ui-click id=fwdf-cancel'):
            dev('ui-click id=fwd-new');wait_state(dev,'ui-info class=ForwardForm',lambda raw:bool(json.loads(raw)))
            for field,value in [('fwdf-bind','127.0.0.1'),('fwdf-port','15432'),('fwdf-dest','db.internal'),('fwdf-dport','5432')]:
                if info('id='+field)[0]['text']!=value:raise RuntimeError('New forwarding field uses placeholder or stale default: '+field)
            if info('id=fwdf-auto')[0]['on']:raise RuntimeError('New forwarding rule auto-starts without opt-in')
            sample('new-defaults-'+str(len(evidence['samples'])))
            dev(close);wait_state(dev,'ui-info class=ForwardForm',lambda raw:not json.loads(raw))
            if count()!=before:raise RuntimeError('Cancelling new forwarding persisted a record')
        dev('ui-click id=fwd-new');wait_state(dev,'ui-info class=ForwardForm',lambda raw:bool(json.loads(raw)))
        used={int(value) for value in re.findall(r'bind=\S+:(\d+)',dev('fwd'))}
        while True:
            with socket.socket() as reservation:
                reservation.bind(('127.0.0.1',0));port=reservation.getsockname()[1]
            if port not in used:break
        dev('dialog-fill fwdf-port '+str(port));dev('ui-select fwdf-via 1')
        wait_state(dev,'ui-info id=fwdf-save',lambda raw:json.loads(raw)[0]['enabled'])
        with sqlite3.connect(str(data/'vault.db')) as db:
            db.execute("CREATE TRIGGER deny_forward_create BEFORE INSERT ON objects WHEN NEW.type='forward' BEGIN SELECT RAISE(ABORT,'denied'); END")
        try:
            dev('ui-click id=fwdf-save')
            wait_state(dev,'ui-info id=fwdf-err',lambda raw:bool(json.loads(raw)) and '保存转发规则失败' in json.loads(raw)[0]['text'])
            if count()!=before or not info('class=ForwardForm') or info('id=fwdf-port')[0]['text']!=str(port):
                raise RuntimeError('Failed forwarding save discarded the draft or created a rule')
            sample('save-failed')
        finally:
            with sqlite3.connect(str(data/'vault.db')) as db:db.execute('DROP TRIGGER deny_forward_create')
        dev('ui-click id=fwdf-save');wait_state(dev,'ui-info class=ForwardForm',lambda raw:not json.loads(raw))
        if count()!=before+1:raise RuntimeError('Forward save retry did not persist exactly once')
        evidence['default_values_safe_close_and_failed_save_retry']='passed'
        sample('retry-saved')
    (out/(key+'-forward.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'forward_columns_defaults_and_safe_form_lifecycle':'passed'}


def verify_mac_remote_chrome(n,dev,data,variables):
    import io,sqlite3
    from PIL import Image,ImageCms
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    key=f'SM-{n:02}';info=lambda sel:json.loads(dev('ui-info '+sel))
    rect=lambda text:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',text)))
    evidence={'samples':[]}
    def inspect():
        state={'layout':json.loads(dev('ui-layout')),'rd':json.loads(dev('rd'))}
        if n==57:
            state['log']=info('id=rd-stage-log')[0]
            return state
        state.update({'surface':info('class=RdFrameSurface')[0],'canvas':info('class=RdCanvasView')[0],
                      'capabilities':info('id=rd-sec')[0],'quality':info('id=rd-quality')[0]})
        surface=state['surface'];focused=surface['focused']
        x,y,w,h=rect(state['canvas']['imageFrame']);sx,sy,sw,sh=rect(surface['frame'])
        spread=2 if focused else 0
        if max(abs(sx-x+spread),abs(sy-y+spread),abs(sw-w-spread*2),abs(sh-h-spread*2))>.5:
            raise RuntimeError('Local remote frame no longer follows the actual framebuffer: '+str(state))
        if surface['cornerRadius']!=(10 if focused else 8) or surface['shadowRadius']!=20 or surface['shadowOffsetY']!=-10 or abs(surface['shadowAlpha']-.5)>.001 or surface['animations'] or surface['masksToBounds']:
            raise RuntimeError('Remote frame local radius/shadow/instant focus differs: '+str(surface))
        if state['capabilities']['fontSize']!=12 or state['capabilities']['textColor']!='#7db8f2':
            raise RuntimeError('Remote capability text lacks readable 12pt blue contrast')
        if any(word in state['capabilities']['text'] for word in ('NLA','VncAuth','Tight','TLS')):
            raise RuntimeError('The UI advertises a fixed backend description as negotiated capability')
        return state
    def sample(name):
        state=inspect();path=out/(key+'-remote-'+name+'.png');dev('snapshot-ui '+str(path))
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))});return state
    evidence['initial']=inspect()
    if n==57:
        width=evidence['initial']['log']['alignmentWidth']
        # Text field draws inside 18pt padding on each side of the 430pt card.
        if abs(width-394)>1:raise RuntimeError('Connecting log is not inside the 430pt stage card: '+str(evidence['initial']['log']))
    else:
        sample('initial')
        if n in (61,117):
            state=evidence['initial']['rd']
            if state['quality']!=2 or state['activeQuality']!=1 or '下次连接生效' not in state['qualityHint']:
                raise RuntimeError('RDP quality incorrectly claims to reconfigure the current connection')
        if n==59:
            server=variables['vnc_server'];before=len(server.encoding_requests)
            dev('ui-select rd-quality 2')
            wait_state(dev,'rd',lambda raw:len(server.encoding_requests)>before)
            enc=server.encoding_requests[-1]
            if not all(code in enc for code in (16,5,0)) or 7 in enc:
                raise RuntimeError('High VNC preset did not reach the actual RFB peer: '+str(enc))
            if '已发送 VNC' not in json.loads(dev('rd'))['qualityHint']:raise RuntimeError('VNC has no request feedback')
            evidence['vnc_high_actual_set_encodings']=enc
            sample('vnc-quality-request')
            dev('pal-open');wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('id')=='pal-field');sample('unfocused')
            dev('postkey escape');wait_state(dev,'ui-focus-info',lambda raw:json.loads(raw).get('class')=='RdCanvasView')
            focused=sample('focused')
            path=out/(key+'-remote-native.png');window=dev.capture_native_window(path)
            source=Image.open(path);profile=source.info.get('icc_profile');srgb=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
            original=ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
            image=ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB').resize((1400,900),Image.Resampling.LANCZOS)
            dest=out/(key+'-remote-srgb.png');image.save(dest,icc_profile=srgb.tobytes())
            x,y,w,h=rect(focused['canvas']['imageFrame']);point=(round(x-1),round(900-y-h/2));pixel=image.getpixel(point)
            if max(abs(a-b) for a,b in zip(pixel,(47,124,246)))>3:raise RuntimeError('Actual WindowServer focus spread is absent: '+str((point,pixel)))
            shade=image.getpixel((round(x-6),point[1]));evidence['system_pixels']={'focus':pixel,'shadow':shade,'native':str(path.relative_to(out.parents[2])),'srgb':str(dest.relative_to(out.parents[2])),'profile':ImageCms.getProfileDescription(original).strip()}
            if sum(shade)>=sum((16,20,31))-2:raise RuntimeError('Remote shadow is absent outside the real frame: '+str(shade))
            server.close()
            wait_state(dev,'rd',lambda raw:not json.loads(raw)['connected'])
            if '已连接' in json.loads(dev('rd'))['capabilities']:raise RuntimeError('Disconnected VNC retains a connected capability label')
            sample('vnc-disconnected')
        if n==117:
            host=variables['rdp_host']
            with sqlite3.connect(str(data/'vault.db')) as db:
                db.execute(f"CREATE TRIGGER deny_remote_quality BEFORE UPDATE ON objects WHEN OLD.id='{host}' BEGIN SELECT RAISE(ABORT,'denied'); END")
            try:
                dev('ui-select rd-quality 0')
                state=json.loads(dev('rd'))
                if state['quality']!=2 or info('id=rd-quality')[0]['selected']!=2:raise RuntimeError('Failed quality save changed the live selection')
                if not any('无法保存画质' in row['body'] for row in json.loads(dev('toast-state'))):raise RuntimeError('Quality save failure has no visible error')
                sample('quality-save-failed')
            finally:
                with sqlite3.connect(str(data/'vault.db')) as db:db.execute('DROP TRIGGER deny_remote_quality')
            for index in (0,1,2):
                dev('ui-select rd-quality '+str(index));state=json.loads(dev('rd'))
                if state['activeQuality']!=1:raise RuntimeError('RDP current preset changed before reconnect')
            sample('quality-three-presets')
            previous=json.loads(dev('state'));dev('tab-close '+str(previous['sel']))
            wait_state(dev,'dialogs',lambda raw:any(d['kind']=='close-tab' for d in json.loads(raw)))
            dev('postkey escape');wait_state(dev,'dialogs',lambda raw:not json.loads(raw))
            cancelled=json.loads(dev('state'))
            if [t['id'] for t in cancelled['tabs']] != [t['id'] for t in previous['tabs']] or not json.loads(dev('rd'))['connected']:
                raise RuntimeError('Cancelling disconnect changed the live remote target')
            evidence['native_disconnect_escape_preserves_actual_session']='passed'
            dev('tab-close '+str(previous['sel']))
            wait_state(dev,'dialogs',lambda raw:any(d['kind']=='close-tab' for d in json.loads(raw)));dev('dialog-press 关闭')
            wait_state(dev,'state',lambda raw:len(json.loads(raw)['tabs'])==len(previous['tabs'])-1)
            dev('connect '+host)
            wait_state(dev,'rd',lambda raw:json.loads(raw).get('connected'))
            state=json.loads(dev('rd'))
            if state['quality']!=2 or state['activeQuality']!=2:raise RuntimeError('Saved RDP preset did not reach the new connection')
            sample('rdp-reconnected-preset')
            evidence['rdp_quality_failure_retry_and_next_connection']='passed'
    (out/(key+'-remote.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'remote_local_chrome_and_protocol_quality_feedback':'passed'}


def verify_mac_workspace_chrome(n, dev, data):
    """Measure real split surfaces and route the first native key after actions."""
    import shlex
    out = Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info '+selector))
    rect = lambda value: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', value)))
    evidence = {'panes': info('class=WorkspacePaneView'), 'buttons': info('class=TBtn'),
                'layout': json.loads(dev('ui-layout')), 'search': info('id=assist-search'),
                'descriptions': info('class=VWrappingLabel'), 'samples': []}
    if not evidence['layout']['assistRequested'] or not evidence['layout']['assistVisible']:
        raise RuntimeError('New multi-pane Workspace did not default to visible Assist')
    if len(evidence['search'])!=1 or rect(evidence['search'][0]['frame'])[2:] != [225,31]:
        raise RuntimeError('Assist search does not retain its 225x31pt content box')
    for label in evidence['descriptions']:
        if abs(label.get('minimumLineHeight',0)-19.55)>.001:raise RuntimeError('Assist description line height differs')
    for pane in evidence['panes']:
        x,y,w,h = rect(pane['paneLocalFrame']); _,_,mw,mh = rect(pane['marginRect'])
        if max(abs(x-6),abs(y-6),abs(mw-x-w-6),abs(mh-y-h-6)) > .25:
            raise RuntimeError('Workspace pane lost its four 6pt insets: '+str(pane))
        if pane.get('paneHeadHeight') != 31 or pane.get('cornerRadius') != 8 or pane.get('borderWidth') != 1.5:
            raise RuntimeError('Pane head/border geometry differs: '+str(pane))
        if pane.get('insetWidth') != 1 or abs(pane.get('insetAlpha',0)-.2) > .001 or pane.get('insetAnimations'):
            raise RuntimeError('Broadcast inset layer geometry/instant update differs: '+str(pane))
        if pane.get('insetHidden') == (n == 29):raise RuntimeError('Actual broadcast inset visibility differs')
        if pane['broadcastInsetVisible'] != (n == 29):
            raise RuntimeError('Broadcast inset does not reflect authorized targets')
    for button in evidence['buttons']:
        if button['id'].startswith('pane-') and button.get('iconWidth',0) != 13:
            raise RuntimeError('Compact pane action icon is not 13pt')
    if n in (28,31,32):
        checks = [('assist-toggle', 'ui-click id=ws-assist'), ('focus-toggle', 'ui-click id=ws-focus')]
        if n in (31,32): checks += [('assist-tab', 'ui-click id=assist-tab-theme')]
        for label, action in checks:
            # Keep Assist accessible for its tab action.
            if label == 'assist-tab': dev('assist on')
            dev('find-close')
            ready = data/('workspace-'+label+'-ready'); received = data/('workspace-'+label+'-key')
            code = ('import os,tty,termios; old=termios.tcgetattr(0); tty.setraw(0); '
                    f'open({str(ready)!r},"w").write("ready"); byte=os.read(0,1); '
                    'termios.tcsetattr(0,termios.TCSADRAIN,old); '
                    f'open({str(received)!r},"wb").write(byte)')
            dev('type python3 -c '+shlex.quote(code)+r'\n')
            wait_state(dev,'state',lambda _:ready.exists())
            dev('find-open');dev('find-type focus-fixture')
            dev(action)
            focus=json.loads(dev('ui-focus-info'))
            if focus.get('class')!='TerminalView':raise RuntimeError('Workspace action left keyboard in Find: '+str(focus))
            dev('postkey space')
            wait_state(dev,'state',lambda _:received.exists() and received.stat().st_size>0)
            if received.read_bytes()!=b' ':raise RuntimeError('First key missed original PTY after '+label)
            path=out/(key+'-workspace-'+label+'.png');dev('snapshot-ui '+str(path))
            evidence['samples'].append({'name':label,'screenshot':str(path.relative_to(out.parents[2])),'focus':focus,'received':'20'})
            dev('find-close')
    if n in (31,32):
        dev('assist on');dev('ui-click id=assist-tab-'+('auto' if n==32 else 'theme'))
    picker_checks = verify_mac_workspace_picker(dev, data) if n == 27 else {}
    (out/(key+'-workspace.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {**picker_checks, 'workspace_four_insets_and_authorized_broadcast_halo':'passed',
            **({'workspace_actions_first_native_key_reaches_original_pty':'passed'} if n in (28,31,32) else {})}


def verify_mac_workspace_picker(dev, data):
    """Ordinary picker creates two authenticated SSH sessions, with honest endpoints."""
    import shlex
    from fixtures import SSH
    fixture=data/'workspace-picker';fixture.mkdir()
    server=SSH(fixture);dev.resources.callback(server.close);server.start()
    hosts=[]
    for index in (1,2):
        raw=dev(f'mkobj host|name=Workspace SSH {index}|proto=ssh|address=127.0.0.1|port={server.port}#i|user={server.user}|auth=key|identity_file={server.key}')
        hosts.append(re.search(r'\bid=(\S+)',raw).group(1))
    known=fixture/'known-hosts';known.write_text(f'[127.0.0.1]:{server.port} {server.public}\n')
    dev('select-sidebar 4');dev('known-import '+str(known))
    if any(d['kind']=='known-import' for d in json.loads(dev('dialogs'))):
        dev('dialog-press 关闭');wait_state(dev,'dialogs',lambda raw:not json.loads(raw))
    dev('ui-click id=tab-new');wait_state(dev,'ui-menu-info',lambda raw:bool(json.loads(raw)))
    dev('ui-menu new-tab-workspace')
    wait_state(dev,'dialogs',lambda raw:any(d['kind']=='ws-pick' for d in json.loads(raw)))
    for host in hosts:dev('ui-click id=pick-'+host)
    dev('dialog-press 创建 Workspace')
    wait_state(dev,'ws-state',lambda raw:raw.startswith('panes=2 '))
    wait_state(dev,'ui-info class=TerminalView',lambda raw:len(json.loads(raw))==2)
    wait_state(dev,'ws-state',lambda raw:':connecting' not in raw and ':ended' not in raw)
    initial_layout=json.loads(dev('ui-layout'))
    initial_focus=json.loads(dev('ui-ax class=TerminalView'))
    if [row['focused'] for row in initial_focus] != [True,False]:raise RuntimeError('SSH completion stole first-session keyboard focus: '+str(initial_focus))
    if initial_layout['focusedPane']!=0:raise RuntimeError('Picker did not preserve first-session focus')
    for index in (0,1):
        dev('ws-focus-pane '+str(index))
        wait_state(dev,'gridinfo',lambda raw:bool(re.search(r'nonblank=[1-9]',raw)))
        marker=fixture/f'connected-{index}'
        dev('type printf authenticated > '+shlex.quote(str(marker))+r'\n')
        wait_state(dev,'state',lambda _:marker.exists())
        if marker.read_text()!='authenticated':raise RuntimeError('SSH picker routed to the wrong process')
    dev('ws-focus-pane 0');dev('resize 1400 900')
    wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    dev('snapshot-ui '+str(out/'SM-27-workspace-dual-ssh.png'))
    state=json.loads(dev('state'));layout=json.loads(dev('ui-layout'))
    if state['tabs'][state['sel']]['title']!='Workspace' or not layout['assistVisible']:
        raise RuntimeError('Picker lost confirmed Workspace defaults')
    evidence={'state':state,'layout':layout,'initial_layout':initial_layout,'initial_focus':initial_focus,'hosts':hosts,'port':server.port,'real_ssh_markers':[str(fixture/f'connected-{i}') for i in (0,1)]}
    (out/'SM-27-workspace-picker.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'workspace_normal_picker_two_real_ssh_sessions':'passed'}


def verify_mac_notification_panel(n,dev):
    """Read actual panel geometry and exercise real PTY notification states."""
    import io
    from PIL import Image,ImageCms
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos';out.mkdir(parents=True,exist_ok=True)
    key=f'SM-{n:02}';evidence={'samples':[]}
    info=lambda selector:json.loads(dev('ui-info '+selector))
    rect=lambda row:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',row['frame'])))
    def open_panel():
        if not info('id=notification-panel'):
            dev('ui-click id=bell')
            wait_state(dev,'ui-info id=notification-panel',lambda raw:bool(json.loads(raw)))
    def inspect():
        state={'layout':json.loads(dev('ui-layout')),'panel':info('id=notification-panel')[0],
               'header':info('id=notif-header')[0],'title':info('id=notif-title')[0],
               'buttons':info('id=notif-readall')+info('id=notif-clear'),
               'scroll':info('id=notif-scroll')[0],'rows':info('id=notif-item'),
               'row_titles':info('id=notif-row-title'),'bodies':info('id=notif-row-body'),
               'times':info('id=notif-row-time'),'tiles':info('id=notif-row-tile'),
               'items':json.loads(dev('notifs'))}
        p=state['panel'];x,y,w,h=rect(p);layout=state['layout']
        if w!=min(380,layout['viewportWidth']-24) or h>min(480,layout['viewportHeight']-62) or abs(x+w-layout['viewportWidth']+12)>.5 or abs(y+h-layout['viewportHeight']+50)>.5:
            raise RuntimeError('Notification panel lost its real anchor or bounds: '+str(state))
        if p['masksToBounds'] or p['shadowRadius']!=25 or p['shadowOpacity']==0 or abs(p['shadowColorAlpha']-.28)>.001:
            raise RuntimeError('Panel shadow is clipped or has incorrect metrics: '+str(p))
        if not state['scroll']['documentFlipped']: raise RuntimeError('Notification document is no longer top-to-bottom')
        for button in state['buttons']:
            bw,bh=rect(button)[2:];padded=list(map(float,re.findall(r'-?\d+(?:\.\d+)?',button['paddedSize'])))
            if [bw,bh]!=padded or abs(rect(state['header'])[3]-bh-16)>.5:
                raise RuntimeError('Notification header lost measured 5x10 small-button padding: '+str(button))
        if [body['text'] for body in state['bodies']] != [item['body'] for item in state['items']]:
            raise RuntimeError('Visible notification bodies differ from the actual event summaries')
        for body in state['bodies']:
            if body['fontSize']!=12 or abs(body.get('minimumLineHeight',0)-17.4)>.01 or abs(body.get('maximumLineHeight',0)-17.4)>.01:
                raise RuntimeError('Notification paragraph is not 12/17.4: '+str(body))
        for tile in state['tiles']:
            if rect(tile)[2:]!=[30,30]:raise RuntimeError('Notification kind tile lost its 30pt size')
        for row in state['rows']:
            if abs(rect(row)[2]-rect(state['scroll'])[2])>.5 or row['cornerRadius']!=9 or row['animations']:
                raise RuntimeError('Notification row lost its full width or immediate style: '+str(row))
        return state
    def sample(name):
        path=out/f'{key}-notify-{name}.png';dev('snapshot-ui '+str(path));state=inspect()
        size=(state['layout']['viewportWidth'],state['layout']['viewportHeight'])
        if Image.open(path).size!=size:raise RuntimeError('Panel capture has the wrong actual viewport')
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))})
        return state
    def system(name):
        path=out/f'{key}-notify-{name}-native.png';window=dev.capture_native_window(path)
        source=Image.open(path);profile=source.info.get('icc_profile');srgb=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
        if not profile and source.info.get('srgb') is None: raise RuntimeError('Native notification PNG has no color profile')
        original=ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
        converted=ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB').resize((1400,900),Image.Resampling.LANCZOS)
        dest=out/f'{key}-notify-{name}-srgb.png';converted.save(dest,icc_profile=srgb.tobytes())
        evidence[name+'_system']={'window':window,'native':str(path.relative_to(out.parents[2])),
            'srgb':str(dest.relative_to(out.parents[2])),'profile':ImageCms.getProfileDescription(original).strip()}
        return converted
    open_panel();initial=sample('initial')
    if n==70:
        shown=system('shadow-open');px,py,pw,ph=rect(initial['panel'])
        dev('ui-click id=bell');wait_state(dev,'ui-info id=notification-panel',lambda raw:not json.loads(raw))
        closed=system('shadow-closed');samples=[]
        for distance in (4,8,16,24,40):
            point=(round(px+pw/2),round(900-py+distance));front=shown.getpixel(point);back=closed.getpixel(point)
            samples.append({'point':point,'distance':distance,'open':front,'closed':back,'darkening':max(b-a for a,b in zip(front,back))})
        if not any(row['darkening']>=3 for row in samples):raise RuntimeError('No real notification-panel shadow is visible outside its edge: '+str(samples))
        evidence['system_shadow_samples']=samples;open_panel()
    if n==133:
        if not initial['rows'][0]['unread']:raise RuntimeError('Mixed notification scene has no unread first item')
        dev('ui-hover id=notif-item');hover=sample('unread-hover')
        if hover['rows'][0]['backgroundColor']!='#e5effc':raise RuntimeError('Unread hover differs from #e5effc')
        native=system('unread-hover');rx,ry,rw,rh=rect(hover['rows'][0]);point=(round(rx+rw-8),round(900-ry-rh/2))
        color=native.getpixel(point)
        if any(abs(a-b)>2 for a,b in zip(color,(229,239,252))):raise RuntimeError('Actual unread-hover sRGB pixels differ: '+str((point,color)))
        evidence['unread_hover_pixel']={'point':point,'actual':color,'expected':[229,239,252]}
        dev('set ui_theme dark');dark=sample('unread-hover-dark')
        if dark['rows'][0]['backgroundColor']!='#2b3a55':raise RuntimeError('Unread hover did not follow the dark palette')
        dev('set ui_theme light');dev('ui-hover id=notif-item --leave');sample('unread-restored')
        dev('ui-click id=notif-readall');read=sample('all-read')
        if any(row['unread'] for row in read['items']):raise RuntimeError('Read all left unread notifications')
        dev('ui-hover id=notif-item');hover=sample('read-hover')
        if hover['rows'][0]['backgroundColor']!='#f2f5f9':raise RuntimeError('Read hover differs from #f2f5f9')
        native=system('read-hover');rx,ry,rw,rh=rect(hover['rows'][0]);point=(round(rx+rw-8),round(900-ry-rh/2));color=native.getpixel(point)
        if any(abs(a-b)>2 for a,b in zip(color,(242,245,249))):raise RuntimeError('Actual read-hover sRGB pixels differ: '+str((point,color)))
        evidence['read_hover_pixel']={'point':point,'actual':color,'expected':[242,245,249]}
        dev('ui-hover id=notif-item --leave')
        before=len(read['items'])
        body='Long notification message that wraps at the actual panel width. '*4
        command="for i in {1..12}; do printf '\\033]777;notify;Notification layout %s;"+body+"\\007' \"$i\"; done"
        dev('type '+command+r'\n')
        wait_state(dev,'notifs',lambda raw:len(json.loads(raw))==before+12)
        many=sample('many-wrapped-messages')
        if rect(many['panel'])[3]!=480 or many['scroll']['documentHeight']<=rect(many['scroll'])[3]:raise RuntimeError('Long notification list did not reach max480 with a scrollable document')
        if not many['row_titles'][0]['text'].startswith('Notification layout 12 · '):raise RuntimeError('Newest real PTY message is not first')
        dev('ui-scroll id=notif-scroll --edge bottom');sample('scrolled-bottom')
        dev('ui-scroll id=notif-scroll --edge top');sample('scrolled-top')
        evidence['twelve_actual_pty_notifications_wrap_and_scroll']='passed'
    for width,height,name in [(640,480,'narrow-short'),(1400,480,'short'),(1400,900,'restored')]:
        dev(f'resize {width} {height}')
        wait_state(dev,'ui-layout',lambda raw:json.loads(raw)['viewportWidth']==width and json.loads(raw)['viewportHeight']==height)
        sample(name)
    if n==133:
        dev('ui-click id=notif-clear');empty=sample('cleared-empty')
        if empty['items'] or rect(empty['panel'])[3]>=180:raise RuntimeError('Clear did not shrink the panel to its centered empty state')
    (out/f'{key}-notify.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'notification_panel_geometry_states_and_live_content':'passed','notification_panel_auxiliary_samples':len(evidence['samples'])}


def verify_mac_tool_pages(n, dev, data, variables):
    """Measure real tool pages, then exercise the visible search semantics."""
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    rect = lambda row: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', row['frame'])))
    evidence = {'samples': []}
    section, field, table_id = ((1,'kc-search','kc-table') if n in (38,97) else
        (3,'snip-search',None) if n in (42,99) else
        (4,'known-search','known-table') if n in (44,100) else (5,'logs-search','logs-table'))
    if n == 44:
        dev('ui-panel-cancel')
        wait_state(dev,'ui-windows',lambda raw:not any(w.get('visible') and w.get('class')=='NSOpenPanel' for w in json.loads(raw)))
    dev('select-sidebar ' + str(section))
    query = info('id=' + field)[0]['text']

    def inspect():
        state = {'layout':json.loads(dev('ui-layout')), 'search':info('id=' + field),
                 'cards':info('class=SnippetCard'), 'codeBoxes':info('id=snippet-code-box'), 'tables':info('id=' + table_id) if table_id else [],
                 'rows':info('class=VTableRowView'), 'text':info('class=NSTextField')}
        for table in state['tables']:
            columns=table['columns']; width=table['clipWidth']
            if width <= 0 or abs(sum(c['width'] for c in columns)-width)>.5:
                raise RuntimeError('Tool columns do not fill the actual clip: '+str(table))
            action=114 if section==1 else 60 if section==4 else 0
            equal=(width-action)/(len(columns)-(1 if action else 0))
            if any(abs(c['width']-equal)>.5 for c in (columns[:-1] if action else columns)):
                raise RuntimeError('Tool columns lost their equal fixed layout: '+str(table))
        if state['rows'] and state['rows'][-1].get('hasBottomSeparator'):
            raise RuntimeError('The last tool row still has a bottom rule')
        for card in state['cards']:
            if card['masksToBounds'] or card['shadowRadius']!=1 or abs(card['shadowAlpha']-.05)>.001:
                raise RuntimeError('Snippet shadow is missing or clipped: '+str(card))
            x,y,w,h=rect(card)
            if abs(x-218)>1 and state['layout']['viewportWidth']==1400:
                raise RuntimeError('Snippet lost its 18pt outer gutter: '+str(card))
        for card,code_box in zip(state['cards'],state['codeBoxes']):
            x,y,w,h=rect(card);cx,cy,cw,ch=rect(code_box)
            if abs(cx-x-17)>.5 or abs(cw-w+34)>.5:
                raise RuntimeError('Snippet content lost its 1pt border plus 16pt inner gutter: '+str((card,code_box)))
        for label in state['text']:
            if label.get('text','').startswith('SHA256:') and (label['fontSize']!=12.5 or not label['monospace'] or label['textColor']!='#1c2333'):
                raise RuntimeError('Tool fingerprint lost its mono12.5/text styling: '+str(label))
        return state

    def sample(name):
        path=out/(key+'-tools-'+name+'.png')
        dev('snapshot-ui '+str(path));state=inspect()
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))})
        return state

    sample('initial')
    dev('dialog-fill '+field+'   ')
    sample('blank-query')
    if section==4 and n==44:
        from fixtures import command
        path=data/'tool-known-key'
        command(['/usr/bin/ssh-keygen','-q','-t','ed25519','-N','','-f',str(path)])
        public=Path(str(path)+'.pub').read_text().strip()
        source=data/'tool_known_hosts';source.write_text('tool-layout.invalid '+public+'\n')
        dev('known-import '+str(source))
        dev('dialog-fill known-search  SSH-ED25519 ')
        rows=json.loads(dev('known-state'))
        if not any('tool-layout.invalid' in str(row) for row in rows):
            raise RuntimeError('Known type search did not match the imported real public key')
        sample('real-key-type-search')
        evidence['known_type_trimmed_search']='passed'
    if n==42:
        import io
        from PIL import Image, ImageCms
        original_path=out/(key+'-tools-shadow-native.png')
        dev.capture_native_window(original_path)
        source=Image.open(original_path);profile=source.info.get('icc_profile')
        srgb=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
        if not profile and source.info.get('srgb') is None: raise RuntimeError('Snippet system capture has no color profile')
        original=ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
        screen=ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB').resize((1400,900),Image.Resampling.LANCZOS)
        screen.save(out/(key+'-tools-shadow-srgb.png'),icc_profile=srgb.tobytes())
        samples=[]
        for card in info('class=SnippetCard'):
            x,y,w,h=rect(card);bottom=round(900-y);middle=round(x+w/2)
            if bottom>880: continue
            values=[screen.getpixel((middle,bottom+delta)) for delta in range(1,10)]
            samples.append({'frame':card['frame'],'below_edge_rgb':values,'drop':max(sum(values[-1])-sum(v) for v in values[:5])})
        if not any(row['drop']>=2 for row in samples): raise RuntimeError('No visible snippet shadow outside its system-window card edge: '+str(samples))
        evidence['system_shadow_samples']=samples
        evidence['system_shadow_profile']=ImageCms.getProfileDescription(original).strip()
    if n==42:
        import sqlite3
        source=data/'single-snippet.json'
        source.write_text(json.dumps({'title':'Single-object import verification','body':'  printf exact-import\nnext',
            'scope':'group:ops','run':False,'unknown':'must not be copied'}))
        dev('import-file snippets '+str(source))
        rows=json.loads(dev('snip-state'))
        imported=next((row for row in rows if row['title']=='Single-object import verification'),None)
        if not imported: raise RuntimeError('Single snippet object was not imported')
        with sqlite3.connect(data/'vault.db') as db:
            stored=json.loads(db.execute('SELECT data FROM objects WHERE id=?',(imported['id'],)).fetchone()[0])
        if stored.get('body')!='  printf exact-import\nnext' or stored.get('scope')!='group:ops' or stored.get('run') is not False or 'unknown' in stored:
            raise RuntimeError('Single-object import changed validated fields or copied unknown keys')
        sample('single-object-import')
        evidence['single_snippet_object_import_normalizes_and_preserves_scope']='passed'
    if section==5 and n==45:
        dev('dialog-fill logs-search  成功 ')
        rows=json.loads(dev('logs-state'))
        if not any(row['id']==variables['latest_log'] for row in rows):
            raise RuntimeError('Visible success search lost the real completed SSH result')
        sample('real-success-search')
        # A new attempt against the existing loopback server uses a deliberately
        # unsupported authentication method. The resulting failure is real.
        rejected=re.search(r'\bid=(\S+)',dev('mkobj host|name=Rejected authentication fixture|proto=ssh|address=127.0.0.1|port='+str(variables['ssh_port'])+'#i|user='+variables['ssh_server'].user+'|auth=password'))[1]
        dev('setsecret '+rejected+'|password|capture-only-rejected-password')
        dev('connect '+rejected)
        time.sleep(.4)
        dev('select-sidebar 5')
        dev('dialog-fill logs-search 认证失败')
        rows=json.loads(wait_state(dev,'logs-state',lambda raw:any(row['result']=='auth_failed' or row['reason']=='auth_failed' for row in json.loads(raw)),timeout=15))
        sample('real-auth-failure-search')
        if not any(row.get('text')=='认证失败' for row in info('class=NSTextField')):
            raise RuntimeError('Authentication failure is not visible in the result pill')
        evidence['localized_success_and_real_auth_failure_search']='passed'
    dev('dialog-fill '+field+' ')
    for width in (900,640,1400):
        dev('resize '+str(width)+' 900')
        wait_state(dev,'ui-layout',lambda raw:json.loads(raw)['viewportWidth']==width)
        sample('width-'+str(width))
    dev('dialog-fill '+field+' '+query)
    sample('restored')
    (out/(key+'-tools.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'tool_table_columns_gutters_search_and_surfaces':'passed'}


def verify_mac_hosts(n,dev,data):
    """Real geometry and normal window-dispatched clicks, never fake trust/sync."""
    from PIL import Image
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True,exist_ok=True)
    key=f'SM-{n:02}';evidence={'samples':[]}
    info=lambda selector:json.loads(dev('ui-info '+selector))
    rect=lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    def inspect():
        state={'layout':json.loads(dev('ui-layout')),'quickbar':info('id=hosts-quickbar'),
               'toolbar':info('id=hosts-toolbar'),'grid':info('class=NSCollectionView'),
               'table':info('id=hosts-table'),'drawer':info('id=host-drawer'),
               'rows':info('class=HostDrawerRow'),'footer':info('id=drawer-footer'),'cards':info('class=HostCard')}
        if state['quickbar']:
            if rect(state['quickbar'][0]['frame'])[3]!=40:raise RuntimeError('Quickbar is not 40pt tall')
        for grid in state['grid']:
            width=grid['clipWidth']-36;item_width,item_height=rect(grid['itemSize'])
            columns=max(1,int((width+12)//312));used=item_width*columns+12*(columns-1)
            if item_height!=66 or used>width+.5 or width-used>columns/2+.1:
                raise RuntimeError('Grid does not fill its actual clip width: '+str(grid))
        for table in state['table']:
            if abs(sum(c['width'] for c in table['columns'])-table['clipWidth'])>.5:
                raise RuntimeError('Hosts columns overflow the actual clip view: '+str(table))
            if table['columns'][-1]['width']!=86:raise RuntimeError('Host action column width changed')
        for row in state['rows']:
            k=rect(row['keyRect']);v=rect(row['valueRect'])
            if abs(v[0]-k[0]-k[2]-12)>.5:raise RuntimeError('Drawer key/value gap differs')
            if not row['value']:raise RuntimeError('Drawer has an unexplained blank value: '+str(row))
        return state
    def sample(name):
        state=inspect();p=out/f'{key}-hosts-{name}.png';dev('snapshot-ui '+str(p))
        size=(state['layout']['viewportWidth'],state['layout']['viewportHeight'])
        with Image.open(p) as source:
            if source.size not in (size,tuple(v*2 for v in size)):raise RuntimeError('Hosts PNG does not match actual viewport')
            image=source.convert('RGB')
            if image.size!=size:image=image.resize(size,Image.Resampling.LANCZOS)
        image.save(p)
        state=inspect()  # viewWillDraw refreshes native descendant focus.
        dev('snapshot-ui '+str(p))  # capture the refreshed layer presentation.
        with Image.open(p) as source:
            image=source.convert('RGB')
            if image.size!=size:image=image.resize(size,Image.Resampling.LANCZOS)
        image.save(p)
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(p.relative_to(out.parents[2]))})
        (out/f'{key}-hosts.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        return state
    # Earlier behavior checks may intentionally leave a terminal or close the
    # drawer. Restore the target through normal routes before this inspection.
    if n in (4,5,7,8,9,120):
        dev('tab-sel 0');dev('select-sidebar 0')
        dev('mode '+('list' if n==5 else 'grid'))
    if n==9:
        grid=info('class=NSCollectionView')[0]
        identifier=grid['items'][0]['id']
        dev('ui-click id=host-card-'+identifier)
        wait_state(dev,'ui-info id=host-drawer',lambda raw:bool(json.loads(raw)))
    def system(name):
        import io
        from PIL import ImageCms
        path=out/f'{key}-hosts-{name}-native.png';window=dev.capture_native_window(path)
        with Image.open(path) as source:
            profile=source.info.get('icc_profile');srgb=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
            if not profile and source.info.get('srgb') is None:raise RuntimeError('Host shadow system PNG lacks a color profile')
            original=ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
            image=ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB').resize((1400,900),Image.Resampling.LANCZOS)
        converted=out/f'{key}-hosts-{name}-srgb.png';image.save(converted,icc_profile=srgb.tobytes())
        evidence[name+'_system']={'window':window,'profile':ImageCms.getProfileDescription(original).strip(),'native':str(path.relative_to(out.parents[2])),'srgb':str(converted.relative_to(out.parents[2]))}
        return image
    evidence['initial']=inspect()
    if n==4:
        for identifier in ('hosts-mode-list','hosts-mode'):
            dev('ui-hover id='+identifier);sample(identifier+'-hover');dev('ui-hover id='+identifier+' --leave')
        for identifier in ('hosts-search','hosts-palette','hosts-connect'):
            dev('ui-focus id='+identifier);state=sample(identifier+'-focus')
            box=state['quickbar'][0]
            if box['haloHidden'] or abs(box['haloColorAlpha']-.15)>.001 or box['haloShadowOpacity']!=0:
                raise RuntimeError('Quickbar does not track descendant focus with a solid .15 ring: '+str(box))
        dev('ui-focus id=hosts-sort')
        grid=info('class=NSCollectionView')[0];host=grid['items'][0]
        identifier='host-card-'+host['id']
        normal=system('card-normal')
        dev('ui-hover id='+identifier);hover_state=sample('card-hover');hover=system('card-hover')
        card=next(card for card in hover_state['cards'] if card['id']==identifier)
        x,y,w,h=rect(card['frame']);middle=round(x+w/2);bottom=round(900-y)
        samples=[{'point':[middle,bottom+delta],'normal':normal.getpixel((middle,bottom+delta)),
                  'hover':hover.getpixel((middle,bottom+delta))} for delta in range(1,10)]
        evidence['real_card_shadow_samples']=samples
        (out/f'{key}-hosts.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        if max(sum(sample['normal'])-sum(sample['hover']) for sample in samples)<2:
            raise RuntimeError('No hover shadow appears outside the real system card: '+str(samples))
        dev('ui-hover id='+identifier+' --leave')
        for index in (1,2):
            dev('ui-pointer-click id='+identifier+' --at 80 30')
            wait_state(dev,'ui-info id=host-drawer',lambda raw:bool(json.loads(raw)))
            sample('same-card-open-'+str(index));dev('ui-click id=drawer-close')
            wait_state(dev,'ui-info id=host-drawer',lambda raw:not json.loads(raw))
        sample('selected-card-after-leave')
        for width in (901,900,640,1400):
            dev(f'resize {width} 900');sample('grid-width-'+str(width))
        evidence['same_selected_card_reopened_via_window_hit_test']=True
    if n==5:
        table=info('id=hosts-table')[0];x,y,w,h=rect(table['rows'][0]['frame'])
        for index in (1,2):
            dev(f'ui-pointer-click id=hosts-table --at 60 {y+h/2}')
            wait_state(dev,'ui-info id=host-drawer',lambda raw:bool(json.loads(raw)))
            sample('same-row-open-'+str(index));dev('ui-click id=drawer-close')
            wait_state(dev,'ui-info id=host-drawer',lambda raw:not json.loads(raw))
        for width in (901,900,640,1400):
            dev(f'resize {width} 900');sample('list-width-'+str(width))
        evidence['same_selected_row_reopened_via_window_hit_test']=True
    if n==8:
        evidence['sort_focus']=[]
        for label in ('按名称','按最近连接','按协议'):
            dev('ui-click id=hosts-sort');wait_state(dev,'ui-menu-info',lambda raw:bool(json.loads(raw)))
            dev('ui-menu '+label);time.sleep(.1);sample('sort-'+str(info('id=hosts-sort')[0]['selected']))
            evidence['sort_focus'].append(json.loads(dev('ui-focus-info')))
            if evidence['sort_focus'][-1].get('id')!='hosts-sort':raise RuntimeError('Sort selection lost focus')
    if n==9:
        sample('drawer-fields')
        dev('resize 640 480');sample('drawer-short');dev('ui-scroll id=drawer-body-scroll --edge bottom');sample('drawer-short-bottom')
        dev('resize 1400 900');dev('ui-click id=drawer-close')
        address='.'.join(['a'*48,'b'*48,'c'*48,'d'*48,'example','invalid'])
        raw=dev('mkobj host|name=Long drawer fixture|proto=ssh|address='+address+'|user='+('user-'*16)+'|port=2200#i|tunnel=ssh|via='+identifier)
        identifier=re.search(r'[0-9a-fA-F-]{36}',raw).group(0)
        dev('select-sidebar 0');dev('host-sel '+identifier)
        wait_state(dev,'ui-info id=host-drawer',lambda raw:bool(json.loads(raw)))
        dev('resize 640 480');state=sample('long-values-short')
        row=next(row for row in state['rows'] if row['id']=='drawer-row-address')
        if row['value']!=address or rect(row['frame'])[3]<50:raise RuntimeError('Long drawer address was truncated instead of wrapped')
        dev('ui-scroll id=drawer-body-scroll --edge bottom');sample('long-values-bottom')
        dev('resize 1400 900');dev('ui-click id=drawer-close')
    if n==12:
        if info('id=host-drawer'):raise RuntimeError('Editing left a stale drawer under the sheet')
        sample('editor-flow-finished')
    if n in (7,120):sample('geometry')
    (out/f'{key}-hosts.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'hosts_measured_geometry_and_normal_routes':'passed','hosts_samples':len(evidence['samples'])}


def verify_mac_sidebar(n, dev):
    """Inspect real navigation/footer views; never inject account or sync state."""
    from PIL import Image
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True,exist_ok=True)
    key=f'SM-{n:02}'; evidence={'samples':[], 'signed_in':'blocked: deferred local test service'}
    info=lambda selector:json.loads(dev('ui-info '+selector))
    rect=lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    original=json.loads(dev('ui-layout'))
    def inspect():
        layout=json.loads(dev('ui-layout'))
        sidebar=info('class=SidebarView')[0]; footer=info('id=sidebar-account')[0]
        separator=info('id=sidebar-separator')[0]; nav=info('id=sidebar-navigation')[0]
        sx,sy,sw,sh=rect(sidebar['frame']); fx,fy,fw,fh=rect(footer['frame'])
        dx,dy,dw,dh=rect(separator['frame']); nx,ny,nw,nh=rect(nav['frame'])
        compact=layout['viewportWidth']<=900
        if (sw!=(62 if compact else 200) or sidebar['compact']!=compact or footer['compact']!=compact
                or abs(fx-sx-10)>.5 or abs(fy-sy-14)>.5 or abs(fw-sw+21)>.5
                or abs(dx-sx-16)>.5 or abs(dw-sw+33)>.5 or dh!=1
                or abs(dy-fy-fh-10)>.5 or abs(ny-dy-dh-10)>.5 or abs(ny+nh-sy-sh+14)>.5):
            raise RuntimeError('Sidebar padding/footer/separator rhythm differs: '+str((sidebar,footer,separator,nav)))
        avatar=rect(footer['avatarRect'])
        if avatar[2:]!=[26,26] or abs(avatar[0]-(fw/2-13 if compact else 12))>.5 or footer['cornerRadius']!=8:
            raise RuntimeError('Account avatar geometry differs: '+str(footer))
        rows=info('class=SideItem')
        if sum(row['selected'] for row in rows)!=1:raise RuntimeError('Sidebar does not have exactly one selected route')
        for row in rows:
            slot=rect(row['iconSlot']); text=rect(row['textRect']); width=rect(row['frame'])[2]
            visible_width=rect(nav['documentVisibleRect'])[2]
            if abs(width-visible_width)>.5 or slot[0]<0 or slot[0]+slot[2]>visible_width+.5:
                raise RuntimeError('A native scrollbar clips the sidebar icon slot: '+str((row,nav)))
            if slot[2:]!=[18,16] or abs(slot[0]-(width/2-9 if compact else 12))>.5 or text[0]!=40 or row['fontSize']!=13.5:
                raise RuntimeError('Sidebar row icon slot or text inset differs: '+str(row))
        labels=[] if compact else [info('id=sidebar-account-name')[0],info('id=sidebar-account-status')[0]]
        if labels:
            if labels[0]['fontSize']!=12.5 or labels[1]['fontSize']!=11 or 'E2EE' in labels[1]['text']:
                raise RuntimeError('Signed-out footer differs from actual service state: '+str(labels))
            for label in labels:
                x,y,w,h=rect(label['frame'])
                if x<fx or x+w>fx+fw+.5 or y<fy or y+h>fy+fh+.5 or label['lineBreakMode']!=4:
                    raise RuntimeError('Account text escapes its chip: '+str(label))
        return {'layout':layout,'sidebar':sidebar,'footer':footer,'separator':separator,'navigation':nav,'rows':rows,'labels':labels}
    def sample(name):
        state=inspect();path=out/f'{key}-sidebar-{name}.png';dev('snapshot-ui '+str(path))
        size=(state['layout']['viewportWidth'],state['layout']['viewportHeight'])
        with Image.open(path) as source:
            if source.size not in (size,tuple(v*2 for v in size)):
                raise RuntimeError('Sidebar PNG does not match actual viewport')
            image=source.convert('RGB')
            if image.size!=size:image=image.resize(size,Image.Resampling.LANCZOS)
        image.save(path);evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))})
        return state
    def account_route(name):
        before=json.loads(dev('ui-layout'))
        dev('ui-click id=sidebar-account')
        wait_state(dev,'ui-info class=SideItem',lambda raw:[row['route'] for row in json.loads(raw) if row['selected']]==[8])
        state=sample(name)
        if any(state['layout'][dimension]!=before[dimension] for dimension in ('viewportWidth','viewportHeight')):
            raise RuntimeError('Normal account routing resized the viewport: '+str((before,state['layout'])))
        dev('select-sidebar 0')
    evidence['initial']=inspect()
    if n==1:
        dev('set ui_theme light')
        dev('ui-hover id=sidebar-section-3');state=sample('inactive-hover')
        if next(row for row in state['rows'] if row['route']==3)['backgroundColor']!='#eef1f5':
            raise RuntimeError('Inactive sidebar hover differs')
        dev('ui-hover id=sidebar-section-3 --leave')
        dev('ui-hover id=sidebar-section-0');state=sample('selected-hover')
        if next(row for row in state['rows'] if row['route']==0)['backgroundColor']!='#e3e8ee':
            raise RuntimeError('Hover replaced the active sidebar background')
        dev('ui-hover id=sidebar-section-0 --leave')
        for theme,color in (('light','#eef1f5'),('dark','#2a3242')):
            dev('set ui_theme '+theme);dev('ui-hover id=sidebar-account');state=sample('chip-hover-'+theme)
            footer=state['footer']
            if footer['hoverBackground']!=color or footer['animations'] or not footer['hovered']:
                raise RuntimeError('Account hover is not immediate: '+str(footer))
            expected='#9aa3b0' if theme=='light' else '#6b7684'
            if state['labels'][1]['textColor']!=expected:raise RuntimeError('Signed-out text did not follow the theme')
            dev('ui-hover id=sidebar-account --leave')
            if info('id=sidebar-account')[0].get('hoverBackground') is not None:
                raise RuntimeError('Account hover did not clear')
        dev('set ui_theme light');account_route('account-route')
    if n==7:
        dev('ui-click id=sidebar-section-3')
        wait_state(dev,'ui-info class=SideItem',lambda raw:[row['route'] for row in json.loads(raw) if row['selected']]==[3])
        sample('snippets-active');dev('select-sidebar 0')
    if n==80:
        for width,height in ((1400,900),(901,900),(900,900),(640,480),(1400,480)):
            dev(f'resize {width} {height}');state=sample(f'viewport-{width}x{height}')
            if (state['layout']['viewportWidth'],state['layout']['viewportHeight'])!=(width,height):
                raise RuntimeError('Sidebar refused the requested viewport')
        before=info('id=sidebar-account')[0]['frame']
        dev('ui-scroll id=sidebar-navigation --edge bottom');state=sample('short-navigation-bottom')
        nav=state['navigation'];x,y,w,h=rect(nav['documentVisibleRect'])
        if abs(y+h-nav['documentHeight'])>1 or state['footer']['frame']!=before:
            raise RuntimeError('Short navigation cannot reach the bottom independently of its footer')
        account_route('short-account-route')
        dev('ui-scroll id=sidebar-navigation --edge top')
        dev(f"resize {original['viewportWidth']} {original['viewportHeight']}")
    evidence['restored']=inspect()
    if any(evidence['restored']['layout'][dimension]!=original[dimension] for dimension in ('viewportWidth','viewportHeight')):
        raise RuntimeError('Sidebar verification did not preserve the initial viewport')
    (out/f'{key}-sidebar.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'sidebar_geometry_hover_signed_out_and_routes':'passed','sidebar_samples':len(evidence['samples']),
            'signed_in_account':evidence['signed_in']}


def verify_mac_window_chrome(n, dev):
    from PIL import Image
    out=Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos'
    key=f'SM-{n:02}';evidence={'samples':[]}
    info=lambda selector:json.loads(dev('ui-info '+selector))
    rect=lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    def inspect():
        bar=info('id=window-chrome')[0];side=info('id=sidebar-toggle')[0]
        bell=info('id=bell')[0];plus=info('id=tab-new')[0];strip=info('id=tab-strip')[0]
        bx,by,bw,bh=rect(bar['frame']);sx,sy,sw,sh=rect(side['frame']);nx,ny,nw,nh=rect(bell['frame'])
        tx,ty,tw,th=rect(strip['frame']);pw,ph=rect(plus['frame'])[2:]
        if (bh!=52 or (sw,sh)!=(33,30) or (nw,nh)!=(33,30) or (pw,ph)!=(30,30)
                or abs(bx+bw-nx-nw-14)>.5 or abs(nx-sx-sw-6)>.5 or abs(sx-tx-tw-10)>.5):
            raise RuntimeError('Window chrome spacing differs: '+str((bar,side,bell,plus,strip)))
        for button in (side,bell):
            if button['iconWidth']!=17 or button['iconHeight']!=17 or button['cornerRadius']!=7:
                raise RuntimeError('Titlebar icon dimensions differ: '+str(button))
        if plus['fontSize']!=19 or plus['cornerRadius']!=7 or plus['text']!='+':
            raise RuntimeError('Plus control does not use the measured text target')
        geometry=json.loads(dev('tab-strip'))
        for row in geometry['tabs']:
            icon=rect(row['iconRect'])
            if icon[2:]!=[14,14]: raise RuntimeError('Tab width budget and icon size differ')
            if row['closeRect'] and rect(row['closeRect'])[2:]!=[17,17]:
                raise RuntimeError('Tab close target differs from its art')
        badges=info('id=bell-badge')
        unread=sum(row['unread'] for row in json.loads(dev('notifs')))
        if bool(badges)!=(unread>0): raise RuntimeError('Badge visibility differs from real unread count')
        if badges:
            badge=badges[0];x,y,w,h=rect(badge['frame']);text=rect(badge['textRect'])
            if (badge['count']!=unread or badge['text']!=str(unread) or h!=16 or w<16
                    or badge['fontSize']!=10 or badge['cornerRadius']!=8 or abs(text[0]-4)>.5
                    or abs(x+w-nx-nw)>.5 or abs(y+h-ny-nh)>.5 or badge['animations']):
                raise RuntimeError('Unread badge geometry or actual count differs: '+str(badge))
        return {'bar':bar,'sidebar':side,'bell':bell,'plus':plus,'strip':strip,'tabs':geometry,
                'badge':badges,'unread':unread,'layout':json.loads(dev('ui-layout'))}
    def sample(name):
        state=inspect();path=out/f'{key}-chrome-{name}.png';dev('snapshot-ui '+str(path))
        size=(state['layout']['viewportWidth'],state['layout']['viewportHeight'])
        with Image.open(path) as source:
            if source.size not in (size,tuple(v*2 for v in size)):
                raise RuntimeError('Chrome capture differs from the actual viewport')
            image=source.convert('RGB')
            if image.size!=size:image=image.resize(size,Image.Resampling.LANCZOS)
        image.save(path);evidence['samples'].append({'name':name,'state':state,
            'screenshot':str(path.relative_to(out.parents[2]))});return state
    evidence['initial']=inspect()
    if n in (18,20):
        wait_state(dev,'watch-badge',lambda raw:'none' in raw,timeout=6)
        evidence['focused_badge_cleared_after_four_seconds']=True
    for identifier in ('sidebar-toggle','bell','tab-new'):
        dev('ui-hover id='+identifier);sample(identifier+'-hover')
        row=info('id='+identifier)[0]
        if abs(row['hoverAlpha']-.08)>.001 or row['animations']:
            raise RuntimeError('Chrome hover did not switch immediately to white .08')
        dev('ui-hover id='+identifier+' --leave')
        if info('id='+identifier)[0]['hoverAlpha']!=0:raise RuntimeError('Chrome hover did not clear')
    current=json.loads(dev('state'))['sel']
    if n==1:
        dev('tab-sel 0');visible=bool(info('class=SidebarView'))
        dev('ui-click id=sidebar-toggle')
        if bool(info('class=SidebarView'))==visible:raise RuntimeError('Vault sidebar toggle did not change visibility')
        sample('sidebar-hidden');dev('ui-click id=sidebar-toggle')
    if n==16:
        dev('tab-sel 0');visible=bool(info('class=SidebarView'))
        dev('tab-sel '+str(current));dev('ui-click id=sidebar-toggle');dev('tab-sel 0')
        if bool(info('class=SidebarView'))!=visible:raise RuntimeError('A non-Vault tab changed the Vault sidebar')
        dev('tab-sel '+str(current))
        state=inspect();row=next((row for row in state['tabs']['tabs'] if row['selected'] and row['closeRect']),None)
        if row:
            x,y,w,h=rect(row['closeRect'])
            dev(f'ui-hover id=tab-strip --at {x+w/2} {y+h/2}');sample('close-hover')
            if not next(row for row in json.loads(dev('tab-strip'))['tabs'] if row['selected'])['closeHovered']:
                raise RuntimeError('Tab close hover did not use its actual hit rectangle')
            dev('ui-hover id=tab-strip --leave')
    if n in (1,16):
        dev('resize 640 480');sample('narrow');dev('resize 1400 900')
    if n==18:
        # A real background task retains its badge beyond the focused 4s timeout.
        # Quiet hours suppress system delivery without changing in-app routing.
        import datetime
        hour=datetime.datetime.now().hour
        dev(f'set watch_dnd {(hour-1)%24:02}:00-{(hour+1)%24:02}:00')
        dev('force-focus off')
        dev(r"type printf '\033]133;A\007\033]133;B\007\033]133;C\007'; sleep 5.3; printf '\033]133;D;0\007'\n")
        target=json.loads(dev('state'))['sel'];dev('tab-sel 0')
        wait_state(dev,'tab-strip',lambda raw:any(row['index']==target and row['dotColor']=='#2ecc71' for row in json.loads(raw)['tabs']),timeout=10)
        until=time.monotonic()+4.2
        while time.monotonic()<until:time.sleep(.1)
        sample('background-ok-after-four-seconds')
        if next(row for row in json.loads(dev('tab-strip'))['tabs'] if row['index']==target)['dotColor']!='#2ecc71':
            raise RuntimeError('Background success badge was discarded before its tab was viewed')
        dev('tab-sel '+str(target))
        if next(row for row in json.loads(dev('tab-strip'))['tabs'] if row['index']==target)['dotColor']:
            raise RuntimeError('Viewing the task tab did not clear its background badge')
        dev('force-focus on')
        dev('ui-click id=bell');wait_state(dev,'ui-info id=notification-panel',lambda raw:bool(json.loads(raw)))
        dev('ui-click id=notif-clear');dev('ui-click id=bell');sample('unread-zero')
        # Use the normal OSC 777 path, not a fake badge or a system-notify hook.
        for amount,total in ((99,99),(38,137)):
            dev(r"type for hb_badge_index in {1.."+str(amount)+r"""}; do printf '\033]777;notify;Badge %d;Chrome count\007' "$hb_badge_index"; sleep 0.01; done\n""")
            wait_state(dev,'notifs',lambda raw:sum(row['unread'] for row in json.loads(raw))==total,timeout=12)
            sample('unread-'+str(total))
        dev('ui-click id=bell');wait_state(dev,'ui-info id=notif-item',lambda raw:bool(json.loads(raw)))
        dev('ui-click id=notif-item');wait_state(dev,'notifs',lambda raw:sum(row['unread'] for row in json.loads(raw))==136)
        sample('unread-136-after-click')
        dev('ui-click id=bell');wait_state(dev,'ui-info id=notif-readall',lambda raw:bool(json.loads(raw)))
        dev('ui-click id=notif-readall');sample('all-read');dev('ui-click id=bell')
        evidence['background_badge_retained_until_viewed_and_full_137_real_notifications']=True
    evidence['restored']=inspect()
    (out/f'{key}-chrome.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'window_chrome_measured_targets_badge_hover_and_tab_geometry':'passed','chrome_samples':len(evidence['samples'])}


def verify_mac_menu(n, dev):
    import io
    from PIL import Image, ImageCms
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info '+selector))
    rect = lambda row: list(map(float,re.findall(r'-?\d+(?:\.\d+)?',row['frame'])))
    evidence = {'samples':[]}
    if n == 82:
        entries = json.loads(dev('ui-menu-info'))
        if not entries or not all(row['enabled'] for row in entries):
            raise RuntimeError('Hosts native menu has no enabled actions')
        dev('postkey escape')
        wait_state(dev,'ui-menu-info',lambda raw: not json.loads(raw))
        dev('ui-click id=hosts-import')
        wait_state(dev,'ui-menu-info',lambda raw: bool(json.loads(raw)))
        dev('ui-menu newGroup')
        wait_state(dev,'ui-info id=group-name',lambda raw: bool(json.loads(raw)))
        dev('ui-click id=modal-close')
        wait_state(dev,'ui-info id=group-name',lambda raw: not json.loads(raw))
        evidence['native_items'] = entries
        (out/f'{key}-menu.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        return {'native_menu_escape_and_actual_group_entry':'passed'}

    anchor = {83:'kc-menu',84:'fwd-menu',85:'snip-menu'}[n]
    search = {83:'kc-search',84:'fwd-search',85:'snip-search'}[n]
    def inspect():
        panel = info('id=vmenu-panel')[0]; items = info('class=VMenuItem')
        trigger = info('id='+anchor)[0]; layout = json.loads(dev('ui-layout'))
        x,y,w,h = rect(panel); ax,ay,aw,ah = rect(trigger)
        if min(x,y) < 8 or x+w > layout['viewportWidth']-8+.5 or y+h > layout['viewportHeight']-8+.5:
            raise RuntimeError('Menu crossed the actual parent bounds: '+str((panel,layout)))
        expected_x = max(8,min(ax,layout['viewportWidth']-w-8))
        if abs(x-expected_x) > .5:
            raise RuntimeError('Menu did not follow the actual trigger edge')
        if (panel['cornerRadius']!=10 or panel['shadowOffset']!='{0, -12}' or panel['shadowRadius']!=20
                or panel['shadowOpacity']!=1 or abs(panel['shadowColorAlpha']-.22)>.001 or panel['masksToBounds']):
            raise RuntimeError('Attached menu surface or shadow differs: '+str(panel))
        for item in items:
            ix,iy,iw,ih = rect(item)
            tx,ty,tw,th = list(map(float,re.findall(r'-?\d+(?:\.\d+)?',item['textRect'])))
            if (item['fontSize']!=13 or item['cornerRadius']!=7 or abs(tx-12)>.5
                    or abs(iw-tx-tw-12)>.5 or abs(ty-8)>.5 or abs(ih-ty-th-8)>.5):
                raise RuntimeError('Menu item lost its actual text padding: '+str(item))
        return {'panel':panel,'items':items,'anchor':trigger,'layout':layout,
                'scroll':info('id=vmenu-scroll')[0]}
    def sample(name):
        state = inspect(); path=out/f'{key}-menu-{name}.png'; dev('snapshot-ui '+str(path))
        with Image.open(path) as source:
            size=(state['layout']['viewportWidth'],state['layout']['viewportHeight'])
            if source.size not in (size,tuple(v*2 for v in size)):
                raise RuntimeError('Menu bitmap differs from its real parent size')
            image=source.convert('RGB')
            if image.size!=size: image=image.resize(size,Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'name':name,'state':state,'screenshot':str(path.relative_to(out.parents[2]))})
        return state
    def system(name):
        path=out/f'{key}-menu-{name}-native.png'; window=dev.capture_native_window(path)
        with Image.open(path) as source:
            profile=source.info.get('icc_profile'); srgb=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
            if not profile and source.info.get('srgb') is None:
                raise RuntimeError('System menu PNG needs an ICC profile or sRGB declaration')
            original=ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
            image=ImageCms.profileToProfile(source.convert('RGB'),original,srgb,outputMode='RGB')
            image=image.resize((1400,900),Image.Resampling.LANCZOS)
        converted=out/f'{key}-menu-{name}-srgb.png'; image.save(converted,icc_profile=srgb.tobytes())
        evidence[name+'_system']={'window':window,'profile':ImageCms.getProfileDescription(original).strip(),
            'native':str(path.relative_to(out.parents[2])),'srgb':str(converted.relative_to(out.parents[2]))}
        return image

    evidence['initial']=inspect()
    dev('ui-focus id='+search)
    focus=json.loads(dev('ui-focus-info'))
    dev('ui-hover id=vmenu-item-0'); hover=sample('hover')
    if hover['items'][0].get('backgroundColor')!='#eef2f6' or hover['items'][0]['animations']:
        raise RuntimeError('Menu hover is not immediate #eef2f6')
    native=system('hover')
    ix,iy,iw,ih=rect(hover['items'][0]); point=(round(ix+iw-10),round(900-iy-ih/2))
    actual=native.getpixel(point); expected=(238,242,246)
    if any(abs(a-b)>2 for a,b in zip(actual,expected)):
        raise RuntimeError('Real system menu hover pixels differ in sRGB: '+str((point,actual)))
    evidence['hover_srgb']={'point':point,'actual':actual,'expected':expected}
    dev('set ui_theme dark'); dark=sample('hover-dark')
    if dark['items'][0].get('backgroundColor')!='#2a3242': raise RuntimeError('Dark menu hover did not refresh')
    dev('ui-hover id=vmenu-item-0 --leave'); dev('set ui_theme light')
    if info('id=vmenu-item-0')[0].get('backgroundColor'): raise RuntimeError('Menu hover did not clear on exit')
    dev('postkey escape')
    wait_state(dev,'ui-info id=vmenu-panel',lambda raw:not json.loads(raw))
    if json.loads(dev('ui-focus-info'))!=focus: raise RuntimeError('Menu open/close stole native search focus')
    baseline=system('closed')
    px,py,pw,ph=rect(hover['panel']); shadow=[]
    for distance in (4,8,12,20):
        point=(round(px+pw/2),round(900-py+distance))
        front=native.getpixel(point); back=baseline.getpixel(point)
        shadow.append({'point':point,'distance':distance,'menu':front,'closed':back,
                       'darkening':max(b-a for a,b in zip(front,back))})
    evidence['shadow_pixels']=shadow
    if not any(row['darkening']>=2 for row in shadow):
        raise RuntimeError('System window has no measurable shadow outside the menu edge')
    dev('ui-click id='+anchor)
    wait_state(dev,'ui-info id=vmenu-panel',lambda raw:bool(json.loads(raw)))
    dev('resize 640 480')
    state=sample('narrow-parent'); layout=state['layout']
    evidence['narrow_parent']={'requested':[640,480],'actual':[layout['viewportWidth'],layout['viewportHeight']],
        'status':'captured' if (layout['viewportWidth'],layout['viewportHeight'])==(640,480) else 'blocked',
        'reason':'The existing background page may constrain the parent width; menu fits the actual parent.'}
    dev('resize 1400 900'); sample('restored')
    dev('ui-click id=vmenu-item-0')
    target={83:'kgen-name',84:'fwdf-kind',85:'snip-title'}[n]
    wait_state(dev,'ui-info id='+target,lambda raw:bool(json.loads(raw)))
    if info('id=vmenu-panel'): raise RuntimeError('Menu selection did not close the menu before its action')
    dev('postkey escape')
    wait_state(dev,'ui-info id='+target,lambda raw:not json.loads(raw))
    (out/f'{key}-menu.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'menu_padding_hover_shadow_real_pixels_anchor_resize_escape_and_normal_action':'passed',
            'menu_narrow_parent':evidence['narrow_parent'],'menu_samples':len(evidence['samples'])}


def verify_mac_modal_geometry(n, dev):
    from PIL import Image
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    rect = lambda row: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', row['frame'])))
    evidence = {'samples': []}

    def inspect():
        root = (info('class=HostForm') if n in (11, 12) else info('class=HModal'))[0]
        close = info('id=modal-close')[0]; title = info('id=modal-title')[0]
        scroll = info('id=modal-body-scroll')[0]; layout = json.loads(dev('ui-layout'))
        rw, rh = rect(root)[2:]; cx, cy, cw, ch = rect(close)
        if rw > min(520, layout['viewportWidth']*.92)+1 or rh > layout['viewportHeight']*.86+1:
            raise RuntimeError('Modal exceeded the actual parent viewport: ' + str((root, layout)))
        if title['fontSize'] != 16 or close['iconWidth'] != 13 or close['iconHeight'] != 13:
            raise RuntimeError('Modal title/close art differs: ' + str((title, close)))
        if abs(rw-cx-cw-22) > 1 or abs(rh-cy-ch-18) > 1:
            raise RuntimeError('Modal close control lost header padding: ' + str((root, close)))
        if not scroll['documentFlipped']:
            raise RuntimeError('Modal body must scroll from its visual top')
        if n == 11 and not info('text=地址必填'):
            raise RuntimeError('Host validation message disappeared during modal reflow')
        return {'root':root, 'close':close, 'title':title, 'body_scroll':scroll, 'layout':layout,
                'windows':json.loads(dev('ui-windows'))}

    def sample(name, expected_size=None):
        state = inspect(); layout = state['layout']
        size = (layout['viewportWidth'], layout['viewportHeight'])
        if expected_size and size != expected_size:
            raise RuntimeError('Parent refused modal viewport: ' + str((expected_size, state)))
        path = out/f'{key}-modal-{name}.png'; dev('snapshot-ui '+str(path))
        with Image.open(path) as source:
            if source.size not in (size, tuple(v*2 for v in size)):
                raise RuntimeError('Modal capture does not match the actual viewport')
            image = source.convert('RGB')
            if image.size != size: image = image.resize(size, Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'name':name, 'state':state,
            'screenshot':str(path.relative_to(out.parents[2]))})
        return state

    evidence['initial'] = inspect()
    for width, height, name in ((1400,480,'short'), (640,480,'narrow')):
        dev(f'resize {width} {height}')
        actual = json.loads(dev('ui-layout'))
        if n == 41 and name == 'narrow' and actual['viewportWidth'] != width:
            evidence['narrow_parent'] = {'status':'blocked', 'requested':[width,height],
                'actual':[actual['viewportWidth'],actual['viewportHeight']],
                'reason':'Underlying forwarding table constrains the main window; modal geometry is verified at the actual parent size.'}
            sample('minimum-parent')
        else:
            sample(name, (width,height))
    if n in (11, 12):
        dev('ui-scroll id=modal-body-scroll --edge bottom'); sample('short-bottom', (640,480))
        dev('ui-scroll id=modal-body-scroll --edge top')
    dev('resize 1400 900')
    dev('ui-hover id=modal-close')
    close = info('id=modal-close')[0]
    if close.get('hoverBackground') != '#e4e8ed' or close['cornerRadius'] != 6:
        raise RuntimeError('Modal close hover did not use the effective light style: '+str(close))
    sample('close-hover')
    dev('set ui_theme dark')
    if info('id=modal-close')[0].get('hoverBackground') != '#2a3242':
        raise RuntimeError('Modal close hover did not refresh its dark theme')
    sample('close-hover-dark')
    dev('ui-hover id=modal-close --leave'); dev('set ui_theme light')
    if info('id=modal-close')[0].get('hoverBackground'):
        raise RuntimeError('Modal close background did not clear on mouse exit')
    evidence['restored'] = inspect()
    (out/f'{key}-modal.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'modal_real_parent_limits_scrolling_title_and_close_hover':'passed',
            'modal_samples':len(evidence['samples']),
            'modal_narrow_parent':evidence.get('narrow_parent', {'status':'captured', 'actual':[640,480]})}


def verify_mac_empty_states(n, dev):
    """Inspect real empty views, retaining narrow/theme samples for review."""
    from PIL import Image
    root = Path(__file__).resolve().parents[2]
    out = root / '.shots/ui-fixes-macos/macos'
    destination = getattr(dev, 'capture_output', None)
    if n in (47,53) and destination is not None and Path(destination).resolve().is_relative_to(root/'.shots'):
        out = Path(destination).parent
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    rect = lambda row: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', row['frame'])))
    evidence = {'samples': []}

    def inspect(expect_empty=True):
        state = {'layout': json.loads(dev('ui-layout')), 'empty': info('id=empty-state'),
                 'tiles': info('id=empty-state-tile'), 'subtitles': info('id=empty-state-subtitle')}
        if expect_empty and n in (6, 99, 102):
            if len(state['tiles']) != 1 or rect(state['tiles'][0])[2:] != [58, 58]:
                raise RuntimeError('Expected one visible 58pt empty tile: ' + str(state))
            host, tile = rect(state['empty'][0]), rect(state['tiles'][0])
            top = {6: 36, 99: 30, 102: 40}[n]
            if abs(host[1]+host[3]-tile[1]-tile[3]-top) > 1:
                raise RuntimeError('Inline empty padding differs: ' + str(state))
            for label in state['subtitles']:
                if label['fontSize'] != 12.5 or label['maximumLineHeight'] != 20 or label['alignmentWidth'] > 380.5:
                    raise RuntimeError('Empty subtitle typography/wrapping differs: ' + str(label))
            if n == 102 and not state['subtitles']:
                raise RuntimeError('Share empty state lost the toolbar instruction')
        if n in (47, 53):
            hints = [row for side in (0, 1) for row in info(f'id=sftp-selection-hint-{side}')]
            state['hints'] = hints
            state['host_choices'] = info('id=sftp-host-1')
            if len(state['host_choices']) < 3:
                raise RuntimeError('Seeded SSH choices did not refresh in the real selector')
            for hint in hints:
                side = hint['id'][-1]
                text = rect(hint)
                if hint['fontSize'] != 11.5 or text[1] < 7 or text[1]+text[3] > 36:
                    raise RuntimeError('SFTP compact hint must stay in the fixed bottom strip: ' + str(state))
            if not hints: raise RuntimeError('Missing SFTP selection hint')
            if n == 53:
                state['file_empty'] = info('id=sftp-file-empty-0')
                state['headers'] = info('class=SftpHeaderView')
                label = rect(state['file_empty'][0]); header = rect(state['headers'][0])
                if abs(header[1]-label[1]-label[3]-22) > 1:
                    raise RuntimeError('File empty message overlaps the actual table header: ' + str(state))
        if n == 70:
            panel = info('id=notification-panel')[0]; x, y, w, h = rect(panel)
            layout = state['layout']; state['notification_panel'] = panel
            if not (100 <= h < 180 and w == 380 and
                    abs(x+w-layout['viewportWidth']+12) < 1 and
                    abs(y+h-layout['viewportHeight']+50) < 1):
                raise RuntimeError('Empty notification panel did not fit/keep its anchor: ' + str(state))
        if n in (97, 98, 100, 101):
            message = {97: '无匹配密钥', 98: '无匹配规则', 100: '无匹配条目', 101: '无匹配记录'}[n]
            label = info('text=' + message)[0]; state['table_empty'] = label
            if label['fontSize'] != 13:
                raise RuntimeError('Table empty message is not 13pt: ' + str(label))
        return state

    def sample(name, expect_empty=True, expected_size=None):
        state = inspect(expect_empty); path = out / f'{key}-empty-{name}.png'
        dev('snapshot-ui ' + str(path))
        size = (state['layout']['viewportWidth'], state['layout']['viewportHeight'])
        if expected_size and size != expected_size:
            raise RuntimeError('Window refused the requested empty-state viewport: ' + str((expected_size, state)))
        with Image.open(path) as source:
            if source.size not in (size, tuple(v*2 for v in size)):
                raise RuntimeError('Empty-state screenshot differs from actual viewport')
            image = source.convert('RGB')
            if image.size != size: image = image.resize(size, Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'name': name, 'state': state,
            'screenshot': str(path.relative_to(root))})

    evidence['initial'] = inspect()
    if n in (6, 47, 70, 102):
        dev('resize 640 480'); sample('narrow', expected_size=(640, 480))
        dev('resize 1400 900')
    if n == 6:
        dev('set ui_theme dark'); sample('dark')
        dev('set ui_theme light')
    if n == 99:
        for query in ('  Harbor  ', '全局'):
            dev('dialog-fill snip-search ' + query)
            if not info('class=SnippetCard'):
                raise RuntimeError('Whitespace or visible global scope made snippets disappear')
        dev('mkobj snippet|title=Scope fixture|body=echo scoped|scope=group:prod')
        for query in ('分组: prod', ' GROUP:prod '):
            dev('dialog-fill snip-search ' + query)
            if len(info('class=SnippetCard')) != 1:
                raise RuntimeError('Visible/raw group scope query did not find its snippet')
        sample('scope-query', expect_empty=False)
        dev('dialog-fill snip-search ' + getattr(dev, 'capture_query', NO_MATCH))
        evidence['search_whitespace_visible_scope_and_raw_scope'] = 'passed'
    evidence['restored'] = inspect()
    # Seeding Known Hosts can leave a real success card over subsequent scenes.
    # Wait for its normal lifetime rather than deleting a business notification.
    if n in (100, 101):
        wait_state(dev, 'toast-state', lambda raw: not json.loads(raw), timeout=12)
    (out / f'{key}-empty.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
    return {'empty_state_real_layout_and_restoration': 'passed', 'empty_samples': len(evidence['samples'])}


def verify_mac_appearance(n, dev, data):
    import math
    import sqlite3
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    evidence = {'terminals': info('class=TerminalView'), 'cards': info('class=AppearanceThemeButton')}
    for terminal in evidence['terminals']:
        size, height = (20, 2) if n == 66 else (13, 1.5)
        if terminal['fontSize'] != size or terminal['lineHeight'] != height:
            raise RuntimeError('Default/maximum terminal metrics differ: ' + str(terminal))
        if terminal['cellHeight'] != math.ceil(terminal['naturalFontHeight']*height):
            raise RuntimeError('VT cell height does not follow actual font metrics')
    if n in (62, 63, 66, 130):
        preview = info('id=appearance-preview')[0]
        if list(map(float,re.findall(r'-?\d+(?:\.\d+)?',preview['frame'])))[3] != 300:
            raise RuntimeError('Preview is not 300pt including chrome')
        if len(evidence['cards']) != 4 or sum(card['selected'] for card in evidence['cards']) != 1:
            raise RuntimeError('Theme cards do not retain a single selection')
        for card in evidence['cards']:
            rect = list(map(float,re.findall(r'-?\d+(?:\.\d+)?',card['previewRect'])))
            if rect[3] < 52 or card['haloWidth'] != 3 or abs(card['haloColorAlpha']-.14) > .001 or card['haloHidden'] == card['selected']:
                raise RuntimeError('Theme preview/halo geometry differs: ' + str(card))
        preview_term = next(t for t in evidence['terminals'] if t['isPreview'])
        if not preview_term['readOnly'] or preview_term['cursorBlinkPeriod'] != 1.1:
            raise RuntimeError('Preview lost read-only behavior or blink cadence')
    if n == 32:
        label = info('id=assist-autocomplete-label')[0]
        if label['textColor'] != '#dbe4f5': raise RuntimeError('Autocomplete label uses title instead of foreground')
        evidence['autocomplete_label'] = label
    if n == 130:
        def stored():
            with sqlite3.connect('file:' + str(data/'vault.db') + '?mode=ro', uri=True) as db:
                return json.loads(db.execute("SELECT data FROM objects WHERE type='settings' AND tombstone=0").fetchone()[0])
        def check_reset():
            values = stored()
            if values['theme'] != 'harbor' or float(values['font_size']) != 13 or float(values['line_height']) != 1.5 or values['autocomplete']:
                raise RuntimeError('Reset did not persist all four preferences: ' + str(values))
            if info('id=appearance-autocomplete')[0]['on']:
                raise RuntimeError('Reset did not clear the visible switch')
        check_reset()
        if not any('外观已恢复默认' in toast['body'] and toast['ttl'] == 6 for toast in json.loads(dev('toast-state'))):
            raise RuntimeError('Reset has no six-second success result')
        # Real PTYs in both a two-pane workspace and another tab; hidden tabs
        # must receive settings too, without replacing sessions or leaves.
        mac_recipe(31, dev, data)
        dev('newtab')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][-1]['running'])
        initial = json.loads(dev('appearance-state'))
        if len(initial) != 3: raise RuntimeError('Expected three actual terminal surfaces')
        topology = [(t['tab'], t['index'], t['sessionID']) for t in initial]
        def check_live(size, height, theme=None):
            terminals = json.loads(dev('appearance-state'))
            if [(t['tab'],t['index'],t['sessionID']) for t in terminals] != topology: raise RuntimeError('Appearance replaced a terminal')
            if any(abs(t['fontSize']-size)>.001 or abs(t['lineHeight']-height)>.001 or (theme and t['theme']!=theme) for t in terminals):
                raise RuntimeError('Appearance did not reach every open terminal: ' + str(terminals))
            return terminals
        dev('set font_family Menlo'); dev('set font_size 17'); dev('set line_height 1.15')
        dev('select-sidebar 7')
        preview_term = next(t for t in info('class=TerminalView') if t['isPreview'])
        if (preview_term['requestedFont'],preview_term['fontSize'],preview_term['lineHeight']) != ('Menlo',17,1.15):
            raise RuntimeError('Entering settings overwrote saved legacy preferences')
        evidence['preserved_legacy'] = {'stored': stored(), 'preview': preview_term}
        gestures = []
        def adjust(identifier, value, setting, size, height):
            slider = info('id='+identifier)[0]
            step = (slider['max']-slider['min'])/(slider['ticks']-1)
            count = round((value-slider['value'])/step)
            dev('activate')
            wait_state(dev,'state',lambda raw: json.loads(raw)['appActive'])
            dev('ui-focus id='+identifier)
            window = json.loads(dev('ui-focus-info'))['window']
            for _ in range(abs(count)):
                dev('postkey '+('right' if count>0 else 'left')+' --window '+str(window))
                time.sleep(.04)
            wait_state(dev,'ui-info id='+identifier,lambda raw: abs(json.loads(raw)[0]['value']-value)<.001)
            if abs(float(stored()[setting])-value)>.001: raise RuntimeError('Native slider keyboard input did not persist')
            check_live(size,height)
            gestures.append({'slider':identifier,'value':value,'stored':stored()[setting],'input':'native arrow keys'})
        for size in (20,10,13): adjust('appearance-font-size',size,'font_size',size,1.15)
        for height in (2,1.2,1.7): adjust('appearance-line-height',height,'line_height',13,height)
        dev('ui-focus id=appearance-line-height')
        focus = json.loads(dev('ui-focus-info'))
        dev('postkey right --window '+str(focus['window']))
        wait_state(dev,'ui-info id=appearance-line-height',lambda raw: abs(json.loads(raw)[0]['value']-1.8)<.001)
        check_live(13,1.8)
        if json.loads(dev('ui-focus-info')) != focus: raise RuntimeError('Slider keyboard operation lost focus')
        evidence['native_slider_keyboard_ranges'] = gestures
        evidence['pointer_drag_automation'] = 'blocked: AppKit synthetic pointer attempts did not change the value; failed hook removed; physical dragging remains unverified'
        evidence['native_slider_right_arrow'] = {'value':1.8,'focus_preserved':True}
        for theme in ('harbor','ubuntu','solarized','light'):
            dev('ui-click id=appearance-theme-'+theme)
            wait_state(dev,'ui-info class=AppearanceThemeButton', lambda raw:
                [card['theme'] for card in json.loads(raw) if card['selected']] == [theme])
            check_live(13,1.8,theme)
        dev('snapshot-ui '+str(out/'SM-130-all-live-paper-light.png'))
        dev('ui-click id=appearance-autocomplete')
        if not stored()['autocomplete']: raise RuntimeError('Fixture did not enable autocomplete before reset')
        before = stored()
        with sqlite3.connect(data/'vault.db') as db:
            db.execute("CREATE TRIGGER reject_reset BEFORE UPDATE ON objects WHEN OLD.type='settings' BEGIN SELECT RAISE(ABORT,'reset denied'); END")
        dev('ui-click id=appearance-reset')
        if stored() != before: raise RuntimeError('Rejected reset partially changed preferences')
        check_live(13,1.8,'light')
        if not any(toast['kind']=='err' and '恢复默认失败' in toast['body'] for toast in json.loads(dev('toast-state'))):
            raise RuntimeError('Rejected reset was reported as success')
        dev('snapshot-ui '+str(out/'SM-130-reset-write-error.png'))
        with sqlite3.connect(data/'vault.db') as db: db.execute('DROP TRIGGER reject_reset')
        dev('ui-click id=appearance-reset'); check_reset(); check_live(13,1.5,'harbor')
        if stored()['font_family'] != 'Menlo': raise RuntimeError('Reset unexpectedly overwrote user font family')
        dev('select-sidebar 7')
        check_reset()
        evidence['all_live_terminals_after_reset'] = check_live(13,1.5,'harbor')
        phases = set()
        deadline = time.monotonic()+2
        while time.monotonic()<deadline and len(phases)<2:
            phases.add(next(t for t in info('class=TerminalView') if t['isPreview'])['cursorOn'])
            time.sleep(.08)
        if len(phases)!=2: raise RuntimeError('Preview cursor did not actually blink')
        evidence['preview_cursor_both_phases_observed'] = True
        evidence['reset_failure_atomic_retry_and_persistence'] = 'passed'
    (out/(key+'-appearance.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'terminal_appearance_defaults_cards_metrics_and_controls':'passed',
            **({'native_slider_keyboard_all_tabs_reset_and_failure':'passed'} if n==130 else {})}


def verify_mac_account_extras(dev, data):
    """Signed-out account and disposable recovery evidence, never a fake login."""
    from account_extras import capture_prototype_account
    from PIL import Image
    root = Path(__file__).resolve().parents[2]
    out = root / '.shots/ui-fixes-macos/macos'
    evidence = {'scope': 'signed-out form and fresh disposable BIP39 words; no account service', 'samples': []}
    info = lambda selector: json.loads(dev('ui-info '+selector))
    def sample(name):
        path = out / (name+'.png')
        dev('snapshot-ui '+str(path))
        with Image.open(path) as source:
            image = source.convert('RGB')
            size = json.loads(dev('ui-layout'))
            width, height = size['viewportWidth'], size['viewportHeight']
            if source.size not in ((width,height),(width*2,height*2)):
                raise RuntimeError('Supplementary PNG differs from real viewport')
            if image.size != (width,height): image = image.resize((width,height),Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'path': str(path.relative_to(root)), 'viewport': [width,height]})
    for _ in range(30):
        if not json.loads(dev('toast-state')): break
        dev('ui-click id=operation-toast')
    else: raise RuntimeError('Could not clear earlier responsive feedback')
    dev('resize 1400 900'); dev('select-sidebar 8')
    wait_state(dev,'ui-info class=AccountPage',lambda raw:bool(json.loads(raw)))
    if info('id=account-email')[0]['text'] != '': raise RuntimeError('Login was seeded with a fake account')
    sample('MAC-ACCOUNT-LOGIN-01')
    response = dev('dev-words-random')
    if response.strip() != 'disposable recovery fixture': raise RuntimeError(response)
    wait_state(dev,'dialogs',lambda raw:any(row['kind']=='recovery-words' for row in json.loads(raw)))
    field = info('id=recovery-words')[0]
    words = field['text'].split()
    if len(words) != 24 or field['fontSize'] != 12.5 or field.get('minimumLineHeight') != 25 or field.get('maximumLineHeight') != 25:
        raise RuntimeError('Recovery words lost real count or 12.5/25 metrics')
    # Do not persist plaintext words to the JSON transcript. Images use disposable words.
    evidence['word_metrics'] = {key:field[key] for key in ('fontSize','fontName','minimumLineHeight','maximumLineHeight')}
    sample('MAC-RECOVERY-01')
    screen = out/'MAC-RECOVERY-01-screen.png'
    try:
        dev('snapshot-screen '+str(screen))
        wait_state(dev,'snapshot-screen-state',lambda raw:raw.startswith(('captured','ERR')),timeout=30)
        evidence['native_screen'] = {'status':'captured','path':str(screen.relative_to(root)), 'method':'ScreenCaptureKit'}
    except Exception as error:
        if 'screen-recording-permission-required' not in str(error): raise
        # Use the existing desktop-authorized, own-window-only capture path.
        # Failure here limits this auxiliary evidence, not the baseline viewport scene.
        from capture import capture_native_overlays_from_desktop, app_env
        try:
            capture_native_overlays_from_desktop(dev,screen,app_env(data),('HModalWindow',),'recovery sheet')
            evidence['native_screen'] = {'status':'captured','path':str(screen.relative_to(root)),
                                        'method':'desktop screencapture of isolated Harbor main and HModalWindow IDs',
                                        'ScreenCaptureKit_reason':str(error)}
        except Exception as desktop_error:
            screen.unlink(missing_ok=True)
            evidence['native_screen'] = {'status':'blocked','reason':str(desktop_error),'ScreenCaptureKit_reason':str(error)}
    for command in ('ui-click id=modal-close','postkey escape'):
        dev(command)
        wait_state(dev,'ui-info id=recovery-feedback',lambda raw:bool(json.loads(raw)) and '三词确认' in json.loads(raw)[0]['text'])
        if not json.loads(dev('dialogs')): raise RuntimeError('Recovery dismissed before acknowledgement')
    sample('MAC-RECOVERY-02-close-guard')
    dev('ui-click id=recovery-copy')
    wait_state(dev,'ui-info id=recovery-feedback',lambda raw:'已复制到剪贴板' in json.loads(raw)[0]['text'])
    if dev('dev-recovery-copy-check').strip() != 'clipboard matched 24 disposable words':
        raise RuntimeError('Actual named pasteboard does not contain displayed recovery words')
    sample('MAC-RECOVERY-03-copied')
    dev('resize 640 480')
    wait_state(dev,'ui-layout',lambda raw:json.loads(raw)['viewportWidth']==640 and json.loads(raw)['viewportHeight']==480)
    sample('MAC-RECOVERY-04-narrow')
    dev('ui-click id=recovery-saved')
    wait_state(dev,'ui-info id=recovery-confirm',lambda raw:bool(json.loads(raw)))
    fields = [row for row in info('class=NSTextField') if (row.get('id') or '').startswith('recovery-word-')]
    if len(fields)!=3 or len({row['id'] for row in fields})!=3:
        raise RuntimeError('Recovery challenge must ask three different positions')
    if info('id=recovery-words'): raise RuntimeError('Recovery words still visible during challenge')
    sample('MAC-RECOVERY-05-challenge')
    for row in fields: dev('dialog-fill '+row['id']+' incorrect-fixture')
    dev('ui-click id=recovery-confirm')
    wait_state(dev,'ui-info id=recovery-feedback',lambda raw:'词不匹配' in json.loads(raw)[0]['text'])
    sample('MAC-RECOVERY-06-mismatch')
    for row in fields:
        index = int(row['id'].removeprefix('recovery-word-'))-1
        dev('dialog-fill '+row['id']+' '+words[index])
    dev('ui-click id=recovery-confirm')
    wait_state(dev,'dialogs',lambda raw:not json.loads(raw))
    if info('id=recovery-word-') or info('id=recovery-words'):
        raise RuntimeError('Recovery UI survived confirmation')
    dev('resize 1400 900'); sample('MAC-RECOVERY-07-confirmed')
    evidence['prototype'] = capture_prototype_account(out.parent/'proto')
    evidence['copy'] = 'actual named pasteboard matched; general clipboard untouched'
    evidence['challenge'] = 'three distinct random indices, wrong rejected, correct accepted and sheet removed'
    (out/'MAC-ACCOUNT-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    dev('select-sidebar 0'); dev('resize 900 900')
    return {'signed_out_account_and_disposable_recovery_copy_challenge': 'passed', 'account_supplementary_images':len(evidence['samples'])}


def verify_mac_responsive_layout(dev, data):
    """Exercise the real window boundary, not an assumed requested size."""
    from PIL import Image
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    evidence = {'samples': [], 'logged_in_account': 'blocked: deferred local test service'}
    def rect(raw): return list(map(float, re.findall(r'-?\d+(?:\.\d+)?', raw)))
    def sample(name, width, height=900):
        dev(f'resize {width} {height}')
        state = json.loads(wait_state(dev, 'ui-layout', lambda raw:
            json.loads(raw)['viewportWidth'] == width and json.loads(raw)['viewportHeight'] == height))
        if name.startswith(('hosts', 'appearance', 'snippet')):
            if state['sidebarCompact'] != (width <= 900) or abs(state['sidebarWidth'] - (62 if width <= 900 else 200)) > .5:
                raise RuntimeError('Sidebar uses the wrong viewport boundary: ' + str(state))
        if name.startswith('appearance'):
            if len(state['columns']) != 1: raise RuntimeError('Missing real appearance columns')
            column = state['columns'][0]
            a, b = map(rect, column['panels'])
            if column['stacked'] != (width <= 900): raise RuntimeError('Columns use content width as viewport')
            if width <= 900:
                valid = abs(a[2]-column['width']) <= 1 and abs(b[2]-column['width']) <= 1 and abs(b[1]-a[1]-a[3]-14) <= 1
            else:
                valid = abs(a[2]-b[2]) <= 1 and abs(a[2]+b[2]+14-column['width']) <= 1 and abs(a[1]-b[1]) <= 1
            if not valid: raise RuntimeError('Panel filling/top alignment/gap is wrong: ' + str(column))
            panel = json.loads(dev('ui-info class=VPanel'))[0]
            toggle = json.loads(dev('ui-info class=VSwitch'))[0]
            px, py, pw, ph = rect(panel['frame'])
            tx, ty, tw, th = rect(toggle['frame'])
            if abs(px+pw-tx-tw-18) > 1:
                raise RuntimeError('Autocomplete switch does not follow the filled panel edge')
        if name.startswith('assist'):
            if not state['assistRequested'] or state['assistVisible'] != (width > 900):
                raise RuntimeError('Assist lost user intent or breakpoint: ' + str(state))
            if bool(json.loads(dev('ui-info class=AssistPanel'))) != (width > 900):
                raise RuntimeError('Assist visible content disagrees with its layout')
        path = out / f'SM-80-{name}-{width}x{height}.png'
        dev('snapshot-ui ' + str(path))
        with Image.open(path) as source:
            pixels = source.size
            if pixels not in ((width, height), (width*2, height*2)):
                raise RuntimeError('Actual PNG disagrees with viewport: ' + str((pixels, state)))
            image = source.convert('RGB')
            if pixels != (width, height): image = image.resize((width, height), Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'name': name, 'requested': [width, height],
                                    'actual_pixels': list(pixels), 'layout': state,
                                    'screenshot': str(path.relative_to(out.parents[2]))})
        (out / 'SM-80-responsive.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
        return state

    for width in (900, 901, 640, 1400, 900): sample('hosts', width)
    dev('select-sidebar 7')
    for width in (1400, 901, 900, 640, 901): sample('appearance', width)
    dev('ui-click id=sidebar-toggle')
    hidden = sample('appearance-sidebar-hidden', 901)
    if hidden['sidebarVisible']: raise RuntimeError('Manual sidebar toggle did not hide it')
    dev('ui-click id=sidebar-toggle')
    sample('appearance-short', 1400, 480)
    dev('ui-scroll id=appearance-scroll --edge bottom')
    scrolls = json.loads(dev('ui-info id=appearance-scroll'))
    if not scrolls: raise RuntimeError('Settings has no scroll view')
    x, y, w, h = rect(scrolls[0]['documentVisibleRect'])
    if abs(y+h-scrolls[0]['documentHeight']) > 1:
        raise RuntimeError('Short window cannot reach the settings bottom: ' + str(scrolls))
    sample('appearance-short-bottom', 1400, 480)
    evidence['short_window_bottom_reachable'] = scrolls[0]

    # A real local two-pane workspace, retaining both PTYs and the Assist tab.
    dev('resize 1400 900')
    mac_recipe(31, dev, data)
    topology = re.findall(r'[0-9A-Fa-f-]{36}', dev('ws-state'))
    for width in (1400, 900, 901, 640, 900, 1400):
        sample('assist-theme', width)
        if re.findall(r'[0-9A-Fa-f-]{36}', dev('ws-state')) != topology:
            raise RuntimeError('Resize replaced a workspace leaf')
        if width > 900:
            tabs = json.loads(dev('ui-info id=assist-tab-theme'))
            if not tabs or tabs[0].get('mode') != 'on': raise RuntimeError('Selected Assist tab was lost')
    dev('resize 900 900'); dev('assist off'); dev('resize 1400 900')
    if json.loads(dev('ui-layout'))['assistVisible']: raise RuntimeError('Resize reopened a manually disabled Assist')

    # Store and render a long, whitespace-sensitive Snippet through its normal page.
    body = 'echo    first\n  https://localhost/' + 'abcdefgh12345678/'*18 + '\n\n  echo last'
    dev('select-sidebar 3')
    dev('ui-click id=snip-new')
    wait_state(dev, 'dialogs', lambda raw: any(row['kind'] == 'snip-edit' for row in json.loads(raw)))
    dev('dialog-fill snip-title Responsive code')
    dev('dialog-fill snip-body ' + body)
    dev('dialog-press 保存')
    wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
    heights = []
    for width in (1400, 640, 1400):
        sample('snippet', width)
        fields = [row for row in json.loads(dev('ui-info id=snippet-code')) if row['text'] == body]
        if len(fields) != 1: raise RuntimeError('Snippet whitespace or line breaks changed')
        field = fields[0]
        if field['fontName'] != 'Menlo-Regular' or field['fontSize'] != 12 or abs(field['preferredMaxLayoutWidth']-field['alignmentWidth']) > .5:
            raise RuntimeError('Snippet font/wrapping width differs: ' + str(field))
        heights.append(rect(field['frame'])[3])
    if heights[1] <= heights[0] or abs(heights[0]-heights[2]) > 1:
        raise RuntimeError('Snippet did not reflow and restore its height: ' + str(heights))
    evidence['snippet_heights'] = heights
    dev('select-sidebar 0'); dev('resize 900 900')
    (out / 'SM-80-responsive.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
    return {'actual_900_901_viewports_columns_assist_and_snippet': 'passed',
            'responsive_samples': len(evidence['samples']),
            'account_service': evidence['logged_in_account']}


def verify_mac_vault_components(n, dev, out=None):
    out = Path(out) if out is not None else Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    key = f'SM-{n:02}'
    def info(cls): return json.loads(dev('ui-info class=' + cls))
    evidence = {'boxes':info('VTextBox'), 'text':info('VWrappingLabel'),
                'panels':info('VPanel'), 'headings':info('VPanelHeading'),
                'cards':info('VCard') + info('VTableCard'), 'pills':info('VPill')}
    (out / (key + '-components.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    for row in evidence['text']:
        if row['monospace']:
            if row['fontSize'] != 12.5 or row['lineBreakMode'] != 1:
                raise RuntimeError('Code text lost its 12.5pt character wrapping: ' + str(row))
        elif row['fontSize'] == 12 and not any(abs(row.get('minimumLineHeight', 0)-height) < .01 and
                     abs(row.get('maximumLineHeight', 0)-height) < .01 for height in (18,19.1875)):
            raise RuntimeError('Multiline hint/subtitle has no explicit line height: ' + str(row))
    if n == 13:
        if not any(row.get('backgroundColor') == '#fff7e8' and row.get('borderColor') == '#f3ddb0' for row in evidence['boxes']):
            raise RuntimeError('The actual TOFU hint did not use the warning palette')
        if not any(row.get('textColor') == '#8a6116' and row.get('maximumLineHeight') == 19.1875 for row in evidence['text']):
            raise RuntimeError('TOFU text color/line height differs')
    for surface in evidence['panels'] + evidence['cards']:
        if surface['masksToBounds'] or surface['shadowRadius'] != 1 or abs(surface['shadowColorAlpha']-.05) > .001 or surface['shadowOpacity'] == 0:
            raise RuntimeError('Card shadow is clipped or has wrong metrics: ' + str(surface))
        if surface['class'] != 'VPanel' and not surface['contentClipped']:
            raise RuntimeError('Table content lost its rounded clipping')
    for row in evidence['headings']:
        expected = 4 if row.get('followingSubtitle') else 12
        if row.get('followingSpacing') != expected: raise RuntimeError('Panel heading/subtitle margin differs')
    for pill in evidence['pills']:
        expected = {'#e6f6ee':'#22a06b','#fbe9ea':'#e5484d'}.get(pill.get('backgroundColor'))
        if expected and (pill.get('pillTextColor') != expected or pill.get('dotColor', expected) != expected):
            raise RuntimeError('Pill text/dot does not match the semantic color: ' + str(pill))
    if n == 40 and not any(row.get('backgroundColor') == '#e6f6ee' for row in evidence['pills']):
        raise RuntimeError('The real listening forward did not show an on pill')
    if n == 38:
        fingerprints = [row for row in info('NSTextField') if row.get('text', '').startswith('SHA256:')]
        if not fingerprints or any(row['fontSize'] != 12.5 or not row['monospace'] or row['textColor'] != '#1c2333' for row in fingerprints):
            raise RuntimeError('Actual Keychain fingerprints do not use the tool table 12.5pt/text mono font')
    if n == 62:
        import io
        from PIL import Image, ImageCms
        raw = out / (key + '-shadow-screen-native.png')
        dev.capture_native_window(raw)
        source = Image.open(raw)
        profile = source.info.get('icc_profile')
        if not profile and source.info.get('srgb') is None:
            raise RuntimeError('Shadow capture has no declared color space')
        srgb = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
        original = ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
        screen = ImageCms.profileToProfile(source.convert('RGB'), original, srgb, outputMode='RGB')
        screen = screen.resize((1400,900), Image.Resampling.LANCZOS)
        screen.save(out / (key + '-shadow-screen-srgb.png'), icc_profile=srgb.tobytes())
        samples = []
        for panel in evidence['panels']:
            x,y,width,height = map(float,re.findall(r'-?\d+(?:\.\d+)?',panel['frame']))
            bottom = round(900-y); middle = round(x+width/2)
            if not 0 <= bottom < 885: continue
            values = [screen.getpixel((middle,bottom+delta)) for delta in range(1,10)]
            drop = max(sum(values[-1])-sum(value) for value in values[1:5])
            samples.append({'frame':panel['frame'],'point':[middle,bottom],'below_edge_rgb':values,'sum_rgb_drop':drop})
        evidence['shadow_profile'] = ImageCms.getProfileDescription(original).strip()
        evidence['shadow_samples'] = samples
        (out / (key + '-components.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        if not any(row['sum_rgb_drop'] >= 3 for row in samples):
            raise RuntimeError('No shadow ink is visible beyond the actual panel edge: ' + str(samples))
    (out / (key + '-components.json')).write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'shared_component_colors_text_metrics_and_unclipped_shadows':'passed'}


def verify_mac_colors(n, dev, out=None):
    import hashlib
    import io
    from PIL import Image, ImageCms
    from statistics import median
    out = out or Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    key = f'SM-{n:02}'
    raw_path = out / (key + '-screen-native.png')
    window = dev.capture_native_window(raw_path)
    source = Image.open(raw_path)
    profile = source.info.get('icc_profile')
    if not profile and source.info.get('srgb') is None:
        raise RuntimeError('System window PNG has no ICC profile or sRGB declaration')
    srgb = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))
    original_profile = ImageCms.ImageCmsProfile(io.BytesIO(profile)) if profile else srgb
    screen = ImageCms.profileToProfile(source.convert('RGB'), original_profile, srgb, outputMode='RGB')
    screen = screen.resize((1400, 900), Image.Resampling.LANCZOS)
    screen.save(out / (key + '-screen-srgb.png'), icc_profile=srgb.tobytes())
    # The collector publishes the main PNG to this directory only after
    # verification returns. Capture a fresh bitmap instead of reading an older
    # successful run's main PNG while the current run is still in staging.
    app_path = out / (key + '-appkit-srgb.png')
    dev('snapshot-ui ' + str(app_path))
    app = Image.open(app_path).convert('RGB')
    samples = [('titlebar', (800, 20), '#222939')]
    if n in (1, 63): samples.append(('active-tab', (95, 15), '#39415a'))
    if n == 1:
        samples += [('content', (1300, 700), '#edf1f4'), ('sidebar', (180, 700), '#f7f9fb'),
                    ('sidebar-active', (180, 82), '#e3e8ee')]
    if n in (16, 64, 65):
        samples += [('terminal-bg', (1000, 700), {16:'#0a0f1e',64:'#300a24',65:'#002b36'}[n])]
    if n == 63:
        previews = json.loads(dev('ui-info class=AppearanceThemeButton'))
        backgrounds = {'Harbor Dark':'#0a0f1e','Ubuntu':'#300a24','Solarized Dark':'#002b36','Paper Light':'#f7f9fb'}
        if {row['label'] for row in previews} != set(backgrounds):
            raise RuntimeError('The four actual theme previews are not visible')
        for row in previews:
            x, y, width, height = map(float, re.findall(r'-?\d+(?:\.\d+)?', row['frame']))
            px, py, pw, ph = map(float, re.findall(r'-?\d+(?:\.\d+)?', row['previewRect']))
            samples.append(('preview-' + row['label'], (round(x+px+pw-5), round(900-y-height+py+ph/2)), backgrounds[row['label']]))
    evidence = {'window':window, 'system_png_size':source.size,
                'system_profile':ImageCms.getProfileDescription(original_profile).strip(),
                'system_profile_sha256':hashlib.sha256(profile).hexdigest() if profile else None,
                'system_png_sha256':hashlib.sha256(raw_path.read_bytes()).hexdigest(),
                'appkit_png_sha256':hashlib.sha256(app_path.read_bytes()).hexdigest(),
                'comparison_space':'sRGB; ICC transform before resizing system PNG', 'samples':[]}
    for name, (x,y), expected_hex in samples:
        expected = tuple(bytes.fromhex(expected_hex[1:]))
        def sample(image):
            pixels = list(image.crop((x-1,y-1,x+2,y+2)).getdata())
            return tuple(int(median(p[i] for p in pixels)) for i in range(3))
        actual, native = sample(app), sample(screen)
        evidence['samples'].append({'name':name,'point':[x,y],'expected':expected_hex,
                                    'appkit_rgb':actual,'system_srgb':native})
    (out / (key + '-colors.json')).write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + '\n')
    mismatches = [row for row in evidence['samples'] if any(
        abs(value - target) > (1 if route == 'appkit_rgb' else 2) for route in ('appkit_rgb', 'system_srgb')
        for value, target in zip(row[route], bytes.fromhex(row['expected'][1:])))]
    if mismatches:
        raise RuntimeError('sRGB color samples differ from source: ' + str(mismatches))
    return {'source_srgb_appkit_and_profile_converted_system_window_colors':'passed'}


def verify_mac_sftp_visuals(n, dev, data):
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    def cells(): return json.loads(dev('ui-info class=SftpFileCell'))
    def check_cells(rows):
        if not rows: raise RuntimeError('No real file-table cells were visible')
        for row in rows:
            if any(abs(row.get(key, -1) - expected) > .1 for key, expected in
                   [('leadingInset', 14), ('trailingInset', 14), ('topInset', 8), ('bottomInset', 8), ('fontSize', 12.5)]):
                raise RuntimeError('File cell does not preserve its own 8x14 padding: ' + str(row))
            if row['lineBreakMode'] != 4: raise RuntimeError('File cell does not use tail truncation')
    evidence = {'cells': cells()}
    if n in (49, 56): check_cells(evidence['cells'])
    if n == 49:
        long_name = 'very-long-' + 'abcdef' * 20 + '.log'
        path = data / 'left' / long_name
        path.write_text('isolated long filename fixture\n')
        dev('sftp-op 0 refresh')
        wait_state(dev, 'ui-info class=SftpFileCell', lambda raw: any(row.get('text') == long_name for row in json.loads(raw)))
        dev('snapshot-ui ' + str(out / 'SM-49-long-filename.png'))
        if not any(row['tooltip'].endswith(long_name) for row in json.loads(dev('ui-ax class=SftpFileCell'))):
            raise RuntimeError('Truncated filename lost its complete path tooltip')
        dev('resize 900 900')
        evidence['narrow_requested_size'] = [900, 900]
        evidence['narrow_actual_windows'] = json.loads(dev('ui-windows'))
        dev('snapshot-ui ' + str(out / 'SM-49-narrow.png'))
        evidence['narrow_cells'] = cells(); check_cells(evidence['narrow_cells'])
        dev('resize 1400 900')
        path.unlink(); dev('sftp-op 0 refresh')
    else:
        def field(prefix):
            rows = json.loads(dev('ui-info id=' + prefix + '-1'))
            if len(rows) != 1: raise RuntimeError('Missing transfer text field: ' + prefix)
            return rows[0]
        name, direction, stats = [field(prefix) for prefix in ('xfer-name', 'xfer-direction', 'xfer-stats')]
        for row, width in ((name, 150), (direction, 130), (stats, 110)):
            if abs(row['alignmentWidth'] - width) > .1:
                raise RuntimeError('Transfer row uses the wrong text width: ' + str(row))
        if not name['monospace'] or name['fontSize'] != 12.5 or float(name['fontWeight']) < .2 or name['lineBreakMode'] != 4:
            raise RuntimeError('Transfer filename lost mono/semibold/tail style: ' + str(name))
        if not stats['monospace'] or stats['fontSize'] != 12.5 or stats['alignment'] != 2:
            raise RuntimeError('Transfer statistics lost monospace/right alignment: ' + str(stats))
        bars = json.loads(dev('ui-info class=TransferProgressView'))
        if not bars or any(bar['trackWidth'] < 60 for bar in bars): raise RuntimeError('Transfer track is narrower than 60px')
        for bar in bars:
            if float(re.findall(r'-?\d+(?:\.\d+)?', bar['frame'])[3]) != 5:
                raise RuntimeError('Transfer track is not 5px high')
        if bars[0]['gradientVisible'] != (n == 55): raise RuntimeError('Running/completed gradient state is wrong: ' + str(bars))
        evidence.update({'name': name, 'direction': direction, 'stats': stats, 'progress': bars})
        dev('snapshot-ui ' + str(out / f'SM-{n:02}-transfer-style.png'))
    (out / f'SM-{n:02}-visual-geometry.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + '\n')
    return {'sftp_real_cell_padding_font_and_tail_truncation': 'passed' if n in (49, 56) else 'covered_by_SM-49',
            **({'sftp_long_filename_tooltip_and_minimum_window': 'passed'} if n == 49 else
               {'transfer_150_130_110_mono_font_5px_track_and_gradient_state': 'passed'})}


def verify_mac_action_affordances(n, dev, data):
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    if n == 69:
        state = json.loads(dev('ui-ax id=bell'))[0]
        if state['role'] != 'AXButton' or state['label'] != '通知中心' or state['tooltip'] != '通知中心':
            raise RuntimeError('Notification button has no readable native name/help')
        dev('ui-hover id=bell')
        state = json.loads(dev('ui-ax id=bell'))[0]
        if abs(state['backgroundAlpha'] - .08) > .001:
            raise RuntimeError('Notification button lost its white/8% hover feedback')
        dev('snapshot-ui ' + str(out / 'SM-69-bell-hover.png'))
        return {'notification_button_native_label_tooltip_and_hover': 'passed'}
    if n == 45:
        def header(): return json.loads(dev('ui-info id=logs-sort'))[0]
        title = header()['sortTitle']
        dev('ui-hover id=logs-sort --at 25 18')
        wait_state(dev, 'ui-info id=logs-sort', lambda raw: json.loads(raw)[0]['sortHovered'])
        dev('snapshot-ui ' + str(out / 'SM-45-date-hover.png'))
        dev('ui-hover id=logs-sort --at 100 18')
        wait_state(dev, 'ui-info id=logs-sort', lambda raw: not json.loads(raw)[0]['sortHovered'])
        dev('ui-ax-press id=logs-sort')
        wait_state(dev, 'ui-info id=logs-sort', lambda raw: json.loads(raw)[0]['sortTitle'] != title)
        dev('ui-ax-press id=logs-sort')
        wait_state(dev, 'ui-info id=logs-sort', lambda raw: json.loads(raw)[0]['sortTitle'] == title)
        return {'date_sort_text_hover_exit_and_existing_native_ax_press': 'passed'}
    import shlex
    raw = dev('mkobj host|name=Accessible card Local|proto=local|os=local')
    host = re.search(r'\bid=(\S+)', raw)[1]
    dev('select-sidebar 0')
    dev('mode grid')
    selector = 'id=host-connect-' + host
    wait_state(dev, 'ui-info ' + selector, lambda raw: bool(json.loads(raw)))
    state = json.loads(dev('ui-ax ' + selector))[0]
    if state['role'] != 'AXButton' or 'Accessible card Local' not in state['label'] or state['tooltip'] != '连接':
        raise RuntimeError('Host connect action has no native button role or target label')
    card = json.loads(dev('ui-info id=host-card-' + host))[0]
    width = float(re.findall(r'-?\d+(?:\.\d+)?', card['frame'])[2])
    dev(f'ui-hover id=host-card-{host} --at {width - 30} 32')
    dev('snapshot-ui ' + str(out / 'SM-04-connect-hover.png'))
    before = len(json.loads(dev('state'))['tabs'])
    dev('ui-click ' + selector)
    wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before + 1 and json.loads(raw)['tabs'][-1].get('running'))
    marker = data / 'host-card-connected'
    dev('type printf card-ok > ' + shlex.quote(str(marker)) + r'\n')
    wait_state(dev, 'state', lambda _: marker.exists())
    if marker.read_text() != 'card-ok': raise RuntimeError('Host card did not open the intended real Local PTY')
    return {'host_connect_native_button_target_label_tooltip_and_real_local_route': 'passed'}


def verify_mac_log_export(dev, data):
    import csv
    failed = data / 'absent/export-failed.csv'
    dev('logs-export csv ' + str(failed))
    wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'err' and 'export-failed.csv' in row['body'] for row in json.loads(raw)))
    if failed.exists(): raise RuntimeError('Failed log export unexpectedly produced a file')
    output = data / 'exported-logs.csv'
    dev('logs-export csv ' + str(output))
    wait_state(dev, 'toast-state', lambda raw: any(row['kind'] != 'err' and 'exported-logs.csv' in row['body'] for row in json.loads(raw)))
    rows = list(csv.DictReader(output.read_text(encoding='utf-8-sig').splitlines()))
    if len(rows) != 1 or rows[0]['Protocol'] != 'SSH':
        raise RuntimeError('Log export receipt does not describe the real CSV')
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-46-results.png'
    dev('snapshot-ui ' + str(out))
    return {'log_export_real_csv_write_error_and_count_receipts': 'passed'}


def verify_mac_export_panel(n, dev, data):
    filename = {46: 'harbor-logs.csv', 122: 'harbor-hosts.json', 123: 'harbor_pubkeys.txt', 124: 'harbor-forwards.json'}[n]
    def closed():
        wait_state(dev, 'ui-windows', lambda raw: not any(w['visible'] and w['class'] == 'NSSavePanel' for w in json.loads(raw)))
    dev('ui-panel-cancel'); closed()
    if (data / filename).exists() or any(filename in row['body'] for row in json.loads(dev('toast-state'))):
        raise RuntimeError('Cancelling the native export wrote a file or advertised success')
    result = {'native_export_panel_cancel_is_quiet_and_writes_no_file': 'passed',
              'native_save_panel_confirmation': 'not_automated_remote_panel_runs_in_system_process'}
    if n == 124:
        dev('mkobj snippet|title=Native export fixture|body=printf native-export|scope=global')
        dev('select-sidebar 3')
        dev('ui-click id=snip-menu')
        wait_state(dev, 'ui-info class=VMenuItem', lambda raw: bool(json.loads(raw)))
        dev('ui-click id=vmenu-item-2')
        wait_state(dev, 'ui-windows', lambda raw: any(w['visible'] and w['class'] == 'NSSavePanel' for w in json.loads(raw)))
        out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-124-snippet-save.png'
        dev.capture_native_panel(out)
        dev('ui-panel-cancel'); closed()
        if (data / 'harbor-snippets.json').exists() or any('harbor-snippets.json' in row['body'] for row in json.loads(dev('toast-state'))):
            raise RuntimeError('Cancelling native Snippet export wrote a file or advertised success')
        result['snippet_export_ordinary_menu_native_panel_and_cancel'] = 'passed'
        result['snippet_export_panel_capture_method'] = 'macOS screencapture of isolated Harbor window IDs'
    return result


def verify_mac_form_fields(n, dev):
    """Exercise native responders; alignment padding excludes the surface border."""
    from PIL import Image
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    key = f'SM-{n:02}'
    info = lambda selector: json.loads(dev('ui-info ' + selector))
    rect = lambda row: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', row['frame'])))
    evidence = {'samples': []}

    def sample(name, state):
        path = out/f'{key}-form-{name}.png'
        dev('snapshot-ui ' + str(path))
        with Image.open(path) as source:
            if source.size not in ((1400,900), (2800,1800)):
                raise RuntimeError('Form capture does not match the restored 1400x900 viewport')
            image = source.convert('RGB')
            if image.size != (1400,900): image = image.resize((1400,900), Image.Resampling.LANCZOS)
        image.save(path)
        evidence['samples'].append({'name':name, 'state':state,
            'screenshot':str(path.relative_to(out.parents[2]))})

    if n == 9:
        title = info('id=drawer-title')[0]; close = info('id=drawer-close')[0]
        if title['fontSize'] != 16 or close['iconWidth'] != 13:
            raise RuntimeError('Drawer title/close dimensions differ')
        dev('ui-hover id=drawer-close')
        close = info('id=drawer-close')[0]
        if close.get('hoverBackground') != '#e4e8ed' or close['cornerRadius'] != 6:
            raise RuntimeError('Drawer close hover differs: '+str(close))
        sample('close-hover', {'title':title,'close':close})
        dev('ui-hover id=drawer-close --leave')
        if info('id=drawer-close')[0].get('hoverBackground'):
            raise RuntimeError('Drawer close hover did not clear')
    else:
        if n==12:
            forms=info('class=HostForm')
            if len(forms)!=1 or info('id=host-drawer'):
                raise RuntimeError('Expected one editor sheet with no stale detail drawer')
            sample('single-editor-layer',{'editor':forms[0],'stale_drawer':False})
        fields = {11:('hf-alias','hf-address','hf-port','hf-proto','hf-group'),
                  12:('hf-alias','hf-proto','hf-group'),
                  39:('kgen-name','kgen-pass','kgen-type'),
                  41:('fwdf-bind','fwdf-port','fwdf-dest','fwdf-via')}[n]
        for field in fields:
            dev('activate')
            wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
            dev('ui-focus id=' + field)
            focus=json.loads(wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == field))
            field_window=focus['window']
            # Programmatic responder changes between native popups need a
            # display pass, just like the existing text-editor focus probe.
            dev('snapshot-ui ' + str(out/f'{key}-form-{field}.png'))
            raw = wait_state(dev, 'ui-info class=ModalFieldBox', lambda raw:
                [b.get('inputID') for b in json.loads(raw) if b.get('window')==field_window and b.get('inputFocused')] == [field])
            boxes = [b for b in json.loads(raw) if b.get('window')==field_window]
            box = next(b for b in boxes if b.get('inputID') == field)
            if (box['haloWidth'] != 3 or abs(box['haloColorAlpha']-.13) > .001
                    or box['haloHidden'] or box['haloAnimations'] or box['haloShadowOpacity'] != 0
                    or box['inputFontSize'] != 13 or box['cornerRadius'] != 8 or box['borderWidth'] != 1):
                raise RuntimeError('Native field surface/focus halo differs: '+str(box))
            if box['inputClass'] != 'NSPopUpButton' and abs(box['inputPaddingX']-12) > .01:
                raise RuntimeError('Text alignment padding must be 12pt: '+str(box))
            sample(field, {'focus':json.loads(dev('ui-focus-info')), 'boxes':boxes})
        if n in (11,12):
            positions = []
            for edge in ('top','bottom'):
                dev('ui-scroll id=modal-body-scroll --edge '+edge)
                hint = info('id=hf-sync-hint')[0]; text = info('id=hf-sync-text')[0]
                save = info('id=hf-save')[0]; root = info('class=HostForm')[0]
                hx,hy,hw,hh = rect(hint); sx,sy,sw,sh = rect(save)
                rx,ry,rw,rh = rect(root)
                if abs(hy-sy-sh-20) > 1 or hy+hh > ry+rh or sy < ry:
                    raise RuntimeError('Sync disclosure and Save exceed fixed footer: '+str((hint,save,root)))
                if text['fontSize'] != 12 or abs(text.get('minimumLineHeight',0)-19.1875) > .01:
                    raise RuntimeError('Sync hint text style differs: '+str(text))
                positions.append((hint['frame'],save['frame']))
                sample('footer-'+edge, {'hint':hint,'text':text,'save':save,'root':root})
            if positions[0] != positions[1]:
                raise RuntimeError('Sync disclosure moved while body scrolled')
            dev('ui-scroll id=modal-body-scroll --edge top')
    (out/f'{key}-form.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {'native_field_responders_alignment_padding_halo_and_fixed_disclosure':'passed',
            'form_samples':len(evidence['samples'])}


def verify_mac_exports(dev, data):
    import hashlib
    key = dev('kc-gen ed25519 export-fixture').strip()
    public = next(row['public'] for row in json.loads(dev('kc-list')) if row['id'] == key)
    dev('setsecret ' + key + '|passphrase|export-secret-marker')
    dev('mkobj host|name=Export Local|proto=local')
    dev('mkobj snippet|title=Export fixture|body=printf export-fixture|scope=global')
    dev('mkobj forward|name=Export forward|kind=dynamic|bind=127.0.0.1|port=0#i')
    dev('mkobj known|host=export.invalid|keytype=ssh-ed25519|key=' + public.split()[1])
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    evidence = {}
    def clear_cards():
        while json.loads(dev('toast-state')):
            dev('ui-click id=operation-toast')
    for kind, suffix in (('hosts', 'json'), ('snippets', 'json'), ('forwards', 'json'),
                         ('public', 'txt'), ('known', 'txt'), ('csv', 'csv'), ('logs', 'json')):
        clear_cards()
        output = data / f'export {kind}.{suffix}'
        dev('export-file ' + kind + ' ' + str(output))
        receipt = json.loads(wait_state(dev, 'toast-state', lambda raw: any(
            row['kind'] != 'err' and output.name in row['body'] for row in json.loads(raw))))[-1]
        payload = output.read_text(encoding='utf-8')
        if 'export-secret-marker' in payload or 'PRIVATE KEY' in payload:
            raise RuntimeError('An export exposed secret material')
        count = 0 if kind in ('csv', 'logs') else 1
        if f' {count} ' not in receipt['body'] or receipt['ttl'] != 6:
            raise RuntimeError('Export receipt count/lifetime does not describe its file: ' + str(receipt))
        if kind in ('hosts', 'snippets', 'forwards', 'logs'):
            root = json.loads(payload)
            if len(root['hosts'] if kind == 'hosts' else root) != count:
                raise RuntimeError('JSON payload count differs from its receipt')
        if kind == 'public' and public.strip() not in payload:
            raise RuntimeError('Public key export differs from the actual Vault public field')
        if kind == 'hosts': dev('snapshot-ui ' + str(out / 'SM-121-export-hosts.png'))
        clear_cards()
        failed = data / 'absent' / f'failed-{kind}.{suffix}'
        dev('export-file ' + kind + ' ' + str(failed))
        wait_state(dev, 'toast-state', lambda raw: any(
            row['kind'] == 'err' and failed.name in row['body'] for row in json.loads(raw)))
        if failed.exists(): raise RuntimeError('Failed export unexpectedly produced a file')
        if kind == 'hosts': dev('snapshot-ui ' + str(out / 'SM-121-export-error.png'))
        evidence[kind] = {'count': count, 'filename': output.name,
                          'sha256': hashlib.sha256(output.read_bytes()).hexdigest(), 'failed_write': 'passed'}
    (out / 'SM-121-export-results.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + '\n')
    return {'all_seven_export_formats_actual_bytes_counts_errors_and_secret_exclusion': 'passed',
            'exports_with_spaces_in_paths_and_6s_receipts': 'passed',
            'export_results': '.shots/ui-fixes-macos/macos/SM-121-export-results.json'}


def verify_mac_imports(dev, data):
    import sqlite3
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    def clear_cards():
        while json.loads(dev('toast-state')):
            dev('ui-click id=operation-toast')
    def load(kind, path, fragments, error=False):
        clear_cards()
        dev('select-sidebar ' + str({'ssh': 0, 'hosts': 0, 'snippets': 3, 'known': 4}[kind]))
        dev('import-file ' + kind + ' ' + str(path))
        cards = json.loads(wait_state(dev, 'toast-state', lambda raw: any(
            all(fragment in row['body'] for fragment in [path.name, *fragments])
            and (row['kind'] == 'err') == error for row in json.loads(raw))))
        if json.loads(dev('dialogs')): raise RuntimeError('Import result opened a blocking alert')
        if cards[-1]['ttl'] != 6: raise RuntimeError('Import receipt does not use the 6s information lifetime')
        return cards[-1]
    config = data / 'mapping ssh-config'
    identity = data / 'not-read-identity'
    config.write_text(f'Host import-bastion\n HostName 127.0.0.1\nHost import-target\n HostName import.invalid\n User deploy\n IdentityFile {identity}\n ProxyJump import-bastion,other@127.0.0.2:2202\n ProxyCommand ignored-command\n')
    load('ssh', config, ['已导入 2 台主机', '新增 1 台跳板', '有 1 条导入警告'])
    dev('snapshot-ui ' + str(out / 'SM-121-import-mappings.png'))
    dev('ui-click id=toast-action')
    wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'import-warnings' for d in json.loads(raw)))
    dev('snapshot-ui ' + str(out / 'SM-121-import-warnings.png'))
    dev('dialog-press 关闭')
    wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
    load('ssh', config, ['已导入 0 台主机', '跳过 2 台'])
    with sqlite3.connect(data / 'vault.db') as db:
        hosts = [json.loads(row[0]) for row in db.execute("SELECT data FROM objects WHERE type='host' AND tombstone=0")]
    target = next(h for h in hosts if h.get('name') == 'import-target')
    if target.get('identity_file') != str(identity) or len(target.get('jump', [])) != 2:
        raise RuntimeError('SSH receipt claimed mappings not present in the actual Vault')
    host_json = data / 'host import.json'
    host_json.write_text(json.dumps([{'name': 'JSON import target', 'address': 'json.invalid', 'proto': 'ssh'}]))
    load('hosts', host_json, ['已导入 1 台主机'])
    load('hosts', host_json, ['已导入 0 台主机', '跳过 1 台'])
    snippets = data / 'snippets import.json'
    snippets.write_text(json.dumps([{'title': 'Imported UI fixture', 'body': 'printf "import-fixture"', 'scope': 'global', 'run': True}, None, {}]))
    load('snippets', snippets, ['已导入 1 条 Snippet', '跳过 2 条', '有 2 条导入警告'])
    dev('snapshot-ui ' + str(out / 'SM-121-import-snippets.png'))
    with sqlite3.connect(data / 'vault.db') as db:
        stored = [json.loads(row[0]) for row in db.execute("SELECT data FROM objects WHERE type='snippet' AND tombstone=0")]
    imported = next(row for row in stored if row.get('title') == 'Imported UI fixture')
    if imported.get('run') is not True or imported.get('body') != 'printf "import-fixture"':
        raise RuntimeError('Snippet import lost run or escaped body data')
    bad = data / 'bad syntax.json'; bad.write_text('{')
    load('snippets', bad, ['JSON 解析失败'], error=True)
    dev('snapshot-ui ' + str(out / 'SM-121-import-error.png'))
    load('snippets', data / 'missing.json', ['无法读取文件'], error=True)
    empty = data / 'invalid entries.json'; empty.write_text('[null,{}]')
    load('snippets', empty, ['未识别到有效条目', '有 2 条导入警告'])
    partial = data / 'partial import.json'
    partial.write_text(json.dumps([{'title': 'partial first', 'body': 'printf first'}, {'title': 'deny import', 'body': 'printf deny'}, {'title': 'must not import later', 'body': 'printf later'}]))
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute("CREATE TRIGGER deny_capture_import BEFORE INSERT ON objects WHEN json_extract(NEW.data,'$.title')='deny import' BEGIN SELECT RAISE(ABORT,'denied'); END")
    try:
        load('snippets', partial, ['导入未完成', '已写入 1 条'], error=True)
        dev('snapshot-ui ' + str(out / 'SM-121-import-partial.png'))
    finally:
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute('DROP TRIGGER deny_capture_import')
    with sqlite3.connect(data / 'vault.db') as db:
        titles = [row[0] for row in db.execute("SELECT json_extract(data,'$.title') FROM objects WHERE type='snippet' AND tombstone=0")]
    if 'partial first' not in titles or 'deny import' in titles or 'must not import later' in titles:
        raise RuntimeError('Partial import receipt differs from actual persisted rows')
    public = json.loads(dev('kc-list'))[0]['public']
    known = data / 'known hosts import'
    known.write_text('import.invalid ' + public + '\ninvalid-line\n')
    load('known', known, ['已导入 1 条 Known Host', '有 1 条导入警告'])
    load('known', known, ['已导入 0 条 Known Host', '跳过 1 条'])
    return {'ssh_import_actual_counts_jump_identity_mappings_duplicate_and_warning_sheet': 'passed',
            'host_json_counts_and_duplicate_receipts': 'passed',
            'snippet_read_syntax_invalid_entries_run_and_partial_write_receipts': 'passed',
            'known_hosts_actual_duplicate_counts_and_warning_receipts': 'passed',
            'import_feedback_nonblocking_6s_and_warning_details': 'passed'}


def verify_mac_prompt_keys(n, dev, data, variables):
    field = 'snipvar-path' if n == 112 else 'sftp-rename' if n == 92 else 'sftp-mkdir'
    def focused():
        dev('activate')
        wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
        return json.loads(wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == field and json.loads(raw).get('keyWindow')))
    def text():
        return json.loads(dev('ui-info id=' + field))[0]['text']
    initial = text()
    state = focused()
    selection = list(map(int, re.findall(r'\d+', state.get('selection', ''))))
    if selection != [0, len(initial.encode('utf-16-le')) // 2]:
        raise RuntimeError('Prompt did not select its actual initial value: ' + str(state))
    dev('postkey space --window ' + str(state['window']))
    wait_state(dev, 'ui-info id=' + field, lambda raw: json.loads(raw)[0]['text'] == ' ')
    dev('postkey escape --window ' + str(state['window']))
    wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
    wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
    if n != 112 and (not (data / 'left/notes.md').is_file() or (data / 'left/new-folder').exists()):
        raise RuntimeError('Escape from the focused prompt modified disposable files')
    if n == 112:
        dev('snip-send ' + variables['snippet'])
    else:
        dev('sftp-op 0 ' + ('rename' if n == 92 else 'mkdir'))
    state = focused()
    if text() != initial:
        raise RuntimeError('Cancelling the prompt changed its next prefilled value')
    if n == 92:
        dev('dialog-fill sftp-rename keyboard.md')
        dev('postkey return --window ' + str(state['window']))
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        wait_state(dev, 'toast-state', lambda raw: any('已重命名' in row['body'] and row['kind'] == 'info' for row in json.loads(raw)))
        if not (data / 'left/keyboard.md').is_file() or (data / 'left/notes.md').exists():
            raise RuntimeError('Native Return did not confirm the rename in its actual directory')
    return {'prompt_initial_field_prefill_selection_first_key_and_escape': 'passed',
            **({'prompt_native_return_renames_real_file': 'passed'} if n == 92 else {})}


def verify_mac_desktop_focus(n, dev, data, variables):
    def ax():
        rows = json.loads(dev('ui-ax class=RdCanvasView'))
        if len(rows) != 1: raise RuntimeError('Expected one actual remote canvas')
        return rows[0]
    state = ax()
    if not state['element'] or state['role'] != 'AXImage' or not state['label'] or not state['tooltip'] or not state['help']:
        raise RuntimeError('Remote desktop lacks an accessible name or keyboard guidance: ' + str(state))
    dev('ui-focus class=RdCanvasView')
    dev('pal-open')
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'pal-field')
    if ax()['focusRingVisible']:
        raise RuntimeError('Remote desktop still shows focus while Palette owns keyboard input')
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    dev('snapshot-ui ' + str(out / f'SM-{n:02}-unfocused.png'))
    dev('postkey escape')
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('class') == 'RdCanvasView')
    state = ax()
    if not state['focused'] or not state['focusRingVisible']:
        raise RuntimeError('Remote desktop did not restore native focus and its visible ring')
    dev('snapshot-ui ' + str(out / f'SM-{n:02}-focused.png'))
    (out / f'SM-{n:02}-ax.json').write_text(json.dumps(state, ensure_ascii=False, indent=2) + '\n')
    if n == 118:
        if variables['rdp_server'].last != 'whoami':
            raise RuntimeError('RDP fixture did not retain the actual initial keyboard result')
        dev('postkey return')
        wait_state(dev, 'rd', lambda _: variables['rdp_server'].last == '')
    return {'desktop_native_name_help_and_focus_ring_follow_first_responder': 'passed',
            'desktop_palette_close_restores_keyboard_target': 'passed',
            **({'desktop_first_return_after_overlay_reaches_real_rdp': 'passed'} if n == 118 else {})}


def verify_mac_terminal_accessibility(n, dev, data):
    import shlex
    if n == 27:
        dev('ws-focus-pane 0')
    dev('find-close')
    ready, received = data / 'terminal-focus-ready', data / 'terminal-focus-byte'
    code = ('import os,tty,termios; '
            'print("HARBOR-AX-READABLE",flush=True); '
            'old=termios.tcgetattr(0); tty.setraw(0); '
            f'open({str(ready)!r},"w").write("ready"); '
            f'open({str(received)!r},"wb").write(os.read(0,1)); '
            'termios.tcsetattr(0,termios.TCSADRAIN,old)')
    dev('type python3 -c ' + shlex.quote(code) + r'\n')
    wait_state(dev, 'state', lambda _: ready.exists())
    if n == 27:
        dev('ws-focus-pane 1')
    dev('find-open')
    dev('find-type HARBOR-AX')
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'find-field')
    dev('ui-click class=TerminalView')  # first workspace pane, or the single terminal
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('class') == 'TerminalView')
    dev('postkey space')  # a real window event, not the direct type/session hook
    wait_state(dev, 'state', lambda _: received.exists() and received.stat().st_size > 0)
    if received.read_bytes() != b' ':
        raise RuntimeError('The first key after clicking output did not reach the original PTY')
    fields = json.loads(dev('ui-info id=find-field'))
    if not fields or fields[0]['text'] != 'HARBOR-AX':
        raise RuntimeError('Output click left text input routed to the Find field')
    states = json.loads(dev('ui-ax class=TerminalView'))
    if not states or (n == 27 and len(states) != 2):
        raise RuntimeError('Native AX did not expose the visible terminal panes')
    for state in states:
        if not state['element'] or state['role'] != 'AXTextArea' or not state['label'] or state['valueSettable']:
            raise RuntimeError('Terminal is missing a safe native accessible text interface: ' + str(state))
        if state['length'] != len(state['value'].encode('utf-16-le')) // 2:
            raise RuntimeError('AX text length disagrees with its Unicode value')
    focused = [state for state in states if state['focused']]
    if len(focused) != 1 or 'HARBOR-AX-READABLE' not in focused[0]['value']:
        raise RuntimeError('Focused AX element does not describe the PTY that received the first key')
    out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos'
    (out / f'SM-{n:02}-ax.json').write_text(json.dumps(states, ensure_ascii=False, indent=2) + '\n')
    dev('snapshot-ui ' + str(out / f'SM-{n:02}-focus.png'))
    dev('find-close')
    if n == 25:
        dev('find-open')
        dev('find-type Harbor')
    return {'native_terminal_ax_role_label_unicode_text_and_focused_pane': 'passed',
            'find_to_output_click_first_real_key_reaches_original_pty': 'passed',
            'voiceover_spoken_navigation': 'not tested; native AX interfaces and keyboard input verified'}


def verify_mac_palette_layout_and_toggle(dev, data):
    def frame(selector):
        rows = json.loads(dev('ui-info ' + selector))
        if not rows: raise RuntimeError('Missing palette view: ' + selector)
        return tuple(map(float, re.findall(r'-?\d+(?:\.\d+)?', rows[0]['frame'])))
    def capture(suffix):
        target = Path(__file__).resolve().parents[2] / f'.shots/ui-fixes-macos/macos/SM-68-{suffix}.png'
        time.sleep(.2)
        dev('snapshot-ui ' + str(target))
    empty = json.loads(dev('ui-info id=pal-empty'))
    if not empty or empty[0]['text'] != '无匹配结果 — 试试主机名或「日志」':
        raise RuntimeError('Palette empty state lost its recovery guidance')
    dev('pal-close')
    dev('select-sidebar 0')
    dev('ui-focus id=hosts-search')
    dev('ui-click id=hosts-palette')
    wait_state(dev, 'pal-state', lambda raw: 'open=true' in raw)
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'pal-field')
    dev('postkey cmd+k')
    wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'hosts-search')
    dev('postkey cmd+k')
    wait_state(dev, 'pal-state', lambda raw: 'open=true' in raw)
    dev('postkey cmd+k')
    wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
    # Nine real saved Local hosts expose scrolling without starting connections.
    for i in range(9):
        dev(f'mkobj host|name=Palette list fixture {i}|proto=local|os=local')
    dev('pal-open')
    dev('pal-type Palette list fixture')
    wait_state(dev, 'pal-state', lambda raw: 'n=9' in raw)
    rows = json.loads(dev('ui-info class=PalRow'))
    if len(rows) != 9 or any(abs(frame('id=' + row['id'])[3] - 44) > .5 or frame('id=' + row['id'])[2] < 500 for row in rows):
        raise RuntimeError('Palette rows are not 44px high')
    panel_state = json.loads(dev('ui-info id=palette-panel'))[0]
    if panel_state.get('shadowPathEmpty') or panel_state.get('masksToBounds') or abs(panel_state.get('shadowOpacity', 0) * panel_state.get('shadowColorAlpha', 0) - .4) > .01:
        raise RuntimeError('Palette shadow path was created before the panel received its real bounds')
    panel = frame('id=palette-panel')
    viewport = frame('id=palette-list')
    if abs(panel[2] - 560) > .5 or abs(900 - panel[1] - panel[3] - 90) > .5 or abs(viewport[3] - 340) > .5:
        raise RuntimeError('Palette panel/list geometry differs from 560/top90/max340: ' + str((panel, viewport)))
    dev('postkey up')
    wait_state(dev, 'pal-state', lambda raw: 'sel=8 ' in raw)
    last = frame('id=pal-row-8')
    if last[1] < viewport[1] - .5 or last[1] + last[3] > viewport[1] + viewport[3] + .5:
        raise RuntimeError('Keyboard selection did not scroll the last result into view')
    capture('list-scroll')
    dev('ui-hover id=pal-row-6')
    wait_state(dev, 'pal-state', lambda raw: 'sel=6 ' in raw)
    selected = [row['id'] for row in json.loads(dev('ui-info class=PalRow')) if row.get('selected')]
    if selected != ['pal-row-6']:
        raise RuntimeError('Mouse movement did not update the visible selected row')
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'pal-field')
    capture('hover')
    # cacheDisplay does not reliably retain layer shadows. Keep a separate
    # WindowServer capture when the OS permits capturing our own app windows.
    shadow_path = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-68-shadow-screen.png'
    dev('snapshot-screen ' + str(shadow_path))
    shadow_status = wait_state(dev, 'snapshot-screen-state', lambda raw: raw.startswith(('captured', 'ERR')))
    # Respect the actual window minimum (the app may clamp the request); keyboard
    # navigation must still reveal the selected result. Return runs that real Local host.
    dev('resize 640 420')
    dev('postkey up')
    wait_state(dev, 'pal-state', lambda raw: 'sel=5 ' in raw)
    small_panel = frame('id=palette-panel')
    small_list = frame('id=palette-list')
    if small_panel[2] > 560.5 or small_panel[2] > 640 * .92 + .5 or small_panel[1] < 39.5 or small_list[3] > 340.5:
        raise RuntimeError('Palette failed to adapt to the supported minimum window: ' + str((small_panel, small_list)))
    visible = frame('id=pal-row-5')
    if visible[1] < small_list[1] - .5 or visible[1] + visible[3] > small_list[1] + small_list[3] + .5:
        raise RuntimeError('Small-window selection is clipped')
    dev('resize 1400 900')
    before = len(json.loads(dev('state'))['tabs'])
    dev('postkey return')
    wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
    wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before + 1 and json.loads(raw)['tabs'][-1].get('running'))
    dev('select-sidebar 0')
    dev('pal-open')
    dev('pal-type Snippets')
    wait_state(dev, 'ui-info text={ }', lambda raw: bool(json.loads(raw)))
    capture('snippet-icon')
    dev('pal-close')
    return {'palette_button_and_repeated_cmd_k_toggle_restore_focus': 'passed',
            'palette_44px_rows_340px_scroll_keyboard_reveal_and_mouse_selection': 'passed',
            'palette_minimum_window_layout_and_selected_return_starts_real_local': 'passed',
            'palette_empty_guidance_and_visible_snippet_braces': 'passed',
            'palette_native_shadow_screen_capture': shadow_status,
            'palette_live_panel_layer': panel_state}


def verify_mac_sftp_operation_results(n, dev, data):
    """Operate only on this scene's disposable files, and verify real results."""
    import stat
    left, right = data / 'left', data / 'right'
    note = left / 'notes.md'
    def pane():
        return dev('sftp').split('pane1:')[0]
    def clear():
        for _ in range(30):
            if not json.loads(dev('toast-state')):
                return
            dev('ui-click id=operation-toast')
        raise RuntimeError('Could not clear operation cards')
    def feedback(text, kind='info'):
        return json.loads(wait_state(dev, 'toast-state', lambda raw: any(
            text in row['body'] and row['kind'] == kind for row in json.loads(raw))))
    def cd(path):
        dev('sftp-cd 0 ' + str(path))
        wait_state(dev, 'sftp', lambda raw: 'cwd=' + str(path) + ' ' in raw.split('pane1:')[0])
    def refresh():
        clear()
        dev('sftp-op 0 refresh')
        feedback('目录已刷新')
    def select(name):
        dev('sftp-filter 0 ' + name)
        wait_state(dev, 'sftp', lambda raw: 'shown=1 ' in raw.split('pane1:')[0])
        dev('sftp-sel 0 0')
        if 'sel=' + name + ' ' not in pane():
            raise RuntimeError('SFTP fixture selected the wrong file: ' + pane())
    def dialog(operation):
        clear()
        dev('sftp-op 0 ' + operation)
        kind = 'sftp-' + operation
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == kind for d in json.loads(raw)))
    def confirm(button='确定'):
        dev('dialog-press ' + button)
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
    def capture(suffix):
        target = Path(__file__).resolve().parents[2] / f'.shots/ui-fixes-macos/macos/SM-{n:02}-{suffix}.png'
        target.parent.mkdir(parents=True, exist_ok=True)
        time.sleep(.35)
        dev('snapshot-ui ' + str(target))
    # Preserve the scene's initial sheet capture, then cancel it without writes.
    confirm('取消')
    if not note.is_file() or (left / 'new-folder').exists():
        raise RuntimeError('Cancelling the original operation modified files')
    if n == 51:
        select('notes.md')
        dialog('rename')
        dev('dialog-fill sftp-rename changed-directory.md')
        cd(right)
        confirm()
        feedback('原目录或连接已变化，操作已取消')
        if not note.exists() or (left / 'changed-directory.md').exists() or list(right.iterdir()):
            raise RuntimeError('Rename followed a changed directory')
        cd(left)
        refresh()
        select('notes.md')
        dialog('rename')
        dev('dialog-fill sftp-rename   renamed.md  ')
        confirm()
        feedback('已重命名：notes.md → renamed.md')
        renamed = left / 'renamed.md'
        if note.exists() or renamed.read_text() != 'Harbor capture fixture\n':
            raise RuntimeError('Trimmed rename did not move the actual fixture')
        wait_state(dev, 'sftp', lambda raw: 'sel= ' in raw.split('pane1:')[0])
        capture('rename-success')
        target = left / 'existing.md'
        target.write_text('must survive\n')
        refresh()
        select('renamed.md')
        dialog('rename')
        dev('dialog-fill sftp-rename existing.md')
        confirm()
        feedback('操作失败', 'err')
        if target.read_text() != 'must survive\n' or not renamed.exists():
            raise RuntimeError('Rename overwrote an existing destination')
        capture('rename-error')
        return {'sftp_rename_cancel_context_trim_success_no_overwrite_and_feedback': 'passed'}
    if n == 93:
        dialog('mkdir')
        dev('dialog-fill sftp-mkdir   ')
        dev('postkey return')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        feedback('文件夹已创建：new-folder')
        if not (left / 'new-folder').is_dir():
            raise RuntimeError('Explicit empty-name mkdir did not create the default folder')
        capture('mkdir-success')
        dialog('mkdir')
        dev('dialog-fill sftp-mkdir new-folder')
        confirm()
        feedback('操作失败', 'err')
        if any('文件夹已创建' in row['body'] for row in json.loads(dev('toast-state'))):
            raise RuntimeError('Failed mkdir falsely reported success')
        dialog('mkdir')
        dev('dialog-fill sftp-mkdir wrong-context')
        cd(right)
        confirm()
        feedback('原目录或连接已变化，操作已取消')
        if (left / 'wrong-context').exists() or list(right.iterdir()):
            raise RuntimeError('Mkdir followed a changed directory')
        cd(left)
        refresh()
        before = int(re.search(r'items=(\d+)', pane())[1])
        (left / 'external.txt').write_text('external refresh fixture\n')
        refresh()
        if int(re.search(r'items=(\d+)', pane())[1]) != before + 1:
            raise RuntimeError('Refresh reported success before installing the real directory list')
        capture('refresh-success')
        return {'sftp_mkdir_cancel_default_duplicate_context_and_real_refresh': 'passed'}
    # Octal edits must be used even when Apply is clicked without pressing Enter.
    select('notes.md')
    dialog('chmod')
    dev('dialog-fill chmod-oct 700')
    confirm('应用')
    feedback('已更新 1 个条目的权限')
    if stat.S_IMODE(note.stat().st_mode) != 0o700:
        raise RuntimeError('Chmod ignored the edited octal value')
    dialog('chmod')
    dev('dialog-fill chmod-oct 888')
    confirm('应用')
    feedback('请输入 000–777', 'err')
    if stat.S_IMODE(note.stat().st_mode) != 0o700:
        raise RuntimeError('Invalid octal permissions modified the file')
    dialog('chmod')
    dev('dialog-fill chmod-oct 600')
    cd(right)
    confirm('应用')
    feedback('原目录或连接已变化，操作已取消')
    if stat.S_IMODE(note.stat().st_mode) != 0o700:
        raise RuntimeError('Chmod executed after its directory changed')
    cd(left)
    (left / 'missing.md').write_text('removed after opening confirmation\n')
    dev('sftp-filter 0 .md')
    refresh()
    wait_state(dev, 'sftp', lambda raw: 'shown=2 ' in raw.split('pane1:')[0])
    dev('sftp-sel 0 0,1')
    dialog('chmod')
    (left / 'missing.md').unlink()
    dev('dialog-fill chmod-oct 640')
    confirm('应用')
    feedback('权限已更新 1/2，1 项失败', 'err')
    if stat.S_IMODE(note.stat().st_mode) != 0o640:
        raise RuntimeError('Partial chmod did not apply the successful item')
    capture('chmod-partial-error')
    return {'sftp_chmod_actual_mode_invalid_input_context_and_partial_failure': 'passed'}


def verify_mac_forward_batch(dev, data, variables):
    import socket
    from fixtures import Gate
    server = variables['ssh_server']
    gate = Gate(server.port, delay=3)
    dev.resources.callback(gate.close)
    def identifier(raw):
        return re.search(r'\bid=(\S+)', raw)[1]
    dev('setfield ' + variables['ssh_host'] + '|proto=ssh')
    slow_host = identifier(dev(f'mkobj host|name=Delayed batch carrier|proto=ssh|address=127.0.0.1|port={gate.port}#i|user={server.user}|auth=key|identity_file={server.key}'))
    invalid_host = identifier(dev('mkobj host|name=Invalid batch carrier|proto=local'))
    known = data / 'batch_known_hosts'
    known.write_text(f'[127.0.0.1]:{gate.port} {server.public}\n')
    dev('select-sidebar 4')
    dev('known-import ' + str(known))
    if any(d['kind'] == 'known-import' for d in json.loads(dev('dialogs'))):
        dev('dialog-press 关闭')
    dev('select-sidebar 2')
    slow_rule = dev('fwd-add dynamic 127.0.0.1 0 - 0 ' + slow_host).strip()
    bad_rule = dev('fwd-add dynamic 127.0.0.1 0 - 0 ' + invalid_host).strip()
    rules = (variables['forward'], slow_rule, bad_rule)
    def clear():
        for _ in range(30):
            if not json.loads(dev('toast-state')): return
            dev('ui-click id=operation-toast')
        raise RuntimeError('Batch cards could not be cleared')
    def menu(index):
        dev('click fwd-menu')
        wait_state(dev, 'ui-info class=VMenuItem', lambda raw: bool(json.loads(raw)))
        dev('ui-click id=vmenu-item-' + str(index))
    def feedback(title):
        states = json.loads(wait_state(dev, 'toast-state', lambda raw: any(
            row['body'].startswith(title) for row in json.loads(raw))))
        return next(row for row in states if row['body'].startswith(title))
    def capture(suffix):
        target = Path(__file__).resolve().parents[2] / f'.shots/ui-fixes-macos/macos/SM-125-{suffix}.png'
        time.sleep(.35)
        dev('snapshot-ui ' + str(target))
    clear()
    menu(1)
    submitted = feedback('批量启动已提交')
    if '1 条失败' not in submitted['body'] or '0 条连接中' in submitted['body']:
        raise RuntimeError('Batch submission falsely reported all rules started: ' + str(submitted))
    # Destroy the original page while a real delayed handshake is pending.
    dev('select-sidebar 1')
    wait_state(dev, 'fwd-mgr', lambda raw: all(rule + ' listening' in raw for rule in rules[:2]))
    finished = feedback('批量启动结果')
    if finished['kind'] != 'err' or '2 条监听中，0 条连接中，1 条失败，0 条已停止' not in finished['body']:
        raise RuntimeError('Mixed batch completion was lost or miscounted after page navigation: ' + str(finished))
    capture('batch-cross-page')
    dev('select-sidebar 2')
    capture('batch-mixed')
    ports = [int(re.search(r'state=listening port=(\d+)', line)[1])
             for line in dev('fwd').splitlines() if 'state=listening port=' in line]
    clear()
    menu(2)
    stopped = feedback('批量停止结果')
    if '0 条监听中，0 条连接中，0 条失败，3 条已停止' not in stopped['body']:
        raise RuntimeError('Stop-all summary did not reflect actual stopped states: ' + str(stopped))
    wait_state(dev, 'fwd-mgr', lambda raw: all(rule + ' stopped' in raw for rule in rules))
    for port in ports:
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            try:
                with socket.create_connection(('127.0.0.1', port), timeout=.2): pass
            except OSError: break
            time.sleep(.05)
        else: raise RuntimeError('Stop-all left a real forwarding listener open')
    capture('batch-stopped')
    # A later Stop supersedes a pending Start; delayed callbacks must not emit
    # a stale "batch start results" card over that newer user action.
    clear()
    menu(1)
    feedback('批量启动已提交')
    menu(2)
    feedback('批量停止结果')
    clear()
    dev('select-sidebar 1')
    time.sleep(3.5)
    if any(row['body'].startswith('批量启动结果') for row in json.loads(dev('toast-state'))):
        raise RuntimeError('Superseded batch published a stale completion')
    if not all(rule + ' stopped' in dev('fwd-mgr') for rule in rules):
        raise RuntimeError('Superseded start restarted a stopped forward')
    dev('select-sidebar 2')
    verify_mac_forward_restart(dev, rules[0])
    return {'forward_restart_after_stop_edit_and_bind_failure': 'passed',
            'forward_batch_real_mixed_results_survive_page_navigation': 'passed',
            'forward_batch_stop_closes_real_listeners_and_suppresses_late_start': 'passed'}


def verify_mac_forward_restart(dev, rule):
    import socket

    def listening(port=None):
        pattern = rf'^{re.escape(rule)}: .*state=listening port=({port or "[0-9]+"}) '
        raw = wait_state(dev, 'fwd', lambda text: re.search(pattern, text, re.M))
        return int(re.search(pattern, raw, re.M)[1])

    def released(port):
        with socket.socket() as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            probe.bind(('127.0.0.1', port))

    dev(f'fwd-sw {rule} on')
    old = listening()
    with socket.socket() as reservation:
        reservation.bind(('127.0.0.1', 0))
        new = reservation.getsockname()[1]
    dev(f'setfield {rule}|bind_port={new}#i')
    listening(new)
    released(old)
    dev(f'fwd-sw {rule} off')
    with socket.socket() as conflict:
        conflict.bind(('127.0.0.1', new))
        conflict.listen()
        dev(f'fwd-sw {rule} on')
        wait_state(dev, 'fwd-mgr', lambda raw: rule + ' failed' in raw)
    dev(f'fwd-sw {rule} on')
    listening(new)
    with socket.create_connection(('127.0.0.1', new), timeout=1):
        pass
    dev(f'fwd-sw {rule} off')
    released(new)


def verify_mac_host_write_results(dev, data):
    import sqlite3
    dev('select-sidebar 0')
    while json.loads(dev('toast-state')):
        dev('ui-click id=operation-toast')
    raw = dev('mkobj host|name=Write result fixture|proto=local|os=local')
    identifier = re.search(r'\bid=(\S+)', raw)[1]
    dev('select-sidebar 0')
    def record():
        return next(row for row in json.loads(dev('hosts')) if row['id'] == identifier)
    def edit():
        dev('host-sel ' + identifier)
        dev('ui-click id=drawer-edit')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: bool(json.loads(raw)))
        if json.loads(dev('ui-info class=HostDrawer')):
            raise RuntimeError('Editing left the detail drawer open behind its form')
    before = record()
    edit()
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute(f"CREATE TRIGGER deny_capture_host_write BEFORE UPDATE ON objects WHEN OLD.id='{identifier}' BEGIN SELECT RAISE(ABORT,'capture denied'); END")
    dev('dialog-fill hf-alias Retry write result')
    dev('ui-click id=hf-save')
    wait_state(dev, 'toast-state', lambda raw: any(s['kind'] == 'err' and '保存主机失败' in s['body'] for s in json.loads(raw)))
    if record() != before or not json.loads(dev('ui-info class=HostForm')):
        raise RuntimeError('Failed host save mutated fields or closed its editor')
    capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-12-write-error.png'
    dev('snapshot-ui ' + str(capture))
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute('DROP TRIGGER deny_capture_host_write')
    dev('ui-click id=hf-save')
    wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
    wait_state(dev, 'toast-state', lambda raw: any(s['body'] == '主机已更新' for s in json.loads(raw)))
    if record()['name'] != 'Retry write result':
        raise RuntimeError('Retrying a host save did not persist the original identity')
    before_count = len(json.loads(dev('hosts')))
    dev('host-sel ' + identifier)
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute("CREATE TRIGGER deny_capture_host_copy BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'capture denied'); END")
    dev('ui-click id=drawer-dup')
    wait_state(dev, 'toast-state', lambda raw: any(s['kind'] == 'err' and s['body'] == '复制主机失败' for s in json.loads(raw)))
    if len(json.loads(dev('hosts'))) != before_count:
        raise RuntimeError('Failed duplication published a new host')
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute('DROP TRIGGER deny_capture_host_copy')
    dev('ui-click id=drawer-dup')
    wait_state(dev, 'state', lambda _: len(json.loads(dev('hosts'))) == before_count + 1)
    wait_state(dev, 'toast-state', lambda raw: any('Retry write result (副本)' in s['body'] for s in json.loads(raw)))
    return {'host_failed_save_preserves_fields_and_editor_then_retries_same_identity': 'passed',
            'host_duplicate_failure_preserves_count_then_reports_actual_copy': 'passed',
            'host_save_and_copy_result_capture': '.shots/ui-fixes-macos/macos/SM-12-write-error.png'}


def verify_mac_public_key_copy(dev, data, variables):
    import sqlite3
    import subprocess
    with sqlite3.connect(data / 'vault.db') as db:
        fields = json.loads(db.execute('SELECT data FROM objects WHERE id=?', (variables['key'],)).fetchone()[0])
    copied = subprocess.check_output(['/usr/bin/pbpaste'], text=True)
    if copied != fields['public'] or 'PRIVATE KEY' in copied:
        raise RuntimeError('Copy public key did not place the actual public-only data on the clipboard')
    return {'public_key_copy_matches_actual_vault_public_data': 'passed'}


def sftp_file_visible(entries, path):
    return any(row.get('path') == str(path) and row.get('directory') is False for row in entries)


def verify_mac_toast_presentation(n, dev):
    if n not in (56, 113, 126, 135):
        return {}
    states = json.loads(dev('toast-state'))
    if not states:
        raise RuntimeError('Expected a real operation result card before screenshot verification')
    first = states[0]
    x, y, width, height = map(float, re.findall(r'-?\d+(?:\.\d+)?', first['frame']))
    if abs(width - 340) > .5 or abs(1400 - x - width - 14) > .5 or abs(900 - y - height - 60) > .5:
        raise RuntimeError('Operation result card is not 340px at top60/right14: ' + str(first))
    if first['entryDuration'] != .3 or first['exitDuration'] != .3 or first['removalDelay'] != .35:
        raise RuntimeError('Operation card has incorrect animation parameters')
    if first['ttl'] != (9 if n == 135 else 6):
        raise RuntimeError('Operation card has incorrect action/info lifetime')
    if not first['body'] or not first['title']:
        raise RuntimeError('Operation card has no separate title/body')
    if n == 56 and (first['kind'] != 'ok' or '→' not in first['body']):
        raise RuntimeError('Foreground transfer result lost its status or source/destination body')
    return {'operation_card_geometry_content_and_lifetime': 'passed',
            'operation_card_state': first}


def verify_mac_toast_lifecycle(dev):
    before = len(json.loads(dev('notifs')))
    dev('ui-click id=operation-toast')
    dev('ui-focus id=kc-search')
    focus = json.loads(dev('ui-focus-info'))
    for label in ('Touch ID', 'FIDO2'):
        dev('ui-click text=' + label)
        if json.loads(dev('ui-focus-info')) != focus:
            raise RuntimeError('An information card stole keyboard focus')
    dev('select-sidebar 0')
    dev('ui-click id=hosts-serial')
    states = json.loads(dev('toast-state'))
    if len(states) != 3 or any(s['ttl'] != 6 or s['kind'] != 'info' for s in states):
        raise RuntimeError('Information cards did not stack across page navigation')
    frames = [list(map(float, re.findall(r'-?\d+(?:\.\d+)?', s['frame']))) for s in states]
    for above, below in zip(frames, frames[1:]):
        if abs(above[1] - below[1] - below[3] - 10) > .5:
            raise RuntimeError('Operation cards overlap or do not have a 10px gap')
    capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-126-stack.png'
    dev.capture_native_window(capture)
    from fixtures import command
    command(['/usr/bin/sips', '-z', '900', '1400', capture])
    if len(json.loads(dev('notifs'))) != before:
        raise RuntimeError('Serial or capability information increased notification-center unread items')
    exiting_seen = False
    deadline = time.monotonic() + 7
    while time.monotonic() < deadline:
        states = json.loads(dev('toast-state'))
        if not states:
            break
        for state in states:
            if state['phase'] == 'exiting':
                exiting_seen = True
                if state['age'] < 5.95 or state['actionEnabled']:
                    raise RuntimeError('Information expiration started early or retained an action')
        time.sleep(.04)
    if json.loads(dev('toast-state')) or not exiting_seen:
        raise RuntimeError('Information cards did not expire through the separate exit/removal stages')
    return {'capability_and_serial_info_do_not_add_unread': 'passed',
            'operation_cards_preserve_focus_and_stack_across_pages': 'passed',
            'real_six_second_expiry_with_separate_exit_phase': 'passed',
            'stack_capture': '.shots/ui-fixes-macos/macos/SM-126-stack.png'}


def verify_mac_deletion_behavior(n, dev, data, variables):
    import sqlite3
    identifier, kind, section, reopen = {
        87: (variables.get('ssh_host'), 'host-del', 0, 'host-del '),
        88: (variables.get('key'), 'kdel', 1, 'ui-click id=kc-del-'),
        89: (variables.get('forward'), 'fwd-del', 2, 'ui-click id=fwd-del-'),
        90: (variables.get('snippet'), 'snip-del', 3, 'ui-click id=snip-del-'),
        91: (variables.get('known'), 'known-del', 4, 'ui-click id=known-del'),
    }[n]
    def row(object_id=identifier):
        with sqlite3.connect(data / 'vault.db') as db:
            tombstone, fields, secret = db.execute(
                'SELECT tombstone,data,secret FROM objects WHERE id=?', (object_id,)).fetchone()
        return tombstone, {key: value for key, value in json.loads(fields).items() if key != '_fv'}, secret
    def wait_closed():
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        wait_state(dev, 'ui-windows', lambda raw: not any(w['visible'] and w['sheet'] for w in json.loads(raw)))
    def open_confirmation():
        dev('select-sidebar ' + str(section))
        dev(reopen + (identifier if n != 91 else ''))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == kind for d in json.loads(raw)))
    before = row()
    tab_count = len(json.loads(dev('state'))['tabs'])
    for cancel in ('dialog-press 取消', 'postkey escape', *(['ui-click id=modal-close'] if n in (89, 91) else [])):
        if cancel != 'dialog-press 取消':
            open_confirmation()
        dev(cancel)
        wait_closed()
        if row() != before or len(json.loads(dev('state'))['tabs']) != tab_count:
            raise RuntimeError('Cancelling deletion changed Vault data or closed sessions')
    if n == 87:
        # Keep an unrelated real Local PTY alive while deleting the SSH host.
        dev('newtab')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][-1]['running'])
        dev('sftp-pick 0 ' + identifier)
        wait_state(dev, 'sftp', lambda raw: 'pane0: state=browse' in raw)
        dev('select-sidebar 0')
    refs = []
    if n == 88:
        for index in range(2):
            raw = dev(f'mkobj host|name=Undo key reference {index}|address=127.0.0.1|auth=key|key_id={identifier}')
            refs.append(re.search(r'\bid=(\S+)', raw)[1])
    # Fail the database write before the first successful deletion. No success
    # action or dependent-session shutdown may be published for a rolled-back op.
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute(f"CREATE TRIGGER deny_capture_delete BEFORE UPDATE ON objects WHEN OLD.id='{identifier}' BEGIN SELECT RAISE(ABORT,'capture denied'); END")
    before = row()
    tab_count = len(json.loads(dev('state'))['tabs'])
    open_confirmation()
    if n == 88:
        text='\n'.join(item.get('text','') for item in json.loads(dev('ui-info class=NSTextField')))
        if '2 台主机引用它' not in text or '9 秒内可撤销' not in text or '删除密钥' not in text:
            raise RuntimeError('Referenced key confirmation omits its title, real impact or Undo interval: '+text)
        dev('snapshot-ui '+str(Path(__file__).resolve().parents[2]/'.shots/ui-fixes-macos/macos/SM-88-referenced-key-confirmation.png'))
    dev('dialog-press 删除')
    wait_closed()
    wait_state(dev, 'ui-info class=SftpToast', lambda raw: bool(json.loads(raw)))
    if row() != before or len(json.loads(dev('state'))['tabs']) != tab_count:
        raise RuntimeError('Failed deletion published a data change or closed sessions')
    if n == 89:
        wait_state(dev, 'fwd-mgr', lambda raw: 'listen' in raw.lower())
    if json.loads(dev('ui-info id=toast-action')):
        raise RuntimeError('Failed deletion advertised an Undo success action')
    with sqlite3.connect(data / 'vault.db') as db:
        db.execute('DROP TRIGGER deny_capture_delete')
    open_confirmation()
    dev('dialog-press 删除')
    wait_closed()
    wait_state(dev, 'state', lambda _: row()[0] == 1)
    wait_state(dev, 'ui-info id=toast-action', lambda raw: bool(json.loads(raw)))
    after_count = len(json.loads(dev('state'))['tabs'])
    if n == 87:
        if after_count != tab_count - 1:
            raise RuntimeError('Host deletion failed to close exactly its SSH tab')
        if 'pane0: state=select' not in dev('sftp'):
            raise RuntimeError('Host deletion retained its SFTP connection')
    if n == 88 and any(row(host)[1].get('key_id') or row(host)[1].get('auth') != 'auto' for host in refs):
        raise RuntimeError('Key deletion did not reset dependent host authentication')
    # Preserve an actual Undo state as a separate image, then prove the same
    # operation is still available after changing the underlying page.
    capture = Path(__file__).resolve().parents[2] / f'.shots/ui-fixes-macos/macos/SM-{n:02}-undo.png'
    dev('snapshot-ui ' + str(capture))
    dev('select-sidebar ' + str((section + 1) % 5))
    dev('ui-click id=toast-action')
    wait_state(dev, 'state', lambda _: row()[0] == 0)
    if row() != before or len(json.loads(dev('state'))['tabs']) != after_count:
        raise RuntimeError('Undo changed original fields/secrets or reopened closed sessions')
    if n == 88 and any(row(host)[1].get('key_id') != identifier or row(host)[1].get('auth') != 'key' for host in refs):
        raise RuntimeError('Key Undo failed to restore original host authentication')
    result = {'delete_cancel_escape_preserve_data_and_sessions': 'passed',
              'delete_failure_preserves_data_and_sessions': 'passed',
              'nonmodal_undo_survives_page_navigation': 'passed',
              'undo_restores_original_fields_and_encrypted_secret': 'passed',
              'undo_capture': str(capture.relative_to(Path(__file__).resolve().parents[2]))}
    if n == 87:
        result['host_delete_closes_target_ssh_and_sftp_but_preserves_unrelated_local'] = 'passed'
        result['host_undo_does_not_reopen_sessions'] = 'passed'
        raw = dev('mkobj host|name=Saved Local deletion|proto=local')
        saved_local = re.search(r'\bid=(\S+)', raw)[1]
        dev('connect ' + saved_local)
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == after_count + 1 and json.loads(raw)['tabs'][-1]['running'])
        dev('select-sidebar 0')
        dev('host-del ' + saved_local)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'host-del' for d in json.loads(raw)))
        dev('dialog-press 删除')
        wait_closed()
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == after_count)
        result['saved_local_host_deletion_closes_its_bound_pty'] = 'passed'
    if n == 88:
        result['key_undo_restores_cascaded_host_authentication'] = 'passed'
    if n == 89:
        wait_state(dev, 'fwd-mgr', lambda raw: 'listen' in raw.lower())
        result['running_forward_restores_listener_after_undo_on_another_page'] = 'passed'
    if n == 90:
        open_confirmation()
        dev('dialog-press 删除')
        wait_closed()
        wait_state(dev, 'ui-info id=toast-action', lambda raw: bool(json.loads(raw)))
        deadline = time.monotonic() + 10.5
        while time.monotonic() < deadline and json.loads(dev('ui-info id=toast-action')):
            time.sleep(.15)
        if json.loads(dev('ui-info id=toast-action')) or row()[0] != 1:
            raise RuntimeError('Undo did not expire without restoring deleted data')
        result['nine_second_undo_expires_without_blocking'] = 'passed'
    return result


def verify_mac_overlay_behavior(n, dev, data, variables):
    def visible(selector):
        return bool(json.loads(dev('ui-info ' + selector)))
    def wait_hidden(selector):
        wait_state(dev, 'ui-info ' + selector, lambda raw: not json.loads(raw))
    def escape():
        dev('postkey escape')
    def focus(identifier):
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == identifier)
    if n == 9:
        dev('ui-focus id=hosts-search')
        dev('host-sel ' + variables['host'])
        wait_state(dev, 'ui-info class=HostDrawer', lambda raw: bool(json.loads(raw)))
        escape()
        wait_hidden('class=HostDrawer')
        focus('hosts-search')
        return {'drawer_escape_and_original_control_focus': 'passed'}
    if n in (23, 33):
        before = len(json.loads(dev('state'))['tabs'])
        escape()
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        wait_state(dev, 'ui-windows', lambda raw: not any(w['visible'] and w['sheet'] for w in json.loads(raw)))
        if len(json.loads(dev('state'))['tabs']) != before:
            raise RuntimeError('Native sheet cancellation changed the session set')
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw)['class'] == 'TerminalView')
        return {'native_sheet_escape_cancel_and_terminal_focus': 'passed'}
    if n == 67:
        dev('select-sidebar 0')
        dev('ui-focus id=hosts-search')
        dev('pal-open')
        count = int(re.search(r'n=(\d+)', dev('pal-state'))[1])
        if count < 2:
            raise RuntimeError('Palette wrap fixture requires multiple visible results')
        dev('postkey up')
        wait_state(dev, 'pal-state', lambda raw: f'sel={count - 1} ' in raw)
        dev('postkey down')
        wait_state(dev, 'pal-state', lambda raw: 'sel=0 ' in raw)
        for index in range(1, count + 1):
            dev('postkey down')
            wait_state(dev, 'pal-state', lambda raw: f'sel={index % count} ' in raw)
        before = len(json.loads(dev('state'))['tabs'])
        dev('pal-type no-match-ui-capture-empty-palette')
        wait_state(dev, 'pal-state', lambda raw: 'n=0' in raw)
        for key in ('up', 'down', 'return'):
            dev('postkey ' + key)
        wait_state(dev, 'pal-state', lambda raw: 'open=true sel=0 n=0' in raw)
        if len(json.loads(dev('state'))['tabs']) != before:
            raise RuntimeError('Empty Palette keyboard input executed an item')
        dev('postkey escape')
        wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
        focus('hosts-search')
        for close in ('postkey escape', 'pal-close'):
            dev('pal-open')
            focus('pal-field')
            dev(close)
            wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
            focus('hosts-search')
        return {'palette_escape_and_direct_close_restore_field_editor_owner': 'passed',
                'palette_up_down_wrap_at_both_boundaries': 'passed',
                'empty_palette_arrow_and_return_do_not_execute': 'passed'}
    if n == 69:
        dev('tab-sel 0')
        dev('ui-click id=bell')
        wait_state(dev, 'ui-info id=notification-panel', lambda raw: bool(json.loads(raw)))
        dev('tab-sel 1')
        wait_hidden('id=notification-panel')
        dev('tab-sel 0')
        dev('ui-focus id=hosts-search')
        dev('ui-click id=bell')
        wait_state(dev, 'ui-info id=notification-panel', lambda raw: bool(json.loads(raw)))
        escape()
        wait_hidden('id=notification-panel')
        focus('hosts-search')
        return {'programmatic_tab_selection_and_escape_close_notification': 'passed'}
    if n == 25:
        import shlex
        # Read one raw byte from the actual PTY. Overlay Escape must not arrive;
        # after closing overlays a subsequent Escape must still reach the shell.
        dev('find-close')
        ready, received = data / 'overlay-raw-ready', data / 'overlay-raw-byte'
        code = ('import os,sys,tty,termios; '
                'old=termios.tcgetattr(0); tty.setraw(0); '
                f'open({str(ready)!r},"w").write("ready"); '
                f'open({str(received)!r},"wb").write(os.read(0,1)); '
                'termios.tcsetattr(0,termios.TCSADRAIN,old)')
        dev('type python3 -c ' + shlex.quote(code) + r'\n')
        wait_state(dev, 'state', lambda _: ready.exists())
        dev('find-open')
        dev('ui-click id=bell')
        wait_state(dev, 'ui-info id=notification-panel', lambda raw: bool(json.loads(raw)))
        dev('pal-open')
        focus('pal-field')
        escape()
        wait_hidden('id=find-field')
        if 'open=true' not in dev('pal-state') or not visible('id=notification-panel'):
            raise RuntimeError('Find Escape incorrectly dismissed another overlay')
        focus('pal-field')
        escape()
        wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
        wait_hidden('id=notification-panel')
        time.sleep(.15)
        if received.exists() and received.stat().st_size:
            raise RuntimeError('Overlay Escape leaked into the real PTY')
        dev('ui-focus class=TerminalView')
        escape()
        wait_state(dev, 'state', lambda _: received.exists() and received.stat().st_size > 0)
        if received.read_bytes() != b'\x1b':
            raise RuntimeError('Unconsumed Escape did not reach the real PTY')
        # Custom menus participate in the same cleanup path.
        dev('select-sidebar 1')
        dev('ui-click id=kc-menu')
        wait_state(dev, 'ui-info class=VMenuItem', lambda raw: bool(json.loads(raw)))
        dev('ui-click id=bell')
        wait_state(dev, 'ui-info id=notification-panel', lambda raw: bool(json.loads(raw)))
        escape()
        wait_hidden('class=VMenuItem')
        wait_hidden('id=notification-panel')
        return {'find_priority_then_overlay_cleanup': 'passed',
                'overlay_escape_not_forwarded_to_real_pty': 'passed',
                'unconsumed_escape_reaches_real_pty': 'passed',
                'custom_menu_and_notification_escape': 'passed'}
    return {}


def _verify_mac_behavior(n, dev, data, variables):
    if n == 39:
        import sqlite3
        before = json.loads(dev('kc-list'))
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute("CREATE TRIGGER deny_key_cache BEFORE UPDATE OF secret ON objects WHEN OLD.secret IS NOT NULL BEGIN SELECT RAISE(ABORT,'cache denied'); END")
        try:
            dev('dialog-fill kgen-name Rejected key fixture')
            dev('dialog-fill kgen-pass cache-fixture')
            dev('dialog-press 生成')
            wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
            if json.loads(dev('kc-list')) != before:
                raise RuntimeError('Rejected key secret left an incomplete visible key object')
            wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'err' and '密钥未保存' in row['body'] for row in json.loads(raw)))
            out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-39-save-error.png'
            dev('snapshot-ui ' + str(out))
        finally:
            with sqlite3.connect(data / 'vault.db') as db:
                db.execute('DROP TRIGGER deny_key_cache')
        wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        dev('ui-click id=kc-gen')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kgen' for d in json.loads(raw)))
        dev('dialog-fill kgen-name Saved key fixture')
        dev('dialog-fill kgen-pass cache-fixture')
        dev('dialog-press 生成')
        keys = json.loads(wait_state(dev, 'kc-list', lambda raw: len(json.loads(raw)) == len(before) + 1))
        key = next(row for row in keys if row['name'] == 'Saved key fixture')
        wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'ok' and key['name'] in row['body'] and row['ttl'] == 6 for row in json.loads(raw)))
        if not re.search(r'\blen=13$', dev('chksecret ' + key['id'] + '|passphrase')):
            raise RuntimeError('Generated key reported success without its cached passphrase')
        if int(re.findall(r'\d+', dev('chksecret ' + key['id'] + '|private'))[-1]) <= 0:
            raise RuntimeError('Generated key reported success without a private key')
        dev('snapshot-ui ' + str(out.with_name('SM-39-saved.png')))
        wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        dev('ui-click id=kc-gen')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kgen' for d in json.loads(raw)))
        dev('dialog-press 取消')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        if json.loads(dev('kc-list')) != keys: raise RuntimeError('Cancelling generation created a key')
        return {'key_generation_atomic_cache_failure_no_partial_key_and_retry': 'passed',
                'key_generation_committed_id_secrets_6s_receipt_and_cancel': 'passed'}
    if n == 46:
        return variables['export_verification']
    if n in (110, 111):
        import sqlite3
        def count():
            with sqlite3.connect(data / 'vault.db') as db:
                return db.execute('SELECT count(*) FROM objects WHERE tombstone=0').fetchone()[0]
        before = count()
        dev('ui-panel-cancel')
        wait_state(dev, 'ui-windows', lambda raw: not any(w['visible'] and w['class'] == 'NSOpenPanel' for w in json.loads(raw)))
        if count() != before or any('已导入' in row['body'] for row in json.loads(dev('toast-state'))):
            raise RuntimeError('Cancelling native import changed the Vault or advertised success')
        return {'native_import_panel_cancel_is_quiet_and_preserves_vault': 'passed'}
    if n == 121:
        result = verify_mac_exports(dev, data)
        result.update(verify_mac_imports(dev, data))
        return result
    """Check real behavior after preserving the requested screenshot state."""
    if n == 81:
        import shlex
        def menu_items():
            return json.loads(dev('ui-menu-info'))
        def flatten(items):
            return items + [child for item in items for child in flatten(item.get('children', []))]
        def open_menu():
            dev('ui-click id=tab-new')
            return json.loads(wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw))))
        def choose(identifier):
            dev('ui-menu ' + identifier)
            wait_state(dev, 'ui-menu-info', lambda raw: not json.loads(raw))
        def count():
            return len(json.loads(dev('state'))['tabs'])
        initial = flatten(menu_items())
        entries = {item['id']: item for item in initial if item['id']}
        expected = {'new-tab-host-' + variables[key] for key in ['ssh_host', 'rdp_host', 'vnc_host']}
        offered = {identifier for identifier in entries if identifier.startswith('new-tab-host-')}
        if offered != expected or entries['new-tab-serial']['enabled']:
            raise RuntimeError('New Tab menu offered invalid targets or enabled unsupported Serial: ' + str(entries))
        before = count()
        dev('postkey escape')
        wait_state(dev, 'ui-menu-info', lambda raw: not json.loads(raw))
        if count() != before:
            raise RuntimeError('Cancelling New Tab created a session')
        open_menu()
        dev('setfield ' + variables['ssh_host'] + '|proto=rdp')
        choose('new-tab-host-' + variables['ssh_host'])
        wait_state(dev, 'ui-info id=terminal-input-feedback', lambda raw: bool(json.loads(raw)))
        if count() != before:
            raise RuntimeError('A changed New Tab target was still connected')
        dev('setfield ' + variables['ssh_host'] + '|proto=ssh')
        # Normal menu actions route into the existing real protocol paths.
        for key in ['ssh_host', 'vnc_host', 'rdp_host']:
            open_menu()
            previous = count()
            choose('new-tab-host-' + variables[key])
            wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == previous + 1)
            if key == 'ssh_host':
                marker = data / 'new-tab-ssh.txt'
                dev('type printf connected > ' + shlex.quote(str(marker)) + r'\n')
                wait_state(dev, 'state', lambda raw: marker.exists())
            elif key == 'vnc_host':
                wait_state(dev, 'rd', lambda raw: json.loads(raw).get('proto') == 'vnc'
                           and json.loads(raw).get('connected') and json.loads(raw).get('fbW', 0) > 0)
            else:
                deadline = time.monotonic() + 18
                while time.monotonic() < deadline:
                    desktop = json.loads(dev('rd'))
                    if desktop.get('connected') and desktop.get('proto') == 'rdp' and desktop.get('fbW', 0) > 0:
                        break
                    if any(d['kind'] == 'rd-cert' for d in json.loads(dev('dialogs'))):
                        dev('dialog-press 信任此证书')
                    time.sleep(.1)
                else:
                    raise RuntimeError('New Tab RDP route did not establish the real desktop fixture')
        open_menu()
        choose('new-tab-workspace')
        dialogs = json.loads(wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'ws-pick' for d in json.loads(raw))))
        picker = next(d for d in dialogs if d['kind'] == 'ws-pick')
        candidates = {button for button in picker['buttons'] if button.startswith('pick-')}
        if candidates != {'pick-' + variables['ssh_host']}:
            raise RuntimeError('Workspace picker offered non-SSH or invalid hosts: ' + str(picker))
        previous = count()
        dev('ui-click id=local')
        dev('ui-click id=pick-' + variables['ssh_host'])
        dev('setfield ' + variables['ssh_host'] + '|proto=vnc')
        dev('dialog-press 创建 Workspace')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        wait_state(dev, 'ui-info text=Workspace 目标已变更，请重新选择', lambda raw: bool(json.loads(raw)))
        if count() != previous:
            raise RuntimeError('Changed Workspace targets created a partial workspace')
        dev('setfield ' + variables['ssh_host'] + '|proto=ssh')
        open_menu()
        choose('new-tab-workspace')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'ws-pick' for d in json.loads(raw)))
        dev('ui-click id=local')
        dev('ui-click id=local-2')
        dev('dialog-press 创建 Workspace')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == previous + 1)
        wait_state(dev, 'ws-state', lambda raw: raw.startswith('panes=2 ') and ':ended' not in raw)
        if count() != previous + 1:
            raise RuntimeError('Two Local targets did not create exactly one Workspace')
        return {'new_tab_menu_escape_cancels': 'passed',
                'new_tab_menu_only_valid_targets_and_disabled_serial': 'passed',
                'new_tab_menu_revalidates_changed_protocol': 'passed',
                'new_tab_menu_real_ssh_vnc_rdp_routes': 'passed',
                'workspace_picker_filters_and_revalidates_without_partial_creation': 'passed',
                'workspace_two_local_panes': 'passed'}
    if n == 27:
        for _ in range(20):
            dev('newtab')
        state = json.loads(dev('state'))
        first, last = state['tabs'][2]['id'], state['tabs'][-1]['id']
        layout = json.loads(dev('tab-strip'))
        if not layout['overflow'] or not layout['tabs'][-1]['visible']:
            raise RuntimeError('Last selected session was clipped without an overflow entry')
        pinned_rects = [item['rect'] for item in layout['tabs'][:2]]
        if [item['id'] for item in layout['tabs']] != [item['id'] for item in state['tabs']]:
            raise RuntimeError('Tab strip order diverged from actual Tabs')
        output = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-27-overflow.png'
        dev('snapshot-ui ' + str(output))
        dev('ui-click id=tab-overflow')
        menu = json.loads(wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw))))
        if {item['id'] for item in menu} != {'tab-select-' + item['id'] for item in state['tabs'][2:]}:
            raise RuntimeError('Overflow menu omitted or duplicated actual Tab identities')
        dev('ui-menu tab-select-' + first)
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][json.loads(raw)['sel']]['id'] == first)
        layout = json.loads(dev('tab-strip'))
        if not layout['tabs'][2]['visible'] or [item['rect'] for item in layout['tabs'][:2]] != pinned_rects:
            raise RuntimeError('Selecting an overflow session did not reveal it while preserving pinned Tabs')
        dev('ui-click id=tab-overflow')
        wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw)))
        dev('ui-menu tab-select-' + last)
        wait_state(dev, 'tab-strip', lambda raw: json.loads(raw)['tabs'][-1]['visible'])
        dev('tab-reorder 2 3')
        state = json.loads(dev('state'))
        if [item['id'] for item in json.loads(dev('tab-strip'))['tabs']] != [item['id'] for item in state['tabs']]:
            raise RuntimeError('Drag reorder updated the model but left stale strip identities')
        dev('resize 900 900')
        wait_state(dev, 'tab-strip', lambda raw: json.loads(raw)['overflow'])
        state = json.loads(dev('state'))
        if not json.loads(dev('tab-strip'))['tabs'][state['sel']]['visible']:
            raise RuntimeError('Resizing hid the active session')
        return {'overflow_menu_reaches_first_and_last_actual_sessions': 'passed',
                'pinned_tabs_and_new_button_stay_accessible': 'passed',
                'active_tab_reveal_after_resize': 'passed',
                'strip_order_matches_reordered_tab_identities': 'passed',
                'overflow_capture': '.shots/ui-fixes-macos/macos/SM-27-overflow.png'}
    if n == 72:
        def cards():
            return json.loads(dev('ui-info class=SessionCard'))
        def card_label(tab_id):
            return next((item.get('label', '') for item in cards() if item['id'] == 'session-open-' + tab_id), '')
        def sessions():
            dev('select-sidebar 9')
            wait_state(dev, 'ui-info id=sessions-page', lambda raw: bool(json.loads(raw)))
        def wait_count(count):
            wait_state(dev, 'ui-info class=SessionCard', lambda raw: len(json.loads(raw)) == count)
        state = json.loads(dev('state'))
        workspace_id, local_id = [tab['id'] for tab in state['tabs'][2:]]
        wait_count(2)
        if not any(item['id'] == 'session-open-' + workspace_id for item in cards()):
            raise RuntimeError('Sessions list did not bind the actual Workspace identity')
        dev('ui-click id=session-open-' + local_id)
        state = json.loads(dev('state'))
        if state['tabs'][state['sel']]['id'] != local_id:
            raise RuntimeError('Session card activated the wrong Tab')
        dev(r'type /bin/cat\n')
        sessions()
        wait_state(dev, 'ui-info class=SessionCard', lambda raw: '任务运行中' in card_label(local_id))
        dev('ui-click id=session-close-' + local_id)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('dialog-press 取消')
        wait_count(2)
        dev('ui-click id=session-close-' + local_id)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('tab-reorder 3 2')
        dev('dialog-press 关闭')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == 3)
        if local_id in [tab['id'] for tab in json.loads(dev('state'))['tabs']]:
            raise RuntimeError('Session card close was redirected after Tab reorder')
        sessions()
        wait_count(1)
        dev('ui-click id=sessions-new-local')
        state = json.loads(dev('state'))
        ended_id = state['tabs'][state['sel']]['id']
        dev(r'type exit\n')
        wait_state(dev, 'state', lambda raw: not json.loads(raw)['tabs'][-1]['running'])
        sessions()
        wait_state(dev, 'ui-info class=SessionCard', lambda raw: '已结束' in card_label(ended_id))
        dev('ui-click id=session-close-' + ended_id)
        wait_count(1)
        dev('ui-click id=session-close-' + workspace_id)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('dialog-press 关闭')
        wait_count(0)
        wait_state(dev, 'ui-info id=sessions-empty', lambda raw: bool(json.loads(raw)))
        empty_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-72-empty.png'
        dev('snapshot-ui ' + str(empty_capture))
        dev('ui-click id=sessions-new-workspace')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'ws-pick' for d in json.loads(raw)))
        dev('dialog-press 取消')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        dev('ui-click id=sidebar-account')
        if not json.loads(dev('ui-info id=sidebar-section-8'))[0].get('selected'):
            raise RuntimeError('Adding Sessions redirected the account footer')
        return {'sessions_actual_tabs_and_card_activation': 'passed',
                'sessions_busy_ended_live_states': 'passed',
                'sessions_close_cancel_and_reorder_identity': 'passed',
                'sessions_empty_state_and_local_workspace_actions': 'passed',
                'account_footer_retains_its_own_route': 'passed',
                'empty_capture': '.shots/ui-fixes-macos/macos/SM-72-empty.png'}
    if n == 16:
        dev('activate')
        wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
        window = json.loads(wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('keyWindow')))['window']
        before = len(json.loads(dev('state'))['tabs'])
        dev('ui-click id=tab-new')
        menu = json.loads(wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw))))
        items = {item['id']: item for item in menu if item.get('id')}
        if items['new-tab-ssh']['enabled'] or items['new-tab-desktop']['enabled'] or items['new-tab-serial']['enabled']:
            raise RuntimeError('Empty-vault New Tab menu enabled unavailable targets')
        dev('postkey down --window ' + str(window))
        wait_state(dev, 'ui-menu-info', lambda raw: any(item.get('highlighted') for item in json.loads(raw)))
        selected = next(item['id'] for item in json.loads(dev('ui-menu-info')) if item.get('highlighted'))
        if selected != 'new-tab-local':
            dev('postkey up --window ' + str(window))
            wait_state(dev, 'ui-menu-info', lambda raw: any(item.get('id') == 'new-tab-local' and item.get('highlighted') for item in json.loads(raw)))
        dev('postkey return --window ' + str(window))
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before + 1)
        dev('newtab')
        state = json.loads(dev('state'))
        first, second, active = [tab['id'] for tab in state['tabs'][-3:]]
        dev('tab-close 2')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('tab-reorder 2 3')
        dev('tab-sel 4')
        dev('dialog-press 关闭')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == 4)
        state = json.loads(dev('state'))
        ids = [tab['id'] for tab in state['tabs']]
        if first in ids or second not in ids or state['tabs'][state['sel']]['id'] != active:
            raise RuntimeError('Closing after reorder changed the wrong Tab or active identity')
        dev('tab-sel 2')
        dev('tab-close 2')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('dialog-press 关闭')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == 3)
        state = json.loads(dev('state'))
        if state['sel'] != 1 or second in [tab['id'] for tab in state['tabs']]:
            raise RuntimeError('Closing the active Tab did not select its predecessor')
        before = len(state['tabs'])
        dev('activate')
        wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
        dev('ui-click id=tab-new')
        wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw)))
        dev('ui-menu new-tab-workspace')
        dialogs = json.loads(wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'ws-pick' for d in json.loads(raw))))
        picker = next(d for d in dialogs if d['kind'] == 'ws-pick')
        if any(button.startswith('pick-') for button in picker['buttons']):
            raise RuntimeError('Empty vault Workspace picker unexpectedly listed a saved host')
        dev('ui-click id=local')
        dev('ui-click id=local-2')
        dev('dialog-press 创建 Workspace')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before + 1)
        wait_state(dev, 'ws-state', lambda raw: raw.startswith('panes=2 ') and ':ended' not in raw)
        return {'empty_vault_workspace_creation_uses_two_live_local_ptys': 'passed',
                'empty_vault_new_menu_and_keyboard_local_creation': 'passed',
                'tab_close_confirmation_binds_original_identity_after_reorder': 'passed',
                'closing_earlier_tab_preserves_active_object': 'passed',
                'closing_active_tab_selects_predecessor': 'passed'}
    if n == 45:
        import csv
        rows = json.loads(dev('logs-state'))
        if len(rows) != 1 or rows[0]['id'] != variables['latest_log'] or rows[0]['result'] != 'ok' or rows[0]['dur'] < 0:
            raise RuntimeError('Logs did not preserve the actual completed SSH outcome: ' + str(rows))
        output = data / 'connection-logs.csv'
        dev('logs-export csv ' + str(output))
        exported = list(csv.DictReader(output.read_text(encoding='utf-8-sig').splitlines()))
        if any('Saved' in item for item in exported):
            raise RuntimeError('CSV still contains removed Saved column')
        if not any(row['Protocol'] == 'SSH' and row['Result'] == 'ok' for row in exported):
            raise RuntimeError('CSV export changed the SSH result: ' + str(exported))
        return {'real_ssh_normal_exit_and_filter': 'passed', 'csv_preserves_outcome_without_bookmark': 'passed'}
    if n == 127:
        import csv
        def logs():
            dev('select-sidebar 5')
            return json.loads(dev('logs-state'))
        def row(log_id):
            return next((item for item in logs() if item['id'] == log_id), None)
        def wait_row(log_id, predicate):
            return wait_state(dev, 'logs-state', lambda raw: predicate(row(log_id)))
        def close_tab(index):
            before = len(json.loads(dev('state'))['tabs'])
            dev('tab-sel ' + str(index))
            dev('closetab')
            dialogs = json.loads(dev('dialogs'))
            if any(d['kind'] == 'close-tab' for d in dialogs):
                dev('dialog-press 关闭')
            wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before - 1)
        initial = logs()
        desktop = next(item for item in initial if item['proto'] == 'RDP/Tunnel')
        if desktop['result'] != 'ok' or desktop['dur'] != -1:
            raise RuntimeError('Connected RDP was not successful and ongoing: ' + str(desktop))
        close_tab(2)
        wait_row(desktop['id'], lambda item: item and item['result'] == 'ok' and item['dur'] >= 0)
        # The actual SFTP carrier follows the same connected and closed lifecycle.
        dev('tab-sel 1')
        dev('sftp-pick 0 ' + variables['ssh_host'])
        wait_state(dev, 'sftp', lambda raw: 'pane0: state=browse' in raw)
        sftp = next(item for item in logs() if item['proto'] == 'SFTP')
        if sftp['result'] != 'ok' or sftp['dur'] != -1:
            raise RuntimeError('Connected SFTP was not successful and ongoing')
        dev('tab-sel 1')
        dev('sftp-pick 0 local')
        wait_row(sftp['id'], lambda item: item and item['result'] == 'ok' and item['dur'] >= 0)
        # A server-side VNC socket drop must remain failed after EXIT/retry.
        from fixtures import VNC
        server = VNC()
        dev.resources.callback(server.close)
        response = dev(f'mkobj host|name=Logs VNC fixture|proto=vnc|address=127.0.0.1|port={server.port}#i|os=vnc')
        host = re.search(r'\bid=(\S+)', response)[1]
        dev('connect ' + host)
        wait_state(dev, 'rd', lambda raw: json.loads(raw).get('connected'))
        vnc = next(item for item in logs() if item['proto'] == 'VNC')
        if vnc['result'] != 'ok' or vnc['dur'] != -1:
            raise RuntimeError('Connected VNC was not successful and ongoing')
        server.close()
        wait_row(vnc['id'], lambda item: item and item['result'] == 'error' and item['dur'] >= 0)
        # Wait through the first reconnect attempt, then close the failed page.
        wait_state(dev, 'logs-state', lambda raw: any(item['proto'] == 'VNC' and item['id'] != vnc['id']
                   and item['result'] == 'unreachable' and item['dur'] >= 0 for item in logs()))
        close_tab(2)
        if row(vnc['id'])['result'] != 'error':
            raise RuntimeError('VNC failure was overwritten by disposal/reconnect')
        # Successful SSH followed by a real TCP drop must not become OK on retry.
        from fixtures import Gate
        gate = Gate(variables['ssh_server'].port)
        dev.resources.callback(gate.close)
        dev('setfield ' + variables['ssh_host'] + '|port=' + str(gate.port) + '#i')
        known = data / 'gate-known-host'
        known.write_text(f"[127.0.0.1]:{gate.port} {variables['ssh_server'].public}\n")
        dev('select-sidebar 4')
        dev('known-import ' + str(known))
        if any(d['kind'] == 'known-import' for d in json.loads(dev('dialogs'))):
            dev('dialog-press 关闭')
            wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        dev('connect ' + variables['ssh_host'])
        marker = data / 'ssh-log-connected.txt'
        dev('type printf connected > ' + str(marker) + r'\n')
        wait_state(dev, 'state', lambda raw: marker.exists())
        ssh = next(item for item in logs() if item['proto'] == 'SSH' and item['dur'] == -1)
        gate.close()
        wait_row(ssh['id'], lambda item: item and item['result'] == 'error' and item['dur'] >= 0)
        wait_state(dev, 'logs-state', lambda raw: any(item['proto'] == 'SSH' and item['id'] != ssh['id']
                   and item['result'] == 'unreachable' and item['dur'] >= 0 for item in logs()))
        close_tab(2)
        if row(ssh['id'])['result'] != 'error':
            raise RuntimeError('SSH transport failure was overwritten by EXIT/reconnect/disposal')
        # Drawer uses immutable host ID; a newer failed attempt is visible.
        dev('select-sidebar 0')
        dev('host-sel ' + host)
        recent = json.loads(dev('ui-info id=drawer-recent-connection'))
        if not recent or '失败' not in recent[0]['text']:
            raise RuntimeError('Drawer did not show the latest actual failed connection: ' + str(recent))
        dev('select-sidebar 5')
        output = data / 'connection-logs.json'
        dev('logs-export json ' + str(output))
        exported = json.loads(output.read_text())
        if any('saved' in item for item in exported):
            raise RuntimeError('Export still contains removed Saved field')
        if not any(item['proto'] == 'RDP/Tunnel' and item['result'] == 'ok' for item in exported):
            raise RuntimeError('Export changed desktop result')
        return {'rdp_connected_success_ongoing_then_normal_close': 'passed',
                'sftp_connected_success_ongoing_then_normal_close': 'passed',
                'vnc_disconnect_and_retry_preserve_failure': 'passed',
                'ssh_transport_loss_and_retry_preserve_failure': 'passed',
                'drawer_latest_real_connection_by_host_id': 'passed',
                'json_preserves_desktop_outcome_without_bookmark': 'passed'}
    if n == 67:
        import shlex
        hosts = {row['id']: row for row in json.loads(dev('hosts'))}
        def execute(host):
            before = len(json.loads(dev('state'))['tabs'])
            dev('pal-open')
            dev('pal-type ' + hosts[host]['name'])
            items = dev('pal-items').splitlines()
            index = next(i for i, line in enumerate(items) if line.rsplit('|', 1)[-1] == host)
            dev('pal-enter ' + str(index))
            wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before + 1)
            wait_state(dev, 'pal-state', lambda raw: 'open=false' in raw)
        # A persisted Local host must produce a real local PTY, never an SSH attempt.
        for key, name in [('local_host', 'local'), ('ssh_host', 'ssh')]:
            execute(variables[key])
            marker = data / ('palette-' + name + '.txt')
            dev('type printf palette-' + name + ' > ' + shlex.quote(str(marker)) + r'\n')
            wait_state(dev, 'state', lambda raw: marker.exists())
            if marker.read_text() != 'palette-' + name:
                raise RuntimeError('Palette did not deliver input over the expected ' + name + ' session')
            if any(d['kind'] == 'tofu' for d in json.loads(dev('dialogs'))):
                raise RuntimeError('Local/known SSH palette action used the wrong connection path')
        execute(variables['vnc_host'])
        wait_state(dev, 'rd', lambda raw: json.loads(raw).get('proto') == 'vnc'
                   and json.loads(raw).get('connected') and json.loads(raw).get('fbW', 0) > 0)
        execute(variables['rdp_host'])
        deadline = time.monotonic() + 18
        while time.monotonic() < deadline:
            state = json.loads(dev('rd'))
            if state.get('proto') == 'rdp' and state.get('connected') and state.get('fbW', 0) > 0:
                break
            if any(d['kind'] == 'rd-cert' for d in json.loads(dev('dialogs'))):
                dev('dialog-press 信任此证书')
            if state.get('errorShown'):
                raise RuntimeError('Palette RDP connection failed: ' + str(state))
            time.sleep(.1)
        else:
            raise RuntimeError('Palette RDP did not render the fixture desktop')
        dev('rd-type whoami')
        dev('postkey return')
        deadline = time.monotonic() + 4
        while variables['rdp_server'].last != 'whoami' and time.monotonic() < deadline:
            time.sleep(.1)
        if variables['rdp_server'].last != 'whoami':
            raise RuntimeError('RDP palette target did not receive remote keyboard input')
        def selected_section(index):
            entries = json.loads(dev('ui-info class=SideItem'))
            selected = [entry['id'] for entry in entries if entry.get('selected')]
            if selected != ['sidebar-section-' + str(index)]:
                raise RuntimeError('Sidebar route did not select exactly the active section: ' + str(selected))
        dev('action settings')
        selected_section(7)
        dev('pal-open')
        dev('pal-type Logs')
        entries = dev('pal-items').splitlines()
        index = next(i for i, line in enumerate(entries) if line.endswith('|5') and '|section|' in line)
        dev('pal-enter ' + str(index))
        selected_section(5)
        dev('ui-click id=sidebar-account')
        selected_section(8)
        dev('resize 1400 900')
        account_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-67-account.png'
        dev('snapshot-ui ' + str(account_capture))
        # Route changes close the window-level drawer and the palette.
        dev('select-sidebar 0')
        dev('host-sel ' + variables['local_host'])
        if not json.loads(dev('ui-info class=HostDrawer')):
            raise RuntimeError('Drawer setup was not visible')
        dev('action settings')
        selected_section(7)
        if json.loads(dev('ui-info class=HostDrawer')):
            raise RuntimeError('Changing section left the old drawer attached')
        dev('pal-open')
        dev('select-sidebar 0')
        selected_section(0)
        if 'open=false' not in dev('pal-state'):
            raise RuntimeError('Changing section left the palette open')
        dev('resize 1400 900')
        dev('select-sidebar 9')
        wait_state(dev, 'ui-info class=SessionCard', lambda raw: len(json.loads(raw)) == 4)
        session_cards = json.loads(dev('ui-info class=SessionCard'))
        if not any('远程桌面 · 隧道已建立' in item.get('label', '') for item in session_cards):
            raise RuntimeError('Sessions list did not expose the actual tunneled RDP state')
        if not any('远程桌面 · 直连' in item.get('label', '') for item in session_cards):
            raise RuntimeError('Sessions list did not expose the actual direct VNC state')
        sessions_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-67-sessions.png'
        dev('snapshot-ui ' + str(sessions_capture))
        return {'sessions_local_ssh_rdp_vnc_live_cards': 'passed',
                'sessions_capture': '.shots/ui-fixes-macos/macos/SM-67-sessions.png',
                'settings_palette_and_signed_out_account_sidebar_selection': 'passed',
                'section_change_closes_drawer_and_palette': 'passed',
                'signed_out_account_capture': '.shots/ui-fixes-macos/macos/SM-67-account.png',
                'palette_stored_local_real_pty': 'passed',
                'palette_saved_ssh_real_connection_and_input': 'passed',
                'palette_vnc_real_rfb_framebuffer': 'passed',
                'palette_rdp_ssh_tunnel_framebuffer_and_input': 'passed'}
    if n == 30:
        snippet = variables['snippet']
        def screen(index):
            dev('ws-focus-pane ' + str(index))
            state = json.loads(dev('state'))
            return state['tabs'][state['sel']].get('screen', '')
        def confirm(kind):
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == kind for d in json.loads(raw)))
        def enable():
            dev('action broadcast')
            confirm('broadcast-targets')
            dev('dialog-press 开启广播')
            wait_state(dev, 'ws-state', lambda raw: 'broadcast=1' in raw)
        # Capture the destination set before confirmation; a new pane cancels it.
        enable()
        dev('snip-send ' + snippet)
        confirm('snip-bcast')
        dev('action split-down')
        wait_state(dev, 'ws-state', lambda raw: 'broadcast=0' in raw and 'panes=3 ' in raw)
        dev('dialog-press 发送')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        for index in range(3):
            if "printf 'Harbor demo" in screen(index):
                raise RuntimeError('Changed Snippet scope caused partial or redirected delivery')
        dev('ws-focus-pane 2')
        dev('action close-pane')
        wait_state(dev, 'ws-state', lambda raw: 'panes=2 ' in raw)
        enable()
        dev('snip-send ' + snippet)
        confirm('snip-bcast')
        dev('dialog-press 发送')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        for index in (0, 1):
            wait_state(dev, 'state', lambda raw, i=index: "printf 'Harbor demo" in screen(i))
        return {'snippet_changed_broadcast_scope_cancels_entire_delivery': 'passed',
                'snippet_confirmed_scope_pastes_to_two_original_ptys': 'passed'}
    if n == 112:
        import shlex
        snippet = variables['snippet']
        state = json.loads(dev('state'))
        original_tab = state['sel']
        def screen():
            state = json.loads(dev('state'))
            return state['tabs'][state['sel']].get('screen', '')
        def wait_dialog(kind):
            return wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == kind for d in json.loads(raw)))
        def no_dialog():
            wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
            wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        def variables_dialog():
            no_dialog()
            dev('activate')
            wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
            dev('snip-send ' + snippet)
            wait_dialog('snip-vars')
        def native_key(key):
            dev('activate')
            wait_state(dev, 'state', lambda raw: json.loads(raw).get('appActive'))
            focus = json.loads(wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('keyWindow')))
            dev('postkey ' + key + ' --window ' + str(focus['window']))
        # Switching away and back must invalidate the original intent.
        dev('dialog-fill snipvar-path HBR-WRONG-TAB')
        dev('tab-sel 0')
        dev('tab-sel ' + str(original_tab))
        dev('dialog-press 发送')
        no_dialog()
        if 'HBR-WRONG-TAB' in screen():
            raise RuntimeError('Snippet followed a changed tab selection')
        # Default values survive cancelled edits; cancelled variables are not remembered.
        destination = data / 'snippet-default.txt'
        body = "printf '{{path=HBR-DEFAULT}}' > " + shlex.quote(str(destination))
        dev('setfield ' + snippet + '|body=' + body)
        variables_dialog()
        if json.loads(dev('ui-info id=snipvar-path'))[0]['text'] != 'HBR-DEFAULT':
            raise RuntimeError('Snippet default was not populated')
        dev('dialog-fill snipvar-path HBR-CANCELLED')
        dev('dialog-press 取消')
        no_dialog()
        variables_dialog()
        if json.loads(dev('ui-info id=snipvar-path'))[0]['text'] != 'HBR-DEFAULT':
            raise RuntimeError('Cancelling variables overwrote remembered/default values')
        dev('dialog-fill snipvar-path HBR-REMEMBERED')
        dev('dialog-press 发送')
        wait_dialog('snip-bcast')  # No shell integration => unknown, not assumed idle.
        confirm_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-112-confirm.png'
        confirm_capture.parent.mkdir(parents=True, exist_ok=True)
        dev('snapshot-ui ' + str(confirm_capture))
        if 'HBR-REMEMBERED' in screen() or destination.exists():
            raise RuntimeError('Snippet was sent before target confirmation')
        native_key('escape')
        no_dialog()
        variables_dialog()
        if json.loads(dev('ui-info id=snipvar-path'))[0]['text'] != 'HBR-REMEMBERED':
            raise RuntimeError('Confirmed variable values were not remembered')
        # Empty explicitly falls back to the declared default; run=false only pastes.
        dev('dialog-fill snipvar-path ')
        dev('dialog-press 发送')
        wait_dialog('snip-bcast')
        dev('dialog-press 发送')
        no_dialog()
        wait_state(dev, 'state', lambda raw: 'HBR-DEFAULT' in screen())
        time.sleep(0.15)
        if destination.exists():
            raise RuntimeError('Paste-only Snippet appended Return')
        dev('key enter')
        wait_state(dev, 'state', lambda raw: destination.exists())
        if destination.read_text() != 'HBR-DEFAULT':
            raise RuntimeError('Empty variable did not render the default')
        # Native Return is independent of the restart test below. Fresh default
        # and memory assertions above must run before confirming any variables.
        variables_dialog()
        wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('id') == 'snipvar-path')
        native_key('return')
        wait_dialog('snip-bcast')
        native_key('escape')
        no_dialog()
        # Ending/restarting the target while variables are open cannot retarget the Snippet.
        variables_dialog()
        dev('dialog-fill snipvar-path HBR-WRONG-SESSION')
        dev(r'type exit\n')
        wait_state(dev, 'state', lambda raw: not json.loads(raw)['tabs'][original_tab]['running'])
        dev('ui-click id=ws-reconn')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][original_tab]['running'])
        restarted = data / 'snippet-restarted-ready'
        dev('type printf restart-ready > ' + shlex.quote(str(restarted)) + r'\n')
        wait_state(dev, 'state', lambda raw: restarted.exists() and json.loads(raw)['tabs'][original_tab]['running'])
        dev('dialog-press 发送')
        no_dialog()
        if 'HBR-WRONG-SESSION' in screen():
            raise RuntimeError('Snippet was redirected to a restarted Session')
        # No terminal: reject before opening another variables modal.
        dev('tab-sel 0')
        dev('snip-send ' + snippet)
        no_dialog()
        wait_state(dev, 'ui-info id=terminal-input-feedback', lambda raw: bool(json.loads(raw)))
        return {'prompt_native_return_enters_snippet_target_confirmation': 'passed',
                'snippet_tab_selection_revision_cancels': 'passed',
                'snippet_variable_cancel_defaults_memory_and_empty_fallback': 'passed',
                'snippet_unknown_target_explicit_confirmation_cancel': 'passed',
                'snippet_default_paste_without_return': 'passed',
                'snippet_restart_keeps_original_session_identity': 'passed',
                'snippet_missing_target_nonmodal_feedback': 'passed',
                'target_confirmation_capture': '.shots/ui-fixes-macos/macos/SM-112-confirm.png'}
    if n == 29:
        def pane(index):
            dev('ws-focus-pane ' + str(index))
        def screen(index):
            pane(index)
            state = json.loads(dev('state'))
            return state['tabs'][state['sel']].get('screen', '')
        def dialog():
            dev('action broadcast')
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'broadcast-targets' for d in json.loads(raw)))
        def enable():
            dialog()
            dev('dialog-press 开启广播')
            wait_state(dev, 'ws-state', lambda raw: 'broadcast=1' in raw)
        def off():
            wait_state(dev, 'ws-state', lambda raw: 'broadcast=0' in raw)
        dev('action broadcast')
        off()
        dialog()
        target_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-29-targets.png'
        target_capture.parent.mkdir(parents=True, exist_ok=True)
        dev('snapshot-ui ' + str(target_capture))
        dev('postkey escape')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        off()
        # A foreground program is busy but ordinary user input remains usable.
        pane(0)
        dev(r'type /bin/cat\n')
        wait_state(dev, 'ws-state', lambda raw: ':busy' in raw)
        pane(1)
        dialog()
        dev('postkey return')  # Return cancels; it cannot enable replication.
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        off()
        enable()
        if json.loads(dev('ui-focus-info')).get('class')!='TerminalView':raise RuntimeError('Broadcast confirmation did not return terminal focus')
        dev('ime-commit HBR-LIVE-')
        dev('postkey space')
        dev('ime-commit MIRROR')  # No Return: prove live keystrokes rather than command submission.
        for index in (0, 1):
            wait_state(dev, 'state', lambda raw, i=index: 'HBR-LIVE- MIRROR' in screen(i))
        # A new pane must never silently join an existing authorization.
        dev('action split-down')
        off()
        wait_state(dev, 'ws-state', lambda raw: 'panes=3 ' in raw)
        dev('action close-pane')
        wait_state(dev, 'ws-state', lambda raw: 'panes=2 ' in raw)
        pane(0)
        dev('key ctrl+c')
        pane(1)
        dev('key ctrl+c')
        # Hidden foreground input cannot become a broadcast destination/source.
        dev(r'type stty -echo; /bin/cat\n')
        wait_state(dev, 'ws-state', lambda raw: ':sensitive' in raw)
        dev('action broadcast')
        off()
        if json.loads(dev('dialogs')):
            raise RuntimeError('Sensitive input was offered for broadcast')
        dev('type HBR-PRIVATE')
        time.sleep(0.15)
        if 'HBR-PRIVATE' in screen(0):
            raise RuntimeError('Hidden input leaked to a peer terminal')
        pane(1)
        dev('key ctrl+c')
        dev(r'type stty echo\n')
        wait_state(dev, 'ws-state', lambda raw: ':sensitive' not in raw)
        # Authorized scope is invalidated when a target exits.
        enable()
        dev(r'type exit\n')
        off()
        return {'broadcast_explicit_scope_cancel_escape_and_return': 'passed',
                'broadcast_busy_confirmation_and_realtime_two_pty': 'passed',
                'broadcast_topology_and_ended_target_invalidation': 'passed',
                'broadcast_sensitive_input_no_peer_leak': 'passed',
                'target_confirmation_capture': '.shots/ui-fixes-macos/macos/SM-29-targets.png'}
    if n == 1:
        from fixtures import SSH
        dev('host-sel ' + variables['host'])
        before_tabs = len(json.loads(dev('state'))['tabs'])
        toast_count = len(json.loads(dev('ui-info class=SftpToast')))
        dev('dialog-fill hosts-search user@')
        if len(json.loads(dev('ui-info class=SftpToast'))) != toast_count:
            raise RuntimeError('Filling search text unexpectedly submitted it')
        dev('ui-focus id=hosts-search')
        dev('postkey return')
        wait_state(dev, 'ui-info class=SftpToast', lambda raw: len(json.loads(raw)) > toast_count)
        if len(json.loads(dev('state'))['tabs']) != before_tabs:
            raise RuntimeError('Invalid Return input connected a stale selected host')
        if json.loads(dev('ui-info id=hosts-search'))[0]['text'] != 'user@':
            raise RuntimeError('Invalid quickbar input was cleared')
        dev('select-sidebar 0')
        toast_count = len(json.loads(dev('ui-info class=SftpToast')))
        dev('dialog-fill hosts-search host:70000')
        dev('ui-click id=hosts-connect')
        wait_state(dev, 'ui-info class=SftpToast', lambda raw: len(json.loads(raw)) > toast_count)
        if len(json.loads(dev('state'))['tabs']) != before_tabs:
            raise RuntimeError('Invalid Connect input created a session')
        dev('dialog-fill hosts-search  DEMO ')
        demo_count = sum(row.get('user', '').lower() == 'demo' for row in json.loads(dev('hosts')))
        wait_state(dev, 'ui-info text=Hosts · ' + str(demo_count), lambda raw: bool(json.loads(raw)))
        dev('tab-sel 1')
        dev('tab-sel 0')
        if len(json.loads(dev('state'))['tabs']) != before_tabs:
            raise RuntimeError('Leaving the search field unexpectedly connected a host')
        dev('dialog-fill hosts-search  RDP ')
        wait_state(dev, 'ui-info text=Hosts · 1', lambda raw: bool(json.loads(raw)))
        server = SSH(data)
        dev.resources.callback(server.close)
        server.start()
        response = dev(f'mkobj host|name=quickbar-fixture|proto=ssh|address=127.0.0.1|port={server.port}#i|user={server.user}|auth=key|identity_file={server.key}')
        host_id = re.search(r'\bid=(\S+)', response)[1]
        dev('select-sidebar 0')
        before_hosts = len(json.loads(dev('hosts')))
        dev('dialog-fill hosts-search QUICKBAR-FIXTURE')
        dev('ui-click id=hosts-connect')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'tofu' for d in json.loads(raw)))
        if json.loads(dev('state'))['tabs'][-1]['title'] != 'quickbar-fixture':
            raise RuntimeError('Saved name did not take priority in quickbar routing')
        dev('dialog-press 取消')
        dev('tab-sel 0')
        if json.loads(dev('ui-info id=hosts-search'))[0]['text']:
            raise RuntimeError('Accepted quickbar intent did not clear the search')
        target = f'{server.user}@127.0.0.1:{server.port}'
        dev('dialog-fill hosts-search ' + target)
        dev('ui-focus id=hosts-search')
        dev('postkey return')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'tofu' for d in json.loads(raw)))
        if len(json.loads(dev('hosts'))) != before_hosts:
            raise RuntimeError('Temporary quick-connect persisted a fake host')
        dev('dialog-press 取消')
        return {'quickbar_return_connect_validation_and_name_priority': 'passed',
                'user_protocol_search_and_temporary_target': 'passed'}
    if n == 7:
        before_hosts = len(json.loads(dev('hosts')))

        def group_prompt(text, accept=True, keyboard=False):
            dev('ui-click id=hosts-import')
            menu = json.loads(wait_state(dev, 'ui-menu-info', lambda raw: bool(json.loads(raw))))
            required = {'从 ~/.ssh/config 导入…', '新建分组…', '导入 JSON…', '导出 JSON…'}
            if not required.issubset({item['title'] for item in menu}):
                raise RuntimeError('Host menu lost group or real import/export entries')
            dev('ui-menu 新建分组…')
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'host-group' for d in json.loads(raw)))
            dev('dialog-fill group-name ' + text)
            if keyboard:
                dev('ui-focus id=group-name')
                dev('postkey return')
            else:
                dev('ui-click id=' + ('group-save' if accept else 'group-cancel'))
            wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'host-group' for d in json.loads(raw)))
            wait_state(dev, 'ui-windows', lambda raw: not any(w['class'] == 'HModalWindow'
                       and w['visible'] for w in json.loads(raw)))

        group_prompt('cancelled-group', accept=False)
        group_prompt('   ')
        if json.loads(dev('ui-info id=chip-cancelled-group')):
            raise RuntimeError('Cancelling group creation changed the catalog')
        group_prompt('  release team  ', keyboard=True)
        wait_state(dev, 'ui-info id=chip-release team', lambda raw: len(json.loads(raw)) == 1)
        if len(json.loads(dev('hosts'))) != before_hosts:
            raise RuntimeError('Creating an empty group added a placeholder host')
        group_prompt('release team')
        dev('select-sidebar 1')
        dev('select-sidebar 0')
        if len(json.loads(dev('ui-info id=chip-release team'))) != 1:
            raise RuntimeError('Empty group was lost or duplicated after page reload')
        dev('ui-click id=chip-release team')
        wait_state(dev, 'ui-info text=Hosts · 0', lambda raw: bool(json.loads(raw)))
        dev('ui-click id=hosts-new')
        popup = json.loads(wait_state(dev, 'ui-info id=hf-group', lambda raw: bool(json.loads(raw))))[0]
        if popup['items'].count('release team') != 1:
            raise RuntimeError('Empty group is not discoverable in the host form')
        dev('ui-select hf-group ' + str(popup['items'].index('release team')))
        dev('dialog-fill hf-alias Group selection regression')
        dev('dialog-fill hf-address 192.0.2.42')
        dev('ui-click id=hf-save')
        wait_state(dev, 'hosts', lambda raw: any(h['name'] == 'Group selection regression'
                   and h['group'] == 'release team' for h in json.loads(raw)))
        # Force multiple rows using legitimate independent group records.
        for i in range(12):
            dev(f'mkobj group|name=wrap-group-{i:02}|order={i}#i')
        dev('select-sidebar 0')
        dev('resize 980 900')
        chips = json.loads(dev('ui-info class=HostGroupChips'))[0]
        numbers = [float(x) for x in re.findall(r'-?\d+(?:\.\d+)?', chips['frame'])]
        if numbers[3] <= 26:
            raise RuntimeError('Group chips did not wrap in a narrower window')
        for i in range(12):
            frame = json.loads(dev(f'ui-info id=chip-wrap-group-{i:02}'))[0]['frame']
            x, y, w, h = [float(x) for x in re.findall(r'-?\d+(?:\.\d+)?', frame)]
            if x < numbers[0] or x + w > numbers[0] + numbers[2] + 1:
                raise RuntimeError('A wrapped group chip overflowed horizontally')
        dev('resize 1400 900')
        return {'group_prompt_cancel_trim_duplicate_and_empty_persistence': 'passed',
                'group_form_selection_without_placeholder_hosts': 'passed',
                'group_chip_wrapping': 'passed'}
    if n == 11:
        dev('ui-click id=hf-cancel')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))

        def host_record(fields):
            return re.search(r'\bid=(\S+)', dev('mkobj host|' + fields))[1]

        jump_a = host_record('name=Jump A|proto=ssh|user=deploy|address=192.0.2.1')
        jump_b = host_record('name=Jump B|proto=ssh|user=ops|address=192.0.2.2')
        host_record('name=Not SSH|proto=rdp|address=192.0.2.3')
        host_record('name=Not remote|proto=local')
        host_record('name=No address|proto=ssh')
        target = host_record('name=Legacy target|proto=ssh|address=192.0.2.4|port=2201#i'
                             '|auth=agent|keepalive=17#i|color=purple|via=' + jump_a)
        dev('select-sidebar 0')
        dev('host-sel ' + target)
        dev('ui-click id=drawer-edit')
        popup = json.loads(wait_state(dev, 'ui-info id=hf-jump-add', lambda raw: bool(json.loads(raw))))[0]
        if set(popup['items'][1:]) != {'deploy@Jump A', 'ops@Jump B'}:
            raise RuntimeError('Jump choices include non-SSH/self/empty-address records or omit user labels')
        if not json.loads(dev('ui-info id=hf-jump-remove-' + jump_a)):
            raise RuntimeError('Legacy via was not migrated into the editable ordered jump list')
        dev('ui-select hf-jump-add ' + str(popup['items'].index('ops@Jump B')))
        dev('ui-click id=hf-jump-up-' + jump_b)
        wait_state(dev, 'ui-info id=hf-jump-up-' + jump_b,
                   lambda raw: bool(json.loads(raw)) and not json.loads(raw)[0]['enabled'])
        dev('dialog-fill hf-alias Ordered target')
        dev('ui-click id=hf-save')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        record = next(h for h in json.loads(dev('hosts')) if h['id'] == target)
        if (record['jump'], record['via'], record['auth'], record['port'], record['keepalive'], record['color']) != (
                [jump_b, jump_a], '', 'agent', 2201, 17, 'purple'):
            raise RuntimeError('Saving/rebuilding lost ordered jumps, legacy migration or authentication/defaults')
        dev('select-sidebar 0')
        dev('host-sel ' + target)
        dev('ui-click id=drawer-edit')
        dev('setfield ' + jump_a + '|proto=rdp')
        wait_state(dev, 'ui-info id=hf-save', lambda raw: not json.loads(raw)[0]['enabled'])
        if next(h for h in json.loads(dev('hosts')) if h['id'] == target) != record:
            raise RuntimeError('An invalid dependency changed the edited host before Save')
        dev('setfield ' + jump_a + '|proto=ssh')
        wait_state(dev, 'ui-info id=hf-save', lambda raw: json.loads(raw)[0]['enabled'])
        dev('ui-click id=hf-cancel')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        dev('select-sidebar 0')
        dev('ui-click id=hosts-new')
        wait_state(dev, 'ui-info id=hf-proto', lambda raw: bool(json.loads(raw)))
        dev('dialog-fill hf-alias Desktop custom target')
        dev('dialog-fill hf-address 203.0.113.9')
        dev('dialog-fill hf-port 4444')
        dev('ui-select hf-proto 1')
        if json.loads(dev('ui-info id=hf-address'))[0]['text'] != '203.0.113.9' or json.loads(
                dev('ui-info id=hf-port'))[0]['text'] != '4444':
            raise RuntimeError('Protocol switching overwrote a custom address or port')
        dev('dialog-fill hf-tunnel 1')
        wait_state(dev, 'ui-info id=hf-save', lambda raw: not json.loads(raw)[0]['enabled'])
        popup = json.loads(dev('ui-info id=hf-via'))[0]
        choices = popup['items'][1:]
        if len(choices) != 3 or not {'deploy@Jump A', 'ops@Jump B'}.issubset(set(choices)) or sum(
                s.endswith('@Ordered target') for s in choices) != 1:
            raise RuntimeError('Desktop tunnel choices include invalid dependencies')
        dev('ui-select hf-via ' + str(popup['items'].index('deploy@Jump A')))
        wait_state(dev, 'ui-info id=hf-save', lambda raw: json.loads(raw)[0]['enabled'])
        dev('ui-click id=hf-save')
        wait_state(dev, 'hosts', lambda raw: any(h['name'] == 'Desktop custom target'
                   and h['proto'] == 'rdp' and h['via'] == jump_a and h['tunnel'] == 'ssh'
                   and h['address'] == '203.0.113.9' and h['port'] == 4444 for h in json.loads(raw)))
        return {'ssh_candidates_legacy_via_order_and_auth_preservation': 'passed',
                'live_dependency_invalidation_and_recovery': 'passed',
                'desktop_tunnel_dependency_and_custom_target_protection': 'passed'}
    if n == 12:
        dev('ui-click id=hf-cancel')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        response = dev('mkobj host|name=Local form regression|proto=local|os=local|port=0#i'
                       '|address=|user=local-owner|auth=key|identity_file=/legacy/local-key'
                       '|keepalive=-7#i|color=blue|domain=legacy-domain|via=legacy-via|tunnel=legacy')
        host_id = re.search(r'\bid=(\S+)', response)[1]

        def local_record():
            return next(h for h in json.loads(dev('hosts')) if h['id'] == host_id)

        original = local_record()

        def edit_local():
            dev('select-sidebar 0')
            dev('host-sel ' + host_id)
            dev('ui-click id=drawer-edit')
            popup = json.loads(wait_state(dev, 'ui-info id=hf-proto', lambda raw: bool(json.loads(raw))))[0]
            if popup['items'][popup['selected']] != 'Local':
                raise RuntimeError('Editing a Local record fell back to SSH')
            for field in ('hf-address', 'hf-port', 'hf-user', 'hf-auth', 'hf-jump-add', 'hf-keepalive'):
                if json.loads(dev('ui-info id=' + field)):
                    raise RuntimeError('Local form exposed a network-only field: ' + field)
            if not json.loads(dev('ui-info id=hf-save'))[0]['enabled']:
                raise RuntimeError('Local record requires a fake remote address before saving')

        edit_local()
        dev('dialog-fill hf-alias Must not persist')
        dev('ui-click id=hf-cancel')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        if local_record() != original:
            raise RuntimeError('Cancelling Local editing changed the record')
        edit_local()
        dev('dialog-fill hf-alias Edited Local regression')
        dev('ui-click id=hf-save')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        expected = {**original, 'name': 'Edited Local regression'}
        if local_record() != expected:
            raise RuntimeError('Local save changed hidden network fields or lost its protocol/color')
        dev('select-sidebar 0')
        dev('host-sel ' + host_id)
        before_tabs = len(json.loads(dev('state'))['tabs'])
        dev('ui-click id=drawer-connect')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == before_tabs + 1
                   and json.loads(raw)['tabs'][-1]['running'])
        dev(r'type echo HB""LOCAL20\n')
        wait_state(dev, 'gridinfo', lambda raw: 'HBLOCAL20' in raw)
        if any(d['kind'] == 'tofu' for d in json.loads(dev('dialogs'))):
            raise RuntimeError('Local Connect incorrectly entered SSH authentication')
        return {'local_edit_cancel_save_and_hidden_field_preservation': 'passed',
                'local_connect_runs_actual_local_pty': 'passed'}
    if n == 41:
        import socket
        dev('ui-click id=fwdf-cancel')
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: not json.loads(raw))
        response = dev('mkobj host|name=Forward owner fixture|proto=ssh|address=192.0.2.1|user=deploy')
        via = re.search(r'\bid=(\S+)', response)[1]
        with socket.socket() as reservation:
            reservation.bind(('127.0.0.1', 0))
            port = reservation.getsockname()[1]
        rule = dev(f'fwd-add local 127.0.0.1 {port} db.internal 3306 {via}').strip()
        wait_state(dev, 'ui-info id=fwd-edit-' + rule, lambda raw: bool(json.loads(raw)))
        dev('ui-click id=fwd-edit-' + rule)
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: bool(json.loads(raw)))
        for i in range(3):
            dev(f'mkobj forward|kind=remote|bind_addr=127.0.0.1|bind_port={10000 + i}#i'
                '|dest_addr=127.0.0.1|dest_port=22#i')
            wait_state(dev, 'fwd', lambda raw: f'rules={i + 2} ' in raw)
        dev('dialog-fill fwdf-dest edited.internal')
        dev('dialog-fill fwdf-dport 3307')
        dev('ui-click id=fwdf-save')
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: not json.loads(raw))

        def rule_line():
            return next(line for line in dev('fwd').splitlines() if line.startswith(rule + ':'))

        wait_state(dev, 'fwd', lambda raw: 'dest=edited.internal:3307' in raw)
        saved = rule_line()
        dev('ui-click id=fwd-edit-' + rule)
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: bool(json.loads(raw)))
        dev('dialog-fill fwdf-dest cancelled.internal')
        dev('ui-click id=fwdf-cancel')
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: not json.loads(raw))
        if rule_line() != saved:
            raise RuntimeError('Cancelling a forwarding edit changed the stored object')
        dev('ui-click id=fwd-edit-' + rule)
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: bool(json.loads(raw)))
        dev('fwd-del ' + rule)
        wait_state(dev, 'fwd', lambda raw: rule + ':' not in raw)
        dev('ui-click id=fwdf-save')
        wait_state(dev, 'ui-info id=fwdf-err',
                   lambda raw: json.loads(raw)[0]['text'] == '转发规则不存在或已删除')
        if rule + ':' in dev('fwd'):
            raise RuntimeError('Saving a deleted forwarding rule resurrected it')
        dev('ui-click id=fwdf-cancel')
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: not json.loads(raw))
        invalid = re.search(r'\bid=(\S+)', dev('mkobj host|name=Desktop carrier|proto=rdp|address=192.0.2.2'))[1]
        dev('mkobj host|name=Local carrier|proto=local')
        dev('mkobj host|name=Empty carrier|proto=ssh')
        dev('ui-click id=fwd-new')
        popup = json.loads(wait_state(dev, 'ui-info id=fwdf-via', lambda raw: bool(json.loads(raw))))[0]
        if popup['items'][1:] != ['deploy@Forward owner fixture']:
            raise RuntimeError('Forwarding form offered non-SSH carriers or omitted user labels')
        dev('dialog-fill fwdf-port ' + str(port))
        dev('dialog-fill fwdf-dest db.internal')
        dev('dialog-fill fwdf-dport 3306')
        dev('ui-select fwdf-via 1')
        wait_state(dev, 'ui-info id=fwdf-save', lambda raw: json.loads(raw)[0]['enabled'])
        dev('setfield ' + via + '|proto=local')
        wait_state(dev, 'ui-info id=fwdf-save', lambda raw: not json.loads(raw)[0]['enabled'])
        dev('setfield ' + via + '|proto=ssh')
        wait_state(dev, 'ui-info id=fwdf-via', lambda raw: len(json.loads(raw)[0]['items']) == 2)
        dev('ui-select fwdf-via 1')
        dev('ui-click id=fwdf-save')
        wait_state(dev, 'ui-info class=ForwardForm', lambda raw: not json.loads(raw))
        wait_state(dev, 'fwd', lambda raw: f'bind=127.0.0.1:{port} dest=db.internal:3306 via={via} en=0 auto=0' in raw)
        # Existing/imported invalid records must also be rejected by the runtime.
        bad_rule = dev('fwd-add dynamic 127.0.0.1 0 - 0 ' + invalid).strip()
        wait_state(dev, 'ui-info id=fwd-sw-' + bad_rule, lambda raw: bool(json.loads(raw)))
        dev('ui-click id=fwd-sw-' + bad_rule)
        wait_state(dev, 'fwd', lambda raw: any(line.startswith(bad_rule + ':') and 'en=0' in line
                   and 'state=failed' in line and '经由主机须为可用的 SSH 主机' in line for line in raw.splitlines()))
        return {'forward_edit_reload_owned_save_cancel_and_deleted_target': 'passed',
                'forward_ssh_candidates_live_save_guard_and_default_autostart_off': 'passed',
                'ordinary_switch_rejects_imported_non_ssh_carrier': 'passed'}
    if n == 125:
        import socket
        rule = variables['forward']
        line = next(line for line in dev('fwd').splitlines() if line.startswith(rule + ':'))
        port = int(re.search(r'state=listening port=(\d+)', line)[1])
        dev('setfield ' + variables['ssh_host'] + '|proto=rdp')
        wait_state(dev, 'fwd', lambda raw: any(line.startswith(rule + ':') and 'state=failed' in line
                   and 'en=0' in line for line in raw.splitlines()))
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            try:
                with socket.create_connection(('127.0.0.1', port), timeout=.2):
                    pass
            except OSError:
                break
            time.sleep(.05)
        else:
            raise RuntimeError('Invalidated SSH carrier left its forwarding listener open')
        result = {'running_forward_invalidation_disables_rule_and_closes_listener': 'passed'}
        result.update(verify_mac_forward_batch(dev, data, variables))
        return result
    if n in (14, 114):
        sftp = n == 114
        original_id = variables['ssh_host']
        original = next(h for h in json.loads(dev('hosts')) if h['id'] == original_id)
        accepted = len(variables['ssh_gate'].sockets)
        edit_button = 'sftp-edit-host-0' if sftp else 'conn-stage-edit-host'
        dev('ui-click id=' + edit_button)
        wait_state(dev, 'ui-info class=HostForm', lambda raw: bool(json.loads(raw)))
        if json.loads(dev('ui-info id=hf-alias'))[0]['text'] != original['name']:
            raise RuntimeError('Connecting editor opened the wrong target')
        dev('dialog-fill hf-alias Cancelled connecting edit')
        dev('ui-focus id=hf-alias')
        dev('postkey escape')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        if next(h for h in json.loads(dev('hosts')) if h['id'] == original_id) != original:
            raise RuntimeError('Escape from connecting editor modified the target')
        if len(variables['ssh_gate'].sockets) != accepted:
            raise RuntimeError('Opening or cancelling the connecting editor retried the connection')

        server = variables['ssh_server']
        # Fail authentication against this generated service; do not depend on
        # platform firewall behavior for a bound but non-listening TCP socket.
        port = variables['ssh_port']
        missing_key = data / 'missing-capture-key'
        response = dev(f'mkobj host|name=Failed edit target|proto=ssh|address=127.0.0.1|port={port}#i'
                       f'|user={server.user}|auth=key|identity_file={missing_key}|os=ubuntu')
        target_id = re.search(r'\bid=(\S+)', response)[1]
        dev(('sftp-pick 0 ' if sftp else 'connect ') + target_id)
        if sftp:
            wait_state(dev, 'sftp', lambda raw: 'pane0: state=conn' in raw and 'error=true' in raw)
        else:
            wait_state(dev, 'ui-info id=conn-error-title', lambda raw: bool(json.loads(raw)))
        tab = json.loads(dev('state'))['sel']
        tabs_count = len(json.loads(dev('state'))['tabs'])
        dev('select-sidebar 5')  # Remove HostsPage, then return to the failed session.
        dev('tab-sel ' + str(tab))
        edit_button = 'sftp-edit-host-0' if sftp else 'conn-edit-host'
        dev('ui-click id=' + edit_button)
        wait_state(dev, 'ui-info class=HostForm', lambda raw: bool(json.loads(raw)))
        if json.loads(dev('ui-info id=hf-alias'))[0]['text'] != 'Failed edit target':
            raise RuntimeError('Detached Vault editing did not preserve the failed target ID')
        dev('dialog-fill hf-port ' + str(server.port))
        dev('dialog-fill hf-idfile ' + str(server.key))
        dev('dialog-fill hf-alias Repaired target')
        dev('ui-click id=hf-save')
        wait_state(dev, 'ui-info class=HostForm', lambda raw: not json.loads(raw))
        dev('ui-click id=' + ('sftp-retry-0' if sftp else 'conn-retry'))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'tofu' for d in json.loads(raw)))
        dev('dialog-press 信任并继续')  # Trust only this generated loopback fixture.
        if sftp:
            wait_state(dev, 'sftp', lambda raw: 'pane0: state=browse' in raw and 'host=' + target_id in raw)
        else:
            wait_state(dev, 'ui-info class=TerminalView', lambda raw: bool(json.loads(raw)))
            dev(r'type echo HB""SSH19\n')
            wait_state(dev, 'gridinfo', lambda raw: 'HBSSH19' in raw)
        hosts = json.loads(dev('hosts'))
        repaired = next(h for h in hosts if h['id'] == target_id)
        if repaired['port'] != server.port or repaired['name'] != 'Repaired target' or next(
                h for h in hosts if h['id'] == original_id) != original:
            raise RuntimeError('Editing/retrying changed another target or ignored the saved target')
        if len(json.loads(dev('state'))['tabs']) != tabs_count:
            raise RuntimeError('Editing or retrying unexpectedly created another tab')
        return {'transport': 'SFTP' if sftp else 'SSH',
                'connecting_edit_escape_without_retry': 'passed',
                'detached_vault_failure_edit_and_same_target_retry': 'passed'}
    if n == 69:
        item = json.loads(dev('notifs'))[0]
        state = json.loads(dev('state'))
        source = next(i for i, tab in enumerate(state['tabs']) if item['target'] in tab['targets'])
        dev('newtab')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][-1]['running'])
        other = len(json.loads(dev('state'))['tabs']) - 1
        dev(f'tab-reorder {source} {other}')
        dev('tab-sel ' + str(source))
        if not json.loads(dev('ui-info id=notif-item')):
            dev('ui-click id=bell')
        dev('ui-click id=notif-item')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['sel'] == other)
        if next(row for row in json.loads(dev('notifs')) if row['id'] == item['id'])['unread']:
            raise RuntimeError('Clicking a notification did not mark that item read')
        dev(f'notif-post {other} Harbor route fixture|Stable target after reorder')
        system_item = json.loads(dev('notifs'))[0]
        dev(f'tab-reorder {other} {source}')
        dev('tab-sel ' + str(other))
        dev('notif-click')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['sel'] == source)
        if next(row for row in json.loads(dev('notifs')) if row['id'] == system_item['id'])['unread']:
            raise RuntimeError('System notification response did not mark the same item read')
        dev('tab-close ' + str(source))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'close-tab' for d in json.loads(raw)))
        dev('dialog-press 关闭')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == 3)
        dev('tab-sel 0')
        dev('notif-click')
        if json.loads(dev('state'))['sel'] != 0:
            raise RuntimeError('A closed notification target jumped to another tab')
        return {'notification_row_reorder_read_and_system_response': 'passed',
                'closed_target_does_not_jump': 'passed'}
    if n == 54:
        import sqlite3
        import uuid
        target_id = variables['ssh_host']

        def picker_open():
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'sftp-target' for d in json.loads(raw)))

        def picker_closed():
            wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'sftp-target' for d in json.loads(raw)))

        for identifier in variables['invalid_targets']:
            if json.loads(dev('ui-info id=sftp-target-' + identifier)):
                raise RuntimeError('Picker offered a non-SSH or empty-address target')
        if not json.loads(dev('ui-info id=sftp-target-local')) or not json.loads(dev('ui-info id=sftp-target-' + target_id)):
            raise RuntimeError('Picker omitted Local or the usable SSH destination')
        dev('postkey escape')
        picker_closed()
        dev('sftp-op 0 copy'); picker_open()
        dev('dialog-press modal-close'); picker_closed()
        if 'xers=0[' not in dev('sftp') or 'pane1: state=select' not in dev('sftp'):
            raise RuntimeError('Closing the target picker changed the destination or created work')
        dev('sftp-op 0 copy'); picker_open()
        dev('ui-click id=sftp-target-' + target_id)
        wait_state(dev, 'sftp', lambda raw: 'pane1: state=conn' in raw)
        dev('ui-click id=sftp-close-1')
        wait_state(dev, 'sftp', lambda raw: 'pane1: state=select' in raw)
        if 'xers=0[' not in dev('sftp'):
            raise RuntimeError('Cancelling a target connection enqueued its stale transfer')
        dev('sftp-op 0 copy'); picker_open()
        dev('ui-click id=sftp-target-' + target_id)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'tofu' for d in json.loads(raw)))
        dev('dialog-press 信任并继续')
        wait_state(dev, 'sftp', lambda raw: ':notes.md:done:' in raw)
        if (data / 'target/notes.md').read_bytes() != (data / 'left/notes.md').read_bytes():
            raise RuntimeError('Chosen SSH target did not receive the original pending file')
        if 'xers=1[' not in dev('sftp'):
            raise RuntimeError('Target connection completion enqueued the pending file more than once')
        dev('sftp-cancel 0')
        dev('sftp-filter 1 notes.md')
        wait_state(dev, 'sftp', lambda raw: 'shown=1' in raw.split('pane1:')[1].split('xers=')[0])
        dev('sftp-sel 1 0'); dev('sftp-op 1 copy'); picker_open()
        if json.loads(dev('ui-info id=sftp-target-' + target_id)):
            raise RuntimeError('Picker offered its own source SSH host as a destination')
        dev('dialog-press modal-close'); picker_closed()
        # Exercise Local continuation with a source removed after selection.
        # LocalCopy rejects it before creating any file in the real home folder.
        dev('sftp-cancel 1'); dev('sftp-pick 0 local')
        wait_state(dev, 'sftp', lambda raw: 'pane0: state=browse' in raw)
        missing = data / 'left' / ('picker-missing-' + uuid.uuid4().hex)
        missing.write_bytes(b'not copied outside the isolated fixture\n')
        dev('sftp-cd 0 ' + str(data / 'left'))
        dev('sftp-filter 0 ' + missing.name)
        wait_state(dev, 'sftp', lambda raw: 'shown=1' in raw.split('pane1:')[0])
        dev('sftp-sel 0 0'); dev('sftp-op 0 copy'); picker_open()
        missing.unlink()
        dev('ui-click id=sftp-target-local')
        wait_state(dev, 'sftp', lambda raw: ':' + missing.name + ':fail:' in raw)
        if (Path.home() / missing.name).exists():
            raise RuntimeError('Missing-source Local continuation created a destination')
        with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
            results = db.execute("SELECT result FROM logs WHERE proto='SFTP/Transfer' ORDER BY id").fetchall()
        if results != [('ok',), ('error',)]:
            raise RuntimeError('Picker cancellation or connection retries produced spurious task logs')
        return {'native_picker_local_ssh_options_and_source_exclusion': 'passed',
                'escape_close_and_connect_cancel_create_no_tasks': 'passed',
                'real_ssh_connection_resumes_original_file_exactly_once': 'passed',
                'local_continuation_missing_source_creates_no_destination': 'passed',
                'platform_variant': 'macOS native equivalent; prototype SM-54 is Android reference'}
    if n == 55:
        import hashlib
        import sqlite3
        dev('sftp-op 1 copy')
        dev('sftp-op 1 copy')
        if 'xers=1[' not in dev('sftp'):
            raise RuntimeError('A running SFTP upload accepted duplicate source/destination work')
        target = json.loads(dev('state'))['tabs'][1]['id']
        dev('tab-sel 0')  # Remove SftpView from the window while real SFTP runs.
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            state = dev('sftp')
            if ':fail:' in state or ':cancel:' in state:
                raise RuntimeError('Hidden SFTP transfer did not complete: ' + state)
            if ':done:' in state:
                break
            time.sleep(.2)
        else:
            raise RuntimeError('Hidden SFTP transfer timed out')
        def digest(path):
            with path.open('rb') as file:
                return hashlib.sha256(file.read()).hexdigest()
        if digest(data / 'left/payload.bin') != digest(data / 'right/payload.bin'):
            raise RuntimeError('SFTP payload checksum differs')
        notifications = json.loads(dev('notifs'))
        index = next(i for i, item in enumerate(notifications)
                     if item['target'] == target and 'payload.bin' in item['title'])
        dev('notif-jump ' + str(index))
        if json.loads(dev('state'))['sel'] != 1:
            raise RuntimeError('A hidden SFTP notification did not return to its source tab')
        with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
            rows = db.execute("SELECT result,reason FROM logs WHERE proto='SFTP/Transfer' AND host LIKE 'payload.bin %'").fetchall()
        if len(rows) != 1 or rows[0][0] != 'ok' or 'payload.bin' not in rows[0][1]:
            raise RuntimeError('A completed upload did not produce exactly one per-task result log')
        cancel_source = data / 'left/cancel.bin'
        with cancel_source.open('wb') as file:
            file.truncate(32 * 1024 * 1024)
        cancel_target = data / 'right/cancel.bin'
        cancel_target.write_bytes(b'keep existing remote destination\n')
        dev('sftp-cd 1 ' + str(data / 'left'))
        dev('sftp-filter 1 cancel.bin')
        wait_state(dev, 'sftp', lambda raw: 'shown=1' in raw.split('pane1:')[1].split('xers=')[0])
        dev('sftp-sel 1 0')
        dev('sftp-op 1 copy')
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'sftp-conflict' for d in json.loads(raw)))
        dev('dialog-press 覆盖')
        state = wait_state(dev, 'sftp', lambda raw: ':cancel.bin:run:' in raw)
        identifier = re.search(r'(\d+):cancel.bin:run:', state)[1]
        def transferred_before_cancel(raw):
            match=re.search(identifier+r':cancel.bin:run:(\d+)/(\d+)',raw)
            return bool(match and int(match[2])>0 and int(match[1])>=int(match[2])*.03)
        wait_state(dev,'sftp',transferred_before_cancel,timeout=30)
        dev('sftp-xfer ' + identifier)
        wait_state(dev, 'sftp', lambda raw: ':cancel.bin:cancel:' in raw)
        if cancel_target.read_bytes() != b'keep existing remote destination\n':
            raise RuntimeError('Cancelled upload overwrote the previous destination')
        with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
            rows = db.execute("SELECT result FROM logs WHERE proto='SFTP/Transfer' AND host LIKE 'cancel.bin %'").fetchall()
        if rows != [('cancelled',)]:
            raise RuntimeError('Cancelled upload did not produce exactly one cancelled log')
        return {'unmounted_sftp_target_and_payload_checksum': 'passed',
                'running_upload_duplicate_requests_rejected': 'passed',
                'upload_success_cancel_logs_and_preserved_destination': 'passed'}
    if n == 56:
        import sqlite3
        bars = json.loads(dev('ui-info class=TransferProgressView'))
        if not bars or bars[0]['trackWidth'] < 300 or bars[0]['fraction'] != 1 or abs(bars[0]['filledWidth'] - bars[0]['trackWidth']) > 1:
            raise RuntimeError('Completed transfer progress does not fill the actual track: ' + json.dumps(bars))
        source = data / 'left/intent.txt'
        destination = data / 'right/intent.txt'
        other = data / 'other'
        other.mkdir()
        source.write_bytes(b'original destination binding\n')
        destination.write_bytes(b'keep until confirmed\n')

        def select_source(name):
            dev('sftp-filter 0 ' + name)
            wait_state(dev, 'sftp', lambda raw: 'shown=1' in raw.split('pane1:')[0])
            dev('sftp-sel 0 0')

        def wait_conflict():
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'sftp-conflict' for d in json.loads(raw)))

        dev('sftp-cd 0 ' + str(data / 'left'))
        dev('sftp-cd 1 ' + str(data / 'right'))
        select_source('intent.txt')
        baseline = int(re.search(r'xers=(\d+)\[', dev('sftp'))[1])
        dev('sftp-op 0 copy')
        wait_conflict()
        dev('sftp-op 0 copy')
        if int(re.search(r'xers=(\d+)\[', dev('sftp'))[1]) != baseline:
            raise RuntimeError('A conflict-pending duplicate started another task')
        dev('sftp-cd 1 ' + str(other))
        dev('dialog-press 覆盖')
        wait_state(dev, 'sftp', lambda raw: ':intent.txt:done:' in raw)
        if destination.read_bytes() != source.read_bytes() or (other / 'intent.txt').exists():
            raise RuntimeError('Conflict confirmation wrote to the later pane directory')
        if int(re.search(r'xers=(\d+)\[', dev('sftp'))[1]) != baseline + 1:
            raise RuntimeError('A pending duplicate survived confirmation')
        # Cancelling a prompt must release its reservation, including when its
        # original filesystem is replaced and would drop the stat callback.
        dev('sftp-cd 1 ' + str(data / 'right'))
        dev('sftp-op 0 copy')
        wait_conflict()
        dev('sftp-pick 1 local')
        wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'sftp-conflict' for d in json.loads(raw)))
        dev('sftp-cd 1 ' + str(data / 'right'))
        dev('sftp-op 0 copy')
        wait_conflict()
        dev('dialog-press 取消传输')
        wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'sftp-conflict' for d in json.loads(raw)))
        dev('sftp-op 0 copy')
        wait_conflict()
        dev('dialog-press 跳过')
        wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'sftp-conflict' for d in json.loads(raw)))
        # Fail after list selection, then retry after navigating the target.
        retry = data / 'left/retry-tree'
        retry.mkdir(); (retry / 'nested.txt').write_bytes(b'recursive retry\n')
        dev('sftp-cd 0 ' + str(data / 'left'))
        select_source('retry-tree')
        (retry / 'nested.txt').unlink(); retry.rmdir()
        dev('sftp-op 0 copy')
        state = wait_state(dev, 'sftp', lambda raw: ':retry-tree:fail:' in raw)
        identifier = re.search(r'(\d+):retry-tree:fail:', state)[1]
        retry.mkdir(); (retry / 'nested.txt').write_bytes(b'recursive retry\n')
        dev('sftp-cd 1 ' + str(other))
        dev('sftp-xfer ' + identifier)
        wait_state(dev, 'sftp', lambda raw: ':retry-tree:done:' in raw)
        if (data / 'right/retry-tree/nested.txt').read_bytes() != b'recursive retry\n' or (other / 'retry-tree').exists():
            raise RuntimeError('Retry lost the original destination or recursive directory metadata')
        with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
            intent_logs = db.execute("SELECT result FROM logs WHERE proto='SFTP/Transfer' AND host LIKE 'intent.txt %' ORDER BY id").fetchall()
            retry_logs = db.execute("SELECT result FROM logs WHERE proto='SFTP/Transfer' AND host LIKE 'retry-tree %' ORDER BY id").fetchall()
        if intent_logs != [('ok',), ('skipped',)] or retry_logs != [('error',), ('ok',)]:
            raise RuntimeError('Transfer logs lost skip/failure/retry results or recorded duplicate/prompt-cancel requests')
        return {'pending_conflict_duplicate_and_original_directory_binding': 'passed',
                'connection_change_cancels_pending_and_releases_claim': 'passed',
                'retry_keeps_original_directory_and_directory_metadata': 'passed',
                'local_success_skip_failure_retry_logs_without_pending_duplicates': 'passed',
                'completed_progress_fills_actual_track': 'passed'}
    if n == 22:
        import sqlite3
        dev('newtab')
        wait_state(dev, 'state', lambda raw: json.loads(raw)['tabs'][-1]['running'])
        dev('mkobj host|name=wipe-fixture|address=127.0.0.1|proto=ssh')
        dev('mkobj key|name=wipe-fixture-key')
        dev('mkobj snippet|title=wipe-fixture-snippet|body=printf fixture')
        dev('sync-scope hosts off')
        dev('sync-scope keys off')
        dev('sync-scope snippets off')
        dev('tab-sel 1')
        dev('sftp-pick 0 local')
        wait_state(dev, 'sftp', lambda raw: 'pane0: state=browse' in raw)
        with sqlite3.connect(data / 'vault.db') as db:
            db.executescript("INSERT INTO history(cmd) VALUES('wipe-fixture');"
                "INSERT INTO logs(user) VALUES('wipe-fixture');"
                "CREATE TRIGGER deny_capture_wipe BEFORE DELETE ON logs "
                "BEGIN SELECT RAISE(ABORT,'fixture denies wipe'); END;")

        def counts():
            with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
                return [db.execute('SELECT count(*) FROM ' + table).fetchone()[0]
                        for table in ('objects', 'logs', 'history', 'sync_conflicts')]

        before = counts()
        tabs = len(json.loads(dev('state'))['tabs'])
        dev('sync-auth logout|||||||wipe')
        if 'ok=0' not in dev('sync-auth-result'):
            raise RuntimeError('A failed wipe was reported as successful logout')
        if counts() != before or len(json.loads(dev('state'))['tabs']) != tabs:
            raise RuntimeError('A failed wipe changed data or closed the sessions')
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute('DROP TRIGGER deny_capture_wipe')
        dev('sync-auth logout|||||||wipe')
        if 'ok=1' not in dev('sync-auth-result'):
            raise RuntimeError('Full local wipe failed')
        wait_state(dev, 'state', lambda raw: len(json.loads(raw)['tabs']) == 2
                   and not any(t['running'] for t in json.loads(raw)['tabs']))
        if counts() != [0, 0, 0, 0]:
            raise RuntimeError('Full wipe retained disabled scopes, logs or history')
        state = dev('sftp')
        if 'pane0: state=select' not in state or 'pane1: state=select' not in state:
            raise RuntimeError('Wipe retained a connected SFTP pane')
        return {'local_full_wipe_disabled_scopes_and_sessions': 'passed',
                'wipe_failure_rolls_back_and_preserves_sessions': 'passed',
                'scope': 'isolated signed-out local path; account service is not exercised'}
    if n == 13:
        from fixtures import command
        import sqlite3
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute("CREATE TRIGGER deny_capture_trust BEFORE INSERT ON objects WHEN NEW.type='known' BEGIN SELECT RAISE(ABORT,'capture denied'); END")
        dev('dialog-press 信任并继续')
        wait_state(dev, 'toast-state', lambda raw: any(s['kind'] == 'err' and '指纹保存失败' in s['body'] for s in json.loads(raw)))
        wait_state(dev, 'state', lambda raw: not json.loads(raw)['tabs'][-1]['running'])
        dev('select-sidebar 4')
        if any(r['host'] == '127.0.0.1' and r['port'] == variables['ssh_port'] for r in json.loads(dev('known-state'))):
            raise RuntimeError('Failed trust write created a durable Known Host record')
        failure_capture = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-13-trust-write-error.png'
        dev('snapshot-ui ' + str(failure_capture))
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute('DROP TRIGGER deny_capture_trust')
        dev('connect ' + variables['ssh_host'])
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'tofu' for d in json.loads(raw)))
        dev('dialog-press 信任并继续')
        wait_state(dev, 'toast-state', lambda raw: any(s['body'] == '指纹已保存到 Known Hosts' for s in json.loads(raw)))
        wait_state(dev, 'gridinfo', lambda raw: bool(re.search(r'nonblank=[1-9]', raw)))
        dev('select-sidebar 4')
        records = json.loads(dev('known-state'))
        known = next(row['id'] for row in records
                     if row['host'] == '127.0.0.1' and row['port'] == variables['ssh_port'])
        replacement = data / 'previous-host-key'
        command(['/usr/bin/ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', replacement])
        previous_key = Path(str(replacement) + '.pub').read_text().split()[1]
        previous_fp = command(['/usr/bin/ssh-keygen', '-lf', str(replacement) + '.pub']).split()[1]
        dev(f'setfield {known}|key={previous_key}')
        dev(f'setfield {known}|fingerprint={previous_fp}')
        dev(f"setfield {known}|line=[127.0.0.1]:{variables['ssh_port']} ssh-ed25519 {previous_key}")
        exported = data / 'known-verification'

        def known_text():
            dev('known-export ' + str(exported))
            return exported.read_text()

        before = known_text()
        results = {'first_trust': 'passed'}
        for action in ('disconnect', 'escape', 'close', 'return'):
            dev('connect ' + variables['ssh_host'])
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'hk-changed' for d in json.loads(raw)))
            if action == 'disconnect':
                dev('dialog-press 断开')
            elif action == 'close':
                dev('dialog-press modal-close')
            else:
                dev('postkey ' + action)
            wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'hk-changed' for d in json.loads(raw)))
            if known_text() != before:
                raise RuntimeError('Changed host key was persisted after ' + action)
            results[action] = 'passed'
        dev('connect ' + variables['ssh_host'])
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'hk-changed' for d in json.loads(raw)))
        dev('dialog-press 仍然连接')
        wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'hk-changed' for d in json.loads(raw)))
        after = known_text()
        if variables['ssh_server'].public.split()[1] not in after or after == before:
            raise RuntimeError('Explicit trust did not persist the actual fixture host key')
        results['explicit_continue'] = 'passed'
        return {'hostkey_changed': results,
                'trust_write_failure_cancels_handshake_and_reprompts': 'passed',
                'trust_success_feedback_follows_actual_persistence': 'passed',
                'trust_write_error_capture': '.shots/ui-fixes-macos/macos/SM-13-trust-write-error.png'}
    if n == 135:
        source = data / 'left/notes.md'
        expected = b'Harbor capture fixture\n'
        if source.read_bytes() != expected:
            raise RuntimeError('Deferred deletion changed the file before Undo expired')
        dev('ui-click id=toast-action')
        wait_state(dev, 'sftp-entries 0', lambda raw: sftp_file_visible(json.loads(raw), source))
        time.sleep(9.2)
        if source.read_bytes() != expected:
            raise RuntimeError('Undo did not preserve the original file past the deletion deadline')
        return {'undo_preserves_file_past_deadline': 'passed'}
    if n == 43:
        import sqlite3
        dev('dialog-fill snip-title Capture ownership regression')
        dev('dialog-fill snip-body printf ownership-check')
        dev('dialog-press 保存')
        wait_state(dev, 'snip-state', lambda raw: any(
            row['title'] == 'Capture ownership regression' for row in json.loads(raw)))
        snippet = next(row['id'] for row in json.loads(dev('snip-state'))
                       if row['title'] == 'Capture ownership regression')

        def stored():
            with sqlite3.connect('file:' + str(data / 'vault.db') + '?mode=ro', uri=True) as db:
                row = db.execute('SELECT data FROM objects WHERE id=?', (snippet,)).fetchone()
                return json.loads(row[0])

        dev('ui-click id=snip-edit-' + snippet)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'snip-edit' for d in json.loads(raw)))
        for _ in range(3):
            dev('snip-mode snips')  # Reload the page while the real editor is open.
        dev('dialog-fill snip-title Edited after reload')
        dev('dialog-fill snip-body printf edited-after-reload')
        dev('dialog-fill snip-run 1')
        dev('dialog-press 保存')
        wait_state(dev, 'snip-state', lambda raw: any(
            row['title'] == 'Edited after reload' for row in json.loads(raw)))
        saved = stored()
        if (saved['title'], saved['body'], saved['scope'], saved['run']) != (
                'Edited after reload', 'printf edited-after-reload', 'global', True):
            raise RuntimeError('Snippet fields were not preserved across editor reloads')
        dev('ui-click id=snip-edit-' + snippet)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'snip-edit' for d in json.loads(raw)))
        dev('snip-mode snips')
        dev('dialog-fill snip-title Must not be saved')
        dev('dialog-press 取消')
        if stored() != saved:
            raise RuntimeError('Cancelling the Snippet editor changed the stored record')
        dev('ui-click id=snip-edit-' + snippet)
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'snip-edit' for d in json.loads(raw)))
        dev('dialog-fill snip-title Retained rejected draft')
        dev('dialog-fill snip-body printf retained-draft')
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute("CREATE TRIGGER deny_snippet_update BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        try:
            dev('dialog-press 保存')
            wait_state(dev, 'ui-info class=NSTextField', lambda raw: any(
                '保存代码片段失败' in row.get('text', '') for row in json.loads(raw)))
            if stored() != saved or json.loads(dev('ui-info id=snip-title'))[0]['text'] != 'Retained rejected draft':
                raise RuntimeError('Rejected snippet save changed the object or discarded the draft')
            body_info=json.loads(dev('ui-info id=snip-body'))[0]
            used=list(map(float,re.findall(r'-?\d+(?:\.\d+)?',body_info['textUsedBounds'])))
            if body_info['text']!='printf retained-draft' or body_info['documentWidth']<300 or used[2]<100 or used[3]<10:
                raise RuntimeError('Retained snippet body is not laid out visibly: '+str(body_info))
            dev('snapshot-ui ' + str(Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-43-rejected-save-draft.png'))
        finally:
            with sqlite3.connect(data / 'vault.db') as db: db.execute('DROP TRIGGER deny_snippet_update')
        dev('dialog-press 保存')
        wait_state(dev, 'snip-state', lambda raw: any(row['title'] == 'Retained rejected draft' for row in json.loads(raw)))
        if stored()['body'] != 'printf retained-draft': raise RuntimeError('Snippet retry lost the draft body')
        return {'snippet_reload_save_and_cancel': 'passed', 'snippet_rejected_save_retains_editor_and_retries': 'passed'}
    if n == 109:
        from fixtures import command
        import sqlite3
        dev('ui-panel-cancel')
        wait_state(dev, 'ui-windows', lambda raw: not any(
            w.get('visible') and w.get('class') == 'NSOpenPanel' for w in json.loads(raw)))
        before = json.loads(dev('kc-list'))
        fixtures = []
        for name, passphrase in (('plain-key', ''), ('encrypted-key', 'capture-only-passphrase')):
            path = data / name
            command(['/usr/bin/ssh-keygen', '-q', '-t', 'ed25519', '-N', passphrase, '-f', path])
            fixtures.append(path)
            dev('kc-import-prompt ' + str(path))
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kimport' for d in json.loads(raw)))
            dev('dialog-press 取消')
            wait_state(dev, 'dialogs', lambda raw: not any(d['kind'] == 'kimport' for d in json.loads(raw)))
            wait_state(dev, 'ui-windows', lambda raw: not any(
                w.get('visible') and w.get('sheet') for w in json.loads(raw)))
            if json.loads(dev('kc-list')) != before:
                raise RuntimeError('Cancelling a private-key import created a Vault record')
        bad = data / 'invalid-key'
        bad.write_text('not a private key')
        dev('kc-import-prompt ' + str(bad))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kimport' for d in json.loads(raw)))
        dev('dialog-press 导入')
        wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
        wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'err' and '无法识别或读取私钥文件' in row['body'] for row in json.loads(raw)))
        if json.loads(dev('kc-list')) != before: raise RuntimeError('Invalid private file created a key')
        wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        with sqlite3.connect(data / 'vault.db') as db:
            db.execute("CREATE TRIGGER deny_import_secret BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'private denied'); END")
        try:
            dev('kc-import-prompt ' + str(fixtures[0]))
            wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kimport' for d in json.loads(raw)))
            dev('dialog-press 导入')
            wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
            if json.loads(dev('kc-list')) != before: raise RuntimeError('Rejected imported private key left a partial object')
            wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'err' and '密钥未保存' in row['body'] for row in json.loads(raw)))
            out = Path(__file__).resolve().parents[2] / '.shots/ui-fixes-macos/macos/SM-109-save-error.png'
            dev('snapshot-ui ' + str(out))
        finally:
            with sqlite3.connect(data / 'vault.db') as db: db.execute('DROP TRIGGER deny_import_secret')
        wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        dev('kc-import-prompt ' + str(fixtures[0]))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kimport' for d in json.loads(raw)))
        dev('dialog-press 导入')
        wait_state(dev, 'kc-list', lambda raw: len(json.loads(raw)) == len(before) + 1)
        saved = json.loads(dev('kc-list'))[-1]
        wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'ok' and saved['name'] in row['body'] and row['ttl'] == 6 for row in json.loads(raw)))
        wait_state(dev, 'ui-windows', lambda raw: not any(w['sheet'] for w in json.loads(raw)))
        dev('kc-import-prompt ' + str(fixtures[1]))
        wait_state(dev, 'dialogs', lambda raw: any(d['kind'] == 'kimport' for d in json.loads(raw)))
        dev('dialog-fill kimp-pass capture-only-passphrase')
        dev('dialog-press 导入')
        keys = json.loads(wait_state(dev, 'kc-list', lambda raw: len(json.loads(raw)) == len(before) + 2))
        wait_state(dev, 'toast-state', lambda raw: any(row['kind'] == 'ok' and '源口令不会保存' in row['body'] for row in json.loads(raw)))
        for key in keys:
            if int(re.findall(r'\d+', dev('chksecret ' + key['id'] + '|private'))[-1]) <= 0:
                raise RuntimeError('Private import succeeded without persisted private material')
            if not re.search(r'\blen=0$', dev('chksecret ' + key['id'] + '|passphrase')):
                raise RuntimeError('Imported source passphrase was cached')
        dev('snapshot-ui ' + str(out.with_name('SM-109-imported.png')))
        return {'private_key_cancel_plain_and_encrypted': 'passed',
                'explicit_empty_passphrase_import': 'passed',
                'private_import_invalid_file_and_atomic_persistence_failure': 'passed',
                'plain_and_encrypted_import_committed_6s_receipts_without_source_passphrase_cache': 'passed'}
    if n == 50:
        dev('dialog-fill sftp-filterfield-0 z-other')
        wait_state(dev, 'sftp', lambda raw: "filter='z-other'" in raw and 'shown=1' in raw.split('pane1:')[0])
        dev('click sftp-filter-0')
        wait_state(dev, 'sftp', lambda raw: "filter=''" in raw and 'shown=2' in raw.split('pane1:')[0])
        return {'filter_button_and_live_editing': 'passed'}
    return {}


LINUX = {
    2: (),
    4: ("--host-view=grid",),
    5: ("--host-view=list",),
    6: (f"--filter={NO_MATCH}",),
    16: ("--open-local",),
    17: ("--open-local=printf 'Analyzing repository...\\n'; sleep 10",),
    22: ("--open-local=exit",),
    38: ("--section=keys",),
    40: ("--section=fwd",),
    42: ("--section=snippets",),
    45: ("--section=logs",),
    62: ("--section=appearance",),
    63: ("--section=appearance", "--theme=light"),
    64: ("--open-local", "--theme=ubuntu"),
    65: ("--open-local", "--theme=solarized"),
}

LINUX_ACTIONS = {
    11: ("dev-ui='hostform'",),
    67: ("dev-ui='palette'",),
    69: ("dev-ui='notifpost|Task completed|128 tests passed'", "dev-ui='notif'"),
    70: ("dev-ui='notif'",),
}
