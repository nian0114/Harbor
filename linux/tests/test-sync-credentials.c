#include "../src/hb-store.h"
#include <harbor/platform.h>
#include <glib/gstdio.h>
#include <sqlite3.h>

static hb_vault *vault;
static char *directory;
static const char *stale_keyring;
static hb_vault *fixture_vault(HbStore *s) { (void)s; return vault; }
static const char *fixture_dir(HbStore *s) { (void)s; return directory; }
static hb_err unavailable_lookup(void *ctx, const char *service, const char *account, char **out)
{
    (void)ctx; (void)service; (void)account;
    *out = stale_keyring ? hb_secret_strdup(stale_keyring) : NULL;
    return *out ? HB_OK : HB_ERR_NOT_FOUND;
}
static hb_err unavailable_clear(void *ctx, const char *service, const char *account)
{
    (void)ctx; (void)service; (void)account;
    return HB_ERR_UNSUPPORTED;
}
static hb_err unavailable_store(void *ctx, const char *service, const char *account, const char *secret)
{
    (void)secret;
    return unavailable_clear(ctx, service, account);
}
#define hb_store_vault fixture_vault
#define hb_store_data_dir fixture_dir
#include "../src/hb-sync.c"
int hb_opt_restart = 0;

static void credentials_storage(void)
{
    directory = g_dir_make_tmp("harbor-sync-creds-XXXXXX", NULL);
    g_autofree char *dbpath = g_build_filename(directory, "vault.db", NULL);
    g_autofree char *legacy = g_build_filename(directory, "sync.key", NULL);
    uint8_t dek[32] = {7}, vk[32] = {9}, actual[32];
    char *token = NULL;
    HbSyncService svc = {0};
    g_assert_cmpint(hb_vault_open(dbpath, dek, &vault), ==, HB_OK);
    g_assert_true(creds_save(&svc, vk, "private-token-marker"));
    g_assert_false(g_file_test(legacy, G_FILE_TEST_EXISTS));
    g_assert_true(creds_load(&svc, actual, &token));
    g_assert_cmpmem(vk, 32, actual, 32);
    g_assert_cmpstr(token, ==, "private-token-marker");
    g_free(token);
    hb_vault_close(vault);
    g_assert_cmpint(hb_vault_open(dbpath, dek, &vault), ==, HB_OK);
    g_assert_true(creds_load(&svc, actual, &token)); g_free(token);
    g_autofree char *old_key = g_base64_encode(vk, 32);
    g_autofree char *old_entry = g_strdup_printf("%s.stale-keyring-token", old_key);
    stale_keyring = old_entry;
    /* Keyring clear fails; a durable local logout marker must block fallback. */
    creds_wipe(&svc);
    hb_vault_close(vault);
    g_assert_cmpint(hb_vault_open(dbpath, dek, &vault), ==, HB_OK);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_null(token);

    g_assert_true(creds_save(&svc, vk, "signed-in-again"));
    g_assert_true(creds_load(&svc, actual, &token));
    g_assert_cmpstr(token, ==, "signed-in-again"); g_free(token);
    stale_keyring = NULL;
    /* Separate pre-migration fixture: no local credential or logout marker. */
    g_assert_cmpint(hb_vault_local_secret_set(vault, "sync-credentials", NULL), ==, HB_OK);

    g_autofree char *base64 = g_base64_encode(vk, 32);
    g_autofree char *payload = g_strdup_printf("%s.legacy-token", base64);
    g_assert_true(g_file_set_contents(legacy, payload, -1, NULL));
    g_assert_cmpint(g_chmod(legacy, 0600), ==, 0);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(dbpath, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_creds BEFORE INSERT ON meta BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_null(token);
    g_assert_true(g_file_test(legacy, G_FILE_TEST_EXISTS));
    g_assert_false(creds_save(&svc, vk, "new-token"));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_creds", NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_true(creds_load(&svc, actual, &token));
    g_assert_cmpstr(token, ==, "legacy-token"); g_free(token);
    g_assert_false(g_file_test(legacy, G_FILE_TEST_EXISTS));
    /* Corruption must not fall back to a legacy plaintext credential. */
    g_assert_true(g_file_set_contents(legacy, payload, -1, NULL));
    g_assert_cmpint(g_chmod(legacy, 0600), ==, 0);
    g_assert_cmpint(sqlite3_exec(db,
        "UPDATE meta SET value='corrupt' WHERE key='sync.local-secret.sync-credentials'",
        NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_null(token);
    creds_wipe(&svc);
    g_assert_false(g_file_test(legacy, G_FILE_TEST_EXISTS));
    /* Unsafe legacy files must never be read or migrated. */
    g_assert_cmpint(hb_vault_local_secret_set(vault, "sync-credentials", NULL), ==, HB_OK);
    g_assert_true(g_file_set_contents(legacy, payload, -1, NULL));
    g_assert_cmpint(g_chmod(legacy, 0644), ==, 0);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_cmpint(g_remove(legacy), ==, 0);
    g_autofree char *target = g_build_filename(directory, "other-secret", NULL);
    g_assert_true(g_file_set_contents(target, payload, -1, NULL));
    g_assert_cmpint(g_chmod(target, 0600), ==, 0);
    g_assert_cmpint(symlink(target, legacy), ==, 0);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_cmpint(g_remove(legacy), ==, 0);
    g_assert_cmpint(g_remove(target), ==, 0);
    g_autofree char *large = g_strnfill(65537, 'x');
    g_assert_true(g_file_set_contents(legacy, large, -1, NULL));
    g_assert_cmpint(g_chmod(legacy, 0600), ==, 0);
    g_assert_false(creds_load(&svc, actual, &token));
    g_assert_cmpint(g_remove(legacy), ==, 0);
    sqlite3_close(db);
    hb_vault_close(vault);
    g_remove(dbpath);
    g_rmdir(directory);
    g_free(directory);
}
static void logout_failure(gconstpointer data)
{
    gboolean wipe = GPOINTER_TO_INT(data);
    directory = g_dir_make_tmp("harbor-logout-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(directory, "vault.db", NULL);
    uint8_t dek[32] = {2}, vk[32] = {3};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    HbSyncService *svc = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    svc->sync = hb_sync_new(vault);
    g_assert_cmpint(hb_sync_set_account(svc->sync, "account", "user@example.test",
        "https://example.test", "device"), ==, HB_OK);
    g_assert_true(creds_save(svc, vk, "token"));
    svc->token = g_strdup("token");
    svc->vk = sodium_malloc(32); memcpy(svc->vk, vk, 32);
    svc->has_vk = TRUE;
    svc->round_cancel = g_cancellable_new();
    svc->state = HB_SYNC_IDLE;
    hb_obj *host = hb_obj_new("host");
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_cmpint(hb_sync_scope_set(svc->sync, "hosts", true), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_objects BEFORE DELETE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END;"
        "CREATE TRIGGER deny_logout BEFORE INSERT ON meta BEGIN SELECT RAISE(ABORT,'denied'); END;"
        "CREATE TRIGGER deny_metadata BEFORE DELETE ON meta BEGIN SELECT RAISE(ABORT,'denied'); END;",
        NULL, NULL, NULL), ==, SQLITE_OK);
    sign_out_local(svc, wipe, NULL);
    g_assert_cmpint(svc->state, ==, HB_SYNC_SIGNED_OUT);
    g_assert_nonnull(svc->last_error);
    g_assert_cmpint(svc->logout_wipe_pending, ==, wipe);
    g_assert_null(svc->token); g_assert_null(svc->vk);
    g_assert_false(svc->has_vk);
    g_assert_true(g_cancellable_is_cancelled(svc->round_cancel));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_objects; DROP TRIGGER deny_logout; DROP TRIGGER deny_metadata;",
        NULL, NULL, NULL), ==, SQLITE_OK);
    hb_sync_service_logout(svc, FALSE);
    g_assert_null(svc->last_error);
    g_assert_false(svc->logout_wipe_pending);
    hb_obj *saved = NULL;
    g_assert_cmpint(hb_vault_get(vault, hb_obj_id(host), &saved), ==,
                    wipe ? HB_ERR_NOT_FOUND : HB_OK);
    hb_obj_free(saved); hb_obj_free(host);
    char *token = NULL;
    g_assert_false(creds_load(svc, vk, &token));
    char *aid = NULL, *email = NULL, *server = NULL, *device = NULL;
    hb_sync_get_account(svc->sync, &aid, &email, &server, &device);
    g_assert_null(aid);
    g_free(email); g_free(server); g_free(device);
    sqlite3_close(db);
    hb_sync_free(svc->sync);
    g_clear_object(&svc->round_cancel);
    g_object_unref(svc);
    hb_vault_close(vault);
    g_remove(path); g_rmdir(directory); g_free(directory);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    hb_platform_v1 platform = {
        .abi_version = HB_PLATFORM_ABI_V1, .struct_size = sizeof platform,
        .capabilities = HB_PLATFORM_CREDENTIALS,
        .credential_get = unavailable_lookup, .credential_set = unavailable_store,
        .credential_delete = unavailable_clear,
    };
    g_assert_cmpint(hb_platform_register_v1(&platform), ==, HB_OK);
    g_test_add_func("/sync-credentials/storage", credentials_storage);
    g_test_add_data_func("/sync-credentials/logout-failure", GINT_TO_POINTER(FALSE), logout_failure);
    g_test_add_data_func("/sync-credentials/wipe-failure", GINT_TO_POINTER(TRUE), logout_failure);
    return g_test_run();
}
