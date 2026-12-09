# Harbor persistent sessions, protocol 1

Implementation: the POSIX host, shared Core SSH adapter, checksum installer and
macOS controls are implemented. Native PTY/adapter tests and Darwin artifacts are
available. Linux static artifact builds and end-to-end SSH installer validation
on Linux remain required before Linux distribution is marked complete.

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
Unknown files are retained and produce an incomplete result. The macOS action
requires explicit confirmation and changes the host preference to standard SSH
after success. Stop and uninstall can open a fresh SSH management connection
after a terminal has ended. Neither operation silently creates a shell.

Build Darwin artifacts and source/manifest with
`scripts/build-persistent-hosts.py --out DIR`. Add `--linux` on a working Docker
host to build both Linux architectures statically with Alpine/musl;
`--require-linux` refuses incomplete distribution manifests. Set
`HARBOR_REQUIRE_LINUX_HOSTS=1` when assembling a release that advertises Linux
host support. The source archive includes all host sources and third-party
license text needed for self-compilation.
