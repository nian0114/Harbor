"""Portable release checks: a Linux host must not need a runtime loader/libc."""
import struct
from pathlib import Path

LINUX = {
    'x86_64': dict(target='x86_64-linux.3.2.0-musl', cpu='baseline', machine=62, bits=64, kernel='3.2', docker='amd64'),
    'arm64': dict(target='aarch64-linux.3.7.0-musl', cpu='baseline', machine=183, bits=64, kernel='3.7', docker='arm64'),
    'armv7': dict(target='arm-linux.3.2.0-musleabihf', cpu='generic+v7a+vfp3d16-neon-d32', machine=40, bits=32, kernel='3.2', docker='arm/v7'),
    'x86': dict(target='x86-linux.3.2.0-musl', cpu='pentiumpro', machine=3, bits=32, kernel='3.2', docker='386'),
    'riscv64': dict(target='riscv64-linux.4.15.0-musl', cpu='baseline', machine=243, bits=64, kernel='4.15', docker='riscv64'),
}

def verify_static_elf(path, arch):
    data = Path(path).read_bytes()
    spec = LINUX[arch]
    def fail(message):
        raise ValueError(f'{path}: {message}')
    if len(data) < 64 or data[:4] != b'\x7fELF' or data[5:7] != b'\x01\x01':
        fail('expected little-endian ELF version 1')
    bits = {1:32, 2:64}.get(data[4])
    if bits != spec['bits'] or struct.unpack_from('<H',data,18)[0] != spec['machine']:
        fail('wrong target architecture')
    if struct.unpack_from('<H',data,16)[0] not in (2,3):
        fail('not an executable')
    if bits == 64:
        entry, offset = struct.unpack_from('<QQ',data,24)
        stride, count = struct.unpack_from('<HH',data,54)
        minimum, dynamic_stride = 56, 16
    else:
        entry, offset = struct.unpack_from('<II',data,24)
        stride, count = struct.unpack_from('<HH',data,42)
        minimum, dynamic_stride = 32, 8
    if not entry or not count or count > 1024 or stride < minimum or offset+stride*count > len(data):
        fail('invalid program headers')
    for index in range(count):
        pos = offset+stride*index
        kind = struct.unpack_from('<I',data,pos)[0]
        if bits == 64:
            start = struct.unpack_from('<Q',data,pos+8)[0]
            length = struct.unpack_from('<Q',data,pos+32)[0]
        else:
            start = struct.unpack_from('<I',data,pos+4)[0]
            length = struct.unpack_from('<I',data,pos+16)[0]
        if start+length > len(data):
            fail('truncated segment')
        if kind == 3:
            fail('PT_INTERP requires a system loader')
        if kind == 2:
            if length % dynamic_stride:
                fail('invalid dynamic table')
            for cursor in range(start,start+length,dynamic_stride):
                tag = struct.unpack_from('<q' if bits == 64 else '<i',data,cursor)[0]
                if tag == 0: break
                if tag == 1: fail('DT_NEEDED requires a shared library')
    if b'GLIBC_' in data:
        fail('contains a glibc version requirement')
    return dict(libc='musl-static', glibc_required=False, cpu=spec['cpu'],
                kernel_target=spec['kernel'], bits=bits)
