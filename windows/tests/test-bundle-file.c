#include "hb_win_bundle_file.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static BOOL raw(const wchar_t *path, const char *data, DWORD length)
{
    HANDLE f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE) return FALSE;
    DWORD wrote = 0;
    BOOL ok = WriteFile(f, data, length, &wrote, NULL) && wrote == length;
    if (!CloseHandle(f)) ok = FALSE;
    return ok;
}

int main(void)
{
    wchar_t dir[32768], path[32768], pattern[32768];
    DWORD n = GetEnvironmentVariableW(L"HARBOR_DATA_DIR", dir, 32768);
    CHECK(n && n < 32600);
    swprintf_s(path, 32768, L"%ls\\\x4e3b\x673a bundle.json", dir);
    CHECK(hb_win_bundle_write(path, "{\"hosts\":[]}") == HB_OK);
    char *text = NULL;
    CHECK(hb_win_bundle_read(path, &text) == HB_OK);
    CHECK(!strcmp(text, "{\"hosts\":[]}")); free(text);

    /* Overwrite and a locked destination: original must survive failed replace. */
    CHECK(hb_win_bundle_write(path, "[]") == HB_OK);
    HANDLE held = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    CHECK(held != INVALID_HANDLE_VALUE);
    CHECK(hb_win_bundle_write(path, "{\"hosts\":[]}") == HB_ERR_IO);
    CHECK(CloseHandle(held));
    CHECK(hb_win_bundle_read(path, &text) == HB_OK);
    CHECK(!strcmp(text, "[]")); free(text);
    swprintf_s(pattern, 32768, L"%ls\\*.tmp", dir);
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW(pattern, &found);
    if (search != INVALID_HANDLE_VALUE) FindClose(search);
    CHECK(search == INVALID_HANDLE_VALUE && GetLastError() == ERROR_FILE_NOT_FOUND);

    CHECK(raw(path, "\xef\xbb\xbf[]", 5));
    CHECK(hb_win_bundle_read(path, &text) == HB_OK && !strcmp(text, "[]")); free(text);
    CHECK(raw(path, "[\0]", 3));
    CHECK(hb_win_bundle_read(path, &text) == HB_ERR_INVALID && !text);
    CHECK(raw(path, "\xc0\xaf", 2));
    CHECK(hb_win_bundle_read(path, &text) == HB_ERR_INVALID && !text);
    CHECK(raw(path, "", 0));
    CHECK(hb_win_bundle_read(path, &text) == HB_ERR_INVALID && !text);
    HANDLE big = CreateFileW(path, GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    CHECK(big != INVALID_HANDLE_VALUE);
    CHECK(SetFilePointer(big, 8 * 1024 * 1024 + 1, NULL, FILE_BEGIN) != INVALID_SET_FILE_POINTER);
    CHECK(SetEndOfFile(big)); CHECK(CloseHandle(big));
    CHECK(hb_win_bundle_read(path, &text) == HB_ERR_INVALID && !text);
    CHECK(DeleteFileW(path));
    CHECK(hb_win_bundle_read(path, &text) == HB_ERR_IO && !text);
    puts("Unicode path, replacement failure preservation, BOM, invalid encoding, size bound: OK");
    return 0;
}
