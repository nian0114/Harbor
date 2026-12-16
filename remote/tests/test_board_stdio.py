import hashlib
import json
import os
import select
import shlex
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import harbor_board as board
import harbor_batch as batch


class BoardStdioTests(unittest.TestCase):
    def test_codebuddy_rate_limit_requires_final_error(self):
        final = dict(type="result", subtype="error_during_execution", is_error=True,
                     errors=["429 rate_limit_exceeded (abc123/abcd-1234)"])
        self.assertTrue(batch.codebuddy_limit(final))
        for change in [dict(type="assistant"), dict(is_error=False), dict(subtype="success"),
                       dict(errors=["429 insufficient_quota"]), dict(errors=["429"]),
                       dict(errors=["quoted example: 429 rate_limit_exceeded"])]:
            self.assertFalse(batch.codebuddy_limit({**final, **change}))

    def setUp(self):
        home = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(home.cleanup)
        self.command = [sys.executable, "-I", board.__file__]
        self.bridge = subprocess.Popen(self.command + ["--stdio"], env=dict(os.environ, HOME=home.name),
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self.stop)
        ready = json.loads(board.read_frame(self.bridge.stdout.fileno()))
        self.assertEqual(ready["version"], 1)
        self.path = Path(ready["socket"])
        self.assertEqual(self.path.parent.parent, Path(home.name))
        self.assertEqual(self.path.parent.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)

    def stop(self):
        self.bridge.stdin.close()
        try:
            self.bridge.wait(timeout=3)
        finally:
            if self.bridge.poll() is None:
                self.bridge.kill()
                self.bridge.wait()
            self.bridge.stdout.close()

    def test_cli(self):
        for operation in ("hello", "pending", "post", "ack"):
            command = self.command + ["--socket", str(self.path), operation]
            expected = {"version": 1, "operation": operation}
            if operation == "ack":
                expected["id"] = str(uuid.uuid4())
                command.append(expected["id"])
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as client:
                if operation == "post":
                    expected["post"] = {"summary": "hello"}
                    client.stdin.write(json.dumps(expected["post"]).encode())
                    client.stdin.close()
                self.assertEqual(json.loads(board.read_frame(self.bridge.stdout.fileno())), expected)
                reply = board.frame(b'{"ok":true}')
                for part in (reply[:2], reply[2:6], reply[6:]):
                    self.bridge.stdin.write(part)
                    self.bridge.stdin.flush()
                self.assertEqual(client.wait(timeout=3), 0)
                self.assertEqual(json.loads(client.stdout.read()), {"ok": True})
        self.bridge.stdin.close()
        self.assertEqual(self.bridge.wait(timeout=3), 0)
        self.assertFalse(self.path.parent.exists())

    def test_claude_requires_explicit_prompt_and_current_confirmed_work(self):
        work = str(uuid.uuid4())
        settings = json.loads(subprocess.check_output(
            self.command + ["--socket", str(self.path), "claude-settings", work]))
        hook = shlex.split(settings["hooks"]["UserPromptSubmit"][0]["hooks"][0]["command"])
        def run(prompt):
            return subprocess.check_output(hook, timeout=3, input=json.dumps(
                {"hook_event_name": "UserPromptSubmit", "prompt": prompt}).encode())
        self.assertEqual(run("Harbor task draft"), b"")
        for data in (b'{', b'[]', b'{"hook_event_name":"UserPromptSubmit"}',
                     b'{"hook_event_name":"UserPromptSubmit","prompt":"Harbor task"}' + b' ' * board.LIMIT):
            output = subprocess.check_output(hook, timeout=3, input=data)
            self.assertEqual(json.loads(output)["decision"], "block")
        for ticket in (None, {"ownerConfirmed": False, "workID": work},
                       {"ownerConfirmed": True, "workID": None},
                       {"ownerConfirmed": True, "workID": str(uuid.uuid4())}):
            with subprocess.Popen(hook, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as client:
                client.stdin.write(b'{"hook_event_name":"UserPromptSubmit","prompt":"Harbor task"}')
                client.stdin.close()
                self.assertEqual(json.loads(board.read_frame(self.bridge.stdout.fileno())),
                                 {"version": 1, "operation": "task", "id": work})
                reply = {"ok": True, "task": {"ticket": ticket, "workspaceGoal": "private"}}
                self.bridge.stdin.write(board.frame(json.dumps(reply).encode()))
                self.bridge.stdin.flush()
                self.assertEqual(client.wait(timeout=3), 0)
                output = client.stdout.read()
                self.assertEqual(json.loads(output)["decision"], "block")
                self.assertNotIn(b"private", output)
        self.bridge.stdin.close()
        self.assertEqual(self.bridge.wait(timeout=3), 0)
        self.assertEqual(json.loads(run("Harbor task"))["decision"], "block")

    def test_delivery_draft_uses_current_ticket_and_unique_recipients(self):
        peer, reviewer = (str(uuid.uuid4()).upper() for _ in range(2))
        task = dict(channel=str(uuid.uuid4()), peerIDs=[peer],
                    deliveryTargets=[dict(memberIDs=[peer.lower(), reviewer])])
        ticket = dict(id=str(uuid.uuid4()), workID=str(uuid.uuid4()), round=1)
        draft = board.delivery_context(task, ticket)
        self.assertEqual(board.delivery_context(task, ticket), draft)
        self.assertNotIn(str(self.path), json.dumps(draft))
        self.assertIn('"$HARBOR_SSH_BOARD_SOCKET"', draft["command"])
        self.assertEqual(draft["stdin"]["recipients"], [peer, reviewer])
        self.assertEqual(draft["stdin"]["summary"], "")
        ticket.update(id=str(uuid.uuid4()), round=2)
        repair = board.delivery_context(task, ticket)["stdin"]
        self.assertNotEqual(repair["id"], draft["stdin"]["id"])
        self.assertEqual(repair["ticketID"], ticket["id"])
        self.assertEqual(repair["round"], 2)
        ticket["round"] = True
        with self.assertRaises(ValueError):
            board.delivery_context(task, ticket)

    def test_review_hook_reads_evidence_and_routes_repair_without_default_verdict(self):
        work, ticket, author, peer, source = [str(uuid.uuid4()).upper() for _ in range(5)]
        settings = json.loads(subprocess.check_output(
            self.command + ["--socket", str(self.path), "claude-settings", work]))
        hook = shlex.split(settings["hooks"]["UserPromptSubmit"][0]["hooks"][0]["command"])
        task = dict(channel=str(uuid.uuid4()), work=dict(kind="review"), peerIDs=[peer],
                    ticket=dict(id=ticket, workID=work, round=2, ownerConfirmed=True),
                    deliveryTargets=[], repairTarget=dict(memberIDs=[author, peer]),
                    upstreamMessageIDs=[source], pendingInputIDs=[source])

        def exchange(command, payload, expected, reply):
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  env=dict(os.environ, **settings["env"])) as client:
                client.stdin.write(json.dumps(payload).encode())
                client.stdin.close()
                self.assertEqual(json.loads(board.read_frame(self.bridge.stdout.fileno())), expected)
                self.bridge.stdin.write(board.frame(json.dumps(reply).encode()))
                self.bridge.stdin.flush()
                output = client.stdout.read()
                self.assertEqual(client.wait(timeout=3), 0)
                return json.loads(output)

        event = exchange(hook, dict(hook_event_name="UserPromptSubmit", prompt="Harbor task"),
                         dict(version=1, operation="task", id=work.lower()), dict(ok=True, task=task))
        context = event["hookSpecificOutput"]["additionalContext"]
        self.assertNotIn(str(self.path), context)
        assignment = json.loads(context.split(": ", 1)[1])
        delivery = assignment["delivery"]
        post = delivery["stdin"]
        self.assertEqual(post["kind"], "check")
        self.assertEqual(post["ticketID"], ticket)
        self.assertNotIn("result", post)
        self.assertEqual(post["evidence"], [])
        self.assertEqual(post["recipients"], [peer, author])
        read = delivery["read"].replace("<message UUID>", assignment["upstreamMessageIDs"][0])
        message = exchange(["sh", "-c", read], {}, dict(version=1, operation="read", id=source.lower()),
                           dict(ok=True, message=dict(id=source), detail="Missing test"))
        self.assertIn("pendingInputIDs", delivery["instructions"])
        ack = delivery["ack"].replace("<message UUID>", assignment["pendingInputIDs"][0])
        exchange(["sh", "-c", ack], {}, dict(version=1, operation="ack", id=source.lower()), dict(ok=True))
        post.update(result="fail", summary=message["detail"],
                    evidence=[dict(kind="message", location=message["message"]["id"])])
        receipt = exchange(["sh", "-c", delivery["command"]], post, dict(version=1, operation="post", post=post),
                           dict(ok=True, message=dict(id=post["id"])))
        self.assertEqual(receipt["message"]["id"], post["id"])


    def test_claude_settings_installs_state_hooks_for_official_events(self):
        work = str(uuid.uuid4())
        settings = json.loads(subprocess.check_output(
            self.command + ["--socket", str(self.path), "claude-settings", work]))
        events = ("SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                  "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd")
        self.assertEqual(set(settings["hooks"]), set(events))
        self.assertEqual(set(settings["env"]),
                         {"HARBOR_SSH_BOARD_PYTHON", "HARBOR_SSH_BOARD_CLIENT", "HARBOR_SSH_BOARD_SOCKET"})
        prompt = settings["hooks"]["UserPromptSubmit"][0]["hooks"][0]
        self.assertIn("claude-prompt", prompt["command"])
        self.assertEqual(prompt["timeout"], 15)
        self.assertIn(work, shlex.split(prompt["command"]))
        for event in events:
            hooks = settings["hooks"][event][0]["hooks"]
            state = [entry for entry in hooks if "claude-state" in entry["command"]]
            self.assertEqual(len(state), 1, event)
            self.assertEqual(state[0]["timeout"], 2)
            self.assertEqual(shlex.split(state[0]["command"])[-1], "claude-state")
            self.assertNotIn(work, state[0]["command"])
        self.assertEqual(len(settings["hooks"]["UserPromptSubmit"][0]["hooks"]), 2)

    def test_claude_state_forwards_only_minimal_lifecycle_fields(self):
        settings = json.loads(subprocess.check_output(
            self.command + ["--socket", str(self.path), "claude-settings", str(uuid.uuid4())]))
        hook = shlex.split(settings["hooks"]["SessionStart"][0]["hooks"][0]["command"])
        session = "private-session-" + uuid.uuid4().hex
        digest = hashlib.sha256(session.encode("utf-8")).hexdigest()
        cases = [
            ({"hook_event_name": "SessionStart", "session_id": session}, "start"),
            ({"hook_event_name": "UserPromptSubmit", "session_id": session, "prompt": "secret prompt"}, "working"),
            ({"hook_event_name": "PreToolUse", "session_id": session, "tool_input": {"command": "secret"}}, "toolActivity"),
            ({"hook_event_name": "PostToolUse", "session_id": session}, "toolActivity"),
            ({"hook_event_name": "PermissionRequest", "session_id": session}, "permission"),
            ({"hook_event_name": "Notification", "session_id": session, "notification_type": "idle_prompt"}, "idle"),
            ({"hook_event_name": "Notification", "session_id": session, "notification_type": "permission_prompt"}, "permission"),
            ({"hook_event_name": "Notification", "session_id": session, "notification_type": "auth_success"}, "notification"),
            ({"hook_event_name": "Stop", "session_id": session, "last_assistant_message": "secret"}, "completed"),
            ({"hook_event_name": "StopFailure", "session_id": session, "error": "rate_limit"}, "rateLimit"),
            ({"hook_event_name": "StopFailure", "session_id": session, "error": "server_error"}, "unknown"),
            ({"hook_event_name": "Interrupt", "session_id": session}, "unknown"),
            ({"hook_event_name": "SessionEnd", "session_id": session}, "ended"),
        ]
        previous = 0
        for payload, expected in cases:
            payload = dict(payload, cwd="/private/work", transcript_path="/private/transcript.jsonl",
                           agent_id=None)
            with subprocess.Popen(hook, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as client:
                client.stdin.write(json.dumps(payload).encode("utf-8"))
                client.stdin.close()
                request = json.loads(board.read_frame(self.bridge.stdout.fileno()))
                self.assertEqual(request["version"], 1)
                self.assertEqual(request["operation"], "state")
                state = request["state"]
                self.assertEqual(set(state), {"session", "kind", "pid", "start", "name", "sequence"})
                self.assertIsInstance(state["sequence"], int)
                self.assertGreater(state["sequence"], previous)
                previous = state["sequence"]
                self.assertEqual(state["kind"], expected)
                self.assertEqual(state["session"], digest)
                self.assertEqual(state["pid"], os.getpid())
                self.assertTrue(state["name"])
                self.assertTrue(state["start"])
                raw = json.dumps(request)
                for private in ("private-session", "secret prompt", "secret", "/private/", "transcript"):
                    self.assertNotIn(private, raw)
                self.bridge.stdin.write(board.frame(b'{"ok":true}'))
                self.bridge.stdin.flush()
                self.assertEqual(client.wait(timeout=3), 0)
                self.assertEqual(client.stdout.read(), b"")
                self.assertEqual(client.stderr.read(), b"")
        sequence_file = Path(str(self.path) + ".sequence")
        self.assertEqual(sequence_file.stat().st_mode & 0o777, 0o600)
        self.assertGreater(int(sequence_file.read_text()), 0)

    def test_parent_process_uses_command_name_not_truncated_path(self):
        def fake(command, **kwargs):
            self.assertEqual(command[2], "ucomm=")
            return "claude.exe       Tue Dec 15 12:51:15 2026    \n"
        with mock.patch.object(board, "_proc_parent", return_value=None), \
                mock.patch.object(board.subprocess, "check_output", side_effect=fake):
            self.assertEqual(board.parent_process(),
                             (os.getppid(), "claude.exe", "posix:Tue Dec 15 12:51:15 2026"))

    def test_claude_state_ignores_invalid_subagent_oversize_and_unavailable_socket(self):
        settings = json.loads(subprocess.check_output(
            self.command + ["--socket", str(self.path), "claude-settings", str(uuid.uuid4())]))
        hook = shlex.split(settings["hooks"]["Stop"][0]["hooks"][0]["command"])
        invalid = [
            b"{",
            b"[]",
            json.dumps({"hook_event_name": "Stop"}).encode(),
            json.dumps({"hook_event_name": "Stop", "session_id": ""}).encode(),
            json.dumps({"hook_event_name": "Stop", "session_id": "x" * 257}).encode(),
            json.dumps({"hook_event_name": "Stop", "session_id": "s", "agent_id": "sub"}).encode(),
            json.dumps({"hook_event_name": "Unknown", "session_id": "s"}).encode(),
            b'{"hook_event_name":"Stop","session_id":"s"}' + b" " * board.LIMIT,
        ]
        for data in invalid:
            result = subprocess.run(hook, input=data, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, timeout=3)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout, b"")
            self.assertEqual(result.stderr, b"")
        self.assertEqual(select.select([self.bridge.stdout.fileno()], [], [], 0.1)[0], [])
        missing = self.command + ["--socket", str(self.path) + ".missing", "claude-state"]
        result = subprocess.run(missing, input=json.dumps(
            {"hook_event_name": "Stop", "session_id": "s"}).encode(),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=3)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertEqual(result.stderr, b"")

    def test_disconnect_during_partial_request(self):
        with socket.socket(socket.AF_UNIX) as client:
            client.connect(str(self.path))
            client.sendall(board.frame(b"partial")[:-1])
            # Let the bridge enter the payload read before ending the SSH stream.
            time.sleep(0.1)
            self.bridge.stdin.close()
            self.assertEqual(self.bridge.wait(timeout=2), 0)
            self.assertFalse(self.path.parent.exists())
            self.assertEqual(self.bridge.stdout.read(), b"")

    def test_invalid_frames_never_reach_mac(self):
        for length in (0, board.LIMIT+1, 8):
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(2)
                client.connect(str(self.path))
                client.sendall(struct.pack("!I", length))
                client.shutdown(socket.SHUT_WR)
                self.assertEqual(client.recv(1), b"")
        self.bridge.stdin.close()
        self.assertEqual(self.bridge.wait(timeout=3), 0)
        self.assertEqual(self.bridge.stdout.read(), b"")


if __name__ == "__main__":
    unittest.main()
