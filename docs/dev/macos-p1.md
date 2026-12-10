# macOS P1 implementation and verification

## Feature paths

- Tactile feedback cleanup is idempotent: hidden settings controls only reset
  their layers after a feedback change or pending appearance callback. Repeated
  window updates do not rewrite clean layers and schedule another display
  cycle. Global cleanup retains pointer ownership until parent hover is cleared.
- RDP clipboard channel binding installs inbound data on
  `ServerFormatDataResponse` and preserves FreeRDP's `ClientFormatDataResponse`
  sender, so remote paste requests receive the cached local UTF-16 text.
  The regression exercises channel setup, both directions, Unicode and empty
  text, and clipboard direction/view-only restrictions without a live server.
- The shared watch engine pairs BEL with OSC 9/777 notifications within 500 ms
  in either order, including across transport reads. The OSC text is retained
  as the single notification. Standalone BEL reminders wait at most 500 ms;
  the terminal's visual bell remains immediate. Distinct OSC messages and
  later standalone bells remain independent, and EOF flushes a pending bell.
- Local terminals accept file URL drops from Finder, including images for a
  foreground Codex CLI. Paths are shell-quoted and separated by spaces, then
  delivered through the normal bracketed-paste input path without submitting.
  Drops focus the destination pane and follow its existing input mirror policy.
  SSH, serial, shared viewers, previews and ended sessions reject local file
  drops; file names containing control characters are rejected.
- Command completion is opt-in. TerminalView tracks typed input, compares it
  with the session's actual edit line, and draws a suffix without changing VT
  cells. History reads run off the input path. SSH PATH inventory uses a bounded
  separate exec channel before the interactive shell. It never executes a
  discovered program or interpolates user input. Existing SSH sessions need a
  reconnect for remote PATH suggestions after enabling the option.
- OSC 8 metadata follows cells through scrollback and ANSI snapshots. Command
  click opens HTTP/HTTPS/mailto only. OSC 52 writes are opt-in, bounded to 1 MiB,
  and rechecked at event delivery. Read requests and shared viewer output do not
  access the local clipboard.
- Ligatures use fixed-column CoreText shaping. Opacity affects the terminal
  background once, across CPU/Metal and window ancestors; text stays opaque.
- OpenSSH user certificates attach to existing private keys. The core verifies
  key binding, validity and the CA signature before passing the public
  certificate to libssh2. Server CA trust and principal authorization remain
  server responsibilities. CertificateFile and IdentityFile paths are local.
- FIDO2 uses statically linked libfido2 1.15.0 and libcbor 0.11.0. Run
  `scripts/bootstrap-macos-fido2.sh` after the base macOS bootstrap; the universal
  core build invokes it when its dependency stamp is missing. The development
  build reports a missing backend instead of silently omitting it. USB HID and
  external PCSC readers are compiled in. ED25519-SK enrollment runs on a worker
  with a 25-second device timeout. A cancelled dialog never saves its result.
  Stubs contain an opaque credential handle, not the signing private key, and
  are stored in Vault encrypted secrets. Source-encrypted SK files must first
  have their OpenSSH file passphrase removed with OpenSSH before import.
  Authentication requires only the intended key connected; it does not forward
  a PIN while searching other devices. PINs are never persisted. The SSH layer
  uses libssh2's nonblocking generic signer callback and encodes the standard
  SK signature body (signature, flags, counter), avoiding the busy EAGAIN loop
  in libssh2 1.11.1's convenience SK API.
- History/log scopes default off. Migration v3 captures opted-in activity
  changes and gives each record a stable UUID. Remote object changes and local
  row projection share a transaction. Existing sync cryptography encrypts the
  entire activity payload. Manual deletion propagates tombstones; retention is
  local. Another device's running connection is never swept as a local crash.

## Verification on 2026-12-09

Core VT/link, session input-state, certificate parsing/signature and activity
sync tests passed. Activity checks cover two independent Vaults and DEKs sharing
one sync key, ciphertext payloads, stable identity, updates, deletes, disabled
scopes, opt-in backfill, rollback on storage rejection, retention and wipe.
Certificate fixtures were generated independently by OpenSSH, with Ed25519,
RSA-SHA2 and ECDSA CAs; host/expired/not-yet-valid/tampered/mismatched certificates
are rejected. A temporary isolated SSH daemon accepted both in-memory and
file-backed certificates and rejected the same plain public key. No production
SSH configuration was changed.

Swift completion, clipboard, hyperlink, typography, key persistence and
certificate persistence tests passed in the subsets recorded under
`.cache/p1-macos/`. Metal/display-dependent checks skip when this tool process
has no Metal device. Full GUI controller/sheet tests are not signed off: the
headless process cannot reliably attach AppKit sheets; key signing row tests
failed to obtain `parent.attachedSheet`. The existing appearance layout suite
also has a backup-button height mismatch. System ssh-keygen-based core key tests
fail because this tool environment cannot resolve UID 501. These are recorded
as failures, not counted as product passes.

