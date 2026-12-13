# RDP RemoteApp transport and window metadata

This is the shared Core RAIL transport contract. macOS has native borderless
windows, application icons, an explicit launch form and Dock proxies. Ordinary desktop
connections do not request RemoteApp or load its static channel.

RemoteApp advertises the graphics pipeline and loads `rdpgfx`. Legacy-only
negotiation caused the Windows test peer to reset before ARC readiness.
RemoteApp leaves progressive and AVC codecs disabled. Ordinary desktop
sessions retain their existing GFX/H264 negotiation.

## Explicit connection request

`hb_rd_opts.remote_app` opts into RemoteApp for a new RDP connection. It is
separate from `remote_app_arguments` and `remote_app_directory`; none is a local
shell command. Program/directory are bounded to 4096 bytes, arguments to 8192;
control characters, empty program, orphan arguments/directory, VNC and initially
read-only requests are rejected before starting a worker. Strings are deeply
copied. Rejection does not touch caller file descriptors or uninitialized worker
resources. Existing certificate pinning, authentication and SSH transport rules
continue to apply; no password, registry policy or executable is guessed.

FreeRDP is configured with basic RemoteApp support and no unsupported client
feature flags. Consumers implementing local move/size must opt in with
`hb_rd_opts.remote_app_local_move`; macOS does so for RemoteApp connections.
This advertises only `TS_RAIL_CLIENTSTATUS_ALLOWLOCALMOVESIZE` (1), consistently
in FreeRDP settings and `ClientInformation`. The default is 0, and setting the
option without `remote_app` is rejected. Other capabilities remain unadvertised.
macOS explicitly loads the bundled static `rail` plugin, preserving
FreeRDP's default handshake handling. The support mask allows basic RAIL and
HandshakeEx independently of local move support. Filtering out HandshakeEx
causes FreeRDP to reject the extended server handshake before desktop readiness.
The initial execute request is sent once,
only after both channel binding and `DESKTOP_ARC_COMPLETED`. Client information
and bounded work-area system parameters precede execution. Sending Execute is
not a server execution receipt. A 15-second deadline after connection/execute
reports missing channel, desktop readiness or result; timed-out/failed requests
are never automatically replayed. Read-only changes before the final send can
still reject the launch.

## Additional launches on the same connection

`hb_rd_rail_can_launch` is an availability hint for an established RemoteApp
connection after the initial execution receipt. `hb_rd_rail_launch` queues a new
explicit program/arguments/directory request using the same text bounds as the
initial request. It copies all three fields and returns a nonzero local uint64
request ID, or 0 when invalid, busy, not ready, read-only or closing. A nonzero
return is queue acceptance, never proof of execution. Only one launch can be
pending, including the initial launch; existing native windows remain usable.
Additional requests do not resend client information/system parameters or
reconnect the RDP session/tunnel.

`APP_STARTED` and `EXEC_FAILED` use `id=0` for the initial request and the returned
ID for additional requests. The RAIL wire has no request ID: additional launches
are serialized, and a receipt must echo the exact requested program in valid
bounded UTF-16. Unrelated, missing or malformed program echoes are ignored.
Dispatch also rechecks readiness and the input policy epoch: read-only changes,
ARC reset, channel replacement and new backend attempts revoke queued requests.
Known failures before sending release the slot and report `EXEC_FAILED` with
`done=0` and a stable key such as `view_only`, `request_revoked`,
`channel_not_ready` or `invalid_launch_request`. Actual server denials retain
their RAIL/Win32 codes and release the slot for another explicit request.

An additional request's 15-second missing receipt (`execute_response_timeout`)
or failed write (`execute_send_failed`) reports an unknown result with `done=0`.
It leaves existing windows active and keeps the slot occupied. A matching late
receipt reports that same request ID and releases the slot; repeated ticks and
ARC completion never resend Execute. The user can explicitly reconnect instead.
The initial launch retains its separate readiness/unavailable behavior.

macOS exposes “Open application…” on the fusion panel and display/view menus.
Its form retains invalid or rejected drafts; cancellation sends nothing. State
and callbacks bind to the exact RdSession/connection attempt, and teardown
dismisses the sheet and invalidates its callbacks. Additional launch status is
separate from initial connection status and does not select L3 fallback or
invalidate other windows on a launch denial/unknown result. These requests stay
in memory and are not added to saved defaults or session-restore replay lists.
An application catalog, published-app enumeration and Dock cold-start proxies
remain subsequent work.

