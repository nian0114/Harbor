"""Acceptance gates must not turn partial or unverified captures green."""
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import linux_capture as capture


class CaptureGateTests(unittest.TestCase):
    def report(self, *states, skin=None):
        return {"scenes": {str(i): {"status": state} for i, state in enumerate(states)},
                "skin_sweep": {} if skin is None else {"skin": {"status": skin}}}

    def test_partial_capture_and_skin_failure_fail_smoke(self):
        for report in (self.report(), self.report("captured", "failed"),
                       self.report("captured", "blocked"),
                       self.report("captured", skin="failed")):
            self.assertEqual(capture.exit_code(report, True), 1)

    def test_capture_is_not_acceptance(self):
        report = self.report("captured", skin="captured")
        self.assertEqual(capture.exit_code(report, True), 0)
        self.assertEqual(capture.exit_code(report, False), 1)
        report["scenes"]["0"]["acceptance"] = "passed"
        self.assertEqual(capture.exit_code(report, False), 1)
        report["skin_sweep"]["skin"]["acceptance"] = "passed"
        self.assertEqual(capture.exit_code(report, False), 0)

    def test_old_png_cannot_mask_missing_capture(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            output = root / "old.png"
            output.write_bytes(b"old" * 1000)
            with patch.object(capture.subprocess, "Popen") as run:
                run.return_value.returncode = 0
                run.return_value.communicate.return_value = ("", None)
                result = capture.run_capture(root / "app", root / "data", output,
                                             "harbor-light", "hosts")
            self.assertEqual(result["status"], "failed")
            self.assertFalse(output.exists())

    @patch.object(capture.os, "killpg")
    @patch.object(capture.subprocess, "Popen")
    def test_timeout_terminates_group_and_reaps_runner(self, popen, kill):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            proc = popen.return_value
            proc.communicate.side_effect = [capture.subprocess.TimeoutExpired("app", 30),
                                            ("last message", None)]
            result = capture.run_capture(root / "app", root / "data", root / "scene.png",
                                         "harbor-light", "hosts")
            self.assertTrue(popen.call_args.kwargs["start_new_session"])
            self.assertEqual([call.args for call in kill.call_args_list],
                             [(proc.pid, capture.signal.SIGTERM), (proc.pid, capture.signal.SIGKILL)])
            self.assertEqual(result["returncode"], 124)
            self.assertEqual(result["output_tail"], "last message")

    def test_porcelain_keeps_first_column(self):
        with patch.object(capture.subprocess, "run") as run:
            run.return_value.stdout = " M linux/example\n"
            self.assertEqual(capture.provenance()["worktree_status"], " M linux/example")


if __name__ == "__main__":
    unittest.main()
