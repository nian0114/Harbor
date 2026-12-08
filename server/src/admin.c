#include "manage.h"

#include <glib/gstdio.h>
#include <openssl/pem.h>
#include <openssl/x509v3.h>
#include <string.h>

#define ADMIN_BODY_MAX (256 * 1024)
#define ADMIN_PEM_MAX (96 * 1024)
#define SESSION_MS (8LL * 60 * 60 * 1000)

typedef struct {
    char csrf[65];
    int64_t expires;
    int64_t version, verified_until;
} AdminSession;

struct HbAdmin {
    bool enabled;
    GHashTable *sessions;
    GTlsCertificate *initial;
    char *public_url;
    char *state_path;
    gint64 started;
    bool uploaded;
};

static void error(SoupServerMessage *msg, guint status, const char *code,
                  const char *message)
{
    hbu_error(msg, status, code, message, NULL);
}

static char *json_string(JsonObject *o)
{
    JsonNode *n = json_node_new(JSON_NODE_OBJECT);
    json_node_set_object(n, o);
    char *s = json_to_string(n, FALSE);
    json_node_free(n);
    return s;
}

static void reply(SoupServerMessage *msg, JsonObject *o)
{
    g_autofree char *s = json_string(o);
    hbu_respond_json(msg, 200, s);
}

/* One durable, atomic replacement keeps certificate, key and URL together. */
static bool save_state(struct HbAdmin *a, JsonObject *o, GError **err)
{
    char *json = json_string(o);
    bool ok = g_file_set_contents_full(a->state_path, json, -1,
        G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE, 0600, err);
    sodium_memzero(json, strlen(json));
    g_free(json);
    return ok;
}

static bool invalid(GError **err, const char *message)
{
    g_set_error_literal(err, G_IO_ERROR, G_IO_ERROR_INVALID_DATA, message);
    return false;
}

/* PEM blocks are strict: no encrypted keys, extra private keys or junk. */
static bool pem_blocks(const char *text, const char *label)
{
    g_autofree char *begin = g_strdup_printf("-----BEGIN %s-----", label);
    g_autofree char *end = g_strdup_printf("-----END %s-----", label);
    const char *p = text;
    unsigned count = 0;
    while (*p) {
        while (g_ascii_isspace(*p)) p++;
        if (!*p) break;
        if (!g_str_has_prefix(p, begin)) return false;
        const char *q = strstr(p + strlen(begin), end);
        if (!q) return false;
        p = q + strlen(end);
        if (++count > 16) return false;
    }
    return count > 0;
}