## Events

All use `HB_RD_EV_RAIL`. Text is owned like other Core event strings. Stable error
keys contain no raw server reply, launch arguments or authentication data.

| Stage | Meaning / fields |
|---|---|
| `NEGOTIATED` | Post-connect FreeRDP values in JSON: `remote_app_mode`, `rail_support`, `window_support`; diagnostic capability values, not operational readiness |
| `LOCAL_MOVE` | Server local move/size start or stop: `id` window ID, `done` window generation, `total` interaction sequence, JSON `{start, type, x, y}` |
| `READY` | RAIL channel and desktop ARC are ready; does not claim application execution or visible pixels |
| `APP_STARTED` | Actual `RAIL_EXEC_S_OK` server receipt; `id` launch request (0 initial); does not claim native window presentation |
| `EXEC_FAILED` | `id` launch request (0 initial), `done` RAIL result and `total` raw Win32 status for server denials; `done=0` for local refusal/unknown result, distinguished by stable key |
| `WINDOW` | `id` is uint32 remote window ID, `done` is uint64 generation; x/y/w/h and full merged JSON metadata |
| `WINDOW_DELETED` | `id` and `done` identify the deleted instance |
| `WINDOW_ICON` | `id` window ID, `done` generation, `x` 0 for small / 1 for big, `w`/`h` dimensions, owned `px` top-first straight-alpha BGRA pixels |
| `WINDOW_FRAME` | `id` window ID, `done` generation, `total` number of GFX surface updates represented by this snapshot (not distinct encoded frames), `w`/`h` mapped dimensions, full owned tightly packed top-first BGRA/BGRX snapshot. Optional damage bounds `[x,hx) × [y,hy)` include coalesced changes. Zero bounds request full upload. Consumers missing the preceding frame must upload the full snapshot. Zero dimensions and null pixels end the mapping. Consumers can retain the last owned image until replacement or window deletion. |
| `DESKTOP` | `id` active window; full merged JSON `{active, order}`. Active-only changes retain the previous Z order |
| `CLEARED` | Discard all previous window instances (channel loss, ARC reset or end of monitored desktop) |
| `UNAVAILABLE` | Stable reason, such as missing channel, missing ARC/result, channel loss, invalid order or read-only revocation |

Window JSON contains `id`, `owner`, `style`, `extended_style`, `show`, `title`,
`x`, `y`, `width`, `height`, `client_x`, `client_y`, `client_width`, `client_height`,
`client_delta_x`, `client_delta_y`, `visible_x`, `visible_y`, `rects`, `visibility`.
Each rectangle is `[left, top, right, bottom]`; masks and visible offsets retain
their RDP coordinate semantics. `rects_known` / `visibility_known` distinguish an
omitted region from an explicitly empty region. Both start false and remain
true after the respective order arrives, including when it clears all
rectangles. An empty known visibility region must not become full visibility.
`client_offset_known` separately records whether a client-area offset has ever
arrived. Before that order, native visibility translation uses the window
origin; an explicit `(0,0)` remains an actual client origin and is not omitted.
Partial updates preserve unspecified fields and
are copied before callback buffers expire. At most 256 windows and 256 rectangles
per region kind are accepted. Sizes are at most 32768; signed offsets are bounded
to ±1,000,000. Titles accept valid, bounded UTF-16 without embedded NUL/control
characters. Invalid encodings, reversed rectangles and exceeded bounds fail the
RAIL order without publishing partial window metadata.

`owner_generation` is a canonical decimal string preserving the exact uint64
owner instance generation (including values above 2^53). `"0"` means no bound
owner instance. A live owner is bound when an OWNER field arrives; a child
declared before its owner binds to the first subsequently observed instance and
receives an updated snapshot. Deleting that owner retains its old generation
in surviving child metadata. Reusing the owner ID must not attach those children
to the new instance; a new explicit OWNER field can rebind it. Missing fields
in older snapshots decode as unbound in the macOS model. Negative, noncanonical,
overflowing or numeric generation values are rejected by that model.

