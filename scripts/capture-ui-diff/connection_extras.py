"""Supplemental real SSH evidence; SM-114/115 keep their SFTP/Local scope."""
import json
from pathlib import Path
import re
import subprocess


def verify_mac_ssh_connection(dev, data, variables):
    from fixtures import Gate
    from native import wait_state
    root = Path(__file__).resolve().parents[2]
    out = root/'.shots/ui-fixes-macos/macos'
    out.mkdir(parents=True, exist_ok=True)
    info = lambda selector: json.loads(dev('ui-info '+selector))
    rect = lambda value: list(map(float, re.findall(r'-?\d+(?:\.\d+)?', value)))
    evidence = {'scope': 'real disposable loopback OpenSSH, no injected stage or MOTD events', 'samples': []}

    def sample(name, connecting=True):
        dev('activate'); wait_state(dev,'state',lambda raw:json.loads(raw)['appActive'])
        dev('ui-layout')
        path = out/('MAC-SSH-'+name+'.png'); dev('snapshot-ui '+str(path))
        row = {'name': name, 'path': str(path.relative_to(root)), 'state': json.loads(dev('state')),
               'focus': json.loads(dev('ui-focus-info'))}
        if connecting:
            logs=info('id=stage-log')
            row.update(page=info('id=conn-scroll')[0], progress=info('id=conn-progress')[0], log=logs[0] if logs else None,
                       header=info('id=conn-header')[0],title=info('id=conn-stage-name')[0],subtitle=info('id=conn-stage-address')[0])
        evidence['samples'].append(row)
        return row

    server = variables['ssh_server']
    gate = Gate(server.port, hold=True); dev.resources.callback(gate.close)
    marker = 'Harbor real loopback SSH startup'
    # Executed by the actual remote login shell, not appended to a fake VT grid.
    (server.data/'.zshrc').write_text("printf '"+marker+"\\n\\033]0;SSH stage fixture\\007'\n")
    response = dev(f'mkobj host|name=SSH stage fixture|proto=ssh|address=127.0.0.1|port={gate.port}#i'
                   f'|user={server.user}|auth=key|identity_file={server.key}|os=ubuntu')
    host = re.search(r'\bid=(\S+)', response)[1]
    known = data/'ssh-progress-known'
    known.write_text(f'[127.0.0.1]:{gate.port} {server.public}\n')
    dev('select-sidebar 4'); dev('known-import '+str(known))
    if any(d['kind']=='known-import' for d in json.loads(dev('dialogs'))):dev('dialog-press 关闭')
    wait_state(dev, 'dialogs', lambda raw: not json.loads(raw))
    wait_state(dev, 'toast-state', lambda raw: not json.loads(raw), timeout=10)
    dev('resize 1400 900'); dev('connect '+host)
    wait_state(dev, 'ui-info id=conn-progress', lambda raw: bool(json.loads(raw)) and json.loads(raw)[0]['current']==2)
    target = json.loads(dev('state'))['sel']
    shown = sample('shown')
    track, page = shown['progress'], shown['page']
    if shown['title']['fontSize']!=14 or shown['subtitle']['fontSize']!=12:
        raise RuntimeError('Connection header does not use effective 14/12 prototype type')
    if [n['color'] for n in track['nodes']] != ['#2f7cf6']*3+['#cfd6de']*2:
        raise RuntimeError('Actual handshake does not show three reached and two pending stages')
    if [b['color'] for b in track['bars']] != ['#2f7cf6']*2+['#cfd6de']*2 or any(b['animations'] for b in track['bars']):
        raise RuntimeError('Real event connectors lack immediate gray/blue state')
    if any(rect(n['frame'])[2:] != [22,22] or n['radius']!=11 for n in track['nodes']):
        raise RuntimeError('SSH stage nodes lost 22pt/r11 geometry')
    if any(rect(b['frame'])[2:] != [80,3] for b in track['bars']):
        raise RuntimeError('SSH connector does not fill remaining width at 3pt')
    log = shown['log']
    if log['fontSize']!=13 or log['minimumLineHeight']!=26 or log['maximumLineHeight']!=26:
        raise RuntimeError('Actual appended SSH log attributes remain dense')
    if page['cardColor']!='#f4f6f8' or page['cardRadius']!=10 or rect(page['logFrame'])[2:]!=[430,110]:
        raise RuntimeError('Three real handshake log lines do not use a content-sized card')
    if rect(page['logAlignmentRect']) != [18,16,394,78]:
        raise RuntimeError('Actual log text insets differ from 16x18')
    dev('ui-click id=conn-hidelog'); hidden = sample('hidden')
    if not hidden['page']['logsHidden'] or rect(hidden['page']['actionsFrame'])[1]!=132 or info('id=conn-hidelog')[0]['text']!='Show logs':
        raise RuntimeError('SSH Hide logs retained its old space or label')
    dev('ui-click id=conn-hidelog'); restored = sample('restored')
    if restored['page']['logsHidden'] or restored['log']['text']!=shown['log']['text'] or restored['page']['actionsFrame']!=shown['page']['actionsFrame']:
        raise RuntimeError('Show logs did not restore the same real output/layout')
    dev('resize 640 480'); sample('short-shown')
    dev('ui-click id=conn-hidelog'); sample('short-hidden')
    before = len(gate.sockets)
    dev('ui-click id=conn-restart')
    wait_state(dev, 'state', lambda raw: len(gate.sockets)>before)
    wait_state(dev, 'ui-info id=conn-progress', lambda raw: bool(json.loads(raw)) and json.loads(raw)[0]['current']==2)
    restarted = sample('restarted')
    if restarted['page']['logsHidden'] or len(restarted['log']['text'].splitlines())!=3 or json.loads(dev('state'))['sel']!=target:
        raise RuntimeError('SSH Start over did not reset output/visibility in the same tab')
    dev('resize 1400 900'); dev('tab-sel 0'); gate.release()
    wait_state(dev, 'state', lambda raw: marker in json.loads(raw)['tabs'][target].get('screen',''), timeout=10)
    background = json.loads(dev('state'))
    if background['sel']!=0 or background['tabs'][target]['title']!='SSH stage fixture':
        raise RuntimeError('Real background success stole selection or lost the remote title')
    sample('background-success', connecting=False)
    path = data/'ssh-stage-logs.json'
    dev('export-file logs '+str(path))
    rows = [r for r in json.loads(path.read_text()) if r.get('host_id')==host]
    if len(rows)!=2 or rows[-1]['result']!='ok' or rows[-1]['duration_s']!=-1 or rows[0]['result']!='cancelled':
        raise RuntimeError('Actual retry/success log lifecycle changed: '+str(rows))
    evidence['connection_logs'] = rows
    wait_state(dev, 'toast-state', lambda raw: not json.loads(raw), timeout=10)
    dev('tab-sel '+str(target))
    wait_state(dev, 'ui-focus-info', lambda raw: json.loads(raw).get('class')=='TerminalView')
    if info('id=conn-scroll'):raise RuntimeError('Success retained the connection overlay')
    connected=sample('connected', connecting=False)
    if connected['focus'].get('class')!='TerminalView' or not connected['focus'].get('keyWindow'):
        raise RuntimeError('Connected SSH terminal is not the active key-window responder')
    dev(r'type exit\n')
    wait_state(dev, 'ui-info id=ws-reconn', lambda raw: bool(json.loads(raw)))
    sample('ended', connecting=False)
    dev('ui-click id=ws-reconn')
    wait_state(dev, 'state', lambda raw: marker in json.loads(raw)['tabs'][target].get('screen',''))
    wait_state(dev, 'ui-info id=ws-reconn', lambda raw: not json.loads(raw))
    sample('reconnected', connecting=False)
    if json.loads(dev('state'))['sel']!=target:raise RuntimeError('Reconnect selected another tab')
    # Real auth failure in a short window proves the recovery row scrolls too.
    response = dev(f'mkobj host|name=SSH failure scroll fixture|proto=ssh|address=127.0.0.1|port={server.port}#i'
                   f'|user={server.user}|auth=key|identity_file={data / "missing-stage-key"}|os=ubuntu')
    failed = re.search(r'\bid=(\S+)', response)[1]
    dev('connect '+failed)
    wait_state(dev, 'ui-info id=conn-error-title', lambda raw: bool(json.loads(raw)))
    sample('failed')
    dev('resize 640 480'); dev('ui-scroll id=conn-scroll --edge bottom')
    row = sample('short-failed-bottom')
    if rect(row['page']['clipBounds'])[1]<=0:raise RuntimeError('Real failure controls are not in a scrolling document')
    dev('ui-click id=conn-error-exp'); dev('ui-scroll id=conn-scroll --edge bottom')
    sample('short-failed-details-bottom')
    dev('resize 1400 900')
    evidence['background_selection'] = background['sel']
    evidence['remote_startup_marker'] = marker
    evidence['prototype'] = capture_prototype_connection(root/'.shots/ui-fixes-macos/proto')
    (out/'MAC-SSH-evidence.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2)+'\n')
    return {'ssh_real_stages_log_geometry_hide_show_retry_background_focus_and_failure_scroll':'passed',
            'ssh_extra_images':len(evidence['samples'])}


def capture_prototype_connection(out):
    root = Path(__file__).resolve().parents[2]
    out = Path(out);out.mkdir(parents=True,exist_ok=True)
    requests = [{'id':number, 'mode':'mac','output':str(out/('MAC-SSH-'+name+'.png')), 'inspectConnection':True}
                for number,name in (('extra-connect-shown','shown'),('extra-connect-hidden','hidden'))]
    process = subprocess.run(['node',str(root/'scripts/capture-ui-diff/prototype.mjs'),
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',str(root),'headless'],
        input='\n'.join(json.dumps(r) for r in requests+[{'quit':True}])+'\n',capture_output=True,text=True,timeout=60)
    rows = [json.loads(line) for line in process.stdout.splitlines()]
    if process.returncode or len(rows)!=3 or not rows[0].get('ready') or not all(r.get('ok') for r in rows[1:]):
        raise RuntimeError('Prototype SSH references failed: '+process.stdout+process.stderr)
    evidence = {'scope':'actual prototype three-node mock progression, not real SSH protocol events',
                'samples':[{**request,'result':result} for request,result in zip(requests,rows[1:])]}
    shown,hidden=[r['result']['connection'] for r in evidence['samples']]
    if shown['title']['size']!='14px' or shown['subtitle']['size']!='12px' or shown['log']['frame'][2:]!=[430,110] or shown['log']['padding']!='16px 18px' or shown['log']['lineHeight']!='26px':
        raise RuntimeError('Effective prototype connection type or three-line card geometry changed')
    if hidden['log'] is not None or hidden['actions']['frame'][1]-hidden['wrap']['frame'][1]!=132:
        raise RuntimeError('Prototype log collapse no longer has the expected 132px action offset')
    (out/'MAC-SSH-prototype.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return evidence
