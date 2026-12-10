# Harbor-managed SSH Agent (macOS and Linux)

Harbor owns the lifecycle, selected Vault key IDs and authorization UI. The
system `/usr/bin/ssh-agent -D` implements the standard local agent protocol;
`/usr/bin/ssh-add -` imports a selected key from a pipe. Private keys are never
written to temporary files or command-line arguments. Standard local agent
clients may inspect/add/remove this process's cache; those operations do not
modify the Vault. Harbor only automatically loads explicitly selected Vault IDs.

Choices are device-local `ssh-agent.json` (0600) in the data directory, disabled
by default. Runtime files live in `/tmp/harbor-agent-<uid>-<data-directory-hash>`
(0700, checked owner and non-symlink directory). A close-on-exec exclusive lock
prevents another instance replacing the live agent. The agent and askpass socket (0600) belong to that runtime directory; no mutable
helper wrapper script is installed. New Harbor
local shells receive its SSH_AUTH_SOCK; existing/external shells opt in through
the copied export command. No global shell or SSH configuration is changed.

OpenSSH directly executes the current Harbor binary with an internal askpass
environment marker (also accepting `--agent-askpass`) and exits before
initializing NSApplication/GTK or the Vault. macOS uses bounded framed JSON;
Linux uses the bounded HBA1/HBR1 binary framing defined by `harbor/agent.h`.
The request/reply travels only on
the private Unix socket, checks peer UID, and carries a random token. The kernel peer PID must have the active ssh-add
process or signing daemon as its parent, bound to that token role. Another
same-user process cannot redeem a copied token. Imports and signing confirmation
have separate token roles. Import authorization lasts
only for its current ssh-add job and allows at most three passphrase attempts.
Only confirmed, currently selected fingerprint lines authorize signing; names
and comments cannot substitute another key. Duplicate identities retain the
most restrictive policy. Pending replies are rejected on stop and stale UI
callbacks are checked against the service generation.

The same software algorithms as OpenSSH are supported: Ed25519, three NIST
ECDSA curves and RSA. FIDO2 handles and SSH certificate identities use their
existing Harbor-specific authentication paths, not this agent export feature.
Changes/deletion revoke the old backend before rebuilding its selection;
stopping Harbor removes sockets and clears the process's key cache. Private-key
passphrases are never placed in environment variables, preferences or logs.

Tests use real ssh-add -T signatures for all five algorithms, allow/deny
confirmation, the actual Harbor askpass executable and an encrypted synthetic
OpenSSH key, plus broker permissions, cancellation, role separation, device-local
preferences, fingerprint parsing and competing-owner exclusion. System Touch ID
and native authorization sheets still require desktop interaction.

Linux uses the same device-local choices and OpenSSH backend. The keychain menu
opens its selection/settings dialog. GTK signing confirmation is explicit per
request; there is no Touch ID dependency. Linux currently exports only personal
software keys, excluding FIDO2, attached user certificates and team virtual IDs.
The broker verifies SO_PEERCRED plus the askpass parent PID. A headless supervisor owns the signing daemon and watches a pipe held only by
Harbor. Pipe EOF stops and reaps the daemon even when OpenSSH is setgid (which
clears Linux PR_SET_PDEATHSIG during exec). Import commands also use
PR_SET_PDEATHSIG. Stop/key deletion cancels pending work
before asynchronously rebuilding any remaining selection. Tombstones are rejected.

The agent reuses `/usr/bin/ssh-agent` and `/usr/bin/ssh-add` installed by the
operating system, imposing no additional bundled glibc baseline. This does not
make the GTK application static. See `docs/dev/linux-compatibility.md`. Linux
regressions cover real signatures, confirmation, encrypted import, token roles,
competing ownership, cancellation and actual Vault selection/revocation.
