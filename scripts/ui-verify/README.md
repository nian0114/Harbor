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
