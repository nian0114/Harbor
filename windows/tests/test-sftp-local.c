/* Native asynchronous local operations used by the dual-pane SFTP UI. */
#include "hb_win_file.h"
#include "sftp_fs.h"
#include <io.h>
#include <errno.h>
#include <sodium.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s (errno %d, win %lu)\n", __LINE__, #x, errno, GetLastError()); return 1; } } while (0)
static hb_sftp_result *wait_job(hb_win_file_job *job)
{
    hb_sftp_result *result = NULL;
    if (!job) return NULL;
    ULONGLONG until = GetTickCount64() + 10000;
    while (!hb_win_file_poll(job, &result, NULL) && GetTickCount64() < until) Sleep(1);
    return result;
}
static int run(hb_win_file_op op, const char *from, const char *to, hb_sftp_conflict policy, hb_sftp_status expected)
{
    hb_win_file_job *job = hb_win_file_start(op, from, to, policy);
    hb_sftp_result *r = wait_job(job);
    int ok = r && r->status == expected;
    if (!ok) fprintf(stderr, "operation %d: status %d expected %d (%s)\n", op, r ? (int)r->status : -1, expected, r && r->message ? r->message : "");
    if (!r) hb_win_file_cancel(job);
    hb_win_file_free(job);
    return ok;
}
static int put(const char *path, const char *bytes, size_t length)
{
    char *part = NULL;
    int fd = hb_sf_part(path, &part, 0644);
    if (fd < 0) return 0;
    int ok = _write(fd, bytes, (unsigned)length) == (int)length && hb_sf_flush(fd, 1700000000, 1700000000) == 0;
    if (_close(fd) < 0) ok = 0;
    if (ok) ok = hb_sf_rename(part, path, -1) == 0;
    if (!ok) hb_sf_unlink(part);
    free(part);
    return ok;
}
static int contents(const char *path, const char *data, size_t length)
{
    char bytes[256];
    FILE *f = hb_sf_fopen(path, 0);
    if (!f || length > sizeof(bytes)) { if (f) fclose(f); return 0; }
    int ok = fread(bytes, 1, sizeof(bytes), f) == length && !memcmp(bytes, data, length);
    fclose(f); return ok;
}
int main(void)
{
    CHECK(sodium_init() >= 0);
    wchar_t env[32768]; char root[65536];
    CHECK(GetEnvironmentVariableW(L"HARBOR_DATA_DIR", env, 32768));
    CHECK(WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, env, -1, root, sizeof(root), NULL, NULL));
    char *source = hb_win_file_join(root, "source"), *target = hb_win_file_join(root, "target");
    char *input = hb_win_file_join(source, "\xe4\xb8\xad\xe6\x96\x87.bin");
    char *output = hb_win_file_join(target, "\xe4\xb8\xad\xe6\x96\x87.bin");
    char *renamed = hb_win_file_join(target, "\xe4\xb8\xad\xe6\x96\x87 (1).bin");
    const char payload[] = "a\0b\r\n\x1a" "e\xcc\x81";
    CHECK(source && target && input && output && renamed);
    CHECK(run(HB_FILE_MKDIR, source, NULL, HB_SFTP_SKIP, HB_SFTP_OK));
    CHECK(run(HB_FILE_MKDIR, target, NULL, HB_SFTP_SKIP, HB_SFTP_OK));
    CHECK(put(input, payload, sizeof(payload)));
    CHECK(run(HB_FILE_COPY, source, target, HB_SFTP_OVERWRITE, HB_SFTP_OK));
    CHECK(contents(output, payload, sizeof(payload)));
    hb_win_file_stamp before, after;
    CHECK(hb_win_file_inspect(input, &before));
    CHECK(hb_win_file_inspect(input, &after) && hb_win_file_stamp_equal(&before, &after));
    CHECK(!hb_win_file_inspect(source, &after));
    HANDLE lock = hb_win_file_snapshot_lock(input, &after);
    CHECK(lock != INVALID_HANDLE_VALUE && hb_win_file_stamp_equal(&before, &after));
    /* A locked snapshot permits its background reader but refuses replacement
     * and writing; this prevents uploading a mixture of two editor saves. */
    CHECK(run(HB_FILE_COPY, input, output, HB_SFTP_OVERWRITE, HB_SFTP_OK));
    CHECK(!put(input, "edited", 6));
    CHECK(contents(input, payload, sizeof(payload)));
    CloseHandle(lock);
    CHECK(put(input, payload, sizeof(payload)));
    CHECK(hb_win_file_inspect(input, &after) && !hb_win_file_stamp_equal(&before, &after));
    /* The bytes, size and mtime are identical; replacement identity must still
     * detect an editor's atomic rename save. */
    wchar_t input_w[32768];
    CHECK(MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input, -1, input_w, 32768));
    HANDLE writer = CreateFileW(input_w, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    CHECK(writer != INVALID_HANDLE_VALUE);
    CHECK(hb_win_file_snapshot_lock(input, &after) == INVALID_HANDLE_VALUE);
    CloseHandle(writer);
    puts("Editing copies: atomic replacement detection, snapshot reader, writer/replacement refusal: OK");
    CHECK(put(input, "second", 6));
    CHECK(run(HB_FILE_COPY, input, output, HB_SFTP_SKIP, HB_SFTP_OK));
    CHECK(contents(output, payload, sizeof(payload)));
    CHECK(run(HB_FILE_COPY, input, output, HB_SFTP_RENAME, HB_SFTP_OK));
    CHECK(contents(renamed, "second", 6) && contents(output, payload, sizeof(payload)));
    CHECK(run(HB_FILE_RENAME, renamed, output, HB_SFTP_SKIP, HB_SFTP_ERR_LOCAL));
    CHECK(contents(renamed, "second", 6) && contents(output, payload, sizeof(payload)));
    CHECK(run(HB_FILE_COPY, source, source, HB_SFTP_OVERWRITE, HB_SFTP_ERR_LOCAL));
    char *child = hb_win_file_join(source, "child");
    CHECK(child && run(HB_FILE_COPY, source, child, HB_SFTP_OVERWRITE, HB_SFTP_ERR_LOCAL));

    hb_win_file_job *listing = hb_win_file_start(HB_FILE_LIST, target, NULL, HB_SFTP_SKIP);
    hb_sftp_result *result = wait_job(listing);
    CHECK(result && result->status == HB_SFTP_OK && result->n == 2);
    int found = 0;
    for (size_t i = 0; i < result->n; ++i)
        if (!strcmp(result->entries[i].name, "\xe4\xb8\xad\xe6\x96\x87.bin") &&
            result->entries[i].size == sizeof(payload)) ++found;
    CHECK(found == 1);
    hb_win_file_free(listing);

    char *big = hb_win_file_join(source, "large.bin"), *part = NULL;
    CHECK(big);
    int fd = hb_sf_part(big, &part, 0644);
    CHECK(fd >= 0 && _chsize_s(fd, 128ULL * 1024 * 1024) == 0);
    CHECK(_close(fd) == 0 && hb_sf_rename(part, big, -1) == 0);
    free(part);
    hb_win_file_job *copy = hb_win_file_start(HB_FILE_COPY, big, output, HB_SFTP_OVERWRITE);
    CHECK(copy);
    hb_win_file_cancel(copy);
    result = wait_job(copy);
    CHECK(result && result->status == HB_SFTP_ERR_CANCELLED);
    hb_win_file_free(copy);
    CHECK(contents(output, payload, sizeof(payload)));
    listing = hb_win_file_start(HB_FILE_LIST, target, NULL, HB_SFTP_SKIP);
    result = wait_job(listing);
    CHECK(result && result->status == HB_SFTP_OK && result->n == 2);
    hb_win_file_free(listing);

    /* Destroying a tab must wait for removal, not cancel the cleanup worker. */
    char *stage = hb_win_file_temp();
    CHECK(stage && run(HB_FILE_COPY, source, stage, HB_SFTP_OVERWRITE, HB_SFTP_OK));
    hb_win_file_job *cleanup = hb_win_file_start(HB_FILE_REMOVE, stage, NULL, HB_SFTP_SKIP);
    CHECK(cleanup);
    hb_win_file_free(cleanup);
    hb_sf_stat st;
    CHECK(hb_sf_lstat(stage, &st) < 0 && errno == ENOENT);
    CHECK(run(HB_FILE_REMOVE, source, NULL, HB_SFTP_SKIP, HB_SFTP_OK));
    CHECK(run(HB_FILE_REMOVE, target, NULL, HB_SFTP_SKIP, HB_SFTP_OK));
    free(stage); free(big); free(child); free(renamed); free(output); free(input); free(target); free(source);
    puts("Native local worker: Unicode/binary recursion, conflicts, rename refusal, cancellation, atomic preservation and completed staging cleanup: OK");
    return 0;
}
