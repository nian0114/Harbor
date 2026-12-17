#ifndef HB_LOCKED_H
#define HB_LOCKED_H

#include <sodium.h>

/* sodium_malloc alone treats mlock as best effort. */
static inline void *hb_locked_alloc(size_t bytes)
{
    void *p = sodium_malloc(bytes);
    if (p && sodium_mlock(p, bytes) != 0) {
        sodium_free(p);
        return NULL;
    }
    return p;
}

static inline void hb_locked_release(uint8_t **p)
{
    if (*p) sodium_free(*p);
}

/* Clang/GCC run cleanup on early returns as well as normal scope exit. */
#define HB_LOCKED(name, bytes) \
    uint8_t *name __attribute__((cleanup(hb_locked_release))) = hb_locked_alloc(bytes)

#endif
