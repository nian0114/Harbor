#include "manage.h"
#include <string.h>

static void failure(SoupServerMessage *msg)
{
    hbu_error(msg, 500, "server_error", "administrator security storage failed", NULL);
}

JsonObject *hba_state(hb_srv *srv)
{
    g_autofree char *encoded = NULL;
    if (!hbm_get(srv->db, "admin_security", &encoded) || !encoded) return NULL;
    char *text = hbd_admin_open(srv, encoded);
    if (!text) return NULL;
    g_autoptr(JsonParser) parser = json_parser_new();
    bool ok = json_parser_load_from_data(parser, text, -1, NULL);
    sodium_memzero(text, strlen(text)); g_free(text);
    JsonNode *root = ok ? json_parser_get_root(parser) : NULL;
    JsonObject *state = root && JSON_NODE_HOLDS_OBJECT(root) ? json_node_get_object(root) : NULL;
    if (!state) return NULL;
    const char *hash = hbu_jstr(state, "password_hash");
    if (!hash || strlen(hash) >= crypto_pwhash_STRBYTES ||
        crypto_pwhash_str_needs_rehash(hash, crypto_pwhash_OPSLIMIT_INTERACTIVE, crypto_pwhash_MEMLIMIT_INTERACTIVE) < 0) return NULL;
    const char *integers[] = {"version", "last_step", "fail_count", "locked_until"};
    for (size_t i = 0; i < G_N_ELEMENTS(integers); i++) {
        bool valid; int64_t value = hbu_jint(state, integers[i], -2, &valid);
        if (!valid || value < (!strcmp(integers[i], "last_step") ? -1 : !strcmp(integers[i], "version") ? 1 : 0) || value == G_MAXINT64) return NULL;
        if (!strcmp(integers[i], "fail_count") && value > 1000000) return NULL;
    }
    JsonNode *factor = json_object_get_member(state, "totp_enabled"), *backups = json_object_get_member(state, "backup_hashes");
    if (!factor || !JSON_NODE_HOLDS_VALUE(factor) || json_node_get_value_type(factor) != G_TYPE_BOOLEAN || !backups || !JSON_NODE_HOLDS_ARRAY(backups)) return NULL;
    JsonArray *codes = json_node_get_array(backups);
    if (json_array_get_length(codes) > 10) return NULL;
    for (guint i = 0; i < json_array_get_length(codes); i++) {
        JsonNode *item = json_array_get_element(codes, i);
        if (!JSON_NODE_HOLDS_VALUE(item) || json_node_get_value_type(item) != G_TYPE_STRING) return NULL;
        const char *code = json_node_get_string(item);
        if (strlen(code) != 64) return NULL;
        for (const char *p = code; *p; p++) if (!g_ascii_isxdigit(*p)) return NULL;
    }
    if (json_node_get_boolean(factor)) {
        size_t n = 0; uint8_t *secret = hbu_b64_decode(hbu_jstr(state, "totp_secret"), &n);
        bool valid = secret && n == 20;
        if (secret) { sodium_memzero(secret, n); g_free(secret); }
        if (!valid) return NULL;
    }
    return json_object_ref(state);
}

bool hba_save(hb_srv *srv, JsonObject *state)
{
    JsonNode *node = json_node_new(JSON_NODE_OBJECT); json_node_set_object(node, state);
    char *text = json_to_string(node, FALSE); json_node_free(node);
    bool ok = hbd_admin_save(srv, text);
    sodium_memzero(text, strlen(text)); g_free(text); return ok;
}

int64_t hba_version(hb_srv *srv)
{
    JsonObject *o = hba_state(srv); bool ok = false;
    int64_t version = o ? hbu_jint(o, "version", -1, &ok) : -1;
    if (o) json_object_unref(o);
    return ok ? version : -1;
}

