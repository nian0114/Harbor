# Windows parity work — 2026-12-09

> 2026-12-28 · Windows and Linux are integrated on the latest local `main` baseline (`12622933`). The next phase covers V7 additions FR-22 (Markdown preview), FR-23 (multi-agent collaboration), FR-24 (session recovery) and FR-25 (cross-protocol file drag and drop and path insertion). These items are outside this integration review.

The target remains the complete Windows desktop requested by the user, using
C and native Win32 APIs with the macOS UI as the reference. This checklist
extends the milestones in PRD section 8 and the implementation status in
windows/README.md; it does not redefine completion around the existing shell.

## Evidence and outstanding work

| Area | Current evidence | Remaining acceptance/work |
| --- | --- | --- |
| FR-01/18 hosts | Vault CRUD, quick-connect, ordered jumps, config/JSON import, timed undo; portable regressions pass | Detail drawer, cards/list, grouping and connection guidance parity; native acceptance of undo, config import and multihop |
| FR-02 credentials | Key generation/import and saved credential paths | Full auth options, agent/certificate workflows and missing-account guidance |
| FR-03/04/16 terminals | Local/SSH tabs, recovery, nested splits, docking/merge, three tab display modes, guarded broadcast and stable running-tab/window close confirmation have native evidence | Remaining tab actions; exact workspace/broadcast/dialog visuals; terminal rendering and visual/DPI/IME parity |
| FR-05/19 SFTP | Native transport, dual Local/SSH panes and transfer queue; Windows 1 GiB hashes, active cancel/retry/reset/close and two-connection remote staging pass | Network interruption/retry, separate remote hosts; multi-select/context menu/breadcrumb/delete undo, drag-out to Explorer and full visual/keyboard parity |
| FR-06 forwarding | Native Local/Remote/SOCKS5 and ProxyJump; rule editor, persisted start/stop, bulk/export/undo, live counters, SSH/SFTP autostart and network recovery pass Windows desktop tests | Complete visual/DPI/accessibility and desktop-tunnel integration |
| FR-07 desktop | Windows RDP/VNC client absent | Display/input/audio, SSH tunnel and real desktop acceptance |
| FR-08/09/10 | Snippet variables, preview and guarded sending pass native dialogs and real ConPTY; Known Hosts and logs implemented in part | Snippet scope editor, search, History, cards and broadcast; real SSH sending; remaining Known Hosts/logs operations |
| FR-11/12/13 | Sync, sharing and notifications absent | Native UI and protocol integration, cross-client interoperability and completion notifications |
| FR-15/21 appearance | Native GDI tests and desktop checks pass for six app palettes, nine terminal palettes, tab colors and persisted settings | Modal/layout/font/DPI/accessibility parity and full settings; high contrast and complete visual comparison |
| FR-20 command palette | Native Ctrl-K palette passes keyboard/mouse, fuzzy search, real SSH/ConPTY, scoped Snippets, guarded workspace actions and stale-result refusal | Visual/DPI/accessibility and IME acceptance, 640x420 whole-window layout |
| Delivery/NFR | Prior development archive recorded in README | Fresh release build/package, dependency audit, runtime/security/performance and visual acceptance |

Platform-specific Android requirements are not Windows features. P2 items
(serial, persistent remote sessions, etc.) retain their PRD scope and need an
explicit requirements audit before final completion; they are not implicitly
claimed by the work above.

## Next validation and implementation sequence

1. Finish remaining tab actions and window policies; New Tab search/quick-start
   and three tab display modes have native evidence recorded below. Continue tracking the one-off
   SSH connection crash below; do not substitute successful stress runs for
   a root-cause fix. Validate each change on the native Windows desktop.
2. Complete host/authentication/jump-chain workflows using the shared core,
   with real multihop and authentication fixtures.
3. Complete the remaining SFTP operations and interruption acceptance, then
   implement RDP/VNC and forwarding-to-desktop integration using shared core.
4. Integrate sync/sharing/monitoring and remaining Mac UI interactions.
5. Audit every applicable PRD acceptance item and NFR against current native
   evidence, then build and verify a distributable Windows package.

The Windows desktop runner is available again. Native Snippet acceptance below
has passed; each remaining workflow still needs its own implementation and
acceptance evidence.

## Host deletion update

