"""Harbor Board v1 over an existing SSH exec channel (POSIX, Python 3)."""
import argparse
import json
import os
import select
import shlex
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


def exchange(path, message):
    root = os.lstat(os.path.dirname(path))
    endpoint = os.lstat(path)
    if (not stat.S_ISDIR(root.st_mode) or not stat.S_ISSOCK(endpoint.st_mode)
            or any(item.st_uid != os.geteuid() or item.st_mode & 0o077 for item in (root, endpoint))):
        raise ValueError("private socket required")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(5)
        client.connect(path)
        client.sendall(frame(json.dumps(message, ensure_ascii=False).encode()))
        return read_frame(client.fileno())


def claude_settings(args):
    command = " ".join(shlex.quote(part) for part in (
        sys.executable, "-I", os.path.abspath(__file__), "--socket", args.socket,
        "claude-prompt", str(args.id)))
    hook = {"type": "command", "command": command, "timeout": 15}
    env = {"HARBOR_SSH_BOARD_PYTHON": sys.executable, "HARBOR_SSH_BOARD_CLIENT": os.path.abspath(__file__),
           "HARBOR_SSH_BOARD_SOCKET": args.socket}
    print(json.dumps({"env": env, "hooks": {"UserPromptSubmit": [{"hooks": [hook]}]}}))
    return 0


def delivery_context(task, ticket):
    review = task.get("work", {}).get("kind") == "review"
    judge = review and task.get("assignment", {}).get("duty") == "onDemand"
    ticket_id = uuid.UUID(ticket["id"])
    if type(ticket["round"]) is not int or not 1 <= ticket["round"] <= 1000000:
        raise ValueError("invalid round")
    channel = uuid.UUID(task["channel"])
    recipients = list(task["peerIDs"])
    if review and not judge:
        recipients.extend(task.get("judgeIDs", []))
    for target in task["deliveryTargets"]:
        recipients.extend(target["memberIDs"])
    if review and task.get("repairTarget"):
        recipients.extend(task["repairTarget"]["memberIDs"])
    recipients = list(dict.fromkeys(str(uuid.UUID(item)).upper() for item in recipients))
    if len(recipients) > 256:
        raise ValueError("select recipients manually")
    name = "harbor-verdict" if judge else "harbor-check" if review else "harbor-delivery"
    draft = dict(id=str(uuid.uuid5(ticket_id, name)).upper(), channel=str(channel).upper(),
                 workID=ticket["workID"], round=ticket["round"], ticketID=ticket["id"],
                 kind="verdict" if judge else "check" if review else "deliver",
                 audience="members" if recipients else "work", recipients=recipients,
                 summary="", evidence=[], blocker=False)
    client = '"$HARBOR_SSH_BOARD_PYTHON" -I "$HARBOR_SSH_BOARD_CLIENT" --socket "$HARBOR_SSH_BOARD_SOCKET"'
    instructions = "Only after completing the assignment, verify recipients and fill summary. "
    if task.get("pendingInputIDs"):
        instructions += ("For each pendingInputIDs entry, read the message and acknowledge it with ack "
                         "only after processing it. Check that each reply has ok=true. ")
    if review:
        if judge:
            instructions += ("Read the visible reviewMessageIDs and reviewDecisions before setting result to pass or fail. "
                             "If evidence is insufficient, request human assistance instead of guessing. ")
        else:
            instructions += "Read relevant upstreamMessageIDs before setting result to pass, fail or blocked. "
        instructions += ("For any negative result, include supporting evidence, for example "
                         '[{"kind":"message","location":"<reviewed message UUID>"}]. '
                         "Include the repair team when returning work. ")
    return {"command": client + " post", "read": client + " read <message UUID>",
            "ack": client + " ack <message UUID>", "stdin": draft,
            "instructions": instructions + "Send the JSON on stdin. Retry the identical message only if the receipt is missing."}


def claude_prompt(args):
    try:
        data = sys.stdin.buffer.read(LIMIT + 1)
        if len(data) > LIMIT:
            raise ValueError("hook event size")
        event = json.loads(data)
        if event.get("hook_event_name") != "UserPromptSubmit" or not isinstance(event.get("prompt"), str):
            raise ValueError("invalid prompt event")
        if event["prompt"] != "Harbor task":
            return 0
        reply = json.loads(exchange(args.socket, {"version": 1, "operation": "task", "id": str(args.id)}))
        task = reply.get("task") or {}
        ticket = task.get("ticket") or {}
        if (reply.get("ok") is not True or ticket.get("ownerConfirmed") is not True
                or uuid.UUID(ticket.get("workID", "")) != args.id):
            raise ValueError("no current ticket")
        if task.get("channel") and task.get("work", {}).get("kind") in ("execution", "audit", "review"):
            task["delivery"] = delivery_context(task, ticket)
        context = json.dumps(task, ensure_ascii=False, separators=(",", ":"))
        if len(context.encode()) > 64000:
            raise ValueError("use the task command for large assignments")
    except (OSError, ValueError, EOFError, AttributeError, TypeError, KeyError, RecursionError):
        print(json.dumps({"decision": "block", "reason": "Harbor task unavailable. Check the assignment and SSH connection."}))
        return 0
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit",
                      "additionalContext": "Current Harbor assignment (JSON): " + context}}, ensure_ascii=False))
    return 0


def request(args):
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
    reply = exchange(args.socket, message)
    sys.stdout.buffer.write(reply + b"\n")
    return 0 if json.loads(reply).get("ok") is True else 1


def main():
    if sys.argv[1:] == ["--stdio"]:
        serve()
        return 0
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", required=True)
    parser.add_argument("operation", choices=("hello", "status", "task", "list", "pending", "read", "ack", "post",
                                              "claude-settings", "claude-prompt"))
    parser.add_argument("id", nargs="?", type=uuid.UUID)
    parser.add_argument("--after", type=uuid.UUID)
    args = parser.parse_args()
    if (args.id is not None) != (args.operation in ("task", "read", "ack", "claude-settings", "claude-prompt")):
        parser.error("expected one UUID for task, read, ack or Claude hooks only")
    if args.after and args.operation not in ("list", "pending"):
        parser.error("--after requires list or pending")
    if args.operation == "claude-settings":
        return claude_settings(args)
    if args.operation == "claude-prompt":
        return claude_prompt(args)
    return request(args)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, EOFError, RecursionError, AttributeError):
        sys.exit("Harbor Board channel unavailable or invalid request")
