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
Automatic insertion must be enabled at drop time and at upload completion.
Hovering a later drag cannot enable insertion for an existing upload.
It also requires a visibly empty edit on both sides of the cursor
at upload start and completion. A right prompt, wrapped continuation or cursor
at the last column requires manual insertion. There must be no intervening local input
since upload began, including keystrokes awaiting SSH echo. An edited/busy/authentication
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

## RDP local file clipboard channel

`hb_rd_clipboard_files(rd, paths, count)` copies 1…64 explicit absolute paths
into the RDP worker queue and returns a per-session nonzero operation ID (zero
means not queued). This is not an upload receipt. Regular files and bounded
directory trees with usable Windows names are supported. The worker enumerates
selected roots, opens read-only handles, preserves file/directory identity and
serializes standard
FileGroupDescriptorW and serves FileContents size/range requests of at most
1 MiB. Per-file sizes/offsets are 64-bit (at most 1 TiB per file); files of at
least 2 GiB require the peer's huge-file capability. Source metadata is checked before
and after reads, including directory ancestors; detected source changes revoke
that offer. Initial validation
failure preserves the previous selection.

The flattened list contains at most 64 total entries, including selected roots,
directories and files. Paths have at most 16 components including the root and
at most 259 UTF-16 units in their complete relative Windows pathname. Parents
precede descendants; children use deterministic byte order. Descriptors expose
only the selected root basename and backslash-separated descendants, never
absolute local paths. Directory attributes preserve empty directories and omit
the file-size flag; only regular-file bytes contribute to totals. A successful
descriptor response supplies empty-directory/empty-file entries without requiring
redundant content requests; directory range reads are rejected.

Descendants are opened relative to pinned directory handles with `openat` and
`O_NOFOLLOW`. Links, special files, unreadable entries, Windows name collisions,
over-depth paths and over-limit trees reject the entire new selection. Trailing
slashes on selected roots do not bypass the no-link rule. Enumeration and reads
validate file/directory metadata; changed directory membership or renamed parents
cannot redirect a read into a replacement pathname. Failure/cancel/disconnect
closes retained handles through the existing offer/lock ownership rules.

Duplicate outbound and inbound names use WinPR's Unicode UTF-16 uppercase
mapping, independent of the Mac/Linux C locale. Non-ASCII case aliases such as
`Ä.txt` and `ä.txt` are rejected together, as are ASCII case aliases; failed
conversion/allocation is conservatively treated as not distinct.

File streaming, long names, path-free descriptors, clipboard locks and huge-file
support are negotiated. At most four peer clipboard locks retain previous
offers while a new selection or text is advertised; releasing a lock frees its
retained offer when no longer referenced. Unrecognized/excess locks, bad indexes,
mixed size/range flags, invalid offsets and oversized reads receive failure
responses without reading another path. Cancel by operation ID revokes all its
handles/locks while preserving other selections. Disconnect releases all handles.

`hb_rd_event` adds `id`, `done`, `total` for `HB_RD_EV_FILE_CLIPBOARD`:

| code | Meaning |
| --- | --- |
| `HB_RD_FILE_OFFERED` | Local selection prepared and peer supports file streaming |
| `HB_RD_FILE_PROGRESS` | Contiguous prefixes successfully provided to the peer |
| `HB_RD_FILE_SENT` | All file prefixes/empty-file sizes provided; no disk-write acknowledgment |
| `HB_RD_FILE_CANCELLED` | Explicit cancel or local policy/read-only revocation |
| `HB_RD_FILE_FAILED` | Stable reason key in `text` (e.g. invalid_files, unsupported, policy, source_changed) |

Progress events coalesce by operation ID. Out-of-order tail reads cannot
manufacture full-file progress; reporting may conservatively lag such reads.
An empty file's size is already provided by its descriptor. A successful
descriptor response therefore accounts for empty files without requiring a
redundant FileContents SIZE/RANGE request; an all-empty offer can report SENT
after that response, still without implying remote file creation.
Read-only and send-direction revocation immediately gate requests, then revoke
existing offers/locks in queue order; re-enabling does not revive old handles.
The data channel does not choose Desktop, synthesize a remote paste or confirm a
remote filesystem write. Native canvas drops use the same source/strict file-URL
gate in embedded, detached and fullscreen views, and mount a themed bottom pill
on the shared desktop surface. Preparing, ready-for-Ctrl+V, provided bytes,
cancelling, cancelled and failed are separate states. A 15-second preparation
timeout cancels the offer; user cancellation waits for its receipt and ignores
late ready/sent events. Session and operation identity reject stale receipts.
Closing a completed pill hides it while retaining reusable clipboard contents;
session detach/close invalidates the associated offer.

