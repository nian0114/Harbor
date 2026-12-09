#!/usr/bin/env python3
"""Build the auditable SSH host artifacts and their SHA256 install manifest."""
import argparse, hashlib, json, os, platform, shutil, subprocess, tarfile, tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parent.parent
SOURCES=['remote/session_host.c','core/src/pty.c','core/src/persistent.c','core/third_party/cjson/cJSON.c']
SOURCE_FILES=SOURCES+['remote/LICENSE','remote/Makefile','remote/README.md','core/include/harbor/common.h','core/include/harbor/pty.h','core/include/harbor/persistent.h','core/third_party/cjson/cJSON.h','core/third_party/cjson/LICENSE','docs/api/persistent-sessions.md']

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--linux',action='store_true',help='Build static Linux x86_64/arm64 with Docker and Alpine/musl')
    parser.add_argument('--require-linux',action='store_true',help='Refuse a release manifest missing either static Linux artifact')
    args=parser.parse_args();out=args.out.resolve();out.mkdir(parents=True,exist_ok=True)
    if platform.system()=='Darwin':
        for arch in ['arm64','x86_64']:
            target=out/f'harbor-session-Darwin-{arch}'
            subprocess.run(['xcrun','clang','-arch',arch,'-mmacosx-version-min=13.0','-std=c11','-O2','-DNDEBUG','-Icore/include','-Icore/third_party/cjson',*SOURCES,'-lz','-lutil','-lpthread','-o',str(target)],cwd=ROOT,check=True)
            subprocess.run(['codesign','--force','--sign','-',str(target)],check=True,capture_output=True)
    if args.linux:
        docker=shutil.which('docker') or str(Path.home()/'.docker/bin/docker')
        subprocess.run([docker,'info'],stdout=subprocess.DEVNULL,check=True,timeout=15)
        for arch,linux_arch in [('arm64','arm64'),('x86_64','amd64')]:
            with tempfile.TemporaryDirectory(prefix='hbpt-build-') as directory:
                work=Path(directory)
                for relative in SOURCE_FILES:
                    destination=work/relative;destination.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(ROOT/relative,destination)
                subprocess.run([docker,'run','--rm','--platform',f'linux/{linux_arch}','--mount',f'type=bind,source={work},target=/src','-w','/src/remote','alpine:3.21','sh','-ec','apk add --no-cache build-base zlib-dev zlib-static; make STATIC=1 CC=cc'],check=True)
                binary=work/'remote/harbor-session';data=binary.read_bytes()
                if not data.startswith(b'\x7fELF'):raise RuntimeError('Expected Linux ELF artifact')
                shutil.copy2(binary,out/f'harbor-session-Linux-{arch}')
    artifacts=[]
    for system in ['Darwin','Linux']:
        for arch in ['arm64','x86_64']:
            file=out/f'harbor-session-{system}-{arch}'
            if file.exists():
                artifacts.append(dict(os=system,arch=arch,file=file.name,sha256=hashlib.sha256(file.read_bytes()).hexdigest()))
            elif args.require_linux and system=='Linux':raise RuntimeError(f'Missing static artifact: {file.name}; build with --linux')
    if not artifacts:raise RuntimeError('No supported host artifacts built')
    source=out/'harbor-session-source.tar.gz'
    with tarfile.open(source,'w:gz') as archive:
        for name in SOURCE_FILES:archive.add(ROOT/name,arcname=name)
    manifest=dict(version='0.1.0',protocol=1,source_url='https://github.com/nian0114/Harbor/tree/main/remote',source_file=source.name,source_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),artifacts=artifacts)
    (out/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
    print(out/'manifest.json')

if __name__=='__main__':main()
