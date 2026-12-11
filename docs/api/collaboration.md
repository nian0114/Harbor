# Collaboration design and runtime contract

## Native design model (macOS)

`CollaborationGraph` schema 1 is device-local design metadata, shared by the
canvas and scheduler. Stable UUIDs identify a workspace, work, member and edge;
display names are editable and may repeat. A member binding references the
original Tab, terminal pane and optional SSH host. A pane may occur only once in
a workspace's member pool; assignment to several works reuses that identity.
Unbound preset members are plans and never imply a live Agent or a ready channel.

Execution, discussion, review and audit use the same work model. Each work owns
its goal, deliverable, acceptance text, assignments and editable versioned role
prompts, concurrency, discussion-round/retry limits, voting policy, optional
leader and rework target. Review assignments separate participants from on-demand
members; an identity cannot occupy both duties in one work. Removing an assigned
leader clears the designation. Names and positions do not alter prompts or order.

Pass edges are a validated DAG. Rework may target any existing work, including
itself. Downstream invalidation follows current pass edges exclusively. Deleting
a work removes incident edges and rework references without closing its members'
terminal sessions. Moving a connected work onto a pass edge reconnects its old
neighbors and inserts it on the selected edge in one atomic transaction. Cycle
or schema failures leave the preceding graph unchanged.

`CollaborationEditor` retains up to 100 design undo snapshots. It includes
positions, membership, duties and dependencies. Undo never replays terminal
input, retracts board messages or rewinds a live execution. Each scenario must
retain its own editor; arrangement uses current dependencies rather than preset
stage numbers. Limits: 64 works, 256 members and 1024 pass edges per workspace.

`AgentLaunchConfiguration` contains argument vectors and environment metadata,
never an interpolated shell command. Merge order is inherited environment,
connection profile, then member overrides. Disabled entries have no effect;
explicit removal deletes an inherited/profile key. Credential keys such as
`ANTHROPIC_AUTH_TOKEN` require Vault references and cannot carry plaintext values
in design metadata. Secrets resolve only at launch and must not enter prompts,
board records or ordinary logs. Explicit model selection conflicts with an
effective model environment variable instead of silently overriding it.

## Implementation boundary

The model is not a terminal launcher or message service. Native canvas,
authenticated durable board, safe PTY dispatch, remote forwarding, runtime
policies, configuration UI and real Agent integration are subsequent layers;
design-model tests do not establish those capabilities.
