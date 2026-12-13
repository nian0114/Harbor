"""Compare complete RDP directory trees, including empty directories."""
import argparse
import hashlib
import json
from pathlib import Path
import stat
import subprocess
import tempfile
import unicodedata


def manifest(root):
    rows = {}

    def visit(path):
        info = path.lstat()
        key = unicodedata.normalize("NFC", path.relative_to(root).as_posix())
        if key in rows:
            raise ValueError(f"ambiguous normalized path {key!r}")
        if stat.S_ISDIR(info.st_mode):
            rows[key] = {"type": "directory"}
            for child in sorted(path.iterdir()):
                visit(child)
        elif stat.S_ISREG(info.st_mode):
            digest = hashlib.sha256()
            with path.open("rb") as stream:
                for chunk in iter(lambda: stream.read(1024*1024), b""):
                    digest.update(chunk)
            end = path.lstat()
            if (info.st_ino, info.st_size, info.st_mtime_ns) != (end.st_ino, end.st_size, end.st_mtime_ns):
                raise ValueError(f"changed during hashing {key!r}")
            rows[key] = {"type": "file", "bytes": info.st_size, "sha256": digest.hexdigest()}
        else:
            raise ValueError(f"unsupported entry {key!r}")

    visit(root)
    return rows


def compare(source, returned):
    if source.samefile(returned):
        raise ValueError("expected distinct source and returned paths")
    expected, actual = manifest(source), manifest(returned)
    mismatches = [key for key in sorted(expected.keys() | actual.keys())
                  if expected.get(key) != actual.get(key)]
    print(json.dumps(dict(expected=expected, actual=actual, mismatches=mismatches), ensure_ascii=False))
    if mismatches:
        raise SystemExit(1)


def fixture(root, mib):
    root.mkdir()
    (root / "empty" / "nested").mkdir(parents=True)
    (root / "zero.txt").touch()
    (root / "literal \ufffd.txt").write_bytes(b"Literal replacement character\n")
    (root / "\u4e2d\u6587 space").mkdir()
    (root / "\u4e2d\u6587 space" / "cafe\u0301 \U0001f30a.txt").write_bytes(b"Unicode\n")
    with (root / "multi chunk.bin").open("xb") as stream:
        for i in range(mib):
            stream.write(hashlib.shake_256(str(i).encode()).digest(1024*1024))
        stream.write(b"tail")


def loopback(tool, mib):
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp).resolve()
        for case in ("directories", "zero-bytes"):
            empty = base / case
            (empty / "nested" / "empty").mkdir(parents=True)
            if case == "zero-bytes":
                (empty / "nested" / "blank.txt").touch()
            middle, returned = base / (case+"-middle"), base / (case+"-returned")
            for start, end in ((empty, middle), (middle, returned)):
                before = manifest(base)
                subprocess.run([tool, start, end, "cancel-before-publish"], check=True)
                if manifest(base) != before:
                    raise RuntimeError("cancelled empty tree modified the destination")
                subprocess.run([tool, start, end, "transfer"], check=True)
                compare(empty, end)
        source, middle, returned = (base / name for name in ("source", "middle", "returned"))
        fixture(source, mib)
        for start, end in ((source, middle), (middle, returned)):
            before = set(base.iterdir())
            subprocess.run([tool, start, end, "cancel"], check=True)
            if set(base.iterdir()) != before:
                raise RuntimeError("interrupted transfer left staging or published data")
            subprocess.run([tool, start, end, "transfer"], check=True)
            compare(start, end)
        compare(source, returned)
        (returned / "zero.txt").write_bytes(b"existing")
        before = manifest(base)
        conflict = subprocess.run([tool, source, returned, "transfer"])
        if conflict.returncode != 1 or before != manifest(base):
            raise RuntimeError("existing destination was not preserved")


def main():
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--loopback", type=Path)
    mode.add_argument("--compare", nargs=2, type=Path, metavar=("SOURCE", "RETURNED"))
    mode.add_argument("--fixture", type=Path)
    parser.add_argument("--mib", type=int, default=3)
    args = parser.parse_args()
    if not 2 <= args.mib <= 4096:
        parser.error("fixture size must be 2 to 4096 MiB")
    if args.loopback:
        loopback(args.loopback, args.mib)
    elif args.compare:
        compare(*args.compare)
    else:
        fixture(args.fixture, args.mib)
        print(json.dumps(manifest(args.fixture), ensure_ascii=False))


if __name__ == "__main__":
    main()
