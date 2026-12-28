#include "hb_win_file.h"
#include "sftp_fs.h"
#include <errno.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>
#include <sodium.h>

struct hb_win_file_job {
    HANDLE thread;
    volatile LONG cancelled, finished;
    volatile LONG64 done;
    hb_win_file_op op;
    char *from, *to;
    hb_sftp_conflict conflict;
    hb_sftp_result result;
};

static wchar_t *wide(const char *text)
{
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    wchar_t *w = n ? malloc((size_t)n * sizeof(*w)) : NULL;
    if (w) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, w, n);
    return w;
}
static HANDLE inspect(const char *path, hb_win_file_stamp *stamp, BOOL lock)
{
    char *canonical = hb_sf_local_path(path);
    wchar_t *w = canonical ? wide(canonical) : NULL;
    free(canonical);
    HANDLE h = w ? CreateFileW(w, lock ? GENERIC_READ : FILE_READ_ATTRIBUTES, lock ? FILE_SHARE_READ :
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, NULL) : INVALID_HANDLE_VALUE;
    free(w);
    if (h == INVALID_HANDLE_VALUE) return h;
    BY_HANDLE_FILE_INFORMATION i;
    if (!GetFileInformationByHandle(h, &i) ||
        (i.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) {
        CloseHandle(h); return INVALID_HANDLE_VALUE;
    }
    *stamp = (hb_win_file_stamp){i.dwVolumeSerialNumber, i.nFileIndexHigh, i.nFileIndexLow,
        i.nFileSizeHigh, i.nFileSizeLow, i.ftLastWriteTime};
    return h;
}
BOOL hb_win_file_inspect(const char *path, hb_win_file_stamp *stamp)
{
    HANDLE h = inspect(path, stamp, FALSE);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    CloseHandle(h); return TRUE;
}
HANDLE hb_win_file_snapshot_lock(const char *path, hb_win_file_stamp *stamp)
{
    return inspect(path, stamp, TRUE);
}
BOOL hb_win_file_stamp_equal(const hb_win_file_stamp *a, const hb_win_file_stamp *b)
{
    return a->volume == b->volume && a->index_high == b->index_high && a->index_low == b->index_low &&
        a->size_high == b->size_high && a->size_low == b->size_low &&
        CompareFileTime(&a->modified, &b->modified) == 0;
}
char *hb_win_file_join(const char *directory, const char *name)
{
    size_t n = strlen(directory) + strlen(name) + 2;
    char *out = malloc(n);
    if (out) snprintf(out, n, "%s%s%s", directory,
        *directory && directory[strlen(directory)-1] == '/' ? "" : "/", name);
    return out;
}
static BOOL cancelled(hb_win_file_job *j)
{
    return InterlockedCompareExchange(&j->cancelled, 0, 0) != 0;
}
static int remove_tree(hb_win_file_job *j, const char *path, int depth)
{
    hb_sf_stat st;
    if (cancelled(j)) { errno = ECANCELED; return -1; }
    if (depth > 128 || hb_sf_lstat(path, &st) < 0 || st.link) { errno = EACCES; return -1; }
    if (!st.directory) return hb_sf_unlink(path);
    hb_sf_dir *dir = hb_sf_opendir(path);
    if (!dir) return -1;
    int next = 0, rc = 0; char *name;
    while ((next = hb_sf_readdir(dir, &name)) > 0) {
        if (strcmp(name, ".") && strcmp(name, "..")) {
            char *child = hb_win_file_join(path, name);
            rc = child ? remove_tree(j, child, depth + 1) : -1;
            free(child);
        }
        free(name);
        if (rc < 0) break;
    }
    hb_sf_closedir(dir);
    if (rc < 0 || next < 0) return -1;
    wchar_t *w = wide(path);
    BOOL ok = w && RemoveDirectoryW(w);
    free(w);
    if (!ok) errno = EACCES;
    return ok ? 0 : -1;
}
static int list(hb_win_file_job *j)
{
    hb_sf_dir *dir = hb_sf_opendir(j->from);
    if (!dir) return -1;
    int next = 0, rc = 0; char *name;
    while (!cancelled(j) && (next = hb_sf_readdir(dir, &name)) > 0) {
        if (!strcmp(name, ".") || !strcmp(name, "..")) { free(name); continue; }
        char *path = hb_win_file_join(j->from, name);
        hb_sf_stat st;
        if (!path) { free(name); rc = -1; break; }
        if (hb_sf_lstat(path, &st) < 0) { free(path); free(name); rc = -1; break; }
        hb_sftp_entry *entries = realloc(j->result.entries, (j->result.n + 1) * sizeof(*entries));
        if (!entries) { free(path); free(name); rc = -1; break; }
        j->result.entries = entries;
        hb_sftp_entry *e = &entries[j->result.n++];
        *e = (hb_sftp_entry){.name=name, .size=st.size, .mtime=st.mtime,
            .mode=st.mode, .is_dir=st.directory, .is_link=st.link};
        wchar_t *w = wide(path);
        DWORD a = w ? GetFileAttributesW(w) : INVALID_FILE_ATTRIBUTES;
        if (a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_HIDDEN)) e->mode |= 0x80000000u;
        free(w); free(path);
    }
    hb_sf_closedir(dir);
    return rc < 0 || next < 0 ? -1 : 0;
}
static int copy_tree(hb_win_file_job *j, const char *from, const char *to, int depth)
{
    hb_sf_stat st, dst;
    if (cancelled(j)) { errno = ECANCELED; return -1; }
    if (depth > 128 || hb_sf_lstat(from, &st) < 0 || st.link) { errno = EACCES; return -1; }
    if (st.directory) {
        if (hb_sf_mkdir(to, st.mode) < 0 && errno != EEXIST) return -1;
        if (hb_sf_lstat(to, &dst) < 0 || !dst.directory || dst.link) { errno = EACCES; return -1; }
        hb_sf_dir *dir = hb_sf_opendir(from);
        if (!dir) return -1;
        int next = 0, rc = 0; char *name;
        while ((next = hb_sf_readdir(dir, &name)) > 0) {
            if (strcmp(name, ".") && strcmp(name, "..")) {
                char *a = hb_win_file_join(from, name), *b = hb_win_file_join(to, name);
                rc = a && b ? copy_tree(j, a, b, depth + 1) : -1;
                free(a); free(b);
            }
            free(name);
            if (rc < 0) break;
        }
        hb_sf_closedir(dir);
        return rc < 0 || next < 0 ? -1 : 0;
    }
    char *target = _strdup(to);
    if (!target) return -1;
    if (hb_sf_lstat(target, &dst) == 0) {
        if (j->conflict == HB_SFTP_SKIP) {
            j->result.skipped = true; free(target); return 0;
        }
        if (j->conflict == HB_SFTP_RENAME) {
            free(target); target = malloc(strlen(to) + 32);
            if (!target) return -1;
            const char *base = strrchr(to, '/'); base = base ? base + 1 : to;
            const char *dot = strrchr(base, '.');
            if (dot == base) dot = NULL;
            size_t stem = dot ? (size_t)(dot - to) : strlen(to);
            unsigned n;
            for (n = 1; n < 10000; ++n) {
                snprintf(target, strlen(to) + 32, "%.*s (%u)%s", (int)stem, to, n, dot ? dot : "");
                if (hb_sf_lstat(target, &dst) < 0 && errno == ENOENT) break;
            }
            if (n == 10000) { free(target); errno = EEXIST; return -1; }
        } else if (dst.link || dst.directory) { free(target); errno = EACCES; return -1; }
    } else if (errno != ENOENT) { free(target); return -1; }
    FILE *input = hb_sf_fopen(from, 0);
    if (!input) { free(target); return -1; }
    char *part = NULL;
    int fd = hb_sf_part(target, &part, st.mode), rc = fd < 0 ? -1 : 0;
    unsigned char buffer[65536];
    while (rc == 0 && !cancelled(j)) {
        size_t n = fread(buffer, 1, sizeof(buffer), input);
        if (!n) { if (ferror(input)) rc = -1; break; }
        size_t offset = 0;
        while (offset < n) {
            int wrote = _write(fd, buffer + offset, (unsigned)(n - offset));
            if (wrote <= 0) { rc = -1; break; }
            offset += (size_t)wrote;
        }
        InterlockedAdd64(&j->done, (LONG64)offset);
    }
    fclose(input);
    if (cancelled(j)) rc = -1;
    if (rc == 0) rc = hb_sf_flush(fd, st.mtime, st.mtime);
    if (fd >= 0 && _close(fd) < 0) rc = -1;
    if (rc == 0) rc = hb_sf_rename(part, target, -1);
    if (part) { if (rc < 0) hb_sf_unlink(part); free(part); }
    if (rc == 0) {
        free(j->result.path); j->result.path = _strdup(target);
    }
    free(target);
    return rc;
}
static DWORD WINAPI execute(void *data)
{
    hb_win_file_job *j = data;
    int rc = -1;
    switch (j->op) {
    case HB_FILE_LIST: rc = list(j); break;
    case HB_FILE_MKDIR: rc = hb_sf_mkdir(j->from, 0755); break;
    case HB_FILE_REMOVE: rc = remove_tree(j, j->from, 0); break;
    case HB_FILE_RENAME: {
        /* Native rename without replacement, after validating ancestors. */
        hb_sf_stat st;
        char *parent = _strdup(j->to);
        char *slash = parent ? strrchr(parent, '/') : NULL;
        if (slash) *slash = 0;
        hb_sf_dir *dir = slash ? hb_sf_opendir(parent) : NULL;
        wchar_t *a = wide(j->from), *b = wide(j->to);
        if (dir && hb_sf_lstat(j->from, &st) == 0 && !st.link && a && b)
            rc = MoveFileExW(a, b, MOVEFILE_WRITE_THROUGH) ? 0 : -1;
        if (dir) hb_sf_closedir(dir);
        free(parent); free(a); free(b);
        if (rc < 0) errno = EACCES;
        break;
    }
    case HB_FILE_COPY: {
        char *a = hb_sf_local_path(j->from), *b = hb_sf_local_path(j->to);
        size_t n = a ? strlen(a) : 0;
        if (a && b && !(_strnicmp(a, b, n) == 0 && (!b[n] || b[n] == '/')))
            rc = copy_tree(j, a, b, 0);
        else errno = EINVAL;
        free(a); free(b);
        break;
    }
    }
    j->result.status = cancelled(j) ? HB_SFTP_ERR_CANCELLED : rc < 0 ? HB_SFTP_ERR_LOCAL : HB_SFTP_OK;
    if (rc < 0 && !cancelled(j)) j->result.message = _strdup(strerror(errno));
    j->result.done = (uint64_t)InterlockedCompareExchange64(&j->done, 0, 0);
    InterlockedExchange(&j->finished, 1);
    return 0;
}
hb_win_file_job *hb_win_file_start(hb_win_file_op op, const char *from, const char *to, hb_sftp_conflict conflict)
{
    if (!from || !*from || ((op == HB_FILE_COPY || op == HB_FILE_RENAME) && (!to || !*to))) return NULL;
    hb_win_file_job *j = calloc(1, sizeof(*j));
    if (!j) return NULL;
    j->op = op; j->conflict = conflict;
    j->from = _strdup(from); j->to = to ? _strdup(to) : NULL;
    if (!j->from || (to && !j->to)) { hb_win_file_free(j); return NULL; }
    j->thread = CreateThread(NULL, 0, execute, j, 0, NULL);
    if (!j->thread) { hb_win_file_free(j); return NULL; }
    return j;
}
BOOL hb_win_file_poll(hb_win_file_job *j, hb_sftp_result **result, uint64_t *done)
{
    if (done) *done = (uint64_t)InterlockedCompareExchange64(&j->done, 0, 0);
    if (!InterlockedCompareExchange(&j->finished, 0, 0)) return FALSE;
    *result = &j->result;
    return TRUE;
}
void hb_win_file_cancel(hb_win_file_job *j)
{
    if (j) InterlockedExchange(&j->cancelled, 1);
}
void hb_win_file_free(hb_win_file_job *j)
{
    if (!j) return;
    if (j->thread) { WaitForSingleObject(j->thread, INFINITE); CloseHandle(j->thread); }
    for (size_t i = 0; i < j->result.n; ++i) { free(j->result.entries[i].name); free(j->result.entries[i].link_target); }
    free(j->result.entries); free(j->result.message); free(j->result.path);
    free(j->from); free(j->to); free(j);
}
char *hb_win_file_temp(void)
{
    wchar_t base[32768], path[32768];
    DWORD n = GetTempPathW(32768, base);
    if (!n || n > 32700) return NULL;
    for (int i = 0; i < 32; ++i) {
        swprintf_s(path, 32768, L"%lsHarbor-transfer-%08lx-%08lx", base,
            (unsigned long)randombytes_random(), (unsigned long)randombytes_random());
        if (CreateDirectoryW(path, NULL)) {
            int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
            char *out = bytes ? malloc((size_t)bytes) : NULL;
            if (out) {
                WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, out, bytes, NULL, NULL);
                for (char *c = out; *c; ++c) if (*c == '\\') *c = '/';
            } else RemoveDirectoryW(path);
            return out;
        }
        if (GetLastError() != ERROR_ALREADY_EXISTS) break;
    }
    return NULL;
}
