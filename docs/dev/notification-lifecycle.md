# macOS notification identity and lifecycle

## Routing

Multiple running Harbor copies can share `dev.harbor.Harbor`. UN notification
responses therefore cannot assume that the receiving process owns the target.
`NotificationInstanceRouter` adds an issuer UUID, PID and process launch stamp,
and retains a bounded registry of issued notification/target pairs. A foreign
receiver validates the live process and forwards activation through the macOS
distributed notification center. Only the registered issuer handles the pair;
the receiver waits for its acknowledgement before activating that process.
Unknown pairs, changed targets, expired issuers and reused PIDs cannot select
another session. No terminal command or credentials cross this channel.

The UN delegate is installed before application launch completes. Notification
launch and responses received during startup suppress ordinary startup-window
presentation. Issuers resolve the current window, tab and workspace leaf from
stable target IDs, including moved panes, hidden and minimized windows. The
in-app center uses the same app-wide window lookup. Legacy numeric tab offsets
are ignored; old notifications without issuer metadata only resolve a live
local target. An already-running old executable cannot acquire this new routing
behavior from a rebuilt file on disk.

## Deduplication

Core watch hits now carry `task_id`, an opaque process-local correlation ID.
New engines, user input, command starts and unattached remote completions get
new identities. The field is copied through the normal session event queue;
it is not persisted or added to the remote wire protocol. Consumers must rebuild
against the extended `hb_watch_hit` structure.

macOS correlates within a leaf/task/event and a 30-second window before applying
host-only privacy text. OSC 9/777 copies with the same body merge regardless of
an optional application title. Recognized AI completion notifications merge
with rule/OSC 133 completion; explicit exit metadata wins. An upgrade preserves
the item ID, creation/read timestamps and read status, and does not issue a
second banner or sound. New commands, unrelated bodies, human requests, idle
inferences and actual session exits remain independent.

## Read state, bounds and dismissal

Each open panel owns a viewing token. Opening marks existing items read;
arrivals while any panel is open are read immediately. Closing, window focus
loss, hiding to the menu bar and disposal release the token. Expiry starts at
the first read and is not extended by rereading. Retain at most 200 read items
for 7 days, and at most 1000 total items, preferring to evict old read entries.
Mutations and a 60-second common-run-loop timer prune the in-memory store.
These limits do not remove macOS's independently managed notification history.

MainWindow checks the actual hit target before forwarding mouse-down events.
Clicks outside the panel and bell close it without restoring an old focus or
swallowing the original event; clicks on a higher overlay also count as outside.
No extra event monitor is retained. Escape, bell toggling and valid row jumps
keep their existing behavior.

## Validation and limits

- Core: watch 792 checks and session 10847 checks passed.
- macOS: 89 distinct tests across 22 related suites passed, using an isolated
  application host and temporary Vault data. A final routing-only run repeated
  15 tests after the app-wide in-app jump adjustment; the final set includes
  the added cross-window row activation case.
- Routing tests launch a second real process, verify issuer acknowledgement,
  reject stale/tampered payloads, and exercise the actual UN response handler
  through current windows and moved workspace panes.
- Real engine signals reproduce both Devin OSC orders plus OSC 133. Tests also
  cover new-task independence, read-state-preserving upgrades, privacy,
  retention boundaries, overflow, multiple viewers, native mouse dispatch and
  existing notification layout/row activation/overlay behavior.
- Internationalization checks passed. This is not a full repository test run.
  Actual clicks on macOS's own banner and LaunchServices choices among installed
  copies were not automated; issuer forwarding and the response-handler path
  were verified independently of that native UI.