Windows host deletion now reports persistence failures, closes matching
terminal tabs after a successful write, and offers a cross-page nine-second
undo. The real-Vault test covers retained order/group/secrets, failed delete,
failed restore/retry and expiry. Win32 syntax checks pass. Native desktop
acceptance, danger-styled confirmation and complete detail-drawer parity
remain outstanding. Undo restores data only, not closed sessions.

## Ordered SSH jumps update

The Windows host editor now adds, removes and reorders saved SSH jump hosts.
Saved, imported and quick-connect routes feed the shared SSH transport; each
hop uses its own credentials and missing-username prompt. Strict route reads
reject malformed lists, unavailable hosts, duplicates and self references.
Reconnect reloads the jump records and computes input identity from the actual
assembled route. Linux Vault/route regressions and the real SSH suite pass,
including two-hop command and bulk transfer. Strict MinGW syntax checks pass. Windows desktop and transport
acceptance, visual alignment and system biometric verification are incomplete.

## Latest committed integration

Host import/export, jump editing and deletion undo are integrated in the native
application. Hostio, Vault and host-store regressions pass; integrated Win32
sources pass MinGW syntax checking with warnings as errors. Terminal palettes,
cell styles, cursor modes and editor keyboard routing are committed, with
native tests and desktop scripts prepared. The refreshed native validation
below supersedes the original execution gap. Full visual acceptance,
DPI/accessibility and the unimplemented feature rows above remain required.

## Snippet delivery update

Windows now resolves variables, previews the expanded command and sends to
the original terminal with the saved append-Enter policy. Approval is bound
to the session generation and input revision; stale input and changed/deleted
records are refused. Local ConPTY remains an unknown input context and always
requires confirmation. Recognized secret prompts are blocked.

The native encrypted-Vault/dialog test and real ConPTY desktop script pass,
covering defaults, explicit empty/repeated values, Unicode paths, cancellation,
paste-only, one-time execution and stale-input refusal. Linux shared Snippet,
allocation-failure, VT, session and offline-input tests pass (5/5). Native
editor keyboard tests also pass after the separate Tab/Return routing fix.
This does not complete FR-08: scope editing, search, History, card interactions,
broadcast, sync and real SSH Snippet acceptance remain outstanding.

## Refreshed Windows runner results

The current application builds on Windows 10 build 17763; all eleven default
Meson tests and the interactive editor/prompt/Snippet tests pass. Terminal UI
acceptance passes navigation, independent tabs, clipboard execution,
selection/search and teardown. Theme acceptance passes all six app palettes,
nine terminal palettes, retained session handles and persistence across
restart. These checks cover the tested surfaces and workflows; they do not
prove DPI, high contrast, full visual parity or the absent feature rows.

## Native SFTP transport update

Windows now links the shared SFTP engine using WinSock waits and native UTF-8
path adapters. Native tests pass binary/Unicode I/O, sparse sizes over 4 GiB,
failed replacement, reserved/device path rejection and existing junction
refusal. Real SSH/SFTP acceptance passes an 8 MiB SHA-256 round trip,
recursive directories, conflict policies, permissions, queued cancellation,
idle wakeup and cleanup. Linux SFTP regression passes. This establishes the
transport boundary; desktop evidence is recorded below.

## SFTP desktop update

The native two-pane SFTP tab is integrated into Sessions. Independent target
selection, Vault-backed connections, directory history, filtering, hidden
files and file operations feed the actual transfer queue. Local, upload,
download and staged remote-to-remote copies share conflict choices and
cancel/retry controls. Terminal operations reject nonterminal tabs.

The full application builds on Windows; the local worker test passes
Unicode/binary recursion, conflicts, cancellation and staging cleanup. The
desktop fixture passes upload/download SHA-256 equality, rename conflicts,
filter retention, pane independence, remote file operations, two-connection
staging, reset and terminal preservation. The extended native fixture passes
1 GiB round-trip hashes, active cancellation and same-row retry, reset during
an overwrite download, and declined/confirmed close during an overwrite
upload. Original files remain intact and temporary files are cleaned up.
Retired connections drain cancellation before releasing their transports, and
request ownership stays tied to the original transport when panes are reused.

The 128 MiB transport regression proves an active download's partial file is
still open before cancellation. It fails on the previous core and passes after
closing the native handle before deletion; Linux SFTP regression also passes.
Network interruption/retry, separate remote hosts and full visual/keyboard
acceptance remain outstanding. Multi-select, pointer-targeted context menus,
breadcrumb navigation, deletion undo and drag-out to Explorer remain work.

