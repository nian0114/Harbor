#include "manage.h"
#include <string.h>

static sqlite3_stmt *prepare(sqlite3 *db, const char *sql)
{
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &st, NULL) != SQLITE_OK) return NULL;
    return st;
}

static bool column(sqlite3 *db, const char *table, const char *name)
{
    g_autofree char *sql = g_strdup_printf("PRAGMA table_info(%s)", table);
    sqlite3_stmt *st = prepare(db, sql);
    bool found = false;
    while (sqlite3_step(st) == SQLITE_ROW)
        if (!g_strcmp0((const char *)sqlite3_column_text(st, 1), name)) found = true;
    sqlite3_finalize(st); return found;
}

bool hbm_finish(sqlite3 *db, bool ok)
{
    if (ok && sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK) return true;
    sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL); return false;
}

bool hbm_migrate(sqlite3 *db, GError **err)
{
    sqlite3_stmt *st = prepare(db, "PRAGMA user_version");
    int version = sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int(st, 0) : -1;
    sqlite3_finalize(st);
    bool ok = version >= 0 && version <= 2 && sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL) == SQLITE_OK;
    if (ok && !column(db, "accounts", "disabled"))
        ok = sqlite3_exec(db, "ALTER TABLE accounts ADD COLUMN disabled INTEGER NOT NULL DEFAULT 0", NULL, NULL, NULL) == SQLITE_OK;
    if (ok && !column(db, "tokens", "expires"))
        ok = sqlite3_exec(db, "ALTER TABLE tokens ADD COLUMN expires INTEGER NOT NULL DEFAULT 0", NULL, NULL, NULL) == SQLITE_OK;
    if (ok) ok = sqlite3_exec(db,
        "CREATE TABLE IF NOT EXISTS server_settings(name TEXT PRIMARY KEY,value TEXT NOT NULL);"
        "CREATE TABLE IF NOT EXISTS admin_audit(id INTEGER PRIMARY KEY AUTOINCREMENT,at INTEGER NOT NULL,action TEXT NOT NULL,account_id TEXT,detail TEXT NOT NULL,ip TEXT NOT NULL);"
        "CREATE INDEX IF NOT EXISTS audit_at ON admin_audit(at);"
        "PRAGMA user_version=2;", NULL, NULL, NULL) == SQLITE_OK;
    if (!hbm_finish(db, ok)) {
        g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED, "account administration migration failed: %s", sqlite3_errmsg(db)); return false;
    }
    return true;
}

bool hbm_get(sqlite3 *db, const char *name, char **value)
{
    *value = NULL;
    sqlite3_stmt *st = prepare(db, "SELECT value FROM server_settings WHERE name=?");
    sqlite3_bind_text(st, 1, name, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    if (rc == SQLITE_ROW) *value = g_strdup((const char *)sqlite3_column_text(st, 0));
    sqlite3_finalize(st); return rc == SQLITE_ROW || rc == SQLITE_DONE;
}

bool hbm_set(sqlite3 *db, const char *name, const char *value)
{
    sqlite3_stmt *st = prepare(db, "INSERT INTO server_settings(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value");
    sqlite3_bind_text(st, 1, name, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, value, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st); sqlite3_finalize(st); return rc == SQLITE_DONE;
}

int hbm_registration_open(sqlite3 *db)
{
    g_autofree char *value = NULL;
    if (!hbm_get(db, "registration_open", &value)) return -1;
    return g_strcmp0(value, "false") != 0;
}

int hbm_account_enabled(sqlite3 *db, const char *id)
{
    sqlite3_stmt *st = prepare(db, "SELECT disabled FROM accounts WHERE id=?");
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st), result = -1;
    if (rc == SQLITE_ROW) result = sqlite3_column_int(st, 0) ? 0 : 1;
    else if (rc == SQLITE_DONE) result = 0;
    sqlite3_finalize(st); return result;
}

