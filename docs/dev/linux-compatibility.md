# Mac/Linux SSH Agent and persistent host compatibility

The desktop application and the remote persistent-session component have
separate compatibility boundaries. A remote Linux machine does not need GTK,
Harbor Core, OpenSSL, libssh2, zlib packages, a compiler or root access. SSH/SFTP
installs one checksum-verified executable into the selected user's home.

## Persistent host artifacts

Linux artifacts link musl and zlib statically. Release checks reject PT_INTERP,
DT_NEEDED, glibc symbol-version requirements, malformed ELF and wrong machines.
No system glibc version is required. The remote machine still needs a suitable
CPU/kernel, working Unix sockets/PTYs, a writable private home and a shell.

| Artifact | CPU baseline | Kernel compile target |
|---|---|---|
| Linux x86_64 | x86-64 baseline | 3.2 |
| Linux arm64 | AArch64 baseline | 3.7 |
| Linux armv7 | ARMv7-A + VFPv3-D16, hard-float; no NEON requirement | 3.2 |
| Linux x86 | i686/Pentium Pro | 3.2 |
| Linux riscv64 | Zig RV64 baseline | 4.15 |
| Darwin arm64 / x86_64 | native architecture | macOS 13.0 minimum |

The kernel entries are compiler targets, **not a claim of runtime testing on
those old kernels**. ARMv6 and i586 are deliberately rejected rather than
receiving incompatible binaries. ARMv8 32-bit Linux uses the ARMv7 payload.
Other architectures may build the MIT-licensed source with a suitable toolchain;
Harbor must report an unsupported target instead of guessing another ABI.

Build with `scripts/build-persistent-hosts.py --out /path/PersistentHost`.
The default build includes all five Linux variants. On macOS it also builds both
Darwin variants. Automatic tooling is pinned to Zig 0.14.1 and zlib 1.3.1 with
verified SHA256 archives. `--zig` and `--zlib-source` are explicit local overrides.
`--docker` provides an Alpine/musl alternative; its compiler-default CPU/kernel
requirements are recorded without claiming the Zig targets. The manifest includes
artifact requirements, hashes and the self-contained source archive/hash.

Linux releases pass `-Dpersistent_host_bundle=/path/PersistentHost` to Meson.
Configuration validates the bundle, release builds reject missing bundles, and
installation includes `share/harbor/PersistentHost`. Runtime lookup works with
both normal prefixes and executable-relative AppImage layouts. Developer builds
may omit the bundle and connect only to a preinstalled component.

## SSH Agent

Both desktops manage a private instance of the system OpenSSH agent. This avoids
introducing a new libc/runtime dependency for signing. `/usr/bin/ssh-agent` and
`/usr/bin/ssh-add` must be present and support the selected software algorithms
and askpass/confirmation. Linux exports only personal software keys at present;
team authorization, FIDO2 and SSH user certificate export are excluded.

The Linux keychain menu provides explicit key selection and a device-local
switch (off by default). New local terminals inherit SSH_AUTH_SOCK; external
programs opt in with the copied export command. Preferences are local 0600 JSON,
not synced. Private keys pass through stdin, and prompts go through an
owner/peer-checked local socket. Duplicate fingerprints use the strictest
confirmation policy; deleting/changing keys immediately revokes the old daemon.
Linux uses GTK single-use confirmation; macOS can also use Touch ID. A headless
supervisor holds the signing process and watches a Harbor-owned pipe; abnormal
Harbor exit closes the pipe and clears the daemon even on setgid OpenSSH builds.
The supervisor reaps its own child, avoiding signals to a recycled PID.

The Linux desktop remains dynamically linked against GTK >=4.10,
libadwaita >=1.5 and Core dependencies. The glibc baseline of a desktop package
comes from its build distribution. Static remote payloads do not imply that a
modern GTK desktop runs on every old distribution. Broad desktop distribution
coverage requires separately built/tested packages, or a compatible container
runtime; it is not reported as already verified here.

## Verification boundary

On 2026-12-10, a disposable Debian 13 ARM64 VM (kernel 6.12.121, glibc 2.41)
compiled and linked the GTK client. Each of the five static Linux hosts passed
its seven real-PTY tests (35 total); non-native CPUs ran under QEMU user emulation.
This covers creation, detach/replay, ownership/takeover, quota expansion,
malformed frames, stopping, cleanup and uninstall. Static ELF checks separately
verify no glibc/shared-loader requirements. The native ARM64 binary also runs
inside an otherwise empty chroot containing only that executable, without a
loader, libc or shared libraries.

Both native macOS and Linux ran the encrypted SSH/SFTP installer regression
with a fixture-only HOME, including a detached shell, ordered replay, 16MiB
output, exit code and cleanup/uninstall, both directly and through ProxyJump. Linux Agent tests exercise five software
algorithms with real signatures, encrypted key import, allow/deny confirmation,
role/peer validation, competing-owner protection, cancellation, transient worker exit and forced owner death. A GTK/Vault
service regression verifies selected/unselected keys, strict duplicate policy,
deleted-key rejection, immediate revocation and shutdown.

Old kernels, physical ARMv7/i686/RISC-V hardware and every distribution are not
covered by these tests. Keep those as explicit compatibility validation work,
not as an “all Linux tested” completion claim.
