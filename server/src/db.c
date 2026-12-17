#include "manage.h"

#include <string.h>

#define HB_SRV_OK        0
#define HB_SRV_NOT_FOUND 1

/* ============================ schema ============================ */

static const char *SCHEMA =
    "PRAGMA journal_mode=WAL;"
    "CREATE TABLE IF NOT EXISTS team_vaults(id TEXT PRIMARY KEY,owner TEXT NOT NULL,owner_key TEXT NOT NULL,revision INTEGER NOT NULL,epoch INTEGER NOT NULL,packet TEXT NOT NULL);"
    "CREATE TABLE IF NOT EXISTS team_members(team TEXT NOT NULL,account TEXT NOT NULL,role TEXT NOT NULL,PRIMARY KEY(team,account));"
    "CREATE INDEX IF NOT EXISTS team_member_account ON team_members(account);"
    "CREATE TABLE IF NOT EXISTS accounts("
    " id TEXT PRIMARY KEY,"
    " email TEXT UNIQUE NOT NULL,"
    " auth_hash TEXT NOT NULL,"
    " kdf_salt TEXT NOT NULL, kdf_ops INTEGER NOT NULL,"
    " kdf_mem INTEGER NOT NULL,"
    " wrapped_vk_pw TEXT NOT NULL,"
    " rc_hash TEXT NOT NULL, wrapped_vk_rc TEXT NOT NULL,"
    " totp_secret BLOB, totp_enabled INTEGER NOT NULL DEFAULT 0,"
    " totp_last_step INTEGER NOT NULL DEFAULT -1,"
    " fail_count INTEGER NOT NULL DEFAULT 0,"
    " locked_until INTEGER NOT NULL DEFAULT 0,"
    " created INTEGER NOT NULL);"
    "CREATE TABLE IF NOT EXISTS devices("
    " id TEXT PRIMARY KEY, account_id TEXT NOT NULL,"
    " name TEXT, platform TEXT,"
    " created INTEGER NOT NULL, last_seen INTEGER NOT NULL DEFAULT 0,"
    " revoked INTEGER NOT NULL DEFAULT 0, wipe INTEGER NOT NULL DEFAULT 0);"
    "CREATE TABLE IF NOT EXISTS tokens("
    " hash TEXT PRIMARY KEY, device_id TEXT NOT NULL,"
    " account_id TEXT NOT NULL, created INTEGER NOT NULL);"
    "CREATE TABLE IF NOT EXISTS objects("
    " account_id TEXT NOT NULL, id TEXT NOT NULL, type TEXT NOT NULL,"
    " seq INTEGER NOT NULL, blob BLOB NOT NULL, updated_at INTEGER NOT NULL,"
    " PRIMARY KEY(account_id, id));"
    "CREATE INDEX IF NOT EXISTS objects_seq ON objects(account_id, seq);"
    "CREATE TABLE IF NOT EXISTS account_seq("
    " account_id TEXT PRIMARY KEY, last_seq INTEGER NOT NULL);"
    "CREATE TABLE IF NOT EXISTS recovery("
    " hash TEXT PRIMARY KEY, account_id TEXT NOT NULL,"
    " expires INTEGER NOT NULL);"
    "CREATE TABLE IF NOT EXISTS shares("
    " share_id TEXT PRIMARY KEY,"
    " account_id TEXT NOT NULL, owner_device TEXT NOT NULL,"
    " meta BLOB NOT NULL, created INTEGER NOT NULL,"
    " guest_expires INTEGER NOT NULL,"
    " ended INTEGER NOT NULL DEFAULT 0, ended_reason TEXT,"
    " pake_fails INTEGER NOT NULL DEFAULT 0,"
    " locked INTEGER NOT NULL DEFAULT 0);";

