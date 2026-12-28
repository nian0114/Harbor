/* Internal UTF-8 filesystem helpers. SQLite and the public core APIs use
 * UTF-8 on every platform; Windows filesystem calls require UTF-16. */
#ifndef HB_FSUTIL_H
#define HB_FSUTIL_H
#include <stdbool.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
#include <time.h>

/* Return the root length so mkdir_p can skip both drive and UNC roots.
 * A single separator or a drive without a separator is relative on Windows. */
static inline size_t hb__win_root_len(const char *p)
{
    if (!p) return 0;
    if (((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z')) &&
        p[1] == ':' && (p[2] == '\\' || p[2] == '/')) return 3;
    if (p[0] != '\\' || p[1] != '\\') return 0;
    const char *server = p + 2;
    const char *end = server + strcspn(server, "\\/");
    if (end == server || !*end) return 0;
    const char *share = end + 1;
    size_t n = strcspn(share, "\\/");
    return n ? (size_t)(share - p) + n : 0;
}

static inline bool hb__path_absolute(const char *p)
{
#ifdef _WIN32
    return hb__win_root_len(p) != 0;
#else
    return p && p[0] == '/';
#endif
}

#ifdef _WIN32
#include <windows.h>
#include <direct.h>

static inline int hb__mkdir(const char *path, int mode)
{
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *wide = length ? malloc((size_t)length * sizeof(*wide)) : NULL;
    (void)mode; /* Windows inherits the parent directory's DACL. */
    if (!wide) { errno = length ? ENOMEM : EINVAL; return -1; }
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length)) {
        free(wide); errno = EINVAL; return -1;
    }
    DWORD attributes = GetFileAttributesW(wide);
    if (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
        free(wide); return 0;
    }
    int result = _wmkdir(wide);
    free(wide);
    return result;
}

static inline int hb__localtime(const time_t *seconds, struct tm *result)
{
    return localtime_s(result, seconds) == 0 ? 0 : -1;
}
#else
#include <sys/types.h>
#include <sys/stat.h>
static inline int hb__mkdir(const char *path, int mode) { return mkdir(path, (mode_t)mode); }
static inline int hb__localtime(const time_t *seconds, struct tm *result)
{
    return localtime_r(seconds, result) ? 0 : -1;
}
#endif
#endif
