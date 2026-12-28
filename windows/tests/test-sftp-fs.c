/* Native filesystem acceptance for the local side of SFTP transfers. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <io.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sodium.h>
#include "sftp_fs.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s (errno %d, win %lu)\n", __LINE__, #x, errno, GetLastError()); return 1; } } while (0)

static wchar_t *wide(const char *s)
{
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
    wchar_t *w = n ? malloc((size_t)n * sizeof(*w)) : NULL;
    if (w) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, n);
    return w;
}

/* Directory junctions are available without symbolic-link privileges. */
static int junction(const wchar_t *path, const wchar_t *target)
{
    struct {
        DWORD tag;
        WORD length, reserved, substitute_offset, substitute_length;
        WORD print_offset, print_length;
        wchar_t text[32768];
    } data = {0};
    data.tag = IO_REPARSE_TAG_MOUNT_POINT;
    int n = swprintf_s(data.text, 32768, L"\\??\\%ls", target);
    if (n < 0 || n > 16000) return 0;
    data.substitute_length = (WORD)(n * sizeof(wchar_t));
    data.print_offset = data.substitute_length + sizeof(wchar_t);
    data.length = 8 + data.print_offset + sizeof(wchar_t);
    if (!CreateDirectoryW(path, NULL)) return 0;
    HANDLE h = CreateFileW(path, GENERIC_WRITE, 0, NULL, OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    DWORD returned;
    BOOL ok = DeviceIoControl(h, FSCTL_SET_REPARSE_POINT, &data,
        data.length + 8, NULL, 0, &returned, NULL);
    CloseHandle(h);
    return ok;
}

int main(void)
{
    CHECK(sodium_init() >= 0);
    wchar_t env[32768];
    CHECK(GetEnvironmentVariableW(L"HARBOR_DATA_DIR", env, 32768));
    char root[65536], path[66000], link[66000], child[66500];
    CHECK(WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, env, -1,
        root, sizeof(root), NULL, NULL));
    snprintf(path, sizeof(path), "%s/\xe4\xb8\xad\xe6\x96\x87 binary.dat", root);
    char *normalized = hb_sf_local_path(path);
    CHECK(normalized && !strchr(normalized, '\\'));
    free(normalized);
    const char data[] = "a\0b\r\n\x1az";
    char *part = NULL;
    int fd = hb_sf_part(path, &part, 0644);
    CHECK(fd >= 0 && part);
    CHECK(write(fd, data, sizeof(data)) == sizeof(data));
    CHECK(hb_sf_flush(fd, 1700000000, 1700000001) == 0);
    CHECK(close(fd) == 0);
    CHECK(hb_sf_rename(part, path, -1) == 0);
    free(part);
    FILE *f = hb_sf_fopen(path, 0);
    char readback[32];
    CHECK(f && fread(readback, 1, sizeof(readback), f) == sizeof(data));
    CHECK(!memcmp(readback, data, sizeof(data)) && fclose(f) == 0);
    hb_sf_stat st;
    CHECK(hb_sf_lstat(path, &st) == 0 && st.size == sizeof(data));
    CHECK(!st.directory && !st.link && st.mtime == 1700000001);

    hb_sf_dir *dir = hb_sf_opendir(root);
    CHECK(dir);
    char *name;
    int got, found = 0;
    while ((got = hb_sf_readdir(dir, &name)) > 0) {
        if (!strcmp(name, "\xe4\xb8\xad\xe6\x96\x87 binary.dat")) found++;
        free(name);
    }
    hb_sf_closedir(dir);
    CHECK(got == 0 && found == 1);

    wchar_t *wpath = wide(path);
    CHECK(wpath);
    HANDLE held = CreateFileW(wpath, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    CHECK(held != INVALID_HANDLE_VALUE);
    fd = hb_sf_part(path, &part, 0644);
    CHECK(fd >= 0 && write(fd, "replacement", 11) == 11 && close(fd) == 0);
    CHECK(hb_sf_rename(part, path, -1) < 0);
    CHECK(hb_sf_lstat(path, &st) == 0 && st.size == sizeof(data));
    CHECK(CloseHandle(held));
    CHECK(hb_sf_rename(part, path, -1) == 0);
    CHECK(hb_sf_lstat(path, &st) == 0 && st.size == 11);
    free(part);

    /* 64-bit size must not truncate at the Windows CRT's old 32-bit limit. */
    fd = hb_sf_part(path, &part, 0600);
    CHECK(fd >= 0);
    HANDLE sparse = (HANDLE)_get_osfhandle(fd);
    DWORD returned;
    CHECK(DeviceIoControl(sparse, FSCTL_SET_SPARSE, NULL, 0, NULL, 0, &returned, NULL));
    LARGE_INTEGER length = {.QuadPart = INT64_C(4294967296) + 17};
    CHECK(SetFilePointerEx(sparse, length, NULL, FILE_BEGIN) && SetEndOfFile(sparse));
    CHECK(close(fd) == 0);
    CHECK(hb_sf_lstat(part, &st) == 0 && st.size == UINT64_C(4294967296) + 17);
    CHECK(hb_sf_unlink(part) == 0);
    free(part);

    const char *bad[] = {"", ".", "..", "../escape", "a\\b", "a:b", "a.", "a ",
        "NUL", "con.txt", "COM1", "lpt9.log", "com\xc2\xb9.dat", "a?b", "a\nb"};
    for (size_t i = 0; i < sizeof(bad)/sizeof(bad[0]); ++i) CHECK(!hb_sf_local_name(bad[i]));
    CHECK(hb_sf_local_name("\xe4\xb8\xad\xe6\x96\x87.txt"));
    CHECK(hb_sf_local_name("company.txt"));
    CHECK(!hb_sf_local_path("bad\xff"));
    CHECK(!hb_sf_local_path("//?/C:/test"));
    CHECK(!hb_sf_local_path("//./C:/test"));
    CHECK(!hb_sf_fopen("//./NUL", 0));

    snprintf(link, sizeof(link), "%s/junction", root);
    wchar_t *wlink = wide(link);
    CHECK(wlink && junction(wlink, env));
    CHECK(hb_sf_lstat(link, &st) == 0 && st.link && st.directory);
    CHECK(!hb_sf_opendir(link));
    snprintf(child, sizeof(child), "%s/escape.dat", link);
    CHECK(hb_sf_part(child, &part, 0644) < 0);
    CHECK(hb_sf_mkdir(child, 0755) < 0);
    CHECK(RemoveDirectoryW(wlink));
    free(wlink);
    CHECK(hb_sf_unlink(path) == 0);
    free(wpath);
    puts("SFTP Unicode/binary I/O, 64-bit size, atomic replace, reserved names and junction refusal: OK");
    return 0;
}
