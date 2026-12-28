# Harbor macOS Automated UI Verification

Finite, self-terminating UI verification replacing the 1,096-row manual matrix.

## One-time Desktop Runner Setup (macOS Aqua LaunchAgent)

```bash
bash scripts/ui-verify/install-launchagent.sh          # install & keep alive
bash scripts/ui-verify/install-launchagent.sh --status # check status
bash scripts/ui-verify/install-launchagent.sh --uninstall
```

## Run Full Verification (Unattended)

```bash
# Headless + 36-scene visual suite (30 core + 6-skin sweep + live C-D-139) + Golden SSIM diff
python3 scripts/ui-verify/verify.py

# Headless CI only (tokens + i18n + core tests + Swift/AppKit tests)
python3 scripts/ui-verify/verify.py --skip-capture

# Visual + Token parity only (reusing latest build)
python3 scripts/ui-verify/verify.py --skip-tests

# Lock new Golden baseline after intentional UI updates
python3 scripts/ui-verify/verify.py --skip-tests --update-golden
```

## Files

- `suite.json` — Frozen 32-scene core suite (30 default `snapshot-ui` + 2 `requires_native_window`) + 6-skin orthogonal sweep. Do not dynamically expand.
- `waivers.json` — Machine-readable native/engine rendering waivers and 2-try stopping rules.
- `check_tokens.py` — Deterministic CSS-vs-Swift parser verifying 6 app themes (450 tokens + 564 roles) and 9 terminal themes (126 tokens) against `prototype/styles.css`.
- `skin_sweep.py` — Single-process 6-skin capture (pixel-level background check) + live real-window `C-D-139` focus retention check.
- `runner.py` — Restricted Aqua daemon processing only validated `scenes` and `skin-sweep` jobs under `.shots/ui-verify/control/`.
- `verify.py` — Master gate producing `.shots/ui-verify/report.json` and side-by-side `.shots/ui-verify/report.html` (`exit 0` PASS, `exit 1` FAIL, `exit 2` runner offline).

## Linux capture and review

From the repository root, validate the shared v2 plan and run the contract tests.

```bash
python3 scripts/ui-verify/suite_v2.py
python3 -m unittest discover -s scripts/ui-verify -p 'test_*.py'
```

For a local X11 smoke check of the appearance page (legacy scene `SM-62`),
use a debug build and the isolated GTK test wrapper. It supplies a temporary
home, a private D-Bus session and Xvfb. Each run writes to a fresh directory.

```bash
(
set -e
source scripts/env.sh
ninja -C build
mkdir -p .shots/ui-verify
out=$(mktemp -d "$PWD/.shots/ui-verify/linux.XXXXXX")
linux/tests/run-gtk.sh timeout -k 5s 30s build/linux/harbor \
    --section=appearance --screenshot="$out/appearance.png" --screenshot-delay=1800
test -s "$out/appearance.png"
printf '%s\n' "$out/appearance.png"
)
```

Open the PNG and check the selected sidebar row, terminal theme controls and
live preview. An unknown section can leave the host list visible even when
capture succeeds. Record the actual window dimensions, scale, backend and
fonts. The reference font stack is in `suite.json` under `policy.platform`.
Use `waivers.json` → `linux_platform_tolerances` only for the listed rendering
differences. The legacy macOS waivers and stopping rules stay scoped to macOS.

For v2, follow `suite-v2.json` → `capture_policy`. Match inputs and viewport,
check state, and review paired prototype and target images. Record the pair,
region, observation and reviewer. A single capture cannot pass. Keep missing
recipes or unavailable target desktops pending. External services, clipping,
missing controls and incorrect state cannot be waived.