Drag preparation neither changes the Mac clipboard nor focuses its controls.
The unchanged old Mac text clipboard is suppressed after a file drop, so mouse
movement does not overwrite the file offer. A new local copy (including identical
text), or an explicit Send clipboard action, may replace it; received remote text
does not bounce back. Native preparation counts selected roots; byte progress
uses Core's total across every descendant file. Actual Windows folder paste,
default Desktop placement, drive redirection and
Helper remain subsequent implementation and acceptance
layers. Native remote file URL realization is described below.

## RDP receive storage foundation

The legacy flat parser in `rd_file_receive` parses only bounded FileGroupDescriptorW
metadata (1…64 regular files; exact wire length; at most 1 TiB each). It validates
UTF-16, basenames, attributes, duplicate Unicode case variants and the negotiated
2 GiB huge-file boundary. Paths, directories, reparse points, reserved device
names and malformed/unterminated names are rejected. Parsing alone neither
requests contents nor creates local files.

A receive sink takes an explicit absolute local destination and expected size.
It pins the parent directory, creates an exclusive 0600 temporary file, accepts
sequential writes of at most 1 MiB and publishes only the exact expected byte
count. Publication uses an exclusive hard link after file fsync; existing files
or symlinks are never replaced. Directory fsync is best effort after publication.
Cancellation/free removes unfinished temporary data. Renaming/replacing the
parent pathname cannot redirect a live sink. This storage layer owns filesystem
atomicity; channel and native paste integration are described below.

The live receiver uses `hb__rd_remote_files_parse_tree` to validate a forest of
regular files and directories (64 total entries, 16 components, 259 UTF-16 units
per relative path). It preserves original wire indexes, requires exact explicit
directory parents even when descriptors arrive out of order, and rejects
traversal/absolute paths, missing or file parents, duplicate Unicode case aliases,
reparse/device attributes and nonzero advertised directory sizes. Root totals
include all descendant file bytes. Parsing performs no filesystem operations.
The original flat parser retains its regular-file-only contract.

`hb__rd_tree_sink` receives one selected directory into an exclusive private 0700
staging root under the pinned destination parent. Child directories use `mkdirat`
and no-follow directory handles; regular files reuse the 0600 bounded sink. It
handles empty entries locally and preserves source wire indexes across file
boundaries. All entries must finish before exclusive atomic rename publishes
the root (`RENAME_EXCL` on macOS, `RENAME_NOREPLACE` on Linux). Unsupported atomic
publication fails instead of substituting an overwriting rename. Existing
destinations, including those created mid-transfer, remain untouched. Cancel/free
removes owned temporary nodes by identity and closes handles; unexpected replaced
nodes are not followed or deleted. The caller retains immutable metadata for the
sink's lifetime. The live receive state machine uses this storage path for
directories and the original single-file sink for regular files.

## RDP remote selection and on-demand receiving

`HB_RD_EV_REMOTE_FILES` exposes a per-session selection `id` and a
`hb_rd_remote_file_stage`. AVAILABLE includes bounded metadata in `text`:
`{"files":[{"name":"notes.txt","size":17,"index":0,"directory":false},
{"name":"Project","size":4,"index":2,"directory":true}]}`. Only selection
roots are advertised; `index` is the original FileGroupDescriptorW wire index,
which can differ from the array position. Directory `size` is the sum of its
descendant regular-file sizes; file `size` remains its own advertised length.
CLEARED invalidates the previous selection; FAILED includes a stable reason key.
Metadata enumeration does not request FileContents or create local files.

`hb_rd_receive_file(rd, selection, index, destination)` queues one explicit
file-or-directory receive and returns an operation ID, or zero when not queued.
Use the advertised `index`, not the root array position. Only one receive
may run per session; concurrent queued operations receive `busy`. The target
must be an absolute, absent local path. `hb_rd_receive_file_cancel(rd, operation)`
cancels that operation without cancelling another selection or later receive.
`HB_RD_EV_FILE_RECEIVE` reports STARTED, coalesced PROGRESS, COMPLETE, CANCELLED
or FAILED. COMPLETE includes the actual published local path in `text2` and the
exact byte count in `done`; failures include stable keys such as `policy`,
`selection_changed`, `invalid_index`, `invalid_contents`, `storage` or `timeout`.

