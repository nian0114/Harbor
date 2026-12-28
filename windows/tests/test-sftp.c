/* Optional real-server check. All remote writes are confined to a new child
 * of the explicitly supplied disposable /tmp/harbor-* fixture directory. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "harbor/common.h"
#include "harbor/session.h"
#include "harbor/ssh.h"
#include "harbor/sftp.h"
#include "sftp_fs.h"
#include <sodium.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static hb_sftp_result *wait_result(hb_session *s, uint32_t req)
{
    if (!req) return NULL;
    int64_t until = hb_now_ms() + 60000;
    while (hb_now_ms() < until) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            if (ev.type == HB_SESS_EV_ERROR)
                fprintf(stderr, "SFTP session: %d %s %s\n", ev.code,
                    ev.text ? ev.text : "", ev.text2 ? ev.text2 : "");
            if (ev.type == HB_SESS_EV_SFTP && ev.sftp &&
                ev.sftp->req == req && ev.sftp->kind == HB_SFTP_R_DONE) {
                hb_sftp_result *r = ev.sftp;
                ev.sftp = NULL;
                hb_sess_event_clear(&ev);
                return r;
            }
            int ended = ev.type == HB_SESS_EV_EXIT;
            hb_sess_event_clear(&ev);
            if (ended) return NULL;
        }
        Sleep(2);
    }
    fprintf(stderr, "SFTP request %u timed out\n", req);
    return NULL;
}

static int result(hb_session *s, uint32_t req, hb_sftp_status expected)
{
    hb_sftp_result *r = wait_result(s, req);
    int ok = r && r->status == expected;
    if (!ok) fprintf(stderr, "request %u: status %d, expected %d, %s\n", req,
        r ? (int)r->status : -1, expected, r && r->message ? r->message : "");
    hb_sftp_result_free(r);
    return ok;
}

static int digest(const char *path, unsigned char out[32])
{
    FILE *f = hb_sf_fopen(path, 0);
    if (!f) return 0;
    crypto_hash_sha256_state hash;
    crypto_hash_sha256_init(&hash);
    unsigned char data[65536];
    size_t n;
    while ((n = fread(data, 1, sizeof(data), f))) crypto_hash_sha256_update(&hash, data, n);
    int ok = !ferror(f);
    fclose(f);
    crypto_hash_sha256_final(&hash, out);
    return ok;
}

static int download_is_writing(const char *destination)
{
    wchar_t pattern[32768];
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, destination, -1, pattern, 32700);
    if (!n) return 0;
    wcscat_s(pattern, 32768, L".harbor-part-*");
    WIN32_FIND_DATAW entry;
    HANDLE search = FindFirstFileW(pattern, &entry);
    if (search == INVALID_HANDLE_VALUE) return 0;
    FindClose(search);
    wchar_t *slash = wcsrchr(pattern, L'/'), *backslash = wcsrchr(pattern, L'\\');
    if (!slash || (backslash && backslash > slash)) slash = backslash;
    if (!slash) return 0;
    wcscpy_s(slash + 1, 32768 - (size_t)(slash + 1 - pattern), entry.cFileName);
    HANDLE file = CreateFileW(pattern, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_SHARING_VIOLATION;
    CloseHandle(file);
    return 0;
}

static int cancel_after_progress(hb_session *s, uint32_t req, const char *destination)
{
    int64_t until = hb_now_ms() + 15000;
    while (hb_now_ms() < until) {
        hb_sess_event event;
        while (hb_session_next_event(s, &event)) {
            int active = event.type == HB_SESS_EV_SFTP && event.sftp &&
                event.sftp->req == req && event.sftp->kind == HB_SFTP_R_PROGRESS &&
                event.sftp->done > 0 && event.sftp->done < event.sftp->total;
            int ended = event.type == HB_SESS_EV_EXIT ||
                (event.type == HB_SESS_EV_SFTP && event.sftp && event.sftp->req == req &&
                 event.sftp->kind == HB_SFTP_R_DONE);
            hb_sess_event_clear(&event);
            if (active && download_is_writing(destination)) {
                puts("Cancelling a download with its partial file still open for writing.");
                hb_sftp_cancel(s, req);
                return result(s, req, HB_SFTP_ERR_CANCELLED);
            }
            if (ended) return 0;
        }
        Sleep(1);
    }
    return 0;
}

static int no_local_parts(const char *path)
{
    hb_sf_dir *dir = hb_sf_opendir(path);
    if (!dir) return 0;
    char *name; int next, ok = 1;
    while ((next = hb_sf_readdir(dir, &name)) > 0) {
        if (strstr(name, ".harbor-part-")) ok = 0;
        free(name);
    }
    hb_sf_closedir(dir);
    return ok && next == 0;
}

static int exercise(hb_session *s, const char *local, const char *remote)
{
    char src[32768], dst[32768], tree[32768], child[32768], rfile[4096], other[4096];
    snprintf(src, sizeof(src), "%s/\xe4\xb8\xad\xe6\x96\x87 source.bin", local);
    snprintf(dst, sizeof(dst), "%s/\xe4\xb8\xad\xe6\x96\x87 download.bin", local);
    snprintf(tree, sizeof(tree), "%s/tree", local);
    CHECK(hb_sf_mkdir(tree, 0755) == 0);
    snprintf(child, sizeof(child), "%s/tree/\xe4\xb8\xad\xe6\x96\x87.bin", local);
    snprintf(rfile, sizeof(rfile), "%s/\xe4\xb8\xad\xe6\x96\x87.bin", remote);
    CHECK(result(s, hb_sftp_mkdir(s, remote, 0700), HB_SFTP_OK));

    /* Binary payload includes NUL, CR, LF and Ctrl-Z across chunk boundaries. */
    char *part;
    int fd = hb_sf_part(src, &part, 0644);
    CHECK(fd >= 0);
    unsigned char data[65536];
    for (size_t i = 0; i < sizeof(data); ++i) data[i] = (unsigned char)(i * 37 + i / 256);
    const int blocks = 2048; /* 128 MiB keeps cancellation inside active I/O. */
    for (int i = 0; i < blocks; ++i) CHECK(write(fd, data, sizeof(data)) == sizeof(data));
    CHECK(hb_sf_flush(fd, 1700000000, 1700000001) == 0 && close(fd) == 0);
    CHECK(hb_sf_rename(part, src, -1) == 0);
    free(part);
    CHECK(result(s, hb_sftp_upload(s, src, rfile, HB_SFTP_OVERWRITE), HB_SFTP_OK));
    CHECK(result(s, hb_sftp_download(s, rfile, dst, HB_SFTP_OVERWRITE), HB_SFTP_OK));
    unsigned char a[32], b[32];
    CHECK(digest(src, a) && digest(dst, b) && !memcmp(a, b, sizeof(a)));
    hb_sf_stat st;
    CHECK(hb_sf_lstat(dst, &st) == 0 && st.size == sizeof(data) * blocks && st.mtime == 1700000001);
    CHECK(cancel_after_progress(s, hb_sftp_download(s, rfile, dst, HB_SFTP_OVERWRITE), dst));
    CHECK(digest(dst, b) && !memcmp(a, b, sizeof(a)));
    CHECK(no_local_parts(local));

    hb_sftp_result *r = wait_result(s, hb_sftp_upload(s, src, rfile, HB_SFTP_SKIP));
    CHECK(r && r->status == HB_SFTP_OK && r->skipped);
    hb_sftp_result_free(r);
    r = wait_result(s, hb_sftp_download(s, rfile, dst, HB_SFTP_RENAME));
    CHECK(r && r->status == HB_SFTP_OK && r->path && strcmp(r->path, dst));
    CHECK(digest(r->path, b) && !memcmp(a, b, sizeof(a)));
    CHECK(hb_sf_unlink(r->path) == 0);
    hb_sftp_result_free(r);

    CHECK(result(s, hb_sftp_chmod(s, rfile, 0755), HB_SFTP_OK));
    r = wait_result(s, hb_sftp_stat(s, rfile));
    CHECK(r && r->status == HB_SFTP_OK && r->n == 1 && (r->entries[0].mode & 0777) == 0755);
    hb_sftp_result_free(r);
    snprintf(other, sizeof(other), "%s/renamed.bin", remote);
    CHECK(result(s, hb_sftp_rename(s, rfile, other, false), HB_SFTP_OK));
    CHECK(result(s, hb_sftp_stat(s, rfile), HB_SFTP_ERR_NOENT));
    CHECK(result(s, hb_sftp_rename(s, other, rfile, false), HB_SFTP_OK));

    CHECK(hb_sf_rename(dst, child, -1) == 0);
    snprintf(other, sizeof(other), "%s/tree", remote);
    CHECK(result(s, hb_sftp_upload(s, tree, other, HB_SFTP_OVERWRITE), HB_SFTP_OK));
    snprintf(tree, sizeof(tree), "%s/copied", local);
    CHECK(result(s, hb_sftp_download(s, other, tree, HB_SFTP_OVERWRITE), HB_SFTP_OK));
    snprintf(child, sizeof(child), "%s/copied/\xe4\xb8\xad\xe6\x96\x87.bin", local);
    CHECK(digest(child, b) && !memcmp(a, b, sizeof(a)));

    /* Cancellation must not publish the final name or leave temporary files. */
    snprintf(other, sizeof(other), "%s/cancel.bin", remote);
    uint32_t cancel = hb_sftp_upload(s, src, other, HB_SFTP_OVERWRITE);
    CHECK(cancel);
    hb_sftp_cancel(s, cancel);
    CHECK(result(s, cancel, HB_SFTP_ERR_CANCELLED));
    CHECK(result(s, hb_sftp_stat(s, other), HB_SFTP_ERR_NOENT));
    r = wait_result(s, hb_sftp_list(s, remote));
    CHECK(r && r->status == HB_SFTP_OK && r->n == 2);
    for (size_t i = 0; i < r->n; ++i) CHECK(!strstr(r->entries[i].name, "harbor-part"));
    hb_sftp_result_free(r);

    /* Idle command notifications must still wake the WinSock worker. */
    Sleep(250);
    CHECK(result(s, hb_sftp_realpath(s, "."), HB_SFTP_OK));
    CHECK(result(s, hb_sftp_remove(s, remote, true), HB_SFTP_OK));
    CHECK(result(s, hb_sftp_stat(s, remote), HB_SFTP_ERR_NOENT));
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 6 || strncmp(argv[5], "/tmp/harbor-", 12)) {
        fputs("Usage: test-sftp HOST PORT USER KEY DISPOSABLE_REMOTE_BASE\n", stderr);
        return 2;
    }
    CHECK(hb_core_init() == 0);
    wchar_t directory[32768];
    char local[65536], remote[4096];
    CHECK(GetEnvironmentVariableW(L"HARBOR_DATA_DIR", directory, 32768));
    CHECK(WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, directory, -1,
        local, sizeof(local), NULL, NULL));
    snprintf(remote, sizeof(remote), "%s/native-%lu-%lld", argv[5], GetCurrentProcessId(), (long long)hb_now_ms());
    hb_ssh_opts options = {0};
    options.target.host = argv[1]; options.target.port = atoi(argv[2]); options.target.user = argv[3];
    options.target.auth = HB_SSH_AUTH_KEY; options.target.identity_file = argv[4];
    options.connect_timeout_s = 5; options.keepalive_s = 0;
    hb_session *s = hb_session_new_sftp(&options);
    CHECK(s);
    int connected = 0, hostkeys = 0, ended = 0;
    int64_t until = hb_now_ms() + 15000;
    while (!connected && !ended && hb_now_ms() < until) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            if (ev.type == HB_SESS_EV_HOSTKEY) { ++hostkeys; hb_session_hostkey_reply(s, true); }
            if (ev.type == HB_SESS_EV_CONNECTED) connected = 1;
            if (ev.type == HB_SESS_EV_EXIT) ended = 1;
            if (ev.type == HB_SESS_EV_ERROR) fprintf(stderr, "connect: %d %s %s\n", ev.code,
                ev.text ? ev.text : "", ev.text2 ? ev.text2 : "");
            hb_sess_event_clear(&ev);
        }
        Sleep(2);
    }
    int rc = connected && hostkeys == 1 ? exercise(s, local, remote) : 1;
    hb_session_free(s);
    if (!rc) puts("Native SFTP Unicode/binary transfer hashes, recursion, conflicts, chmod, cancellation, idle wakeup and cleanup: OK");
    return rc;
}
