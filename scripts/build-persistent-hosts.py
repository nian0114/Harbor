#!/usr/bin/env python3
"""Build verified macOS and glibc-independent Linux persistent-session hosts."""
import argparse
import hashlib
import io
import json
import os
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT/'remote'))
from artifacts import LINUX, verify_static_elf

SOURCES = ['remote/session_host.c','core/src/pty.c','core/src/persistent.c','core/third_party/cjson/cJSON.c']
SOURCE_FILES = SOURCES+['remote/LICENSE','remote/Makefile','remote/README.md','remote/artifacts.py',
    'remote/tests/test_host.py','remote/tests/test_artifacts.py','core/include/harbor/common.h',
    'core/include/harbor/pty.h','core/include/harbor/persistent.h','core/third_party/cjson/cJSON.h',
    'core/third_party/cjson/LICENSE','docs/api/persistent-sessions.md','docs/dev/linux-compatibility.md']
ZIG_VERSION = '0.14.1'
ZIG_HASHES = {
    'aarch64-macos':'39f3dc5e79c22088ce878edc821dedb4ca5a1cd9f5ef915e9b3cc3053e8faefa',
    'x86_64-macos':'b0f8bdfb9035783db58dd6c19d7dea89892acc3814421853e5752fe4573e5f43',
    'aarch64-linux':'f7a654acc967864f7a050ddacfaa778c7504a0eca8d2b678839c21eea47c992b',
    'x86_64-linux':'24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c',
}

def bootstrap_zig(cache):
    machine = {'arm64':'aarch64','aarch64':'aarch64','amd64':'x86_64','x86_64':'x86_64'}.get(platform.machine().lower())
    system = {'Darwin':'macos','Linux':'linux'}.get(platform.system())
    key = f'{machine}-{system}'
    if key not in ZIG_HASHES:
        raise RuntimeError('No pinned Zig toolchain for this build machine; pass --zig or --docker')
    name = f'zig-{key}-{ZIG_VERSION}'
    archive = cache/(name+'.tar.xz')
    if not archive.is_file() or hashlib.sha256(archive.read_bytes()).hexdigest() != ZIG_HASHES[key]:
        temporary = archive.with_suffix('.download')
        try:
            with urllib.request.urlopen(f'https://ziglang.org/download/{ZIG_VERSION}/{archive.name}',timeout=60) as response:
                with temporary.open('wb') as output: shutil.copyfileobj(response,output)
            if hashlib.sha256(temporary.read_bytes()).hexdigest() != ZIG_HASHES[key]:
                raise RuntimeError('Zig SHA256 mismatch')
            temporary.replace(archive)
        finally: temporary.unlink(missing_ok=True)
    # Only execute an extraction from the pinned archive, never a stale cache.
    with tempfile.TemporaryDirectory(prefix='zig-toolchain-',dir=cache) as directory:
        with tarfile.open(archive) as source:
            for member in source.getmembers():
                if member.name.startswith('/') or '..' in Path(member.name).parts or not (member.isfile() or member.isdir()):
                    raise RuntimeError('Unsafe Zig archive')
            source.extractall(directory)
        root = cache/name
        if root.exists(): shutil.rmtree(root)
        shutil.move(str(Path(directory)/name),root)
    return str(root/'zig')

ZLIB_VERSION = '1.3.1'
ZLIB_SHA256 = '9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23'
ZLIB_SOURCES = ['adler32.c','compress.c','crc32.c','deflate.c','infback.c','inffast.c','inflate.c',
                'inftrees.c','trees.c','uncompr.c','zutil.c']

def run(command, **kwargs):
    subprocess.run([str(value) for value in command],check=True,**kwargs)

def zlib_source(cache, supplied):
    if supplied:
        root = supplied.resolve()
        if not (root/'zlib.h').is_file() or not (root/'LICENSE').is_file():
            raise RuntimeError('--zlib-source must contain zlib sources and LICENSE')
        return root
    cache.mkdir(parents=True,exist_ok=True)
    archive = cache/f'zlib-{ZLIB_VERSION}.tar.gz'
    if not archive.is_file() or hashlib.sha256(archive.read_bytes()).hexdigest() != ZLIB_SHA256:
        temporary = archive.with_suffix('.download')
        try:
            with urllib.request.urlopen(f'https://zlib.net/fossils/{archive.name}',timeout=30) as response:
                with temporary.open('wb') as output:
                    shutil.copyfileobj(response,output)
            if hashlib.sha256(temporary.read_bytes()).hexdigest() != ZLIB_SHA256:
                raise RuntimeError('zlib SHA256 mismatch')
            temporary.replace(archive)
        finally:
            temporary.unlink(missing_ok=True)
    root = cache/f'zlib-{ZLIB_VERSION}'
    # Re-extract the verified archive into an empty directory. Never reuse an
    # unverified extraction or follow archive links outside the staging area.
    with tempfile.TemporaryDirectory(prefix='zlib-',dir=cache) as directory:
        with tarfile.open(archive) as source:
            members = source.getmembers()
            for member in members:
                parts = Path(member.name).parts
                if member.name.startswith('/') or '..' in parts or not (member.isfile() or member.isdir()):
                    raise RuntimeError('Unsafe zlib source archive')
            source.extractall(directory)
        if root.exists(): shutil.rmtree(root)
        shutil.move(str(Path(directory)/root.name),root)
    return root