bool hba_bootstrap(hb_srv *srv, const char *password, GError **err)
{
    g_autofree char *saved = NULL;
    if (!hbm_get(srv->db, "admin_security", &saved)) goto bad;
    if (saved) {
        JsonObject *state = hba_state(srv);
        bool valid = state && hbu_jstr(state, "password_hash") && hba_version(srv) >= 1;
        if (state) json_object_unref(state);
        if (!valid) goto bad;
        return true;
    }
    uint8_t digest[32]; char hash[crypto_pwhash_STRBYTES];
    crypto_hash_sha256(digest, (const uint8_t *)password, strlen(password));
    int rc = crypto_pwhash_str(hash, (const char *)digest, sizeof digest,
                               crypto_pwhash_OPSLIMIT_INTERACTIVE, crypto_pwhash_MEMLIMIT_INTERACTIVE);
    sodium_memzero(digest, sizeof digest);
    if (rc != 0) goto bad;
    JsonObject *state = json_object_new();
    json_object_set_int_member(state, "version", 1);
    json_object_set_string_member(state, "password_hash", hash);
    json_object_set_boolean_member(state, "totp_enabled", false);
    json_object_set_int_member(state, "last_step", -1);
    json_object_set_int_member(state, "fail_count", 0);
    json_object_set_int_member(state, "locked_until", 0);
    json_object_set_array_member(state, "backup_hashes", json_array_new());
    bool ok = hba_save(srv, state); json_object_unref(state); sodium_memzero(hash, sizeof hash);
    if (ok) return true;
bad:
    g_set_error_literal(err, G_IO_ERROR, G_IO_ERROR_FAILED, "cannot load or initialize administrator security"); return false;
}

static bool enabled(JsonObject *s)
{
    JsonNode *n = json_object_get_member(s, "totp_enabled");
    return n && JSON_NODE_HOLDS_VALUE(n) && json_node_get_value_type(n) == G_TYPE_BOOLEAN && json_node_get_boolean(n);
}

static bool save_failure(hb_srv *srv, SoupServerMessage *msg, JsonObject *state, const char *code)
{
    int64_t count = json_object_get_int_member(state, "fail_count") + 1;
    json_object_set_int_member(state, "fail_count", count);
    if (count >= 5) json_object_set_int_member(state, "locked_until", hbu_now_ms() + MIN(3600000LL, 60000LL * (1LL << MIN(count - 5, 6))));
    if (!hba_save(srv, state)) { failure(msg); return false; }
    hbu_error(msg, 401, code, "administrator verification failed", NULL); return false;
}

/* Caller holds a transaction. Successful TOTP/backup consumption must be saved
 * and committed together with the protected operation by the caller. */
bool hba_proof(hb_srv *srv, SoupServerMessage *msg, JsonObject *state, const char *code)
{
    if (json_object_get_int_member(state, "locked_until") > hbu_now_ms()) {
        hbu_error(msg, 429, "rate_limited", "administrator authentication temporarily locked", NULL); return false;
    }
    if (!enabled(state)) return true;
    if (!code || !*code) { hbu_error(msg, 401, "totp_required", "authenticator or backup code required", NULL); return false; }
    size_t n = 0; uint8_t *secret = hbu_b64_decode(hbu_jstr(state, "totp_secret"), &n);
    int64_t step;
    bool good = secret && n == 20 && hbu_totp_check(secret, n, code, hbu_now_ms(), json_object_get_int_member(state, "last_step"), &step);
    if (secret) { sodium_memzero(secret, n); g_free(secret); }
    if (good) { json_object_set_int_member(state, "last_step", step); return true; }
    char normalized[25]; size_t size = 0;
    for (const char *p = code; *p; p++) {
        if (*p == '-' || *p == ' ') continue;
        if (!g_ascii_isxdigit(*p) || size >= sizeof normalized - 1) { size = 0; break; }
        normalized[size++] = g_ascii_tolower(*p);
    }
    normalized[size] = 0;
    if (size == 24 && strlen(code) <= 40) {
        g_autofree char *hash = hbu_sha256_hex((const uint8_t *)normalized, size);
        JsonArray *backups = json_object_get_array_member(state, "backup_hashes");
        for (guint i = 0; backups && i < json_array_get_length(backups); i++) {
            const char *saved = json_array_get_string_element(backups, i);
            if (saved && strlen(saved) == 64 && !sodium_memcmp(saved, hash, 64)) {
                json_array_remove_element(backups, i); sodium_memzero(normalized, sizeof normalized); return true;
            }
        }
    }
    sodium_memzero(normalized, sizeof normalized);
    return save_failure(srv, msg, state, "totp_invalid");
}