static GTlsCertificate *validate(const char *pem, const char *key,
                                 const char *url, GError **err)
{
    GTlsCertificate *result = NULL;
    BIO *cb = NULL, *kb = NULL;
    EVP_PKEY *pk = NULL;
    STACK_OF(X509) *chain = sk_X509_new_null();
    GUri *uri = NULL;
    const char *failure = "invalid PEM certificate or unencrypted private key";
    if (!pem || !key || !url || strlen(pem) > ADMIN_PEM_MAX || strlen(key) > ADMIN_PEM_MAX ||
        strlen(url) > 2048 || !pem_blocks(pem, "CERTIFICATE")) goto out;
    const char *labels[] = {"PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY"};
    bool key_block = false;
    for (size_t i = 0; i < G_N_ELEMENTS(labels); i++) {
        if (pem_blocks(key, labels[i])) {
            g_autofree char *marker = g_strdup_printf("-----BEGIN %s-----", labels[i]);
            const char *first = strstr(key, marker);
            key_block = first && !strstr(first + strlen(marker), marker);
            break;
        }
    }
    if (!key_block || strstr(key, "ENCRYPTED")) goto out;
    cb = BIO_new_mem_buf(pem, -1);
    kb = BIO_new_mem_buf(key, -1);
    X509 *x;
    while ((x = PEM_read_bio_X509(cb, NULL, NULL, NULL))) sk_X509_push(chain, x);
    unsigned blocks = 0;
    for (const char *p = pem; (p = strstr(p, "-----BEGIN CERTIFICATE-----")); p++) blocks++;
    if ((unsigned)sk_X509_num(chain) != blocks || !blocks) goto out;
    pk = PEM_read_bio_PrivateKey(kb, NULL, NULL, (void *)"");
    X509 *leaf = sk_X509_value(chain, 0);
    failure = "certificate and private key do not match";
    if (!pk || X509_check_private_key(leaf, pk) != 1) goto out;
    failure = "certificate is expired or not yet valid";
    for (int i = 0; i < sk_X509_num(chain); i++) {
        x = sk_X509_value(chain, i);
        if (X509_cmp_current_time(X509_get0_notBefore(x)) >= 0 ||
            X509_cmp_current_time(X509_get0_notAfter(x)) <= 0) goto out;
        if (i + 1 < sk_X509_num(chain)) {
            X509 *issuer = sk_X509_value(chain, i + 1);
            EVP_PKEY *pub = X509_get_pubkey(issuer);
            bool ok = pub && X509_check_issued(issuer, x) == X509_V_OK && X509_verify(x, pub) == 1;
            EVP_PKEY_free(pub);
            if (!ok) { failure = "certificate chain must be ordered leaf first, then intermediates"; goto out; }
        }
    }
    failure = "certificate cannot be used for TLS server authentication";
    if (X509_check_ca(leaf) != 0 || X509_check_purpose(leaf, X509_PURPOSE_SSL_SERVER, 0) != 1 || EVP_PKEY_security_bits(pk) < 112) goto out;
    failure = "enter an HTTPS origin, for example https://harbor.example.com:8787";
    uri = g_uri_parse(url, G_URI_FLAGS_NONE, NULL);
    if (!uri || g_strcmp0(g_uri_get_scheme(uri), "https") || !g_uri_get_host(uri) ||
        g_uri_get_userinfo(uri) || g_uri_get_query(uri) || g_uri_get_fragment(uri) ||
        (*g_uri_get_path(uri) && strcmp(g_uri_get_path(uri), "/")) || g_uri_get_port(uri) == 0) goto out;
    const char *host = g_uri_get_host(uri);
    failure = "certificate does not cover the access hostname or IP address";
    if (g_hostname_is_ip_address(host)) {
        if (X509_check_ip_asc(leaf, host, 0) != 1) goto out;
    } else if (X509_check_host(leaf, host, 0, X509_CHECK_FLAG_NEVER_CHECK_SUBJECT, NULL) != 1) goto out;
    char *bundle = g_strconcat(pem, "\n", key, NULL);
    result = g_tls_certificate_new_from_pem(bundle, -1, err);
    sodium_memzero(bundle, strlen(bundle)); g_free(bundle);
out:
    if (!result && (!err || !*err)) invalid(err, failure);
    if (uri) g_uri_unref(uri);
    EVP_PKEY_free(pk);
    BIO_free(cb); BIO_free(kb);
    sk_X509_pop_free(chain, X509_free);
    return result;
}

static void wipe_json_key(JsonObject *o)
{
    const char *key = hbu_jstr(o, "private_key");
    if (key) sodium_memzero((void *)key, strlen(key));
}