def build_zig(zig, arch, target, zlib, cache):
    spec = LINUX[arch]
    environment = dict(os.environ,ZIG_GLOBAL_CACHE_DIR=str(cache/'zig-global'),
                       ZIG_LOCAL_CACHE_DIR=str(cache/('zig-'+arch)))
    run([zig,'cc','-target',spec['target'],'-mcpu='+spec['cpu'],'-std=c11','-O2','-s','-static',
         '-D_GNU_SOURCE','-D_FILE_OFFSET_BITS=64','-DNDEBUG','-ffunction-sections','-fdata-sections',
         '-Wl,--gc-sections','-Icore/include','-Icore/third_party/cjson','-I'+str(zlib),
         *SOURCES,*[zlib/name for name in ZLIB_SOURCES],'-lutil','-lpthread','-o',target],cwd=ROOT,env=environment)
    return verify_static_elf(target,arch)

def build_docker(docker, arch, target):
    run([docker,'info'],stdout=subprocess.DEVNULL,timeout=15)
    with tempfile.TemporaryDirectory(prefix='hbpt-build-') as directory:
        work = Path(directory)
        for relative in SOURCE_FILES:
            destination = work/relative;destination.parent.mkdir(parents=True,exist_ok=True)
            shutil.copy2(ROOT/relative,destination)
        run([docker,'run','--rm','--platform','linux/'+LINUX[arch]['docker'],
             '--mount',f'type=bind,source={work},target=/src','-w','/src/remote','alpine:3.21',
             'sh','-ec','apk add --no-cache build-base zlib-dev zlib-static; make STATIC=1 CC=cc'])
        shutil.copy2(work/'remote/harbor-session',target)
    result = verify_static_elf(target,arch)
    # Docker's native compiler has its own kernel/CPU defaults. Do not attach
    # the explicitly configured Zig compatibility claims to this build.
    result.update(cpu='compiler-default',kernel_target=None)
    return result

def source_archive(path, zlib):
    with tarfile.open(path,'w:gz') as archive:
        for name in SOURCE_FILES: archive.add(ROOT/name,arcname=name)
        if zlib: archive.add(zlib,arcname='third_party/zlib')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--linux',dest='linux',action='store_true',default=True,help='Build static Linux hosts (default)')
    parser.add_argument('--no-linux',dest='linux',action='store_false',help='Developer-only: omit Linux hosts')
    parser.add_argument('--docker',action='store_true',help='Use Docker/Alpine instead of the pinned Zig toolchain')
    parser.add_argument('--linux-arch',action='append',choices=LINUX,help='Repeat to select Linux targets; default all five supported architectures')
    parser.add_argument('--zig',type=Path,help='Verified Zig executable; supports Linux cross-builds directly from macOS')
    parser.add_argument('--zlib-source',type=Path,help='Explicit local zlib source; otherwise download the SHA256-pinned release')
    parser.add_argument('--cache',type=Path,default=ROOT/'.cache/persistent-host-tools')
    parser.add_argument('--require-linux',action='store_true',help='Refuse missing or dynamically linked Linux x86_64/arm64 hosts')
    args = parser.parse_args()
    out = args.out.resolve();out.mkdir(parents=True,exist_ok=True)
    cache = args.cache.resolve();cache.mkdir(parents=True,exist_ok=True)
    targets = args.linux_arch or list(LINUX)
    if args.linux_arch and not args.linux: parser.error('--linux-arch requires --linux')
    if args.zig and args.docker: parser.error('--zig and --docker are mutually exclusive')
    docker = shutil.which('docker') if args.docker else None
    if args.docker and not docker: parser.error('--docker requires Docker')
    zig = str(args.zig.resolve()) if args.zig else bootstrap_zig(cache) if args.linux and not args.docker else None
    zlib = zlib_source(cache,args.zlib_source) if args.linux and zig else None
    with tempfile.TemporaryDirectory(prefix='hbpt-release-',dir=out.parent) as directory:
        stage = Path(directory);metadata = {}
        if platform.system() == 'Darwin':
            for arch in ['arm64','x86_64']:
                target = stage/f'harbor-session-Darwin-{arch}'
                run(['xcrun','clang','-arch',arch,'-mmacosx-version-min=13.0','-std=c11','-O2','-DNDEBUG',
                     '-Icore/include','-Icore/third_party/cjson',*SOURCES,'-lz','-lutil','-lpthread','-o',target],cwd=ROOT)
                run(['codesign','--force','--sign','-',target],capture_output=True)
                metadata[target.name] = dict(macos_min='13.0')
        if args.linux:
            for arch in dict.fromkeys(targets):
                target = stage/f'harbor-session-Linux-{arch}'
                metadata[target.name] = build_zig(zig,arch,target,zlib,cache) if zig else build_docker(docker,arch,target)
        if args.require_linux:
            for arch in ['x86_64','arm64']:
                if f'harbor-session-Linux-{arch}' not in metadata:
                    raise RuntimeError(f'Missing static Linux {arch} artifact; use --linux --zig /path/to/zig')
        if not metadata: raise RuntimeError('No supported host artifacts built')
        artifacts = []
        for name, requirements in sorted(metadata.items()):
            os_name,arch = name.removeprefix('harbor-session-').split('-',1)
            artifacts.append(dict(os=os_name,arch=arch,file=name,
                sha256=hashlib.sha256((stage/name).read_bytes()).hexdigest(),requirements=requirements))
        source = stage/'harbor-session-source.tar.gz';source_archive(source,zlib)
        if zlib: shutil.copy2(zlib/'LICENSE',stage/'zlib-LICENSE.txt')
        manifest = dict(version='0.1.0',protocol=1,source_url='https://github.com/nian0114/Harbor/tree/main/remote',
                        source_file=source.name,source_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),artifacts=artifacts)
        (stage/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
        for file in stage.iterdir():
            if file.name != 'manifest.json': shutil.copy2(file,out/file.name)
        temporary = out/'manifest.json.tmp';shutil.copy2(stage/'manifest.json',temporary);temporary.replace(out/'manifest.json')
    print(out/'manifest.json')

if __name__ == '__main__': main()
