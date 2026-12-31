#ifndef HB_PERSISTENT_H
#define HB_PERSISTENT_H
#include "common.h"
#ifdef __cplusplus
extern "C" {
#endif
#define HB_PERSIST_VERSION 1
#define HB_PERSIST_HEADER 28
#define HB_PERSIST_MAX_PAYLOAD (128U * 1024U)
#define HB_PERSIST_MAX_OUTPUT (64U * 1024U)
typedef enum { HB_PERSIST_ATTACH=0, HB_PERSIST_STOP, HB_PERSIST_UNINSTALL } hb_persist_operation;
typedef struct {
    hb_persist_operation operation;
    const char *id, *controller; /* independent allowlisted identities */
    const char *bundle_directory; /* trusted manifest/artifacts, NULL = preinstalled only */
    uint64_t cache_limit;        /* 0 = 512MiB */
    bool create, takeover;       /* never enable takeover on automatic reconnect */
    const char *expected_endpoint; /* optional 64 lowercase hex, verified hop chain; fail before remote commands */
    const char *device; /* optional opaque display alias */
    bool discover; /* interactive create only: persistent event 5, reply via prompt */
} hb_persist_opts;
struct hb_session;
/* Queue explicit remote termination. Ordinary hb_session_close only detaches. */
bool hb_session_persistent_stop(struct hb_session *session);

typedef struct {
    char type;
    uint32_t length;
    uint64_t offset, time_ms;
    const uint8_t *payload;
} hb_persist_frame;
/* A callback borrows payload only until it returns. Nonzero aborts decoding. */
typedef int (*hb_persist_frame_fn)(const hb_persist_frame *frame, void *ud);
typedef struct hb_persist_decoder hb_persist_decoder;
hb_persist_decoder *hb_persist_decoder_new(hb_persist_frame_fn callback, void *ud);
void hb_persist_decoder_free(hb_persist_decoder *decoder);
hb_err hb_persist_decoder_feed(hb_persist_decoder *decoder, const uint8_t *bytes, size_t length);
/* Caller frees encoded bytes. No input is sent or stored by this codec. */
hb_err hb_persist_encode(char type, uint64_t offset, uint64_t time_ms,
                         const void *payload, size_t length, uint8_t **out, size_t *out_length);
/* O/Z only. Caller frees the bounded decompressed output. */
hb_err hb_persist_output(const hb_persist_frame *frame, uint8_t **out, size_t *length);
bool hb_persist_valid_id(const char *id);
#ifdef __cplusplus
}
#endif
#endif
