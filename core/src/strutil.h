#ifndef HB_STRUTIL_H
#define HB_STRUTIL_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Copy bounded strings even on CRTs without POSIX strndup. */
static inline char *hb__strndup(const char *s, size_t limit)
{
    if (!s) return NULL;
    size_t len = strnlen(s, limit);
    if (len == SIZE_MAX) return NULL;
    char *copy = malloc(len + 1);
    if (copy) {
        memcpy(copy, s, len);
        copy[len] = 0;
    }
    return copy;
}

#endif