The native permissions dialog now provides an owner/group/others rwx matrix,
special bits and synchronized octal input. Native tests pass every bit in both
directions, invalid input refusal, special-bit preservation, Enter/Escape and
focus restoration. The real desktop fixture passes changing 644 to 755 through
the matrix, reopening from the server and cancellation without remote changes.


## SFTP editing copies update

Open launches local files with their Windows association; remote files first
download to a unique local directory. Open with uses the native application
chooser. A persistent editing-copy selector reports saved local changes and
offers explicit Upload back, Open folder and Open with actions.

Save-back is pinned to the original pane connection generation and full remote
path. It requires overwrite confirmation, refuses saves changed during that
confirmation, and uses a locked background snapshot. The upload verifies that
the remote path still names a regular file. Later editor saves remain pending
after an earlier snapshot completes. Reconnecting even the same saved host
cannot retarget an old edit. Completed editing copies survive reset/tab close
for recovery and for editors that remain open; failed unopened downloads are
cleaned up.

Native Windows tests pass atomic replacement detection and snapshot
reader/writer exclusion. The real desktop fixture passes local/remote launch,
Unicode saves in Notepad, declined/approved save-back, original-path SHA-256
equality after navigation, stale-approval refusal, 128 MiB immutable snapshot
upload with a concurrent later save, original-session refusal after reconnect,
native Open with chooser cancellation, remote directory replacement refusal,
and retention through reset and declined/confirmed close.


## SFTP drag/drop update

Explorer can drop multiple Unicode files and recursive directories onto either
connected Local or SSH pane, without requiring the other pane to connect.
Dragging a file/folder between the two file lists uses the same local,
upload/download or staged remote-copy queue. Escape, losing capture, closing
or resetting the source cancels the gesture; the captured source path and
connection generation cannot silently change during the drag. Queue conflict
policy applies, including explicit confirmation before overwrite.

The full Windows application builds. Actual Explorer/mouse acceptance passes
multi-file/Unicode/recursive upload and downloaded hashes, Explorer drops into
Local with recursive hashes and rename conflicts, pane upload/download,
Escape cancellation, rename/skip policies, declined overwrite, and two-remote-
connection staging hashes. The earlier complete 1 GiB SFTP lifecycle fixture
also passes after integrating editing copies. Dragging remote files out to
Explorer and multi-selection within Harbor's file lists are still outstanding.


## Native command palette update

Ctrl-K and the Commands button open the native palette on every main page.
Prefix, title substring, keyword and Unicode subsequence matching follow the
Linux ranking order with stable ties and at most nine results. Hosts, pages,
applicable Snippets and Local/Workspace/Appearance/log CSV/SFTP commands invoke
the existing application workflows. Up/Down wrap and scroll; Escape or Ctrl-K
restore the original focus and edit selection. IME composition retains its
Enter/Escape handling.

A result owns its identity and object snapshot. Execution re-reads the Vault
and refuses changed/deleted records. Snippets stay bound to the original
terminal generation and scope, then use the existing variables/preview/input
guard. Mouse execution requires a release on the same item and filter
generation; dragging out, rebuilding or losing capture cancels the press.
Filtering resizes only the palette, with a bounded scrolling list in short
windows. Native Windows acceptance passes every-page Ctrl-K, focus/selection
restoration, nine-result wrap/scroll, empty/fuzzy/keyword search, Unicode
Snippet preview/cancellation/paste-only ConPTY delivery, real SSH activation
and host/group/global scope matching, CSV save-dialog entry, SFTP activation,
mouse release/drag-out/filter-generation guards, switched-terminal refusal and
concurrent Vault deletion. The palette preserves the current main-window
dimensions and scrolls to the last result.

The existing terminal UI, guarded Snippet and appearance desktop regressions
also pass after integration, including independent ConPTY tabs, Unicode
clipboard/search, all application/terminal palettes and restart persistence.

The current shell still enforces a 1120x780 minimum; 640x420 whole-window
acceptance is not claimed. Full visual, DPI/accessibility, native IME acceptance
remain open. Workspace command integration is recorded below.

## Workspace command palette update

The palette now exposes context-appropriate Split right/down, 2 x 2 grid,
Move pane to new tab and separate Start/Stop keyboard broadcast commands.
These reuse existing workspace operations. New splits remain empty pickers;
broadcast still requires the native target chooser with default Cancel.

