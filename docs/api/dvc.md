# Harbor RDP dynamic virtual channels v1

Use separate RDP dynamic channels named `HarborHelper` (1) and `HarborAgent` (2). Opening a channel grants no permission to export data, pair devices, change Windows settings or transfer files. Authorize each capability separately. Never carry input events on HarborAgent.

Each record starts with a 12-byte header. Bytes 0 through 3 are ASCII HDVC. Byte 4 is version 1, byte 5 the channel number, byte 6 the message type, byte 7 zero. Bytes 8 through 11 are the unsigned little-endian payload length, at most 65536. A stream may split or concatenate records arbitrarily. The transport removes WTS channel PDU headers before framing.

Windows sends HELLO (1). Mac accepts the version and channel with ACCEPT (2). ACK (3) confirms receipt of a validated record. These three records have empty payloads. HELLO and ACCEPT occur exactly once in their respective directions. Reject invalid framing, channel mismatch, unsupported versions and data before the handshake. Close on errors and discard all partial data and authorization state on disconnect. A fresh connection requires a new handshake.

Only HarborHelper accepts ALIASES (16), a nonempty `HarborRemoteApps/1` ASCII catalog. Only HarborAgent accepts the reserved PAIR (32) envelope. Its payload semantics and user confirmation require a separate pairing specification before use. Receipt alone never establishes pairing.

[dvc-v1.txt](dvc-v1.txt) contains hex records in HELLO, ACCEPT, data, ACK order for each channel. The three bytes `abc` test framing only. The vectors do not represent valid application data.
