# Harbor for Windows

This directory contains two separate Windows components.

- The native C/Win32 desktop client lives in `src/`, `include/` and `tests/`.
  Its Meson targets are defined in `meson.build`.
- The remote Windows host components live in `agent/` and `helper/` and use
  `version.rc`. They have separate builds and are excluded from the desktop
  client target.

The desktop UI uses Win32 windows and controls, with Direct2D/DirectWrite
available for custom surfaces and terminal rendering. Windows DPAPI protects
the encrypted vault key. Data is stored in `%LOCALAPPDATA%\Harbor` by default. Set
`HARBOR_DATA_DIR` to use an isolated data directory.

## Build target

Run these commands in an MSYS2 UCRT64 shell on an interactive Windows
desktop. The recovery layout test checks native window visibility and can
fail in a service or SSH session. Enable Python UTF-8 mode for the shared
source checks on systems with a legacy default code page.

```bash
export PYTHONUTF8=1
meson setup build-win -Dlinux=false -Dwindows=true -Dserver=false
ninja -C build-win
meson test -C build-win --print-errorlogs
```

The desktop PowerShell checks also need the UCRT64 bin directory on PATH.
Use a dedicated test server and disposable identities for SSH and SFTP.
The optional broadcast peer referenced in the historical checks below is
an external fixture in this checkout.

## Current implementation status

The native shell currently includes:

- Vault-backed host create/edit/delete and host search.
- Top-bar quick SSH drafts: enter [ssh ][user@]hostname[:port] (including
  bracketed IPv6) and press Enter. Review authentication, connect once without
  saving a host, or save the draft. Escape clears the search input.
- Key list, Ed25519 generation, supported private-key import, public-key copy,
  and cascade deletion through the shared C APIs.
- Snippet editing and guarded delivery to the original Local/SSH terminal,
  with variable defaults, command preview and an optional appended Enter.
- Known Hosts browsing and editing/import/export actions.
- Six prototype application palettes with independent terminal preferences,
  immediate application, selected navigation and persistent appearance mode.
- Settings read/write for UI theme, terminal theme, font size and scrollback.
- Logs browsing, CSV export and confirmed clearing.
- Embedded independent local and SSH tabs in Sessions; Ctrl+Tab and
  Ctrl+Shift+Tab switch tabs, Ctrl+W closes the active tab.
- Nested Workspace splits (up to six panes), Local/saved-SSH pickers,
  draggable dividers, four-pane grid, individual close and detach-to-tab.
  Existing terminal windows, sessions and VT history survive layout changes.
- Pane-header drag docking/swap/detach and single-terminal tab merging into
  other terminal/Workspace tabs or visible panes, with live drop feedback.
- Terminal drag selection, Unicode clipboard copy, Select All and Find in
  visible output and scrollback (Ctrl+Shift+C / Ctrl+Shift+F). Find supports
  Chinese wide characters, combining marks, next/previous and Escape.
  Shift-drag selects text when terminal applications request mouse input.
- A ConPTY Local terminal using the shared VT parser and renderer, retaining
  history and copy after the shell exits.
- DPAPI protection for the local Vault data key.

SSH shell connections now use the shared libssh2 transport. Select a saved
SSH host and click Connect SSH or double-click it. Password prompts, saved
passwords, Vault private keys and local identity files are supported. The host
editor offers password prompts, file browsing and Vault-key selection; editing
a host preserves existing authentication unless a new mode is selected.
Unknown host keys offer save-and-connect, connect-once or reject (default).
Saving must succeed before connecting. Changed keys display a warning and can
only be accepted for that connection; existing trust records are not replaced.
Imported and saved Known Hosts entries are checked before authentication.
Saved/imported explicit jump chains now reach the shared SSH transport;
the jump editor is implemented; Windows native multihop acceptance remains pending.
SSH agent selection is not yet wired to the Windows UI.
SFTP opens as an independent Sessions tab with two Local/SSH file panes,
directory operations and a real transfer queue.
RDP/VNC, sync, sharing and notifications remain
unimplemented in this Windows client.
The Windows milestone links the portable local-data and VT subsystems;
SSH shell and session workers use native WinSock handles; the remaining
POSIX transport engines are excluded pending native adapters.

## Windows verification (2026-12-09)

The earlier desktop milestone was verified on Windows 10 Enterprise LTSC 2019
x64, build 17763.316, using MSYS2 UCRT64 GCC 16.2.0, Meson and Ninja. Those
results describe the milestone below, not all subsequent changes. The Windows
desktop runner is available again. The latest Snippet acceptance is recorded
at the end of this document; other feature-specific gaps remain explicit.

- The native application builds, links and launches on this machine.
- DPAPI store reopen, encrypted credential persistence, idempotent close and
  corrupt-key rejection pass in an isolated temporary data directory.
- Linux Vault and VT regression tests pass (3/3).
- ConPTY spawn, resize, actual command output and successful exit pass.
- Native UI navigation, Unicode clipboard command execution, four terminal
  reopen cycles and owner destruction pass on the Windows desktop.
- Mouse wheel and Shift+PageUp/PageDown browse retained terminal history;
  Ctrl+Shift+V and Shift+Insert paste Unicode text with bracketed-paste support.
- Newly opened terminals read the saved font size and history limit. Reverse
  and concealed terminal cells are rendered. Additional text attributes are
  implemented below, with native acceptance pending.

With tests enabled (the default), run `meson test -C build-win --print-errorlogs`.
Windows has its own ConPTY and DPAPI store tests; Unix transport fixtures are
not built. The store test runner creates and deletes its own temporary directory.

To reproduce the independent ConPTY test from PowerShell with UCRT64 GCC on
PATH, run `./scripts/test-windows-conpty.ps1`. It does not require the shared
core to build and reports failure if output or process exit is incorrect.

The desktop UI check runs in a disposable Vault and restores the text clipboard:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-ui.ps1
```

Create an internal test archive with the transitive MinGW runtime DLLs alongside
the executable (GCC and objdump must be on PATH):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/package-windows.ps1
```

Extract the complete archive before starting `Harbor/harbor.exe`. Packages go
under `build-win/dist`. This is a development milestone, not a signed production
release. The current executable and ConPTY terminal require Windows 10 1809+;
Windows 7 compatibility has not been implemented or verified.

The extracted development archive also passed the desktop UI check with MSYS2
removed from PATH (approximately 12 MB compressed with SSH runtime libraries). The tests exercise real
command execution, Unicode clipboard input, reopen and owner-close cleanup.
They do not establish complete desktop parity or visual acceptance.

Real SSH acceptance on Windows 10 includes rejecting/cancelling unknown host
keys, accepting the fixture key, public-key authentication, PTY allocation,
remote command output and successful exit. The native UI flow is checked
against the same restricted disposable fixture. Six default Meson tests pass.

