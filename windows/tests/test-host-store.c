#include "hb_win_host_store.h"
#include <harbor/harbor_core.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)
static int secret_is(hb_vault *v, const char *id, const char *field, const char *expected)
{
    char *secret = hb_vault_get_secret(v, id, field);
    int equal = expected ? secret && !strcmp(secret, expected) : !secret;
    hb_secret_free(secret);
    return equal;
}

/* Real encrypted Vault, with SQLite triggers to exercise disk-write failures.
 * The runner supplies a disposable directory on both Windows and Linux. */
static int test_route(hb_vault *v)
{
    hb_obj *target = hb_obj_new("host"), *outer = hb_obj_new("host"), *inner = hb_obj_new("host");
    REQUIRE(target && outer && inner);
    hb_obj *all[] = {outer, inner, target};
    for (size_t i = 0; i < 3; ++i) {
        hb_obj_set_str(all[i], "address", "fixture.invalid");
        hb_obj_set_str(all[i], "proto", "ssh");
        hb_obj_set_int(all[i], "port", 2200 + i);
        REQUIRE(hb_vault_put(v, all[i]) == HB_OK);
    }
    const char *ids[] = {hb_obj_id(outer), hb_obj_id(inner)};
    hb_obj_set_strv(target, "jump", ids, 2);
    hb_obj **route = NULL; size_t count = 0;
    REQUIRE(hb_win_host_route(v, target, &route, &count) == HB_OK && count == 3);
    for (size_t i = 0; i < 3; ++i)
        REQUIRE(!strcmp(hb_obj_id(route[i]), hb_obj_id(all[i])));
    hb_obj_list_free(route, count);
    /* Rebuild from latest jump records; don't retain credentials or snapshots. */
    hb_obj_set_str(inner, "address", "new-jump.invalid");
    REQUIRE(hb_vault_put(v, inner) == HB_OK);
    REQUIRE(hb_win_host_route(v, target, &route, &count) == HB_OK);
    REQUIRE(!strcmp(hb_obj_get_str(route[1], "address"), "new-jump.invalid"));
    hb_obj_list_free(route, count);
    const char *repeated[] = {ids[0], ids[0]};
    hb_obj_set_strv(target, "jump", repeated, 2);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    const char *self[] = {hb_obj_id(target)};
    hb_obj_set_strv(target, "jump", self, 1);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    hb_obj_set_strv(target, "jump", ids, 2);
    hb_obj_set_str(inner, "proto", "rdp");
    REQUIRE(hb_vault_put(v, inner) == HB_OK);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    hb_obj_set_str(inner, "proto", "ssh");
    REQUIRE(hb_vault_put(v, inner) == HB_OK);
    REQUIRE(hb_vault_delete(v, ids[1]) == HB_OK);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    hb_obj_set_str(target, "jump", "not-an-array");
    REQUIRE(hb_win_host_route(v, target, &route, &count) == HB_ERR_INVALID && !route && !count);
    const char *too_many[33];
    for (size_t i = 0; i < 33; ++i) too_many[i] = ids[0];
    hb_obj_set_strv(target, "jump", too_many, 33);
    REQUIRE(hb_win_host_route(v, target, &route, &count) == HB_ERR_INVALID && !route && !count);
    const char *missing[] = {"missing-jump"};
    hb_obj_set_strv(target, "jump", missing, 1);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    hb_obj_set_strv(target, "jump", NULL, 0);
    REQUIRE(hb_win_host_route(v, target, &route, &count) == HB_OK && count == 1);
    hb_obj_list_free(route, count);
    hb_obj_set_int(target, "port", 65536);
    REQUIRE(hb_win_host_route(v, target, &route, &count) != HB_OK && !route && !count);
    for (size_t i = 0; i < 3; ++i) {
        REQUIRE(hb_vault_delete(v, hb_obj_id(all[i])) == HB_OK);
        hb_obj_free(all[i]);
    }
    return 0;
}

