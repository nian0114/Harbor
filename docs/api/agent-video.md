# Harbor Agent video

## Paired window video

For paired window metrics, the receiver timestamps each complete picture
in the QUIC receive callback before reordering or waiting for decode.
Those waits count toward receive-to-presentation time. Arrival timestamps
can therefore be out of order when listed by frame serial.

Mac decodes in stream order and admits at most two pictures at a time,
including decoded pictures awaiting the main queue. Each admission starts
its own one-second deadline. Once a newer picture has decoded successfully,
the receiver may omit an older non-key picture from presentation. Keyframes
and idle refreshes are retained. All records count toward bitrate. Only
distinct presented source pictures contribute to FPS and latency.

When tearing down an established link, the Agent sends a best-effort QUIC
CONNECTION_CLOSE before closing UDP. The viewer can fall back on control
stream termination. Network loss or abrupt process exit still requires
the heartbeat timeout.

After 500 ms without a new picture the Agent requests one IDR using the last NV12 sample. At the initial bitrate with no pending pressure it may temporarily raise the target to 100, 60 or 30 Mbps for 120, 60 or 30 FPS respectively. Pressure can lower this target even while idle. Explicit IDR requests use the normal adaptive target and may repeat the same picture again, including while idle. These refreshes use flags 5, the preceding HAV2 sequence, capture timestamp and dimensions. QUIC stream ordinals still advance for every record. Mac includes refresh bytes in throughput but excludes these presentations from FPS, delay and pressure samples. The local benchmark keeps its single-refresh rule.

Mac sends pressure bytes 0x10 through 0x13 on stream 0 after presentation. Bit 0 indicates increased transit delay and bit 1 indicates presentation backlog. The sender also counts queue drops as pressure. Adjust at most once per 500 ms. Reduce to 75% on pressure, down to tier/6 Mbps. After three quiet reports increase by 2 Mbps per report up to the initial tier/2 Mbps. If Media Foundation rejects changing the mean bitrate, retain the last accepted setting and indicate fixed bitrate on Windows.

When successive sampled capture timestamps are at least 500 ms apart, Mac
starts a fresh pressure window and keeps the transit baseline. If capture
time is unavailable it uses encode time. Presentation gaps alone do not
clear congestion evidence.

A self-contained IDR with a new encoded size immediately replaces all unsent pictures, even if the queue is below capacity and younger than 50 ms. The sender preserves the original stall deadline and recomputes the sequence and resize flag against the last picture submitted to QUIC. Frames discarded for a size change count toward total discards but do not trigger congestion feedback. Already submitted streams remain intact.

When a fourth picture arrives before the three queued pictures have been submitted, the Agent keeps the newest self-contained IDR among pictures two through four and all its dependents. It drops the older prefix and recalculates sequence, refresh and resize fields relative to the last submitted picture. If no such IDR exists, the Agent discards the unsent queue and waits for a self-contained IDR. It requests a keyframe at most every 250 ms, suppressing requests while the IDR is queued. The IDR must reach QUIC within one second of enqueueing the oldest unsent picture in the discarded chain. The first overflow and subsequent replacements preserve that deadline. A missed deadline or failed submission ends sharing. Already submitted streams remain intact. Resume from the next transport sequence and compute the resize flag relative to the last submitted size. Transport sequence numbers cannot measure source frame loss. Use the decoded probe marker.

Byte 0x03 requests the current encoder assessment. Replies on stream 0 follow request order. The 16-byte response contains 0x03, encoder and tier as in the heartbeat, a byte equal to 1 when sustained or 0 otherwise, and the first 12 bytes of SHA-256 over seven little-endian uint64 values (Windows build, update revision, DXGI vendor ID, device ID, subsystem ID, revision and driver version). An all-zero digest disables caching. Mac segregates results by host and RDP session type, invalidates mismatched environments and requires the reported encoder and tier to agree with the heartbeat. Cached results never grant sharing permission.

When no recovery is pending, the oldest unsent picture may wait for QUIC
capacity for less than one second. At the deadline the Agent ends sharing
even if the control stream is healthy. An empty queue has no picture deadline.
Each submitted QUIC picture stream has a separate one-second lifetime from
submission through acknowledgement. Control traffic cannot extend it.

Mac discards the prior sustained result as soon as a valid assessment changes encoder, tier or environment, even while the new trial is still running. An all-zero digest clears the stored result and permits only the current live assessment.