There is currently no physical security key. Stub format, parser, signature
framing, no-device failure and encrypted persistence are testable without one;
OpenSSH 9.9p2 independently parsed the synthetic SK stub. A real temporary
OpenSSH 9.9p2 server also accepted a handshake using the production SSH layer
and a test-only software authenticator replacing the hardware boundary.
The test signer is not linked into the app. Real USB/NFC enrollment, touch,
PIN handling and hardware signing are **not yet
accepted on hardware**. G2 throughput/120 Hz and the deferred memory acceptance
measurements are not established by these feature tests.

## PRD detail completion on 2026-12-09

The following implementation gaps are now covered in code. Interactive system
and hardware acceptance remains separate from the isolated regressions below.

| Module | Completed path |
|---|---|
| FR-01 / FR-18 | Host cards and lists render saved colors and tags; list rows expose edit/delete alongside connect; single-click details wait for `NSEvent.doubleClickInterval`. |
| FR-02 | Password credentials have atomic editing, host references, reference counts, cascade deletion/undo, keys-scope E2EE sync and HBBK backup support. Missing references never fall back to stale host passwords. Both key generators expose ECDSA P-256/P-384/P-521. Inline private-key challenges offer explicit encrypted passphrase storage, including desktop SSH tunnels. Supported Macs wrap the DEK with a device-local Secure Enclave P-256 key; migration verifies the wrapped value before removing legacy storage. Devices without Secure Enclave retain ThisDeviceOnly Keychain storage. |
| FR-03 / FR-16 | Terminal mouse reporting forwards drag/move modes and preserves local Shift selection, including button release after modifier changes. Online counts, disconnect-all, sleep/wake and system notification navigation include auxiliary session windows and workspace leaves. |
| FR-05 / FR-19 | Remote rows supply native file promises to Finder while retaining internal pane drag payloads. Promises use the transfer queue, original connection generation, destination claims, logs and one completion callback. Concurrency changes reach initialized engines immediately; numeric and legacy string settings are readable. |
| FR-07 | Session-menu checkmarks follow the active docked or popped-out desktop. The fit action now toggles its mode instead of reapplying its current state. |
| FR-09 | Inline and modal host-key confirmation display Core randomart separately from the SHA256 fingerprint. Hashed records omit unknown port zero. |
| FR-10 | Vault startup sweeps interrupted logs and applies the saved retention period. |
| FR-12 | Guest lifetime choices are 5 minutes, 30 minutes, 1 hour and 24 hours. Creation/regeneration send `guest_ttl`; local codes rotate after server confirmation and failed renewal retains the requested choice for retry. A scroll viewport preserves the owner grid in narrow viewer windows. |
| FR-13 | Core presets match Claude Code/Codex completion metadata with positive and streaming/prose negative samples. The monitor exposes idle N/M, per-host rules and sound; changed rules reach matching open sessions. Invalid rules retain the last valid configuration, and numeric durations are bounded before conversion to milliseconds. |

Verification for this completion pass:

- Core `vault`, `sync`, `backup`, `watch` and `i18n-coverage`: **5/5 passed**.
  Credential checks include write rollback, deleted-record rejection, cascade
  undo, missing-reference password suppression and encrypted sync/backup round
  trips. The existing 20 watch scenarios still pass.
- Focused Swift regressions: **20 tests passed** (7 HarborKit and 13 app/view
  tests) using an isolated data directory and the DEBUG file-DEK fixture.
  Coverage includes DEK migration failure protection, host metadata, reusable
  password references, passphrase save/retry, multiline randomart, native file
  promise initialization/stale-source rejection, concurrency updates, viewer
  resize/scroll geometry, guest lifetime payloads, desktop menu toggles, system
  double-click timing and real VT mouse output for click/drag/move modes.
- Swift app and test targets compile. English catalog coverage passes. The local
  debug app at `.cache/macos-build/Harbor.app` was refreshed with the latest
  executable and language resources; `codesign --verify --deep --strict` passes.
  `iconutil` still rejects generated iconsets in this tool environment, so this
  local bundle retains its existing valid ICNS resource.
- Full controller/app-host runs still abort in this environment; the auxiliary
  window lifecycle and modal monitoring regressions are compiled but not signed
  off as interactive desktop acceptance. The full Core run retains the existing
  system `ssh-keygen` failure resolving UID 501 and seven environment skips.
- Secure Enclave authorization/recovery on supported hardware, an actual remote
  SFTP drag into Finder, live relay expiry/regeneration and visible multiwindow
  sleep/notification delivery still require integration acceptance. No temporary
  test scripts, Vault fixtures, logs or screenshots were committed.

## Tab detachment and window transfers on 2026-12-09

Closable top tabs can be released outside the source window to create a session
window, or dropped at an insertion marker in another window's tab bar. The
handoff moves the original tab, Workspace, panes, sessions, VT and view objects;
it rebinds New Tab actions, SSH prompt ownership and popped-out desktop owners.
Each window keeps its own pinned Vault/SFTP pages. Captured pointer events must
still belong to the original cell and source window; destinations are resolved
in screen coordinates and checked against window stacking and control coverage.
The nonactivating preview, insertion marker and source opacity are cancelled on
Escape or invalidation. Titlebar whitespace retains normal window dragging.
FR-03 and the general window-drag contract now specify this behavior separately
from the existing same-window merge and duplicate-to-new-window commands.

Validation:

