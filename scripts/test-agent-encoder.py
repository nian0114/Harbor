"""Build the test-only VT sender and inspect its HAV2/H.264 output."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile


def require(ok, message):
    if not ok:
        raise ValueError(message)


class Bits:
    def __init__(self, nal):
        self.data = nal[1:128].replace(b"\0\0\3", b"\0\0")
        self.offset = 0

    def read(self, count=1):
        value = 0
        for _ in range(count):
            i, j = divmod(self.offset, 8)
            value = value * 2 + ((self.data[i] >> (7-j)) & 1)
            self.offset += 1
        return value

    def ue(self):
        zeros = 0
        while not self.read():
            zeros += 1
            require(zeros <= 31, "invalid Exp-Golomb")
        return (1 << zeros) - 1 + self.read(zeros)


def check_sps(nal, fps, dimensions):
    b = Bits(nal)
    require(b.read(8) == 100, "expected High Profile")
    b.read(8)
    level = b.read(8)
    require(level == {30: 41, 60: 42, 120: 51}[fps], f"unexpected level {level}")
    b.ue()
    require((b.ue(), b.ue(), b.ue()) == (1, 0, 0), "expected 8-bit 4:2:0")
    b.read()
    require(not b.read(), "custom scaling matrix unsupported in fixture")
    b.ue()
    order = b.ue()
    if order == 0:
        b.ue()
    elif order == 1:
        b.read()
        b.ue()
        b.ue()
        for _ in range(b.ue()):
            b.ue()
    b.ue()
    b.read()
    w, h = (b.ue()+1)*16, (b.ue()+1)*16
    require(b.read(), "interlaced")
    b.read()
    if b.read():
        w -= 2*(b.ue()+b.ue())
        h -= 2*(b.ue()+b.ue())
    require((w, h) == dimensions, "unexpected SPS dimensions")
    require(b.read(), "missing VUI")
    if b.read() and b.read(8) == 255:
        b.read(32)
    if b.read():
        b.read()
    require(b.read(), "missing video signal type")
    b.read(3)
    require(not b.read() and b.read() and b.read(24) == 0x010101, "expected limited BT.709")


def inspect(stream, fps, seconds, force, resize, stationary):
    require(stream.read(16) == struct.pack("<4sHBBHHHH", b"HAV2", 16, 1, 2, 1920, 1080, fps, 0),
            "bad preamble")
    total = previous = 0
    keys = []
    changes = (fps*seconds//3+1, 2*fps*seconds//3+1) if resize else ()
    frames = 2 if stationary else fps*seconds
    for serial in range(1, frames+1):
        header = stream.read(48)
        magic, size, flags, codec, fmt, w, h, rects, seq, capture, encoded, length, reserved = (
            struct.unpack("<4sHHBBHHHQQQII", header))
        dimensions = (1280, 720) if resize and changes[0] <= serial < changes[1] else (1920, 1080)
        key = flags & 1
        if stationary:
            require(flags == (1 if serial == 1 else 5), "bad static refresh flags")
            require(serial == 1 or capture-previous >= 500_000_000, "early static refresh")
        else:
            require(flags == 3 if serial in changes else flags == key, "bad resize key")
        require((magic, size, codec, fmt, w, h, rects, seq, reserved) ==
                (b"HAV2", 48, 1, 2, *dimensions, 0, 1 if stationary else serial, 0), "bad frame header")
        require(previous <= capture <= encoded and 0 < length <= 16*1024**2, "bad time or size")
        previous = capture
        data = stream.read(length)
        require(len(data) == length and data.startswith(b"\0\0\0\1"), "bad Annex B framing")
        total += length
        types = set()
        for unit in data.split(b"\0\0\0\1")[1:]:
            kind = unit[0] & 31
            types.add(kind)
            if kind == 7:
                check_sps(unit, fps, dimensions)
            elif kind in (1, 5):
                bits = Bits(unit)
                bits.ue()
                slice_type = bits.ue()
                require(slice_type in (0, 2, 5, 7), f"unexpected slice {slice_type}")
        require(types & {1, 5} and key == (5 in types), "invalid access unit")
        if key:
            require({7, 8} <= types, "missing IDR parameter sets")
            keys.append(serial)
    require(not stream.read(1) and 1 in keys and (not force or force in keys), "bad end or missing IDR")
    print(json.dumps(dict(fps=fps, frames=frames, idr=keys, payloadMbps=total*8/seconds/1e6)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--fps", type=int, choices=(30, 60, 120), default=120)
    parser.add_argument("--seconds", type=int, default=2)
    parser.add_argument("--output", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--resize", action="store_true")
    mode.add_argument("--static", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        tool = Path(temp)/"encode"
        output = args.output or Path(temp)/"test.hav2"
        subprocess.run(["clang", "-O2", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                        "-mmacosx-version-min=13.0", "-framework", "VideoToolbox",
                        "-framework", "CoreVideo", "-framework", "CoreMedia", "-framework",
                        "Foundation", root/"macos/Tests/AgentVideoEncoder/main.m", "-o", tool],
                       check=True)
        force = 0 if args.static else args.fps//2+1
        env = dict(os.environ, HARBOR_VIDEO_RESIZE=str(int(args.resize)),
                   HARBOR_VIDEO_SCENE="static" if args.static else "drag")
        subprocess.run([tool, output, str(args.fps), str(args.seconds), str(args.fps//3),
                        str(force)], check=True, env=env)
        with output.open("rb") as stream:
            inspect(stream, args.fps, args.seconds, force, args.resize, args.static)


if __name__ == "__main__":
    main()