Mac associates assessments with the decoded pixel width and height observed when sending the heartbeat. It discards the assessment if the decoded dimensions change before the reply, even if they later return to the same values. This local cache key does not change the wire format. Entries without dimensions cannot qualify a sized stream. On resize, automatic mode retains the binding and shows native content until qualification and a fresh keyframe.

Mac sends `02 03 03 03` and reads four 16-byte replies. The sender snapshots
the encoder, tier, trial result, environment and encoded dimensions at 0x02.
The next three queries use that snapshot even across separate QUIC reads.
A new heartbeat replaces the snapshot. Queries beyond these three use live values.
The third query returns tag 0x04, encoder, tier, version 1, little-endian uint16
width and height, then eight zero bytes. For hardware 1080p120 the reply is
`04 01 78 01 80 07 38 04 00 00 00 00 00 00 00 00`. Mac skips the assessment
when this record disagrees with the heartbeat or decoded size. Earlier senders
return another 0x03 record instead. For these senders Mac checks encoder and
tier and relies on local size changes alone. Earlier receivers may still request
just the first two assessments.
The first assessment after each heartbeat keeps the original boolean byte.
On subsequent 0x03 assessments before the next heartbeat, byte 3 bit 0 retains
the sustained flag and bits 1 through 7 encode the most recent fallback cause.
Values 1, 2 and 3 indicate initialization failure, runtime encoder failure
and insufficient sustained throughput respectively. Value 4 indicates that
the capture rate was insufficient for the initial software encoding trial
and the Agent started a lower tier trial. Zero includes legacy
senders. Ignore unknown reasons and reasons from a different assessment
(compare the two replies after masking the reason). A fresh encoder selection
clears the cause. Only the base assessment enters the capability cache.

After the complete nonce echo, Mac may send byte 0x01 on stream 0 to request an IDR. The Agent coalesces outstanding requests before asking the active encoder for a keyframe. Unknown bytes end the link.

Mac sends 0x02 on stream 0 approximately every 400 ms with at most one probe outstanding. The 16-byte response contains 0x02, encoder (0 inactive, 1 hardware, 2 software), target FPS (0 inactive, otherwise 30, 60 or 120), five zero bytes and little-endian uint64 nanoseconds in the capture clock domain. Mac ends enhancement after one second without a reply. Each reply selects the lowest RTT among replies received over the last five seconds. Equal RTTs favor the latest reply. Encoder and tier always come from the newest reply. Its midpoint estimates the clock offset with half the round trip as uncertainty. Displayed P95 uses capture through actual presentation for distinct frames in the latest sampling interval. Bitrate counts HAV2 records without transport overhead.

After [PAIR and the stream 0 nonce exchange](dvc.md), the user separately selects and confirms one window. Each client unidirectional stream carries a 40-byte HAW1 window header followed by one HAV2 picture and ends with FIN. Stream ID `2 + 4 × (ordinal − 1)` uses a one-based transport ordinal that advances on every record. Only a new source picture advances the HAV2 sequence and capture timestamp. For example, a picture, two refreshes and the next picture use stream IDs 2, 6, 10 and 14 with HAV2 sequences 1, 1, 1 and 2. This profile implies the HAV2 preamble for H.264 NV12, maximum 1920 × 1080, nominal 60 Hz. Do not send a preamble on stream 0. The actual software encoder may run at 30 Hz. Timestamps are nanoseconds in the sender’s monotonic clock domain.

The header starts with ASCII HAW1 followed by little-endian session ID (32 bits), HWND (64), process ID (32), thread ID (32), process creation FILETIME (64), and consent generation (64). All fields must be nonzero and identical throughout one grant. Never infer a RAIL mapping from a title or numeric HWND alone. The 8 MiB picture limit excludes these 40 bytes.

Each record is at most 8 MiB including the header. A first picture or resize requires SPS, PPS and IDR. The sender queues up to three pictures and retains at most eight in-flight buffers until acknowledged. The Mac returns stream credit after decoding in order. An incomplete stream or a missing picture with later complete pictures waiting for one second terminates sharing. Idle windows do not trigger this check. Closing the viewer revokes pairing.

## Local benchmark

This experimental local video path runs only when explicitly invoked. Normal RDP sessions keep their existing behavior. The sender never starts desktop capture. It accepts either a generated moving pattern or a caller-supplied opaque BGRA stream. The viewer opens a separate read-only window. There is no remote input, device pairing, authentication or encryption in this format. Keep it on local pipes or loopback.

## QUIC loopback fixture

