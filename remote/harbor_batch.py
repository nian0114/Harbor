"""Run a manually assigned batch job and report terminal 429 failures."""
import email.utils
import json
import math
import re
import subprocess
import sys
import time
import uuid


def opencode_limit(event):
    error = event.get("error")
    if not isinstance(error, dict) or error.get("name") != "APIError":
        return None
    data = error.get("data")
    if not isinstance(data, dict) or data.get("statusCode") != 429 or data.get("isRetryable") is not True:
        return None
    try:
        reason = json.loads(data["responseBody"])["error"]
        if reason.get("code", reason.get("type")) != "rate_limit_exceeded":
            return None
    except (KeyError, ValueError, TypeError, AttributeError, RecursionError):
        return None
    try:
        value = data["responseHeaders"]["retry-after"].strip()
        seconds = int(value) if value.isdecimal() else math.ceil(
            email.utils.parsedate_to_datetime(value).timestamp() - time.time())
        if 0 < seconds <= 31536000:
            return [str(seconds)]
    except (KeyError, ValueError, TypeError, AttributeError, OverflowError, OSError):
        pass
    return []


def codebuddy_limit(event):
    errors = event.get("errors")
    return (event.get("type") == "result" and event.get("subtype") == "error_during_execution"
            and event.get("is_error") is True
            and isinstance(errors, list) and len(errors) == 1 and isinstance(errors[0], str)
            and re.fullmatch(r"429 rate_limit_exceeded(?: \([0-9a-f-]+/[0-9a-f-]+\))?", errors[0]) is not None)


def run(tool, work, ticket, board, args):
    task = subprocess.run([*board, "task", str(work)], stdout=subprocess.PIPE, timeout=10)
    reply = json.loads(task.stdout)
    current = (reply.get("task") or {}).get("ticket") or {}
    if (task.returncode or reply.get("ok") is not True or
            uuid.UUID(current["id"]) != ticket or uuid.UUID(current["workID"]) != work):
        raise ValueError("stale assignment")

    limited = False
    started = False
    retry = []
    prefix = {"codex": ["codex", "exec", "--json"],
              "codebuddy": ["codebuddy", "--print", "--verbose", "--output-format", "stream-json"],
              "opencode": ["opencode", "run", "--format", "json"]}[tool]
    with subprocess.Popen([*prefix, *args], stdout=subprocess.PIPE) as child:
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
            if tool == "codebuddy":
                if kind == "result":
                    limited = codebuddy_limit(event)
                continue
            if tool == "opencode":
                if kind == "error":
                    retry = opencode_limit(event)
                    limited = retry is not None
                continue
            if kind == "turn.started":
                started, limited = True, False
            elif kind in ("turn.failed", "turn.completed"):
                error = event.get("error")
                limited = (started and kind == "turn.failed" and isinstance(error, dict) and
                           error.get("message") == "exceeded retry limit, last status: 429 Too Many Requests")
                started = False
        status = child.wait()
    # CodeBuddy 2.191.1 exits zero even for an error result.
    if limited and (status > 0 or (tool == "codebuddy" and status == 0)):
        try:
            subprocess.run([*board, tool+"Limit", str(ticket), *retry], check=True,
                           stdout=subprocess.DEVNULL, timeout=10)
        except (OSError, subprocess.SubprocessError):
            print("Harbor could not confirm cooldown", file=sys.stderr)
    return status if status >= 0 else 128 - status


if __name__ == "__main__":
    try:
        split = sys.argv.index("--", 5)
        raise SystemExit(run(sys.argv[1], uuid.UUID(sys.argv[2]), uuid.UUID(sys.argv[3]),
                             sys.argv[4:split], sys.argv[split+1:]))
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError):
        sys.exit("Check assignment and arguments: harbor_batch.py TOOL WORK TICKET BOARD [OPTIONS] -- [ARGS]")