Optional `minmax` is null until `ServerMinMaxInfo` arrives, then contains
`max_width`, `max_height`, `max_x`, `max_y`, `min_track_width`,
`min_track_height`, `max_track_width`, `max_track_height`. Dimensions are
nonnegative signed-16-bit values; zero track maxima mean unspecified.
Negative dimensions and nonzero maxima below the respective minima fail the
order without publishing partial state. Maximize position/size are retained
separately from tracking limits. Later title/geometry snapshots retain limits;
deleting/replacing a window discards them. Native min/max sizes convert physical
pixels to points. Resize proposals and worker dispatch both recheck current
tracking bounds, including limits received after a proposal was queued.

Generations increase across ID reuse and Core backend attempts. Pending updates
for the same live instance are coalesced as complete snapshots; deletion/clear
and local-move boundaries retain lifecycle ordering. Native clients must use Session plus
window ID/generation identity, not window title, array index or remote ID alone.
Taskbar/notification-icon orders are not yet exposed; unsupported feature flags
are not advertised as working.

## Window icons

`WindowIcon` accepts 1-, 4- and 8-bit palette, RGB555, 24-bit and 32-bit formats.
Packed 1- and 4-bit rows may be tight or DWORD-aligned. Indices run from
the high bits to the low bits and must reference a supplied palette entry.
Decoded icons are bounded to 256×256; input color/mask lengths must fit the
protocol's uint16 fields and cover the decoded dimensions. Palette size is
bounded to 256 entries. Non-32-bit AND masks are applied explicitly, including
palette icons where FreeRDP can otherwise skip them; 32-bit per-pixel alpha is
preserved. Unsupported formats and invalid or oversized data are ignored
without disabling the desktop or publishing a partial image.

The client requests three caches of twelve entries, also its local cache bound;
references additionally obey any smaller negotiated limits. `cacheId=0xff`
decodes without storing. Unknown-window data may populate the session cache but
does not create a window. Cache replacement invalidates previous bytes even if
the replacement cannot be decoded. Cached misses and out-of-range indices are
ignored. Channel replacement/loss clears cached bytes; normal window deletion
does not, so a later explicit cached reference can target a new live generation.
Overlay data may populate its cache slot but is not presented as a main icon.

Events copy their bytes independently of callback/cache storage. Pending icons
coalesce separately by window ID, generation and size class, retaining deletion
and clear boundaries. macOS copies the event data into an immutable CGImage,
retains separate small/large variants and prefers the large image for its window
list and miniwindow image. Menu images keep their original colors/alpha. Stale
events cannot attach to a reused ID or another session. This does not yet create
Dock proxy applications, app launch shortcuts or notification/overlay icons.

## Explicit window control

`hb_rd_rail_window` queues activation, move/resize, close, minimize, maximize or
restore for an observed window
ID and generation. It returns queue acceptance only. Worker dispatch rechecks
that the same window still exists and the channel is ready; a reused ID cannot
receive an old instance's queued command. Read-only checks apply at enqueue and
at send under the setter's lock. MOVE requires positive dimensions and signed
16-bit left/top/right/bottom bounds. System commands are limited to `SC_CLOSE`,
`SC_MINIMIZE`, `SC_MAXIMIZE`, and `SC_RESTORE`; arbitrary commands are not exposed.
Peer window orders remain the source of actual remote
geometry and lifecycle; queue acceptance is not a movement/closure acknowledgment.

## Server local move/size

`ServerLocalMoveSize` starts an interaction only for a live window on a ready
channel. Types 1–8 select sizing edges/corners, 9 moves, 10 is keyboard move and
11 keyboard size. For type 9 the pointer anchor is window-relative; sizing
anchors are desktop coordinates. An end order ignores the start-only type and
position fields and ends only the current matching window instance. A new start
supersedes the previous interaction. Window deletion, ARC/channel reset and
server activation of another window revoke it. Unsupported start types fail as
`invalid_local_move`. There is no automatic restart of an interaction.

`hb_rd_rail_move_finish` queues one final rectangle and pointer position, bound
to window ID, generation and interaction sequence. Dispatch rechecks that all
three remain current, the connection is writable and current tracking bounds
permit the resize. Enabling read-only mode revokes the interaction even if
writable mode is restored before its queued finish is drained. Ordinary MOVE
feedback for a window in an active interaction is suppressed. A valid pointer
completion sends `ClientWindowMove` followed by a left-button release at the
provided unsigned desktop position; keyboard completion sends only geometry.
Completing twice or after server cancellation cannot replay it. Pure movement
preserves existing size even if newer bounds would prohibit resizing to it.

