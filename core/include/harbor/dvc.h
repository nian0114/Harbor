#ifndef HB_DVC_H
#define HB_DVC_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum { HB_DVC_HELPER = 1, HB_DVC_AGENT = 2 };
enum {
    HB_DVC_HELLO = 1, HB_DVC_ACCEPT = 2, HB_DVC_ACK = 3,
    HB_DVC_ALIASES = 16, HB_DVC_CATALOG = 17, HB_DVC_PAIR = 32,
    HB_DVC_HEADER = 12, HB_DVC_MAX = 65536
};

static inline bool hb_dvc_valid(unsigned channel, unsigned kind, size_t size)
{
    if (channel != HB_DVC_HELPER && channel != HB_DVC_AGENT) return false;
    if (kind == HB_DVC_HELLO || kind == HB_DVC_ACCEPT || kind == HB_DVC_ACK)
        return size == 0;
    return size > 0 && size <= HB_DVC_MAX &&
        ((channel == HB_DVC_HELPER && (kind == HB_DVC_ALIASES || (kind == HB_DVC_CATALOG && size>8))) ||
         (channel == HB_DVC_AGENT && kind == HB_DVC_PAIR));
}

static inline bool hb_dvc_header(uint8_t *out, unsigned channel, unsigned kind, size_t size)
{
    if (!hb_dvc_valid(channel,kind,size)) return false;
    memcpy(out,"HDVC",4);
    out[4] = 1;
    out[5] = (uint8_t)channel;
    out[6] = (uint8_t)kind;
    out[7] = 0;
    for (unsigned i = 0; i < 4; ++i) out[8+i] = (uint8_t)(size >> (8*i));
    return true;
}

typedef bool (*hb_dvc_receive)(void *user, unsigned kind, const uint8_t *data, size_t size);

/* One zero-initialized reader per connection. Discard it on close. */
typedef struct {
    uint8_t frame[HB_DVC_HEADER + HB_DVC_MAX];
    size_t used, expected;
    bool ready, failed;
} hb_dvc_reader;

static inline bool hb_dvc_feed(hb_dvc_reader *r, unsigned channel, bool mac,
                               const uint8_t *data, size_t size, hb_dvc_receive receive, void *user)
{
    if (r->failed || !receive || (!data && size)) return false;
    while (size) {
        size_t n = (r->expected ? r->expected : (size_t)HB_DVC_HEADER) - r->used;
        if (n > size) n = size;
        memcpy(r->frame+r->used,data,n);
        r->used += n;
        data += n;
        size -= n;
        if (r->used < HB_DVC_HEADER) continue;
        unsigned kind = r->frame[6];
        if (!r->expected) {
            uint32_t length = 0;
            for (unsigned i = 0; i < 4; ++i) length |= (uint32_t)r->frame[8+i] << (8*i);
            if (memcmp(r->frame,"HDVC",4) || r->frame[4] != 1 || r->frame[5] != channel ||
                r->frame[7] || !hb_dvc_valid(channel,kind,length) ||
                (!r->ready && kind != (unsigned)(mac ? HB_DVC_HELLO : HB_DVC_ACCEPT)) ||
                (r->ready && (kind == HB_DVC_HELLO || kind == HB_DVC_ACCEPT))) {
                r->failed = true;
                return false;
            }
            r->expected = HB_DVC_HEADER+length;
        }
        if (r->used == r->expected) {
            if (!receive(user,kind,r->frame+HB_DVC_HEADER,r->expected-HB_DVC_HEADER)) {
                r->failed = true;
                return false;
            }
            r->ready = true;
            r->used = r->expected = 0;
        }
    }
    return true;
}
#endif
