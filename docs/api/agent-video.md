# Harbor Agent video v1

This experimental local video path runs only when explicitly invoked. Normal RDP sessions keep their existing behavior. The sender never starts desktop capture. It accepts either a generated moving pattern or a caller-supplied opaque BGRA stream. The viewer opens a separate read-only window. There is no remote input, device pairing, authentication or encryption in this format. Keep it on local pipes or loopback.

## Stream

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

Build Harbor and run the benchmark on a Mac with Go 1.22 or later.

```sh
python3 scripts/build-macos-dev.py --build-dir .cache/prd-macos-audit
python3 scripts/benchmark-agent-video.py --app .cache/prd-macos-audit/Harbor.app --seconds 16 --fps 120
```

The runner connects two local processes over IPv4 loopback. It launches the Go sender with `-source pattern` and the Harbor executable with `agent-video --verify-pattern`. Every decoded image must contain its sequence number in the moving block. Verification occurs before GPU upload. The viewer counts increasing serials with positive, increasing Metal presentation timestamps. It excludes the first second from the rate and reports total submissions and presentations separately. Process success alone does not certify a frame rate. Check the display, visibility, duration and reported fps.

For caller-supplied images use `-source bgra` with consecutive 3,686,400-byte frames on stdin, and pass the sender's stdout to `Harbor agent-video` without pattern verification. The input producer controls pacing. Statistics from the sender go to stderr. This initial format uses raw pixels, so full-frame motion at 120 fps requires approximately 442 MB/s before transport overhead. The small moving-block test does not measure that workload.
