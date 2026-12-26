"""Monitor evidence from real PTY bytes and native controls; no hit injection."""
import datetime
import json
import re
from pathlib import Path
import shlex
import subprocess
import time


def wait_foreground_notice(dev, count, samples, timeout=10):
    """Keep the real foreground precondition during the asynchronous PTY task."""
    deadline=time.monotonic()+timeout
    while time.monotonic()<deadline:
        dev('activate')
        focus=json.loads(dev('ui-focus-info'))
        samples.append(focus)
        if not focus.get('appActive') or not focus.get('keyWindow'):
            raise RuntimeError('Actual foreground/key condition was lost during the task')
        if len(json.loads(dev('notifs')))>count:return
        time.sleep(.08)
    raise RuntimeError('Foreground task did not produce its actual notification')


def open_watch(dev):
    """Right-click the selected terminal and choose Harbor's custom menu item."""
    from native import wait_state
    state_data = json.loads(dev('state'))
    selected = state_data.get('sel', -1)
    tabs = state_data.get('tabs', [])
    if selected < 0 or selected >= len(tabs):
        raise RuntimeError('No selected terminal tab for watch menu')
    tab_id = tabs[selected]['id']
    rows = json.loads(dev('ui-info id=tab-' + tab_id))
    if len(rows) != 1:
        raise RuntimeError('Selected terminal tab is not visible')
    frame = [float(x) for x in re.findall(r'-?\d+(?:\.\d+)?', rows[0]['frame'])]
    if len(frame) != 4 or frame[2] <= 0 or frame[3] <= 0:
        raise RuntimeError('Selected terminal tab has no usable frame')
    x, y, width, height = frame
    for phase in ('right-down', 'right-up'):
        dev(f"ui-pointer-phase {phase} {rows[0]['window']} {x + width / 2} {y + height / 2}")

    def matches(raw):
        return [row for row in json.loads(raw) if row.get('text') == '会话监控' and row.get('enabled')]

    menu = wait_state(dev, 'ui-info class=VMenuItem', lambda raw: len(matches(raw)) == 1)
    dev('ui-click id=' + matches(menu)[0]['id'])
    wait_state(dev, 'dialogs', lambda raw: any(row['kind'] == 'watch' for row in json.loads(raw)))


def verify_watch_capture(n, dev):
    """Check the photographed Local sheet before optional behavioral tests mutate it."""
    kinds = [row['kind'] for row in json.loads(dev('dialogs'))]
    expected = ['watch'] if n == 23 else ['watch', 'watch-rule-tester']
    editors = json.loads(dev('ui-info id=watch-rule-test-text'))
    if kinds != expected or len(editors) != int(n == 24) or json.loads(dev('ui-info id=watch-rules')):
        raise RuntimeError('Unexpected watch dialog stack, rule editor or advanced section')
    state = json.loads(dev('watch-state'))
    if (state.get('ssh') is not False or state.get('defaultLocal') is not False or
            state.get('enabled') is not False or state.get('signals') != (1 | 2 | 4 | 16 | 32)):
        raise RuntimeError('Expected default Local watch policy and signals')
    checks = {'surface': 'watch' if n == 23 else 'watch-with-rule-editor', 'default_local': state['defaultLocal']}
    for key, control, expected_on in [('enabled', 'enabled', False), ('focus_dnd', 'focus-dnd', True),
                                      ('eof', 'signal-1', True), ('ai', 'signal-4', True),
                                      ('osc133', 'signal-2', True), ('idle', 'signal-8', False),
                                      ('input', 'signal-32', True), ('terminal_notify', 'signal-16', True)]:
        rows = json.loads(dev('ui-info id=watch-' + control))
        if len(rows) != 1 or rows[0].get('on') is not expected_on:
            raise RuntimeError('Unexpected watch control: ' + control)
        checks[key] = rows[0]['on']
    return checks


def set_watch_control(dev, identifier, on):
    from native import wait_state
    selector = 'ui-info id=' + identifier
    if json.loads(dev(selector))[0]['on'] != on:
        dev('ui-click id=' + identifier)
        wait_state(dev, selector, lambda raw: json.loads(raw)[0]['on'] == on)


def expand_watch_settings(dev):
    from native import wait_state
    dev('ui-click id=watch-advanced-toggle')
    wait_state(dev, 'ui-info id=watch-rules', lambda raw: bool(json.loads(raw)))


