#ifndef FREERDP_HARBOR_VIDEOTOOLBOX_H
#define FREERDP_HARBOR_VIDEOTOOLBOX_H
#include <freerdp/api.h>
#include <freerdp/codec/h264.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Tests an actual IDR decode, not merely the presence of Apple hardware.
 * A failed probe keeps AVC out of the connection's advertised capabilities. */
FREERDP_API BOOL freerdp_videotoolbox_available(void);
/* Count successful pictures and report the session's actual hardware property.
 * A zero count means no picture has been decoded, regardless of availability. */
FREERDP_API UINT64 freerdp_videotoolbox_frames(const H264_CONTEXT *context);
#ifdef __cplusplus
}
#endif
#endif
