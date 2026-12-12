import runpy
import unittest
from pathlib import Path


trace = runpy.run_path(str(Path(__file__).with_name("check-d16-trace.py")))


class TraceTests(unittest.TestCase):
    def setUp(self):
        self.doc = trace["RECORD"].read_text(encoding="utf-8")
        self.refs = {line.split("|")[1].strip() for line in self.doc.splitlines()
                     if line.startswith("| ") and " | FR-" in line and line.count("|") == 9}

    def test_valid(self):
        self.assertIn("日志六列与详情", trace["audit"](self.doc, self.refs))

    def test_missing_revision(self):
        with self.assertRaisesRegex(ValueError, "missing revisions"):
            trace["audit"](self.doc.replace("| ab87a43 |", "| 2882ba5 |"), self.refs)

    def test_duplicate(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            trace["audit"](self.doc.replace("Markdown 路径读取", "日志六列与详情"), self.refs)

    def test_status(self):
        with self.assertRaisesRegex(ValueError, "invalid FR or status"):
            trace["audit"](self.doc.replace("| 已实现待验证 |", "| invalid |"), self.refs)


if __name__ == "__main__":
    unittest.main()