For a dedicated test server configured to print HARBOR_REMOTE_OK and exit,
run the optional desktop acceptance explicitly (it accepts that fixture's
fingerprint in a disposable Vault and checks it again after restart):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-ssh.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key
./build-win/windows/test-prompt.exe
```

The next milestones include remaining SSH connection options, complete SFTP
interaction parity and forwarding adapters. macOS visual and feature parity remains
incomplete.

The SSH development archive passed both local-terminal and real SSH desktop
checks with the MSYS2 toolchain removed from PATH. The password dialog also
passes Unicode input, masking and cancellation checks. This verifies the
current milestone on Windows 10 build 17763, not full feature or visual parity.

Trust persistence and authentication editor acceptance additionally cover
missing-key/file validation, file authentication and Vault-key authentication
after restarting the application. Store tests reject conflicting/invalid host
keys and retain only the OpenSSH line, without the event randomart.

Quick-connect acceptance covers IPv6 field prefill, draft cancellation, real
SSH using saved trust and a Vault identity without creating a host, saving a
separate draft, and Escape clearing the host filter.

Terminal workspace verification on Windows 10 additionally covers independent
shell environment state in two tabs, keyboard switching/close, retaining tabs
across sidebar navigation, closing inactive tabs, mouse selection, Unicode
search, forward/backward matches, clearing no-match results and copying after
shell exit. Shortcut handling is verified with the Chinese IME active.

SSH logs now record one row per actual connection attempt, including the
username, target label, timestamp and ongoing/final duration. Success,
failure, cancelled identity/authentication and tab closure follow the actual
session events; a final failure is not overwritten by later cleanup.
The real SSH desktop check verifies independent persisted attempt rows across reconnects and restart.

Finished SSH tabs expose Reconnect in the Sessions toolbar. Manual reconnect
keeps the same tab and local terminal history, reads the current saved host,
trust and Vault credentials, and starts a fresh remote shell. Deleted hosts are
refused. This starts a new remote shell and retains local history; the previous remote
process is not restored. After a previously connected session loses its network
transport, reconnect uses delays of 1, 2, 4, 8, 16 and then 30 seconds. Stop retry
cancels the scheduled attempt. Authentication and host-identity failures require
user action.

While disconnected, typed keys and pasted text can be buffered in memory up to
16 KiB of event storage. Nothing is sent automatically after reconnect. Use
Send buffered to explicitly confirm sending to the new shell, or Discard to
erase it. Changing the effective host, port, username or jump route clears the
old buffer. Confirmation checks the live input context again before queueing;
a stale context or password prompt retains the buffer without sending it.

The recovery desktop check uses a dedicated test server that prints
HARBOR_RECOVERY_READY, closes the transport on the command `drop`, and prints
the argument of `echo TEXT`. Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-recovery.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key
```

This check verifies actual disconnect and automatic reconnect in the same tab,
retained history, stopping retries, explicit confirmation, declining and
one-time sending, oversized-paste rejection, discard and normal-exit status.

Application appearance uses the same six palette IDs and semantic surface
colors as macOS. Light/dark mode selects the paired variant; System follows
the Windows app appearance setting. High contrast uses system surface and
selection colors. Main surfaces, sidebar, action buttons, lists, terminal
search and recovery controls are themed. Session tabs now use the macOS
terminal-tab palette, rounded selection and ellipsized titles while retaining
the native tab model. Modal dialogs still need visual alignment. The new tab
painting requires Windows desktop acceptance; it is not covered by the older
verification results above. Theme previews preserve the terminal theme.

