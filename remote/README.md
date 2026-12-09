# Harbor persistent PTY host

This directory is the open-source host-side implementation for persistent
sessions over SSH. It does not replace SSH, open an IP listener or contact a
service. The host keeps a shell/PTY alive after its SSH stdio bridge disconnects.
Output and grid changes are retained in a private, bounded replay cache. Input
is never cached. Output itself can contain secrets, so use this opt-in feature
only on hosts where retaining terminal output is acceptable.

Build from this repository with `make -C remote` (C11 compiler, zlib development
headers and POSIX PTY support). For a standalone Linux static binary, use a musl
toolchain and `make -C remote STATIC=1 CC=musl-gcc`. Run `make -C remote check` for
real PTY integration checks. Harbor's Meson build also builds and tests the host.

The CLI contract is `--version`, `attach ID [--create] [--rows N --cols N
--cache-limit BYTES]`, `list`, `info ID`, `stop ID`, and `cleanup ID`. Attach speaks
the bounded binary protocol in `docs/api/persistent-sessions.md`, not raw terminal
bytes. `list` emits one JSON object per session; `info` and `stop` emit JSON.
`cleanup` refuses a live host. Missing or stale IDs never overwrite a cache.
Closing the bridge detaches; only explicit `stop` terminates the remote shell.

Default storage is `$HOME/.harbor/sessions`, mode 0700 with 0600 socket/cache
files. `HARBOR_PERSIST_DIR` selects a private test directory. The default cache
limit is 512MiB and may be raised to 16GiB. Exhaustion pauses PTY output rather
than discarding it. Reattach with a larger limit to resume. Ended sessions remain
queryable for 24 hours; the output cache remains until explicit cleanup.

The shared Core SSH adapter and macOS host form/Tab controls use this host.
`scripts/build-persistent-hosts.py` builds artifacts, SHA256 manifests and a
self-contained source archive under the MIT license in `remote/LICENSE`.
Vendored cJSON retains its own license. Linux static artifacts must be built
and tested on Linux before distribution.

`uninstall --stop-all [--framed]` explicitly stops all Harbor sessions for the
remote account, waits for their locks to release and removes the known helper.
Unknown files are retained and produce an incomplete uninstall result.