bool hb_admin_init(hb_srv *srv, bool enabled, GError **err)
{
    struct HbAdmin *a = g_new0(struct HbAdmin, 1);
    srv->admin = a;
    a->enabled = enabled;
    a->started = g_get_monotonic_time();
    a->sessions = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
    g_object_get(srv->soup, "tls-certificate", &a->initial, NULL);
    g_autofree char *dir = g_build_filename(srv->data_dir, "admin", NULL);
    a->state_path = g_build_filename(dir, "tls.json", NULL);
    if (enabled && g_mkdir_with_parents(dir, 0700) != 0)
        return invalid(err, "cannot create administration directory");
    g_autofree char *password_path = g_build_filename(dir, "admin.password", NULL);
    if (enabled) {
        char *password = NULL;
        if (!g_file_get_contents(password_path, &password, NULL, err)) {
            if (!g_error_matches(*err, G_FILE_ERROR, G_FILE_ERROR_NOENT)) return false;
            g_clear_error(err);
            uint8_t raw[32]; randombytes_buf(raw, sizeof raw);
            password = hbu_b64_encode(raw, sizeof raw); sodium_memzero(raw, sizeof raw);
            if (!g_file_set_contents_full(password_path, password, -1,
                G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE, 0600, err)) {
                sodium_memzero(password, strlen(password)); g_free(password); return false;
            }
        }
        g_strstrip(password);
        bool valid = strlen(password) >= 24 && strlen(password) <= 256;
        bool initialized = valid && hba_bootstrap(srv, password, err);
        sodium_memzero(password, strlen(password)); g_free(password);
        if (!valid) return invalid(err, "admin.password must contain 24 to 256 characters");
        if (!initialized) return false;
    }
    char *saved = NULL;
    if (!g_file_get_contents(a->state_path, &saved, NULL, err)) {
        if (!g_error_matches(*err, G_FILE_ERROR, G_FILE_ERROR_NOENT)) return false;
        g_clear_error(err); return true;
    }
    g_autoptr(JsonParser) parser = json_parser_new();
    bool parsed = json_parser_load_from_data(parser, saved, -1, NULL);
    sodium_memzero(saved, strlen(saved)); g_free(saved);
    JsonNode *root = parsed ? json_parser_get_root(parser) : NULL;
    JsonObject *o = root && JSON_NODE_HOLDS_OBJECT(root) ? json_node_get_object(root) : NULL;
    bool version_ok;
    if (!o || hbu_jint(o, "version", 0, &version_ok) != 1 || !version_ok) {
        if (o) wipe_json_key(o);
        return invalid(err, "invalid saved TLS configuration");
    }
    const char *mode = hbu_jstr(o, "mode");
    if (!g_strcmp0(mode, "initial")) return true;
    if (g_strcmp0(mode, "uploaded")) { wipe_json_key(o); return invalid(err, "unknown saved TLS mode"); }
    if (!a->initial) { wipe_json_key(o); return invalid(err, "saved TLS requires --tls-cert and --tls-key bootstrap certificates"); }
    GTlsCertificate *cert = validate(hbu_jstr(o, "certificate"), hbu_jstr(o, "private_key"), hbu_jstr(o, "public_url"), err);
    wipe_json_key(o);
    if (!cert) return false;
    soup_server_set_tls_certificate(srv->soup, cert); g_object_unref(cert);
    a->public_url = g_strdup(hbu_jstr(o, "public_url"));
    a->uploaded = true;
    return true;
}

static bool same_origin(SoupServerMessage *msg)
{
    const char *origin = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "Origin");
    if (!origin) return true;
    g_autoptr(GUri) u = g_uri_parse(origin, G_URI_FLAGS_NONE, NULL);
    GUri *r = soup_server_message_get_uri(msg);
    return u && !g_strcmp0(g_uri_get_scheme(u), g_uri_get_scheme(r)) &&
        !g_ascii_strcasecmp(g_uri_get_host(u) ? g_uri_get_host(u) : "", g_uri_get_host(r)) &&
        (g_uri_get_port(u) < 0 ? 443 : g_uri_get_port(u)) ==
        (g_uri_get_port(r) < 0 ? 443 : g_uri_get_port(r));
}

static char *cookie_hash(SoupServerMessage *msg)
{
    const char *header = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "Cookie");
    if (!header || strlen(header) > 8192) return NULL;
    g_auto(GStrv) cookies = g_strsplit(header, ";", -1);
    char *hash = NULL;
    for (size_t i = 0; cookies[i]; i++) {
        char *c = g_strstrip(cookies[i]);
        if (g_str_has_prefix(c, "hb_admin=")) {
            const char *value = c + strlen("hb_admin=");
            if (hash || strlen(value) != 64) { g_free(hash); return NULL; }
            hash = hbu_sha256_hex((const uint8_t *)value, 64);
        }
    }
    return hash;
}

static AdminSession *authenticate(hb_srv *srv, SoupServerMessage *msg, bool write)
{
    g_autofree char *hash = cookie_hash(msg);
    AdminSession *s = hash ? g_hash_table_lookup(srv->admin->sessions, hash) : NULL;
    if (!s || s->expires <= hbu_now_ms()) {
        if (s) g_hash_table_remove(srv->admin->sessions, hash);
        error(msg, 401, "unauthorized", "administrator login required"); return NULL;
    }
    int64_t version = hba_version(srv);
    if (version < 0) { error(msg, 500, "server_error", "administrator security unavailable"); return NULL; }
    if (s->version != version) {
        g_hash_table_remove(srv->admin->sessions, hash);
        error(msg, 401, "unauthorized", "administrator session revoked"); return NULL;
    }
    const char *csrf = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "X-Harbor-CSRF");
    if (write && (!same_origin(msg) || !csrf || strlen(csrf) != 64 || sodium_memcmp(csrf, s->csrf, 64))) {
        error(msg, 403, "forbidden", "invalid request origin or CSRF token"); return NULL;
    }
    return s;
}

