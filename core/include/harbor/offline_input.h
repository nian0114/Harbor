#ifndef HB_OFFLINE_INPUT_H
#define HB_OFFLINE_INPUT_H

#include "session.h"

#ifdef __cplusplus
extern "C" {
#endif

#define HB_OFFLINE_INPUT_LIMIT (16 * 1024)
typedef struct hb_offline_input hb_offline_input;
/* Single UI-thread owner. Memory only; never writes to a session or broadcasts.
 * Call hb_core_init() first. Buffered bytes are locked and cleared on release. */
hb_offline_input *hb_offline_input_new(void);
void hb_offline_input_free(hb_offline_input *input);
void hb_offline_input_clear(hb_offline_input *input);
/* Bind to an opaque actual-route identity. A changed/missing identity discards
 * all bytes; false means allocation failed (the queue is cleared/unbound). */
bool hb_offline_input_bind(hb_offline_input *input, const char *identity);
bool hb_offline_input_append(hb_offline_input *input, const char *bytes, size_t len);
/* Nonempty raw/paste payloads cost len; key/unichar events cost eight bytes.
 * All payloads (including typed keys) stay in locked memory. Atomic on overflow. */
bool hb_offline_input_append_event(hb_offline_input *input, const hb_input_event *event);
size_t hb_offline_input_size(const hb_offline_input *input);
uint64_t hb_offline_input_revision(const hb_offline_input *input);
bool hb_offline_input_full(const hb_offline_input *input);
/* Matching locked copy without consumption, for fallible guarded enqueue.
 * Single owner must clear immediately on acceptance; preserve on rejection.
 * Caller releases the returned bytes with hb_secret_free. */
char *hb_offline_input_copy(const hb_offline_input *input, const char *identity,
                            uint64_t revision, size_t *len);
/* Consume once, only after explicit user approval. Identity and revision must
 * still match. Caller checks session/input context and owns the returned locked
 * bytes (hb_secret_free). A rejected/stale take leaves bytes untouched. */
char *hb_offline_input_take(hb_offline_input *input, const char *identity,
                            uint64_t revision, size_t *len);
/* Encode using the new session's VT modes and enqueue as one guarded batch.
 * Clears only after acceptance. Rejects stale route/queue/context with no loss.
 * Raw copy/take above refuse queues containing typed events. */
bool hb_offline_input_replay(hb_offline_input *input, const char *identity,
                              uint64_t revision, hb_session *session,
                              hb_input_snapshot expected);

#ifdef __cplusplus
}
#endif
#endif
