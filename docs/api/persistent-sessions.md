# Harbor persistent sessions, protocol 1

Implementation: the POSIX host, shared Core SSH adapter, checksum installer and
macOS/Linux controls are implemented. Linux release payloads use static musl,
without a glibc, dynamic-loader or shared-library runtime requirement. Both
clients expose opt-in host settings, stable per-tab reconnect IDs, explicit
restore/takeover, cache expansion, stop/cleanup and full uninstall. Compatibility
and the actual test boundary are recorded in `docs/dev/linux-compatibility.md`.

The opt-in host component is `~/.harbor/bin/harbor-session`. SSH remains the
authenticated, encrypted transport, including ProxyJump. It opens no IP port,
makes no external connection, requires no root and executes no third-party mux.
The client must explicitly enable installation/use for a host. Standard SSH never
installs or starts it. An unsupported/missing component can fall back to a new
standard SSH shell with an explicit notice; a busy, displaced or ended persistent
session must not silently become another shell.

The host daemon owns a PTY and a private Unix socket independently of the SSH
stdio bridge. Closing a window or losing SSH detaches; explicit stop terminates
the remote process. Session IDs and controller IDs are distinct. Reconnects by
the same controller replace a stale bridge; a different controller needs an
explicit takeover option. Displacement is terminal for the old connection and
must not start an automatic takeover loop.

Before an interactive new tab creates a shell, macOS queries `list` over the
authenticated SSH connection. It offers running sessions for confirmed takeover
or an independent new shell. Reconnects skip discovery. The optional `device`
field in H and list results is a display alias for the most recent controller
(eight hex digits on macOS). Older hosts omit it. It grants no control rights.

Runtime directories are owner-checked 0700, sockets/cache files 0600, with a
single-owner lock and same-UID peer checks. The cache contains output and resize
records, not input or passwords. Enabling the feature discloses that remote output
is retained for reconnect. Cache space is bounded (default 512MiB); exhausted
space applies PTY output backpressure instead of killing a process or discarding
unacknowledged output. The session owner can explicitly stop/clean the session.

## Frames

Each frame has a 28-byte header, all integers in network byte order:

| Offset | Bytes | Value |
|---|---|---|
| 0 | 4 | ASCII `HBPT` |
| 4 | 1 | Version `1` |
| 5 | 1 | Type |
| 6 | 2 | Flags, currently zero |
| 8 | 4 | Payload length, at most 128KiB |
| 12 | 8 | Cache offset after this record, or zero for control frames |
| 20 | 8 | Monotonic milliseconds relative to daemon start |

| Type | Direction | Payload |
|---|---|---|
| `H` | Both | Bounded UTF-8 JSON handshake/session identity, initial grid and controller |
| `O` | Host → client | Raw PTY output, at most 64KiB |
| `Z` | Host → client | uint32 uncompressed length (≤64KiB), then zlib output |
| `R` | Both | uint32 rows, uint32 columns |
| `I` | Client → host | Raw terminal input, at most 64KiB; never cached |
| `A` | Client → host | Empty; header offset acknowledges consumed records |
| `N` | Host → client | JSON completion metadata: `kind=command_exit`, `exit_code`, observed `elapsed_ms`, and `output_offset` of the output record containing its OSC marker |
| `S` | Host → client | JSON catch-up barrier/current state |
| `X` | Host → client | JSON final exit or controller-displaced state |
| `E` | Host → client | JSON explicit protocol/session/resource error |
| `Q` | Client → host | Empty; query without attaching or taking control |
| `K` | Client → host | Empty; explicit stop; `X` reply is sent after PTY termination and cache cleanup with `reason=stopped` and the actual exit code |
| `U` | CLI → client | JSON uninstall result (`ok`, optional `error`); not a cache record |

Framing is incremental and bounded. Unknown versions, flags, impossible lengths,
malformed compressed payloads and invalid grids fail closed without terminating
the hosted shell. The SSH execution channel has no outer PTY, so framing and
control bytes are not changed by line discipline.

## Replay and notifications

The host caches exact output and resize records in order, using zlib only when
it reduces output size. Reattachment reconstructs the VT from its initial grid
and the complete retained stream, preserving modes, partial UTF-8/control
sequences, alternate screen and scrollback instead of guessing a screen image.
Catch-up runs on the session worker before the connection becomes interactive;
input is enabled only after `S`. Replay does not re-trigger historical task
notifications. OSC 133 completion metadata and process exit are separate records;
unacknowledged notices are delivered after catch-up with their actual timing.

The command interface provides `--version`, `attach`, `list`, `info`, `stop` and
explicit cleanup/uninstall, forming the local host contract for future
`harbor board`. Session identity, protocol version and lifecycle operations must
remain usable without the Harbor GUI. A stale cache must not be overwritten by
a replacement shell under the same session ID.

