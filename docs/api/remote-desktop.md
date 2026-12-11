# Remote desktop display and forwarding

Host objects with `proto=rdp` or `proto=vnc` store these ordinary encrypted Vault fields. They use the existing host synchronization protocol; they are neither credentials nor a new plaintext side channel.

| Field | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `rd_resolution` | string | `auto` | `auto`, `1280x720`, `1440x900`, `1920x1080`, `2560x1440`, `custom` |
| `rd_custom_width` | integer | 1600 | 640–5120 |
| `rd_custom_height` | integer | 900 | 480–2880 |
| `rd_color_depth` | integer | 32 | 32, 24, 16, 8 |
| `rd_audio` | boolean | true | RDP playback enabled/disabled; retained but unsupported for standard VNC |
| `rd_toolbar_pinned` | boolean | true | Keep the fullscreen toolbar visible; false enables top-edge reveal and auto hide |
| `rd_clipboard` | string | `both` | `both`, `a2b` (local to remote), `b2a` (remote to local), `none` |

Missing fields preserve legacy compatibility through these defaults. Invalid synchronized fields fall back to safe defaults before creating a connection. A live session owns a copy: runtime changes do not modify the host unless the user explicitly saves defaults. Persistence failure leaves the current session configuration intact and reports failure. Fullscreen state is local presentation and is never synchronized. The toolbar pin preference is part of the saved host defaults; changing it in a session remains transient until Save defaults.

`hb_rd_opts.color_depth=0` preserves the legacy quality preset; explicit depth selects protocol negotiation. `hb_rd_set_clipboard_policy` revokes both worker transmissions and late server requests/responses, independently of UI polling. `hb_rd_set_audio` mutes native output immediately; `hb_rd_audio_bytes` counts PCM bytes accepted by the native output queue, which is diagnostic evidence rather than proof of audibility.

`hb_rd_opts.view_only` supplies the initial input gate; `hb_rd_set_view_only` changes it on the same connection, including connections initially created read-only. The caller releases held keys and mouse buttons before enabling the gate. Already queued releases retain their ordering; newly submitted keyboard, pointer and outgoing clipboard input is rejected. Read-only also blocks late outgoing clipboard requests without changing the configured direction policy. Incoming clipboard remains subject to its receive policy. Disabling read-only restores the configured send capability without a new authentication or connection.

RDP resolution changes require Display Control; VNC requires ExtendedDesktopSize. Unsupported/rejected requests leave the actual framebuffer unchanged and displayed at its true aspect ratio. The client requests a new size after a 150ms viewport debounce. Color-depth changes reconnect the desktop using the current session configuration; servers may negotiate their supported formats. RDP advertises GFX independently of the requested legacy bitmap depth, so 8/16/24-bit requests reach servers that support them. A trusted server rejecting low-depth graphics negotiation gets one new connection requesting 32-bit; authentication errors, TLS failures, certificate rejection, and cancellation do not trigger this fallback. The first connection's accepted certificate remains pinned for the retry. GFX surfaces (including GNOME Remote Desktop) remain 32-bit; the client cannot force these servers to transmit low-depth pixels. VNC 24/32 selections use 24 RGB bits in a 32-bit wire pixel, whereas 8/16 selections change the wire pixel format. The public framebuffer remains BGRX32 for all modes.

`HB_RD_EV_COLOR_DEPTH.code` reports the actual negotiated bit depth; `x` preserves the requested depth (`0` for a legacy preset). RDP emits it after capability negotiation and updates it to 32 if the server opens the GFX channel. VNC reports its selected RGB depth after connection. The macOS toolbar and color-depth menu show the actual result, including both actual and requested values when they differ. Negotiation never overwrites the saved preference.

The macOS SDK includes a decoder-only VideoToolbox backend for AVC420. Harbor advertises AVC only after a process-local probe successfully decodes an IDR through FreeRDP and validates its pixels. VideoToolbox hardware decoding is preferred independently of CPU GDI rendering; session creation can fall back to system software decoding. A failed probe leaves AVC disabled while retaining Progressive and other existing GFX capabilities. AVC444/AVC444v2 are not advertised by this integration. This does not add H.264 support to VNC.

`hb_rd_h264_frames` counts pictures actually decoded by this backend, not GFX messages, capabilities, or displayed FPS. `hb_rd_h264_hardware` reports the decoder session's actual hardware property for the most recently decoded picture and is meaningful only after the count becomes nonzero. The macOS DEBUG `rd` diagnostic exposes these as `h264Frames` and `h264Hardware`; neither is synchronized or saved as a host preference. Availability is cached for the process, so restart the app to retry after a system decoder-service failure.