sqlite3 *hbd_open(const char *dir, GError **err)
{
    g_autofree char *path = g_build_filename(dir, "harbor-server.db", NULL);
    sqlite3 *db = NULL;
    if (sqlite3_open(path, &db) != SQLITE_OK) {
        g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED,
                    "sqlite open %s: %s", path, sqlite3_errmsg(db));
        sqlite3_close(db);
        return NULL;
    }
    sqlite3_busy_timeout(db, 5000);
    if (sqlite3_exec(db, SCHEMA, NULL, NULL, NULL) != SQLITE_OK) {
        g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED, "schema: %s",
                    sqlite3_errmsg(db));
        sqlite3_close(db);
        return NULL;
    }
    if (!hbm_migrate(db, err)) { sqlite3_close(db); return NULL; }
    return db;
}

static sqlite3_stmt *prep(sqlite3 *db, const char *sql)
{
    sqlite3_stmt *st = NULL;
    sqlite3_prepare_v2(db, sql, -1, &st, NULL);
    return st;
}

/* Version || nonce || XChaCha20-Poly1305 ciphertext and tag. */
enum {
    PREFIX = 1 + crypto_aead_xchacha20poly1305_ietf_NPUBBYTES,
    OVERHEAD = PREFIX + crypto_aead_xchacha20poly1305_ietf_ABYTES
};

static bool auth_crypt(hb_srv *srv, const char *id, bool seal,
                       const uint8_t *src, size_t len, uint8_t *dst)
{
    uint8_t key[32];
    if (!seal && (len < OVERHEAD || src[0] != 1)) return false;
    if (crypto_kdf_derive_from_key(key, sizeof key, id ? 1 : 2,
                                   "hb2fa001", srv->secret) != 0) return false;
    const uint8_t *ad = (const uint8_t *)(id ? id : "admin_security");
    size_t n = strlen((const char *)ad);
    int rc;
    if (seal) {
        dst[0] = 1;
        randombytes_buf(dst + 1, PREFIX - 1);
        rc = crypto_aead_xchacha20poly1305_ietf_encrypt(
            dst + PREFIX, NULL, src, len, ad, n, NULL, dst + 1, key);
    } else {
        rc = crypto_aead_xchacha20poly1305_ietf_decrypt(
            dst, NULL, NULL, src + PREFIX, len - PREFIX, ad, n, src + 1, key);
    }
    sodium_memzero(key, sizeof key);
    return rc == 0;
}

bool hbd_admin_save(hb_srv *srv, const char *text)
{
    size_t n = strlen(text);
    g_autofree uint8_t *buf = g_malloc(n + OVERHEAD);
    if (!auth_crypt(srv, NULL, true, (const uint8_t *)text, n, buf)) return false;
    g_autofree char *encoded = hbu_b64_encode(buf, n + OVERHEAD);
    return encoded && hbm_set(srv->db, "admin_security", encoded);
}

char *hbd_admin_open(hb_srv *srv, const char *encoded)
{
    size_t n = 0;
    g_autofree uint8_t *buf = hbu_b64_decode(encoded, &n);
    if (!buf || n <= OVERHEAD) return NULL;
    g_autofree uint8_t *text = g_malloc0(n - OVERHEAD + 1);
    if (!auth_crypt(srv, NULL, false, buf, n, text)) return NULL;
    return (char *)g_steal_pointer(&text);
}

static bool migrate_factors(hb_srv *srv, bool legacy)
{
    sqlite3 *db = srv->db;
    sqlite3_stmt *rows = prep(db, "SELECT id,totp_secret,totp_enabled,totp_last_step"
                                  " FROM accounts WHERE totp_secret IS NOT NULL OR totp_enabled");
    if (!rows) return false;
    int rc;
    while ((rc = sqlite3_step(rows)) == SQLITE_ROW) {
        const char *id = (const char *)sqlite3_column_text(rows, 0);
        const uint8_t *blob = sqlite3_column_blob(rows, 1);
        int n = sqlite3_column_bytes(rows, 1);
        if (!id || !blob) break;
        if (legacy && n == 20) {
            if (hbd_acct_set_totp(srv, id, blob, true, sqlite3_column_int(rows, 2),
                                  sqlite3_column_int64(rows, 3)) != 0) break;
        } else {
            uint8_t raw[20];
            bool ok = n == 20 + OVERHEAD && auth_crypt(srv, id, false, blob, n, raw);
            sodium_memzero(raw, sizeof raw);
            if (!ok) break;
        }
    }
    sqlite3_finalize(rows);
    if (rc != SQLITE_DONE) return false;
    g_autofree char *admin = NULL;
    if (!hbm_get(db, "admin_security", &admin)) return false;
    if (!admin) return true;
    if (legacy && admin[0] == '{') {
        bool ok = hbd_admin_save(srv, admin);
        sodium_memzero(admin, strlen(admin));
        return ok;
    }
    g_autofree char *text = hbd_admin_open(srv, admin);
    if (!text) return false;
    sodium_memzero(text, strlen(text));
    return true;
}

