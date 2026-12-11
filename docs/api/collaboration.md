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

## Deterministic execution rules

`CollaborationEngine` consumes the same graph and verified availability supplied
by the host. Tickets bind a work, round, member and exact process identity.
Revoked, replaced and previous-round tickets cannot submit completion. One
member holds at most one work ticket at a time; concurrency is a maximum, and
on-demand review members never replace designated primary reviewers.

Review collects every primary result, in batches if necessary. All pass accepts;
all fail returns to the referenced/configured responsible work without asking a
judge to override it. Mixed results collect every designated on-demand opinion
before applying unanimity/majority/human policy. A tie or unresolved unanimity
requires a human. Assistance with a blocked check still requires the primary
reviewer to submit again; assistance cannot manufacture a passing check. Evidence
is required for negative/blocked results and blocker flags. Missing participants,
targets or judges are explicit gates, never implied approval. Manual intervention
is available independently of automatic disagreement/blocked triggers.

Discussion owns its finite discussion-round count independently of message
correlation rounds. Majority retains dissent; unanimity cannot be overridden by
the leader. Exhausting discussion rounds or a blocker requires a human. A human
decision requires a nonempty recorded reason. Automated evaluation never clears
a human gate.

Returns for repair increment actual executors' consecutive-failure counts and
invalidate only the target and its current pass descendants. At the per-work
retry limit, execution selects another eligible member. All exhausted means a
human gate; cooling/paused/offline candidates with attempts remaining cause a
wait instead. A designated discussion/check participant who exhausts retries
requires explicit replacement rather than silently omitting their result.
Only acceptance of the subsequent repair resets its executor's streak; merely
submitting another unverified delivery does not. History preserves prior rounds.
Moving/renaming cards does not revoke tickets, while strategy/input/dependency
or bound-terminal changes invalidate the affected work and descendants.

`AgentCooldown` persists observation time, source, estimated/explicit basis,
availability time, backoff and recent event IDs. Duplicate/older observations
do not postpone availability. Explicit simultaneous reset windows use the latest;
relative Retry-After uses observation time. Without them, use configured duration
or 60-second exponential backoff capped at one hour. A newer successful request
resets backoff. Expiry is calculated against wall time after sleep/restart and
does not clear independent paused/offline/exited/permission states. Cooldown
never increments repair-failure counts or takes work back from a replacement.

## Durable board model (macOS)

`CollaborationBoard` serializes message/receipt, availability and engine changes
under one owner. `board-state.json` is bounded to 16 MiB and 5000 messages, written
using a 0600 exclusive temporary file, fsync and atomic rename in a private 0700
directory. Symlinks, non-regular files and state readable by other users are
rejected. New detail files are private immutable UTF-8 `.md` files (256 KiB max),
addressed by message UUID and checked by SHA256/length on every read. A failed
state write leaves the in-memory engine unchanged and removes any newly staged
detail. No hint may be delivered before the transaction returns successfully.
The owner holds a nonblocking exclusive `flock` on the private `.board-owner`
file for its lifetime. A second live controller/process cannot open the same
board for writing. `close()` revokes credentials and releases ownership; delayed
mutations on that closed owner fail. Read-only snapshot inspection remains safe.

Credentials are ephemeral random 256-bit capabilities bound by the native owner
to a member and observed process. They are absent from the graph/journal and are
revoked on restart or rebinding. Server code derives sender identity from the
credential, ignoring any caller-supplied sender field. A channel member must also
be assigned to the work to post. Recipients must belong to the channel; reads and
message evidence are restricted to the original sender/recipients. Unbound preset
members cannot receive credentials. `hello` confirms the communication contract;
it cannot assert a connected, verified Agent or manufacture input-idle state.

Typed posts use `propose/question/reply/agree/reject/deliver/check/verdict/blocked`,
a 200-character summary, work/round IDs, optional detail, original-message reply
ID, and typed evidence. Code evidence requires `path:line`, document evidence
`path#section` or `path§section`, and message evidence an accessible UUID. Negative,
blocked and blocker results require evidence. Non-result kinds cannot carry an
outcome. Completion additionally needs the exact current process ticket and a
kind appropriate to that work; posting arbitrary prose never completes work.

Messages carry a caller-generated UUID and canonical request hash: retrying the
same post returns its original record, while reusing an ID for different content
or another sender is rejected. Old-round posts remain marked `stale` in history
and never enter current-round evaluation. Receipt progression is queued →
delivered → acknowledged; delayed delivery callbacks cannot regress an ack.
Expiry/restart preserves cooldown and messages while revoking process readiness
and outstanding process claims. Configuration observations cannot silently clear
a cooldown or claim the communication contract has been acknowledged.

## Implementation boundary

The durable board API currently has no CLI/socket transport or native UI.
Native canvas, CLI/socket transport, safe PTY dispatch, remote forwarding,
configuration UI and real Agent integration are subsequent layers. Availability
must come from actual process/input observations; a rule-engine test cannot
establish an official CLI's input-idle state or readiness to receive a prompt.
