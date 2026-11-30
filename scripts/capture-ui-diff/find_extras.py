"""Desktop find references using the same four lines as the real PTY verifier."""
import json
from pathlib import Path
import subprocess


def capture_prototype_find(out):
    root = Path(__file__).resolve().parents[2]
    out = Path(out); out.mkdir(parents=True, exist_ok=True)
    states = [('extra-find-focused','focused',{}),('extra-find-blurred','blurred',{'blurFind':True}),
              ('extra-find-hover','hover-next',{'hoverFind':1,'blurFind':True}),('extra-find-ubuntu','ubuntu',{}),
              ('extra-find-solarized','solarized',{}),('extra-find-light','light',{}),('extra-find-empty','no-match',{}),('extra-find-whitespace','whitespace',{})]
    requests = [{'id':number,'mode':'mac','output':str(out/('MAC-FIND-'+name+'.png')),
                 'inspectFind':True,**options} for number,name,options in states]
    process = subprocess.run(['node',str(root/'scripts/capture-ui-diff/prototype.mjs'),
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',str(root),'headless'],
        input='\n'.join(json.dumps(row) for row in requests+[{'quit':True}])+'\n',capture_output=True,text=True,timeout=90)
    rows = [json.loads(line) for line in process.stdout.splitlines()]
    if process.returncode or len(rows)!=9 or not rows[0].get('ready') or not all(v.get('ok') for v in rows[1:]):
        raise RuntimeError('Prototype find capture failed: '+process.stdout+process.stderr)
    evidence = {'scope':'supplemental macOS references; fixed four-line fixture, not default shell output',
                'fixture':json.loads((root/'scripts/capture-ui-diff/fixtures/find-lines.json').read_text()),
                'samples':[{**request,'result':result} for request,result in zip(requests,rows[1:])]}
    for row in evidence['samples']:
        find = row['result']['find']
        if find['bar']['frame'][3]!=42 or find['input']['frame'][2:]!=[340,27] or find['bar']['gap']!='7px' or find['input']['padding']!='5px 10px':
            raise RuntimeError('Prototype effective find geometry changed')
        if find['countText'] != ('0/0' if row['id'] in ('extra-find-empty','extra-find-whitespace') else '1/3'):
            raise RuntimeError('Prototype no longer counts matching fixture lines')
    (out/'MAC-FIND-prototype.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2)+'\n')
    return evidence
