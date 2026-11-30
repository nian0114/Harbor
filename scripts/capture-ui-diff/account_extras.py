"""Supplemental desktop account references, separate from the baseline matrix."""
import json
from pathlib import Path
import subprocess


def capture_prototype_account(out):
    root = Path(__file__).resolve().parents[2]
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    requests = [
        {'id': 'extra-account-recovery', 'mode': 'mac', 'output': str(out / 'MAC-RECOVERY-01.png')},
        {'id': 'extra-account-login', 'mode': 'mac', 'output': str(out / 'MAC-ACCOUNT-LOGIN-01.png')},
    ]
    process = subprocess.run([
        'node', str(root / 'scripts/capture-ui-diff/prototype.mjs'),
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', str(root), 'headless',
    ], input='\n'.join(json.dumps(row) for row in requests + [{'quit': True}])+'\n',
        capture_output=True, text=True, timeout=90)
    rows = [json.loads(line) for line in process.stdout.splitlines()]
    if process.returncode or len(rows) != 3 or not rows[0].get('ready') or not all(row.get('ok') for row in rows[1:]):
        raise RuntimeError('Supplemental prototype capture failed: '+process.stdout+process.stderr)
    provenance = {'scope': 'Desktop/macOS supplementary references, not Android SM-79 or logged-in service acceptance',
                  'viewport': [1400, 900], 'requests': requests, 'results': rows}
    (out / 'account-extras.json').write_text(json.dumps(provenance, ensure_ascii=False, indent=2)+'\n')
    return provenance