int main(void)
{
    const char *directory = getenv("HARBOR_DATA_DIR");
    REQUIRE(directory && *directory);
    char path[4096];
    REQUIRE(snprintf(path, sizeof(path), "%s/host-save.db", directory) < (int)sizeof(path));
    REQUIRE(hb_core_init() == HB_OK);
    const uint8_t dek[32] = {17};
    hb_vault *v = NULL;
    REQUIRE(hb_vault_open(path, dek, &v) == HB_OK);
    REQUIRE(test_route(v) == 0);
    hb_obj *host = hb_obj_new("host");
    REQUIRE(host);
    char id[37]; memcpy(id, hb_obj_id(host), sizeof(id));
    hb_obj_set_str(host, "name", "original");
    hb_obj_set_str(host, "auth", "password");
    REQUIRE(hb_win_host_save(v, host, false) == HB_WIN_HOST_SAVED);
    REQUIRE(hb_vault_set_secret(v, id, "password", "old-password") == HB_OK);
    REQUIRE(hb_vault_set_secret(v, id, "unrelated", "retain-me") == HB_OK);

    /* Imported hosts may have both a legacy password and a shared credential.
     * Keeping the existing auth must preserve the reference, even when stale. */
    hb_obj *cred = hb_obj_new("cred");
    REQUIRE(cred);
    hb_obj_set_str(cred, "name", "shared");
    REQUIRE(hb_vault_create_credential(v, cred, "shared-password") == HB_OK);
    hb_obj_set_str(host, "cred_id", hb_obj_id(cred));
    REQUIRE(hb_win_host_save(v, host, false) == HB_WIN_HOST_SAVED);
    char *password = hb_vault_get_host_password(v, id);
    REQUIRE(password && !strcmp(password, "shared-password"));
    hb_secret_free(password);
    REQUIRE(hb_vault_delete(v, hb_obj_id(cred)) == HB_OK);
    REQUIRE(!hb_vault_get_host_password(v, id));
    hb_obj_free(cred);
    hb_obj_set_str(host, "cred_id", NULL);

    /* Resolve exactly the selected ID from current metadata, never from the
     * editor's cached list or another object type. */
    hb_obj *resolved = NULL;
    REQUIRE(hb_win_host_key(v, NULL, &resolved) == HB_ERR_INVALID && !resolved);
    REQUIRE(hb_win_host_key(v, "", &resolved) == HB_ERR_INVALID && !resolved);
    REQUIRE(hb_win_host_key(v, id, &resolved) == HB_ERR_NOT_FOUND && !resolved);
    hb_obj *selected_key = hb_obj_new("key");
    REQUIRE(selected_key);
    char key_id[37]; memcpy(key_id, hb_obj_id(selected_key), sizeof(key_id));
    hb_obj_set_str(selected_key, "name", "selected-key");
    hb_obj_set_bool(selected_key, "confirm", true);
    REQUIRE(hb_vault_put(v, selected_key) == HB_OK);
    REQUIRE(hb_win_host_key(v, key_id, &resolved) == HB_OK);
    REQUIRE(!strcmp(hb_obj_id(resolved), key_id));
    REQUIRE(hb_obj_get_bool(resolved, "confirm", false));
    hb_obj_free(resolved); resolved = NULL;
    REQUIRE(hb_vault_delete(v, key_id) == HB_OK);
    /* The editor still owns a formerly live snapshot. Resolution must reject. */
    REQUIRE(!hb_obj_tombstone(selected_key));
    REQUIRE(hb_win_host_key(v, key_id, &resolved) == HB_ERR_NOT_FOUND && !resolved);
    hb_obj_free(selected_key);

    /* A rename/keep-existing edit must not erase credentials. */
    hb_obj_set_str(host, "name", "renamed");
    REQUIRE(hb_win_host_save(v, host, false) == HB_WIN_HOST_SAVED);
    REQUIRE(secret_is(v, id, "password", "old-password"));
    REQUIRE(hb_win_host_save(v, host, true) == HB_WIN_HOST_SAVE_FAILED);
    REQUIRE(secret_is(v, id, "password", "old-password"));

    sqlite3 *db = NULL;
    REQUIRE(sqlite3_open(path, &db) == SQLITE_OK);
    hb_obj_set_str(host, "auth", "ask");
    REQUIRE(sqlite3_exec(db, "CREATE TRIGGER fail_metadata BEFORE INSERT ON objects "
        "BEGIN SELECT RAISE(ABORT,'metadata write failure'); END", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(hb_win_host_save(v, host, true) == HB_WIN_HOST_SAVE_FAILED);
    REQUIRE(secret_is(v, id, "password", "old-password"));
    REQUIRE(sqlite3_exec(db, "DROP TRIGGER fail_metadata", NULL, NULL, NULL) == SQLITE_OK);

    REQUIRE(sqlite3_exec(db, "CREATE TRIGGER fail_secret BEFORE UPDATE OF secret ON objects "
        "BEGIN SELECT RAISE(ABORT,'secret write failure'); END", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(hb_win_host_save(v, host, true) == HB_WIN_HOST_PASSWORD_CLEAR_FAILED);
    hb_obj *stored = NULL;
    REQUIRE(hb_vault_get(v, id, &stored) == HB_OK);
    REQUIRE(!strcmp(hb_obj_get_str(stored, "auth"), "ask"));
    hb_obj_free(stored);
    REQUIRE(secret_is(v, id, "password", "old-password"));
    REQUIRE(sqlite3_exec(db, "DROP TRIGGER fail_secret", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(sqlite3_close(db) == SQLITE_OK);

    /* Retry the persisted ID, including after restarting the Vault. */
    hb_obj_free(host);
    hb_vault_close(v);
    REQUIRE(hb_vault_open(path, dek, &v) == HB_OK);
    REQUIRE(hb_vault_get(v, id, &host) == HB_OK);
    REQUIRE(hb_win_host_save(v, host, true) == HB_WIN_HOST_SAVED);
    REQUIRE(hb_win_host_save(v, host, true) == HB_WIN_HOST_SAVED);
    REQUIRE(secret_is(v, id, "password", NULL));
    REQUIRE(secret_is(v, id, "unrelated", "retain-me"));
    hb_obj **hosts = NULL; size_t count = 0;
    REQUIRE(hb_vault_list(v, "host", &hosts, &count) == HB_OK && count == 1);
    REQUIRE(!strcmp(hb_obj_id(hosts[0]), id));
    hb_obj_list_free(hosts, count);
    hb_obj_free(host);
    hb_vault_close(v);
    REQUIRE(hb_vault_open(path, dek, &v) == HB_OK);
    REQUIRE(secret_is(v, id, "password", NULL));
    REQUIRE(secret_is(v, id, "unrelated", "retain-me"));
    /* Delete/undo preserves the current row and encrypted fields. Failed
     * writes do not consume the pending action; the deadline is monotonic. */
    REQUIRE(hb_vault_get(v, id, &host) == HB_OK);
    hb_obj_set_int(host, "order", 7);
    hb_obj_set_str(host, "group", "production");
    REQUIRE(hb_vault_put(v, host) == HB_OK);
    hb_obj_free(host);
    hb_win_host_undo undo = {0};
    REQUIRE(hb_win_host_delete(v, id, &undo, 1000) == HB_OK);
    REQUIRE(hb_win_host_undo_available(&undo, 9999));
    REQUIRE(!hb_win_host_undo_available(&undo, 10000));
    REQUIRE(hb_vault_get(v, id, &host) == HB_OK && hb_obj_tombstone(host));
    hb_obj_free(host);
    REQUIRE(sqlite3_open(path, &db) == SQLITE_OK);
    REQUIRE(sqlite3_exec(db, "CREATE TRIGGER fail_restore BEFORE UPDATE OF tombstone ON objects "
        "BEGIN SELECT RAISE(ABORT,'restore failure'); END", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(hb_win_host_restore(v, &undo, 2000) == HB_ERR_DB);
    REQUIRE(!strcmp(undo.id, id));
    REQUIRE(sqlite3_exec(db, "DROP TRIGGER fail_restore", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(hb_win_host_restore(v, &undo, 9999) == HB_OK);
    REQUIRE(!undo.id[0]);
    REQUIRE(hb_vault_get(v, id, &host) == HB_OK && !hb_obj_tombstone(host));
    REQUIRE(hb_obj_get_int(host, "order", 0) == 7);
    REQUIRE(!strcmp(hb_obj_get_str(host, "group"), "production"));
    hb_obj_free(host);
    REQUIRE(secret_is(v, id, "unrelated", "retain-me"));
    REQUIRE(sqlite3_exec(db, "CREATE TRIGGER fail_delete BEFORE UPDATE OF tombstone ON objects "
        "BEGIN SELECT RAISE(ABORT,'delete failure'); END", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(hb_win_host_delete(v, id, &undo, 11000) == HB_ERR_DB);
    REQUIRE(!undo.id[0]);
    REQUIRE(sqlite3_exec(db, "DROP TRIGGER fail_delete", NULL, NULL, NULL) == SQLITE_OK);
    REQUIRE(sqlite3_close(db) == SQLITE_OK);
    REQUIRE(hb_win_host_delete(v, id, &undo, 12000) == HB_OK);
    REQUIRE(hb_win_host_restore(v, &undo, 21000) == HB_ERR_NOT_FOUND);
    REQUIRE(!undo.id[0]);
    REQUIRE(hb_vault_get(v, id, &host) == HB_OK && hb_obj_tombstone(host));
    hb_obj_free(host);
    hb_vault_close(v);
    puts("Host save: keep-existing, metadata failure, cleanup failure, same-ID retry and durable erasure, exact live key lookup, timed delete/restore: OK");
    return 0;
}