If newer limits invalidate a queued finish, the invalid resize is not sent:
pointer tracking receives its final release, while keyboard tracking receives
the unchanged peer rectangle. The cached peer snapshot is republished to undo
the local preview. Policy revocation likewise restores cached peer geometry
without applying the old finish. These are snapshots of last known peer state,
not fabricated server movement receipts.

macOS previews all eight pointer-sizing directions, pointer move and keyboard
move/size in physical pixels. Limits and signed coordinate bounds constrain the
proposal. The first keyboard-size arrow selects an edge, an orthogonal arrow
adds a corner; Shift uses 10-pixel steps. Enter commits, Esc cancels. Only the
active native window's local events are captured; command shortcuts cancel and
continue through native menu routing. Unrelated key releases still pass through.
No global keyboard monitor/event tap is installed. Missing key focus or an
already released pointer cancels a late start instead of moving an inactive
window. Read-only mode, replacement, peer cancellation, focus loss and teardown
remove capture. Server geometry remains separate from the preview. AppKit's
quantized programmatic frames do not echo back as new MOVE input. Finishing
clears the canvas button mask without jumping the pointer to `(0,0)`.

Focus/modal input release uses the session's last queued pointer position and
held low-three button bits. Hover and wheel-only input do not synthesize a
release movement. Accepted mouse completions update that position; keyboard
or rejected completions do not. Pending button releases are retained until a
normal pointer update or explicit release, since a queued finish can still be
revoked before dispatch. Clearing a canvas during peer cancellation does not
erase the session's pending release state.

## Validation boundary

The macOS legacy-GDI renderer now has a session-owned Metal atlas. Dirty pixels
are copied once into bounded staging buffers; upload blits and every window
reader share the same command queue. No live texture is CPU-overwritten during
GPU reads. Resizing replaces the atlas, retaining earlier textures in submitted
commands. Per-window canvases intersect shape, visibility-origin translation
and framebuffer bounds, sample only those source regions, and map pointer input
back to absolute physical pixels. Unknown/empty visibility stays transparent;
sampling clamps to texel centers to avoid neighboring-window bleed on scaling.
Mapped GFX windows use separate Metal textures. The full surface scales to
the window bounds. Surface deletion checks both the surface ID and window ID
before ending a mapping. A late delete for a replaced surface cannot revoke
the newer mapping for that window. The original GDI deletion callback still
releases the deleted surface.
The image clips to
the window shape. Desktop occlusion does not
crop these independent pixels. Core coalesces pending frames by window and
generation, limiting each axis to 8192 pixels, each frame to 16 megapixels
(64 MiB) and the queued frame payload to 128 MiB. Incremental uploads and
high-refresh performance remain to be validated.

While this session owns keyboard focus, native ordering brings the eligible
peer-active window to the front. Key-window and visibility changes request a
redraw. A skipped compositor presentation triggers at most eight further
retries while the window is visible. New surface content or a visibility
change resets that allowance. Window removal releases the cached image.

The Mac canvas caches these same regions for pointer routing. Empty windows
ignore mouse events. Partially visible windows share one session timer targeting
120 samples per second to toggle AppKit mouse passthrough at the cursor.
Mouse buttons held during a shape change defer the switch until release.
Dragging into a hole releases the remote button at its last valid position.
This is sampled routing. Fast clicks between updates may reach the previous
window, and actual cross-application clicks still need desktop verification.

## Helper catalog v1

Build the standalone Windows x64 GUI from the repository root with Go 1.22+
using `GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go -C windows/helper build -trimpath -ldflags="-s -w -H=windowsgui" -o HarborHelper.exe .`.
The output is in `windows/helper/`. Run it on the Windows desktop. It reads
published application aliases from the local 64-bit TSAppAllowList Applications
key and asks before replacing clipboard text. Choose No at the review prompt
for export only. An administrator can choose Yes to review Notepad, Paint and
Calculator individually. The helper checks the system directory and adds
only confirmed entries as Harbor.Notepad, Harbor.Paint and Harbor.Calculator
with command-line arguments disabled. These entries persist for the whole
machine. Existing aliases are skipped, the global allowlist setting stays
unchanged and Cancel stops further prompts without undoing earlier choices.
No service is installed.