def verify_watch(n, dev, data):
    from native import wait_state
    root=Path(__file__).resolve().parents[2];out=root/'.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    info=lambda selector:json.loads(dev('ui-info '+selector))
    state=lambda:json.loads(dev('watch-state'))
    notes=lambda:json.loads(dev('notifs'))
    evidence={'scene':n,'scope':'actual PTY output, native controls and real Core signals','samples':[]}
    def save():
        (out/f'MAC-WATCH-{n}-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    def sample(name):
        dev('activate');wait_state(dev,'state',lambda raw:json.loads(raw)['appActive'])
        dev('ui-layout');path=out/f'MAC-WATCH-{n}-{name}.png';dev('snapshot-ui '+str(path))
        item={'name':name,'path':str(path.relative_to(root)),'watch':state(),'notifications':notes(),
              'system_calls':dev('sysnotifs'),'focus':json.loads(dev('ui-focus-info')),
              'windows':json.loads(dev('ui-windows')),'policy':info('id=watch-default-policy'),
              'editors':info('id=watch-rules')+info('id=watch-rule-test-text'),'status':info('id=terminal-status-watch'),'test_result':info('id=watch-rule-test-result'),'rules_error':info('id=watch-rules-error')}
        evidence['samples'].append(item);save();return item
    def emit(command):dev('type '+command+r'\n')
    def wait_dialog(kind):wait_state(dev,'dialogs',lambda raw:any(row['kind']==kind for row in json.loads(raw)))
    def close_dialog():
        dev('postkey escape');time.sleep(.15)
    def close_all():
        while json.loads(dev('dialogs')):close_dialog()
        wait_state(dev,'ui-windows',lambda raw:not any(row['visible'] and row['sheet'] for row in json.loads(raw)))
    def clear():
        if not info('id=notification-panel'):dev('ui-click id=bell')
        dev('ui-click id=notif-clear')
        if info('id=notification-panel'):dev('ui-click id=bell')
        wait_state(dev,'notifs',lambda raw:not json.loads(raw))
    def show_notice(name):
        if not info('id=notification-panel'):dev('ui-click id=bell')
        result=sample(name);dev('ui-click id=bell');return result
    def terminal_notice(title,body):
        focus()
        count=len(notes());emit('printf '+shlex.quote(r'\033]777;notify;'+title+';'+body+r'\007'))
        wait_foreground_notice(dev,count,evidence.setdefault('foreground_samples',[]))
    def set_control(identifier, on):
        set_watch_control(dev, identifier, on)
    def focus():
        # NSApp.activate can race LaunchServices or sheet dismissal. Bring this
        # exact bundle forward through the desktop session, then require real
        # active/key state rather than using the devForceFocused override.
        expected=json.loads(dev('state'))
        for attempt in range(16):
            dev('activate')
            actual=json.loads(dev('ui-focus-info'))
            if actual.get('keyWindow') and actual.get('appActive'):return
            if attempt==2:
                bundle=Path(expected['bundlePath'])
                if bundle.suffix!='.app' or not bundle.is_dir():raise RuntimeError('Cannot activate captured app bundle')
                subprocess.run(['/usr/bin/open','-a',str(bundle)],check=True,timeout=10)
            time.sleep(.3)
        raise RuntimeError('Captured app did not become active/key: '+dev('ui-focus-info'))
    def osc_task(command):
        focus()
        count=len(notes())
        # Exercise coalesced B/echo/C output as well as ordinary shell events.
        # The Core must preserve stream order without artificial inter-write
        # delays; %s keeps the echoed command out of printf's escape syntax.
        begin=r"\033]133;A\007\033]133;B\007"
        run=r"\033]133;C\007"
        finish=r''' ; hb_watch_exit=$?; printf '\033]133;D;%s\007' "$hb_watch_exit"'''
        emit("printf '%b%s%b' "+shlex.quote(begin)+' '+shlex.quote(command)+' '+
             shlex.quote(run)+'; '+command+finish)
        wait_foreground_notice(dev,count,evidence.setdefault('foreground_samples',[]))
    dev('force-focus auto')
    if n==17:
        # Start another actual Local PTY, preserving the main running-task PNG.
        dev('newtab');wait_state(dev,'state',lambda raw:json.loads(raw)['tabs'][-1].get('running'))
        initial=state();evidence['new_session_defaults']=initial
        if initial['enabled'] or not initial['defaultSSH'] or initial['defaultLocal'] or initial['signals'] != (1 | 2 | 4 | 16 | 32):
            raise RuntimeError('Built-in real Local/SSH/idle defaults changed: '+str(initial))
        open_watch(dev);sample('defaults-local-off')
        set_control('watch-enabled',True)
        for bit in (1,2,4,16,32):set_control('watch-signal-'+str(bit),False)
        set_control('watch-signal-8',True);close_all();clear()
        dev('set watch_dnd 00:00-00:00');dev('setbool watch_focus_dnd 1')
        focus();calls=dev('sysnotifs')
        emit(r'''for hb_watch_i in {1..12}; do printf 'working %s\n' "$hb_watch_i"; sleep 1; done; printf '$ ' ''')
        wait_state(dev,'notifs',lambda raw:bool(json.loads(raw)),timeout=22)
        item=notes()[0]
        status=info('id=terminal-status-watch')[0]['text']
        if '空闲兜底' not in status or 'EOF' in status or 'OSC133' in status:raise RuntimeError('Status bar invents disabled watch signals: '+status)
        if item['kind']!='pending' or '低置信度' not in item['body'] or '可以进行下一步' in item['body']:
            raise RuntimeError('Actual idle signal claimed definite success: '+str(item))
        if dev('sysnotifs')!=calls:raise RuntimeError('Focused idle task bypassed DND')
        show_notice('actual-idle-low-confidence')
        # EOF is an actual shell exit, not a fabricated WatchRoute event.
        open_watch(dev);set_control('watch-signal-8',False);set_control('watch-signal-1',True);close_all();clear()
        emit('exit 7');wait_state(dev,'notifs',lambda raw:bool(json.loads(raw)))
        if notes()[0]['kind']!='err' or 'exit 7' not in notes()[0]['body']:raise RuntimeError('Actual EOF exit status was lost')
        show_notice('actual-eof-failure')
    elif n in (18,20):
        close_all();clear();dev('set watch_dnd 00:00-00:00');dev('setbool watch_focus_dnd 1')
        command='sleep 5.3' if n==18 else "sh -c 'sleep 5.3; exit 1'"
        focus()
        calls=dev('sysnotifs');evidence['before_osc']={'focus':json.loads(dev('ui-focus-info')),'system_calls':calls};save()
        osc_task(command);item=notes()[0]
        evidence['after_osc']={'focus':json.loads(dev('ui-focus-info')),'system_calls':dev('sysnotifs'),'notice':item};save()
        if any(part not in item['body'] for part in (command,'OSC 133','exit '+('0' if n==18 else '1'),'耗时')):
            raise RuntimeError('Actual command/signal/exit/duration missing from notice: '+str(item))
        if dev('sysnotifs')!=calls:raise RuntimeError('Focused task bypassed real focus DND')
        show_notice('actual-osc-success' if n==18 else 'actual-osc-failure')
        if n==18:
            clear();terminal_notice('First hit','first native PTY event');time.sleep(2.5)
            terminal_notice('Second hit','second native PTY event');time.sleep(2)
            if state()['badge']!='pending':raise RuntimeError('Older same-color timer cleared the newer hit early')
            sample('newer-badge-survives-old-timeout')
            wait_state(dev,'watch-state',lambda raw:json.loads(raw)['badge']=='',timeout=4)
            sample('latest-badge-expires')
            # Real background delivery is suppressed by the configured quiet hours.
            hour=datetime.datetime.now().hour
            dev(f'set watch_dnd {(hour-1)%24:02}:00-{(hour+1)%24:02}:00')
            calls=dev('sysnotifs');count=len(notes());target=json.loads(dev('state'))['sel']
            emit(r"sleep .5; printf '\033]777;notify;Quiet fixture;background event\007'");dev('tab-sel 0')
            wait_state(dev,'notifs',lambda raw:len(json.loads(raw))>count)
            if dev('sysnotifs')!=calls:raise RuntimeError('Background terminal event bypassed quiet hours')
            dev('tab-sel '+str(target));show_notice('background-quiet-hours')
            dev('set watch_dnd 00:00-00:00');open_watch(dev);expand_watch_settings(dev);set_control('watch-host-only',True);close_all();clear()
            terminal_notice('PRIVATE_TITLE','PRIVATE_OUTPUT');item=notes()[0]
            if 'PRIVATE_' in item['title']+item['body']:raise RuntimeError('Host-only privacy leaked terminal metadata')
            show_notice('host-only-private-notice')
    elif n==23:
        evidence['prototype']=prototype_references(root/'.shots/ui-fixes-macos/proto')
        close_all();open_watch(dev);expand_watch_settings(dev);initial=state();sample('current-default-policy')
        if not info('id=watch-default-policy') or initial['enabled']:raise RuntimeError('Local default explanation or off state missing')
        set_control('watch-enabled',True);sample('current-session-enabled')
        if state()['defaultLocal']:raise RuntimeError('Current-session switch changed the new Local default')
        close_all();dev('newtab');wait_state(dev,'state',lambda raw:json.loads(raw)['tabs'][-1].get('running'))
        if state()['enabled']:raise RuntimeError('A per-session toggle leaked to the next Local session')
        sample('next-local-remains-off')
    elif n==24:
        close_all();open_watch(dev);expand_watch_settings(dev)
        def edit_rules(text):
            dev('dialog-fill watch-rules '+text);dev('ui-focus id=watch-rules')
            window=json.loads(dev('ui-focus-info'))['window'];dev('postkey space --window '+str(window));time.sleep(.1)
        before=state()['globalRules'];edit_rules('invalid: [')
        if state()['globalRules']!=before or not info('id=watch-rules-error') or '未保存' not in info('id=watch-rules-error')[0]['text']:
            raise RuntimeError('Invalid regex changed saved rules or hid validation')
        sample('invalid-rule-not-saved');edit_rules('fixture: ^HARBOR_WATCH_DONE$')
        if not any('HARBOR_WATCH_DONE' in rule for rule in state()['globalRules']):raise RuntimeError('Valid native rule edit was not saved')
        sample('valid-rule-saved');dev('ui-click id=watch-rule-tester');wait_dialog('watch-rule-tester')
        for name,text,expected in [('rule-match','HARBOR_WATCH_DONE','fixture'),('rule-miss','ordinary output','未命中'),('preset-failure','=== 2 failed in 0.3s ===','err')]:
            dev('dialog-fill watch-rule-test-text '+text);dev('ui-click id=watch-rule-test-run')
            wait_state(dev,'ui-info id=watch-rule-test-result',lambda raw:bool(json.loads(raw)) and expected in json.loads(raw)[0]['text'])
            editor=info('id=watch-rule-test-text')[0]
            document=list(map(float,re.findall(r'-?\d+(?:\.\d+)?',editor['documentSize'])))
            visible=list(map(float,re.findall(r'-?\d+(?:\.\d+)?',editor['visibleRect'])))
            if editor['text']!=text or document[0]<400 or abs(document[0]-visible[2])>1 or abs(visible[0])>1:
                raise RuntimeError('Actual rule sample is not in the visible fitted text document: '+str(editor))
            sample(name)
        close_dialog();wait_state(dev,'dialogs',lambda raw:not any(row['kind']=='watch-rule-tester' for row in json.loads(raw)))
        set_control('watch-signal-4',False);dev('ui-click id=watch-rule-tester');wait_dialog('watch-rule-tester')
        dev('dialog-fill watch-rule-test-text HARBOR_WATCH_DONE');dev('ui-click id=watch-rule-test-run')
        wait_state(dev,'ui-info id=watch-rule-test-result',lambda raw:bool(json.loads(raw)) and '未命中' in json.loads(raw)[0]['text'])
        sample('rules-disabled-miss')
    else:
        if state()['enabled'] or notes():raise RuntimeError('Watch-off ignored the stored Local default')
        sample('watch-off-no-notification')
    save()
    return {'watch_real_signals_and_policy':'passed','watch_extra_images':len(evidence['samples'])}


def prototype_references(out):
    import subprocess
    root=Path(__file__).resolve().parents[2];out=Path(out);out.mkdir(parents=True,exist_ok=True)
    requests=[{'id':n,'mode':'mac','output':str(out/f'MAC-WATCH-proto-SM-{n:02}.png'),
               'inspectWatch':True,'openNotifications':n in (18,20)} for n in (18,20,23)]
    result=subprocess.run(['node',str(root/'scripts/capture-ui-diff/prototype.mjs'),'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',str(root),'headless'],input='\n'.join(json.dumps(row) for row in requests+[{'quit':True}])+'\n',text=True,capture_output=True,timeout=90)
    rows=[json.loads(line) for line in result.stdout.splitlines()]
    if result.returncode or len(rows)!=4 or not all(row.get('ok') for row in rows[1:]):raise RuntimeError('Watch prototype references failed: '+result.stdout+result.stderr)
    evidence={'scope':'actual prototype mock notices and settings; not real process results','samples':[{**request,'result':row} for request,row in zip(requests,rows[1:])]}
    (out/'MAC-WATCH-prototype.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return evidence
