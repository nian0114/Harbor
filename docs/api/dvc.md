# Harbor RDP dynamic virtual channels v1

Enable one delivery in the RDP menu or the launcher before Helper sends HELLO.
Core binds the channel to the current local reception ID and attaches that ID
to the catalog event. Cancellation and re-enabling issue distinct generations.
Older fragments cannot complete a new reception, and queued events from a
previous generation are ignored. The ID is local and adds no wire fields.

Version 2 catalogs contain 1 to 256 records. Each record has a stable lowercase SHA-256 hex `id`, UTF-8 display `name` (1 to 255 bytes) and `path` (up to 4096 bytes). The optional `alias` identifies a published program. Only this alias can be selected for launch. Without it the record requires a nonempty path. Optional `icon` is base64 PNG, at most 256 KiB decoded, single square image of 16 to 256 pixels per side. Reject malformed updates without replacing the previous list. Keep the first occurrence of an ID or case-insensitive alias.

HarborHelper message 17 carries a fragment of one `HarborRemoteApps/2 ` ASCII envelope containing a base64 JSON array. Each payload begins with total envelope size and byte offset as two little-endian uint32 values. The maximum envelope is 8 MiB. Send contiguous pieces of 65528 bytes, except for a possibly shorter final piece. Start at zero. Do not interleave catalogs. The client checks one-shot consent throughout and sends ACK only after the entire envelope has been accepted into its event queue. Disconnect discards incomplete data.

On Mac, enable one catalog delivery in the RDP menu for the current interactive connection. In Windows Helper, confirm sending the published aliases. The client ACK confirms that Core accepted the catalog envelope into the event queue. The UI independently checks the JSON and aliases before offering them in the RemoteApp favorites menu. Selecting an alias only fills the form. View-only mode and disconnect discard the list. The Helper channel does not require clipboard sharing. If delivery fails, clipboard export still requires a separate confirmation.

The macOS static FreeRDP build must include the Harbor DVC loader patch. Rebuild with `bash scripts/bootstrap-macos.sh` after updating that patch. The Agent listener currently supports the handshake only.

Use separate RDP dynamic channels named `HarborHelper` (1) and `HarborAgent` (2). Opening a channel grants no permission to export data, pair devices, change Windows settings or transfer files. Authorize each capability separately. Never carry input events on HarborAgent.

Each record starts with a 12-byte header. Bytes 0 through 3 are ASCII HDVC. Byte 4 is version 1, byte 5 the channel number, byte 6 the message type, byte 7 zero. Bytes 8 through 11 are the unsigned little-endian payload length, at most 65536. A stream may split or concatenate records arbitrarily. The transport removes WTS channel PDU headers before framing.

Windows sends HELLO (1). Mac accepts the version and channel with ACCEPT (2). ACK (3) confirms receipt of a validated record. These three records have empty payloads. HELLO and ACCEPT occur exactly once in their respective directions. Reject invalid framing, channel mismatch, unsupported versions and data before the handshake. Close on errors and discard all partial data and authorization state on disconnect. A fresh connection requires a new handshake.

Only HarborHelper accepts ALIASES (16), a nonempty `HarborRemoteApps/1` ASCII catalog. Only HarborAgent accepts PAIR (32).

## PAIR v1

The 88-byte payload contains version 1 and action (one byte each), Mac IPv4 and port in network order, a 16-byte random Mac nonce, then the Mac and Agent SHA-256 leaf certificate fingerprints (32 raw bytes each).

1. Mac explicitly enables one offer on an interactive RDP connection. Windows sends QUERY (1) with its fingerprint and all other fields after action zeroed. OFFER (2) returns the complete record and binds the channel. All further messages echo every field except action.
2. After user confirmation Windows sends CONFIRM (3). Mac replies WAIT (4). Windows sends POLL (5) to check for WAIT or GRANTED (6). Only approval of the exact pending record on Mac can grant access.
3. Windows can send STOP (7), echoed once. Revocation, view-only mode, disconnect, malformed data or a failed reply invalidate the bound record. A new attempt needs a fresh offer and nonce. A channel without authorization receives no pairing response and must time out.

GRANTED permits a separate mutually authenticated connection only while the grant remains current. Both peers must verify the certificate fingerprints. Window selection and sharing consent remain separate.

After GRANTED the Agent connects to the offered endpoint with QUIC v1, TLS 1.3 and ALPN `harbor-agent-v1`. Each side pins the SHA-256 fingerprint of the peer leaf certificate from PAIR. On client-initiated bidirectional stream 0 the Agent sends the 16 nonce bytes without framing. The Mac checks the current grant and echoes the exact bytes. The Agent requires the entire matching echo within five seconds. The control stream remains open. A mismatched echo, lost grant or connection failure ends the link. No input events travel on this channel.

[dvc-v1.txt](dvc-v1.txt) contains hex records in HELLO, ACCEPT, data, ACK order for each channel. The three bytes `abc` test framing only. The vectors do not represent valid application data.
