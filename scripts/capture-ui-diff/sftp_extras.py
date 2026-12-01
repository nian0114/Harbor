"""Read real SFTP chrome and exercise native selection/actual transfer results."""
import json
from pathlib import Path
import re
import subprocess


def verify_sftp_chrome(n, dev, data, variables):
    from native import wait_state
    root = Path(__file__).resolve().parents[2]
    out = root/'.shots/ui-fixes-macos/macos'
    destination = getattr(dev, 'capture_output', None)
    if destination is not None and Path(destination).resolve().is_relative_to(root/'.shots'):
        out = Path(destination).parent
    out.mkdir(parents=True,exist_ok=True)
    info = lambda q:json.loads(dev('ui-info '+q))
    rect = lambda value:list(map(float,re.findall(r'-?\d+(?:\.\d+)?',value)))
    entries = lambda side:json.loads(dev('sftp-entries '+str(side)))
    evidence={'scene':n,'scope':'native AppKit events, disposable files and real OpenSSH bytes','samples':[]}
    def sample(name):
        dev('activate');wait_state(dev,'state',lambda raw:json.loads(raw)['appActive'])
        if n in (49,55):wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=12)
        dev('ui-layout')
        path=out/('MAC-SFTP-'+name+'.png');dev('snapshot-ui '+str(path))
        row={'name':name,'path':str(path.relative_to(root)),'state':dev('sftp'),
             'windows':json.loads(dev('ui-windows')),'focus':json.loads(dev('ui-focus-info')),'toasts':json.loads(dev('toast-state')),'dock':info('id=xfer-dock'),
             'connections':info('class=SftpConnectionPage'),'queue_rows':info('class=TransferQueueRow'),'progress':info('class=TransferProgressView')}
        evidence['samples'].append(row)
        (out/f'MAC-SFTP-{n}-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        return row
    def select(name,side=0):
        wait_state(dev,'sftp-entries '+str(side),lambda raw:any(r['name']==name for r in json.loads(raw)))
        index=next(r['index'] for r in entries(side) if r['name']==name)
        dev(f'sftp-sel {side} {index}')
    def jobs():return re.findall(r'(\d+):([^:,]+):(run|done|fail|cancel):',dev('sftp'))
    def clear_filter(side):
        dev(f'sftp-filter {side} ')
        if info(f'id=sftp-filterfield-{side}'):dev(f'ui-click id=sftp-filter-{side}')
    if n==47:
        sample('hosts')
        dev('ui-hover id=sftp-host-0');sample('host-hover')
        rows=info('class=SftpHostRow')
        if any(rect(r['frame'])[3]!=30 for r in rows):raise RuntimeError('Compact host picker row must stay 30pt with a 32pt pitch')
        for side in (0,1):
            origins=sorted(rect(r['frame'])[1] for r in rows if r['id'].endswith('-'+str(side)))
            if any(abs(right-left-32)>0.5 for left,right in zip(origins,origins[1:])):
                raise RuntimeError('Compact host picker row pitch must match the 32pt file table')
        from PIL import Image
        hovered=rect(info('id=sftp-host-0')[0]['frame'])
        with Image.open(out/'MAC-SFTP-host-hover.png') as shot:
            scale=shot.width/1400
            color=shot.convert('RGB').getpixel((round((hovered[0]+3)*scale),round((900-hovered[1]-hovered[3]/2)*scale)))
            if min(color)<250:raise RuntimeError('Compact target hover must use the white card surface: '+str(color))
        evidence['host_rows']=rows
        dev('ui-hover id=sftp-host-0 --leave')
        dev('set ui_theme dark');dev('ui-hover id=sftp-host-0');sample('host-hover-dark')
        dev('ui-hover id=sftp-host-0 --leave');dev('set ui_theme light')
        evidence['prototype']=prototype_references(out.parent/'proto')
    elif n==48:
        from fixtures import Gate
        server=variables['ssh_server'];gate=Gate(server.port,hold=True);dev.resources.callback(gate.close)
        raw=dev(f'mkobj host|name=SFTP chrome fixture|proto=ssh|address=127.0.0.1|port={gate.port}#i|user={server.user}|auth=key|identity_file={server.key}|os=ubuntu')
        host=re.search(r'\bid=(\S+)',raw)[1]
        known=data/'chrome-known';known.write_text(f'[127.0.0.1]:{gate.port} {server.public}\n')
        dev('select-sidebar 4');dev('known-import '+str(known))
        if any(x['kind']=='known-import' for x in json.loads(dev('dialogs'))):dev('dialog-press 关闭')
        wait_state(dev,'dialogs',lambda raw:not json.loads(raw));wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=10)
        dev('tab-sel 1');dev('sftp-pick 0 '+host)
        wait_state(dev,'ui-info id=sftp-conn-scroll-0',lambda raw:bool(json.loads(raw)) and len(json.loads(raw)[0]['lines'])==3)
        shown=sample('connection-shown');page=shown['connections'][0]
        if rect(page['logFrame'])[2:]!=[430,110]:raise RuntimeError('SFTP three-line real log does not size to 430x110')
        dev('ui-click id=sftp-hidelog-0');hidden=sample('connection-hidden')
        if not hidden['connections'][0]['logsHidden'] or rect(hidden['connections'][0]['actionsFrame'])[1]!=96:
            raise RuntimeError('SFTP hidden logs retained empty space')
        dev('ui-click id=sftp-hidelog-0');sample('connection-restored')
        dev('resize 640 480');sample('connection-short');dev('resize 1400 900')
        gate.release();wait_state(dev,'sftp',lambda raw:'pane0: state=browse' in raw)
        # The fixture sshd runs as the desktop user. Do not archive its default
        # home listing: show only files created under this disposable scene.
        ready=data/'connection-ready';ready.mkdir();(ready/'connected.txt').write_text('real SFTP connection ready\n')
        dev('sftp-cd 0 '+str(ready))
        wait_state(dev,'sftp-entries 0',lambda raw:len(json.loads(raw))==1 and json.loads(raw)[0]['path']==str(ready/'connected.txt'))
        sample('connection-ready')
    elif n==49:
        left=data/'left'
        for name in ('alpha.txt','config.yaml','bundle.tar.gz'):(left/name).write_text('isolated metadata '+name+'\n')
        dev('sftp-op 0 refresh');wait_state(dev,'sftp-entries 0',lambda raw:len(json.loads(raw))==5)
        table=info('id=sftp-table-0')[0]
        if [r['id'] for r in table['columns']]!=['name','mtime','size','kind','mode']:raise RuntimeError('Real permission column disappeared')
        sample('browser-metadata');evidence['entries']=entries(0);evidence['table']=table
        dev('ui-hover class=SftpRowView');sample('file-hover');dev('ui-hover class=SftpRowView --leave')
        def click(index,mods=''):
            row=rect(info('id=sftp-table-0')[0]['rowFrames'][index])
            dev(f'ui-pointer-click id=sftp-table-0 --at 60 {row[1]+row[3]/2}'+(' --modifiers '+mods if mods else ''))
        click(1);wait_state(dev,'sftp-entries 0',lambda raw:sum(r['selected'] for r in json.loads(raw))==1)
        click(1);wait_state(dev,'sftp-entries 0',lambda raw:sum(r['selected'] for r in json.loads(raw))==1)
        sample('repeat-click-keeps-selection')
        click(2,'command');wait_state(dev,'sftp-entries 0',lambda raw:sum(r['selected'] for r in json.loads(raw))==2)
        sample('command-multiselect')
        click(1,'command');wait_state(dev,'sftp-entries 0',lambda raw:sum(r['selected'] for r in json.loads(raw))==1)
        sample('command-deselect')
        evidence['before_select_all']=json.loads(dev('ui-focus-info'))
        (out/f'MAC-SFTP-{n}-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
        number=info('id=sftp-table-0')[0]['window'];dev('postkey cmd+a --window '+str(number))
        wait_state(dev,'sftp-entries 0',lambda raw:all(r['selected'] for r in json.loads(raw)));sample('keyboard-select-all')
        dev('sftp-hidden 0 off');wait_state(dev,'sftp-entries 0',lambda raw:len(json.loads(raw))==4);sample('hidden-files-off')
        dev('sftp-hidden 0 on');wait_state(dev,'sftp-entries 0',lambda raw:len(json.loads(raw))==5)
        deep=left/('long-directory-'*4)/('another-long-directory-'*3);deep.mkdir(parents=True)
        (deep/'permission.txt').write_text('actual permission metadata\n')
        dev('sftp-cd 0 '+str(deep));wait_state(dev,'sftp-entries 0',lambda raw:len(json.loads(raw))==1)
        dev('resize 640 480');sample('narrow-long-path')
        dev('ui-scroll id=sftp-files-scroll-0 --edge right')
        geometry=info('id=sftp-table-0')[0];clip=rect(geometry['clipBounds']);permission=rect(geometry['permissionRect'])
        if clip[0]<=0 or permission[0]<clip[0] or permission[0]+permission[2]>clip[0]+clip[2]+1:
            raise RuntimeError('Horizontal scrolling did not expose the real permission column: '+str(geometry))
        if abs(rect(geometry['permissionHeaderWindowRect'])[0]-rect(geometry['permissionCellWindowRect'])[0])>1:
            raise RuntimeError('Scrolled permission header no longer aligns with its real cells: '+str(geometry))
        evidence['narrow_permission_geometry']=geometry;sample('narrow-permissions-right')
        dev('resize 1400 900')
    elif n==55:
        # The existing scene verifier already finishes the hidden upload and
        # cancels cancel.bin against a real prior destination. Its main PNG
        # and progress diagnostics are the running-state evidence.
        if ':cancel.bin:cancel:' not in dev('sftp'):raise RuntimeError('Real cancellation verifier did not leave its terminal result')
        cancelled=sample('queue-cancelled');evidence['cancelled_state']=cancelled['state']
        if info('id=xfer-btn'):raise RuntimeError('Cancelled transfer still has a cancel action')
        dev('sftp-clear')
        for side,folder in ((0,'left'),(1,'right')):
            dev(f'sftp-pick {side} local');wait_state(dev,'sftp',lambda raw,side=side:f'pane{side}: state=browse' in raw)
            dev(f'sftp-cd {side} '+str(data/folder));clear_filter(side)
        left,right=data/'left',data/'right'
        for i in range(5):
            name=f'queue-result-{i}.txt';(left/name).write_text('result '+str(i))
            dev('sftp-op 0 refresh');select(name);dev('sftp-op 0 copy')
            wait_state(dev,'sftp',lambda raw,name=name:':'+name+':done:' in raw)
            if (right/name).read_text()!='result '+str(i):raise RuntimeError('Completed queue row has no matching output file')
        if len(jobs())!=3 or not all(j[2]=='done' for j in jobs()):raise RuntimeError('Completed queue history did not cap at three')
        sample('queue-three-results')
        saved=data/'queue-preserved-right';right.rename(saved)
        for i in range(5):
            name=f'queue-failed-{i}.txt';(left/name).write_text('retryable '+str(i));dev('sftp-op 0 refresh');select(name)
            dev('sftp-op 0 copy');wait_state(dev,'sftp',lambda raw,name=name:':'+name+':fail:' in raw)
        many=sample('queue-many-failures')
        if len(jobs())!=8 or rect(many['dock'][0]['frame'])[3]!=180:raise RuntimeError('Failed rows vanished or queue exceeded 180pt')
        dev('ui-scroll id=xfer-scroll --edge bottom');sample('queue-scroll-bottom')
        dev('ui-scroll id=xfer-scroll --edge top');dev('ui-click id=xers-clear')
        wait_state(dev,'sftp',lambda raw:len(jobs())==5 and all(j[2]=='fail' for j in jobs()));sample('queue-failures-retained')
        saved.rename(right)
        target=jobs()[0];dev('sftp-xfer '+target[0]);wait_state(dev,'sftp',lambda raw, name=target[1]:':'+name+':done:' in raw)
        if not (right/target[1]).is_file():raise RuntimeError('Retry did not produce the actual destination')
        sample('queue-retried')
        dev('ui-click id=xers-clear-failed');wait_state(dev,'sftp',lambda raw:len(jobs())==1 and jobs()[0][2]=='done')
        sample('queue-clear-failed')
        dev('ui-click id=xers-clear');wait_state(dev,'sftp',lambda raw:not jobs());sample('queue-empty')
    (out/f'MAC-SFTP-{n}-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return {f'sftp_chrome_{n}_real_geometry_and_behavior':'passed',f'sftp_chrome_{n}_extra_images':len(evidence['samples'])}


def prototype_references(out):
    root=Path(__file__).resolve().parents[2];out=Path(out);out.mkdir(parents=True,exist_ok=True)
    requests=[{'id':n,'mode':'mac','output':str(out/f'MAC-SFTP-proto-SM-{n:02}.png'),'inspectSftp':True} for n in (47,48,49,55,56,92,93)]
    result=subprocess.run(['node',str(root/'scripts/capture-ui-diff/prototype.mjs'),'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',str(root),'headless'],input='\n'.join(json.dumps(x) for x in requests+[{'quit':True}])+'\n',text=True,capture_output=True,timeout=90)
    rows=[json.loads(line) for line in result.stdout.splitlines()]
    if result.returncode or len(rows)!=8 or not all(row.get('ok') for row in rows[1:]):raise RuntimeError('SFTP prototype reference capture failed: '+result.stdout+result.stderr)
    evidence={'scope':'actual prototype CSS references, mock data differs from disposable real files','samples':[{**request,'result':row} for request,row in zip(requests,rows[1:])]}
    (out/'MAC-SFTP-prototype.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return evidence