On macOS, the RDPSND channel advertises only validated PCM mono/stereo, 8/16-bit formats (8–192kHz). Packet/fragment sizes and format indexes are bounded before native output. Muting stops new sample submission and sets output volume to zero. Stream shutdown disposes the queue. No local audio input is opened. Standard VNC audio is explicitly unavailable in this version.

Pop-out fullscreen reparents the existing canvas and controls into an independent native window; it does not create another remote connection or tunnel. Escape is reserved for returning to the original tab in that window. Returning, disconnecting, and closing a tab release remote key/button state and clean up the presentation window. Only the active session may exchange the system clipboard, subject to its direction policy.

### Connection progress events

`HB_RD_EV_STAGE.code` is a stable `hb_rd_stage`: `HB_RD_STAGE_TRANSPORT = 1`, `HB_RD_STAGE_HANDSHAKE = 2`, `HB_RD_STAGE_AUTHENTICATION = 3`. The text remains localized diagnostic output. Consumers must advance progress from these codes and `CONNECTED`/`PROMPT`/`ERROR`, never parse translated text or use a timer to claim network success. VNC emits handshake after its TCP connection; authentication is emitted from the actual password callback. RDP setup remains transport until a real authentication callback or final connection event.

The macOS toolbar groups Display (resolution/depth/defaults), Forwarding (protocol-specific audio/clipboard/input/files), View (embedded/detached/fullscreen) and the current presentation’s ending action. VNC hides audio and exposes only 32/16/8-bit UI choices; legacy Core callers requesting VNC 24-bit retain the 32-bit wire container behavior. Resolution presets are followed by a dedicated custom-size sheet and an explicit save-defaults action. Custom input is validated without changing live settings until Apply. Routine changes are silent; only a successful Vault save produces a success receipt. Full settings and advanced input commands remain available from the native Session menu and the connection failure page.

Fullscreen toolbar auto hide uses a 16px top reveal region and retains an already revealed bar while the pointer is within 66px of the top or over the bar. Menus and sheets keep it revealed. Hide delays are 260ms after leaving, 280ms after a menu/sheet closes and 320ms after unpinning while away. Hidden controls immediately stop receiving clicks/focus; a noninteractive snapshot supplies the 220ms slide and 180ms fade. The existing canvas, controls and reveal state survive metadata updates. Returning, detaching and closing cancel timers/monitors. Reduced motion preserves these state transitions without animation. Escape dismisses a menu before leaving fullscreen.


## Unattended connections

`hb_rd_opts.noninteractive` is an opt-in unattended connection gate. RDP accepts
only a matching saved certificate pin and saved credentials, and VNC never
publishes a password prompt in this mode. Unknown/changed certificates, missing
credentials or further RDP challenges fail the attempt without CERT/PROMPT waits.
See `session-restoration.md` for native credential/tunnel eligibility and retry UI.

## RDP physical pixels and HiDPI

`hb_rd_opts.desktop_scale_factor` accepts 100…500 percent and
`device_scale_factor` accepts 100, 140 or 180 (MS-RDPEDISP device-scale values).
Zero or invalid initial factors retain the legacy 100-percent default. The
initial FreeRDP settings include these factors and consistent physical sizes.
`hb_rd_request_scaled_size(rd, width, height, desktop, device)` queues physical
pixel dimensions and explicit factors on the same worker. Invalid factors or
out-of-range dimensions are rejected; the legacy request-size API uses valid
initial factors or 100/100. VNC accepts only 100/100 and sends no RDP DPI fields.

Display Control stores the newest pending layout until its channel and server
capabilities are ready. Requests exceeding the advertised area retain local
GPU scaling. Channel callbacks and the input worker serialize display state;
no UI thread directly calls FreeRDP. A successful SendMonitorLayout queues a
request, not an acknowledgment that Windows applied it. Actual framebuffer
resize events remain the source of truth for the remote pixel dimensions.
The macOS display-menu header and tooltip show both actual and requested sizes
when a fixed/custom request differs from the current framebuffer. Before the
first framebuffer they explicitly label the request as waiting for the server.
Selecting a preset alone never changes the reported actual dimensions.

macOS auto resolution multiplies viewport points by the current window backing
factor and keeps requests within 5120×2880. Fixed/custom resolutions remain
literal remote pixel counts while DPI can change independently. Moving between
screens resends scale even when a fixed pixel size stays unchanged. Backing
callbacks are coalesced after view mounting, followed by the existing 150ms
network debounce. Retina 2× requests desktop scale 200 and device scale 180.
The display menu labels the scale as requested, since the protocol supplies no
reliable per-request acknowledgment of the applied Windows UI scale.

RDP Original size maps one framebuffer pixel to one backing pixel, retaining
physical framebuffer coordinates for pointer input. Fit mode continues to
scale in Metal/Core Animation. VNC keeps its existing logical framebuffer
presentation and negotiates dimensions only through ExtendedDesktopSize.
