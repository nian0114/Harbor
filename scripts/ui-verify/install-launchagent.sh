#!/bin/bash
# Install, inspect, or uninstall the unattended Harbor macOS UI capture LaunchAgent.
# Usage:
#   bash scripts/ui-verify/install-launchagent.sh             # install & start
#   bash scripts/ui-verify/install-launchagent.sh --status    # check status
#   bash scripts/ui-verify/install-launchagent.sh --uninstall # stop & remove
set -euo pipefail

LABEL="com.harbor.ui-runner"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
OUT_DIR="${HARBOR_UI_VERIFY_OUT:-$ROOT/.shots/ui-verify}"
APP_PATH="${HARBOR_UI_VERIFY_APP:-$ROOT/.cache/be49-ui-fixes/Harbor.app}"
LOG_DIR="$OUT_DIR/logs"
PYTHON_BIN="$(command -v python3)"
UID_NUM="$(id -u)"

case "${1:-install}" in
  --uninstall)
    launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
    rm -f "$PLIST"
    echo "[ui-runner] uninstalled ${LABEL}"
    exit 0
    ;;
  --status)
    launchctl print "gui/${UID_NUM}/${LABEL}" 2>&1 | head -n 25 || true
    if [ -f "$OUT_DIR/control/ready.json" ]; then
      echo "[ui-runner] ready.json:"
      cat "$OUT_DIR/control/ready.json"
    else
      echo "[ui-runner] ready.json not present at $OUT_DIR/control/ready.json"
    fi
    exit 0
    ;;
  install|--install)
    ;;
  *)
    echo "Usage: $0 [--install|--status|--uninstall]" >&2
    exit 2
    ;;
esac

mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR" "$OUT_DIR/control"

RUNNER_PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>ProgramArguments</key>
  <array>
    <string>${PYTHON_BIN}</string>
    <string>${ROOT}/scripts/ui-verify/runner.py</string>
    <string>--app</string>
    <string>${APP_PATH}</string>
    <string>--out</string>
    <string>${OUT_DIR}</string>
    <string>--idle-minutes</string>
    <string>0</string>
  </array>
  <key>WorkingDirectory</key>
  <string>${ROOT}</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${RUNNER_PATH}</string>
    <key>PYTHONUNBUFFERED</key>
    <string>1</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${LOG_DIR}/runner.stdout.log</string>
  <key>StandardErrorPath</key>
  <string>${LOG_DIR}/runner.stderr.log</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
rm -f "$OUT_DIR/control/ready.json"
launchctl bootstrap "gui/${UID_NUM}" "$PLIST"
launchctl kickstart -k "gui/${UID_NUM}/${LABEL}"

for _ in $(seq 1 25); do
  if [ -f "$OUT_DIR/control/ready.json" ]; then
    echo "[ui-runner] installed and READY:"
    cat "$OUT_DIR/control/ready.json"
    exit 0
  fi
  sleep 0.2
done

echo "[ui-runner] started, but ready.json not yet seen; check $LOG_DIR/runner.stderr.log" >&2
exit 1