bool hbd_protect_auth(hb_srv *srv)
{
    sqlite3 *db = srv->db;
    g_autofree char *version = NULL;
    if (sqlite3_exec(db, "PRAGMA secure_delete=ON; BEGIN IMMEDIATE", NULL, NULL, NULL)
        != SQLITE_OK) return false;
    bool ok = hbm_get(db, "auth_storage", &version);
    bool clean = g_strcmp0(version, "v1") == 0;
    ok = ok && (!version || clean || !strcmp(version, "cleanup")) &&
         migrate_factors(srv, !version);
    if (ok && !version) ok = hbm_set(db, "auth_storage", "cleanup");
    if (!hbm_finish(db, ok)) return false;
    if (clean) return true;
    /* Retry cleanup on restart if interrupted after the migration commit. */
    return sqlite3_exec(db, "VACUUM", NULL, NULL, NULL) == SQLITE_OK &&
           sqlite3_wal_checkpoint_v2(db, NULL, SQLITE_CHECKPOINT_TRUNCATE,
                                     NULL, NULL) == SQLITE_OK &&
           hbm_set(db, "auth_storage", "v1");
}

/* ============================ accounts ============================ */

static int acct_lookup(hb_srv *srv, const char *value, bool email, HbAcct **out)
{
    const char *columns = "SELECT id,email,auth_hash,kdf_salt,kdf_ops,kdf_mem,wrapped_vk_pw,"
            "rc_hash,wrapped_vk_rc,totp_secret,totp_enabled,totp_last_step,"
            "fail_count,locked_until,created,disabled FROM accounts WHERE ";
    g_autofree char *sql = g_strconcat(columns, email ? "email=?" : "id=?", NULL);
    sqlite3_stmt *st = prep(srv->db, sql);
    HbAcct *a;
    *out = NULL;
    if (!st) return -2;
    sqlite3_bind_text(st, 1, value, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    if (rc != SQLITE_ROW) {
        sqlite3_finalize(st);
        return rc == SQLITE_DONE ? HB_SRV_NOT_FOUND : -2;
    }
    a = g_new0(HbAcct, 1);
    a->id = g_strdup((const char *)sqlite3_column_text(st, 0));
    a->email = g_strdup((const char *)sqlite3_column_text(st, 1));
    a->auth_hash = g_strdup((const char *)sqlite3_column_text(st, 2));
    a->kdf_salt = g_strdup((const char *)sqlite3_column_text(st, 3));
    a->kdf_ops = sqlite3_column_int64(st, 4);
    a->kdf_mem = sqlite3_column_int64(st, 5);
    a->wrapped_vk_pw = g_strdup((const char *)sqlite3_column_text(st, 6));
    a->rc_hash = g_strdup((const char *)sqlite3_column_text(st, 7));
    a->wrapped_vk_rc = g_strdup((const char *)sqlite3_column_text(st, 8));
    a->totp_enabled = sqlite3_column_int(st, 10) != 0;
    if (a->totp_enabled || sqlite3_column_type(st, 9) != SQLITE_NULL) {
        const uint8_t *blob = sqlite3_column_blob(st, 9);
        if (!blob || !a->id || sqlite3_column_bytes(st, 9) != 20 + OVERHEAD ||
            !auth_crypt(srv, a->id, false, blob, 20 + OVERHEAD, a->totp_secret)) {
            sqlite3_finalize(st);
            hbd_acct_free(a);
            return -2;
        }
        a->totp_pending = true;
    }
    a->totp_last_step = sqlite3_column_int64(st, 11);
    a->fail_count = sqlite3_column_int(st, 12);
    a->locked_until = sqlite3_column_int64(st, 13);
    a->created = sqlite3_column_int64(st, 14);
    a->disabled = sqlite3_column_int(st, 15) != 0;
    sqlite3_finalize(st);
    *out = a;
    return 0;
}

int hbd_acct_by_id(hb_srv *srv, const char *id, HbAcct **out)
{
    return acct_lookup(srv, id, false, out);
}

int hbd_acct_by_email(hb_srv *srv, const char *email, HbAcct **out)
{
    return acct_lookup(srv, email, true, out);
}

void hbd_acct_free(HbAcct *a)
{
    if (!a) return;
    g_free(a->id); g_free(a->email); g_free(a->auth_hash);
    g_free(a->kdf_salt); g_free(a->wrapped_vk_pw);
    g_free(a->rc_hash); g_free(a->wrapped_vk_rc);
    sodium_memzero(a->totp_secret, sizeof a->totp_secret);
    g_free(a);
}

int hbd_acct_insert(sqlite3 *db, const HbAcct *a)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO accounts(id,email,auth_hash,kdf_salt,kdf_ops,kdf_mem,"
            "wrapped_vk_pw,rc_hash,wrapped_vk_rc,created)"
            " VALUES(?,?,?,?,?,?,?,?,?,?)");
    int rc;
    sqlite3_bind_text(st, 1, a->id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, a->email, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, a->auth_hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, a->kdf_salt, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 5, a->kdf_ops);
    sqlite3_bind_int64(st, 6, a->kdf_mem);
    sqlite3_bind_text(st, 7, a->wrapped_vk_pw, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 8, a->rc_hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 9, a->wrapped_vk_rc, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 10, a->created);
    rc = sqlite3_step(st);
    int extended = sqlite3_extended_errcode(db);
    sqlite3_finalize(st);
    if (rc == SQLITE_DONE) return 0;
    return extended == SQLITE_CONSTRAINT_UNIQUE || extended == SQLITE_CONSTRAINT_PRIMARYKEY ? 2 : -1;
}

