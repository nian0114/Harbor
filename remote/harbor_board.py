"""Harbor Board v1 over an existing SSH exec channel (POSIX, Python 3)."""
import argparse
import json
import os
import select
import socket
import stat
import struct
import sys
import tempfile
import time
import uuid


LIMIT = 2 * 1024 * 1024


def frame(data):
    if not 0 < len(data) <= LIMIT:
        raise ValueError("frame size")
    return struct.pack("!I", len(data)) + data


class ChannelClosed(Exception):
    pass


def read_frame(fd, *, watch_stdin=False):
    deadline = time.monotonic() + 10
    inputs = [fd, 0] if watch_stdin else [fd]

    def exact(size):
        result = bytearray()
        while len(result) < size:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError()
            readable = select.select(inputs, [], [], remaining)[0]
            if watch_stdin and 0 in readable:
                raise ChannelClosed()
            if not readable:
                raise TimeoutError()
            chunk = os.read(fd, size - len(result))
            if not chunk:
                raise EOFError()
            result.extend(chunk)
        return bytes(result)

    length, = struct.unpack("!I", exact(4))
    if not 0 < length <= LIMIT:
        raise ValueError("frame size")
    return exact(length)


def send(data):
    sys.stdout.buffer.write(frame(data))
    sys.stdout.buffer.flush()


def serve():
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix=".hb-", dir=os.path.expanduser("~")) as root:
        path = os.path.join(root, "board")
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
            listener.bind(path)
            os.chmod(path, 0o600)
            listener.listen(4)
            send(json.dumps({"version": 1, "socket": path}).encode())
            while True:
                readable, _, _ = select.select([0, listener], [], [])
                if 0 in readable:
                    # No unsolicited data is allowed between requests.
                    if os.read(0, 1):
                        raise ValueError("unexpected reply")
                    return
                client, _ = listener.accept()
                with client:
                    try:
                        request = read_frame(client.fileno(), watch_stdin=True)
                    except ChannelClosed:
                        if os.read(0, 1):
                            raise ValueError("unexpected reply")
                        return
                    except (ValueError, EOFError, OSError):
                        continue
                    send(request)
                    reply = read_frame(0)
                    try:
                        client.settimeout(5)
                        client.sendall(frame(reply))
                    except OSError:
                        # Keep framing aligned after an interrupted client.
                        continue


def request(args):
    root = os.lstat(os.path.dirname(args.socket))
    endpoint = os.lstat(args.socket)
    if (not stat.S_ISDIR(root.st_mode) or not stat.S_ISSOCK(endpoint.st_mode)
            or any(item.st_uid != os.geteuid() or item.st_mode & 0o077 for item in (root, endpoint))):
        raise ValueError("private socket required")
    message = {"version": 1, "operation": args.operation}
    if args.operation == "post":
        data = sys.stdin.buffer.read(LIMIT + 1)
        if len(data) > LIMIT:
            raise ValueError("post size")
        message["post"] = json.loads(data)
    if args.id:
        message["id"] = str(args.id)
    if args.after:
        message["after"] = str(args.after)
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(5)
        client.connect(args.socket)
        client.sendall(frame(json.dumps(message, ensure_ascii=False).encode()))
        reply = read_frame(client.fileno())
    sys.stdout.buffer.write(reply + b"\n")
    return 0 if json.loads(reply).get("ok") is True else 1


def main():
    if sys.argv[1:] == ["--stdio"]:
        serve()
        return 0
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", required=True)
    parser.add_argument("operation", choices=("hello", "status", "task", "list", "pending", "read", "ack", "post"))
    parser.add_argument("id", nargs="?", type=uuid.UUID)
    parser.add_argument("--after", type=uuid.UUID)
    args = parser.parse_args()
    if (args.id is not None) != (args.operation in ("task", "read", "ack")):
        parser.error("task, read and ack require one UUID")
    if args.after and args.operation not in ("list", "pending"):
        parser.error("--after requires list or pending")
    return request(args)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, EOFError, RecursionError, AttributeError):
        sys.exit("Harbor Board channel unavailable or invalid request")
