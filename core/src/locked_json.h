#ifndef HB_LOCKED_JSON_H
#define HB_LOCKED_JSON_H

#include "locked.h"
#include "cJSON.h"
#include <stddef.h>
#include <stdbool.h>

/* An arena owns the entire parse tree, including cJSON's transient copies.
 * Only run cJSON operations here. Never pass an arena node to ordinary Delete. */
typedef struct hb_json_block {
    struct hb_json_block *next;
    size_t used, capacity;
    max_align_t data[];
} hb_json_block;

typedef struct {
    hb_json_block *head;
    bool failed;
} hb_json_pool;

static _Thread_local hb_json_pool *hb_json_active;

static inline void hb_json_clear(hb_json_pool *pool)
{
    while (pool->head) {
        hb_json_block *b = pool->head;
        pool->head = b->next;
        sodium_free(b);
    }
}

static inline void *hb_json_alloc(size_t n)
{
    hb_json_pool *pool = hb_json_active;
    hb_json_block *b = pool->head;
    size_t align = _Alignof(max_align_t);
    if (n > SIZE_MAX - align - sizeof *b) goto fail;
    n = (n + align - 1) & ~(align - 1);
    if (!b || b->capacity - b->used < n) {
        size_t cap = n > 16384 ? n : 16384;
        b = hb_locked_alloc(sizeof *b + cap);
        if (!b) goto fail;
        *b = (hb_json_block){pool->head, 0, cap};
        pool->head = b;
    }
    void *result = (uint8_t *)b->data + b->used;
    b->used += n;
    return result;
fail:
    pool->failed = true;
    return NULL;
}

static inline void hb_json_defer_free(void *p) { (void)p; }

static inline void hb_json_begin(hb_json_pool *pool)
{
    cJSON_Hooks hooks = {hb_json_alloc, hb_json_defer_free};
    hb_json_active = pool;
    cJSON_InitHooks(&hooks);
}

static inline void hb_json_end(void)
{
    cJSON_InitHooks(NULL);
    hb_json_active = NULL;
}

#define HB_JSON_POOL(name) hb_json_pool name __attribute__((cleanup(hb_json_clear))) = {0}

#endif