Each result is bound to the opening tab/focused pane, complete layout, content
HWNDs, session generations and broadcast membership revision. Dispatch after
the palette closes revalidates the complete original scope. It cannot silently
retarget a new tab, replaced/reconnected session or changed broadcast state.
Availability checks work while the palette disables its owner; SFTP, hidden
workspaces, inappropriate picker detach and splits above six panes are absent.

Native Windows build and the dedicated workspace-palette fixture pass
picker/grid/cap behavior, retained real ConPTY state/history, Escape preserving
search selection, default-Cancel/explicit broadcast approval, real-time input,
stale Stop refusal, detach retaining the original HWND, switched-tab/removed-
picker/hidden-page refusal, SFTP exclusion and same-HWND SSH reconnect refusal.
The existing palette, nested-workspace and guarded-broadcast desktop suites
also pass after integration. Strict Win32 syntax and i18n checks pass. Light
and dark desktop captures were inspected; full visual/DPI/accessibility/IME
and the 640x420 whole-window requirement remain outstanding.

## Native forwarding transport update

Windows now builds the shared Local, Remote and SOCKS5 engine. Socket handles
retain native width; accepted sockets are nonblocking/non-inheritable, local
listeners use exclusive binding, and the private WinSock wait set covers the
256-client engine limit. Failed connects use select/SO_ERROR on older Windows
10, and bounded idle peeks detect transport EOF without a readable-data spin.

Native Windows acceptance passes 80 concurrent binary echoes, an 8 MiB Local
transfer, fragmented SOCKS5 IPv4/domain requests, unsupported authentication and
UDP refusal, a 2 MiB Remote transfer to Windows loopback, byte counters,
bidirectional half-close, bind conflicts, port reuse, real ProxyJump and active
cancellation. The 270-watch socket regression and Linux forwarding suite pass.
Acceptance exposed two shared bugs, fixed in separate commits: peer EOF no
longer discards reverse-direction responses, and the 64th accepted connection
is no longer abandoned at the per-sweep budget boundary.

This establishes transport support; native rule editing, lifecycle management,
autostart, desktop interactions and visual acceptance remain to be integrated.


## Forwarding management update

The Windows Port Forwarding page now manages encrypted Vault rules using stable
SSH host IDs. Local/Remote/Dynamic forms validate numeric listen addresses and
ports, preserve target drafts when switching type, retain failed-save drafts,
and reject stale records. Missing saved hosts cannot silently fall back to
another host. Running rules must stop before editing.

Start/stop persists enabled intent, displays actual listening ports and traffic
counters, and restores enabled rules at launch. Permanent start failures disable
persisted intent; transient network failures use the recovery policy below. SSH and SFTP connection events start matching autostart rules across
pages. All routes reuse the current Vault credentials, missing-user prompts,
ordered jumps and Known Hosts verification; changed host keys are refused.
Rules deleted or changed externally stop their old session rather than
silently retargeting it. Closing the application cancels every worker while
retaining enabled intent for the next launch.

Native desktop acceptance passes form validation and bind conflicts, draft
retention, save/reopen/cancel, search, real binary traffic and half-close for
all three rule types, live counters, SSH and SFTP autostart, restart recovery,
stopped-rule persistence, failed-start persistence, retry and declined/confirmed
deletion while active. The dedicated fixture requires PTY for SSH and an SFTP
subsystem for its separate autostart checks.

All twelve configured native default test programs and the extended editor
keyboard test pass after integration. Terminal UI, Snippet, appearance and
command-palette regressions also pass.

Bulk actions, JSON export and deletion undo are accepted in the update below.
Network recovery and inline row controls are accepted in the updates below.
Full visual/DPI/accessibility and FR-07 desktop-tunnel integration remain open.


## Forwarding bulk actions and undo

The native actions menu starts/stops all saved rules independently of the
current filter and exports their JSON through an atomic Unicode-path writer.
Export cancellation does not write a file. Failed replacement preserves an
existing destination through the shared bundle-file implementation.

Deleting a rule now retains a cross-page, nine-second Undo action. Undo restores
stopped rules without starting them and requeues previously enabled rules only
after their old worker has drained. Concurrently changed deleted endpoints are
refused; an already restored record is preserved. Failed deletes retain the
session, failed restores retain the undo opportunity until its deadline, and
expired actions cannot revive a rule.

Windows 10 desktop acceptance passes the full management fixture, including
native menu start/stop with hidden rows, real SOCKS5/Remote traffic, Save dialog
cancellation and Unicode-path JSON fields, cross-page active/stopped undo,
injected delete/restore failures, retry within the deadline, expiry and restart
persistence. The fixture uses actual filename editing and handles Windows
PowerShell 5 JSON-array behavior. Strict Win32 compilation and i18n checks pass.