A completion refers to the output record that contains its OSC marker. A client
that already acknowledged that output must not redeliver the later metadata
record as an offline notification, even if the two frames crossed a disconnect.
Elapsed time is measured from host-observed C to D markers, not inferred from
text or the client's reconnect time.

## Installation and management

`hb_ssh_opts.persistent` is opt-in and deep-copied. Persistent connections reject
`reuse_vt`: rebuilding a fresh VT from the full ordered stream avoids duplicating
scrollback or retaining parser/mode state from the interrupted connection. Input
is gated until S. The session worker retains normal input queues, sharing taps,
history and monitor handling. Host completion metadata also covers commands
started before this client attached; monitoring signal and minimum-duration
settings still apply.

The installer selects a trusted bundled manifest by remote OS/architecture,
checks its local artifact SHA256, uploads an exclusive temporary file through
SFTP, hashes the readback, sets 0700 and atomically renames it. Existing matching
versions are also checked against the bundled SHA256. No host component is
installed for normal SSH/SFTP/forward connections. Self-compiled preinstalled
hosts can be used by API callers passing no bundle directory.

`uninstall --stop-all [--framed]` stops all hosts for the remote user, waits for
locks to release, cleans known session files, then removes only the known binary.
Unknown files are retained and produce an incomplete result. Both desktop actions
requires explicit confirmation and changes the host preference to standard SSH
after success. Stop and uninstall can open a fresh SSH management connection
after a terminal has ended. Neither operation silently creates a shell.

macOS layout/reopen records may retain a device-local persistent reference: the
session ID, SHA256 of the complete configured host/port/user chain (including
field separators), and the Core verified endpoint digest. They never retain the
controller token, credentials or replay output. macOS may save a per-tab
random UUID and derive the controller again with a device-local key and the
target chain. Older references without that UUID may require explicit takeover.
Gated restored panes preserve
this reference across checkpoints. Restoring requires the same target and
persistent host mode; it uses `create=false` and `takeover=false`. An unavailable
session is an error, not an instruction to create a replacement shell.

`hb_persist_opts.expected_endpoint` optionally pins the verified SSH hop chain
to 64 lowercase hex characters and is deep-copied with the other options.
After all SSH hops authenticate, Core checks it before emitting ENDPOINT or
running OS probes, command hints, installation or attachment. A mismatch returns
`HB_SSH_ERR_PERSISTENT` with `RESTORE_ENDPOINT_CHANGED`; a changed configured
target/mode fails locally with `RESTORE_TARGET_CHANGED`. Explicitly selecting a
different session, creating a new one or choosing standard SSH clears the saved
restore reference. No restore path implicitly takes control from another client.

Build the bundle with `scripts/build-persistent-hosts.py --out DIR`. On macOS,
this builds Darwin arm64/x86_64 plus all five Linux targets; on Linux it builds
all five Linux targets. A SHA256-pinned Zig 0.14.1 toolchain and zlib 1.3.1 sources
are downloaded automatically; `--zig PATH` uses an explicitly supplied compiler,
`--docker` uses Alpine/musl instead, and repeatable `--linux-arch` restricts targets.
`--no-linux` is a developer-only escape hatch; release manifests must contain at
least Linux arm64/x86_64. No previous-source binary is silently reused.

`scripts/check-host-components.py DIR --require-linux` verifies source/artifact
hashes, architecture, executable mode, and absence of ELF interpreter, shared
library requirements and glibc symbol versions. Linux packaging requires
`-Dpersistent_host_bundle=/absolute/path/DIR`; Meson installs its contents under
`share/harbor/PersistentHost`. Relocatable packages resolve that directory beside
the executable before the configured installation prefix. The source archive
includes host tests, third-party license text and pinned zlib sources for an
offline rebuild (`make -C remote STATIC=1 CC=musl-gcc ZLIB_SOURCE=../third_party/zlib`).

The real SSH/SFTP regression `test_persistent_ssh BUNDLE [--jump]` proves the
fixture-only remote HOME before allowing installation, then validates replay,
16MiB output, exit status, stop/cleanup and uninstall. Supplying the Meson bundle
option enables both direct and ProxyJump regressions automatically.

## Unattended SSH attempts

Core `hb_ssh_opts.noninteractive` makes one attempt using available credentials.
Unknown/changed host keys fail without emitting a trust challenge; secret and
identity prompts are not emitted or awaited. External SSH Agents and FIDO2
signing are skipped to avoid prompts outside Harbor. Stored software-key
passphrases/passwords may be used; a further challenge cancels the attempt.
Interactive callers keep their existing behavior when the flag is false.

For persistent SSH, unattended attempts require attach with `create=false` and
`takeover=false`. Stop/uninstall are rejected. The existing remote component
must answer its supported version check; the client does not install or upgrade
it. The saved target/endpoint guards still run before preparation or attachment.
Native code must separately select which restored foreground session may try
this mode; the flag does not enable application startup connections by itself.