- **25 focused Swift tests passed**: seven tab-strip geometry cases and 18
  app/view cases covering live-session/VT/view identity and output retention,
  Workspace model/focus, source selection, destination ordering, invalid/pinned
  sources, screen placement, source opacity, existing merge/detach and pane
  gesture behavior.
- Four new full-controller tests compile, covering actual view handoff and
  return, transferred New Tab callbacks, per-leaf window hooks, background
  selection and rejected pinned/same-window moves. Their isolated `.app` host
  still aborts with SIGABRT at the first controller test in this environment;
  these are **not** counted as passing interactive acceptance.
- The app builds, all 1,391 Swift translation keys have English catalog entries,
  and `git diff --check` passes. The local debug app at
  `.cache/macos-build/Harbor.app` contains the refreshed executable and strings;
  `codesign --verify --deep --strict` passes with the existing valid ICNS.
- Visible drag-out/cross-window drops, overlapping windows, Escape and
  multi-monitor placement still need desktop acceptance. Temporary test hosts,
  data directories, scripts and logs are not committed.

### Close empty session windows

After a tab closes or transfers, a window with no session tabs now closes when
at least one other visible or minimized Harbor session window remains. Pinned
pages and New Tab placeholders do not count as sessions; connecting, failed and
ended sessions still do. The last window remains open. This disposal bypasses
close-to-tray, runs after the transfer completes or a live-session confirmation
sheet fully dismisses, and skips transient emptiness while replacing a viewer.
Closing the original primary promotes a survivor for menu-bar reopen, commands
and forwarding prompts; transfers retain the receiving window's activation.

The app and test targets build. **34 focused tests passed** (11 HarborKit and
23 app/view cases), including the empty-window policy, session classification,
close-focus fallback and the existing transfer/docking regressions. Five new
controller cases compile for actual primary/auxiliary closure, keeping the last
window, reopening the survivor, transfer/session ownership, three-window focus
and live-session close confirmation/cancellation. The isolated app host still
aborts with SIGABRT at its first controller test, so actual window closure and
sheet interactions remain desktop acceptance items. The local debug bundle was
refreshed and its signature verified; translation coverage and whitespace checks
pass. No temporary runners or test data are included in the commit.

### Terminal prompt origin after resize

An empty 40-row VT resized to 24 rows and back previously moved its cursor from
row 0 to row 16. The custom row-buffer resize always removed top rows, including
unused blanks, then restored them above the screen as history on growth. Pane
layout or font changes before the first shell prompt could therefore place it
halfway down the terminal.

Shrinking now discards unused trailing blank rows below the active cursor before
scrolling real content into history. Explicit cursor positioning remains intact;
growing still restores real history. Libvterm line metadata moves with retained
rows so soft wrapping survives the same operations. Both main and alternate
screens use this behavior.

Six new Core regressions cover empty initialization, an existing prompt across
repeated resizes including one row, partial output/history restoration, explicit
cursor positioning, alternate-screen switching and wrap metadata. Core `vt`
(22,193 checks), `vt-links`, `pty`, `session` and `share` all pass. The macOS
TerminalView/Session integration now exercises actual frame changes and confirms
that the first rendered text stays in row 0; all **22 focused Swift regressions**
pass, including existing font/grid, PTY stty, session transfer and Workspace
tests. ARM64 and x86_64 Core libraries and the app build successfully. The local
debug bundle was refreshed and its signature verified. Existing running app
processes retain their current VT state; Ctrl+L can redraw an affected shell at
the top without deleting its command history.

### Terminal background seams at fractional cell edges

The supplied Codex CLI screenshot has a one-pixel dark row every 39 pixels,
matching two rows at the default 19.5pt pitch on a 1x display. Solid `#444444`
background pixels become `(54,57,60)` on those rows, a half-coverage blend with
the terminal's `(39,46,51)` background. The Metal rectangle shader applied SDF
edge antialiasing even to plain square fills. CGContext separately antialiased
each background run as well, reproducing horizontal and vertical seams when
row heights or column widths were fractional.

Square filled rectangles now retain full fragment coverage in Metal; rounded
rectangles, strokes and rounded clips keep their existing smoothing. The CPU
renderer disables edge antialiasing only while filling cell backgrounds, then
restores the context for text and other drawing. Logical cell dimensions and
fractional glyph baselines remain unchanged. The PRD records continuous cell
background coverage as part of the terminal grid contract.

New image regressions reproduced failures in all twelve CPU cases before the
fix and pass afterward: uniform gray and distinct adjacent colors, at 19.5,
14.95 and 15.6pt pitch, each at 1x and 2x. VT generation is unchanged by drawing.
The focused suite has **15 passes and 5 skips**, covering background pixels,
glyph rasterization, fractional cursor/selection geometry, real PTY dimensions,
ANSI colors, search highlights and scrollbars. Metal rendering/presentation
tests skip because this session has no usable Metal device. Offline compilation
was also unavailable: `xcrun metal` reports a missing Metal Toolchain. The Metal
shader change therefore still needs hardware acceptance; it is not recorded as
a GPU pixel pass. The app builds, the local debug bundle was refreshed, and its
signature verifies. Generated images and temporary runners remain outside Git.

