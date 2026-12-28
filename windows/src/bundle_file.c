#include "hb_win_bundle_file.h"
#include <objbase.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

/* Use wide paths throughout: UTF-8 host data and Windows filenames have
 * separate encodings. A failed export never truncates an existing bundle. */
hb_err hb_win_bundle_read(const wchar_t *path, char **out)
{
    *out = NULL;
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) return HB_ERR_IO;
    LARGE_INTEGER size;
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileSizeEx(file, &size) ||
        size.QuadPart <= 0 || size.QuadPart > 8 * 1024 * 1024) {
        CloseHandle(file); return HB_ERR_INVALID;
    }
    DWORD length = (DWORD)size.QuadPart, total = 0;
    char *text = malloc((size_t)length + 1);
    if (!text) { CloseHandle(file); return HB_ERR_NOMEM; }
    while (total < length) {
        DWORD got = 0;
        if (!ReadFile(file, text + total, length - total, &got, NULL) || !got) {
            free(text); CloseHandle(file); return HB_ERR_IO;
        }
        total += got;
    }
    CloseHandle(file);
    if (memchr(text, 0, length) ||
        !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, (int)length, NULL, 0)) {
        free(text); return HB_ERR_INVALID;
    }
    text[length] = 0;
    /* UTF-8 BOM from Windows editors is accepted. */
    if (length >= 3 && !memcmp(text, "\xef\xbb\xbf", 3))
        memmove(text, text + 3, length - 2);
    *out = text;
    return HB_OK;
}

hb_err hb_win_bundle_write(const wchar_t *path, const char *text)
{
    wchar_t temporary[32768], guid_text[40];
    GUID guid;
    if (wcslen(path) > 32700 || FAILED(CoCreateGuid(&guid)) ||
        !StringFromGUID2(&guid, guid_text, 40)) return HB_ERR_IO;
    swprintf_s(temporary, 32768, L"%ls.%ls.tmp", path, guid_text);
    HANDLE file = CreateFileW(temporary, GENERIC_WRITE, 0, NULL, CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) return HB_ERR_IO;
    size_t length = strlen(text), total = 0;
    BOOL ok = TRUE;
    while (total < length) {
        DWORD wrote = 0;
        DWORD chunk = length - total > 1048576 ? 1048576 : (DWORD)(length - total);
        if (!WriteFile(file, text + total, chunk, &wrote, NULL) || !wrote) { ok = FALSE; break; }
        total += wrote;
    }
    if (ok) ok = FlushFileBuffers(file);
    if (!CloseHandle(file)) ok = FALSE;
    if (ok) ok = MoveFileExW(temporary, path, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
    if (!ok) DeleteFileW(temporary);
    return ok ? HB_OK : HB_ERR_IO;
}
