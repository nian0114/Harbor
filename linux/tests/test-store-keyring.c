#include <harbor/platform.h>
#include "../src/hb-linux-platform.h"
#include <glib/gstdio.h>
#include <sodium.h>

/* Compile the production startup path against a controlled Secret Service.
 * No real desktop keyring is read or modified by these tests. */
static char *entry;
static unsigned lookups, stores;
static gboolean lookup_error, store_error;
static int readback; /* 0 stored value, 1 missing, 2 changed, 3 error */
static hb_err lookup(void *ctx, const char *service, const char *account, char **out)
{
    (void)ctx;
    g_assert_cmpstr(service, ==, HB_VAULT_SERVICE);
    g_assert_cmpstr(account, ==, "vault-dek");
    lookups++;
    if (lookup_error || (stores && readback == 3)) return HB_ERR_IO;
    if (!entry || (stores && readback == 1)) return HB_ERR_NOT_FOUND;
    if (stores && readback == 2) {
        unsigned char other[32] = {0};
        g_autofree char *encoded = g_base64_encode(other, sizeof other);
        *out = hb_secret_strdup(encoded);
    } else *out = hb_secret_strdup(entry);
    return HB_OK;
}
static hb_err store(void *ctx, const char *service, const char *account, const char *password)
{
    (void)ctx;
    g_assert_cmpstr(service, ==, HB_VAULT_SERVICE);
    g_assert_cmpstr(account, ==, "vault-dek");
    stores++;
    if (store_error) return HB_ERR_IO;
    g_free(entry); entry = g_strdup(password);
    return HB_OK;
}
static hb_err unexpected_delete(void *ctx, const char *service, const char *account)
{
    (void)ctx; (void)service; (void)account;
    g_assert_not_reached();
}
#include "../src/hb-store.c"

static void test_keyring(gconstpointer value)
{
    int scenario = GPOINTER_TO_INT(value);
    lookups = stores = 0; lookup_error = store_error = FALSE; readback = 0;
    g_clear_pointer(&entry, g_free);
    char *dir = g_dir_make_tmp("harbor-keyring-XXXXXX", NULL);
    g_assert_nonnull(dir);
    hb_platform_v1 platform = {
        .abi_version = HB_PLATFORM_ABI_V1, .struct_size = sizeof platform,
        .data_dir = dir, .capabilities = HB_PLATFORM_CREDENTIALS,
        .credential_get = lookup, .credential_set = store, .credential_delete = unexpected_delete,
    };
    g_assert_cmpint(hb_platform_register_v1(&platform), ==, HB_OK);
    char *db = g_build_filename(dir, "vault.db", NULL);
    char *raw = g_build_filename(dir, "vault.key", NULL);
    uint8_t key[32]; randombytes_buf(key, sizeof key);
    char *id = NULL;
    if (scenario == 0 || scenario == 8) {
        hb_vault *vault = NULL;
        g_assert_cmpint(hb_vault_open(db, key, &vault), ==, HB_OK);
        hb_obj *item = hb_obj_new("key");
        g_assert_cmpint(hb_vault_create_key(vault, item, "keyring-private-fixture", NULL), ==, HB_OK);
        id = g_strdup(hb_obj_id(item)); hb_obj_free(item); hb_vault_close(vault);
    }
    switch (scenario) {
    case 0: entry = g_base64_encode(key, sizeof key); break;
    case 1: entry = g_strdup("corrupt-key"); break;
    case 2: { /* GLib's permissive decoder used to ignore this suffix. */
        char *valid = g_base64_encode(key, sizeof key);
        entry = g_strconcat(valid, "!", NULL); g_free(valid); break;
    }
    case 3: lookup_error = TRUE; break;
    case 4: store_error = TRUE; break;
    case 5: readback = 1; break;
    case 6: readback = 2; break;
    case 7: readback = 3; break;
    case 9: case 10:
        /* A working keyring takes precedence. A denied keyring may never
         * silently switch to the local key, even when that file is valid. */
        entry = g_base64_encode(key, sizeof key);
        lookup_error = scenario == 10;
        g_assert_true(g_file_set_contents(raw, (char *)key, sizeof key, NULL));
        break;
    default: break; /* fresh Secret Service provisioning */
    }
    char *original = g_strdup(entry);
    gboolean opened = scenario == 0 || scenario == 9 || scenario == 11;
    if (!opened) g_test_expect_message(NULL, G_LOG_LEVEL_WARNING, "*cannot provision vault key*");
    HbStore *st = g_object_new(HB_TYPE_STORE, NULL);
    g_test_assert_expected_messages();
    g_assert_false(hb_store_dek_fallback(st));
    g_assert_cmpint(hb_store_vault(st) != NULL, ==, opened);
    g_assert_cmpint(stores, ==, scenario >= 4 && scenario <= 7 ? 1 : scenario == 11 ? 1 : 0);
    g_assert_cmpint(lookups, ==, stores && !store_error ? 2 : 1);
    g_assert_cmpint(g_file_test(db, G_FILE_TEST_EXISTS), ==, opened || scenario == 8);
    g_assert_cmpint(g_file_test(raw, G_FILE_TEST_EXISTS), ==, scenario == 9 || scenario == 10);
    if (!stores) g_assert_cmpstr(entry, ==, original);
    if (scenario == 0) {
        char *secret = hb_vault_get_secret(hb_store_vault(st), id, "private");
        g_assert_cmpstr(secret, ==, "keyring-private-fixture"); hb_secret_free(secret);
    }
    if (scenario == 11) { /* A real encrypted record survives keyring restart. */
        hb_obj *item = hb_obj_new("key");
        g_assert_cmpint(hb_vault_create_key(hb_store_vault(st), item, "restart-private", NULL), ==, HB_OK);
        id = g_strdup(hb_obj_id(item)); hb_obj_free(item);
        g_object_unref(st); st = g_object_new(HB_TYPE_STORE, NULL);
        g_assert_nonnull(hb_store_vault(st)); g_assert_cmpuint(stores, ==, 1);
        char *secret = hb_vault_get_secret(hb_store_vault(st), id, "private");
        g_assert_cmpstr(secret, ==, "restart-private"); hb_secret_free(secret);
    }
    g_object_unref(st);
    if (scenario == 8) { /* Missing key must leave the existing DB recoverable. */
        hb_vault *vault = NULL; g_assert_cmpint(hb_vault_open(db, key, &vault), ==, HB_OK);
        char *secret = hb_vault_get_secret(vault, id, "private");
        g_assert_cmpstr(secret, ==, "keyring-private-fixture");
        hb_secret_free(secret); hb_vault_close(vault);
    }
    sodium_memzero(key, sizeof key); g_free(id); g_free(original);
    hb_platform_unregister_v1();
    g_remove(raw); g_remove(db);
    char *wal = g_strconcat(db, "-wal", NULL), *shm = g_strconcat(db, "-shm", NULL);
    g_remove(wal); g_remove(shm); g_free(wal); g_free(shm);
    g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(dir); g_free(db); g_free(raw); g_clear_pointer(&entry, g_free);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); hb_core_init();
    const char *names[] = { "existing", "damaged", "invalid-base64", "lookup-error",
        "store-error", "readback-missing", "readback-mismatch", "readback-error",
        "missing-existing-db", "keyring-priority", "error-with-local-key", "fresh-restart" };
    for (guint i = 0; i < G_N_ELEMENTS(names); i++) {
        char *path = g_strconcat("/store/keyring/", names[i], NULL);
        g_test_add_data_func(path, GINT_TO_POINTER(i), test_keyring); g_free(path);
    }
    return g_test_run();
}
