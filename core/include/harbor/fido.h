#ifndef HB_FIDO_H
#define HB_FIDO_H
#include "keys.h"
#ifdef __cplusplus
extern "C" {
#endif

typedef struct { char *path,*name; } hb_fido_device;
hb_err hb_fido_devices(hb_fido_device **out,size_t *count);
void hb_fido_devices_free(hb_fido_device *devices,size_t count);
/* Blocking USB/PCSC work: call on a worker. A device timeout is 25 seconds.
 * pin is borrowed, never retained; caller clears its secure editor afterwards.
 * error is an optional malloc string. No software-key fallback. */
hb_err hb_fido_generate(const char *path,const char *pin,const char *comment,
                         hb_key_info *out,char **error);
#ifdef __cplusplus
}
#endif
#endif
