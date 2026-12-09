# SFTP resumable transfers (V1.1)

The existing SFTP protocol remains unchanged. This is a client checkpoint
contract for regular-file uploads/downloads; directories, remote-to-remote relay
and Finder promise exports continue to use their existing transfer APIs.

`hb_sftp_{upload,download}_resumable` accepts a device-local random UUID token.
Reuse exactly that token and the original absolute source/destination paths.
A private partial in the destination directory is named `.harbor-resume-<hex>`,
where hex is SHA256(token + NUL + source + NUL + destination + NUL + direction),
with ASCII `U` for upload and `D` for download. Partial mode is 0600. Local
partials must be owned, regular, single-link files, opened without following
symlinks and held under an exclusive advisory lock. Remote partials must be
regular and private. Unrecognized, oversized or mismatched partials are retained
and rejected, never truncated. The SFTP peer remains a trusted endpoint.

Every stored prefix byte is compared with the current source before appending.
Validation progress is separate from network throughput; reused bytes are not
counted as newly transferred bytes. Source size/timestamps are checked at EOF;
local source inode/device and nanosecond change times are also checked. Changed
sources are not published. This detects normal changes, not a malicious peer
that deliberately returns inconsistent bytes and attributes.

`hb_sftp_pause` preserves partials. Connection loss and session shutdown also
preserve them. Explicit cancellation removes only a created/validated partial;
an unvalidated existing partial is retained. The original destination is not
modified until successful completion. Upload replacement requires the server's
atomic rename extension; if unavailable, both files are retained with an error.
Ordinary non-resumable APIs keep their previous behavior. Permission metadata
is applied after publish; metadata failure may leave the safe 0600 mode.
A lost server acknowledgement during rename is inherently ambiguous; an
explicit retry uses the original conflict policy and never assumes success.

## macOS journal and endpoint identity

`<data-dir>/sftp-resume/transfers.json` is a bounded (500 records / 2 MiB), atomic
0600 JSON journal in a 0700 directory. It contains paths, host ID, policy, size,
timestamps, random token and progress, but no credentials or contents. It is
not synced or backed up. Disk work runs on a serial background queue; progress
is coalesced to at most once per task per two seconds. Save failure is visible
and limits the promise to resume during the current run. Invalid journals are
retained and never silently overwritten. Tasks restore paused; they never
start network operations without an explicit Resume action. A task belongs to
one window queue at a time; write reservations are shared across windows.

A journal entry is bound to `HB_SESS_EV_ENDPOINT`, emitted after authentication
and host-key verification for all SSH hops, before CONNECTED. SHA256 input is
length-prefixed fields (8-byte unsigned big-endian length, followed by bytes):
first UTF-8 `Harbor verified SSH endpoint v1`, then, for each hop in route order,
configured host, decimal port, effective username, and raw negotiated host-key
bytes. The event contains the lowercase hex digest. Changed hosts, accounts,
jump routes or negotiated host keys block resume, even with the same Vault ID.

Resume creates a fresh request on the newly authenticated session and verifies
source size/mtime against the saved task first. It uses saved absolute paths,
never the pane's new working directory. If no pane is available the user must
connect the original host; an unrelated active pane is never disconnected.
Close/quit and SFTP reset pause resumable jobs. Cancel remains a separate action.
Removing a paused record explicitly warns that the private partial remains for
manual cleanup, including when the remote host is offline.

## Verification

The production state machine is tested against an actual temporary filesystem
with only the libssh2 SFTP boundary replaced. Tests exercise 8 MiB duplex
transfers, fresh-connection resume, EAGAIN, cancel, wire failure, full-prefix
mismatch, source changes, modes, symlink/oversize refusal and atomic publish.
This fixture does not claim encrypted SSH/SFTP end-to-end validation.