bool hbm_audit(hb_srv *srv, SoupServerMessage *msg, const char *action,
               const char *account, const char *detail)
{
    g_autofree char *ip = NULL;
    GSocketAddress *ra = msg ? soup_server_message_get_remote_address(msg) : NULL;
    if (ra && G_IS_INET_SOCKET_ADDRESS(ra)) ip = g_inet_address_to_string(g_inet_socket_address_get_address(G_INET_SOCKET_ADDRESS(ra)));
    sqlite3_stmt *st = prepare(srv->db, "INSERT INTO admin_audit(at,action,account_id,detail,ip) VALUES(?,?,?,?,?)");
    sqlite3_bind_int64(st, 1, hbu_now_ms());
    sqlite3_bind_text(st, 2, action, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, account, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, detail ? detail : "", -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 5, ip ? ip : "local", -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st); sqlite3_finalize(st); return rc == SQLITE_DONE;
}

static bool execute(sqlite3 *db, const char *sql, const char *account, const char *extra)
{
    sqlite3_stmt *st = prepare(db, sql);
    sqlite3_bind_text(st, 1, account, -1, SQLITE_TRANSIENT);
    if (extra) sqlite3_bind_text(st, 2, extra, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st); sqlite3_finalize(st); return rc == SQLITE_DONE;
}

bool hbm_revoke_devices(sqlite3 *db, const char *account, const char *except)
{
    return execute(db, "UPDATE devices SET revoked=1 WHERE account_id=? AND id<>?", account, except ? except : "") &&
           execute(db, "UPDATE shares SET ended=1,ended_reason='owner_gone' WHERE account_id=?", account, NULL);
}

void hbm_notify_account(hb_srv *srv, const char *account, const char *except)
{
    sqlite3_stmt *st = prepare(srv->db, "SELECT id FROM devices WHERE account_id=? AND id<>?");
    sqlite3_bind_text(st, 1, account, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, except ? except : "", -1, SQLITE_TRANSIENT);
    while (sqlite3_step(st) == SQLITE_ROW) hb_ws_notify_revoked(srv, (const char *)sqlite3_column_text(st, 0), false);
    sqlite3_finalize(st);
    relay_revoke_account(srv, account);
}

static void failure(SoupServerMessage *msg)
{
    hbu_error(msg, 500, "server_error", "account administration storage failed", NULL);
}

static void respond(SoupServerMessage *msg, JsonObject *o)
{
    JsonNode *n = json_node_new(JSON_NODE_OBJECT); json_node_set_object(n, o);
    g_autofree char *text = json_to_string(n, FALSE); json_node_free(n);
    hbu_respond_json(msg, 200, text);
}

static int page_offset(GHashTable *query)
{
    const char *s = query ? g_hash_table_lookup(query, "offset") : NULL;
    if (!s) return 0;
    char *end; gint64 n = g_ascii_strtoll(s, &end, 10);
    return *end || n < 0 || n > G_MAXINT ? -1 : (int)n;
}

static void account_list(hb_srv *srv, SoupServerMessage *msg, GHashTable *query)
{
    int offset = page_offset(query);
    const char *q = query ? g_hash_table_lookup(query, "q") : NULL;
    if (offset < 0 || (q && strlen(q) > 254)) { hbu_error(msg, 400, "bad_request", "invalid query", NULL); return; }
    sqlite3_stmt *st = prepare(srv->db,
        "SELECT a.id,a.email,a.created,a.disabled,a.totp_enabled,"
        "(SELECT count(*) FROM devices d WHERE d.account_id=a.id AND d.revoked=0),"
        "(SELECT count(*) FROM objects o WHERE o.account_id=a.id),"
        "(SELECT coalesce(sum(length(blob)),0) FROM objects o WHERE o.account_id=a.id),"
        "(SELECT coalesce(max(last_seen),0) FROM devices d WHERE d.account_id=a.id)"
        " FROM accounts a WHERE instr(lower(a.email),lower(?))>0 ORDER BY a.created DESC,a.id LIMIT 51 OFFSET ?");
    sqlite3_bind_text(st, 1, q ? q : "", -1, SQLITE_TRANSIENT); sqlite3_bind_int(st, 2, offset);
    JsonObject *o = json_object_new(); JsonArray *rows = json_array_new(); int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        JsonObject *r = json_object_new();
        json_object_set_string_member(r, "id", (const char *)sqlite3_column_text(st, 0));
        json_object_set_string_member(r, "email", (const char *)sqlite3_column_text(st, 1));
        const char *fields[] = {"created", "disabled", "totp_enabled", "devices", "objects", "bytes", "last_seen"};
        for (int i = 0; i < 7; i++) {
            if (i == 1 || i == 2) json_object_set_boolean_member(r, fields[i], sqlite3_column_int(st, i + 2) != 0);
            else json_object_set_int_member(r, fields[i], sqlite3_column_int64(st, i + 2));
        }
        json_array_add_object_element(rows, r);
    }
    sqlite3_finalize(st);
    bool more = json_array_get_length(rows) > 50;
    if (more) json_array_remove_element(rows, 50);
    json_object_set_array_member(o, "accounts", rows);
    json_object_set_boolean_member(o, "more", more);
    json_object_set_int_member(o, "offset", offset);
    if (rc == SQLITE_DONE) respond(msg, o); else failure(msg);
    json_object_unref(o);
}

