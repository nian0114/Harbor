"""Native signing regression, using a disposable app and no Keychain items."""

from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "darwin", "requires macOS codesign")
class MacOSSigningTests(unittest.TestCase):
    def test_application_identifier_survives_rebuilding_and_packaging(self):
        with tempfile.TemporaryDirectory(prefix="harbor-signing-") as directory:
            app = Path(directory) / "Harbor.app"
            contents = app / "Contents"
            executable = contents / "MacOS/Harbor"
            executable.parent.mkdir(parents=True)
            (contents / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": "dev.harbor.Harbor",
                "CFBundleExecutable": "Harbor",
                "CFBundlePackageType": "APPL",
            }))
            for _ in range(2):
                # Replacing the executable models both a rebuild and the extra
                # signing pass when the app is packaged into a DMG.
                subprocess.run(["/usr/bin/clang", "-x", "c", "-o", executable, "-"],
                               input=b"int main(void) { return 0; }\n",
                               check=True, capture_output=True)
                subprocess.run(["/bin/bash", ROOT / "scripts/sign-macos-app.sh", app],
                               check=True, capture_output=True)
                signed = subprocess.run(
                    ["codesign", "--display", "--entitlements", "-", "--xml", app],
                    check=True, capture_output=True)
                self.assertEqual(plistlib.loads(signed.stdout), {
                    "com.apple.application-identifier": "dev.harbor.Harbor",
                })
                # Also check that macOS accepts launching this ad-hoc signature.
                subprocess.run([executable], check=True, capture_output=True)


if __name__ == "__main__":
    unittest.main()
