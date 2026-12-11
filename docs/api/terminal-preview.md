# Terminal Markdown preview (FR-22)

`HB_SESS_EV_OSC133` preserves each shell marker's position in `text` as ASCII
`total_pushed:row:col`. The three fields are unsigned pushed-line count and
nonnegative decimal screen coordinates **at the marker**, before subsequent
bytes in the same transport read move the VT cursor. `mark` is A/B/C/D and
`code` retains the command exit code for D. This adds no output copying or
terminal mutation. Consumers extract bounded text from the existing VT and
must account for scrollback eviction; positions are not terminal snapshots.

macOS reads C…D only after a successful D. Without OSC integration, an explicit
Return supplies a start position and a recognized idle shell prompt enables a
conservative delayed check. Output with strong Markdown structure or a
read-only `cat`/`head`/`less`/`more`/`bat` Markdown path can offer a preview.
Ordinary commands do not reuse an earlier document's output. History-disabled
sessions can still provide an explicit Return hint without adding history.

`hb_sftp_read(session, path, limit)` reads a regular file into memory over the
ordinary authenticated SFTP channel. `limit` must be 1…262144 bytes; invalid
arguments return request ID zero. The normal `HB_SESS_EV_SFTP` DONE event owns
`data`/`data_len`; free with `hb_sftp_result_free`. A successful empty file has
length zero. Oversized/nonregular files or read failures return an error with
no partial document. Open handles are closed through the existing cancellation
and zombie cleanup path. No local temporary file or Shell command is used.
The file can change while being read; this is a bounded preview rather than an
atomic filesystem snapshot. Callers must not retain event-owned pointers.

An explicit SSH path opens a separate SFTP connection through `ConnCtl`, using
existing ProxyJump, known-host and credential gates. Before reading, its verified
host/port/user/host-key chain must equal that of the terminal which supplied the
path. A changed route cannot silently read a similarly named file from another
endpoint. Relative paths require the terminal's reported absolute CWD; an
unknown remote CWD is not guessed from a local directory.

macOS accepts UTF-8 documents up to 256 KiB. Content stays in memory, never enters
session-state metadata, and is rendered with AppKit. HTML/scripts and remote
images are inert. A rendered view is bounded to 1000 blocks and tables to 128
rows/12 columns, with an explicit Raw link hint for overflow; Raw preserves the
complete accepted source. Code-copy preserves the code's whitespace. The native
reader does not replace, feed, or reflow VT output. Cmd-click follows Markdown
file path hints using the reader, retaining normal selection and OSC8 web links.
