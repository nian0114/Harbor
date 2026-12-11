# Session file drops (macOS FR-25)

Only external file URLs are accepted. Plain text, web URLs and Harbor's Tab,
Workspace or SFTP drag records cannot enter this route. A drop accepts at most
256 top-level URLs and rejects control characters. Local drops insert quoted
absolute paths; Option inserts only basenames. Paste uses the existing terminal
paste path, with no Return or Shell execution added by Harbor.

Settings are flat Vault strings:

| Key | Values / default |
| --- | --- |
| `ssh_drop_mode` | `zones` (default), `upload`, `name` |
| `ssh_drop_insert_paths` | `0` (default), `1` |

In `zones`, x < 62% selects upload; the right side inserts basenames, or full
local paths while Option is held. In `upload`, Option temporarily selects
basenames. In `name`, Option temporarily selects upload. Hover has no network
side effects; it shows current terminal OSC7 CWD, or `~` when unavailable,
plus source names and sizes. Drop resolves the directory over SFTP; unknown CWD
uses the remote account's home via REALPATH `.` rather than guessing locally.

`SessionUploadJob` owns a separate normal `ConnCtl` SFTP session. Before REALPATH
or upload, it compares the verified hop/host/port/user/host-key endpoint chain
with the source SSH terminal. Existing authentication, ProxyJump, trust and
credential rules apply. It reserves the shared transfer destination claims
before submitting native `hb_sftp_upload` requests. Default conflict behavior is
RENAME; the job also accepts the native SKIP and OVERWRITE policies. The engine
retains its temporary-file/rename atomicity and cancellation cleanup.

A compact progress surface exposes cancel and successful remote path receipts.
Receipts use the actual SFTP paths, including canonical directories and conflict
renames. Claims are released only after native requests terminate (or after
joining a disposed connection); closing the source Tab cancels/disposes the job.

Path insertion always rechecks the original terminal session identity and
verified endpoint. It requires a recognizable nonsensitive command input context.
Automatic insertion also requires an empty prefix; an edited/busy/authentication
input retains the explicit button instead. Automatic paste neither changes focus
nor enters Workspace broadcast. No path insertion submits a command. Returned
paths pass through the same control-character rejection and Shell quoting helper
as Local drops. File payloads do not enter session-state snapshots.

## VNC through the desktop host's SSH

Standard RFB has no native file transport. A VNC host with `tunnel=ssh` and
`via=<SSH host ID>` can use that SSH host's SFTP engine when it is the desktop
host itself: the VNC target is loopback as seen by SSH, or the configured SSH
address equals the VNC address. A different gateway is not treated as the
remote desktop filesystem; configure the desktop SSH host with its own jump
chain instead. Unbound VNC exposes an explanation and direct host-edit action.

The live SSH tunnel's verified endpoint chain binds both uploads and the file
browser. `vnc_file_directory` is an optional host field, default `~/Desktop`.
It accepts absolute paths or `~`/`~/…`, rejects controls and ambiguous relative
paths, and is saved only after a successful Vault write. SFTP performs the tilde
expansion by first resolving the account home, never through a Shell command.
No directory is guessed from the Mac or silently replaced with the gateway home.

Canvas drops in embedded, detached and fullscreen views share the same native
atomic upload job and cancellable bottom progress surface. The Forwarding menu
opens a native remote-files drawer backed by the existing SFTP table, file
promises and transfer queue. Its single visible pane navigates the configured
remote directory; a hidden Local destination starts at the Mac Downloads folder
and can be explicitly changed with the native directory picker. Selected files
can be downloaded with one button or dragged through the existing Finder file
promise route. Escape/Close dismiss the drawer and restore canvas focus; closing
or reconnecting the desktop disposes its associated transfers/connections.

A transient drawer does not adopt another SFTP page's paused transfers or clear
its open-file cache. Its endpoint gate runs before any REALPATH/list request.