The desktop palette check verifies painted content and selected navigation
colors for all six palettes, independent terminal preferences, and persistence
across restart:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-theme.ps1
```

## Current working-tree validation (2026-12-09)

The session-tab painting changes pass MinGW GCC 13 syntax checks with
`-Wall -Wextra -Werror` for `workspace.c` and `theme.c`. All Windows source
files pass syntax checking with warnings enabled after specifying
`NTDDI_VERSION=0x0A000006` and the libsodium include directory. Existing
indentation and partial-initializer warnings remain in other files. This is
not a linked build or runtime acceptance.

`test-windows-theme.ps1` now opens two local tabs and checks selected/inactive
tab surface colors under all six palettes, retaining the selected session.
This extension has not yet run on Windows. Run it together with
`test-windows-ui.ps1` to check switching, closing and independent shells;
visually check overflow, long titles, focus and high-contrast appearance.

See [Windows parity plan](../docs/dev/windows-parity-plan.md) for outstanding
work against the PRD and macOS reference.

Host editor credential cleanup now follows FR-01: explicitly saving Ask for
password clears the previous encrypted password. Keep existing configuration
preserves credentials. A failed metadata write never clears the password; a
failed password clear leaves the editor open with the persisted host ID for
retry and reports the partial save. Connect once does not run this save path.

The windows-host-store Meson regression passes on Linux against the real
encrypted Vault, covering metadata/secret write failures, same-ID retry,
retained unrelated secrets and durable password erasure after reopen. It is
also registered in the Windows build. The helper passes strict MinGW syntax
checks; the editor passes strict MinGW syntax checking.
Windows desktop interaction and native execution of this regression remain
pending.

Vault key selection is revalidated against the current live object when saving
a host and before connecting. Missing, deleted or wrong-type IDs are rejected;
a named Vault key with missing/unreadable private material cannot silently fall
back to IdentityFile. File-only identities continue to work. The metadata-only
lookup regression passes against the real Vault on Linux, including deletion
after the editor captured a live key snapshot. Strict MinGW syntax checks pass.

Keys with confirm enabled are now refused before reading their private secret:
Windows system biometric verification is not yet integrated. An ordinary
confirmation dialog is not treated as equivalent to the PRD biometric gate.
Native biometric implementation and Windows desktop acceptance remain pending.

Host JSON bundles now have Import JSON / Export JSON actions on the Hosts
page. They reuse the shared host/group import and export implementation,
including reference mapping, duplicate detection and warning reporting.
Imports accept UTF-8 (optional BOM) up to 8 MiB using native wide file paths.
Exports write and flush a sibling temporary file before replacing the selected
destination; a failed replacement leaves the previous file intact. Partial
import errors refresh the list and report that some records may be saved.
Import SSH config now uses native Unicode path and Include expansion adapters,
with an alias/warning preview before import. IdentityFile and ordered ProxyJump
references are retained. Actual Windows file-dialog and multihop acceptance
remain pending.

The shared hostio regression now proves that duplicate imports preserve
existing records, including key references, and that new records without
source IDs receive reference validation. The regression failed before the
fix and passes afterward; windows-host-store also passes on Linux. The new
Windows I/O and shared hostio sources pass strict MinGW syntax checks.
The windows-bundle-file test builds and links as a Windows executable and is
registered in Meson; it covers Unicode paths, failed replacement, temporary
file cleanup, BOM, invalid encoding and size limits. It has not run on Windows.
Native file dialogs, the complete application build and desktop acceptance
remain pending. The repository i18n-coverage check passed during this work.

Host deletion now checks the Vault result before refreshing or closing tabs.
After a successful delete, matching saved-host terminal tabs are closed,
including inactive tabs; unrelated and local tabs are retained. A window-wide
Undo delete action is available for nine seconds, including across sidebar
navigation. Undo restores the current tombstoned record and its encrypted
fields, without reopening terminated sessions. Failed restores retain the
pending action until its deadline and report the error. A subsequent successful
deletion replaces the previous undo action.

The real-Vault windows-host-store regression passes on Linux for deletion,
failed deletion, failed restoration followed by retry, the exact nine-second
deadline, preserved order/group and retained encrypted fields. The modified
Win32 sources pass MinGW syntax checks with warnings treated as errors. Native acceptance is still required for closing multiple matching
tabs, keeping unrelated terminals alive, switching pages before undo,
expiry/focus behavior, and themed rendering of the nonblocking undo notice.
The current native Yes/No delete confirmation still needs the PRD dangerous
action styling; this work does not establish complete FR-18 visual parity.

Explicit ordered jump chains are validated and assembled before starting SSH.
Each hop uses its own credentials and prompts for its missing username. Invalid,
deleted, duplicate, self-referencing or non-SSH hops fail without falling back
to a shorter route. A checked bounded list reader rejects malformed jump data
rather than discarding non-string entries. Every reconnect reloads jump records
and secrets; input recovery receives the actual assembled route identity.

The shared real SSH suite passes on Linux, including two-hop command and bulk
transfer tests. These results do not prove Windows transport or desktop
acceptance. Windows native multihop authentication, per-hop trust prompts,
disconnect/reconnect and jump-editor desktop acceptance remain pending.


The host editor now offers an ordered jump list with Add, Remove, Up and Down
actions. New/edit/quick-connect forms preserve existing order and display
unavailable IDs rather than substituting another host. Saved SSH hosts are
offered as candidates, duplicates are excluded, and the current Vault route is
validated before Save or Connect once. Malformed imported route data blocks
saving rather than being silently overwritten. This UI passes MinGW syntax
checking but has not been exercised on the Windows desktop. Acceptance must
cover two-hop editing/reopen, cancellation, unavailable IDs, order changes,
keyboard operation and real per-hop authentication.

Terminal cell painting now includes bold/italic font variants, dim text,
single/double/curly underlines and strike-through. Decorations use the fixed
cell grid and are clipped to the cell, including two-column glyphs. Concealed
cells paint only their final background, so selection/search highlighting
cannot expose glyphs or decorations. Variant fonts are cached per terminal,
released on teardown, and drawing restores the caller's GDI state. SGR text blink
animation and complete font/fallback behavior remain outstanding; cursor
blinking and palette integration are described below.

The independent windows-terminal-style GDI test is registered in Meson and
cross-compiles/links with MinGW warnings as errors. It checks conceal on a
highlight background, decoration pixels, dim color, cell clipping, font
variants and ownership. It has NOT run on Windows. The shared VT regression
passes on Linux; native pixel tests, Unicode font rendering, resizing and
local/SSH terminal desktop acceptance remain pending.

Terminal theme selection now uses a bounded dropdown with the eight macOS
palettes and the legacy Ubuntu palette. A successful settings save repaints
every existing terminal, including inactive tabs, without replacing its VT or
transport. New terminals read the persisted choice. Default foreground and
background, ANSI colors, selection and search overlays use the selected
palette; indexed 256-color and true-color output retain their explicit colors.
Dim text retains 55% foreground contrast on both dark and light backgrounds.
Application palette changes remain independent.

The portable windows-term-palette test and shared VT test pass on Linux.
MinGW syntax checks pass for the terminal, palette, selection and workspace
integration. The expanded test-windows-theme.ps1 checks all nine terminal
backgrounds in two existing tabs, session handle preservation, a new tab,
independent application appearance, and persistence after restart. That
expanded desktop check has NOT run on Windows. Terminal-specific search/recovery
chrome, SGR text blink animation and complete visual acceptance remain outstanding.

Cursors use the selected terminal palette. Block cursors redraw the glyph with
contrasting colors and preserve conceal; underline and bar cursors preserve the
underlying glyph. Block/underline cursors resolve a wide character's trailing
cell to its complete glyph, including at the last column. Unfocused terminals
show an outline. Focused cursor blinking follows the VT mode and Windows caret
interval, including disabled blinking. Input and cursor movement reset the
visible phase. A separate timer stops on focus loss, hidden tabs, scrollback and
session exit, and is removed on destruction without entering SSH event polling.
SSH exit and restart update the timer directly rather than awaiting a repaint.

The shared VT regression passes for all six DECSCUSR modes with the cursor on
a concealed wide character's trailing cell. The GDI test covers cursor stroke
pixels, glyph contrast, conceal, clipping and DC state restoration; it compiles
and links with MinGW warnings treated as errors, but has NOT run on Windows.
The terminal, style, palette, selection and workspace pass strict MinGW syntax
checks. Native acceptance still needs to verify cursor timing, focus and tab
transitions, scrollback return, local shell exit and SSH reconnect.

Host, key and snippet editors now route keyboard messages through native
dialog navigation. Tab skips disabled controls, Enter invokes the focused
button or the editor's Save action, and Escape cancels. The snippet command
field retains Enter for multiline input. Editors focus the first field on
open and restore the invoking control on close when it remains available.
Terminal windows are excluded from this routing.

The standalone native test covers all three editor classes, disabled fields,
multiline Enter, focused/default buttons, cancellation, owner focus restoration
and exclusion of unrelated windows. Run `build-win/windows/test-form.exe` on an
interactive Windows desktop. It has been cross-compiled, but native execution
and IME/dropdown acceptance remain pending.

## Snippet delivery acceptance (2026-12-09)

The Snippets page now sends the selected record to the original active
terminal. Variables support defaults, repeated names and explicit empty
values. Cancellation sends nothing. The command preview names the target and
defaults to Cancel; the editor persists whether to append Enter. Embedded
newlines can execute commands even in paste-only mode and are identified in
the preview.

Delivery rechecks the snippet and the terminal input revision after all
dialogs. Deleted/edited snippets, replaced/reconnected/closed sessions and
intervening input invalidate approval. SSH uses the shared guarded event
queue. ConPTY cannot determine shell foreground/ECHO state, so it requires
confirmation and refuses recognized secret prompts, pending output or lost
output. Existing host/group scope restrictions are enforced; a scope editor,
search, Shell History and broadcast delivery are still outstanding.

On the Windows 10 build 17763 desktop, the application builds and the native
Snippet dialog test passes with a real encrypted Vault. Its deterministic
terminal boundary covers cancellation, original-target selection, edits,
deletion, session replacement and stale input. The separate desktop script
passes against real ConPTY: Unicode paths, default/empty/repeated variables,
paste-only until Enter, one-time execution, cancellation and stale-input
refusal. Run both in a disposable data directory:

```powershell
python windows/tests/run-store.py build-win/windows/test-snippet.exe
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-snippets.ps1
```

The Linux snippet, allocation-failure, VT, session and offline-input
regressions pass (5/5). Real SSH Snippet delivery and complete Snippet
layout/keyboard/IME parity still require native acceptance.

## Refreshed native validation (2026-12-09)

The current application builds and all eleven configured Meson tests pass on
Windows 10 build 17763, including terminal GDI painting, cursor pixels, Unicode
bundle files, host persistence, ConPTY and network wakeups. The interactive
editor, password prompt and Snippet tests also pass. These results supersede
the earlier pending execution notes for these specific tests.

`test-windows-ui.ps1` passes sidebar navigation, independent terminal tabs,
keyboard switching/closing, clipboard execution, selection, Unicode search,
copy after exit and repeated terminal teardown. `test-windows-theme.ps1`
passes all six application palettes and selected/inactive tab colors, all nine
terminal palettes in two existing tabs and a new tab, unchanged terminal
handles, independent application appearance and persistence after restart.

Full layout comparison, DPI, high contrast, IME, font fallback and real SSH
acceptance for later changes remain required. Pixel checks of selected
surfaces do not establish complete visual parity.

## Native SFTP transport (2026-12-09)

The shared SFTP engine now builds and runs on Windows with WinSock wakeups
and native Unicode filesystem adapters. Local I/O preserves binary bytes,
64-bit file sizes and modification times. Downloads use a sibling temporary
file and replace the destination only after flushing it. Unsupported Windows
filenames and existing junctions/reparse points are refused; directory checks
do not protect against concurrent replacement by another local process.

Native filesystem tests pass for Unicode names, binary data, sparse files over
4 GiB, failed replacement preserving the original, reserved/device names and
junction refusal. The real SFTP test passes an 8 MiB SHA-256 round trip,
recursive Unicode directories, conflict policies, chmod/rename/stat, queued
cancellation, idle wakeup with keepalives disabled and cleanup. The Linux SFTP
regression also passes. Run windows/tests/run-store.py with
build-win/windows/test-sftp-fs.exe for the filesystem check. The real transport
test takes HOST PORT USER KEY REMOTE_BASE arguments; HARBOR_DATA_DIR must name
an existing disposable local directory and REMOTE_BASE must be an explicitly
disposable directory beginning with /tmp/harbor-.

This verifies the transport and filesystem boundary. Desktop acceptance is
recorded separately below.

## SFTP desktop workflow (2026-12-09)

Sessions now offers Open SFTP alongside local and SSH terminal tabs. Each pane
independently selects Local or a saved SSH host, connects using its current
Vault credentials and ordered jump route, and supports directory history,
path entry, sorting, hidden files and filename filtering. Collapsing the filter
retains its query; refreshing retains still-visible selections. The Actions
menu creates folders, renames, confirms deletion and edits remote permissions.

The queue supports local copies, uploads, downloads and remote-to-remote
staging, with byte progress, speed, conflict policies, cancellation and retry.
Staged files are removed after transport use ends. Local file operations run
on workers and publish through sibling temporary files. Reset returns both
panes to target selection and clears visible queue rows. Existing terminal
tabs retain their sessions and history.

The application builds and links on Windows 10 build 17763. The native local
worker regression passes Unicode/binary recursive copies, conflict policies,
rename refusal, cancellation preserving the original, and completed staging
cleanup. The desktop script passes Unicode upload/download hashes, rename
conflicts, independent pane closure, filtering, hidden files, folder/rename/
permission/delete actions, two-connection remote staging, reset and terminal
preservation. The remote-to-remote fixture uses two connections to one server.

Run against a dedicated disposable SFTP fixture:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-sftp.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key -RemoteDirectory /tmp/harbor-sftp-fixture
```