### Six-tab switching responsiveness

Tab selection and metadata refresh repeatedly measured every title, rebuilt
unchanged cell state and submitted frame/opacity animations for unchanged
destinations. Activating a different session also recreated its action buttons.
The page handoff forced synchronous drawing, which can wait for a Metal drawable
on the same main-thread turn that starts the titlebar animation.

The strip now measures each title/font variant once, derives layout from one
snapshot per pass, updates only changed cell state, and leaves an in-flight
frame transition alone when its destination is unchanged. Detached inactive
action buttons are disabled and retained for reuse. Metadata-only refreshes no
longer dirty every cell through repeated close-hover assignments. Retained page
handoffs keep their layers and opacity, skip unchanged sizes and schedule drawing
through the normal display cadence. The 240–300ms layout durations remain.
Debug tab-strip diagnostics expose title-measurement, cell-configuration and
frame-animation counts for future investigations.

An isolated fixture with six session tabs plus the two pinned pages performed
240 selection/layout cycles in about **295ms before and 53ms after**. Title reads
fell from **17,280 to 5,752**. This measures CPU layout work; visible GPU frame
cadence still needs desktop acceptance. The temporary benchmark was not added
to the project.

Five new regressions cover warm title/cell reuse through 120 switches, unchanged
metadata during an animation, rename/replacement invalidation, detached action
reuse and six retained pages switching without forced drawing or repeated size
changes. **56 related tests passed** (9 HarborKit and 47 app/view cases), covering
close/release identity checks, hover/focus actions, compact modes, merge feedback,
rename and live session transfers. Four desktop-dependent checks remain blocked:
one older close-hit fixture produces a synthetic event whose `window` does not
resolve to its owner in this host; three live shadow checks cannot obtain a
`CALayer.presentation()` layer. The nine dedicated close/release tests use stable
event ownership and pass. These desktop limitations are not counted as passes.
The app and tests build, the local debug bundle was refreshed and its signature
verified. PRD acceptance now records the repeated-switch behavior.

### Divider tooltip scope

The resize hint was assigned to `NSSplitView.toolTip`, which covers the entire
ancestor view and could surface over a terminal pane. Each split now registers
a native tooltip rectangle only over its visible 6pt divider. The callback
validates the current registration, geometry, visibility and sheet state before
returning text. Resize notifications and layout update that region; hiding or
detaching a split removes its tooltip and tracking area. Nested split containers
have no ancestor-wide tooltip to inherit. The drag cursor, ratio limits and
double-click reset keep their existing behavior.

Four new region/callback regressions and the related divider, ratio, cursor and
docking suites passed: **21 tests, zero failures**. Coverage includes both axes,
pane interiors, nested separators, divider movement, window resizing, repeated
tracking updates, hide/unhide and detached late callbacks. These validate native
tooltip registration and callback eligibility; the system tooltip popup was not
visually captured in this host. The app builds, English coverage and whitespace
checks pass, and the refreshed local debug bundle passes signature verification.

### TUI focus and completion notifications

The macOS terminal never called the existing VT focus API. A TUI waiting for
FocusOut before posting an away-only notification therefore could not observe
Tab, pane, window or application focus changes. TerminalView now reports those
transitions through DECSET 1004, deduplicates repeated events and releases the
previous VT's focus before replacement. These protocol responses bypass user
input tracking; read-only share viewers do not send them to the host.

Four view regressions cover application/window transitions, hidden Tabs, pane
responders, detach/replacement, read-only peers and disabled focus reporting.
All **17 focused Swift tests** pass. Core VT, watch and session suites pass;
the new session regression runs a real PTY TUI that waits for FocusOut, emits
OSC 9 in the alternate screen and produces a watch event without arming a task.
This validates the transport and monitor path, not actual macOS banner delivery
or a live remote Codex model turn. The SSH report also requires investigating
the output-rule fallback, which is separate from the missing focus protocol.

### Codex TUI completion fallback

The output watcher suppressed all rules in the alternate screen and cancelled
pending matches after four subsequent lines. Codex completion separators can
precede a multi-paragraph final answer, and cursor-addressed TUI rows need not
end in LF. These cases lost the completion even when monitoring was enabled.

Built-in Codex/Claude Code completion metadata can now match alternate-screen
rows. Cursor row/column positioning terminates the previous text span; SGR and
fragmented escape/UTF-8 input remain supported. An AI completion remains pending
through its answer and quoted build results until output becomes quiet. An
explicit terminal notification before confirmation takes precedence. Ordinary
build/custom rules retain alternate-screen suppression, including custom rules
named Codex. Minimum duration, signal switches and input-based rearming remain.

The added replay checks reproduce failures with the previous watcher and pass
with the fix. Coverage includes normal/alternate screens, long answers, quoted
build errors, coordinate-only rows, no LF, bytewise transport splits, redraw
quiet confirmation, terminal-notification precedence, next-turn rearming,
disabled rules and short-task suppression. The watcher passes **152 checks**,
including the unchanged **20/20** standard scenarios and vim/top/idle negatives.
Core VT and session suites also pass. A Swift integration regression feeds a
Codex TUI stream into the actual linked core and verifies application-center
items, pane badges and focused/background routing through a recording notifier.
All **18 focused Swift tests** pass. Both core architectures and the macOS app
build; the refreshed local debug bundle passes signature verification. English
coverage and whitespace checks pass.
This does not certify a live remote Codex turn or OS banner delivery; the latter
still depends on monitoring, focus/DND settings and macOS notification permission.

