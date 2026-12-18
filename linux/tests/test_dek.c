#define _POSIX_C_SOURCE 200809L
#include "hb-dek.h"
#include <harbor/vault.h>
#include <sodium.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed: %s\n", #x); return 1; } } while (0)

static enum hb_keyring_result status;
static uint8_t saved[32];
static int writes;
static bool writable;

static enum hb_keyring_result lookup(uint8_t *out)
{
    if (status == HB_KEY_FOUND) memcpy(out, saved, 32);
    return status;
}

static bool store(const uint8_t *key)
{
    writes++;
    if (!writable) return false;
    memcpy(saved, key, 32);
    status = HB_KEY_FOUND;
    return true;
}

int main(void)
{
    char dir[] = "/tmp/harbor-dek-XXXXXX";
    uint8_t key[32], next[32];
    struct stat st;
    CHECK(sodium_init() >= 0);
    CHECK(mkdtemp(dir) && chdir(dir) == 0);
    status = HB_KEY_ERROR;
    CHECK(hb_dek_load(dir, key, lookup, store) == HB_DEK_FAILED);
    CHECK(!writes && access("vault.key", F_OK) < 0);
    status = HB_NO_SERVICE;
    CHECK(hb_dek_load(dir, key, lookup, store) == HB_DEK_FILE);
    CHECK(stat(dir, &st) == 0 && (st.st_mode & 0777) == 0700);
    CHECK(stat("vault.key", &st) == 0 && (st.st_mode & 0777) == 0600);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FILE);
    CHECK(!memcmp(key, next, 32));
    hb_vault *vault = NULL;
    CHECK(hb_vault_open("vault.db", key, &vault) == HB_OK);
    hb_obj *host = hb_obj_new("host");
    CHECK(host && hb_vault_put(vault, host) == HB_OK);
    CHECK(hb_vault_set_secret(vault, hb_obj_id(host), "password", "fixture") == HB_OK);
    hb_obj_free(host);
    hb_vault_close(vault);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FILE);
    memcpy(saved, key, 32);
    saved[0] ^= 1;
    status = HB_KEY_FOUND;
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(sodium_is_zero(next, 32) && !writes);
    status = HB_NO_SERVICE;
    FILE *file = fopen("vault.key", "r+b");
    CHECK(file && fputc(saved[0], file) != EOF && fclose(file) == 0);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(sodium_is_zero(next, 32) && !writes);
    file = fopen("vault.key", "r+b");
    CHECK(file && fputc(key[0], file) != EOF && fclose(file) == 0);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FILE);
    CHECK(!memcmp(key, next, 32));
    CHECK(unlink("vault.db") == 0);
    unlink("vault.db-wal");
    unlink("vault.db-shm");
    status = HB_KEY_ERROR;
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(truncate("vault.key", 1) == 0);
    status = HB_KEY_MISSING;
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(stat("vault.key", &st) == 0 && st.st_size == 1);
    CHECK(rename("vault.key", "vault.db") == 0);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    status = HB_NO_SERVICE;
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(!writes && access("vault.key", F_OK) < 0);
    CHECK(unlink("vault.db") == 0);
    status = HB_KEY_MISSING;
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_FAILED);
    CHECK(writes == 1 && access("vault.key", F_OK) < 0);
    writable = true;
    CHECK(hb_dek_load(dir, key, lookup, store) == HB_DEK_KEYRING);
    CHECK(hb_dek_load(dir, next, lookup, store) == HB_DEK_KEYRING);
    CHECK(writes == 2 && !memcmp(key, next, 32));
    CHECK(chdir("/") == 0 && rmdir(dir) == 0);
    return 0;
}
