# Host system discovery on macOS

SSH shell connections probe the authenticated target on every connection,
including new hosts whose `os` is `generic`. Probing is read-only and nonfatal;
Linux and Windows probes share a three-second deadline. SSH jump hosts are not
mistaken for the target. SFTP/forward-only connections do not probe the shell.

The `host` object keeps `os` as the distribution ID from `/etc/os-release`, and
`os_pretty` as its `PRETTY_NAME`, including the Linux version. If that field is
missing, the display name combines `NAME` and `VERSION_ID`. Remote output is
parsed as data, never sourced into a shell. Windows OpenSSH falls back to
`cmd /c ver`, and both its ID and displayed name normalize to `windows` and
`Windows`; RDP also uses the Windows logo without a version.

The encrypted HostStore write path preserves these fields through credential
updates, duplicate/save flows and normal sync. Quick connections saved after
authentication retain their detected metadata. Changing a saved SSH endpoint
clears its cached system metadata until the next successful probe.

Cards display the system/version in their subtitle. Details display a separate
operating-system row. Cards, list rows and details share distribution-specific
vector icons, with a generic Linux icon for distributions without a known logo.