### Host, SSH, SFTP and account follow-up audit

The Vault/New Tab host editor now uses the shared credential persistence path:
saving `auth=ask` clears an old host password and credential reference, while
partial failures retain the record ID for retry. Algorithm labels read `keytype`
with a non-writing fallback to Linux's `kind` in key rows and host selectors.
SSH reconnect samples the existing VT dimensions before freeing its session;
the last requested dimensions are retained when no VT is available.

Open With save-back now enters the existing transfer queue with overwrite
policy and the original destination path, including when the browser has
navigated elsewhere. Queue progress, cancellation, failure display and retry
therefore apply to edits as well. The original session/generation guard still
determines whether a save-back may be accepted.

Saved login credentials now trigger authenticated `GET /v1/totp/status` on
resume. Unknown status can retry from the account page. Failed, malformed or
unsupported responses retain unknown/last-confirmed state, and old account
callbacks cannot restore logged-out status. This requires the matching server
update; older servers return an error and keep the status unconfirmed. Setup
renders an on-device QR code with a quiet zone and integral module scaling,
and retains the manual secret and URI. File → New Window (Command-N) opens an
independent session window at its New Tab page.

The focused Swift run passes **29 tests**: credential failure/retry and ask
cleanup, key metadata compatibility and storage, native menu routing, real
session reconnect at 53×137 after starting at 37×109, real queued file copies
to the original path after navigation, visible missing-file failure, resumed
Bearer requests, malformed/unsupported TOTP state, logout races, and a CPU QR
scan that recovers the exact otpauth URI. An expanded SFTP reset run has two
failures (a missing reset button and a sheet that does not attach); both also
reproduce with the pre-change SftpView and queue-test sources. They remain
recorded as failures rather than included in the focused pass count.

The existing SSH integration suite returns **SKIP (77), no username** because
this host cannot resolve UID 501. The historical 16 MiB bidirectional paste
stress case is therefore **still unverified**, not passed or fixed. Server
configuration also fails at the missing `libsoup-3.0` dependency; the new native
TOTP endpoint has authentication/state regressions in `test_server.c`, but its
server integration run is pending. Docker is installed without a running daemon.
The macOS app builds, the refreshed local debug bundle and updated English
catalog pass signature verification, and localization/whitespace checks pass.

### Tab and New Tab hover cleanup

The shared pointer feedback and each control's drawn hover state had separate
owners. Losing `mouseExited` could clear press/lift feedback while leaving Tab
backgrounds or several recent-host rows highlighted. New Tab cards also lacked
hide, detach and disable cleanup; Tab detachment left its hover flag intact.

Tab cells and New Tab cards now receive drawn-hover changes from the shared
pointer owner. A weak association keeps a containing Tab highlighted while the
pointer is over its action buttons, and releases it when a hovered child leaves
or is removed. Hide, detach, disable, window resign/minimize/close and application
deactivation clear transient colors, quick-card shadows and press/lift effects.
Their tracking areas are active in the key window, and late enter events from
the former window are rejected. Cleanup preserves selected-tab styling and
valid keyboard focus. Settled controls avoid redundant color-clock resets.

Seven added regressions fail against the previous sources at `bcf01f5`, covering
missing exits, drawn-color/feedback synchronization, lifecycle cleanup, quick
shadows, Tab state, deactivation/reentry and stale events. An additional case
covers nested Tab actions and removal of the hovered child. The recent-row test
checks actual bitmap pixels in all six application skins. These are headless
model/pixel checks; desktop pointer interaction is not a captured GUI acceptance.

The final expanded run has **34 passes**, including all **8 new regressions**,
plus **3 failures reproduced on the unchanged baseline**: one press/release
fixture does not obtain its expected CA animation, and two older Tab-action
fixtures do not find their expected NSButton. Those failures are not counted
as passes. Related passing cases cover tab reuse/switching, close/release
identity, merge feedback, control geometry, card effects and pane actions.

### Host editor input focus responsiveness

The supplied 7.258-second recording shows the New Host dialog switching between
its username and alias fields. Software decoding with the local VLC installation
made the frames inspectable after AVFoundation decoding failed in this tool host.
Some frames show the caret in the new field while the old field retains its
outline. The reproduced defect is delayed focus feedback; continuous valid
typing did not reproduce a form rebuild or loss of editor contents.

ModalWindow now refreshes field surfaces immediately after a successful native
first-responder handoff. ModalFieldBox resolves the shared field editor's actual
delegate instead of recursively querying controls' currentEditor state, and
requests painting rather than layout when only the focus decoration changes.
Existing editing/window notifications remain fallback refreshes for other window
types. Native delegates, selection and text editing stay under AppKit ownership.

