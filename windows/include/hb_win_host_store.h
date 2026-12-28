#ifndef HB_WIN_HOST_STORE_H
#define HB_WIN_HOST_STORE_H
#include <harbor/vault.h>

typedef enum {
    HB_WIN_HOST_SAVED,
    HB_WIN_HOST_SAVE_FAILED,
    HB_WIN_HOST_PASSWORD_CLEAR_FAILED
} hb_win_host_save_result;

/* On PASSWORD_CLEAR_FAILED metadata is persisted: retain the object's ID for
 * retry. Keep-existing does not clear credentials on legacy ask records. */
hb_win_host_save_result hb_win_host_save(hb_vault *vault, hb_obj *host,
                                        bool explicitly_ask);
/* Metadata only: resolves exactly the requested live key; never reads secrets.
 * Caller owns *key on success. No fallback to a different identity. */
hb_err hb_win_host_key(hb_vault *vault, const char *id, hb_obj **key);
/* One window-local undo slot. Caller supplies monotonic milliseconds.
 * Successful deletion replaces the slot; failure leaves it untouched.
 * Restore retains a failed action until expiry, and never reopens a session. */
typedef struct {
    char id[37];
    uint64_t started_ms;
} hb_win_host_undo;
bool hb_win_host_undo_available(const hb_win_host_undo *undo, uint64_t now_ms);
hb_err hb_win_host_delete(hb_vault *vault, const char *id,
                          hb_win_host_undo *undo, uint64_t now_ms);
hb_err hb_win_host_restore(hb_vault *vault, hb_win_host_undo *undo, uint64_t now_ms);
/* Copies target and reads the explicit ordered jump IDs. No credentials.
 * On success caller owns count objects, released with hb_obj_list_free. */
hb_err hb_win_host_route(hb_vault *vault, const hb_obj *target,
                         hb_obj ***route, size_t *count);
#endif