int hbd_acct_set_lock(sqlite3 *db, const char *id, int fail, int64_t until)
{
    sqlite3_stmt *st = prep(
        db, "UPDATE accounts SET fail_count=?,locked_until=? WHERE id=?");
    int rc;
    sqlite3_bind_int(st, 1, fail);
    sqlite3_bind_int64(st, 2, until);
    sqlite3_bind_text(st, 3, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_acct_set_auth(sqlite3 *db, const char *id, const char *auth_hash,
                    const char *salt, int64_t ops, int64_t mem,
                    const char *wrapped_vk_pw)
{
    sqlite3_stmt *st = prep(
        db, "UPDATE accounts SET auth_hash=?,kdf_salt=?,kdf_ops=?,kdf_mem=?,"
            "wrapped_vk_pw=? WHERE id=?");
    int rc;
    sqlite3_bind_text(st, 1, auth_hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, salt, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 3, ops);
    sqlite3_bind_int64(st, 4, mem);
    sqlite3_bind_text(st, 5, wrapped_vk_pw, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 6, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_acct_set_rc(sqlite3 *db, const char *id, const char *rc_hash,
                    const char *wrapped_vk_rc)
{
    sqlite3_stmt *st = prep(
        db, "UPDATE accounts SET rc_hash=?,wrapped_vk_rc=? WHERE id=?");
    int rc;
    sqlite3_bind_text(st, 1, rc_hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, wrapped_vk_rc, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_acct_set_totp(hb_srv *srv, const char *id, const uint8_t secret[20],
                    bool pending, bool enabled, int64_t last_step)
{
    sqlite3_stmt *st = prep(
        srv->db, "UPDATE accounts SET totp_secret=?,totp_enabled=?,"
            "totp_last_step=? WHERE id=?");
    int rc;
    uint8_t blob[20 + OVERHEAD];
    if (!st) return -1;
    if (pending) {
        if (!id || !secret || !auth_crypt(srv, id, true, secret, 20, blob) ||
            sqlite3_bind_blob(st, 1, blob, sizeof blob, SQLITE_TRANSIENT) != SQLITE_OK) {
            sqlite3_finalize(st);
            return -1;
        }
    } else
        sqlite3_bind_null(st, 1);
    sqlite3_bind_int(st, 2, enabled ? 1 : 0);
    sqlite3_bind_int64(st, 3, last_step);
    sqlite3_bind_text(st, 4, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

/* ============================ devices ============================ */

int hbd_device_add(sqlite3 *db, const char *id, const char *acct,
                   const char *name, const char *platform)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO devices(id,account_id,name,platform,created,last_seen)"
            " VALUES(?,?,?,?,?,?)");
    int64_t now = hbu_now_ms();
    int rc;
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, name, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, platform, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 5, now);
    sqlite3_bind_int64(st, 6, now);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_device_by_id(sqlite3 *db, const char *id, char **acct_out,
                     bool *revoked, bool *wipe)
{
    sqlite3_stmt *st = prep(
        db, "SELECT account_id,revoked,wipe FROM devices WHERE id=?");
    int found = HB_SRV_NOT_FOUND;
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    if (rc == SQLITE_ROW) {
        if (acct_out)
            *acct_out = g_strdup((const char *)sqlite3_column_text(st, 0));
        if (revoked) *revoked = sqlite3_column_int(st, 1) != 0;
        if (wipe) *wipe = sqlite3_column_int(st, 2) != 0;
        found = 0;
    }
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) found = -2;
    sqlite3_finalize(st);
    return found;
}

GArray *hbd_devices_list(sqlite3 *db, const char *acct)
{
    sqlite3_stmt *st = prep(
        db, "SELECT id,name,platform,created,last_seen FROM devices"
            " WHERE account_id=? AND revoked=0 ORDER BY created");
    GArray *arr = g_array_new(FALSE, TRUE, sizeof(HbDevice));
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        HbDevice d = {0};
        d.id = g_strdup((const char *)sqlite3_column_text(st, 0));
        d.name = g_strdup((const char *)sqlite3_column_text(st, 1));
        d.platform = g_strdup((const char *)sqlite3_column_text(st, 2));
        d.created = sqlite3_column_int64(st, 3);
        d.last_seen = sqlite3_column_int64(st, 4);
        g_array_append_val(arr, d);
    }
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) { hbd_devices_free(arr); return NULL; }
    return arr;
}

void hbd_devices_free(GArray *arr)
{
    if (!arr) return;
    for (guint i = 0; i < arr->len; i++) {
        HbDevice *d = &g_array_index(arr, HbDevice, i);
        g_free(d->id); g_free(d->name); g_free(d->platform);
    }
    g_array_free(arr, TRUE);
}

int hbd_device_revoke(sqlite3 *db, const char *acct, const char *id, bool wipe)
{
    sqlite3_stmt *st = prep(
        db, "UPDATE devices SET revoked=1,wipe=? WHERE account_id=? AND id=?");
    int rc, changed;
    sqlite3_bind_int(st, 1, wipe ? 1 : 0);
    sqlite3_bind_text(st, 2, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    changed = sqlite3_changes(db);
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) return -2;
    if (changed == 0) return HB_SRV_NOT_FOUND;
    return 0;
}

int hbd_device_touch(sqlite3 *db, const char *id, int64_t now_ms)
{
    sqlite3_stmt *st = prep(
        db, "UPDATE devices SET last_seen=? WHERE id=? AND last_seen<?");
    int rc;
    sqlite3_bind_int64(st, 1, now_ms);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 3, now_ms - 60000); /* 60 s 节流 */
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

/* ============================ tokens ============================ */

int hbd_token_add(sqlite3 *db, const char *hash, const char *device,
                  const char *acct, int64_t expires)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO tokens(hash,device_id,account_id,created,expires)"
            " VALUES(?,?,?,?,?)");
    int rc;
    sqlite3_bind_text(st, 1, hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, device, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 4, hbu_now_ms());
    sqlite3_bind_int64(st, 5, expires);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_token_lookup(sqlite3 *db, const char *hash, char **device_out,
                     char **acct_out)
{
    sqlite3_stmt *st = prep(
        db, "SELECT device_id,account_id FROM tokens WHERE hash=? AND (expires=0 OR expires>?)");
    int found = HB_SRV_NOT_FOUND;
    sqlite3_bind_text(st, 1, hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 2, hbu_now_ms());
    int rc = sqlite3_step(st);
    if (rc == SQLITE_ROW) {
        *device_out = g_strdup((const char *)sqlite3_column_text(st, 0));
        *acct_out = g_strdup((const char *)sqlite3_column_text(st, 1));
        found = 0;
    }
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) found = -2;
    sqlite3_finalize(st);
    return found;
}

int hbd_recovery_add(sqlite3 *db, const char *hash, const char *acct,
                     int64_t expires)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO recovery(hash,account_id,expires) VALUES(?,?,?)");
    int rc;
    sqlite3_bind_text(st, 1, hash, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 3, expires);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_recovery_lookup(sqlite3 *db, const char *hash, char **acct_out)
{
    sqlite3_stmt *st = prep(
        db, "SELECT account_id,expires FROM recovery WHERE hash=?");
    int found = HB_SRV_NOT_FOUND;
    sqlite3_bind_text(st, 1, hash, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    if (rc == SQLITE_ROW) {
        if (sqlite3_column_int64(st, 1) > hbu_now_ms()) {
            *acct_out = g_strdup((const char *)sqlite3_column_text(st, 0));
            found = 0;
        }
    }
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) found = -2;
    sqlite3_finalize(st);
    return found;
}

int hbd_recovery_del(sqlite3 *db, const char *hash)
{
    sqlite3_stmt *st = prep(db, "DELETE FROM recovery WHERE hash=?");
    int rc;
    sqlite3_bind_text(st, 1, hash, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE && sqlite3_changes(db) == 1 ? 0 : -1;
}

/* ============================ objects ============================ */

GArray *hbd_objects_since(sqlite3 *db, const char *acct, int64_t since,
                          int64_t limit)
{
    sqlite3_stmt *st = prep(
        db, "SELECT id,type,seq,blob,updated_at FROM objects"
            " WHERE account_id=? AND seq>? ORDER BY seq LIMIT ?");
    GArray *arr = g_array_new(FALSE, TRUE, sizeof(HbObject));
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 2, since);
    sqlite3_bind_int64(st, 3, limit);
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        HbObject o = {0};
        o.id = g_strdup((const char *)sqlite3_column_text(st, 0));
        o.type = g_strdup((const char *)sqlite3_column_text(st, 1));
        o.seq = sqlite3_column_int64(st, 2);
        o.blob_n = sqlite3_column_bytes(st, 3);
        o.blob = g_memdup2(sqlite3_column_blob(st, 3), o.blob_n);
        o.updated_at = sqlite3_column_int64(st, 4);
        g_array_append_val(arr, o);
    }
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) { hbd_objects_free(arr); return NULL; }
    return arr;
}