The regression checking 40 immediate focus handoffs fails on the old code and
passes after the change without pumping the run loop or posting artificial
window-update notifications. A real field-editor insertion test types 60
characters into each RDP/VNC alias field while retaining the same wrappers,
editor, text and selection, with zero form rebuilds. All **25 focused tests**
pass, including field focus/overflow, secure input, popup focus, host-form resize,
selection bookmarks, keyboard focus styling and input alignment. This verifies
native editor state and synchronous decoration updates; live desktop frame
latency has not been measured.

### Vault startup key-access diagnostics

After an updated app was reopened, the user reported the generic key-migration
alert without a system authorization prompt. The current development bundle
uses ad-hoc signing with a cdhash-based designated requirement; that identity
changes when its executable is rebuilt. The exact GUI failure is not yet known:
the tool host cannot resolve UID 501 through directory services or access the
user's Keychain/logd context, so its own query errors cannot diagnose the app.

The Enclave wrapper previously converted all sealing/unsealing errors into
errSecNotAvailable. It now preserves Keychain and OSStatus-domain failure codes.
Startup displays that safe system status and distinguishes access/entitlement,
missing-key, conflict and verification failures. It only claims a legacy key
file was preserved when one actually exists, and does not expose key bytes or
NSError query payloads. No existing Keychain value, device key or vault file was
changed during this investigation. Startup recovery remains pending the actual
GUI error status; these diagnostics do not establish that access is restored.

All **10 related tests** pass, covering original-key preservation on wrapping
failure, exact authorization status propagation, blocked unsealing with no
fallback/write, legacy-file migration protection and safe error messages.

### Restore the local app identifier when signing

The GUI alert now reports **errSecMissingEntitlement (-34018)**. All three
build/package paths signed ad-hoc without any application identifier. Local
signing now supplies `com.apple.application-identifier=dev.harbor.Harbor` so
Secure Enclave can use the implicit default Keychain group. A shared signing
entry point preserves it on both rebuild and packaging re-signs.

An initial explicit `keychain-access-groups` experiment was rejected at process
launch (SIGKILL / LaunchServices spawn failure). It was removed: the final
local ad-hoc configuration declares only the app identifier, with no explicit
access groups, certificate/team claims or custom designated requirement.

The native regression builds a disposable C app, signs and launches it, then
repeats after replacing its executable; both passes verify the exact embedded
entitlements and complete bundle signature. The refreshed Harbor bundle also
passes strict signature verification. This test does not use any Keychain
items; actual Vault recovery in the user's GUI session remains to be confirmed.

After manually updating a local debug bundle, use
`bash scripts/sign-macos-app.sh PATH/Harbor.app`. Run the native regression with
`python3 -m unittest discover -s scripts/tests -p test_macos_signing.py -v`.

### Identify the remaining native key-access failure

The user confirmed that **-34018 persists after the app-identifier change**;
that signing change alone did not restore Vault access. Before changing another
signing or storage assumption, the native calls now report their fixed operation
name and OSStatus: generic-password read/update/add, device-key lookup/access
control/creation, and DEK encryption/decryption. The alert identifies the failed
operation. A 0600 local `vault-key-diagnostic.json` records these statuses and
safe signature metadata, and records `ready` after subsequent successful key
access. It never contains key bytes, ciphertext, accounts, tags, raw queries or
arbitrary NSError payloads; it does not affect key storage decisions.

All **12 focused tests** pass, including failure-step attribution, exclusion of
error payloads, diagnostic-file permissions and replacement of stale failure
state after success. The tool host still cannot launch a metadata-only probe
through LaunchServices (kLSNoExecutableErr), so GUI failure attribution and
actual recovery require the updated app to run in the user's desktop session.

### Explicitly defer first-time device-key migration in local debug builds

Historical workaround; superseded by the ordinary Keychain baseline below.

The GUI status report established the exact sequence: the existing Keychain
DEK was read successfully, no device key existed, access-control creation
succeeded, and first device-key creation returned -34018. The running bundle
had the Harbor app identifier but was ad-hoc with no Team ID. The user confirmed
that no developer signing certificate is installed.

Only a valid local ad-hoc DEBUG build now offers **Defer Migration and Continue**
for that exact sequence, with no legacy file or prior write. It explains that
hardware wrapping is pending and the choice lasts for this launch only. Only
after the user explicitly selects it does the app reread the original Keychain
entry; a successful 32-byte result is required. That path never writes a key,
never handles an existing wrapped value, never applies to initial key creation
or read authorization failures, and is compiled out of Release. No preference
silently remembers the choice. The local status report identifies deferred
migration separately from a normal successful read.

All **16 focused tests** pass, including exclusion of wrapped/missing/denied
keys, exact pre-write eligibility, original-key identity, zero writes and
explicit deferred status. The user selected the new action and confirmed that
the main interface opens and original data is normal. The GUI status report
independently records the second successful Keychain read, valid ad-hoc signature,
`state=ready` and `enclave_migration=deferred`. Hardware wrapping remains pending;
the per-launch choice is still required until a supported signing setup is used.
The Release Swift product also builds successfully; its symbol table excludes
`VaultDEKMigration` and its binary excludes the development recovery button text.
The running debug app was not replaced by this Release verification artifact.

### Center notification badge digits by visible contours

