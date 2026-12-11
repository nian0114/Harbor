# macOS session restoration

Device-local `session-state.json` schema 1 records window/Tab/pane identities,
geometry, split ratios, titles, host references, directory and display metadata.
It has no output, password or private-key fields. The bounded 2 MiB snapshot is
replaced atomically after metadata changes (500 ms debounce); startup marks the
run dirty and normal quit writes its final clean marker before disposing sessions.
Unresolved crash layouts remain separate from newly opened work. Invalid layout
files are preserved, while unsafe filesystem objects and IO failures are rejected.

Normal launch restores all views first. Visible ordinary Local shells may start;
only the final foreground window's focused SSH pane may try unattended recovery.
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
action. That action starts ordinary Local shells and eligible SSH panes using
the same unattended mode, without changing the selected Tab. Ineligible
authentication remains a manual action. Restored Agents require their dedicated
Start member button; design overlays keep hidden PTYs gated. RDP/VNC and pinned
SFTP retain their existing explicit connection actions; unattended desktop batch
connection is not implemented in this layer.

A dirty launch shows the crash recovery banner without installing or connecting
remote sessions. Recover installs views with all SSH panes gated; merely
recovering the layout does not make an unattended attempt. User selection or
explicit actions can subsequently activate sessions. Normal startup/reopen and
restoration retry do not silently create or take over a saved persistent SSH
session. Its saved target and verified endpoint must still match.

Recently closed Tab/Workspace metadata is an in-memory 20-entry LIFO. A record
is consumed only after its replacement view is installed successfully. Missing
references preserve the original record. Device-local Agent and collaboration
references are detailed in `collaboration.md`.

Completing an SSH handoff may focus only its visible terminal surface. A hidden
background Tab or a terminal covered by the collaboration design view must not
take keyboard focus from the selected terminal.