The standalone interoperability tests use TLS 1.3 and ALPN `harbor-test` on IPv4 loopback. The client validates localhost using the per-run server certificate. The server compares the SHA-256 digest of the client leaf DER with the expected test certificate. These identities expire with the fixture. No device is paired.

Both peers know the selected mode and reference file before the test starts. The client opens a bidirectional stream. For the connectivity check it sends `ping`. In ordered mode it writes the complete HAV2 file to that stream. In split mode it writes the 16-byte preamble to that stream and sends each frame header and payload on a fresh unidirectional stream terminated by FIN. The receiver verifies each record against the expected digest indexed by its sequence number, returning one stream credit after verification. The initial window is 32 streams. Paced playback buffers at most 32 out-of-order records before failing the run.

The receiver replies with `pong` only after verifying the entire expected input. This receipt covers byte integrity. The viewer reports decode and presentation independently. Production pairing, flow control and recovery messages remain unspecified for this test ALPN.

### Live reset trial

With `--reset --app PATH`, a live encoder sends a 16-byte HAV2 preamble on stream 0 and one picture on each client unidirectional stream. Sequence n uses stream ID 2 + 4 × (n − 1). After sending the header for picture 241, the sender resets that stream with application code 1. The receiver drops partial data. After a gap it waits up to two 120 Hz periods from the first later picture before releasing subsequent records. Late streams return credit without entering the decoder.

The decoder skips broken dependencies and sends a single byte 0x01 on the reverse direction of stream 0 to request IDR. The client forwards that request to the test encoder. The final pong marks delivery through sequence 720 including the intentional gap. Viewer JSON reports the final sequence as received, successful H.264 decodes as decodedPictures, and recovery presentation times in local monotonic seconds as recoveryPresentations.

### Live pressure trial

Live runs end with the sender writing an eight-byte little-endian final frame number on stream 0 after the encoder closes its output. This permits variable-length runs when the encoder changes tier. In `--adaptive` and `--motion` trials the reverse control stream also carries pressure bytes 0x10 through 0x13 as specified below. The client forwards these to the local VideoToolbox encoder. The test imposes a one-second payload rate limit starting two seconds after the first frame and counts HAV2 bytes by capture second. It does not shape system network traffic.

### Expiry experiment

With `--motion-expiry --cost-aware`, the loopback sender estimates the time
to transmit the last keyframe at the simulated bottleneck rate. While rate
limited, it defers a reference reset until queue age reaches that estimate
or 100 ms, whichever comes first, subject to the existing 25 ms minimum.
Disposable skip rules are unchanged. This experiment uses the known test
rate and does not set live Windows transport policy.

Only the live `--expiry` trial enables HAV2 flag 8. It represents an omitted non-reference H.264 picture with zero payload, unchanged dimensions and the next wire sequence. The viewer advances its wire cursor without counting a decoded picture. Ordinary HAV2 readers reject this flag. IDR, parameter sets and unknown NAL types remain protected. For ordinary slices, any nonzero nal_ref_idc makes the picture a reference.

The 120 Hz experiment measures delay above the minimum difference between local send and encoder completion timestamps. With a successor queued, a disposable picture may be omitted at 12.5 ms. A reference may trigger a reset at 25 ms. Another reference reset requires an IDR and a queue delay of at most one frame period.

## HAV1 stream

Use an ordered binary byte stream. Each record has a 20-byte header followed by one tightly packed update rectangle. All integers are unsigned little-endian. The canvas is fixed at 1280 × 720, top-left origin, BGRA8 with alpha 255.

| Offset | Bytes | Value |
| --- | --- | --- |
| 0 | 4 | ASCII `HAV1` |
| 4 | 8 | Sequence starting at 1, incremented by one per record |
| 12 | 2 | Left |
| 14 | 2 | Top |
| 16 | 2 | Width |
| 18 | 2 | Height |
| 20 | 4 × width × height | Top-first BGRA rows, no padding |

The first frame covers the entire canvas. Reject empty rectangles, out-of-bounds coordinates, missing records and incomplete payloads. EOF is valid between complete records. Restart with a full frame after an error. The encoder suppresses identical frames and rounds horizontal damage to 16-pixel groups. The viewer applies every patch to its CPU image, combining pending regions when the GPU is busy. No missing delta can be skipped to resume decoding.

## HAV2 raw stream

All integers are unsigned little-endian. The sender declares its format in a 16-byte stream preamble. A stdin viewer accepts or rejects the declaration before consuming any frames. Supported pairs are raw BGRA and H.264 NV12.