void hbd_objects_free(GArray *arr)
{
    if (!arr) return;
    for (guint i = 0; i < arr->len; i++) {
        HbObject *o = &g_array_index(arr, HbObject, i);
        g_free(o->id); g_free(o->type); g_free(o->blob);
    }
    g_array_free(arr, TRUE);
}

int64_t hbd_object_seq(sqlite3 *db, const char *acct, const char *id)
{
    sqlite3_stmt *st = prep(db, "SELECT seq FROM objects WHERE account_id=? AND id=?");
    int64_t seq = -1;
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    if (rc == SQLITE_ROW) seq = sqlite3_column_int64(st, 0);
    else if (rc != SQLITE_DONE) seq = -2;
    sqlite3_finalize(st);
    return seq;
}

int hbd_object_get(sqlite3 *db, const char *acct, const char *id,
                   HbObject *out)
{
    sqlite3_stmt *st = prep(
        db, "SELECT id,type,seq,blob,updated_at FROM objects"
            " WHERE account_id=? AND id=?");
    int found = HB_SRV_NOT_FOUND;
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    if (sqlite3_step(st) == SQLITE_ROW) {
        memset(out, 0, sizeof *out);
        out->id = g_strdup((const char *)sqlite3_column_text(st, 0));
        out->type = g_strdup((const char *)sqlite3_column_text(st, 1));
        out->seq = sqlite3_column_int64(st, 2);
        out->blob_n = sqlite3_column_bytes(st, 3);
        out->blob = g_memdup2(sqlite3_column_blob(st, 3), out->blob_n);
        out->updated_at = sqlite3_column_int64(st, 4);
        found = 0;
    }
    sqlite3_finalize(st);
    return found;
}