The notification badge's native NSTextField cell placed its digits right and
below the red capsule's center. A badge-specific label now draws its CoreText
line centered on visible glyph bounds with zero alignment insets. Count sizing,
font, overlay position, accessibility and bell click passthrough are retained.
Native 4x before/after renders of 1/2/9/10/99/100 confirm centering: the digit 2's
horizontal offset changes from 1.125pt to 0, with all sampled contour centers
within 0.25pt of the badge center. All four existing WindowChromeTests pass.

### Preserve the final cell in terminal selections

Double-click word selection stored the last character's column as its end,
while VT extraction and same-row highlighting use an exclusive end. This
dropped the final `p` from `.zip`, including the copied text. Double-click,
triple-click and select-all now use the boundary after the last selected cell;
multiline and rectangular painting use the same exclusive boundary. Wide-glyph
continuations remain in their word and AX can place an end after the last column.

All **14 focused terminal tests** pass. Six new cases cover the screenshot's
ANSI-colored filename, final-cell background pixels, copy-writer payloads,
single characters, right-edge words, CJK/emoji continuations, full-row/all-text,
multiline/block endpoints and AX ranges. The existing accessibility, fractional
line geometry/real PTY sizing and mouse-reporting regressions also pass. Copy
tests capture the actual writer payload without accessing the user's clipboard;
the native pasteboard service is unavailable to this test host.

### Word/line drag selection and Chinese word boundaries

Double-click dragging now extends whole words and triple-click dragging extends
whole rows, preserving the original unit when reversing direction. A bounded
per-gesture row cache maps VT cells to local NaturalLanguage word tokens for
Chinese prose. ASCII technical tokens and CJK filenames/paths/URLs retain their
full punctuation; wide cells stay atomic and whitespace forms its own unit.
All **17 focused terminal tests** pass, including Chinese word selection,
technical-token preservation and bidirectional word/line drags.

### Refine the selection surface without reshaping terminal text

Linear selections now trim their displayed trailing blanks and use a 3pt
marker for a selected blank row; rectangular selections retain their full
width. Only exposed corners round by 2pt, while common row edges stay square
and join without alpha overlap or fractional-pixel seams. The true selection
endpoints, copied indentation/newlines and ANSI text colors are retained.

Selection is a separate pass after terminal/search backgrounds and before
glyphs in both renderers. Dragging no longer invalidates cached text layouts.
Core Graphics fills joined bands once; Metal receives the same per-corner
geometry through a dedicated paint primitive, retaining the existing 80-byte
vertex ABI. Native geometry, 1x/2x fractional-row seam checks, copy payload and
unchanged-layout counter regressions pass. A native preview is exported by the
selection test when HARBOR_COMPONENT_SHOTS is set.

The tool host has no Metal device and its offline Metal compiler reports the
Metal Toolchain component is missing. GPU-only checks therefore remain skipped;
CPU rendering and the shared region geometry are verified, while actual Metal
shader execution/presentation remains a desktop validation item.
The final regression run executes 36 cases: **30 pass, 6 skip, zero failures**.
Five skips require an available Metal device/compiler; the remaining on-screen
presentation smoke test requires its explicit benchmark flag. One intermediate
PTY sizing run timed out while another build was active; the final isolated run
passes its real-PTY sizing check.

### Dock window switching and creation

The application delegate now supplies a native Dock menu listing managed main,
session and detached remote-desktop windows, followed by New Window. Labels
follow the selected Tab or desktop host each time the menu opens; duplicate
titles receive distinct ordinals. The last active owned window is checked
(including when a sheet owns focus), and minimized windows use a diamond.
Switching restores the existing window and its sheet without changing sessions
or first responders. New Window shares the File / Command-N creation route and
activates Harbor when invoked from another application.

Hidden windows remain switchable. Weak window targets and a weak closed-window
registry prevent stale menu actions from reviving a closed window or selecting a
different window after reordering. Internal panels are excluded by the managed
window provider. Seven Dock regressions plus the three existing native menu
tests pass, covering titles, duplicate identities, active/minimized state,
hidden/closed windows, stale targets, weak retention, creation routing and sheet
restoration. The focused tests use ordinary AppKit windows, with deterministic
window-state overrides for activation/minimization; the system Dock's on-screen
presentation is not exercised by XCTest.


### Ordinary Keychain baseline and legacy DEK compatibility

macOS now uses ordinary device-local Keychain storage for both Debug and Release.
It creates no Secure Enclave key or hardware envelope and has no per-launch
migration-deferral button. Existing ordinary 32-byte Keychain items are read in
place without a write or new-item authorization. New vaults, old key files and
successfully unsealed HBSE1 envelopes use an independent `:keychain-v1` target,
leaving their recovery sources intact through persistence and verification.

The new `hb_vault_verify_key` authenticates all object, tombstone and conflict
ciphertext in one read-only SQLite transaction without creating a database,
migrating its schema or returning plaintext. A wrong key, corrupt ciphertext or
unreadable database cannot retire an old key. An empty vault has no ciphertext
against which to authenticate its key. Legacy device keys are only looked up
and unsealed; they are deleted only after verification and successful retirement
of the referencing envelope. Cleanup denial preserves the old copy while the
verified new Keychain item remains usable on the next launch.

