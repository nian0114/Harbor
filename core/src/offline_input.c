#include "harbor/offline_input.h"
#include <sodium.h>
#include <stdlib.h>
#include <string.h>

typedef struct { hb_input_event_kind kind; size_t offset, len; } input_record;
struct hb_offline_input {
    char *bytes, *identity;
    size_t len;
    uint64_t revision;
    bool full;
    input_record *records; /* offsets and kinds only; never payload/key values */
    size_t count, capacity;
};

hb_offline_input *hb_offline_input_new(void)
{
    hb_offline_input *q = calloc(1, sizeof *q);
    if (!q) return NULL;
    q->bytes = sodium_malloc(HB_OFFLINE_INPUT_LIMIT + 1);
    if (!q->bytes) { free(q); return NULL; }
    sodium_memzero(q->bytes, HB_OFFLINE_INPUT_LIMIT + 1);
    return q;
}
void hb_offline_input_clear(hb_offline_input *q)
{
    if (!q) return;
    sodium_memzero(q->bytes, HB_OFFLINE_INPUT_LIMIT + 1);
    q->len = 0; q->count = 0; q->full = false; q->revision++;
}
void hb_offline_input_free(hb_offline_input *q)
{
    if (!q) return;
    sodium_free(q->bytes); free(q->records); free(q->identity); free(q);
}
bool hb_offline_input_bind(hb_offline_input *q, const char *identity)
{
    if (!q) return false;
    if (identity && !*identity) identity = NULL;
    if ((!identity && !q->identity) ||
        (identity && q->identity && !strcmp(identity, q->identity))) return true;
    char *copy = identity ? strdup(identity) : NULL;
    hb_offline_input_clear(q);
    free(q->identity); q->identity = copy;
    return !identity || copy != NULL;
}
bool hb_offline_input_append(hb_offline_input *q, const char *bytes, size_t len)
{
    hb_input_event event = { .kind = HB_INPUT_EVENT_RAW, .bytes = bytes, .len = len };
    return hb_offline_input_append_event(q, &event);
}
bool hb_offline_input_append_event(hb_offline_input *q, const hb_input_event *e)
{
    if (!q || !q->identity || !e) return false;
    bool typed = e->kind == HB_INPUT_EVENT_KEY || e->kind == HB_INPUT_EVENT_UNICHAR;
    if (!typed && e->kind != HB_INPUT_EVENT_RAW && e->kind != HB_INPUT_EVENT_PASTE)
        return false;
    if (!typed && (!e->bytes || !e->len)) return false;
    if (typed && (e->mods & ~(HB_MOD_SHIFT | HB_MOD_ALT | HB_MOD_CTRL))) return false;
    if (e->kind == HB_INPUT_EVENT_KEY &&
        !((e->key >= HB_KEY_ENTER && e->key <= HB_KEY_PAGEDOWN) ||
          (e->key >= HB_KEY_F1 && e->key < HB_KEY_F1 + 12) ||
          (e->key >= HB_KEY_KP_0 && e->key < HB_KEY_KP_0 + 10))) return false;
    if (e->kind == HB_INPUT_EVENT_UNICHAR &&
        (e->unichar > 0x10ffff || (e->unichar >= 0xd800 && e->unichar <= 0xdfff)))
        return false;
    size_t len = typed ? 8 : e->len;
    if (len > HB_OFFLINE_INPUT_LIMIT - q->len) {
        q->full = true; q->revision++; return false;
    }
    bool merge = q->count && e->kind == HB_INPUT_EVENT_RAW &&
                 q->records[q->count - 1].kind == HB_INPUT_EVENT_RAW;
    if (!merge && q->count == q->capacity) {
        size_t capacity = q->capacity ? q->capacity * 2 : 16;
        input_record *records = realloc(q->records, capacity * sizeof *records);
        if (!records) return false;
        q->records = records; q->capacity = capacity;
    }
    if (typed) {
        uint32_t value = e->kind == HB_INPUT_EVENT_KEY ? (uint32_t)e->key : e->unichar;
        int32_t mods = e->mods;
        memcpy(q->bytes + q->len, &value, 4);
        memcpy(q->bytes + q->len + 4, &mods, 4);
    } else memcpy(q->bytes + q->len, e->bytes, len);
    /* Adjacent raw commits form one event; paste boundaries must remain. */
    if (merge)
        q->records[q->count - 1].len += len;
    else q->records[q->count++] = (input_record){ e->kind, q->len, len };
    q->len += len; q->bytes[q->len] = 0; q->revision++;
    return true;
}
size_t hb_offline_input_size(const hb_offline_input *q) { return q ? q->len : 0; }
uint64_t hb_offline_input_revision(const hb_offline_input *q) { return q ? q->revision : 0; }
bool hb_offline_input_full(const hb_offline_input *q) { return q && q->full; }
char *hb_offline_input_copy(const hb_offline_input *q, const char *identity,
                            uint64_t revision, size_t *len)
{
    if (len) *len = 0;
    if (!q || !q->len || !identity || !q->identity ||
        strcmp(q->identity, identity) || revision != q->revision) return NULL;
    for (size_t i = 0; i < q->count; i++)
        if (q->records[i].kind != HB_INPUT_EVENT_RAW) return NULL;
    char *copy = sodium_malloc(q->len + 1);
    if (!copy) return NULL;
    memcpy(copy, q->bytes, q->len + 1);
    if (len) *len = q->len;
    return copy;
}

bool hb_offline_input_replay(hb_offline_input *q, const char *identity,
                              uint64_t revision, hb_session *session,
                              hb_input_snapshot expected)
{
    if (!q || !q->len || !q->count || !identity || !q->identity ||
        strcmp(q->identity, identity) || revision != q->revision) return false;
    hb_input_event *events = sodium_allocarray(q->count, sizeof *events);
    if (!events) return false;
    memset(events, 0, q->count * sizeof *events);
    for (size_t i = 0; i < q->count; i++) {
        const input_record *r = &q->records[i];
        events[i].kind = r->kind;
        if (r->kind == HB_INPUT_EVENT_KEY || r->kind == HB_INPUT_EVENT_UNICHAR) {
            uint32_t value; int32_t mods;
            memcpy(&value, q->bytes + r->offset, 4);
            memcpy(&mods, q->bytes + r->offset + 4, 4);
            events[i].key = (hb_key)value; events[i].unichar = value;
            events[i].mods = mods;
        } else {
            events[i].bytes = q->bytes + r->offset;
            events[i].len = r->len;
        }
    }
    bool accepted = hb_session_write_events_guarded(session, expected, events, q->count);
    sodium_free(events);
    if (accepted) hb_offline_input_clear(q);
    return accepted;
}
char *hb_offline_input_take(hb_offline_input *q, const char *identity,
                            uint64_t revision, size_t *len)
{
    char *copy = hb_offline_input_copy(q, identity, revision, len);
    if (copy) hb_offline_input_clear(q);
    return copy;
}
