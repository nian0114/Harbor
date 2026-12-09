#ifndef HB_RECORDING_H
#define HB_RECORDING_H
#include "common.h"
#ifdef __cplusplus
extern "C" {
#endif
struct hb_session;
/* Explicit opt-in, output/grid only. Creates a new 0600 file; never overwrites.
 * limit 0 = 1GiB, supported 1MiB..4GiB. Completion/errors arrive through
 * HB_SESS_EV_RECORDING: code 1 started, 0 closed, 2 cancelled before creation, -1 failed; text=path. */
hb_err hb_session_record_start(struct hb_session *session,const char *path,uint64_t limit);
void hb_session_record_stop(struct hb_session *session);
bool hb_session_recording(struct hb_session *session);
#ifdef __cplusplus
}
#endif
#endif