void hbm_accounts(hb_srv *srv, SoupServerMessage *msg, const char *path, GHashTable *query)
{
    const char *method = soup_server_message_get_method(msg);
    if (!strcmp(path, "/admin/api/accounts") && !strcmp(method, "GET")) { account_list(srv, msg, query); return; }
    if (!g_str_has_prefix(path, "/admin/api/accounts/")) { hbu_error(msg, 405, "bad_request", "method not allowed", NULL); return; }
    const char *start = path + strlen("/admin/api/accounts/");
    g_auto(GStrv) parts = g_strsplit(start, "/", -1);
    if (!hbu_valid_id(parts[0])) { hbu_error(msg, 400, "bad_request", "invalid account id", NULL); return; }
    HbAcct *a = NULL;
    int found = hbd_acct_by_id(srv->db, parts[0], &a);
    if (found != 0) { if (found < 0) failure(msg); else hbu_error(msg, 404, "not_found", "account not found", NULL); return; }
    if (!parts[1] && !strcmp(method, "GET")) {
        GArray *ds = hbd_devices_list(srv->db, a->id);
        if (!ds) { failure(msg); hbd_acct_free(a); return; }
        JsonObject *o = json_object_new(); JsonArray *devices = json_array_new();
        for (guint i = 0; i < ds->len; i++) {
            HbDevice *d = &g_array_index(ds, HbDevice, i); JsonObject *item = json_object_new();
            json_object_set_string_member(item, "id", d->id); json_object_set_string_member(item, "name", d->name ? d->name : "");
            json_object_set_string_member(item, "platform", d->platform ? d->platform : "");
            json_object_set_int_member(item, "last_seen", d->last_seen); json_array_add_object_element(devices, item);
        }
        json_object_set_array_member(o, "devices", devices); respond(msg, o); json_object_unref(o); hbd_devices_free(ds); hbd_acct_free(a); return;
    }
    const char *action = parts[1];
    if (!action || parts[2] || strcmp(method, "POST") ||
        (strcmp(action, "disable") && strcmp(action, "enable") && strcmp(action, "revoke") && strcmp(action, "delete"))) {
        hbu_error(msg, 404, "not_found", "unknown account action", NULL); hbd_acct_free(a); return;
    }
    JsonObject *body = hbu_body_json(msg);
    g_autofree char *event = NULL;
    GArray *deleted_devices = NULL;
    if (!strcmp(action, "delete") && g_strcmp0(hbu_jstr(body, "confirm_email"), a->email)) {
        hbu_error(msg, 400, "confirmation_required", "type the exact account email to confirm permanent deletion", NULL); goto out;
    }
    if (!strcmp(action, "delete")) {
        deleted_devices = hbd_devices_list(srv->db, a->id);
        if (!deleted_devices) { failure(msg); goto out; }
    }
    if (sqlite3_exec(srv->db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK) { failure(msg); goto out; }
    bool ok = true;
    if (!strcmp(action, "disable")) ok = execute(srv->db, "UPDATE accounts SET disabled=1 WHERE id=?", a->id, NULL);
    if (!strcmp(action, "enable")) ok = execute(srv->db, "UPDATE accounts SET disabled=0,fail_count=0,locked_until=0 WHERE id=?", a->id, NULL);
    if (strcmp(action, "enable")) ok = ok && hbm_revoke_devices(srv->db, a->id, NULL);
    if (!strcmp(action, "delete")) {
        const char *tables[] = {"objects", "account_seq", "tokens", "recovery", "shares"};
        for (size_t i = 0; ok && i < G_N_ELEMENTS(tables); i++) {
            g_autofree char *sql = g_strdup_printf("DELETE FROM %s WHERE account_id=?", tables[i]);
            ok = execute(srv->db, sql, a->id, NULL);
        }
        ok = ok && execute(srv->db, "DELETE FROM devices WHERE account_id=?", a->id, NULL);
        ok = ok && execute(srv->db, "DELETE FROM team_members WHERE team IN (SELECT id FROM team_vaults WHERE owner=?)", a->id, NULL);
        ok = ok && execute(srv->db, "DELETE FROM team_vaults WHERE owner=?", a->id, NULL);
        ok = ok && execute(srv->db, "DELETE FROM team_members WHERE account=?", a->id, NULL);
        ok = ok && execute(srv->db, "DELETE FROM accounts WHERE id=?", a->id, NULL);
    }
    event = g_strconcat("account.", action, NULL);
    ok = ok && hbm_audit(srv, msg, event, a->id, a->email);
    if (!hbm_finish(srv->db, ok)) { failure(msg); goto out; }
    if (deleted_devices) {
        for (guint i = 0; i < deleted_devices->len; i++) hb_ws_notify_revoked(srv, g_array_index(deleted_devices, HbDevice, i).id, false);
        relay_revoke_account(srv, a->id);
    } else if (strcmp(action, "enable")) hbm_notify_account(srv, a->id, NULL);
    hbu_respond_json(msg, 200, "{}");
out:
    if (deleted_devices) hbd_devices_free(deleted_devices);
    if (body) json_object_unref(body);
    hbd_acct_free(a);
}

void hbm_policy(hb_srv *srv, SoupServerMessage *msg)
{
    JsonObject *o = hbu_body_json(msg);
    JsonNode *node = o ? json_object_get_member(o, "registration_open") : NULL;
    if (!node || !JSON_NODE_HOLDS_VALUE(node) || json_node_get_value_type(node) != G_TYPE_BOOLEAN) {
        hbu_error(msg, 400, "bad_request", "registration_open must be boolean", NULL);
    } else if (sqlite3_exec(srv->db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK) failure(msg);
    else {
        const char *value = json_node_get_boolean(node) ? "true" : "false";
        bool ok = hbm_set(srv->db, "registration_open", value) && hbm_audit(srv, msg, "registration.policy", NULL, value);
        if (!hbm_finish(srv->db, ok)) failure(msg); else hbu_respond_json(msg, 200, "{}");
    }
    if (o) json_object_unref(o);
}

void hbm_audit_list(hb_srv *srv, SoupServerMessage *msg, GHashTable *query)
{
    int offset = page_offset(query);
    if (offset < 0) { hbu_error(msg, 400, "bad_request", "invalid offset", NULL); return; }
    sqlite3_stmt *st = prepare(srv->db, "SELECT id,at,action,coalesce(account_id,''),detail,ip FROM admin_audit ORDER BY id DESC LIMIT 51 OFFSET ?");
    sqlite3_bind_int(st, 1, offset);
    JsonObject *o = json_object_new(); JsonArray *events = json_array_new(); int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        JsonObject *r = json_object_new(); json_object_set_int_member(r, "id", sqlite3_column_int64(st, 0)); json_object_set_int_member(r, "at", sqlite3_column_int64(st, 1));
        const char *names[] = {"action", "account_id", "detail", "ip"};
        for (int i = 0; i < 4; i++) json_object_set_string_member(r, names[i], (const char *)sqlite3_column_text(st, i + 2));
        json_array_add_object_element(events, r);
    }
    sqlite3_finalize(st); bool more = json_array_get_length(events) > 50;
    if (more) json_array_remove_element(events, 50);
    json_object_set_array_member(o, "events", events); json_object_set_boolean_member(o, "more", more);
    if (rc == SQLITE_DONE) respond(msg, o); else failure(msg); json_object_unref(o);
}
