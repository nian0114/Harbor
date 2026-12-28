#include "hb_win_host_store.h"
#include <string.h>
#include <stdlib.h>

hb_win_host_save_result hb_win_host_save(hb_vault *vault, hb_obj *host,
                                        bool explicitly_ask)
{
    if (!vault || !host || strcmp(hb_obj_type(host), "host") || hb_obj_tombstone(host))
        return HB_WIN_HOST_SAVE_FAILED;
    const char *auth = hb_obj_get_str(host, "auth");
    if (explicitly_ask && (!auth || strcmp(auth, "ask")))
        return HB_WIN_HOST_SAVE_FAILED;
    if (hb_vault_put(vault, host) != HB_OK)
        return HB_WIN_HOST_SAVE_FAILED;
    if (explicitly_ask &&
        hb_vault_set_secret(vault, hb_obj_id(host), "password", NULL) != HB_OK)
        return HB_WIN_HOST_PASSWORD_CLEAR_FAILED;
    return HB_WIN_HOST_SAVED;
}

hb_err hb_win_host_key(hb_vault *vault, const char *id, hb_obj **key)
{
    if (!key) return HB_ERR_INVALID;
    *key = NULL;
    if (!vault || !id || !*id) return HB_ERR_INVALID;
    hb_obj *current = NULL;
    hb_err err = hb_vault_get(vault, id, &current);
    if (err != HB_OK) return err;
    if (hb_obj_tombstone(current) || strcmp(hb_obj_type(current), "key")) {
        hb_obj_free(current);
        return HB_ERR_NOT_FOUND;
    }
    *key = current;
    return HB_OK;
}

bool hb_win_host_undo_available(const hb_win_host_undo *undo, uint64_t now_ms)
{
    return undo && undo->id[0] && now_ms >= undo->started_ms &&
        now_ms - undo->started_ms < 9000;
}

hb_err hb_win_host_delete(hb_vault *vault, const char *id,
                          hb_win_host_undo *undo, uint64_t now_ms)
{
    if (!vault || !id || !undo) return HB_ERR_INVALID;
    hb_obj *host = NULL;
    hb_err err = hb_vault_get(vault, id, &host);
    if (err != HB_OK) return err;
    if (strcmp(hb_obj_type(host), "host") || hb_obj_tombstone(host)) {
        hb_obj_free(host); return HB_ERR_NOT_FOUND;
    }
    char stable_id[37];
    memcpy(stable_id, hb_obj_id(host), sizeof(stable_id));
    hb_obj_free(host);
    err = hb_vault_delete(vault, stable_id);
    if (err == HB_OK) {
        memcpy(undo->id, stable_id, sizeof(undo->id));
        undo->started_ms = now_ms;
    }
    return err;
}

hb_err hb_win_host_restore(hb_vault *vault, hb_win_host_undo *undo, uint64_t now_ms)
{
    if (!vault || !undo) return HB_ERR_INVALID;
    if (!hb_win_host_undo_available(undo, now_ms)) {
        undo->id[0] = 0;
        return HB_ERR_NOT_FOUND;
    }
    hb_obj *host = NULL;
    hb_err err = hb_vault_get(vault, undo->id, &host);
    if (err != HB_OK) return err;
    if (strcmp(hb_obj_type(host), "host")) {
        hb_obj_free(host); return HB_ERR_INVALID;
    }
    /* Another device may already have restored it. Preserve its latest fields. */
    bool deleted = hb_obj_tombstone(host);
    hb_obj_free(host);
    err = deleted ? hb_vault_undelete(vault, undo->id) : HB_OK;
    if (err == HB_OK) undo->id[0] = 0;
    return err;
}

/* host.jump is the complete outer-to-inner route, not a recursive graph. */
hb_err hb_win_host_route(hb_vault *vault, const hb_obj *target,
                         hb_obj ***route, size_t *count)
{
    if (!route || !count) return HB_ERR_INVALID;
    *route = NULL; *count = 0;
    if (!vault || !target) return HB_ERR_INVALID;
    const char **ids = NULL;
    size_t n = 0;
    hb_err err = hb_obj_get_strv_checked(target, "jump", 32, &ids, &n);
    if (err != HB_OK) return err;
    hb_obj **objects = calloc(n + 1, sizeof(*objects));
    if (!objects) { free(ids); return HB_ERR_NOMEM; }
    for (size_t i = 0; i <= n; ++i) {
        if (i == n) {
            objects[i] = hb_obj_copy(target);
            if (!objects[i]) { err = HB_ERR_NOMEM; break; }
        } else {
            if (!strcmp(ids[i], hb_obj_id(target))) { err = HB_ERR_INVALID; break; }
            for (size_t j = 0; j < i; ++j)
                if (!strcmp(ids[i], ids[j])) { err = HB_ERR_INVALID; break; }
            if (err != HB_OK) break;
            err = hb_vault_get(vault, ids[i], &objects[i]);
            if (err != HB_OK) break;
        }
        const char *proto = hb_obj_get_str(objects[i], "proto");
        const char *address = hb_obj_get_str(objects[i], "address");
        int64_t port = hb_obj_get_int(objects[i], "port", 22);
        if (hb_obj_tombstone(objects[i]) || strcmp(hb_obj_type(objects[i]), "host") ||
            (proto && strcmp(proto, "ssh")) || !address || !*address || port < 1 || port > 65535) {
            err = HB_ERR_INVALID; break;
        }
    }
    free(ids);
    if (err != HB_OK) { hb_obj_list_free(objects, n + 1); return err; }
    *route = objects; *count = n + 1;
    return HB_OK;
}
