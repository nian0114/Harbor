#!/usr/bin/env python3
"""Validate a shipped PersistentHost bundle independently of the desktop libc."""
import argparse
import hashlib
import json
import sys
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'remote'))
from artifacts import LINUX, verify_static_elf

def validate(directory, require_linux=False):
    directory=directory.resolve()
    manifest=json.loads((directory/'manifest.json').read_text())
    if manifest.get('protocol')!=1: raise ValueError('Unsupported persistent host protocol')
    seen=set()
    def checked_file(name, expected):
        if not isinstance(name,str) or Path(name).name!=name: raise ValueError('Unsafe bundle filename')
        path=directory/name
        if path.is_symlink() or not path.is_file(): raise ValueError('Missing/linked bundle file: '+name)
        if hashlib.sha256(path.read_bytes()).hexdigest()!=expected: raise ValueError('SHA256 mismatch: '+name)
        return path
    checked_file(manifest['source_file'],manifest['source_sha256'])
    for artifact in manifest['artifacts']:
        identity=(artifact['os'],artifact['arch'])
        if identity in seen: raise ValueError('Duplicate host identity')
        seen.add(identity)
        path=checked_file(artifact['file'],artifact['sha256'])
        if identity[0]=='Linux':
            if identity[1] not in LINUX: raise ValueError('Unsupported Linux architecture')
            verify_static_elf(path,identity[1])
        elif identity[0]!='Darwin': raise ValueError('Unsupported operating system')
        if not path.stat().st_mode & 0o111: raise ValueError('Nonexecutable host: '+path.name)
    if require_linux and not {('Linux','arm64'),('Linux','x86_64')}<=seen:
        raise ValueError('Linux arm64 and x86_64 hosts are required')
    return seen

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory',type=Path)
    parser.add_argument('--require-linux',action='store_true')
    args=parser.parse_args()
    try:
        identities=validate(args.directory,args.require_linux)
    except (OSError,ValueError,KeyError) as error:
        parser.exit(1,str(error)+'\n')
    print('Verified '+', '.join('/'.join(item) for item in sorted(identities)))
