#include "hb_win.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sodium.h>

/* Caller supplies an isolated, disposable HARBOR_DATA_DIR. */
int main(void)
{
    wchar_t directory[MAX_PATH], existing[MAX_PATH];
    DWORD length = GetEnvironmentVariableW(L"HARBOR_DATA_DIR", directory, MAX_PATH);
    if (!length || length >= MAX_PATH - 32) {
        fputs("Set HARBOR_DATA_DIR to an empty disposable directory.\n", stderr);
        return 9;
    }
    swprintf_s(existing, MAX_PATH, L"%ls\\vault.key.dpapi", directory);
    if (GetFileAttributesW(existing) != INVALID_FILE_ATTRIBUTES) {
        fputs("Refusing to modify an existing store.\n", stderr);
        return 10;
    }
    hb_win_store store = {0};
    char id[37];
    if (hb_core_init() || !hb_win_store_open(&store)) return 1;
    hb_obj *obj = hb_obj_new("cred");
    if (!obj) return 2;
    memcpy(id, hb_obj_id(obj), sizeof(id));
    hb_obj_set_str(obj, "name", "Windows persistence test");
    hb_err err = hb_vault_create_credential(store.vault, obj, "test-secret");
    hb_obj_free(obj);
    if (err != HB_OK) return 3;
    hb_key_info first = {0}, second = {0};
    if (hb_key_generate(HB_KEY_ED25519, 0, "trust test", &first) != HB_OK ||
        hb_key_generate(HB_KEY_ED25519, 0, "conflict test", &second) != HB_OK) return 11;
    char line[4096], conflict[4096];
    snprintf(line, sizeof(line), "[fixture.invalid]:2222 %s\n+--randomart--+\n", first.public_line);
    snprintf(conflict, sizeof(conflict), "[fixture.invalid]:2222 %s", second.public_line);
    if (hb_win_trust_save(store.vault, line) != HB_OK ||
        hb_win_trust_save(store.vault, line) != HB_OK ||
        hb_win_trust_save(store.vault, conflict) == HB_OK ||
        hb_win_trust_save(store.vault, "invalid") == HB_OK) return 12;
    hb_key_info_clear(&first); hb_key_info_clear(&second);
    hb_win_store_close(&store);
    if (!hb_win_store_open(&store)) return 4;
    char *trusted = NULL;
    if (hb_known_export_text(store.vault, &trusted) != HB_OK ||
        !trusted || !strstr(trusted, "[fixture.invalid]:2222 ") ||
        strstr(trusted, "randomart")) return 13;
    free(trusted);
    hb_obj **known = NULL; size_t nknown = 0;
    if (hb_vault_list(store.vault, "known", &known, &nknown) != HB_OK || nknown != 1) return 14;
    hb_obj_list_free(known, nknown);
    char *secret = hb_vault_get_secret(store.vault, id, "password");
    int matched = secret && !strcmp(secret, "test-secret");
    hb_secret_free(secret);
    hb_win_store_close(&store);
    hb_win_store_close(&store); /* close is idempotent */
    if (!matched) return 5;

    wchar_t key[MAX_PATH];
    swprintf_s(key, MAX_PATH, L"%ls\\vault.key.dpapi", store.data_dir);
    HANDLE file = CreateFileW(key, GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return 6;
    DWORD wrote;
    BOOL ok = WriteFile(file, "corrupt", 7, &wrote, NULL) && wrote == 7;
    CloseHandle(file);
    if (!ok) return 7;
    if (hb_win_store_open(&store)) { hb_win_store_close(&store); return 8; }
    puts("DPAPI reopen, encrypted secret persistence, double close and corrupt-key refusal: OK");
    return 0;
}
