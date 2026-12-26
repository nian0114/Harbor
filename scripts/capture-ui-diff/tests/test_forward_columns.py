"""Exercise the after-capture geometry check using DevServer's row frames."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import native


class ForwardColumnTests(unittest.TestCase):
    def verify(self, widths, *, header=True, clipped=False, drift=0):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '.shots/ui-fixes-macos/macos').mkdir(parents=True)
            rows = []
            for is_header in ([True, False] if header else [False]):
                columns = []
                x = 0
                for index, width in enumerate(widths):
                    origin = x + (drift if not is_header and index == 3 else 0)
                    columns.append(f'{{{{{origin}, 0}}, {{{width}, 48}}}}')
                    x += width
                rows.append(dict(header=is_header, columns=columns, actionClipped=clipped,
                                 frame=f'{{{{18, 0}}, {{{x}, 48}}}}'))

            def dev(command):
                if command == 'ui-layout':
                    return json.dumps({'viewportWidth': x + 36})
                if command == 'ui-info class=ForwardTableRow':
                    return json.dumps(rows)
                return '[]'

            with patch.object(native, '__file__', str(root / 'scripts/capture-ui-diff/native.py')):
                native.verify_mac_forward_chrome(40, dev, root)

    def test_regular_and_compressed_text_columns(self):
        self.verify([82, 200, 220, 186, 88, 94, 130])
        self.verify([57.6, 84.293, 92.722, 53.385, 88, 94, 130])

    def test_rejects_old_geometry_shifted_rows_clipping_and_missing_header(self):
        with self.assertRaises(RuntimeError):
            self.verify([120] * 6 + [126])
        for change in [dict(drift=2), dict(clipped=True), dict(header=False)]:
            with self.subTest(change=change), self.assertRaises(RuntimeError):
                self.verify([82, 200, 220, 186, 88, 94, 130], **change)