The extended desktop fixture also passes a 1 GiB SHA-256 round trip, active
cancellation and retry in the same queue row, reset during an overwrite
download, and declining/confirming close during an overwrite upload. Existing
final files survive cancellation, and local/remote temporary files are removed.
Reset detaches the old connection while draining its cancelled requests; new
pane selections cannot receive old events or reuse a transfer's destination
until its cleanup ends. Closing the tab drains the same cleanup with a bounded
wait. Unverified remote cleanup is reported as a failure.

The native transport regression now uses 128 MiB and confirms the partial file
is still open before cancellation. It reproduces the Windows deletion failure
on the old core and passes after closing the download handle before unlinking.
The Linux SFTP regression also passes after that fix.

Network interruption/retry, separate remote hosts, multihop SFTP and complete
visual/keyboard acceptance still need verification. Multi-selection, context
menus, breadcrumbs, deletion undo, drag-out to Explorer and the full prototype
layout remain to be implemented. This milestone does
not establish complete FR-05/19 parity.

The Permissions action now uses a native owner/group/others rwx matrix with
setuid/setgid/sticky bits and synchronized octal input. Invalid octal values
disable Apply. Native prompt tests cover every bit, special-bit preservation,
Enter/Escape and focus restoration. The real SFTP desktop test passes invalid
input, a matrix-driven 644 to 755 change, reopening the server permissions and
cancellation without changing the remote file.


## SFTP Open and save-back

The Actions menu opens a local file with its Windows association, or downloads
a remote file to a unique temporary editing directory and then opens it.
Open with uses the native Windows application chooser. The editing-copy bar
keeps each original host/path selectable, reports saved local changes and
offers Upload back, Open folder and Open with. Saving does not automatically
upload.

Upload back explicitly confirms overwriting the original remote file. It
captures the approved local version on a background worker while excluding
writers, then uploads that independent snapshot. Saves during confirmation
require a fresh approval; saves during upload remain pending. Directory
navigation does not redirect the upload, and reconnecting even the same saved
host invalidates the old edit's upload authority. A remote path that is no
longer a regular file is refused.

Completed editing copies are retained in their Open folder locations when the
pane is reset or the tab/application closes, including after successful
uploads, because external editors can remain open. Tab close confirms that
watching stops. These are ordinary local files: recover or remove them through
Open folder before closing, or through Windows' temporary directory afterward.
Failed downloads that were never opened are cleaned up.

Run the desktop editing fixture on a disposable SFTP server with Notepad as
the fixture account's default .txt association (the script does not change
associations):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-sftp-open.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key -RemoteDirectory /tmp/harbor-sftp-fixture
```

The native worker test passes file-identity change detection and snapshot
reader/writer exclusion. The Windows desktop fixture passes local and remote
launch, Unicode Notepad saves, declined and approved upload, original-path
hashes after navigation, changed-during-confirmation refusal, a 128 MiB
snapshot upload while saving again, reconnect refusal, and reset/close
retention of pending local edits. Native Open with chooser cancellation and
refusing an upload when the remote file becomes a directory also pass.


## SFTP drag and drop

Drop files or folders from Windows Explorer onto a connected pane to queue
local copies or uploads. The other pane need not be connected. Multiple
Explorer selections and recursive folders are supported. Drag a file/folder
between Harbor's two file lists to upload, download or stage a remote-to-remote
copy. Release over the other file list to copy; Escape or dropping outside that
list cancels. Closing/resetting the source also invalidates the gesture.

Drops use the selected queue conflict policy and ask before overwrite. Queue
progress, cancellation, retry and transport cleanup are shared with button-
initiated copies. Drag-out from a remote pane to Explorer and multi-select
inside Harbor are not yet implemented.

The real Windows desktop script performs actual mouse gestures, with Explorer
multi-selection, Unicode filenames and recursive folder round-trip hashes,
including drops into Local with rename conflicts.
It also passes pane uploads/downloads, Escape cancellation, rename/skip and
declined overwrite, plus two-connection remote staging hashes:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-sftp-drag.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key -RemoteDirectory /tmp/harbor-sftp-fixture
```

The complete 1 GiB SFTP lifecycle script also passes after the Open/save-back
integration, including active cancellation/retry, reset/close preservation,
temporary cleanup and the permission matrix.


## Command palette

Press Ctrl-K on any main page, or use Commands beside quick connect. Search
saved SSH/local hosts, pages, applicable Snippets and commands for Local
terminal, Workspace, Appearance, log CSV export and SFTP. Results rank title
prefixes, title substrings, keywords and Unicode subsequences in that order;
ties remain stable and the result list is capped at nine.

Up/Down wrap and scroll, Enter activates, and Escape or Ctrl-K closes and
restores the original focus/selection. Mouse hover selects; only a release on
the originally pressed row activates it. Dragging out or changing the query
during a press cancels it. Short windows scroll the result list without
resizing the main window. Native IME composition keeps its own Enter/Escape.

Execution revalidates the selected object snapshot. Changed/deleted records
are refused. Snippets are filtered by the original terminal's host/group/global
scope, recheck that terminal before dispatch and retain the normal variable
prompts, preview and guarded delivery. A nonterminal SFTP tab has no Snippet
actions. Unsupported RDP/VNC host actions await their Windows adapters.

On a visible terminal or empty workspace picker, the palette also offers Split
right, Split down, 2 x 2 grid and Move pane to new tab when applicable. Splits
respect the six-pane limit and create empty pickers; detaching preserves the
original terminal and is offered only for a real pane in a multi-pane tab.
Start keyboard broadcast opens the normal explicit target chooser with Cancel
as its default; Stop keyboard broadcast is a distinct action. No palette result
itself authorizes keyboard replication.

Workspace results retain the original tab, focused pane, complete layout, pane
windows, session generations and broadcast membership revision. Filtering and
execution recheck that snapshot, including while the palette disables its
owner. Switching tabs/pages, removing or replacing a pane, reconnecting a
session or changing broadcast membership cannot redirect an old result. SFTP
and hidden workspaces offer no workspace actions.