All **50 focused Swift tests** pass, including real ECIES compatibility with an
ephemeral software P-256 key, restart identity, no writes for ordinary old items,
authorization/write/readback failures, source conflicts, failed data checks,
cleanup failures and real SQLite password/tombstone/conflict authentication.
The native Core vault, sync and backup test suites also pass. Tests use temporary
databases and injected stores; they never access the user's real vault or keys.
Actual Secure Enclave unsealing still requires its original device and access
authorization; the software compatibility check does not claim hardware access
was exercised in this tool host.

Debug and Release Swift products build successfully, with the Core archive built
for both arm64 and x86_64 (Release uses NDEBUG Core). The Release executable no
longer references SecKeyCreateRandomKey or SecAccessControlCreateWithFlags and
contains no obsolete deferral-button text. The local debug application bundle
and English catalog were refreshed and signed with the Harbor identifier, then
passed strict signature verification; the running application was not restarted.

## Cross-page refresh audit on 2026-12-10

This audit targets continued UI activity after navigation, hiding, focus changes
and completed animations on macOS. It covers all ten Vault sections (hosts,
keys, forwards, snippets, known hosts, logs, sharing, appearance, account and
sessions), plus local SFTP, terminals/search, workspace panes, palette,
notifications, forms/menus, and remote-desktop controls/rendering.

The additional fixes are:

- `2b49840`: terminal search focus painting compares resolved layer colors
  before committing another transaction, including while hidden.
- `1b1f84d`: repeated settled color targets no longer invoke paint callbacks;
  an actual interrupted transition can still snap to its endpoint.
- `2e3270f`: appearance preview blink ticks do not invalidate detached, hidden
  or occluded terminals. Visible previews retain their blink behavior.

The other window-update observers already guard unchanged focus/action state.
Entrance animation cleanup removes its tracked view registrations. Page model
refreshes merge hidden browser invalidations. Transfer/pulse animations check
view visibility. Background session, sync and reconnect work has a separate
purpose from view animation and is not disabled by this audit.

A fresh isolated application exercised 30 navigation/idle scenarios, including
revisiting every section and leaving a search box or local SFTP browser hidden.
After a 500 ms settling period, one-second CPU samples were approximately
0–2%, and diagnostic replies remained below 1 ms. These are smoke measurements,
not stress, populated-vault, network-latency or first-frame benchmarks. Real
remote sessions and the user's running application were not restarted.

The focused regressions passed 21/21. An isolated app-host run covered 148 UI
test classes; the final merged results are **531 passed, 20 failed, 0 skipped**.
There are no remaining test-process crashes or timeouts. Two permanent fixture
repairs made the divider event hit its actual geometry and kept HostStore alive
while its borrowed identifier was copied; the original monitor-test crash was
in that test's dangling-pointer read, not the monitor implementation.

The remaining failures below require separate validation against current UI
requirements and lifecycle expectations. They are not counted as passing and
have not been relabeled as obsolete tests or fixed by these refresh changes.

| Test class | Failed cases | Observed discrepancy |
|---|---:|---|
| AccountEditorLayoutTests | 1 | Modal/field widths, including 540 vs 520 |
| AppearanceLayoutTests | 1 | Slider count and quantization assumptions |
| AppearanceSettingsLayoutTests | 1 | 34 vs 32 control height |
| AuxiliarySessionLifecycleTests | 1 | Auxiliary online/sleep/wake counts |
| ForwardTableLayoutTests | 1 | 12.5 vs 13 endpoint font |
| HostBrowseLayoutTests | 2 | Card badge bounds and narrow list columns |
| HostDrawerMotionTests | 1 | Single/double-click routing expectation |
| KnownBrowserTests | 1 | Retained browser state after navigation/wipe |
| NewTabPageTests | 1 | Expected query entrance animation absent |
| RemoteSettingsFlowTests | 3 | Host/session field geometry and resize |
| SSHAuthMethodEntranceTests | 1 | Rebuilt onboarding header entrance |
| SceneMotionTests | 1 | Same-section entrance animation retained |
| ShareJoinLifecycleTests | 1 | Modal still attached at delivery check |
| ShareLinkLayoutTests | 1 | One-point link box measurements |
| SnippetRefreshEditingTests | 1 | Incoming card not present at assertion time |
| SwitchMotionTests | 1 | Disabled/focus visual state |
| WatchDialogLayoutTests | 1 | Modal width, switch count and action bounds |

Local artifacts are under `.cache/ui-idle-audit/`: `report.md`, `after/results.json`,
`final-test-results.json`, `final-regressions.log`, and the individual `hosted/`
and `confirm/` logs. The signed debug app is `.cache/ui-idle-audit/Harbor.app`.

## Tooltip scope and lifecycle audit (2026-12-10)

Custom containers and buttons now share `ScopedToolTip` validation of visible
geometry, current pointer/hit target, content and window lifecycle. Terminal
link hints are invalidated with their VT/viewport context, host-card reuse drops
old hints, and forwarding details belong to the status pill. The complete
entry-point audit, regression results and baseline failure comparison are in
[macos-tooltip-audit.md](macos-tooltip-audit.md). The signed app is
`.cache/tooltip-audit/Harbor.app`.
