# Terminal recording, HBR version 1

Recording is explicitly opt-in. `hb_session_record_start(session,path,limit)`
creates a new file with mode 0600, refuses overwrite/symlinks, and returns whether
the request was queued. The worker sends `HB_SESS_EV_RECORDING`: 1 started,
0 saved/closed, 2 cancelled before file creation, -1 failed. `text` is the path;
`text2` carries an errno-style diagnostic. Stop is asynchronous. Session exit
flushes/closes the recording before emitting EXIT. Pending starts are cancelled
if the session ends before they can run.

Only output, grid changes and timing are recorded. Input is never captured;
terminal echo can still contain sensitive data. Files are not encrypted, added
to the Vault, synced or backed up automatically. The default file limit is 1GiB;
the API permits 1MiB–4GiB. Compression and disk writes use a separate thread with
an 8MiB queue. Queue exhaustion or a disk/quota error stops recording explicitly,
wakes the session for feedback and preserves complete frames. Sharing retains
its independent tap; recording cannot replace it.

## File format

HBR reuses the 28-byte HBPT protocol-1 header and bounded O/Z/R encoding from
[persistent sessions](persistent-sessions.md). Every file record's offset is its
absolute end offset. Time is monotonic milliseconds since recording start.
Records are ordered, with nondecreasing time:

| Type | Content |
|---|---|
| H | First record: JSON `format=harbor-recording`, `version=1`, rows, cols, `snapshot=true`, `input=false` |
| O / Z | Raw or compressed ANSI/UTF-8 output, bounded at 64KiB after decoding |
| R | uint32 rows, uint32 cols, network order |
| X | Last record: JSON `reason=recording_end`, `exit_code` (or -1 for a manually stopped recording) |

The initial visual snapshot includes the current screens, current pen/input
modes/cursor and up to 1,000 existing scrollback lines. It is a visual starting
point, not a serialization of libvterm's complete internal parser state. Starting
before launching a fullscreen program gives the most faithful complete stream;
recordings started in the middle of a partial control sequence or with unusual
pre-existing scrolling margins may need that program's next redraw to reproduce
its initial state fully. Earlier output/input cannot be reconstructed.

A crash/error can leave an intact prefix without X. Readers identify that as an
unfinished recording and may play the valid prefix with a visible notice. A
partial final record is ignored; malformed records, unbounded lengths, input
records, bad offsets/times/grids and invalid compressed payloads are rejected.

## macOS controls

Session menu and terminal Tab menu provide explicit start/stop, a consent sheet
and file selection. A persistent recording indicator offers Stop in the source
pane. File → Open recording playback creates a separate read-only Tab with
play/pause, 0.5×/1×/2×/4× speed, ±10s and a timeline. The recorded grid remains
intact with scrollable letterboxing in a narrow window.

The reader holds a stable fd and bounded frame index; it uses pread rather than
mapping a file that may still be written. Playback has no Session, PTY or SSH
transport, cannot broadcast and never invokes notification/clipboard handlers.
Seeks build a fresh VT on a background queue and swap it into the view on the
main thread. Generation checks cancel stale seeks/updates, and closing the Tab
unsets the external VT before releasing it.