static void headers(SoupServerMessage *msg)
{
    SoupMessageHeaders *h = soup_server_message_get_response_headers(msg);
    soup_message_headers_replace(h, "Cache-Control", "no-store");
    soup_message_headers_replace(h, "X-Content-Type-Options", "nosniff");
    soup_message_headers_replace(h, "Referrer-Policy", "no-referrer");
    soup_message_headers_replace(h, "Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
}

typedef struct {
    hb_srv *srv;
    SoupServerMessage *msg;
    char *hash, *code;
} LoginRequest;
static void login_request_free(LoginRequest *r)
{
    g_free(r->hash);
    if (r->code) { sodium_memzero(r->code, strlen(r->code)); g_free(r->code); }
    g_free(r);
}

static void login_verified(bool valid, const char *unused, void *data)
{
    (void)unused;
    LoginRequest *request = data;
    hb_srv *srv = request->srv; SoupServerMessage *msg = request->msg;
    JsonObject *state = hba_state(srv);
    if (!state) { error(msg, 500, "server_error", "administrator security unavailable"); return; }
    if (g_strcmp0(request->hash, hbu_jstr(state, "password_hash"))) valid = false;
    if (sqlite3_exec(srv->db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK) { json_object_unref(state); error(msg, 500, "server_error", "security storage unavailable"); return; }
    if (!valid) {
        int64_t fails = json_object_get_int_member(state, "fail_count") + 1;
        json_object_set_int_member(state, "fail_count", fails);
        if (fails >= 5) json_object_set_int_member(state, "locked_until", hbu_now_ms() + 60000);
        bool saved = hba_save(srv, state);
        if (!hbm_finish(srv->db, saved)) error(msg, 500, "server_error", "security storage unavailable");
        else error(msg, 401, "unauthorized", "invalid administrator password");
        json_object_unref(state); return;
    }
    if (!hba_proof(srv, msg, state, request->code)) {
        if (!hbm_finish(srv->db, soup_server_message_get_status(msg) != 500)) error(msg, 500, "server_error", "security storage unavailable");
        json_object_unref(state); return;
    }
    json_object_set_int_member(state, "fail_count", 0); json_object_set_int_member(state, "locked_until", 0);
    bool saved = hba_save(srv, state) && hbm_audit(srv, msg, "admin.login", NULL, "");
    if (!hbm_finish(srv->db, saved)) { json_object_unref(state); error(msg, 500, "server_error", "security storage unavailable"); return; }
    GHashTableIter it; gpointer val;
    g_hash_table_iter_init(&it, srv->admin->sessions);
    while (g_hash_table_iter_next(&it, NULL, &val))
        if (((AdminSession *)val)->expires <= hbu_now_ms()) g_hash_table_iter_remove(&it);
    if (g_hash_table_size(srv->admin->sessions) >= 64) { error(msg, 429, "rate_limited", "too many administrator sessions"); json_object_unref(state); return; }
    AdminSession *s = g_new0(AdminSession, 1);
    uint8_t raw[32]; char token[65];
    randombytes_buf(raw, sizeof raw); sodium_bin2hex(token, sizeof token, raw, sizeof raw);
    randombytes_buf(raw, sizeof raw); sodium_bin2hex(s->csrf, sizeof s->csrf, raw, sizeof raw);
    sodium_memzero(raw, sizeof raw);
    s->expires = hbu_now_ms() + SESSION_MS;
    s->version = json_object_get_int_member(state, "version");
    s->verified_until = hbu_now_ms() + 300000;
    g_hash_table_insert(srv->admin->sessions, hbu_sha256_hex((uint8_t *)token, 64), s);
    g_autofree char *cookie = g_strdup_printf("hb_admin=%s; Path=/admin; HttpOnly; Secure; SameSite=Strict; Max-Age=28800", token);
    soup_message_headers_append(soup_server_message_get_response_headers(msg), "Set-Cookie", cookie);
    sodium_memzero(token, sizeof token);
    hbu_respond_json(msg, 200, "{}");
    json_object_unref(state);
}


static void login(hb_srv *srv, SoupServerMessage *msg)
{
    if (!same_origin(msg)) { error(msg, 403, "forbidden", "invalid request origin"); return; }
    if (hb_rate_limited(srv, msg)) return;
    JsonObject *state = hba_state(srv), *body = hbu_body_json(msg);
    const char *password = body ? hbu_jstr(body, "password") : NULL;
    if (!state) error(msg, 500, "server_error", "administrator security unavailable");
    else if (json_object_get_int_member(state, "locked_until") > hbu_now_ms()) error(msg, 429, "rate_limited", "administrator authentication temporarily locked");
    else if (!password || strlen(password) > 256) error(msg, 401, "unauthorized", "invalid administrator password");
    else {
        LoginRequest *r = g_new0(LoginRequest, 1);
        r->srv = srv; r->msg = msg;
        r->hash = g_strdup(hbu_jstr(state, "password_hash")); r->code = g_strdup(hbu_jstr(body, "code"));
        hb_password_job(srv, msg, password, NULL, r->hash, login_verified, r, (GDestroyNotify)login_request_free);
    }
    if (password) sodium_memzero((void *)password, strlen(password));
    SoupMessageBody *request = soup_server_message_get_request_body(msg);
    if (request->data) sodium_memzero((void *)request->data, request->length);
    if (body) json_object_unref(body);
    if (state) json_object_unref(state);
}

bool hb_admin_check(hb_srv *srv, SoupServerMessage *msg)
{
    return authenticate(srv, msg, true) != NULL;
}

void hb_admin_security_changed(hb_srv *srv, SoupServerMessage *msg, int64_t version)
{
    g_autofree char *hash = cookie_hash(msg);
    AdminSession *s = hash ? g_hash_table_lookup(srv->admin->sessions, hash) : NULL;
    if (s) { s->version = version; s->verified_until = hbu_now_ms() + 300000; }
}

static bool sensitive(hb_srv *srv, SoupServerMessage *msg, AdminSession *s)
{
    JsonObject *security = hba_state(srv);
    if (!security) { error(msg, 500, "server_error", "security settings unavailable"); return false; }
    bool need = json_object_get_boolean_member(security, "totp_enabled") && s->verified_until <= hbu_now_ms();
    json_object_unref(security);
    if (need) error(msg, 401, "step_up_required", "verify a fresh authenticator or backup code for sensitive operations");
    return !need;
}

static char *date_string(const ASN1_TIME *time)
{
    BIO *b = BIO_new(BIO_s_mem());
    ASN1_TIME_print(b, time);
    char *data; long n = BIO_get_mem_data(b, &data);
    char *s = g_strndup(data, n); BIO_free(b); return s;
}

static JsonObject *status_object(hb_srv *srv, AdminSession *session)
{
    JsonObject *o = json_object_new();
    json_object_set_string_member(o, "version", "0.1.0");
    json_object_set_int_member(o, "uptime_seconds", (g_get_monotonic_time() - srv->admin->started) / G_USEC_PER_SEC);
    json_object_set_int_member(o, "sync_connections", srv->sockets->len);
    json_object_set_string_member(o, "csrf", session->csrf);
    JsonObject *security = hba_state(srv);
    json_object_set_boolean_member(o, "totp_enabled", security && json_object_get_boolean_member(security, "totp_enabled"));
    JsonArray *codes = security ? json_object_get_array_member(security, "backup_hashes") : NULL;
    json_object_set_int_member(o, "backup_codes_remaining", codes ? json_array_get_length(codes) : 0);
    json_object_set_int_member(o, "verified_until", session->verified_until);
    json_object_set_boolean_member(o, "registration_open", hbm_registration_open(srv->db) == 1);
    if (security) json_object_unref(security);
    json_object_set_boolean_member(o, "uploaded", srv->admin->uploaded);
    json_object_set_boolean_member(o, "can_replace", srv->admin->initial != NULL);
    json_object_set_string_member(o, "public_url", srv->admin->public_url ? srv->admin->public_url : "");
    GTlsCertificate *active = NULL;
    g_object_get(srv->soup, "tls-certificate", &active, NULL);
    if (active) {
        char *pem = NULL; g_object_get(active, "certificate-pem", &pem, NULL);
        BIO *b = pem ? BIO_new_mem_buf(pem, -1) : NULL;
        X509 *cert = b ? PEM_read_bio_X509(b, NULL, NULL, NULL) : NULL;
        if (cert) {
            JsonObject *info = json_object_new();
            char name[1024];
            X509_NAME_oneline(X509_get_subject_name(cert), name, sizeof name);
            json_object_set_string_member(info, "subject", name);
            X509_NAME_oneline(X509_get_issuer_name(cert), name, sizeof name);
            json_object_set_string_member(info, "issuer", name);
            g_autofree char *start = date_string(X509_get0_notBefore(cert));
            g_autofree char *end = date_string(X509_get0_notAfter(cert));
            json_object_set_string_member(info, "not_before", start);
            json_object_set_string_member(info, "not_after", end);
            uint8_t digest[EVP_MAX_MD_SIZE]; unsigned len = 0; char fingerprint[EVP_MAX_MD_SIZE * 2 + 1];
            X509_digest(cert, EVP_sha256(), digest, &len);
            sodium_bin2hex(fingerprint, sizeof fingerprint, digest, len);
            json_object_set_string_member(info, "sha256", fingerprint);
            int days = 0, seconds = 0;
            ASN1_TIME_diff(&days, &seconds, NULL, X509_get0_notAfter(cert));
            if (!days && seconds < 0) days = -1;
            json_object_set_int_member(info, "days_remaining", days);
            JsonArray *names = json_array_new();
            GENERAL_NAMES *sans = X509_get_ext_d2i(cert, NID_subject_alt_name, NULL, NULL);
            for (int i = 0; sans && i < sk_GENERAL_NAME_num(sans); i++) {
                GENERAL_NAME *n = sk_GENERAL_NAME_value(sans, i);
                if (n->type == GEN_DNS) {
                    ASN1_STRING *v = n->d.dNSName;
                    g_autofree char *dns = g_strndup((const char *)ASN1_STRING_get0_data(v), ASN1_STRING_length(v));
                    if (g_utf8_validate(dns, -1, NULL)) json_array_add_string_element(names, dns);
                } else if (n->type == GEN_IPADD) {
                    ASN1_OCTET_STRING *v = n->d.iPAddress;
                    int size = ASN1_STRING_length(v);
                    if (size == 4 || size == 16) {
                        GInetAddress *ip = g_inet_address_new_from_bytes(ASN1_STRING_get0_data(v), size == 4 ? G_SOCKET_FAMILY_IPV4 : G_SOCKET_FAMILY_IPV6);
                        g_autofree char *text = g_inet_address_to_string(ip);
                        json_array_add_string_element(names, text); g_object_unref(ip);
                    }
                }
            }
            GENERAL_NAMES_free(sans);
            json_object_set_array_member(info, "names", names);
            json_object_set_object_member(o, "certificate", info);
            X509_free(cert);
        }
        BIO_free(b); g_free(pem); g_object_unref(active);
    }
    return o;
}

static void upload(hb_srv *srv, SoupServerMessage *msg, AdminSession *session)
{
    JsonObject *o = hbu_body_json(msg);
    const char *pem = o ? hbu_jstr(o, "certificate") : NULL;
    const char *key = o ? hbu_jstr(o, "private_key") : NULL;
    const char *url = o ? hbu_jstr(o, "public_url") : NULL;
    g_autoptr(GError) err = NULL;
    GTlsCertificate *cert = validate(pem, key, url, &err);
    SoupMessageBody *body = soup_server_message_get_request_body(msg);
    if (body->data) sodium_memzero((void *)body->data, body->length);
    if (!cert) {
        error(msg, 400, "invalid_certificate", err->message);
        if (o) { wipe_json_key(o); json_object_unref(o); } return;
    }
    json_object_set_int_member(o, "version", 1);
    json_object_set_string_member(o, "mode", "uploaded");
    bool saved = save_state(srv->admin, o, &err);
    wipe_json_key(o);
    if (!saved) {
        error(msg, 500, "storage_error", "certificate could not be saved; active certificate is unchanged");
        g_object_unref(cert); json_object_unref(o); return;
    }
    soup_server_set_tls_certificate(srv->soup, cert); g_object_unref(cert);
    g_free(srv->admin->public_url); srv->admin->public_url = g_strdup(url);
    srv->admin->uploaded = true;
    JsonObject *result = status_object(srv, session);
    json_object_set_boolean_member(result, "applied", true);
    reply(msg, result); json_object_unref(result);
    json_object_unref(o);
    hb_log(srv, 2, "administrator replaced TLS certificate");
}

static void reset(hb_srv *srv, SoupServerMessage *msg, AdminSession *session)
{
    char *pem = NULL;
    g_object_get(srv->admin->initial, "certificate-pem", &pem, NULL);
    BIO *bio = pem ? BIO_new_mem_buf(pem, -1) : NULL;
    X509 *cert = bio ? PEM_read_bio_X509(bio, NULL, NULL, NULL) : NULL;
    bool valid = cert && X509_cmp_current_time(X509_get0_notBefore(cert)) < 0 &&
                 X509_cmp_current_time(X509_get0_notAfter(cert)) > 0;
    X509_free(cert); BIO_free(bio); g_free(pem);
    if (!valid) {
        error(msg, 400, "invalid_bootstrap", "bootstrap certificate is expired or not yet valid");
        return;
    }
    JsonObject *o = json_object_new();
    json_object_set_int_member(o, "version", 1);
    json_object_set_string_member(o, "mode", "initial");
    g_autoptr(GError) err = NULL;
    bool saved = save_state(srv->admin, o, &err); json_object_unref(o);
    if (!saved) { error(msg, 500, "storage_error", "certificate could not be restored; active certificate is unchanged"); return; }
    soup_server_set_tls_certificate(srv->soup, srv->admin->initial);
    g_clear_pointer(&srv->admin->public_url, g_free);
    srv->admin->uploaded = false;
    JsonObject *result = status_object(srv, session);
    json_object_set_boolean_member(result, "applied", true);
    reply(msg, result); json_object_unref(result);
    hb_log(srv, 2, "administrator restored bootstrap TLS certificate");
}

static void route(SoupServer *server, SoupServerMessage *msg,
                  const char *path, GHashTable *query, gpointer u)
{
    hb_srv *srv = u; (void)server; (void)query;
    headers(msg);
    const char *method = soup_server_message_get_method(msg);
    if (!strcmp(path, "/admin")) {
        soup_server_message_set_redirect(msg, 303, "/admin/"); return;
    }
    if (g_str_has_prefix(path, "/admin/api/")) {
        GUri *uri = soup_server_message_get_uri(msg);
        if (g_strcmp0(g_uri_get_scheme(uri), "https")) {
            error(msg, 403, "https_required", "open administration over HTTPS"); return;
        }
        if (!strcmp(path, "/admin/api/login") && !strcmp(method, "POST")) { login(srv, msg); return; }
        bool write = strcmp(method, "GET") != 0;
        AdminSession *session = authenticate(srv, msg, write);
        if (!session) return;
        if (!strcmp(path, "/admin/api/status") && !strcmp(method, "GET")) {
            JsonObject *o = status_object(srv, session);
            reply(msg, o); json_object_unref(o); return;
        }
        if (!strcmp(path, "/admin/api/logout") && !strcmp(method, "POST")) {
            g_autofree char *hash = cookie_hash(msg); g_hash_table_remove(srv->admin->sessions, hash);
            soup_message_headers_append(soup_server_message_get_response_headers(msg), "Set-Cookie", "hb_admin=; Path=/admin; HttpOnly; Secure; SameSite=Strict; Max-Age=0");
            hbu_respond_json(msg, 200, "{}"); return;
        }
        if (!strcmp(path, "/admin/api/security/lock") && !strcmp(method, "POST")) {
            session->verified_until = 0;
            if (!hbm_audit(srv, msg, "admin.lock", NULL, "")) { error(msg, 500, "server_error", "audit storage unavailable"); return; }
            hbu_respond_json(msg, 200, "{}"); return;
        }
        if (g_str_has_prefix(path, "/admin/api/security/") && !strcmp(method, "POST")) {
            hba_security(srv, msg, path + strlen("/admin/api/security/")); return;
        }
        if (write && !sensitive(srv, msg, session)) return;
        if (g_str_has_prefix(path, "/admin/api/accounts")) { hbm_accounts(srv, msg, path, query); return; }
        if (!strcmp(path, "/admin/api/audit") && !strcmp(method, "GET")) { hbm_audit_list(srv, msg, query); return; }
        if (!strcmp(path, "/admin/api/policy") && !strcmp(method, "POST")) { hbm_policy(srv, msg); return; }
        if (!strcmp(path, "/admin/api/certificate") && !strcmp(method, "POST")) {
            if (!srv->admin->initial) { error(msg, 409, "tls_required", "configure bootstrap TLS first"); return; }
            upload(srv, msg, session); return;
        }
        if (!strcmp(path, "/admin/api/certificate/reset") && !strcmp(method, "POST")) {
            if (!srv->admin->initial) { error(msg, 409, "tls_required", "configure bootstrap TLS first"); return; }
            reset(srv, msg, session); return;
        }
        error(msg, 404, "not_found", "no such administration endpoint"); return;
    }
    const char *resource = NULL, *type = NULL;
    if (!strcmp(path, "/admin/")) { resource = "index.html"; type = "text/html; charset=utf-8"; }
    else if (!strcmp(path, "/admin/admin.css")) { resource = "admin.css"; type = "text/css; charset=utf-8"; }
    else if (!strcmp(path, "/admin/admin.js")) { resource = "admin.js"; type = "text/javascript; charset=utf-8"; }
    else if (!strcmp(path, "/admin/manage.js")) { resource = "manage.js"; type = "text/javascript; charset=utf-8"; }
    else if (!strcmp(path, "/admin/account.css")) { resource = "account.css"; type = "text/css; charset=utf-8"; }
    else if (!strcmp(path, "/admin/qrcode.js")) { resource = "vendor/qrcode.js"; type = "text/javascript; charset=utf-8"; }
    if (!resource) { soup_server_message_set_status(msg, 404, NULL); return; }
    if (strcmp(method, "GET")) { soup_server_message_set_status(msg, 405, NULL); return; }
    g_autofree char *rp = g_strconcat("/com/harbor/admin/", resource, NULL);
    GBytes *asset = g_resources_lookup_data(rp, G_RESOURCE_LOOKUP_FLAGS_NONE, NULL);
    if (!asset) { soup_server_message_set_status(msg, 500, NULL); return; }
    gsize n; const char *data = g_bytes_get_data(asset, &n);
    soup_server_message_set_status(msg, 200, NULL);
    soup_server_message_set_response(msg, type, SOUP_MEMORY_COPY, data, n);
    g_bytes_unref(asset);
}

/* Reject unbounded/chunked API bodies before libsoup starts buffering them. */
static void early(SoupServer *server, SoupServerMessage *msg,
                  const char *path, GHashTable *query, gpointer u)
{
    (void)server; (void)query; (void)u;
    if (!g_str_has_prefix(path, "/admin/api/") || strcmp(soup_server_message_get_method(msg), "POST")) return;
    headers(msg);
    SoupMessageHeaders *h = soup_server_message_get_request_headers(msg);
    if (soup_message_headers_get_encoding(h) != SOUP_ENCODING_CONTENT_LENGTH ||
        soup_message_headers_get_content_length(h) > ADMIN_BODY_MAX) {
        soup_message_body_set_accumulate(soup_server_message_get_request_body(msg), FALSE);
        error(msg, 413, "too_large", "use a JSON request body no larger than 256 KiB"); return;
    }
    const char *type = soup_message_headers_get_content_type(h, NULL);
    if (g_strcmp0(type, "application/json")) {
        soup_message_body_set_accumulate(soup_server_message_get_request_body(msg), FALSE);
        error(msg, 415, "unsupported_media_type", "application/json required");
    }
}

static void root_route(SoupServer *server, SoupServerMessage *msg,
                       const char *path, GHashTable *query, gpointer u)
{
    (void)server; (void)query; (void)u;
    if (!strcmp(path, "/") && !strcmp(soup_server_message_get_method(msg), "GET"))
        soup_server_message_set_redirect(msg, 303, "/admin/");
    else soup_server_message_set_status(msg, 404, NULL);
}

void hb_admin_attach(hb_srv *srv)
{
    if (!srv->admin->enabled) return;
    soup_server_add_handler(srv->soup, "/", root_route, srv, NULL);
    soup_server_add_early_handler(srv->soup, "/admin", early, srv, NULL);
    soup_server_add_handler(srv->soup, "/admin", route, srv, NULL);
}