The dedicated desktop fixture seeds disposable hosts/Snippets and requires an
SSH test account that remains connected after authentication:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-windows-palette.ps1 -Server TEST_SERVER -Port 2222 -Username TEST_USER -IdentityFile C:/path/to/test-key
```


Native Windows acceptance passes Ctrl-K on all nine main pages, focus and
selection restoration, bounded/wrapping results, empty/fuzzy/keyword search,
Unicode Snippet preview/cancellation and paste-only ConPTY delivery, real SSH
activation with host/group/global scopes, CSV save-dialog entry and SFTP
activation. Mouse release, dragging out, rebuilding while pressed, switching
the original terminal and deleting a selected Vault object are covered.

The native `scripts/test-windows-workspace-palette.ps1` fixture additionally
passes picker splits/grid/six-pane limits without implicit sessions, retained
ConPTY state and history, search-selection restoration, explicit/default-Cancel
broadcast approval and real-time delivery, separate Start/Stop semantics,
session-preserving detach, switched-tab/removed-picker/hidden-page refusal,
SFTP exclusion and same-HWND SSH reconnect invalidation. Its SSH fixture must
use a dedicated key forced to `scripts/test-windows-broadcast-peer.py`.
The existing palette, nested-workspace and guarded-broadcast desktop suites
also pass after integration.

The main shell currently enforces a 1120x780 minimum. The palette preserves
that size and scrolls to the last result; this does not establish 640x420
whole-window parity. Full visual/DPI/accessibility and real IME composition
acceptance remain outstanding.

### Native forwarding transport

The shared engine now supports Windows Local, Remote and Dynamic SOCKS5
forwarding, including ProxyJump and native socket lifetime/wait handling.
Run the optional integration test only against a disposable SSH fixture that
allows forwarding and exposes an echo server:

    build-ui/windows/test-forward.exe SSH_HOST SSH_PORT USER KEY_FILE ECHO_PORT

The Windows fixture passes 80 simultaneous binary echoes, 8 MiB Local and
2 MiB Remote transfers, half-close, traffic counters, exclusive bind conflicts,
SOCKS5 fragmented IPv4/domain CONNECT and invalid-method/UDP rejection,
ProxyJump and active cancellation. The native socket test also covers
270 simultaneous watches. This transport acceptance does not claim the
forwarding management UI or full FR-06 completion.


### Native forwarding management

The Port Forwarding page supports encrypted Local/Remote/Dynamic rules, stable
SSH-host selection, validation, search, edit, start/stop, deletion, actual bound
ports and sent/received counters. Enabled rules resume at launch; permanent
start failures clear enabled intent. Matching rules can start when an SSH or SFTP connection
succeeds. Existing credential, jump-chain and host-key workflows are shared.

Run the desktop fixture with the same explicit disposable forwarding server:

    powershell -File scripts/test-windows-forward.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe

It verifies real binary traffic for all three rule types, half-close, counters,
validation/conflicts, edit/cancel, filtering, SSH/SFTP autostart, restart
persistence, failure/retry and cancellation/confirmation of active deletion.
The SSH fixture must also support PTY/shell and SFTP for autostart checks.

The actions menu starts or stops every saved rule, including filtered rows,
and exports JSON through the native Save dialog with Unicode paths and atomic
replacement. Delete offers a cross-page nine-second Undo. It restores stopped
intent or queues the previous active tunnel after its old worker has drained;
failure remains retryable within the deadline. A failed deletion retains the
running tunnel.

The expanded desktop fixture passes native menu actions with real traffic,
Save dialog cancellation and Unicode export fields, cross-page undo, injected
delete/restore failures, expiry and restart persistence.

Transient network errors keep the rule enabled and retry after 1, 2, 5, 10
and then 30 seconds, with a visible countdown. Successful listening resets
the delay. Authentication/host-key refusal and binding/forwarding errors stop
the rule. Stop/delete cancels retries. Each attempt reloads credentials and
refuses a changed forwarding endpoint or disabled/deleted rule.

The recovery fixture uses a disposable loopback proxy to interrupt only its
SSH connection. It passes resumed Local/Remote/SOCKS5 binary traffic and
half-close, offline restart, stopped intent, delete/undo during recovery,
bulk cancellation and external endpoint changes. The full management fixture
also passes after integration.

    powershell -File scripts/test-windows-forward-recovery.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe

Recovery restores listeners for new connections; interrupted streams are not
replayed. Inline row actions are described below. Full visual/DPI and
accessibility acceptance and desktop-tunnel integration are still pending.


### Forwarding keyboard and row menus

Tab/Shift-Tab traverses quick connect, Commands, enabled forwarding actions,
search, the list and visible Undo. Ctrl-F focuses/selects search and Ctrl-A
selects the query. On a selected rule, Space starts/stops, F2 or Enter edits,
and Delete asks for confirmation. Shift-F10/Menu or right-click opens the
rule menu. It rechecks the original Vault snapshot before executing; stale
commands cannot silently act on a changed endpoint. Closing an editor or
delete confirmation restores focus.

The native Windows fixture passes navigation, typing, real tunnel traffic,
mouse/keyboard menus, stale-menu refusal, deletion confirmation and timed
keyboard Undo:

    powershell -File scripts/test-windows-forward-keyboard.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe

This shortcut fixture selects English input for deterministic typing. Full
native IME acceptance remains open; inline row controls are described below.


### Inline forwarding controls

Each rule has an enable switch, edit and delete buttons. The selected row's
enabled actions participate in Tab/Shift-Tab navigation, and the switch also
supports Space. Native controls expose descriptive names and checkbox state;
tooltips identify their actions. Editing remains disabled while a rule runs
or reconnects.

The fixed action column and 32-pixel rows keep controls visible at the current
1120x780 minimum, including long host names. Text columns compress instead of
covering the buttons. Live statistics update existing rows, preserving focus
and control identity. Filtering/scrolling hides offscreen actions. A held
press retains its original rule snapshot and refuses a concurrent edit.

The native fixture passes actual tunnel traffic, mouse/keyboard controls,
stable focus, narrow geometry, filtering, held-press refusal, deletion/Undo
and multi-screen scrolling. The complete management and recovery fixtures
also pass:

    powershell -File scripts/test-windows-forward-rows.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -EchoPort ECHO_PORT -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe


### Nested Workspace acceptance (2026-12-10)

Ctrl+D / Ctrl+Shift+D split the focused Local/SSH pane right/down. The Layout
button and tab context menu expose these actions, a 2 x 2 grid, pane close and
detach to a new tab. New slots are pickers: splitting never starts a session.
Saved SSH selection reloads the host through the existing credentials, trust
and jump-route flow. Completion is bound to the original tab/pane IDs.
SFTP remains an independent, unsplittable tab and retains its close safeguards.

The binary tree is separate from pane creation order. Divider ratios clamp
to 18–82%, double-click resets to 50%, and only the removed leaf's parent
collapses. Six-pixel outer/gap geometry survives resize/navigation. Grid keeps
existing fifth/sixth panes; detach and downgrade retain HWND, Session and VT.
A lone picker keeps Workspace identity, has no pane-close action, and retains
its slot/header when filled. Closing background tabs preserves input focus.
Ctrl+Shift+W closes a pane, Alt+Arrow cycles creation-order focus, and F6 enters
pane-header controls. Picker controls scroll into view when focused in a
short pane; hidden pickers reject queued connect actions.

Validation:
- Portable layout test with address/undefined-behavior sanitizers: repeated
  split/remove/grid operations, stable identity/focus, retained ratios and
  zero/tiny-size geometry.
- Windows 10 build 17763: native layout executable and all 14 Meson tests pass.
  The runner's embedded-Python OS detection was repaired before this run;
  this result includes actual per-test output, not the earlier silent exit.
- `scripts/test-windows-workspace.ps1`: real ConPTY environment/history,
  nested drag/reset/resize/navigation, detach/downgrade, lone-picker identity,
  stale/hidden actions, creation-order focus, six-pane grid/cap, scrolling
  picker actions, real SSH output and inactive-tab closure pass (jobs 125–127).
- Existing terminal UI, six-theme, Snippet and real-SSH command-palette
  regressions pass (jobs 119/126).
- 1120 x 780 Local/SSH/picker screenshots inspected in light/dark (job 128).
  The compact recovery-bar issue found here is fixed and rechecked below.

FR-03 is not complete: pane/title drag docking and tab merge, broadcast,
running-session close confirmation, comprehensive tab actions, full pane
styling/animations, DPI/accessibility/IME and 640 x 420 acceptance remain.


### Compact SSH recovery status (2026-12-10)

The recovery bar no longer reserves room for inactive Send/Discard/Stop-retry
buttons. When actions are present in a narrow pane, the status and buttons
occupy separate rows, and the terminal recomputes its actual PTY/VT row count.
Buttons fit the available width; the single-line status uses ellipsis while
retaining its full accessible text. Controls use the application's UI font
instead of the stock Windows font. Buffered input still requires the existing
explicit confirmation and identity checks.

The native recovery-layout test verifies 120/240/380/900-pixel widths across
connecting, connected, retrying, buffered, paused and discarded states;
visible controls stay inside the pane and do not overlap the status or each
other. Native builds, the real ConPTY/SSH workspace suite and light/dark
1120 x 780 screenshots pass (jobs 130–132). The test is registered separately
as `windows-recovery-layout`. Full recovery-button keyboard/accessibility,
DPI and end-to-end disconnected-shell acceptance remain separate work.


### Grid preset correction (2026-12-10)

The grid action now focuses the first pane in creation order. Fifth/sixth
panes remain to the right of the first four-pane grid, matching the PRD.
The strengthened native fixture checks actual keyboard focus and pane
geometry, in addition to original session/VT retention. It also fixes its
menu traversal: Windows 10 visits disabled menu entries, so the previous
six-pane test had not actually executed the grid command. Sanitized model
geometry and the full native ConPTY/SSH fixture pass (job 135).


### Workspace drag docking and tab merge (2026-12-10)

Pane headers start dragging after 8 pixels; single-terminal tabs after 10.
Four edges dock the same pane, center swaps positions, and the full-width
tab-bar band detaches real panes or removes empty slots. Dragging an inactive
single-terminal tab into visible content or an active single-terminal tab
onto another tab merges without rebuilding terminal HWNDs, Sessions or VT.
A lone Workspace picker remains intact when receiving a terminal. Six-pane
destinations reject additional tabs.

Gestures capture the original header/tab window, stable tab/pane IDs, view
object and terminal handle. Hidden/disabled/removed sources, target removal,
Escape, capture loss, deactivation/minimize and another window under the
pointer cancel pending and active gestures. The drop is re-evaluated before
release; a newly created same-title tab cannot inherit an old press.
Feedback uses noninteractive layered windows for source fading, docking
preview, full-width detach band, tab destination and a pointer-following
hint. Dock preview geometry uses the specified 120ms easing without changing
the actual drop target. Sessions and text selections are not reparented or
recreated during preview.

Validation:
- Sanitized portable model tests exercise all docking zones, invalid IDs,
  stable creation order, retained ancestor ratios and 1,000 repeated moves.
- Native Windows drag acceptance uses real mouse input, ConPTY environment
  variables and retained output, plus a real SSH fixture (jobs 138–142).
  It covers all edges/center, retained focus, threshold/return-inside behavior,
  cancellation, empty/real detach, active/inactive tab merging, lone-picker
  identity, source/target removal and capacity refusal.
- The pre-existing real ConPTY/SSH split suite passes after integration
  (job 140); light/dark docking, detach and tab-merge screenshots inspected
  (job 141). Existing terminal and real-SSH command-palette regressions pass
  on the final build (job 143). Strict MinGW and i18n checks pass.

Full visual parity remains open: source alpha currently uses a surface
overlay, floating hints lack prototype icons/blur/shadow, and detach/tab
highlight color transitions and exact pane/header styling remain to finish.
This adds functional docking/merging; it does not complete FR-03 or Windows
parity. Broadcast, session-close confirmation, full tab actions and
DPI/accessibility/IME checks remain.

### Guarded workspace keyboard broadcast (2026-12-10)

Ctrl+Shift+B or the workspace footer opens a native target chooser. Return
defaults to Cancel; enabling requires at least two available terminals and
the current source. Each target exposes its actual Idle/Busy/Unknown state.
ConPTY remains Unknown because it cannot reliably identify the foreground
program. Connecting, ended and recognizable sensitive targets are unavailable.
The active footer, pane borders and header badges identify participants.
Clicking a badge excludes immediately; restoring it reopens confirmation.
The denominator includes all live terminals, including excluded/busy/connecting
ones, and excludes empty pickers and ended terminals.

Characters, Enter, history keys, controls and clipboard paste are routed as
the original input event through each target's own encoder. The source is
sent first. Every target's original HWND, session generation and input-context
revision must still match; each successful guarded write advances only its
own authorized revision. Ordinary local echo does not revoke continuous
authorization, while dialog/Snippet approvals retain their stricter output
revision checks. Pending local output is checked before dispatch. Changed
sessions, sensitive/context transitions, topology changes and layout docking
stop broadcasting. Failed delivery never retries or duplicates the event;
partial delivery is reported in the footer. No session is created by counting
or enabling broadcast.

Native Windows evidence:
- ConPTY selection/default cancellation, live characters, Enter/history,
  Ctrl+C, paste, independent excluded input, exclusion/restoration, theme
  retention, picker counts, topology stop, stale approval after input/removal
  and asynchronous password-prompt revocation pass (job 151).
- Two real SSH forced-command peers report exact received bytes for normal
  and broadcast Ctrl+C/Ctrl+L, typed text, Enter/history and paste. Mixed
  ConPTY/SSH dispatch and OSC idle/busy/sensitive transitions pass (jobs
  148/150). The peer interprets no input as shell commands.
- The separate control-letter fix `8f934f6` normalizes unshifted Win32 virtual
  letters before VT encoding. Ordinary cmd.exe Ctrl+C cancellation and the
  existing terminal UI suite pass (job 150).
- Strict MinGW syntax and i18n coverage checks pass.

The full SSH fixture (including ended-peer/reconnect isolation), existing
Snippet, nested-workspace and real-mouse drag regressions also pass together
(job 157). Light/dark and native chooser screenshots were inspected. A single
USER32 access violation occurred while connecting the second SSH pane before
broadcast activation (job 152). It did not reproduce in a complete debug run,
five further debug runs, the ordinary regression run, or twenty fresh
two-peer connection runs with exception tracing (jobs 154/155/157/158).
Its cause remains unresolved and is a tracked stability risk; these passes
do not establish that the intermittent failure is fixed.

Run the Local fixture against the existing disposable SSH seed; the SSH
fixture needs a dedicated test sshd/key forced to execute
`scripts/test-windows-broadcast-peer.py` with a PTY:

    powershell -File scripts/test-windows-broadcast.ps1 -Server SSH_HOST -Port SSH_PORT -Username USER -IdentityFile KEY_FILE -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe
    powershell -File scripts/test-windows-broadcast-ssh.ps1 -Server PEER_HOST -Port PEER_PORT -Username USER -IdentityFile KEY_FILE -Executable build-ui/windows/harbor.exe -SeedExecutable build-ui/windows/test-ssh.exe

This is functional broadcast, not complete visual parity. Exact terminal-theme
colors, icons, animations/Oklab interpolation, excluded-pane opacity, header
layout, DPI/accessibility/IME and complete narrow-window behavior remain.
Session-close confirmation and the other open PRD areas remain separate work.

### Session close focus (2026-12-10)

Closing the active session chooses the next session to its right, then the
nearest session to its left, skipping SFTP and New Tab pages. When no sessions
remain it returns to the previous Vault section while retaining unrelated
pages. Closing a non-session tab chooses an adjacent page except SFTP, then
the previous Vault section. Background closure keeps the current page,
keyboard focus and editor selection. The native
`test-windows-close-focus.ps1` fixture verifies session selection and retained
terminal search with real ended ConPTY processes and interleaved SFTP tabs
(job 160); the additional Vault-section checks are recorded below.

### Running-session close confirmation (2026-12-10)

Closing a live/connecting terminal tab or Workspace now prompts once for the
whole tab. Closing Harbor prompts for live terminal sessions and pending SFTP
transfers/editing-copy watches. The native dialog defaults to Cancel and
supports Escape. Cancel leaves processes, SSH challenges, input selection
and any unchanged broadcast authorization intact. Ended sessions and empty
pickers close immediately; Ctrl+Shift+W on a lone pane follows tab closure.
Multi-pane removal retains the reference workspace's direct removal behavior.
Confirmed host deletion retains its existing explicit close authorization.

Consent captures every original pane ID, content HWND and terminal session
generation. Removal, replacement, a changed window tab set or same-HWND SSH
reconnection invalidates it before any original pane closes. Output and
ordinary process exit may continue during the dialog. A new unrelated tab
does not inherit a tab-scoped close; focus returns to the surviving current
session. Duplicate tab/window requests while confirmation is open are ignored.

`scripts/test-windows-close.ps1` passes native Cancel/Return/Escape, duplicate
requests, preserved shell variables/broadcast/selection, stale topology, new
tab isolation, same-HWND SSH reconnect, aggregate Workspace approval, ended
session/lone-picker closure and owner teardown (job 162). Strict MinGW syntax
and i18n coverage pass. Test fixtures accept native confirmations through
`scripts/windows-close-helpers.ps1`; the application has no test bypass.
The existing terminal, close-focus, Snippet, six-theme, nested workspace,
mouse docking, Local/SSH broadcast and command-palette regressions pass
together (job 163). Real SFTP editing also verifies cancelled owner close,
then confirmed owner close with local unuploaded edits retained and no
implicit save-back; immutable upload snapshot/hash checks still pass.
The native confirmation screenshot at 1120 x 780 was inspected (job 167);
session names, the effect of closing and the default Cancel button are visible.
Custom dialog styling, screen-reader/DPI acceptance and full window shutdown
policy remain open alongside the other PRD areas.

### Tab keyboard selection

F6 from a single terminal reaches the native tab strip. Left/Right/Home/End
select a tab while retaining strip focus; Return, keypad Enter or Space enters
its current body. The activation key's repeats and release are consumed even
after focus moves to a terminal, so holding a tab-selection key cannot type
spaces or execute commands in the newly focused session. A later physical
press works normally. Workspace header/picker traversal remains unchanged.

The native `scripts/test-windows-tab-keys.ps1` fixture reproduces the missing
Return activation on the previous build and passes after the fix. It checks
Local/SFTP navigation, original shell state, current-tab selection after a
background removal, and exact SSH bytes after held Return/keypad Enter/Space.
The existing close-focus and nested-workspace fixtures pass after integration.
The SSH test key must be forced to `scripts/test-windows-broadcast-peer.py`.

### Sidebar and shell keyboard navigation

The sidebar uses native buttons in the shell's Tab/Shift-Tab sequence, in
visual page order. Shift-Tab from quick connect reaches the last navigation
item; Tab from it returns to quick connect. Main-page buttons are also tab
stops and support Enter. The sidebar has a separate scrolling viewport that
reveals the focused button while keeping the brand and status in place.

Return/keypad Enter navigates once per physical press. Space shows pressed
feedback and navigates only on release; focus loss, disable, hide, removal,
window deactivation/minimization and a new pointer press cancel the pending
action. Native button activation rechecks the original button and its enabled,
visible ancestors. Mouse and native accessibility button actions use the same
page IDs. Terminal, SFTP and forwarding keyboard handlers keep their own input
and traversal rules; the shell does not run a dialog manager over terminals.

`scripts/test-windows-navigation.ps1` passes native traversal in both
directions, real host-editor open/cancel, repeat-key draft preservation,
Space timing/cancellation, hidden/disabled native button refusal, narrow-
viewport focus reveal, removal of a pressed control and forwarding traversal.
Real SSH confirms terminal Tab still sends byte 09, while navigation preserves
both SSH and ConPTY sessions. Use a dedicated test key forced to
`scripts/test-windows-broadcast-peer.py`. The narrow-viewport check does not
claim 640x420 whole-window parity or full screen-reader/DPI/IME acceptance.
The existing terminal UI, six-theme, command-palette and forwarding-keyboard
desktop suites also pass, including real tunnel traffic. Light/dark focus
indicators and the shortened scrolling viewport were inspected on Windows.

### New Tab search and quick start

Ctrl-T, the tab-strip plus button and the command palette create independent
New Tab pages without starting a session. Each retains its native search edit,
selection and query when switching away, opening/cancelling an editor or
refreshing saved hosts. Local uses the same shell resolver as ConPTY; Workspace
atomically replaces the original page with two empty host pickers. Either
picker can start Local even with an empty Vault. Saving a new host refreshes
the existing query; connecting replaces the original stable tab/pane slot.

Saved SSH/Local results support Unicode title, address, user, tag and group
search with the palette's prefix/substring/subsequence ranking. Recents use
connection-log host IDs and last-connected timestamps, with stable name/ID
ties; legacy log addresses cannot fabricate host identity. Windows connection
and reconnect logs now retain their original host ID. Unsupported protocols
and invalid routes are excluded from actionable rows. An exact unsupported
saved name cannot fall through to an unsaved SSH connection.

Raw SSH accepts an optional case-insensitive ssh prefix, user, IPv6 and a
validated port. Missing users remain missing; whitespace/control characters,
multiple @ signs, explicit port zero and command-line arguments are rejected.
Exact saved names take priority. Empty/whitespace Enter rereads the current
Vault/routes and opens the first legal recent; an empty Vault stays on New Tab.
A clicked saved result is reread and compared before opening. Authentication
and temporary host editors retain the original slot; a closed, replaced or
hidden New Tab cannot silently connect into another tab.

Native Tab/Shift-Tab, result arrows, Enter/keypad Enter, Space, F6 and Escape
coexist with terminal input. Result focus scrolls into view. Native button
release is cancelled by result destruction or owner disable/hide/deactivation;
IME composition keeps Enter/Escape. The editor is never replaced by filtering.
The page has theme-aware search, quick-start cards, result buttons and an
empty state with clear-search action.

`scripts/test-windows-new-tab.ps1` passes on Windows with real saved/temporary
SSH and independent ConPTY processes. It covers independent pages/selections,
shell identity, exact-ID recents, Unicode/group/tag/fuzzy search, result
scrolling, strict raw-target parsing, cancelled drafts, new-host refresh,
concurrent deletion, held pointer/keyboard cancellation, simulated composition
routing, stale-slot refusal and empty-Vault dual Local startup. The dedicated
`scripts/test-windows-host-log.ps1` also verifies two real SSH attempts and
reconnects preserve exact IDs, results, timestamps and final durations.

This completes the functional search/quick-start/replacement increment, not
the full PRD onboarding or visual contract. Temporary SSH currently uses the
existing native host editor and credential prompts; the specified username/
authentication guide remains part of host/auth work. RDP/VNC, full New Tab
shadow/transition and shell-layout parity, DPI/screen-reader/native IME
acceptance and 640x420 whole-window behavior remain open.

The existing close-focus, six-theme, nested-workspace, mouse docking,
tab-keyboard, sidebar-navigation and both command-palette desktop suites pass
after integration. These include real SSH, exact terminal input bytes and
retained ConPTY state. Strict MinGW warnings-as-errors and i18n checks pass.
Light/dark 1400x900 and minimum-window empty-state captures were inspected.
Classic Windows edits without native cue-banner support retain a visible
empty-search hint without changing input, caret or IME ownership. Saved Local
rows describe the actual shell rather than displaying an SSH-style address.

### Return to the previous Vault section

The main window remembers its last non-session section. Closing the last
session, or a New Tab without an adjacent eligible page, returns there instead
of always opening Hosts. Removing the workspace's internally selected tab
while a Vault section is already visible does not rerender that section,
change its focus or reset its native edit selection.

The native `scripts/test-windows-vault-return.ps1` fixture fails on the previous
build when returning to Keychain and passes after this fix. It checks all
sidebar sections, retained SFTP/New Tab pages and background removal with an
active edit selection. Existing close-focus and guarded live-close desktop
fixtures also pass, including real SSH reconnect identity, default Cancel,
changed-tab-set refusal and aggregate workspace approval. Strict MinGW syntax,
i18n and diff checks pass.


### Terminal repaint responsiveness

Terminal frames now render into a temporary compatible bitmap and copy the
invalidated rectangle to the display once. Allocation failure keeps the
direct-paint fallback. Rows outside the invalidated area and undecorated
default-background blanks avoid redundant glyph drawing; colored blanks,
reverse video, concealment, selection, search and decorations retain their
existing cell semantics.

Native tab-mode acceptance exposed the previous repaint stall: entering a
Local terminal delayed the first animation timer until roughly 266 ms, losing
all intermediate widths. The same real ConPTY fixture now observes successive
native widths through the transition and its final state near 260 ms.

The native terminal UI regression passes Unicode clipboard, real shell state,
selection/search, exit/reopen and 64 full/partial repaints with an unchanged
GDI-object count (39 to 39). Native cell-style tests, all six application and
nine terminal palettes, nested workspaces, drag/docking, guarded close and
keyboard/navigation regressions pass after integration. Strict MinGW and i18n
checks pass. This is the measured interactive repaint case, not a complete
dense-output throughput or NFR acceptance.


### Tab display modes

Appearance & Settings now persists the canonical `tab_mode` values
`auto`, `always` and `never`. Missing or unknown values use automatic
compaction. Saving the mode retains independent preferences, including line
height and autocomplete. The active tab always retains its label; inactive
SFTP tabs compact when other tabs exist. Automatic mode measures the natural
expanded widths before deciding to compact, so its result does not oscillate
with its own compact geometry.

The native tab control still owns selection, keyboard navigation, overflow
scrolling and hit testing. Measured layout padding supplies per-item widths;
native item reads and accessibility expose the actual titles. Icons distinguish
Local/SSH, Workspace, New Tab and SFTP. Hovering an icon shows its full title,
including on classic Windows common controls; hiding the workspace dismisses
the tooltip. Widths follow the prototype's 260 ms CSS-ease transition and use
the same native rectangles for painting and pointer gestures. The system's
client-area animation preference applies the final geometry immediately.

`scripts/test-windows-tab-mode.ps1` passes on the native Windows desktop:
unknown fallback, all three modes, active/SFTP rules, full MSAA titles and tab
roles/states, actual tooltip display/cleanup, intermediate native widths,
reduced animation, resize thresholds, overflow/reveal/hit testing, retained
real ConPTY and search selection, canonical storage and restart persistence.
`scripts/windows-tab-helpers.ps1` reads actual cross-process item rectangles;
drag and theme fixtures use those rectangles rather than fixed-width offsets.

Existing nested-workspace, mouse docking/merge, tab-keyboard, sidebar,
workspace-palette, New Tab, guarded-close, terminal UI, close-focus and all
application/terminal-theme fixtures pass after integration. Strict MinGW
syntax and i18n checks pass. Full shell layout, DPI/accessibility/IME and the
640x420 whole-window requirement remain part of the parity work.

Native light/compact tooltip/overflow/settings/dark captures were inspected
(job 212); the same functional fixture passes during capture.


### Forwarding action tooltips on classic Windows

Inline enable/edit/delete controls now register compatible native tooltips and
keep their complete action/endpoint text alongside the stable row. This avoids
both rejected v6 tool structures and ANSI/Unicode callback mismatches on the
classic common-controls implementation. Page hide/disable dismisses the tip.

The native forwarding-row fixture fails on the previous build for the missing
Enable tooltip and passes after the fix for all three actions and narrow-window
reflow. Real tunnel traffic, keyboard traversal, stable focused rows, filtering,
stale held actions, delete/undo and scrolling regressions also pass (213–214).


### Inline tab renaming

Terminal tabs now offer Rename, Split right/down and guarded Close through a
native context menu; Workspace tabs offer Rename and Close. Right click does
not activate a background tab. New Tab and SFTP do not open this session menu.
F2 from the native tab strip opens the same editor. Existing Layout-button
workspace operations remain available.

The in-tab native edit is 136x22 pixels and expands its original tab even in
compact mode. Enter or losing focus commits; Escape cancels; Tab commits and
returns to the strip. Names trim Unicode whitespace, retain at most 40 Unicode
characters without splitting UTF-16 pairs, and ignore empty or unchanged input.
IME owns Return/Escape during composition, and the committing key's held
repeats cannot enter the newly focused terminal.

A custom name belongs only to the stable tab, survives session metadata,
Workspace conversion and SSH reconnect, and never writes the saved host.
Metadata and resize preserve the native draft/selection. Removing the edited
tab clears the edit instead of applying its draft to the next tab. Native
menus retain tab/layout/content/generation identity and refuse removed or
reconnected targets; leaving Sessions dismisses the tab menu.

Native `test-windows-tab-rename.ps1` passes background targeting, real ConPTY
state, Unicode input/limits, focus/selection, workspace transitions, compact
geometry, removal, guarded Close, navigation dismissal and real SSH reconnect
identity (jobs 221–222). Light menu/background/compact and dark screenshots
were inspected in the passing fixture. Strict MinGW syntax and i18n pass.
This covers the implemented rename/menu operations; duplication, new windows,
monitoring and complete visual/DPI/accessibility parity remain outstanding.

Native integrated workspace/docking, tab-mode/keys, workspace-palette, New Tab,
close/close-focus and theme regressions all pass after rename (job 223).

### Independent tab duplication

The single-terminal context menu now offers Duplicate tab for connected or
ended Local/SSH sessions. The new tab is inserted immediately to the source's
right and activated, including when the source was in the background. Custom
titles are copied into independent tab-local names. A fresh ConPTY or SSH
transport/VT starts through the normal preferences and authentication path;
the original process, input, scrollback and connection remain separate.

Saved SSH targets reload their current host, route and credentials. One-time
targets reuse only nonsecret configuration and remain unsaved. Credential
preparation creates no placeholder tab; cancellation leaves the current page
intact. Source tab/pane/content/generation identity is checked again before
creating or attaching the session, so removal, conversion or reconnect cannot
retarget a delayed copy. Connecting pages expose only Rename/Close through
this session menu.

Duplicate to new window and global window policies are still outstanding.

Native duplicate and updated rename suites pass together (job 226), covering
fresh ConPTY environment/history, distinct SSH transports and input, ended
sources, insertion/selection, independent aliases, updated saved credentials,
cancelled username preparation, removed source refusal, and unsaved SSH copies.
Menu, Local and SSH captures were inspected. Strict MinGW syntax, i18n and
diff whitespace checks pass.