## Forwarding network recovery

Transient DNS, connection, handshake, channel and disconnection errors retain
enabled intent and retry after 1, 2, 5, 10 and then 30 seconds. The UI shows
Reconnecting and a countdown. A successful listener resets the backoff.
Authentication, host-key refusal, bind/forwarding errors and user cancellation
remain permanent failures. Each retry waits for the old worker to exit, reads
current credentials and revalidates the original rule's endpoint and enabled
state. An externally changed, disabled or deleted rule cannot be silently
restarted or retargeted. Stop, delete and application shutdown cancel pending
retries; exit retains saved enabled intent.

A disposable Windows loopback proxy cuts only the fixture's SSH transport.
The new test fails on the previous implementation and passes real socket loss,
backoff and resumed binary half-close traffic for Local, Remote and SOCKS5.
Offline exit/restart, a user-stopped retry, delete/undo while reconnecting,
bulk retry cancellation and an external target-port edit all pass. After the
external edit, the rule stops, retains the changed value and makes no further
SSH attempts until the user reviews and explicitly starts it.

The complete forwarding management fixture also passes with recovery enabled,
including permanent bind failure, persistence, all three traffic paths,
autostart, bulk actions, native JSON export, fault-injected undo and expiry.
Native and strict cross compilation pass. The transport reconnect restores
listeners for new connections; interrupted client streams are not replayed.


## Forwarding keyboard and row menus

The forwarding page now has an explicit Tab/Shift-Tab sequence through quick
connect, Commands, enabled toolbar controls, search, the list and timed Undo.
Ctrl-F focuses/selects search; Ctrl-A selects its text. Space toggles the
selected rule, F2/Enter edits a stopped rule and Delete opens confirmation.
Shift-F10/Menu and pointer right-click expose row start/stop, edit and delete.
Popup execution is bound to the original rule and refuses a changed/deleted
Vault snapshot. Editor and delete confirmation closure restore useful focus.

Windows 10 native desktop acceptance passes the complete sequence, skipped
disabled controls, command-palette focus restoration, actual search typing,
keyboard/pointer menus, real binary tunnel traffic, stale-popup refusal,
default-No deletion, confirmed deletion and keyboard Undo. The shortcut
fixture explicitly selects the English keyboard layout: Chinese IME preedit
was correctly held until commit and is not equivalent to missing Edit text.
Full IME acceptance remains outstanding. Inline row controls are covered below.

    powershell -File scripts/test-windows-forward-keyboard.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe


## Windows 10 font fallback correction

Windows 10 LTSC 2019 resolves the requested Segoe UI Variable face to SimSun
because that variable font is not installed. The native GDI face audit confirms
Segoe UI resolves to Segoe UI on the same machine. Main UI and title fonts now
request that supported family. The application builds and the forwarding form
and page open successfully; the captured page shows the intended sans-serif
labels and heading. This corrects font selection, not the remaining global
DPI/layout or full visual-parity requirements.


## Forwarding inline row controls

Each rule now has a native checkbox switch plus edit/delete buttons in a
130-pixel actions column with 14-pixel end padding. Type, traffic and status
columns use 82, 88 and 94 pixels; listen/target use 20%/22%, and the host takes
the remaining text width. The table keeps 32-pixel rows and compresses text
columns in narrow windows. Native buttons keep checkbox state and descriptive
accessible names/tooltips while their switch/pencil/trash faces use the app
palette. Tab visits the selected row's enabled actions.

Rows and controls remain bound to rule IDs, with in-place text/state updates
instead of rebuilding the entire list every second. Filtering and scrolling
hide offscreen controls without retargeting handles. A pointer/Space press
captures the displayed Vault snapshot; a held press is refused if the record
changes, including across a statistics refresh. Hiding the pressed row cannot
activate another row. Hidden or disabled focused controls return focus to a
visible control.

Windows acceptance passes actual inline mouse/Space traffic, editor state,
keyboard traversal and focus retained through live updates. It also passes
long host names at the 1120x780 shell minimum, nonoverlapping action geometry,
filter/press cancellation, held-press concurrent edits, declined/confirmed
row deletion, Undo identity and multiple screens of scrolling. Keyboard,
network recovery and complete management regressions all pass after the
in-place refresh change. Captured light/dark pages at the shell minimum show
the live switch state, disabled editing and separate edit/delete targets;
long host labels truncate within their column and do not cover the actions.
The native header, toolbar and selection still need complete theme parity.

    powershell -File scripts/test-windows-forward-rows.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe

