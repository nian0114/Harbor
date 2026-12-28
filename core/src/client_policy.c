#include "harbor/client_policy.h"
#include "harbor/platform.h"
#include "harbor/vault.h"
#include "cJSON.h"
#ifdef _WIN32
#include "net.h"
#else
#include <arpa/inet.h>
#endif
#include <sodium.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

hb_err hb_vault_db_path(const char *root, char **out)
{
    if (!out) return HB_ERR_INVALID;
    *out = NULL;
    if (!root) root = hb_platform_path("data");
    if (!root) return HB_ERR_UNSUPPORTED;
    if (!*root) return HB_ERR_INVALID;
    size_t n = strlen(root);
    while (n && root[n-1]=='/') --n;
    char *path = malloc(n + sizeof "/vault.db");
    if (!path) return HB_ERR_NOMEM;
    memcpy(path, root, n);
    memcpy(path+n, "/vault.db", sizeof "/vault.db");
    *out = path;
    return HB_OK;
}

hb_err hb_vault_migration_check(const char *path, const uint8_t candidate[32],
    hb_err lookup, const uint8_t readback[32], hb_migration_state *state)
{
    if (!state) return HB_ERR_INVALID;
    *state = HB_MIGRATION_RETAIN;
    if (!path || !candidate) return HB_ERR_INVALID;
    if (lookup != HB_OK && lookup != HB_ERR_NOT_FOUND) return lookup;
    if ((lookup == HB_OK) != (readback != NULL)) return HB_ERR_INVALID;
    if (readback && sodium_memcmp(candidate, readback, 32)) return HB_ERR_CRYPTO;
    hb_err e = hb_vault_verify_key(path, candidate);
    if (e == HB_OK) *state = readback ? HB_MIGRATION_VERIFIED : HB_MIGRATION_WRITE;
    return e;
}

bool hb_client_host_allowed(const char *host, bool encrypted)
{
    if (!host || !*host || strpbrk(host," /?#@\\\t\r\n")) return false;
    if (encrypted || !strcasecmp(host,"localhost") || !strcmp(host,"::1")) return true;
    struct in_addr addr;
    return inet_pton(AF_INET,host,&addr)==1 && (ntohl(addr.s_addr)>>24)==127;
}

bool hb_client_redirect_allowed(const char *host, uint16_t port, bool encrypted,
    const char *target, uint16_t target_port, bool target_encrypted)
{
    return port && port==target_port && encrypted==target_encrypted &&
           hb_client_host_allowed(host,encrypted) && target && !strcasecmp(host,target);
}

hb_err hb_tls_pin_check(bool tls13, bool trusted, const uint8_t peer[32],
                        hb_err lookup, const uint8_t saved[32], bool *create)
{
    if (!create) return HB_ERR_INVALID;
    *create = false;
    if (!tls13 || !trusted) return HB_ERR_CRYPTO;
    if (!peer) return HB_ERR_INVALID;
    if (lookup == HB_ERR_NOT_FOUND && !saved) *create = true;
    if (lookup != HB_OK) return lookup;
    if (!saved) return HB_ERR_INVALID;
    return sodium_memcmp(peer,saved,32) ? HB_ERR_CRYPTO : HB_OK;
}

static cJSON *message(const char *data, size_t len)
{
    if (!data || !len || len > 16*1024*1024 || memchr(data,0,len)) return NULL;
    /* cJSON exposes C strings. Reject escaped NUL before decoding. */
    for (size_t i=0; i+6<=len; ++i)
        if (!memcmp(data+i,"\\u0000",6)) return NULL;
    const char *end = NULL;
    cJSON *j = cJSON_ParseWithLengthOpts(data,len,&end,false);
    if (!j) return NULL;
    while (end<data+len && strchr(" \r\n\t",*end)) end++;
    if (end==data+len && cJSON_IsObject(j)) return j;
    cJSON_Delete(j);
    return NULL;
}

static cJSON *field(cJSON *j, const char *name)
{
    cJSON *found = NULL, *item;
    cJSON_ArrayForEach(item,j) {
        if (!item->string || strcmp(item->string,name)) continue;
        if (found) return NULL;
        found = item;
    }
    return found;
}

