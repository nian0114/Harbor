"""99ea8d6 acceptance using real native controls and disposable sessions."""
import json
from pathlib import Path
import re
import shlex
import shutil
import time


def finalize_workspace_frame(early, output):
    """Publish the actual sampled frame even when supplemental checks are off."""
    if early is None:
        return {}
    from PIL import Image
    with Image.open(early) as image:
        if image.size == (2800, 1800):
            image.resize((1400, 900), Image.Resampling.LANCZOS).save(early, icc_profile=image.info.get('icc_profile'))
    shutil.copyfile(early, output)
    return {'transient_frame': True,
            'capture_method': 'macOS screencapture of isolated Harbor main window ID during a real transition'}


def prepare_workspace_scene(number, dev, data):
    from native import mac_recipe, wait_state
    if number != 81 and number % 2:
        raise RuntimeError('Workspace/Tab macOS scenes use even IDs; Linux is outside this run')
    action = 0 if number == 81 else (number-160)//2
    details = {'scene':number,'action':action,'revision':'99ea8d6','data':'disposable Vault, files and sessions'}
    early = None

    def info(selector): return json.loads(dev('ui-info '+selector))
    def strip(): return json.loads(dev('tab-strip'))
    def select_page():
        dev('ui-click id=tab-new')
        wait_state(dev,'ui-info id=new-tab-page',lambda raw:bool(json.loads(raw)))
    def native_frame(suffix):
        path = dev.capture_output.with_name(dev.capture_output.stem+suffix+'.png')
        dev.capture_native_window(path)
        return path
    def workspace(enter=False):
        select_page()
        dev('ui-click id=new-tab-workspace')
        wait_state(dev,'dialogs',lambda raw:any(row['kind']=='ws-pick' for row in json.loads(raw)))
        dev('ui-click id=local');dev('ui-click id=local-2')
        picker = next(row for row in json.loads(dev('dialogs')) if row['kind']=='ws-pick')
        create = next(label for label in picker['buttonTitles'] if '创建' in label or 'Create' in label)
        dev('dialog-press '+create)
        wait_state(dev,'ws-state',lambda raw:raw.startswith('panes=2 '))
        if not enter:time.sleep(.55)

    if action <= 4:
        mac_recipe(1,dev,data)
        for _ in range(5 if action >= 2 else 1):select_page()
        if action == 1:dev('dialog-fill new-tab-search no matching host')
        if action >= 2:dev('set tab_mode '+['auto','always','never'][action-2])
        time.sleep(.35)
    elif action == 5:
        dev('select-sidebar 7')
    elif action in (6,7):
        mac_recipe(16,dev,data)
        time.sleep(.35)
        tab = strip()['tabs'][-1]
        dev('ui-hover id=tab-'+tab['id']+' --leave')
        if action == 7:
            tab = strip()['tabs'][-1]
            dev('ui-hover id=tab-'+tab['id']);time.sleep(.2)
    elif action in (8,9,10,11,14,15):
        if action == 15:dev('motion-reduce on')
        workspace(enter=action==14)
        if action == 14:
            # Capture before extra inspection/hover round trips consume the
            # 380ms entrance; retain its actual animation state as evidence.
            details['entrance'] = info('class=WorkspacePaneView')
            if not any('harbor-entrance' in row.get('animations',[]) for row in details['entrance']):
                raise RuntimeError('Pane entrance was not active at capture time (check system Reduce Motion)')
            early = native_frame('-pane-entrance')
        panes = sorted(info('class=WorkspacePaneView'),key=lambda row:rect(row['frame'])[0])
        for pane in panes:dev('ui-hover id='+pane['id']+' --leave')
        if action in (9,10):
            dev('ui-hover id='+panes[action-9]['id']);time.sleep(.2)
        elif action == 11:
            dev('ui-pointer-click id='+panes[1]['id'])
            time.sleep(.06)
            early = native_frame('-focus-pulse')
    elif action in (12,13):
        from fixtures import SSH, Gate
        server = SSH(data);dev.resources.callback(server.close);server.start()
        gate = Gate(server.port,hold=True);dev.resources.callback(gate.close)
        host = dev(f'mkobj host|name=Local SSH fixture|proto=ssh|address=127.0.0.1|port={gate.port}#i|user={server.user}|auth=key|identity_file={server.key}|os=ubuntu')
        host_id = re.search(r'\bid=(\S+)',host)[1]
        known = Path(data)/'fixture-known'
        known.write_text(f'[127.0.0.1]:{gate.port} {server.public}\n')
        dev('select-sidebar 4');dev('known-import '+str(known))
        if any(row['kind']=='known-import' for row in json.loads(dev('dialogs'))):dev('dialog-press 关闭')
        wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
        select_page()
        identity = strip()['tabs'][-1]['id']
        dev('ui-click id=new-tab-recent-'+host_id)
        wait_state(dev,'ui-info class=SSHConnectionPage',lambda raw:bool(json.loads(raw)))
        details['transport'] = 'real OpenSSH through a held TCP relay; release forwards actual bytes'
        details['slot_identity_preserved'] = strip()['tabs'][-1]['id'] == identity
        if not details['slot_identity_preserved']:raise RuntimeError('SSH replaced the New Tab identity')
        if action == 13:
            gate.release()
            wait_state(dev,'gridinfo',lambda raw:bool(re.search(r'nonblank=[1-9]',raw)))
            details['transition'] = info('class=TransitionSnapshot')
            if not details['transition']:
                raise RuntimeError('SSH transition was not active at capture time (check system Reduce Motion)')
            early = native_frame('-ssh-transition')
        else:
            details['progress'] = info('class=SSHConnectionProgress')
    else:
        raise RuntimeError('Unknown Workspace/Tab action')

    def verify():
        nonlocal early
        details['strip'] = strip()
        details['layout'] = json.loads(dev('ui-layout'))
        details['focus'] = json.loads(dev('ui-focus-info'))
        details['new_page'] = info('id=new-tab-page')
        details['actions'] = info('class=SessionTabButton')
        details['panes'] = sorted(info('class=WorkspacePaneView'),key=lambda row:rect(row['frame'])[0])
        groups = info('class=NSStackView')
        details['pane_actions'] = [row for row in groups if row['id'].startswith('pane-actions-')]
        active = next(row for row in details['strip']['tabs'] if row['selected'])
        if action <= 4 and not details['new_page']:raise RuntimeError('Missing New Tab page')
        if action == 1 and not info('id=new-tab-empty'):raise RuntimeError('Missing no-match state')
        if action in (2,3,4):
            mode = ['auto','always','never'][action-2]
            if details['strip']['mode']!=mode or active['collapsed']:raise RuntimeError('Tab display policy failed')
            sessions = [row for row in details['strip']['tabs'] if not row['pinned'] and not row['selected']]
            if mode=='always' and any(not row['collapsed'] for row in sessions):raise RuntimeError('Always mode left expanded inactive tabs')
            if mode=='never' and any(row['collapsed'] for row in sessions):raise RuntimeError('Never mode collapsed a session')
        if action == 5 and not info('id=appearance-tab-mode'):raise RuntimeError('Missing tab mode setting')
        if action in (6,7):
            if len(details['actions'])!=2:raise RuntimeError('A live single terminal needs watch and share actions')
            if active['actionsVisible']!=(action==7):raise RuntimeError('Tab action hover visibility differs from scene')
        if action in (8,9,10,11,14,15):
            if details['actions']:raise RuntimeError('Workspace Tab exposed single-terminal controls')
            groups = details['pane_actions']
            if len(groups)!=2:raise RuntimeError('Workspace is missing per-pane actions')
            alphas = sorted(groups,key=lambda row:rect(row['frame'])[0])
            wanted = [1,0] if action==9 else [0,1] if action==10 else [0,0]
            if any(abs(row['alpha']-want)>.05 for row,want in zip(alphas,wanted)):raise RuntimeError('Pane actions visibility mismatch: '+str(alphas))
            if action==15 and any(row.get('animations') for row in details['panes']):raise RuntimeError('Reduced motion still animates panes')
        # Check the new page's real actions after its reference frame is saved.
        if action==0:
            identity = active['id']; count = len(details['strip']['tabs'])
            dev('dialog-fill new-tab-search 10.88')
            dev('ui-click id=new-tab-workspace')
            wait_state(dev,'dialogs',lambda raw:any(row['kind']=='ws-pick' for row in json.loads(raw)))
            dev('dialog-press 取消')
            wait_state(dev,'dialogs',lambda raw:not json.loads(raw))
            if not info('id=new-tab-page'):raise RuntimeError('Cancel removed New Tab')
            dev('ui-click id=new-tab-host')
            wait_state(dev,'ui-info class=HostForm',lambda raw:bool(json.loads(raw)))
            sheet = next(row for row in json.loads(dev('ui-windows')) if row['visible'] and row['sheet'])
            dev('postkey escape --window '+str(sheet['number']))
            wait_state(dev,'ui-info class=HostForm',lambda raw:not json.loads(raw))
            if not info('id=new-tab-page'):raise RuntimeError('Host editor cancel lost New Tab')
            dev('ui-click id=new-tab-local')
            wait_state(dev,'gridinfo',lambda raw:bool(re.search(r'nonblank=[1-9]',raw)))
            final = strip()
            if len(final['tabs'])!=count or final['tabs'][-1]['id']!=identity:raise RuntimeError('Local action did not reuse the empty slot')
            marker = Path(data)/'newtab-return-executed'
            dev('type printf newtab-return-ok > '+shlex.quote(str(marker)))
            if marker.exists():raise RuntimeError('Command executed before Return')
            dev('postkey return')
            wait_state(dev,'state',lambda _:marker.exists())
            if marker.read_text()!='newtab-return-ok':raise RuntimeError('New local shell Return failed')
            details['new_tab_actions'] = 'Workspace and Host editor cancellation retain page; Local reuses UUID and executes real Return'
        if action == 1:
            dev('postkey escape')
            wait_state(dev,'ui-info id=new-tab-search',lambda raw:json.loads(raw)[0]['text']=='')
            details['escape_clears_search'] = True
        details['retired_controls'] = {selector:info('id='+selector) for selector in ('ws-find','ws-assist','ws-focus','ws-broadcast','sidebar-toggle')}
        if any(details['retired_controls'].values()):raise RuntimeError('Retired controls remain in live UI')
        return details
    dev.finalize_capture = lambda: finalize_workspace_frame(early, dev.capture_output)
    dev.after_capture = verify
    return None


def rect(value):
    return list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
