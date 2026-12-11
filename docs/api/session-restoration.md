# macOS session restoration

Device-local `session-state.json` schema 1 records window/Tab/pane identities,
geometry, split ratios, titles, host references, directory and display metadata.
It has no output, password or private-key fields. The bounded 2 MiB snapshot is
replaced atomically after metadata changes (500 ms debounce); startup marks the
run dirty and normal quit writes its final clean marker before disposing sessions.
Unresolved crash layouts remain separate from newly opened work. Invalid layout
files are preserved, while unsafe filesystem objects and IO failures are rejected.

Normal launch restores all views first. Visible ordinary Local shells may start;
only the final foreground window's focused SSH pane or desktop may try unattended recovery.
Its complete saved jump chain must have usernames and supported configured
authentication without native confirmation gates. Stored passwords, ordinary
software keys and explicit identity files may attempt Core `noninteractive`;
external Agent/automatic identity choices and confirmation/FIDO keys remain gated.
The Core rules in `persistent-sessions.md` reject any unexpected interaction,
including unknown/changed host keys and additional secret challenges. Failure
reinstalls the original metadata gate and a connection/authentication explanation.
An explicit retry uses the existing inline authentication flow. Unattended
connections never replay configured startup snippets.

Background tabs/panes stay gated until selected or the window's top Connect all
action. That action starts ordinary Local shells and eligible SSH/desktop sessions using
the same unattended mode, without changing the selected Tab. Ineligible
authentication remains a manual action. Restored Agents require their dedicated
Start member button; design overlays keep hidden PTYs gated. Pinned SFTP retains
its existing explicit connection action.

Desktop recovery requires an available saved password, no ask-each-time policy,
and for RDP a valid saved SHA256 certificate pin and username. A configured SSH
tunnel must independently pass the full unattended SSH-chain policy. Core
`hb_rd_opts.noninteractive` rejects unknown/changed RDP certificates and missing
credentials without publishing CERT/PROMPT events or waiting for replies.
An additional RDP credential challenge cannot resubmit a rejected saved password
within the same connection; the bounded graphics-format retry keeps its separate
connection and previously accepted peer pin. VNC never waits for a password in
this mode. Native code defensively rejects unexpected interaction events too.
Any failure reinstalls the original connection gate: authentication/certificate
failures require an explicit retry, while network failures remain pending.
Completing a hidden desktop connection cannot focus its canvas or enter its
saved fullscreen presentation until visible.

A dirty launch shows the crash recovery banner without installing or connecting
remote sessions. Recover installs views with all remote sessions gated; merely
recovering the layout does not make an unattended attempt. User selection or
explicit actions can subsequently activate sessions. Normal startup/reopen and
restoration retry do not silently create or take over a saved persistent SSH
session. Its saved target and verified endpoint must still match.

Recently closed Tab/Workspace metadata is an in-memory 20-entry LIFO. A record
is consumed only after its replacement view is installed successfully. Missing
references preserve the original record. Device-local Agent and collaboration
references are detailed in `collaboration.md`.

Completing an SSH/desktop handoff may focus only its visible session surface. A hidden
background Tab or a terminal covered by the collaboration design view must not
take keyboard focus from the selected terminal.
