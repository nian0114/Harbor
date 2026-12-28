"""Run the destructive store corruption test in a disposable directory."""
import os
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory(prefix="harbor-store-") as directory:
    environment = dict(os.environ, HARBOR_DATA_DIR=directory)
    result = subprocess.run([sys.argv[1]], env=environment, timeout=20)
    sys.exit(result.returncode)