static void response(SoupServerMessage *msg, JsonObject *o)
{
    JsonNode *n = json_node_new(JSON_NODE_OBJECT); json_node_set_object(n, o);
    g_autofree char *text = json_to_string(n, FALSE); json_node_free(n);
    hbu_respond_json(msg, 200, text);
}

typedef struct {
    hb_srv *srv;
    SoupServerMessage *msg;
    char *action, *code, *hash;
    int64_t version;
} SecurityRequest;
static void request_free(SecurityRequest *r)
{
    g_free(r->action); g_free(r->hash);
    if (r->code) { sodium_memzero(r->code, strlen(r->code)); g_free(r->code); }
    g_free(r);
}

static void security_done(bool valid_password, const char *new_hash, void *data)
{
    SecurityRequest *r = data; hb_srv *srv = r->srv; SoupServerMessage *msg = r->msg;
    if (!hb_admin_check(srv, msg)) return;
    JsonObject *state = hba_state(srv), *result = json_object_new();
    bool in_tx = false;
    g_autofree char *event = NULL;
    if (!state) { failure(msg); goto out; }
    if (g_strcmp0(hbu_jstr(state, "password_hash"), r->hash) || json_object_get_int_member(state, "version") != r->version) {
        hbu_error(msg, 409, "security_changed", "security settings changed; retry", NULL); goto out;
    }
    if (sqlite3_exec(srv->db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK) { failure(msg); goto out; }
    in_tx = true;
    if (!valid_password) {
        save_failure(srv, msg, state, "invalid_credentials");
        if (!hbm_finish(srv->db, soup_server_message_get_status(msg) != 500)) failure(msg);
        in_tx = false; goto out;
    }
    if (strcmp(r->action, "totp/enable") && !hba_proof(srv, msg, state, r->code)) {
        if (!hbm_finish(srv->db, soup_server_message_get_status(msg) != 500)) failure(msg);
        in_tx = false; goto out;
    }
    bool bump = false;
    if (!strcmp(r->action, "totp/setup")) {
        if (enabled(state)) { hbu_error(msg, 409, "totp_enabled", "disable the existing authenticator first", NULL); goto out; }
        uint8_t raw[20]; randombytes_buf(raw, sizeof raw);
        g_autofree char *encoded = hbu_b64_encode(raw, sizeof raw);
        g_autofree char *b32 = hbu_base32_encode(raw, sizeof raw); sodium_memzero(raw, sizeof raw);
        json_object_set_string_member(state, "pending_secret", encoded);
        json_object_set_int_member(state, "pending_until", hbu_now_ms() + 600000);
        json_object_set_string_member(result, "secret", b32);
        g_autofree char *uri = g_strdup_printf("otpauth://totp/Harbor:Administrator?secret=%s&issuer=Harbor", b32);
        json_object_set_string_member(result, "uri", uri);
    } else if (!strcmp(r->action, "totp/enable")) {
        size_t n = 0; uint8_t *raw = hbu_b64_decode(hbu_jstr(state, "pending_secret"), &n); int64_t step;
        bool ok = !enabled(state) && json_object_has_member(state, "pending_until") && json_object_get_int_member(state, "pending_until") > hbu_now_ms() && raw && n == 20 && hbu_totp_check(raw, n, r->code, hbu_now_ms(), -1, &step);
        if (raw) { sodium_memzero(raw, n); g_free(raw); }
        if (!ok) { save_failure(srv, msg, state, "totp_invalid"); if (!hbm_finish(srv->db, soup_server_message_get_status(msg) != 500)) failure(msg); in_tx = false; goto out; }
        json_object_set_string_member(state, "totp_secret", hbu_jstr(state, "pending_secret"));
        json_object_remove_member(state, "pending_secret"); json_object_remove_member(state, "pending_until");
        json_object_set_boolean_member(state, "totp_enabled", true); json_object_set_int_member(state, "last_step", step);
        JsonArray *hashes = json_array_new(), *codes = json_array_new();
        for (int i = 0; i < 10; i++) {
            uint8_t raw_code[12]; char plain[25]; randombytes_buf(raw_code, sizeof raw_code);
            sodium_bin2hex(plain, sizeof plain, raw_code, sizeof raw_code); sodium_memzero(raw_code, sizeof raw_code);
            g_autofree char *hash = hbu_sha256_hex((uint8_t *)plain, 24);
            g_autofree char *display = g_strdup_printf("%.4s-%.4s-%.4s-%.4s-%.4s-%.4s", plain, plain+4, plain+8, plain+12, plain+16, plain+20);
            json_array_add_string_element(hashes, hash); json_array_add_string_element(codes, display); sodium_memzero(plain, sizeof plain);
        }
        json_object_set_array_member(state, "backup_hashes", hashes); json_object_set_array_member(result, "backup_codes", codes); bump = true;
    } else if (!strcmp(r->action, "totp/disable")) {
        json_object_set_boolean_member(state, "totp_enabled", false);
        json_object_remove_member(state, "totp_secret"); json_object_remove_member(state, "pending_secret");
        json_object_set_array_member(state, "backup_hashes", json_array_new()); bump = true;
    } else if (!strcmp(r->action, "password")) {
        if (!new_hash || !*new_hash) { failure(msg); goto out; }
        json_object_set_string_member(state, "password_hash", new_hash); bump = true;
    } else if (!strcmp(r->action, "sessions/revoke")) bump = true;
    else if (strcmp(r->action, "reauth")) { hbu_error(msg, 404, "not_found", "unknown security action", NULL); goto out; }
    int64_t version = r->version + (bump ? 1 : 0);
    json_object_set_int_member(state, "version", version);
    json_object_set_int_member(state, "fail_count", 0); json_object_set_int_member(state, "locked_until", 0);
    event = g_strconcat("admin.", r->action, NULL);
    bool ok = hba_save(srv, state) && hbm_audit(srv, msg, event, NULL, "");
    if (!hbm_finish(srv->db, ok)) { in_tx = false; failure(msg); goto out; }
    in_tx = false;
    hb_admin_security_changed(srv, msg, version); response(msg, result);
out:
    if (in_tx) sqlite3_exec(srv->db, "ROLLBACK", NULL, NULL, NULL);
    if (state) json_object_unref(state);
    json_object_unref(result);
}

void hba_security(hb_srv *srv, SoupServerMessage *msg, const char *action)
{
    if (hb_rate_limited(srv, msg)) return;
    JsonObject *state = hba_state(srv), *body = hbu_body_json(msg);
    if (!state) { failure(msg); if (body) json_object_unref(body); return; }
    const char *password = body ? hbu_jstr(body, "password") : NULL;
    const char *next = body ? hbu_jstr(body, "new_password") : NULL;
    bool reauth = !strcmp(action, "reauth");
    if ((!reauth && (!password || strlen(password) > 256)) ||
        (!strcmp(action, "password") && (!next || g_utf8_strlen(next, -1) < 12 || strlen(next) > 256))) {
        hbu_error(msg, 400, "bad_request", "current password required; new password must contain at least 12 characters", NULL); goto out;
    }
    SecurityRequest *r = g_new0(SecurityRequest, 1);
    r->srv = srv; r->msg = msg; r->action = g_strdup(action); r->code = g_strdup(hbu_jstr(body, "code"));
    r->version = json_object_get_int_member(state, "version"); r->hash = g_strdup(hbu_jstr(state, "password_hash"));
    if (reauth && enabled(state)) { security_done(true, NULL, r); request_free(r); }
    else if (!password) { hbu_error(msg, 400, "bad_request", "password required", NULL); request_free(r); }
    else hb_password_job(srv, msg, password, next, r->hash, security_done, r, (GDestroyNotify)request_free);
out:
    if (password) sodium_memzero((void *)password, strlen(password));
    if (next) sodium_memzero((void *)next, strlen(next));
    SoupMessageBody *request = soup_server_message_get_request_body(msg);
    if (request->data) sodium_memzero((void *)request->data, request->length);
    if (body) json_object_unref(body);
    json_object_unref(state);
}
