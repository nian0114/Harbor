"""Run a manually assigned Codex job and report terminal 429 failures."""
import json
import subprocess
import sys
import uuid


def run(work, ticket, board, args):
    task = subprocess.run([*board, "task", str(work)], stdout=subprocess.PIPE, timeout=10)
    reply = json.loads(task.stdout)
    current = (reply.get("task") or {}).get("ticket") or {}
    if (task.returncode or reply.get("ok") is not True or
            uuid.UUID(current["id"]) != ticket or uuid.UUID(current["workID"]) != work):
        raise ValueError("stale assignment")

    limited = False
    started = False
    with subprocess.Popen(["codex", "exec", "--json", *args], stdout=subprocess.PIPE) as child:
        for line in child.stdout:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if len(line) > 65536:
                continue
            try:
                event = json.loads(line)
            except (ValueError, RecursionError):
                continue
            if not isinstance(event, dict):
                continue
            kind = event.get("type")
            if kind == "turn.started":
                started, limited = True, False
            elif kind in ("turn.failed", "turn.completed"):
                error = event.get("error")
                limited = (started and kind == "turn.failed" and isinstance(error, dict) and
                           error.get("message") == "exceeded retry limit, last status: 429 Too Many Requests")
                started = False
        status = child.wait()
    if limited and status > 0:
        try:
            subprocess.run([*board, "codexLimit", str(ticket)], check=True,
                           stdout=subprocess.DEVNULL, timeout=10)
        except (OSError, subprocess.SubprocessError):
            print("Harbor could not confirm cooldown", file=sys.stderr)
    return status if status >= 0 else 128 - status


if __name__ == "__main__":
    try:
        split = sys.argv.index("--", 4)
        raise SystemExit(run(uuid.UUID(sys.argv[1]), uuid.UUID(sys.argv[2]),
                             sys.argv[3:split], sys.argv[split+1:]))
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError):
        sys.exit("Check assignment and arguments: harbor_codex.py WORK TICKET BOARD [OPTIONS] -- [CODEX EXEC ARGS]")