One directory receive owns one operation ID, offer lock and aggregate progress
across all descendants. Content requests use each child's original wire index
and per-file offset, while progress counts the entire selected subtree. Stream
IDs remain unique across file boundaries, so a previous child's late reply
cannot feed the next file. Empty files/directories need no content round trip.
Only successful publication of the complete staging root emits COMPLETE;
cancel, timeout, policy revocation or bad content removes unfinished owned nodes
and leaves the requested target absent. An independently created target remains
untouched and causes publication to fail.

Registered FileGroupDescriptorW format IDs are discovered by name. Descriptor
and text FormatData requests are serialized because responses carry no request
ID; old generations/unsolicited responses are discarded. A metadata request
expires after 15 seconds but keeps its slot until its late response drains, so
that stale bytes cannot be decoded as a later selection. Reconnect resets it.
Text decoding remains bounded to 2 MiB and requires an even UTF-16 byte length.

When available, a peer clipboard lock pins each descriptor snapshot. One current
selection and one active older receive can retain at most two locks. Locked
receives may finish after a new remote or local copy; an unlocked receive fails
on selection replacement. Reference release, cancellation, disconnect and policy
revocation release the corresponding resources. FileContents RANGE requests use
unique nonreused stream IDs, a 15-second per-response timeout and at most 1 MiB.
Short positive ranges resume at the actual offset; wrong IDs are ignored and
empty, failed, oversized or inconsistent responses cannot publish a partial file.
Empty files publish only after an explicit receive request, without redundant
content reads.

Receive-direction revocation advances an epoch. Rapidly enabling it again cannot
revive old metadata, queued operations or late responses. Read-only input mode
still permits receiving when direction allows it. This API is production Core
functionality. Native integration is described below; actual Windows copy/paste
acceptance remains blocked on the supplied host's desktop session.

## macOS lazy clipboard file URLs

Only an active desktop with receive direction enabled publishes remote selection
items to the Mac clipboard. Each item advertises a lazy `public.file-url` data
provider. Reading names/types or receiving metadata does not fetch contents.
Another application's request for the URL starts an explicit Core receive into a
private 0700 cache; the URL is supplied only after the exact-size COMPLETE
receipt. Directory URLs are provided only after whole-tree publication; the
consumer receives one root URL with its complete hierarchy and empty directories.
The native adapter validates the actual regular-file/directory type and refuses
symlinks or a completion with the wrong kind. Before showing success or
publishing a URL it also checks the path and byte counters against the request
and the logical size of a regular file on disk against the advertised size.
Directory totals use the tree receipt. It uses explicit wire indexes and
validates uniqueness/range; legacy flat metadata without the new fields defaults
to array-position indexes and regular-file kind. Empty files use the same path.
The provider uses the normal AppKit event
loop and explicitly drains the original session while awaiting its worker, so a
synchronous pasteboard callback can still process cancellation and keyboard
events without reading network/file payloads on the UI thread.

The cache keeps payloads under `files/`, separate from its 0600 `.lease` lock;
a remote file named `.lease` is valid. Leases prevent another process's expiry
collector from deleting a live realization. After release, completed cache files
are retained for a day so a receiving application can finish copying the URLs;
the next realization collects expired, unleased UUID cache roots left by an
interrupted process. These payloads are never added to session layout snapshots.

The Forwarding menu also offers explicit receipt into a chosen local directory.
Multiple file/directory roots share a serial queue and the existing themed transfer pill. A
cancel action stops the remaining batch and blocks further URL realization from
that cancelled clipboard selection; a new remote copy or explicit Receive action
allows a new attempt. Cancelling an older transfer leaves requests for a
newer clipboard selection queued. A failed explicit batch reports its failure count.
Session/operation identity rejects old receipts, and every consumer completion
runs once. Close/reconnect/direction revocation cancel requests and finish waiting
readers. Clearing the remote selection removes Mac items only while Harbor still
owns that exact pasteboard change count, preserving another application's copy.

`NSFilePromiseReceiver` is restricted to actual drag operations on macOS and is
not used to implement ordinary paste. Cross-process AppKit file-URL realization
has been tested with real files/directories, Unicode children, empty directories,
keyboard events and lifecycle cancellation;
Finder UI paste against an actual Windows file selection remains an independent
end-to-end acceptance item.
