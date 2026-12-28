#include "session_priv.h"
#include "harbor/ssh.h"
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <openssl/evp.h>
#include <sodium.h>

static char *b64_encode(const unsigned char *bin, size_t len, bool strip_pad)
{
    size_t cap = sodium_base64_ENCODED_LEN(len,
                                           sodium_base64_VARIANT_ORIGINAL);
    char *b64 = malloc(cap);
    size_t n;
    if (!b64)
        return NULL;
    sodium_bin2base64(b64, cap, bin, len, sodium_base64_VARIANT_ORIGINAL);
    if (strip_pad) {
        n = strlen(b64);
        while (n && b64[n - 1] == '=')
            b64[--n] = 0;
    }
    return b64;
}

char *hb_ssh_fingerprint_sha256(const unsigned char *key, size_t len)
{
    unsigned char d[32];
    char *b64, *out;
    unsigned int dl = 0;
    if (hb_core_init() != 0)
        return NULL;
    if (!EVP_Digest(key, len, d, &dl, EVP_sha256(), NULL) || dl != 32)
        return NULL;
    b64 = b64_encode(d, 32, true);
    if (!b64)
        return NULL;
    out = malloc(strlen(b64) + 8);
    if (out)
        sprintf(out, "SHA256:%s", b64);
    free(b64);
    return out;
}

/* ------------------------------ randomart ------------------------------ */

#define RA_X 17
#define RA_Y 9

static void ra_border(char *out, const char *title)
{
    /* "+--[title]--+"：标题在 17 字符内居中，多出的 '-' 放右边（OpenSSH 同款） */
    size_t tl = strlen(title);
    size_t pad = tl < RA_X ? RA_X - tl : 0;
    size_t left = pad / 2, right = pad - left, i;
    char *p = out;
    *p++ = '+';
    for (i = 0; i < left; i++)
        *p++ = '-';
    memcpy(p, title, tl);
    p += tl;
    for (i = 0; i < right; i++)
        *p++ = '-';
    *p++ = '+';
    *p++ = '\n';
    *p = 0;
}

char *hb_ssh_randomart(const char *keytype_label,
                       const unsigned char *sha256, size_t len)
{
    static const char aug[] = " .o+=*BOX@%&#/^";
    const int alen = (int)sizeof(aug) - 1;
    unsigned char field[RA_X][RA_Y];
    int x, y, i;
    char title[48], *out, *p;

    if (!sha256 || len == 0)
        return NULL;
    memset(field, 0, sizeof field);
    x = RA_X / 2;
    y = RA_Y / 2;
    for (i = 0; i < (int)len; i++) {
        int input = sha256[i];
        int bit;
        for (bit = 0; bit < 4; bit++) {
            x += (input & 0x1) ? 1 : -1;
            y += (input & 0x2) ? 1 : -1;
            if (x < 0) x = 0;
            if (x > RA_X - 1) x = RA_X - 1;
            if (y < 0) y = 0;
            if (y > RA_Y - 1) y = RA_Y - 1;
            /* S/E are separate markers, not entries in aug. */
            if (field[x][y] < alen - 1)
                field[x][y]++;
            input >>= 2;
        }
    }
    field[RA_X / 2][RA_Y / 2] = (unsigned char)alen;         /* S */
    field[x][y] = (unsigned char)(alen + 1);                /* E */

    snprintf(title, sizeof title, "[%.*s]", RA_X - 2, keytype_label ? keytype_label : "?");
    out = malloc((RA_X + 4) * (RA_Y + 2) + 8);
    if (!out)
        return NULL;
    p = out;
    ra_border(p, title);
    p += strlen(p);
    for (y = 0; y < RA_Y; y++) {
        *p++ = '|';
        for (x = 0; x < RA_X; x++) {
            int v = field[x][y];
            if (v == alen)
                *p++ = 'S';
            else if (v == alen + 1)
                *p++ = 'E';
            else
                *p++ = aug[v];
        }
        *p++ = '|';
        *p++ = '\n';
    }
    ra_border(p, "[SHA256]");
    return out;
}

/* ------------------------------ parse_target / err_name ------------------------------ */

