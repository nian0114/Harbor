#define _POSIX_C_SOURCE 200809L
#include "hb-dek.h"
#include <harbor/vault.h>
#include <errno.h>
#include <fcntl.h>
#include <sodium.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static bool matches_vault(const char *dir, const uint8_t *key)
{
    size_t n = strlen(dir);
    char *path = malloc(n + sizeof "/vault.db");
    if (!path) return false;
    memcpy(path, dir, n);
    memcpy(path + n, "/vault.db", sizeof "/vault.db");
    hb_err rc = hb_vault_verify_key(path, key);
    free(path);
    return rc == HB_OK;
}

static bool read_key(int dir, uint8_t *key)
{
    struct stat st;
    int fd = openat(dir, "vault.key", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return false;
    bool ok = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
              st.st_uid == geteuid() && st.st_size == 32 && st.st_nlink == 1 &&
              fchmod(fd, 0600) == 0 && read(fd, key, 32) == 32;
    close(fd);
    return ok;
}

static bool publish_key(int dir, const uint8_t *key)
{
    char name[32] = ".vault-";
    uint8_t nonce[10], check[32];
    randombytes_buf(nonce, sizeof nonce);
    sodium_bin2hex(name + 7, sizeof name - 7, nonce, sizeof nonce);
    int fd = openat(dir, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) return false;
    bool ok = fchmod(fd, 0600) == 0 && write(fd, key, 32) == 32 && fsync(fd) == 0;
    if (close(fd) != 0) ok = false;
    /* Publish without replacing another instance's key. */
    if (ok) ok = linkat(dir, name, dir, "vault.key", 0) == 0;
    if (unlinkat(dir, name, 0) != 0) ok = false;
    ok = ok && fsync(dir) == 0 && read_key(dir, check) && sodium_memcmp(check, key, 32) == 0;
    sodium_memzero(check, sizeof check);
    return ok;
}

enum hb_dek_source hb_dek_load(const char *dir, uint8_t dek[32],
                               enum hb_keyring_result (*lookup)(uint8_t *),
                               bool (*store)(const uint8_t *))
{
    struct stat st;
    enum hb_dek_source result = HB_DEK_FAILED;
    bool existing = false;
    int fd = open(dir, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        sodium_memzero(dek, 32);
        return result;
    }
    if (fstat(fd, &st) != 0 || st.st_uid != geteuid() || fchmod(fd, 0700) != 0) goto done;

    existing = fstatat(fd, "vault.db", &st, AT_SYMLINK_NOFOLLOW) == 0;
    if (existing ? !S_ISREG(st.st_mode) : errno != ENOENT) goto done;
    enum hb_keyring_result status = lookup(dek);
    if (status == HB_KEY_ERROR) goto done;
    if (status == HB_KEY_FOUND) {
        result = HB_DEK_KEYRING;
        goto done;
    }
    if (fstatat(fd, "vault.key", &st, AT_SYMLINK_NOFOLLOW) == 0) {
        if (read_key(fd, dek)) result = HB_DEK_FILE;
        goto done;
    }
    if (errno != ENOENT || existing) goto done;

    randombytes_buf(dek, 32);
    if (status == HB_NO_SERVICE) {
        if (publish_key(fd, dek)) result = HB_DEK_FILE;
    } else if (store(dek)) {
        uint8_t check[32];
        if (lookup(check) == HB_KEY_FOUND && sodium_memcmp(check, dek, 32) == 0)
            result = HB_DEK_KEYRING;
        sodium_memzero(check, sizeof check);
    }
done:
    if (result && existing && !matches_vault(dir, dek)) result = HB_DEK_FAILED;
    close(fd);
    if (!result) sodium_memzero(dek, 32);
    return result;
}
