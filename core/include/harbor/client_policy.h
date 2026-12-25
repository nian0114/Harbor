#ifndef HB_CLIENT_POLICY_H
#define HB_CLIENT_POLICY_H
#include "common.h"
#ifdef __cplusplus
extern "C" {
#endif

/* NULL root uses the registered data directory. Free the result with free(). */
hb_err hb_vault_db_path(const char *root, char **out);
typedef enum {
    HB_MIGRATION_RETAIN, HB_MIGRATION_WRITE, HB_MIGRATION_VERIFIED
} hb_migration_state;
/* Existing vault only. Call before writing, then with the destination readback.
 * Only VERIFIED allows the platform to retire the legacy copy. */
hb_err hb_vault_migration_check(const char *path, const uint8_t candidate[32],
    hb_err lookup, const uint8_t readback[32], hb_migration_state *state);

/* Transport supplies canonical host without brackets and effective port.
 * Location includes HTTP(S)/WS(S) security and origin checks. */
bool hb_client_host_allowed(const char *host, bool encrypted);
bool hb_client_redirect_allowed(const char *host, uint16_t port, bool encrypted,
    const char *target, uint16_t target_port, bool target_encrypted);
/* SHA-256 of DER SPKI. lookup must describe this data root, host and port.
 * NOT_FOUND requires create-only storage and a successful second check with
 * readback before sending any application data. Reset is explicit, external. */
hb_err hb_tls_pin_check(bool tls13_or_newer, bool chain_and_name_valid,
    const uint8_t peer[32], hb_err lookup, const uint8_t saved[32], bool *create);

typedef enum { HB_PUSH_CHANGED, HB_PUSH_REVOKED, HB_PUSH_SHARES } hb_push_kind;
typedef struct { hb_push_kind kind; int64_t seq; bool wipe; } hb_account_push;
hb_err hb_account_push_parse(const char *data, size_t len, hb_account_push *out);
typedef struct {
    const char *id, *owner_device, *meta;
    int64_t created, guest_expires;
} hb_share_listing;
/* Borrowed entries valid during callback only. Validate the entire response
 * before delivering any entry. */
typedef void (*hb_listing_cb)(void *ctx, const hb_share_listing *entry);
hb_err hb_share_list_parse(const char *data, size_t len, hb_listing_cb cb, void *ctx);
/* Zero-initialize per stream. Single owner. Cancel invalidates pending replies. */
typedef struct { uint64_t generation; unsigned retries; bool pending; } hb_client_request;
hb_err hb_request_begin(hb_client_request *r, uint64_t *ticket);
hb_err hb_request_finish(hb_client_request *r, uint64_t ticket, hb_err result);
void hb_request_cancel(hb_client_request *r);
unsigned hb_request_retry_seconds(hb_client_request *r);
/* Relative delay for GLib etc., -1 means no timer. */
struct hb_share_owner;
int64_t hb_share_owner_delay_ms(struct hb_share_owner *owner);
#ifdef __cplusplus
}
#endif
#endif