This does not establish whole-window 640x420, arbitrary DPI, screen-reader or
complete theme/layout parity. FR-07 desktop-tunnel integration is still absent.


## Nested workspace update (2026-12-10)

Windows now uses stable tab/pane identities and a nested binary split tree,
independent of pane creation order. Local/saved-SSH pickers connect only on
explicit selection; split, grid, close and detach preserve live terminal
windows and VT state. Ratios, lone-picker identity, stale action rejection,
creation-order focus and scrollable picker controls have native evidence.
The four-pane preset retains additional panes (six total maximum).

The sanitized portable model test, Windows native model test, all 14 actual
Meson tests, real ConPTY/SSH workspace acceptance and existing terminal,
theme, Snippet and command-palette regressions pass. Light/dark 1120 x 780
screenshots were inspected. The compact SSH recovery issue found in those
screenshots is fixed in the separate update below.

This is one part of FR-03, not complete Windows parity. Drag docking/merge,
broadcast, running-session close confirmation, remaining tab operations,
visual/DPI/accessibility/IME and smaller-window acceptance remain open,
alongside the other outstanding PRD areas above.


## Compact recovery status fix

Narrow SSH panes now retain a readable status: inactive actions are hidden,
active actions wrap below the label when needed, and the terminal receives
the updated available row count. Application UI fonts replace the stock
Windows font. Existing buffered-input confirmation and guards are unchanged.

A native Win32 geometry/state test passes at 120/240/380/900 pixels; real
ConPTY/SSH workspace regression and new light/dark screenshots pass. The
remaining recovery keyboard/accessibility/DPI and real disconnected-shell
acceptance are not implied by these layout checks.


Grid follow-up: the preset gives keyboard focus to the first creation-order
pane and places extras to the right. The native fixture now actually invokes
the six-pane menu action and verifies both focus and geometry (job 135);
earlier six-pane checks established retention but not preset execution.


## Workspace docking and merging update (2026-12-10)

Native pane-header dragging now docks at four edges, swaps at center and
detaches across the full tab-bar width. Single terminal tabs merge into
another terminal/Workspace tab or visible content. All operations retain
the original live session/window/VT, creation order and surviving ratios.
Stable source identity and current hit testing guard release; Escape,
hidden/disabled/removed sources, target removal, occluding windows and
deactivation/minimize cancel pending and active gestures.

Real mouse + ConPTY + SSH acceptance passes (jobs 138–142), as does the
existing split suite (job 140). Sanitized model tests and strict MinGW checks
pass. Four native drag-feedback screenshots were inspected (job 141).
Existing terminal and command-palette regression also pass (job 143).
Functional drag/merge is now present; exact overlay alpha, hint icon/blur/
shadow, highlight color animation and broader visual/DPI/accessibility/IME
parity remain outstanding, as do broadcast and the other unfinished PRD rows.

## Guarded workspace broadcast update (2026-12-10)

Windows now routes live key/paste events to explicitly selected Local/SSH
participants through Ctrl+Shift+B and a visible footer toggle. The native
chooser exposes Idle/Busy/Unknown/unavailable states and defaults to Cancel.
Per-pane exclusion is immediate; restoration requires fresh confirmation.
Counts use actual live panes without creating or authorizing sessions.
Original HWND/generation/input-context snapshots guard every send; only the
accepted write advances its authorized revision. Changed sessions, contexts,
sensitive prompts or topology/layout changes stop the scope. Snippet/dialog
approvals keep their stricter output revision checks; a partial dispatch
stops and reports the partial delivery without replaying the source event.

Native ConPTY acceptance passes selection/default cancellation, live typing,
history/control/paste, excluded independent input, restoration, picker counts,
theme retention, stale approvals and asynchronous sensitive prompts (job 151).
Real SSH peers verify exact bytes and mixed Local/SSH dispatch; OSC busy/idle
changes revoke the scope and require new approval (jobs 148/150). Ended peers
and same-window reconnection retain history without inheriting authorization
(job 154 and five debug repetitions in job 155). Ordinary terminal Ctrl+C/Ctrl+L
encoding was corrected separately in `8f934f6`; real ConPTY cancellation and
the existing terminal UI suite pass. Strict MinGW and i18n checks pass.