hb_err hb_ssh_parse_target(const char *s, char **user, char **host, int *port)
{
    const char *at, *h;
    char *hp = NULL;
    long p = 0;
    char *endp;

    if (!s || !*s || !user || !host || !port)
        return HB_ERR_INVALID;
    *user = NULL;
    *host = NULL;
    *port = 0;

    at = strrchr(s, '@');
    h = s;
    if (at) {
        if (at == s || !at[1])
            return HB_ERR_INVALID;
        *user = hb__strndup(s, (size_t)(at - s));
        h = at + 1;
    }
    if (*h == '[') {
        const char *cb = strchr(h, ']');
        const char *rest;
        if (!cb)
            goto bad;
        hp = hb__strndup(h + 1, (size_t)(cb - h - 1));
        rest = cb + 1;
        if (*rest == ':') {
            p = strtol(rest + 1, &endp, 10);
            if (*endp || endp == rest + 1)
                goto bad;
        } else if (*rest)
            goto bad;
    } else {
        const char *c1 = strchr(h, ':');
        if (!c1) {
            hp = strdup(h);
        } else if (strchr(c1 + 1, ':')) {
            hp = strdup(h);   /* 裸 IPv6，无端口 */
        } else {
            hp = hb__strndup(h, (size_t)(c1 - h));
            p = strtol(c1 + 1, &endp, 10);
            if (*endp || endp == c1 + 1)
                goto bad;
        }
    }
    if (!hp || !*hp || p < 0 || p > 65535)
        goto bad;
    *host = hp;
    *port = (int)p;
    return HB_OK;
bad:
    free(hp);
    free(*user);
    *user = NULL;
    return HB_ERR_INVALID;
}

const char *hb_ssh_err_name(int code)
{
    switch (code) {
    case HB_SSH_ERR_RESOLVE:
    case HB_SSH_ERR_REFUSED:
    case HB_SSH_ERR_UNREACHABLE:      return "unreachable";
    case HB_SSH_ERR_TIMEOUT:          return "timeout";
    case HB_SSH_ERR_AUTH:             return "auth_failed";
    case HB_SSH_ERR_HOSTKEY_CHANGED:  return "hostkey_changed";
    case HB_SSH_ERR_HOSTKEY_REJECTED: return "hostkey_rejected";
    case HB_SSH_ERR_CANCELLED:        return "cancelled";
    case HB_SSH_ERR_FORWARD:          return "forward_failed";
    case HB_SSH_ERR_PERSISTENT:       return "persistent_failed";
    default:                          return "error";
    }
}

static void identity_field(crypto_hash_sha256_state *state, const char *value)
{
    size_t len = strlen(value);
    unsigned char prefix[8];
    uint64_t n = len;
    for (int i = 7; i >= 0; i--) { prefix[i] = n & 255; n >>= 8; }
    crypto_hash_sha256_update(state, prefix, sizeof prefix);
    crypto_hash_sha256_update(state, (const unsigned char *)value, len);
}

char *hb_ssh_input_identity(const hb_ssh_opts *opts)
{
    if (!opts || (opts->njumps && !opts->jumps)) return NULL;
    crypto_hash_sha256_state state;
    crypto_hash_sha256_init(&state);
    identity_field(&state, "Harbor SSH input route v1");
    for (size_t i = 0; ; i++) {
        const hb_ssh_hop *h = i < opts->njumps ? &opts->jumps[i] : &opts->target;
        if (!h->host || !*h->host || !h->user || !*h->user ||
            h->port < 0 || h->port > 65535) return NULL;
        char port[8];
        snprintf(port, sizeof port, "%d", h->port ? h->port : 22);
        identity_field(&state, h->host);
        identity_field(&state, port);
        identity_field(&state, h->user);
        if (i == opts->njumps) break;
    }
    unsigned char hash[crypto_hash_sha256_BYTES];
    crypto_hash_sha256_final(&state, hash);
    char *hex = malloc(sizeof hash * 2 + 1);
    if (hex) sodium_bin2hex(hex, sizeof hash * 2 + 1, hash, sizeof hash);
    return hex;
}