With clipboard reception enabled, import the list in the Mac RemoteApp
favorites menu. The list is not tied to a particular host. Verify the target
before launching. Choosing an alias prefills `||alias` and clears the old
arguments and directory. It neither launches nor saves the selection.

The ASCII prefix `HarborRemoteApps/1 ` includes one trailing space. The payload
is standard padded Base64 of a UTF-8 JSON array of 1–256 nonempty alias strings.
Each alias is at most 255 UTF-8 bytes. Reject case duplicates, surrounding
whitespace, controls, format characters and any slash, backslash, colon or
vertical bar. The receiver caps text at 256 KiB and accepts trailing line breaks.

## macOS native presentation

Harbor's Dock menu lists live RemoteApp windows with the tab name and
available window icon. It excludes tool windows and nonactivating popups.
Selection rechecks the native window and its current session before using
the same focus and modal-owner rules as the in-app list. Minimized entries
request a remote restore and wait for the peer update before focusing.
Read-only sessions omit those restore actions.

For a saved program, the favorites menu can install a local launcher under
`~/Applications/Harbor RemoteApps/` and reveal it in Finder. Drag it to the Dock
to pin it. Its executable opens a local `.harborremoteapp` file with the Harbor
bundle at its original location. After moving Harbor, choose Update Mac
launcher in the favorites menu. Creation never overwrites an existing bundle.
Explicit updates and removal require a matching version 2 bundle, local
shortcut record and favorite. Unexpected files or symlinks inside the bundle
prevent replacement. Updating preserves the existing icon if no new icon is
selected or supplied. Moving a launcher to Trash closes its proxy and removes
its local shortcut record while keeping the favorite.

When the current session supplies window icons, the favorites menu also
offers a window preview submenu. Selecting one embeds that icon snapshot
in the launcher as an ICNS resource at 16, 32, 64, 128 and 256 pixels.
Source quality depends on the original RAIL icon. The user chooses the
window because a single connection may host several unrelated programs.

The file in the active data directory's `remote-app-shortcuts/` stores the
host ID and program digest. Harbor waits for startup to finish, requires a
matching filename, current favorite and live RDP host, then opens a new tab
through the normal desktop connection flow including configured SSH routing.
Arguments and working directory are omitted. Removing a favorite disables
the launcher while that favorite is absent.

Version 2 launchers use a native AppKit process with a distinct bundle ID
and regular activation policy. Activation opens the shortcut again. Harbor
locates the matching tab across windows and prefers the active visible RAIL
window, then the frontmost eligible visible window. If only minimized windows
are eligible, a writable session requests a restore and waits for confirmation.
Deleting a window clears its active and stacking references before ID reuse.
Additional programs in the same connection share this identity.
Closing the tab, leaving seamless mode or quitting Harbor ends the proxy.
Confirming a different launch request in the same tab also releases the old
proxy. Canceling the sheet or reconnecting the unchanged request keeps it.
Failure of the initial launch or loss of RAIL availability ends the proxy
while keeping the tab's request for manual retry. Failure of an additional
launch on the same connection leaves the primary proxy attached.
When the last tracked window is explicitly deleted, Harbor waits one second
before releasing the proxy. A replacement window or a session reset cancels
the timer. An outstanding additional launch defers the decision until its
result arrives. This is a window lifetime heuristic, not a process exit signal.
Quitting only the proxy leaves the session open. Version 1 launchers remain
one-shot until removed and recreated. Physical Command-Tab switching and
live Windows cold launch still need verification.

RDP tabs expose seamless mode in their view and context menus; VNC omits it.
The launch form requires a program/published alias and accepts separate optional
arguments and working directory. Validation preserves an invalid draft. An
explicit launch establishes a new RDP connection through the existing
certificate/authentication/tunnel flow. Requests live only in the tab's memory;
desktop-default saving and session recovery do not persist/relaunch them.
Automatic desktop reconnect/backoff is disabled in this mode: a manual retry
can request another launch. Color-depth changes cannot implicitly relaunch an
application. Exiting returns to an ordinary desktop connection, without sending
close commands to all remote applications. These switches currently reconnect;
they are not seamless transitions within one existing RDP connection.