int64_t hbd_seq_next(sqlite3 *db, const char *acct)
{
    sqlite3_stmt *st;
    int64_t seq = -1;
    int rc;
    /* All three statements belong to the caller's transaction. */
    st = prep(db, "INSERT OR IGNORE INTO account_seq(account_id,last_seq) VALUES(?,0)");
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st); sqlite3_finalize(st);
    if (rc != SQLITE_DONE) return -1;
    st = prep(db, "UPDATE account_seq SET last_seq=last_seq+1 WHERE account_id=?");
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st); sqlite3_finalize(st);
    if (rc != SQLITE_DONE) return -1;
    st = prep(db, "SELECT last_seq FROM account_seq WHERE account_id=?");
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    if (sqlite3_step(st) == SQLITE_ROW) seq = sqlite3_column_int64(st, 0);
    sqlite3_finalize(st);
    return seq > 0 ? seq : -1;
}

int hbd_object_put(sqlite3 *db, const char *acct, const char *id,
                   const char *type, int64_t seq, const uint8_t *blob,
                   size_t bn, int64_t updated_at)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO objects(account_id,id,type,seq,blob,updated_at)"
            " VALUES(?,?,?,?,?,?)"
            " ON CONFLICT(account_id,id) DO UPDATE SET"
            " type=excluded.type,seq=excluded.seq,blob=excluded.blob,"
            " updated_at=excluded.updated_at");
    int rc;
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, type, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 4, seq);
    sqlite3_bind_blob(st, 5, blob, (int)bn, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 6, updated_at);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

