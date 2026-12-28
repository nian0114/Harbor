/* Windows filesystem boundary for the shared OpenSSH configuration parser.
 * Paths and returned environment values are UTF-8, independent of the ACP. */
#include "sshcfg_win.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

static wchar_t *wide(const char *text)
{
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    wchar_t *out = n ? malloc((size_t)n * sizeof(*out)) : NULL;
    if (!out) { errno = n ? ENOMEM : EINVAL; return NULL; }
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, out, n);
    return out;
}
static char *utf8(const wchar_t *text)
{
    int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, NULL, 0, NULL, NULL);
    char *out = n ? malloc((size_t)n) : NULL;
    if (out) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, out, n, NULL, NULL);
    return out;
}
static char *environment(const wchar_t *name)
{
    DWORD n = GetEnvironmentVariableW(name, NULL, 0);
    if (!n) return NULL;
    wchar_t *value = malloc((size_t)n * sizeof(*value));
    if (!value) return NULL;
    DWORD got = GetEnvironmentVariableW(name, value, n);
    char *out = got && got < n ? utf8(value) : NULL;
    free(value);
    return out;
}
char *hb_cfg_win_home(void)
{
    char *home = environment(L"USERPROFILE");
    if (!home) home = environment(L"HOME");
    if (home) for (char *p = home; *p; ++p) if (*p == '\\') *p = '/';
    return home;
}
char *hb_cfg_win_user(void) { return environment(L"USERNAME"); }

int hb_cfg_win_open(const char *path)
{
    wchar_t *p = wide(path);
    if (!p) return -1;
    /* Do not open a device or named pipe as a configuration file. */
    DWORD attributes = GetFileAttributesW(p);
    if (attributes == INVALID_FILE_ATTRIBUTES ||
        (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_DEVICE))) {
        free(p); errno = EINVAL; return -1;
    }
    int fd = _wopen(p, _O_RDONLY | _O_BINARY);
    free(p);
    return fd;
}
FILE *hb_cfg_win_fopen(const char *path)
{
    int fd = hb_cfg_win_open(path);
    if (fd < 0) return NULL;
    FILE *file = _fdopen(fd, "rb");
    if (!file) _close(fd);
    return file;
}

/* Iterative wildcard matching avoids exponential backtracking. Supports glob
 * ranges as well as OpenSSH's * and ?, without treating a backslash as escape:
 * on Windows it is a path separator. */
static int atom(const wchar_t **pattern, wchar_t value)
{
    const wchar_t *p = *pattern;
    if (*p == '?') { *pattern = p + 1; return 1; }
    if (*p == '[') {
        const wchar_t *end = wcschr(p + 1, ']');
        if (end) {
            int negate = p[1] == '!' || p[1] == '^', matched = 0;
            p += 1 + negate;
            wchar_t c = towlower(value);
            while (p < end) {
                wchar_t low = towlower(*p++), high = low;
                if (p + 1 < end && *p == '-') { high = towlower(p[1]); p += 2; }
                if (c >= low && c <= high) matched = 1;
            }
            *pattern = end + 1;
            return matched != negate;
        }
    }
    *pattern = p + 1;
    return towlower(*p) == towlower(value);
}
static int match(const wchar_t *pattern, const wchar_t *text)
{
    const wchar_t *star = NULL, *retry = NULL;
    while (*text) {
        if (*pattern == '*') { star = ++pattern; retry = text; continue; }
        const wchar_t *next = pattern;
        if (*pattern && atom(&next, *text)) { pattern = next; ++text; continue; }
        if (!star) return 0;
        pattern = star; text = ++retry;
    }
    while (*pattern == '*') ++pattern;
    return !*pattern;
}
int hb_cfg_win_match(const char *pattern, const char *text)
{
    wchar_t *p = wide(pattern), *t = wide(text);
    int result = p && t && match(p, t);
    free(p); free(t);
    return result;
}
typedef struct { char **paths; size_t count; } paths;
static hb_err append(paths *out, const wchar_t *path)
{
    if (out->count >= 4096) return HB_ERR_INVALID;
    char *p = utf8(path);
    if (!p) return HB_ERR_NOMEM;
    for (char *c = p; *c; ++c) if (*c == '\\') *c = '/';
    char **items = realloc(out->paths, (out->count + 1) * sizeof(*items));
    if (!items) { free(p); return HB_ERR_NOMEM; }
    out->paths = items; out->paths[out->count++] = p;
    return HB_OK;
}
static hb_err expand(const wchar_t *path, size_t offset, paths *out, unsigned depth)
{
    if (depth > 64) return HB_ERR_INVALID;
    const wchar_t *wild = wcspbrk(path + offset, L"*?[");
    if (!wild) {
        if (GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) {
            DWORD error = GetLastError();
            return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND ?
                HB_OK : HB_ERR_IO;
        }
        return append(out, path);
    }
    const wchar_t *start = wild, *end = wild;
    while (start > path && start[-1] != '/' && start[-1] != '\\') --start;
    while (*end && *end != '/' && *end != '\\') ++end;
    size_t prefix = (size_t)(start - path), length = (size_t)(end - start);
    wchar_t *search = calloc(prefix + 2, sizeof(*search));
    wchar_t *pattern = calloc(length + 1, sizeof(*pattern));
    if (!search || !pattern) { free(search); free(pattern); return HB_ERR_NOMEM; }
    wmemcpy(search, path, prefix); search[prefix] = '*';
    wmemcpy(pattern, start, length);
    WIN32_FIND_DATAW entry;
    HANDLE iterator = FindFirstFileW(search, &entry);
    free(search);
    if (iterator == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError(); free(pattern);
        return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND ?
            HB_OK : HB_ERR_IO;
    }
    hb_err result = HB_OK;
    do {
        if (!wcscmp(entry.cFileName, L".") || !wcscmp(entry.cFileName, L"..") ||
            (entry.cFileName[0] == '.' && pattern[0] != '.') ||
            !match(pattern, entry.cFileName)) continue;
        if (*end && !(entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        size_t n = prefix + wcslen(entry.cFileName) + wcslen(end) + 1;
        wchar_t *joined = malloc(n * sizeof(*joined));
        if (!joined) { result = HB_ERR_NOMEM; break; }
        wmemcpy(joined, path, prefix);
        wcscpy(joined + prefix, entry.cFileName);
        wcscat(joined, end);
        result = expand(joined, prefix + wcslen(entry.cFileName), out, depth + 1);
        free(joined);
        if (result != HB_OK) break;
    } while (FindNextFileW(iterator, &entry));
    if (result == HB_OK && GetLastError() != ERROR_NO_MORE_FILES) result = HB_ERR_IO;
    FindClose(iterator); free(pattern);
    return result;
}
static int compare(const void *a, const void *b)
{
    return strcmp(*(char * const *)a, *(char * const *)b);
}
hb_err hb_cfg_win_glob(const char *pattern, char ***names, size_t *count)
{
    *names = NULL; *count = 0;
    wchar_t *path = wide(pattern);
    if (!path) return HB_ERR_INVALID;
    paths result = {0};
    size_t offset = !wcsncmp(path, L"\\\\?\\", 4) ? 4 : 0;
    hb_err error = expand(path, offset, &result, 0);
    free(path);
    if (error != HB_OK) {
        for (size_t i = 0; i < result.count; ++i) free(result.paths[i]);
        free(result.paths); return error;
    }
    if (result.count > 1) qsort(result.paths, result.count, sizeof(char *), compare);
    *names = result.paths; *count = result.count;
    return HB_OK;
}
