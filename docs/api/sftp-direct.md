# SFTP remote-to-remote direct transfer v1

macOS first. A and B are the original authenticated SFTP sessions selected when
accepting a transfer. Harbor opens an auxiliary SSH exec channel on each session;
it does not export SSH keys, passwords, agent access or Vault data to a peer.
The operator carries only configuration, bounded JSON progress and results. File
bytes and hashes travel directly between A and B over SFTP or TCP/TLS 1.3.

## Native SFTP first (macOS)

For regular files and new directories, Harbor first tries an OpenSSH batch
upload from A to the authenticated final hop B. The core supplies B's host,
login, port and public host key from the active session. A uses a private
temporary known_hosts file with strict checking, default on-disk identities,
no agent and no SSH configuration files. A must already be authorized to log
in to B with public key authentication. No additional listening port is needed.
Both accounts need Bash 4+, GNU coreutils and the same filesystem paths
as their SFTP sessions. Trees also require GNU findutils. Rename conflicts,
directory merges, special entries and paths unsafe for batch quoting bypass
this route. Top-level symbolic links retain their existing local relay route.

`SftpNative.swift` reads LF-delimited role, source (empty on B), destination,
random staging suffix, conflict policy and directory flag. A additionally
reads host, login, port and the pinned known_hosts record. B creates a private
sibling staging directory and emits `native_ready`. A probes with an empty
batch before `started`, computes SHA-256 over the file or sorted directory
manifest, uploads into staging and creates a completion marker containing
the digest. B emits `verifying`, independently hashes staging, checks the
marker and publishes only on a match. Both emit `native_done` with matching
byte and file counts. B determines the skip result. The destination is fixed.

Missing tools, unavailable noninteractive login or lack of connectivity before
payload may advance to the TLS route after control cleanup. Host key mismatch,
checksum failure, connection loss or any failure after start stops the job.
The following sections describe the TLS route.

## Bootstrap and routing

The public helper is embedded in `SftpDirectHelper.swift` and passed to a POSIX
shell without inserting user paths. It selects Python >=3.9 with TLS 1.3 and
`O_NOFOLLOW`; the listening endpoint also needs `openssl req`. No install,
privileged service or persistent listener is required. Unsupported endpoints
return `unsupported`. Both helpers run as the already authenticated SSH account.

The first stdin line is a UTF-8 JSON object, at most 64 KiB including newline:

- `role`: `send` or `receive`; `listen`: boolean.
- `source` (sender) or full `destination` (receiver), absolute POSIX path.
- `policy`: 0 overwrite, 1 skip, 2 rename.
- `token`: 32 random bytes encoded as 64 lowercase hexadecimal characters.
- Client only: `hosts` (1–16 addresses/names), `port` (1–65535), `pin`.
- `setup_timeout` (default 20, clamped 1–60 seconds), `connect_timeout`
  (default 3, 0.2–10), `idle_timeout` (default 60, 1–300).
- `expires`: Unix time, no later than 24 hours after launch.

Paths and the token travel through SSH stdin, never command arguments or logs.
Stdin remains open. A nonempty subsequent line (normally `{"cancel":true}`), EOF,
SIGTERM or SIGHUP cancels the helper. Temporary certificates and receive staging
are removed in `finally`; an uncatchable termination, remote OS crash or storage
failure can leave private staging that requires manual cleanup.

B listens first, then A connects. The listener binds a temporary unprivileged
TCP port, creates a private temporary EC key/certificate, and reports its exact
certificate fingerprint via authenticated SSH. The client pins that certificate
before sending the token. The TLS application handshake authenticates the one-use
token with constant-time comparison and requires opposite roles and version 1.
The certificate/key files are removed after setup. Certificate generation is bounded to five seconds. There is no TLS downgrade.

Harbor uses the saved host address and bounded addresses advertised over SSH;
it excludes wildcard, localhost and loopback addresses. These are candidates,
not discovery scans. When the first direction is unavailable, Harbor can instead
listen on A and connect from B; data direction remains A → B. Each attempt has
a fresh token. A maximum of two direct jobs per SFTP view (or the selected
concurrency when lower) limits SSH channel and process use.

Only `unsupported`, `unreachable`, no usable address, or failed channel/process
startup *before payload starts* can fall back. Harbor first cancels and drains
all submitted controls, including late peer output. If either reports `started`,
`committing`, an authentication/certificate/checksum/protocol error, or connection
loss, automatic retry/relay is forbidden. After both connection directions are
unavailable, ordinary local relay is used and clearly labeled **本机中转** with
the reason in the route tooltip. Waiting, setup and direct transfer are separately
labeled. Directories with unknown total show bytes/files, not a false 100%.
Direct transfer is not resumable in v1; an explicit user retry is a new task.

