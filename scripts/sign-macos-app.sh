#!/bin/bash
# Local ad-hoc bundle signing. Keep the application identifier on every re-sign.
# Its implicit default Keychain group belongs to Harbor. Explicit access-group
# entitlements require a provisioned identity and must not be added here.
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?usage: sign-macos-app.sh Harbor.app}"

codesign --force --sign - --entitlements "$SCRIPT_ROOT/macos/Harbor.entitlements" "$APP"
codesign --verify --deep --strict "$APP"
