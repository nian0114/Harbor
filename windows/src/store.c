#include "hb_win.h"
#include <dpapi.h>
#include <shlobj.h>
#include <sodium.h>
#include <wchar.h>
#include <stdlib.h>
#include <string.h>

#define HB_DEK_FILE L"vault.key.dpapi"

static BOOL protect_new_key(hb_win_store *s, const wchar_t *key_path)
{
    DATA_BLOB input, output;
    HANDLE file;
    DWORD written = 0;
    input.pbData = s->dek;
    input.cbData = sizeof(s->dek);
    if (!CryptProtectData(&input, L"Harbor vault key", NULL, NULL, NULL,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) return FALSE;
    file = CreateFileW(key_path, GENERIC_WRITE, 0, NULL, CREATE_NEW,
                       FILE_ATTRIBUTE_HIDDEN, NULL);
    if (file == INVALID_HANDLE_VALUE) {
        LocalFree(output.pbData);
        return FALSE;
    }
    BOOL ok = WriteFile(file, output.pbData, output.cbData, &written, NULL)
        && written == output.cbData;
    CloseHandle(file);
    LocalFree(output.pbData);
    return ok;
}

static BOOL load_or_create_key(hb_win_store *s, const wchar_t *key_path)
{
    HANDLE file = CreateFileW(key_path, GENERIC_READ, FILE_SHARE_READ, NULL,
                               OPEN_EXISTING, FILE_ATTRIBUTE_HIDDEN, NULL);
    if (file != INVALID_HANDLE_VALUE) {
        DWORD size = GetFileSize(file, NULL), read = 0;
        BYTE *cipher = size && size < 4096 ? HeapAlloc(GetProcessHeap(), 0, size) : NULL;
        BOOL ok = cipher && ReadFile(file, cipher, size, &read, NULL) && read == size;
        CloseHandle(file);
        if (ok) {
            DATA_BLOB input = { size, cipher }, output = { 0 };
            ok = CryptUnprotectData(&input, NULL, NULL, NULL, NULL,
                                    CRYPTPROTECT_UI_FORBIDDEN, &output)
                && output.cbData == sizeof(s->dek);
            if (ok) memcpy(s->dek, output.pbData, sizeof(s->dek));
            if (output.pbData) {
                sodium_memzero(output.pbData, output.cbData);
                LocalFree(output.pbData);
            }
        }
        if (cipher) { sodium_memzero(cipher, size); HeapFree(GetProcessHeap(), 0, cipher); }
        return ok;
    }
    if (GetLastError() != ERROR_FILE_NOT_FOUND)
        return FALSE;
    randombytes_buf(s->dek, sizeof(s->dek));
    if (!protect_new_key(s, key_path)) {
        sodium_memzero(s->dek, sizeof(s->dek));
        return FALSE;
    }
    return TRUE;
}

BOOL hb_win_store_open(hb_win_store *s)
{
    wchar_t key_path[MAX_PATH], vault_path[MAX_PATH];
    char utf8_path[MAX_PATH * 4];
    DWORD env_len;
    PWSTR local = NULL;
    env_len = GetEnvironmentVariableW(L"HARBOR_DATA_DIR", s->data_dir, MAX_PATH);
    if (env_len == 0 || env_len >= MAX_PATH) {
        if (FAILED(SHGetKnownFolderPath(&FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                        NULL, &local))) return FALSE;
        if (swprintf_s(s->data_dir, MAX_PATH, L"%s\\Harbor", local) < 0) {
            CoTaskMemFree(local); return FALSE;
        }
        CoTaskMemFree(local);
    }
    if (!CreateDirectoryW(s->data_dir, NULL) && GetLastError() != ERROR_ALREADY_EXISTS)
        return FALSE;
    if (swprintf_s(key_path, MAX_PATH, L"%s\\%s", s->data_dir, HB_DEK_FILE) < 0
        || swprintf_s(vault_path, MAX_PATH, L"%s\\vault.db", s->data_dir) < 0
        || !load_or_create_key(s, key_path)) return FALSE;
    int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, vault_path, -1,
                                utf8_path, sizeof(utf8_path), NULL, NULL);
    if (n <= 0 || hb_vault_open(utf8_path, s->dek, &s->vault) != HB_OK) {
        sodium_memzero(s->dek, sizeof(s->dek));
        return FALSE;
    }
    return TRUE;
}

void hb_win_store_close(hb_win_store *s)
{
    if (s->vault) hb_vault_close(s->vault);
    s->vault = NULL;
    sodium_memzero(s->dek, sizeof(s->dek));
}