Exact workspace colors/icons/animation, excluded-pane opacity, header layout,
broader DPI/accessibility/IME and narrow-window acceptance remain open. This
update does not complete FR-03 or the other Windows PRD rows.

The complete SSH/ended-peer/reconnect fixture and existing Snippet, split and
real-mouse docking regressions pass together (job 157). One USER32 access
violation occurred during the second SSH connection before broadcast was
enabled (job 152). Subsequent full/debug regressions and twenty fresh
two-peer connection runs with exception tracing pass (jobs 154/155/157/158),
but the cause is unresolved. Keep this stability issue open; do not infer
that it is fixed from later successful runs.

## Session closing update (2026-12-10)

Close focus follows the PRD's next-session/right, previous-session/left, then
Vault rule while preserving unrelated SFTP tabs and background input selection
(`d4a36bc`, native job 160). Live terminal/Workspace tabs now require one
default-Cancel confirmation, and window closure also warns for pending file
transfers/editing copies. Cancel leaves the existing session/broadcast/input
state intact. Stable pane/content/session snapshots prevent delayed consent
from closing replaced, moved or reconnected sessions. Duplicate requests are
ignored; ended/picker-only tabs close without a running-session prompt.
Native real ConPTY/SSH acceptance passes these cases, including same-HWND
reconnect and focus restoration after a new unrelated tab (job 162). Exact
dialog styling, DPI/accessibility and the remaining tab/window policies are
still open.

The close change also passes the existing terminal, theme, Snippet, split,
drag, Local/SSH broadcast and command-palette suites. Real SFTP editing
verifies cancelled/confirmed owner closure with unuploaded local copies
retained and existing save-back hash/snapshot guarantees preserved (job 163).

## Tab keyboard selection update (2026-12-10)

Focused native tabs now support Return/keypad Enter/Space activation. Arrow,
Home and End navigation retains tab-strip focus until explicit activation.
Holding an activation key cannot leak its repeats into the terminal after
focus moves. Original sessions and output remain unchanged. The dedicated
native fixture fails on missing Return activation before the fix (job 172)
and passes after it, including exact raw SSH bytes, Local/SFTP navigation and
background tab removal (job 173). Close-focus and nested-workspace regressions
pass (job 174), as do strict Win32 syntax and i18n checks. Full tab modes,
New Tab and visual/accessibility parity remain open. Sidebar traversal is
recorded below.

## Sidebar keyboard navigation update (2026-12-10)

The native sidebar now participates in shell Tab/Shift-Tab traversal in page
order and scrolls its own viewport to reveal the focused item. Main-page
buttons are tab stops with Enter activation. Return/keypad Enter routes once;
Space routes only on release and is cancelled by focus loss, disabling,
hiding, removal, a pointer press or window deactivation/minimization. Native
button actions check their current identity and visible/enabled ancestry.

The real Windows fixture passes both traversal directions, real host-editor
open/cancel, repeat-key settings-draft preservation, Space timing and
cancellation, hidden/disabled button refusal, narrow-viewport focus reveal,
forwarding traversal, terminal Tab byte 09 and preserved ConPTY/SSH sessions.
Removal of a pressed control cancels its pending action (job 178). The small
viewport test does not establish 640x420 whole-window parity. Full screen-
reader, DPI/IME and visual acceptance remain outstanding.

The existing terminal UI, six-theme, command-palette and forwarding-keyboard
regressions pass together, including actual tunnel traffic (job 179). Native
light/dark focus indicators and the shortened scrolling viewport were inspected
(job 180). Strict Win32 syntax and i18n checks pass.

## New Tab search and quick-start update

Independent Ctrl-T/plus/palette pages now retain native search/selection and
replace their stable original slot with Local, saved/temporary SSH or a
two-empty-picker Workspace. Search includes Unicode names, address/user,
tags and saved group names. Recents use exact log host IDs with timestamp
fallback and deterministic ties; Windows SSH/reconnect logs retain those IDs.
Empty Enter re-reads the Vault/routes and skips invalid/deleted recents.
Unsupported saved protocols cannot become fabricated SSH targets.

Native Windows acceptance covers real saved/temporary SSH, retained ConPTY
state, cancellation/query preservation, new-host refresh, stale host/slot
refusal, rebuilt pointer and disabled-owner keyboard cancellation, result
scrolling, simulated IME routing, strict IPv6/port parsing and empty-Vault
dual Local startup. Authentication still uses the current native editor and
prompts: the specified two-step guide remains in host/auth work. RDP/VNC and
full visual/DPI/accessibility/native IME acceptance remain open.