| Offset | Bytes | Stream preamble |
| --- | --- | --- |
| 0 | 4 | ASCII `HAV2` |
| 4 | 2 | Header length 16 |
| 6 | 1 | Codec 0 raw, 1 H.264, 2 reserved HEVC |
| 7 | 1 | Format 1 BGRA, 2 NV12 |
| 8 | 4 | Maximum width and height as two uint16 values, at most 1920 × 1080 |
| 12 | 2 | Target Hz in 1…240 |
| 14 | 2 | Reserved zero |

| Offset | Bytes | Frame header |
| --- | --- | --- |
| 0 | 4 | ASCII `HAV2` |
| 4 | 2 | Header length 48 |
| 6 | 2 | Flags 1 key, 2 size changed, 4 refresh. All other bits zero |
| 8 | 2 | Codec and format bytes matching the stream |
| 10 | 4 | Actual width and height as two uint16 values |
| 14 | 2 | Raw rectangle count 1…64 |
| 16 | 8 | Contiguous sequence from 1 |
| 24 | 8 | Capture time in nanoseconds from sender start |
| 32 | 8 | Encoding completion time on the same clock |
| 40 | 4 | Total payload bytes |
| 44 | 4 | Reserved zero |

Each rectangle has uint16 x, y, width and height followed immediately by tightly packed top-first BGRA. Apply in wire order. Total payload cannot exceed canvas bytes plus 8 bytes per rectangle. The first frame, refreshes and dimension changes require a key with exactly one full-canvas rectangle. Set the size flag only on an actual change after the first frame. Reject gaps, malformed records, reserved fields, overrun and trailing payload bytes. A raw stream with a missing dependency must restart with a fresh preamble and key. Do not subtract sender timestamps from local presentation timestamps without clock alignment.

The Go sender accepts `-version 2 -height 1080` or `-version 2 -height 720`. With `-source pattern`, optional `-resize-at N` changes between the two sizes on frame N (one-based). The marker's origin is (64,64). The viewer also accepts caller-supplied raw frames without marker verification.

## HAV2 H.264 fixture

For an idle image, a single refresh IDR (flags 5) may repeat the last source sequence without changing dimensions. Decode and present it without advancing the source count. The next changed image advances by one. Set `HARBOR_VIDEO_SCENE=static` on the test encoder to send one initial image and one refresh after 500 ms with maximum QP 12. Verify the two access units with `python3 scripts/test-agent-encoder.py --static`.

With both endpoints explicitly opting into `HARBOR_VIDEO_FEEDBACK=1` and `HARBOR_VIDEO_ADAPT=1`, an IDR may use the reserved uint32 at offset 44 to announce 120, 60 or 30 Hz, never above the current tier. Otherwise that field stays zero. Each interval is judged against the tier of its ending frame. The aggregate FPS still spans all tiers after warm-up.

In this mode the reverse channel also accepts bytes 0x10 through 0x13. A half-second presentation sample sets bit 0 when at least 10% of transit times exceed the minimum by 15 ms, bit 1 when at least 10% of receive-to-present times exceed 60 ms. This relative transit estimate assumes shared local clock rates. Two consecutive half-second windows below 95% of the target encoder input rate or with more than four pending frames trigger a lower tier and a new encoder session. Pressure reduces the configured average bitrate by a quarter within the tier limits. Three quiet samples allow gradual recovery.

On a local duplex TCP socket only, set `HARBOR_VIDEO_FEEDBACK=1` on both endpoints. The reverse direction carries one-byte commands. Byte 0x01 requests an IDR with fresh SPS/PPS at the next encode opportunity. After a sequence gap, invalid access unit or failed marker check, suppress dependent pictures until a valid IDR. A gap followed directly by a valid IDR needs no request. Coalesce requests for 250 ms while receiving dependent pictures. Reject backward serials, malformed framing and EOF during recovery. Sender and receiver use the same socket on stdout and stdin respectively.

Pipe the encoder's stdout into `Harbor agent-video`. Add `--verify-pattern` for test-only CPU inspection of the luma marker. Normal presentation uses IOSurface-backed VideoToolbox output and two Metal textures. The first frame and size changes require an IDR. The one-way pipe stops on missing dependencies.

The standalone VideoToolbox encoder uses codec 1 and format 2 in both headers. Rectangle count is zero. Each payload is one Annex B access unit (at most 16 MiB) with four-byte start codes. Each key has SPS and PPS followed by an IDR picture. Video is progressive High Profile 8-bit limited-range BT.709 4:2:0 with no B slices. At 30, 60 and 120 Hz the levels are 4.1, 4.2 and 5.1 respectively.