/* ============================ shares ============================ */

void hbd_share_free(HbShare *s)
{
    if (!s) return;
    g_free(s->share_id); g_free(s->account_id); g_free(s->owner_device);
    g_free(s->meta); g_free(s->ended_reason);
    memset(s, 0, sizeof *s);
}

int hbd_share_insert(sqlite3 *db, const HbShare *s)
{
    sqlite3_stmt *st = prep(
        db, "INSERT INTO shares(share_id,account_id,owner_device,meta,"
            "created,guest_expires) VALUES(?,?,?,?,?,?)");
    int rc;
    sqlite3_bind_text(st, 1, s->share_id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, s->account_id, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, s->owner_device, -1, SQLITE_TRANSIENT);
    sqlite3_bind_blob(st, 4, s->meta, (int)s->meta_n, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 5, s->created);
    sqlite3_bind_int64(st, 6, s->guest_expires);
    rc = sqlite3_step(st);
    int extended = sqlite3_extended_errcode(db);
    sqlite3_finalize(st);
    if (rc == SQLITE_DONE) return 0;
    if (extended == SQLITE_CONSTRAINT_UNIQUE || extended == SQLITE_CONSTRAINT_PRIMARYKEY) return 2;
    return -1;
}

static void share_row(sqlite3_stmt *st, HbShare *out)
{
    memset(out, 0, sizeof *out);
    out->share_id = g_strdup((const char *)sqlite3_column_text(st, 0));
    out->account_id = g_strdup((const char *)sqlite3_column_text(st, 1));
    out->owner_device = g_strdup((const char *)sqlite3_column_text(st, 2));
    out->meta_n = (size_t)sqlite3_column_bytes(st, 3);
    out->meta = g_memdup2(sqlite3_column_blob(st, 3), out->meta_n);
    out->created = sqlite3_column_int64(st, 4);
    out->guest_expires = sqlite3_column_int64(st, 5);
    out->ended = sqlite3_column_int(st, 6);
    out->ended_reason =
        g_strdup((const char *)sqlite3_column_text(st, 7));
    out->pake_fails = sqlite3_column_int(st, 8);
    out->locked = sqlite3_column_int(st, 9);
}