Existing close-focus, six-theme, nested-workspace, mouse docking, tab-keyboard,
sidebar and both command-palette regressions pass after integration, including
real SSH/ConPTY and exact input bytes. Strict MinGW syntax and i18n checks pass.
Light/dark and minimum-window empty-state captures were inspected; search
hints also work with classic Windows edits and Local rows show the actual shell.

## Vault return policy update

Closing the last session now returns to the previous Vault section rather than
always Hosts, while retaining SFTP/New Tab pages. Non-session fallback follows
the same section memory. Removing the internally selected session while Vault
is visible does not rerender the page or disturb input focus/selection.

The dedicated native regression fails on the prior build and passes for every
sidebar section after the fix. Existing close-focus and guarded live-close
fixtures also pass, including real SSH reconnect identity and stale consent
refusal. Strict MinGW syntax and i18n checks pass. Other tab/window policies
remain in the next implementation sequence.


## Tab display modes and repaint responsiveness

Windows now saves `tab_mode` as auto/always/never, with unknown values falling
back to automatic. Active labels remain expanded; inactive SFTP tabs compact
when other tabs exist. Automatic mode uses natural expanded widths. The native
tab control retains keyboard selection, scrolling, hit testing and complete
MSAA titles/roles/states while actual item geometry follows the prototype's
260 ms ease transition. System reduced animation applies final widths at once.
Classic-control tooltips show the full title and clear on page hide.

Native acceptance passes all modes, resize thresholds, overflow/reveal,
intermediate geometry, tooltips, actual ConPTY/query-state preservation,
unrelated preference retention and restart persistence. It exposed an existing
terminal repaint stall that delayed animation dispatch until its final state.
The separate repaint fix composes a frame and avoids redundant default blank
cells; the same fixture now observes intermediate widths. Full/partial repaint
stress keeps GDI resources stable.

Native workspace/docking, keyboard/sidebar, workspace-palette, New Tab,
guarded-close, terminal UI, close-focus, cell-style and all theme regressions
pass together (jobs 210–211). Strict MinGW and i18n checks pass. Remaining tab
actions/window policies, full visual/DPI/accessibility/IME and NFR acceptance
are still required.

Light, compact-tooltip, overflow, settings and dark desktop captures were
inspected with the passing native fixture (job 212).


## Inline tab rename update

Terminal/Workspace context menus now support inline renaming while preserving
the active tab on background right click. Single-terminal Split right/down and
guarded Close reuse the real session operations; Workspace offers Rename/Close,
and SFTP/New Tab exclude this session menu. F2 from the strip uses the same
native editor.

The 136x22 edit forces its original tab expanded, trims Unicode whitespace and
limits names to 40 Unicode characters. Enter/blur commit, Escape cancels;
IME composition retains key ownership and committing-key repeats are consumed.
Custom names remain local to the tab across metadata, workspace transitions and
SSH reconnect. Menus revalidate layout/content/generation before dispatch;
tab removal and Vault navigation clear editing/menu state.

Duplicate tab/new window, monitoring and complete native menu visual/DPI/
accessibility parity remain outstanding; this does not close the tab/window
requirements.

Native rename acceptance passes the full real ConPTY/SSH fixture (221–222),
including guarded menu Close and stale reconnect identity. Light, compact and
dark desktop captures were inspected; strict MinGW syntax and i18n pass.

The integrated workspace/docking, keyboard/modes, palette, New Tab, close and
theme regressions pass after rename (job 223).

## Independent tab duplication update

Connected/ended Local and SSH tabs now duplicate into a fresh session directly
to the source's right, retaining an independent custom title. Background
sources remain stable until the new tab activates. Saved targets re-read
current routing/authentication; one-time configuration remains unsaved.
Cancellation before session creation leaves no placeholder. Source identity
is revalidated after modal credential preparation.

New-window duplication/global policies, monitoring and the remaining tab
visual/DPI/accessibility work are still required.

Native duplicate and updated rename suites pass together (job 226), covering
fresh ConPTY environment/history, distinct SSH transports and input, ended
sources, insertion/selection, independent aliases, updated saved credentials,
cancelled username preparation, removed source refusal, and unsaved SSH copies.
Menu, Local and SSH captures were inspected. Strict MinGW syntax, i18n and
diff whitespace checks pass.