static bool integer(cJSON *v, int64_t *out)
{
    if (!cJSON_IsNumber(v) || !(v->valuedouble>=0 && v->valuedouble<=9007199254740991.0)) return false;
    *out = (int64_t)v->valuedouble;
    return (double)*out == v->valuedouble;
}

hb_err hb_account_push_parse(const char *data, size_t len, hb_account_push *out)
{
    if (!out) return HB_ERR_INVALID;
    *out = (hb_account_push){0};
    cJSON *j = message(data,len);
    const char *kind = cJSON_GetStringValue(field(j,"t"));
    hb_err e = HB_ERR_INVALID;
    if (kind && !strcmp(kind,"revoked")) {
        cJSON *wipe = field(j,"wipe");
        if (cJSON_IsBool(wipe)) {
            out->kind = HB_PUSH_REVOKED;
            out->wipe = cJSON_IsTrue(wipe);
            e = HB_OK;
        }
    } else if (kind && !strcmp(kind,"shares")) {
        out->kind = HB_PUSH_SHARES;
        e = HB_OK;
    } else if (kind && !strcmp(kind,"changed") && integer(field(j,"seq"),&out->seq)) {
        out->kind = HB_PUSH_CHANGED;
        e = HB_OK;
    }
    cJSON_Delete(j);
    return e;
}

static bool valid_id(const char *id)
{
    return id && *id && strlen(id)<=64 &&
        !id[strspn(id,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")];
}

hb_err hb_share_list_parse(const char *data, size_t len, hb_listing_cb cb, void *ctx)
{
    cJSON *j = message(data,len), *array = field(j,"shares"), *item;
    hb_err e = HB_ERR_INVALID;
    hb_share_listing *entries = NULL;
    if (!cJSON_IsArray(array)) goto done;
    size_t count = cJSON_GetArraySize(array);
    if (count && !(entries=calloc(count,sizeof *entries))) { e=HB_ERR_NOMEM; goto done; }
    size_t i=0;
    cJSON_ArrayForEach(item,array) {
        hb_share_listing *v = &entries[i++];
        v->id = cJSON_GetStringValue(field(item,"share_id"));
        v->owner_device = cJSON_GetStringValue(field(item,"owner_device"));
        v->meta = cJSON_GetStringValue(field(item,"meta"));
        if (!valid_id(v->id) || !valid_id(v->owner_device) || !v->meta ||
            !integer(field(item,"created"),&v->created) ||
            !integer(field(item,"guest_expires"),&v->guest_expires)) goto done;
        size_t n = strlen(v->meta), bytes;
        if (!n || n>87382) goto done;
        unsigned char *buf = malloc(n);
        if (!buf) { e=HB_ERR_NOMEM; goto done; }
        int rc = sodium_base642bin(buf,n,v->meta,n,NULL,&bytes,NULL,sodium_base64_VARIANT_URLSAFE_NO_PADDING);
        free(buf);
        if (rc || bytes<40 || bytes>65536) goto done;
    }
    if (cb) for (i=0; i<count; i++) cb(ctx,&entries[i]);
    e = HB_OK;
done:
    free(entries);
    cJSON_Delete(j);
    return e;
}

hb_err hb_request_begin(hb_client_request *r, uint64_t *ticket)
{
    if (!r || !ticket) return HB_ERR_INVALID;
    if (r->pending) return HB_ERR_EXISTS;
    r->pending = true;
    *ticket = ++r->generation;
    return HB_OK;
}

hb_err hb_request_finish(hb_client_request *r, uint64_t ticket, hb_err result)
{
    if (!r) return HB_ERR_INVALID;
    if (!r->pending || ticket != r->generation) return HB_ERR_CANCELLED;
    r->pending = false;
    if (result == HB_OK || result == HB_ERR_CANCELLED) r->retries = 0;
    return result;
}

void hb_request_cancel(hb_client_request *r)
{
    if (r) { r->pending = false; r->retries = 0; }
}

unsigned hb_request_retry_seconds(hb_client_request *r)
{
    static const unsigned seconds[] = {1,2,4,8,15,30};
    if (!r || r->pending) return 0;
    if (r->retries >= 5) return 30;
    return seconds[r->retries++];
}