#define SHARE_COLS \
    "share_id,account_id,owner_device,meta,created,guest_expires," \
    "ended,ended_reason,pake_fails,locked"

int hbd_share_get(sqlite3 *db, const char *id, HbShare *out)
{
    sqlite3_stmt *st = prep(db, "SELECT " SHARE_COLS
                              " FROM shares WHERE share_id=?");
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    if (sqlite3_step(st) != SQLITE_ROW) {
        sqlite3_finalize(st);
        return HB_SRV_NOT_FOUND;
    }
    share_row(st, out);
    sqlite3_finalize(st);
    return 0;
}

GArray *hbd_share_list(sqlite3 *db, const char *acct)
{
    sqlite3_stmt *st = prep(db, "SELECT " SHARE_COLS " FROM shares"
                              " WHERE account_id=? AND ended=0"
                              " ORDER BY created");
    GArray *a = g_array_new(FALSE, TRUE, sizeof(HbShare));
    sqlite3_bind_text(st, 1, acct, -1, SQLITE_TRANSIENT);
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        HbShare s;
        share_row(st, &s);
        g_array_append_val(a, s);
    }
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) { hbd_shares_free(a); return NULL; }
    return a;
}

void hbd_shares_free(GArray *arr)
{
    guint i;
    if (!arr) return;
    for (i = 0; i < arr->len; i++)
        hbd_share_free(&g_array_index(arr, HbShare, i));
    g_array_free(arr, TRUE);
}

int hbd_share_set_meta(sqlite3 *db, const char *id,
                       const uint8_t *meta, size_t n)
{
    sqlite3_stmt *st = prep(db, "UPDATE shares SET meta=?"
                              " WHERE share_id=?");
    int rc;
    sqlite3_bind_blob(st, 1, meta, (int)n, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_share_end(sqlite3 *db, const char *id, const char *reason)
{
    sqlite3_stmt *st = prep(db, "UPDATE shares SET ended=1,ended_reason=?"
                              " WHERE share_id=? AND ended=0");
    int rc;
    sqlite3_bind_text(st, 1, reason, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_share_guest_reset(sqlite3 *db, const char *id, int64_t exp)
{
    sqlite3_stmt *st = prep(db, "UPDATE shares SET guest_expires=?,"
                              " pake_fails=0,locked=0 WHERE share_id=?");
    int rc;
    sqlite3_bind_int64(st, 1, exp);
    sqlite3_bind_text(st, 2, id, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    return rc == SQLITE_DONE ? 0 : -1;
}

int hbd_share_pake_fail(sqlite3 *db, const char *id, int *locked_out)
{
    sqlite3_stmt *st;
    int fails = -1, locked = 0;
    st = prep(db, "UPDATE shares SET pake_fails=pake_fails+1"
                " WHERE share_id=?");
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_finalize(st);
    st = prep(db, "SELECT pake_fails,locked FROM shares WHERE share_id=?");
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    if (sqlite3_step(st) == SQLITE_ROW) {
        fails = sqlite3_column_int(st, 0);
        locked = sqlite3_column_int(st, 1);
    }
    sqlite3_finalize(st);
    if (fails >= 5 && !locked) {
        locked = 1;
        st = prep(db, "UPDATE shares SET locked=1 WHERE share_id=?");
        sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
        sqlite3_step(st);
        sqlite3_finalize(st);
    }
    if (locked_out) *locked_out = locked;
    return fails;
}

int hbd_share_end_all(sqlite3 *db)
{
    return sqlite3_exec(db,
        "UPDATE shares SET ended=1,ended_reason='owner_gone' WHERE ended=0",
        NULL, NULL, NULL) == SQLITE_OK
               ? 0
               : -1;
}

char *hbd_device_name(sqlite3 *db, const char *id)
{
    sqlite3_stmt *st = prep(db, "SELECT name FROM devices WHERE id=?");
    char *out = NULL;
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    if (sqlite3_step(st) == SQLITE_ROW)
        out = g_strdup((const char *)sqlite3_column_text(st, 0));
    sqlite3_finalize(st);
    if (!out) out = g_strdup("");
    return out;
}