## Control output

Stdout is newline-delimited JSON, one object per line, max 64 KiB/line and
256 lines/second. SSH control stdout and stderr are drained separately; diagnostics
are bounded to 512 bytes. Progress is throttled to about 150 ms. The native API
emits `HB_SFTP_R_CONTROL` with the line in `message`, followed by one native
`HB_SFTP_R_DONE` after channel cleanup. Its `control_started` flag records
whether SSH accepted exec, and `control_drained` records observed remote EOF;
a forced channel close is not accepted as evidence for safe fallback. The initial stdin buffer is scrubbed when
released. Metadata requests remain runnable while auxiliary helpers wait. If a shared
libssh2 packet cannot finish within bounded cancellation/close deadlines, the
connection is failed rather than leaving all requests permanently blocked.

Messages:

| type | fields |
| --- | --- |
| `ready` | `version:1`, `port`, `pin:"sha256/<base64 SHA256 of DER certificate>"`, `addresses` (max16) |
| `started` | payload processing has started; retry/relay is no longer safe |
| `progress` | `done` bytes, `total` bytes (0 unknown), `files` completed |
| `committing` | receiver is publishing verified staging |
| `done` | `path` actual destination after conflict handling, `done`, `total`, `files`, `skipped` |
| `error` | `code`, bounded `detail`, `started` boolean, `committing` boolean |

Harbor requires matching typed receipts and successful native DONEs from both
peers before reporting success. Receiver progress alone updates UI accounting.
Cancellation, reset and tab closure cancel both helpers; request routing survives
pane replacement. Destination claims remain held until control cleanup completes
(or endpoint loss is detected). Late completions never restore removed rows.
A lost connection during commit is reported as failure with an uncertain remote
result; it is never silently replayed.

## Data framing and filesystem rules

TLS frames: 4-byte unsigned big-endian JSON length (1–65536), then that many UTF-8
JSON bytes. After handshake, sender streams pre-order entries:

- `{"type":"dir","path":"relative/name","mode":493,"mtime":<ns>}`
- `{"type":"file","path":"relative/name","size":<bytes>,"mode":420,"mtime":<ns>}`
  followed by exactly `size` raw bytes and
  `{"type":"digest","sha256":"<lowercase hexadecimal>"}`.
- The first entry has `path:""` and represents the selected root.
- `{"type":"end","done":<bytes>,"files":<count>}` closes the manifest.
- Receiver publishes and replies with the `done` object above.

Counts/sizes/times are nonnegative integers below 2^63. Modes use only 0777
permission bits. The helper limits entries to one million, path depth to 128 and
relative UTF-8 path length to 16 KiB, rejects duplicate paths, empty/dot/dot-dot
components, absolute relative names and NUL. SHA256 mismatch fails before
publication. Sender checks file device/inode/size/mtime/ctime before and after
reading and does not follow root or recursive symlinks. Recursive symlinks and
special files are skipped as with ordinary recursive SFTP.

Receiver uses a private random `.harbor-direct-<32 hex>` staging name under the
original destination parent and directory descriptors with `O_NOFOLLOW` to avoid
following manifest/merge symlinks. Files are fsynced and verified before publication.
Single files use atomic replacement (overwrite) or no-replace hard link
(skip/rename); their old targets survive cancellation before commit. A directory
is merged file by file into its destination; unrelated existing files survive,
but the whole merge is **not atomic**. Cancellation/failure during commit can
leave already published complete files. Skip/rename applies to the selected root;
rename tries `name (N).ext` (directories: `name (N)`), up to 999 alternatives.

## Validation

- `core/tests/test_sftp_control.c`: isolated sshd, request lifetime, concurrency,
  cancellation, timeouts and diagnostics over the actual authenticated session.
- `SftpDirectTransferTests`: routing, late-start race, fatal errors, matching
  receipts, draining both channels, credentials via stdin and real shell launcher.
- `python3.12 macos/Tests/Helpers/test_sftp_direct.py`: real TLS helper pairs in
  both TCP directions, Unicode/newline names, empty files, conflict policies,
  merge/modes, certificate pin failure, cancellation, checksum/path rejection and
  destination symlink protection. It extracts the embedded production helper.
