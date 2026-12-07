# Native VideoToolbox decoder

`freerdp-3.32.2.patch` registers this decoder-only backend in the pinned FreeRDP
source. `scripts/bootstrap-macos.sh` applies it after extracting the verified
archive and copies these sources into the codec target. It builds both macOS
architectures, installs `WITH_VIDEOTOOLBOX` and the public diagnostic header,
and includes Apple's frameworks in the static pkg-config closure. A source
fingerprint invalidates old SDK stamps when this backend or patch changes.
The adapter uses the private H264 layout of exactly this FreeRDP version; an
upstream upgrade requires review and a new patch, not a blind version edit.

The backend accepts a single Annex B access unit per RDP AVC420 update, caches
SPS/PPS, rebuilds the session when they change, and decodes synchronously on the
protocol worker without temporal processing. No video encoding or AVC444
capability is added. NV12 output is copied into owned, aligned I420 planes for
FreeRDP's existing YUV/NEON conversion and rectangle validation. Coded macroblock
padding beyond the desktop's right/bottom edges is cropped; source row padding
is respected. The output snapshot remains valid until the next decode/reset.

Hardware is preferred independently of `SoftwareGdi` (which selects CPU RGB
rendering). If session creation fails, the backend attempts a software-only
VideoToolbox session. The actual hardware property is read from the created
session, not inferred from the requested mode or Apple Silicon availability.

Before Harbor advertises AVC420 it calls `freerdp_videotoolbox_available`, which
checks first-call output and all pixels of a known IDR through the actual
FreeRDP decoder and color conversion. The result is cached once per process;
probe failure leaves the existing Progressive pipeline available. The probe
alone does not mean a server selected AVC or that hardware was used for that
connection. Successful-picture counters and hardware status are collected
from real GFX surface commands and exposed through `hb_rd_h264_frames` and
`hb_rd_h264_hardware` (DEBUG `rd`: `h264Frames`, `h264Hardware`).

With a native SDK selected by pkg-config, run:

```sh
meson test -C BUILD rd-h264-input rd-h264-decode rd-h264-hardware rd-rdp --print-errorlogs
```

`rd-h264-input` covers packet framing and padded NV12 conversion without a
video decoder service. `rd-h264-decode` requires a working VideoToolbox service;
it checks immediate output, RGB colors, dirty-region isolation, repeated
parameter sets, reset and hardware preference/software mode. Exit 77 explicitly
means the real decoding checks were not completed. Hardware fallback must not
be reported as a successful hardware test; `rd-h264-hardware` requires a real
picture from a session whose hardware property is true, otherwise it skips.
The fixed probe clip was generated
from a solid-color source; its generation command is in `probe.h`.
