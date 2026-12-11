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