The Mac receiver also accepts BT.709 full-range pictures when the SPS explicitly sets `video_full_range_flag`. The default is limited range. A parameter set change on a keyframe updates the VideoToolbox output format. Metal uses the range of each decoded NV12 pixel buffer.

Run `python3 scripts/test-agent-encoder.py --fps 120 --seconds 60` on macOS. Use `--output PATH` to keep a new stream outside the repository. The fixture requires hardware compression. Its CLI takes output path (or `-` for stdout), FPS, seconds, average Mbps and one-based forced IDR index (zero disables the extra request). The validator checks the bitstream independently, including SPS cropping, VUI, slice types and the forced IDR.

On 2026-12-13, arm64 macOS produced 7200 frames in 60.005 seconds at 1080p120, including IDRs at 1 and 61 and every 1200 frames thereafter. The simple marker and moving block used 0.129 Mbps of compressed payload at a configured 40 Mbps target. Two-second runs at 30 and 60 Hz passed the same checks. This measures the encoder alone.

## Frame marker v1

For the Windows probe and HAV2 tests, reserve a 128 × 32 pixel area at the top left. HAV1 keeps its original moving 16-bit marker. Each v1 cell is 8 × 8 pixels in opaque BGRA with equal RGB values of 16 or 235. Scan 16 cells per row, top left first, least significant bit first in each byte.

The eight bytes are `96`, four little-endian bytes of the 32-bit source frame number, CRC-8 over those four bytes (polynomial 0x07, MSB first, initial and final XOR zero), then `5c 3a`. Decode the central 4 × 4 green samples of each cell. Accept means ≤80 as zero or ≥170 as one. Reject ambiguous cells, invalid sentinels and checksum mismatches. Verify the marker against the low 32 bits of the 64-bit source identity, keeping the full identity for statistics.

Reference bitmap for `0x12345678` (bytes `96 78 56 34 12 08 5c 3a`, one character per cell):

```text
0110100100011110
0110101000101100
0100100000010000
0011101001011100
```

## Local benchmark

For the macOS hardware H.264 loopback path run:

```sh
python3 scripts/test-agent-recovery.py --app .cache/prd-macos-audit/Harbor.app --scene all --rounds 3 --seconds 60 --json .cache/m2-scenes.json
```

The sender uses a moving block, scrolling hexadecimal text, a full-screen moving luma pattern and idle text. The viewer verifies markers. The JSON contains per-round unmet criteria and approximately one-second process RSS (KiB) and CPU (%) samples. These exclude external media services. Use `--scene drag --seconds 3600` for a separate sustained run. Inspect the time series for growth even when the per-round checks pass.

Build Harbor and run the benchmark on a Mac with Go 1.22 or later.

```sh
python3 scripts/build-macos-dev.py --build-dir .cache/prd-macos-audit
python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app --seconds 16 --fps 120
python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app --version 2 --height 1080 --scene all --rounds 3 --seconds 60 --json .cache/agent-m1.json
```

HAV2 scenes are `drag`, `scroll`, `static` and `motion`. The JSON array is updated after each round. Check `localUpdatePassed` and `unmet` for every drag and scroll run. These checks require the built-in 120 Hz display, low power off, visible window, 1080p120, at least 60 seconds, source and presentation rates ≥119.5 FPS and loss and long-interval ratios below 1%. Static sends one initial frame. Full-screen motion is a bandwidth comparison. HAV2 verifies the fixed v1 marker before submitting each update.

The runner connects two local processes over IPv4 loopback. It launches the Go sender with `-source pattern` and the Harbor executable with `agent-video --verify-pattern`. Every decoded image must contain its sequence number in the moving block. Verification occurs before GPU upload. The viewer counts increasing serials with positive, increasing Metal presentation timestamps. It excludes the first second from the rate and reports total submissions and presentations separately. Process success alone does not certify a frame rate. Check the display, visibility, duration and reported fps.

For caller-supplied images use `-source bgra` with consecutive 3,686,400-byte frames on stdin, and pass the sender's stdout to `Harbor agent-video` without pattern verification. The input producer controls pacing. Statistics from the sender go to stderr. This initial format uses raw pixels, so full-frame motion at 120 fps requires approximately 442 MB/s before transport overhead. The small moving-block test does not measure that workload.