Each window is owned by one session manager and a remote ID/generation. Complete
snapshots update the same borderless NSWindow; a new generation replaces it.
Late delete events and captured callbacks cannot affect its replacement.
Activation and local geometry changes queue Core controls; peer orders remain
the receipts. Close requests, including Harbor's close-tab menu route while a
RemoteApp window is key, wait for a peer deletion. Read-only mode releases held
input before gating further controls. Peer show/hide and sibling Z order are
applied without changing unrelated applications' window levels or stealing
their keyboard focus. Channel/error/exit/tab teardown removes native windows
and invalidates callbacks. A window list focuses an exact captured generation.
Native minimize/zoom/restore adapters and the active-window view menu queue the
fixed system commands, respecting live style bits, generation and read-only
state. Peer orders own confirmed geometry; a local drag may preview a proposal.
A minimized
window's small server geometry does not shrink its native restore frame; its
window-list entry requests restore instead of disappearing from the list.
Clipboard/file-drop permissions reuse the owning desktop session's policy.

Native ownership uses only exact owner generations in the same session. A
bounded forest rejects self/cyclic chains before AppKit child-window calls;
unbound owners remain provisional standalone windows. A known missing/replaced
owner suppresses its old descendants until explicit owner metadata rebinds or
detaches them. Minimized/hidden owners suppress descendants without changing
their remote show states. Children are detached before a parent is closed;
each keeps its own server deletion lifecycle. AppKit's automatic child movement
is corrected to each child's peer geometry or current preview, preventing
fabricated child MOVE feedback. Ordering respects owner-before-child geometry
updates and child-above-owner stacking without changing other sessions' windows.

Ownership does not itself imply modality. `WS_DISABLED` blocks that window's
input, file drops, activation/close/mode controls and local tracking; held keys
are released. Focus requests for a disabled owner choose its eligible active
descendant, then server Z order. Enabled modeless owners remain focusable.
`WS_EX_NOACTIVATE` popups keep pointer input and active-app hover while leaving
keyboard focus to an eligible owner/dialog. The client does not start an
application-wide AppKit modal loop or steal focus from unrelated applications.
Restore requests retain exact instance identity while waiting for peer show
state. Worker dispatch also drops queued window controls after `WS_DISABLED`
and activation after `WS_EX_NOACTIVATE` arrive; deactivation remains possible.
Ordinary RDP key/pointer APIs remain session input governed by remote OS focus,
not a new window-addressed input protocol.

The status panel distinguishes negotiation, ARC readiness, execute result and
received window metadata. None is a presented-pixel or frame-rate receipt. For
`not_in_allowlist`, a foreground tab opens the guide automatically (a background
tab retains the guide action). It offers an explicit copy-only elevated
PowerShell command and explains its machine-wide policy effect. There is no
automatic registry write or SSH repair yet. `UNAVAILABLE` with missing channel,
ARC readiness, window callbacks or monitored desktop schedules one full-desktop
fallback after event draining. A disconnect error after both NEGOTIATED and
CONNECTED but before READY also selects desktop_not_ready. A prior error,
unavailability report or execution result disables this inference.
The same session, attempt and request must still
be current; closing/editing/replacing the attempt cancels it. The fallback
requests an independent desktop window and retains the reason in connection
progress, session detail and the connected toolbar. It does not relaunch the
RemoteApp. Launch denial, uncertain execution results, authentication/certificate
errors, post-readiness channel loss and malformed orders keep their own error workflow rather
than masquerading as unsupported-host readiness. Other L3 compatibility paths
remain pending. Cross-application mouse routing and real-Windows owned/modal-window compatibility,
multiple app launches on one connection, icons and Dock proxies remain pending.

The production settings, channel binding/window callbacks, bounded metadata,
startup/result lifecycle and input worker are tested with explicit FreeRDP peer
callbacks. Existing real TLS/RDP, display, framebuffer, text/file clipboard and
unattended-connection tests remain independent regression coverage. These tests
do not establish actual Windows seamless rendering, 120 Hz presentation, Dock
integration or Helper behavior.
