#!/bin/sh
set -eu
command -v xvfb-run >/dev/null && command -v dbus-run-session >/dev/null || exit 77
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME="$root" XDG_RUNTIME_DIR="$root" XDG_CONFIG_HOME="$root/config" XDG_CACHE_HOME="$root/cache" XDG_DATA_HOME="$root/data"
export SHELL=/bin/sh GTK_A11Y=none GSK_RENDERER=cairo GDK_BACKEND=x11 GIO_USE_VFS=local GSETTINGS_BACKEND=memory
unset HARBOR_DATA_DIR HARBOR_DEMO HARBOR_DEV_ACTIONS SSH_AUTH_SOCK
# No service activation. Never unlock or update the developer's keyring.
cat > "$root/bus.conf" <<'BUS'
<busconfig>
  <type>session</type><listen>unix:tmpdir=/tmp</listen>
  <policy context="default"><allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/></policy>
</busconfig>
BUS
xvfb-run -a -s "-screen 0 1920x1080x24" dbus-run-session --config-file="$root/bus.conf" -- "$@"
