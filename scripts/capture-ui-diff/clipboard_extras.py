"""Real native clipboard results; recovery uses disposable words and a named board."""
import json
from pathlib import Path
import re
import subprocess
import time


def helpers(dev, scene):
    from native import wait_state
    root=Path(__file__).resolve().parents[2];out=root/'.shots/ui-fixes-macos/macos'
    info=lambda selector:json.loads(dev('ui-info '+selector))
    evidence={'scene':scene,'scope':'native copy actions and real pasteboard bytes; no account/share service injection','samples':[]}
    def sample(name):
        path=out/f'MAC-CLIP-{scene}-{name}.png';dev('snapshot-ui '+str(path))
        row={'name':name,'path':str(path.relative_to(root)),'buttons':info('id=tofu-copy'),
             'toasts':json.loads(dev('toast-state')),'recovery_feedback':info('id=recovery-feedback')}
        evidence['samples'].append(row);save();return row
    def save():
        (out/f'MAC-CLIP-{scene}-evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return info,evidence,sample,save


def actual_tofu_fingerprint(fields, buttons):
    if not buttons:raise RuntimeError('TOFU copy control is not visible')
    window = buttons[0]['window']
    candidates = {row['text'] for row in fields
                  if row.get('window') == window and row.get('text','').startswith('SHA256:')}
    if len(candidates)!=1:raise RuntimeError('Cannot identify the actual TOFU fingerprint in its copy-control window')
    return next(iter(candidates))


def verify_fingerprint_copy(dev):
    from native import wait_state
    info,evidence,sample,save=helpers(dev,13)
    # Code boxes use the production wrapping NSTextField subclass. Exact
    # class selectors do not include subclasses in the generic dev protocol.
    fields=info('class=NSTextField')+info('class=VWrappingLabel');buttons=info('id=tofu-copy')
    evidence['fingerprint_fields']=[row for row in fields if row.get('text','').startswith('SHA256:')]
    evidence['copy_controls']=buttons;save()
    fingerprint=actual_tofu_fingerprint(fields,buttons);initial=buttons[0]
    sample('before')
    first=time.monotonic();dev('ui-click id=tofu-copy')
    wait_state(dev,'ui-info id=tofu-copy',lambda raw:'已复制 ✓' in json.loads(raw)[0]['text'])
    actual=subprocess.check_output(['/usr/bin/pbpaste'],text=True)
    if actual!=fingerprint:raise RuntimeError('TOFU copy differs from its real SSH fingerprint')
    copied=sample('copied')
    if copied['buttons'][0]['frame']!=initial['frame']:raise RuntimeError('Copy feedback moved or resized its button')
    while time.monotonic()<first+.65:time.sleep(.03)
    second=time.monotonic();dev('ui-click id=tofu-copy')
    while time.monotonic()<first+1.55:time.sleep(.03)
    if '已复制 ✓' not in info('id=tofu-copy')[0]['text']:raise RuntimeError('Older copy reset the newer feedback early')
    sample('repeated-click-keeps-feedback')
    wait_state(dev,'ui-info id=tofu-copy',lambda raw:json.loads(raw)[0]['text']=='复制',timeout=3)
    evidence['latest_copy_reset_ms']=round((time.monotonic()-second)*1000)
    if evidence['latest_copy_reset_ms']<1300:raise RuntimeError('TOFU feedback reset before its 1400ms interval')
    sample('restored');evidence['clipboard_matches_actual_ssh_fingerprint']=True;save()
    return {'fingerprint_copy_exact_bytes_and_latest_1400ms_feedback':'passed','clipboard_extra_images':len(evidence['samples'])}


def verify_copy_extras(n,dev,data,variables):
    from native import wait_state
    info,evidence,sample,save=helpers(dev,n)
    if n==38:
        import sqlite3
        key=variables['key']
        with sqlite3.connect(data/'vault.db') as db:
            public=json.loads(db.execute('SELECT data FROM objects WHERE id=?',(key,)).fetchone()[0])['public']
        wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=12)
        dev('ui-click id=kc-copy-'+key)
        wait_state(dev,'toast-state',lambda raw:any('公钥已复制' in row['body'] for row in json.loads(raw)))
        if subprocess.check_output(['/usr/bin/pbpaste'],text=True)!=public:raise RuntimeError('Native public-key copy changed actual stored public bytes')
        success=sample('public-copied')
        if success['toasts'][-1]['ttl']!=6:raise RuntimeError('Unbuttoned copy does not use the 6s information lifetime')
        wait_state(dev,'toast-state',lambda raw:not json.loads(raw),timeout=8)
        sample('public-toast-expired')
        # Make only this disposable object lack its public field; do not fake an
        # operating-system pasteboard failure or read/copy its private secret.
        dev('setfield '+key+'|public=');dev('select-sidebar 1')
        wait_state(dev,'ui-info id=kc-copy-'+key,lambda raw:bool(json.loads(raw)))
        dev('ui-click id=kc-copy-'+key)
        wait_state(dev,'toast-state',lambda raw:any(row['kind']=='err' and '公钥不可用' in row['body'] for row in json.loads(raw)))
        if subprocess.check_output(['/usr/bin/pbpaste'],text=True)!=public:raise RuntimeError('Missing public key cleared the clipboard or copied other fields')
        sample('public-unavailable');evidence['public_only_exact_bytes_and_missing_field_preserves_clipboard']=True
    elif n==79:
        field=info('id=recovery-words')[0];words=field['text'].split()
        if len(words)!=24:raise RuntimeError('Disposable recovery fixture does not contain 24 words')
        sample('recovery-before')
        dev('ui-click id=recovery-copy')
        wait_state(dev,'ui-info id=recovery-feedback',lambda raw:'恢复码已复制到剪贴板' in json.loads(raw)[0]['text'])
        sample('recovery-copied')
        if dev('dev-recovery-copy-check').strip()!='clipboard matched 24 disposable words':raise RuntimeError('Recovery clipboard differs from displayed disposable words')
        if info('id=recovery-copy')[0]['text']!='复制':raise RuntimeError('Recovery copy acquired an unsupported button countdown')
        dev('ui-click id=recovery-saved')
        wait_state(dev,'ui-info id=recovery-confirm',lambda raw:bool(json.loads(raw)))
        fields=[row for row in info('class=NSTextField') if row.get('id','').startswith('recovery-word-')]
        if len(fields)!=3:raise RuntimeError('Recovery copy bypassed the three-word confirmation')
        for row in fields:
            index=int(row['id'].removeprefix('recovery-word-'))-1
            dev('dialog-fill '+row['id']+' '+words[index])
        dev('ui-click id=recovery-confirm')
        wait_state(dev,'dialogs',lambda raw:not any(row['kind']=='recovery-words' for row in json.loads(raw)))
        sample('recovery-confirmed')
        evidence['platform_variant']='macOS recovery sheet; Android SM-79 reference remains distinct'
        evidence['named_clipboard_matches_24_disposable_words_and_confirmation_preserved']=True
    save()
    return {'clipboard_exact_bytes_and_feedback':'passed','clipboard_extra_images':len(evidence['samples']),
            **({'platform_variant':evidence['platform_variant']} if n==79 else {})}
