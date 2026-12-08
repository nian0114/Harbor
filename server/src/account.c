#include "manage.h"
#include <string.h>

bool hb_same_origin(SoupServerMessage *msg)
{
    const char *origin = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "Origin");
    if (!origin) return true;
    g_autoptr(GUri) u = g_uri_parse(origin, G_URI_FLAGS_NONE, NULL);
    GUri *r = soup_server_message_get_uri(msg);
    return u && !g_strcmp0(g_uri_get_scheme(u), g_uri_get_scheme(r)) &&
        g_uri_get_host(u) && !g_ascii_strcasecmp(g_uri_get_host(u), g_uri_get_host(r)) &&
        (g_uri_get_port(u) < 0 ? 443 : g_uri_get_port(u)) == (g_uri_get_port(r) < 0 ? 443 : g_uri_get_port(r));
}

char *hb_cookie(SoupServerMessage *msg, const char *name)
{
    const char *header = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "Cookie");
    if (!header || strlen(header) > 8192) return NULL;
    g_auto(GStrv) items = g_strsplit(header, ";", -1);
    g_autofree char *prefix = g_strconcat(name, "=", NULL);
    char *result = NULL;
    for (int i = 0; items[i]; i++) {
        const char *item = g_strstrip(items[i]);
        if (g_str_has_prefix(item, prefix)) {
            const char *value = item + strlen(prefix);
            if (result || strlen(value) > 256) { g_free(result); return NULL; }
            result = g_strdup(value);
        }
    }
    return result;
}

bool hb_web_path(SoupServerMessage *msg)
{
    return g_str_has_prefix(g_uri_get_path(soup_server_message_get_uri(msg)), "/account/api/");
}

static char *csrf_token(hb_srv *srv, const char *token)
{
    g_autofree char *input = g_strconcat("hb:web:csrf:v1:", token, NULL);
    uint8_t mac[32]; char *hex = g_malloc(65);
    hbu_hmac_sha256(srv->secret, 32, (const uint8_t *)input, strlen(input), mac);
    sodium_bin2hex(hex, 65, mac, sizeof mac); sodium_memzero(mac, sizeof mac); return hex;
}

bool hb_web_authorize(hb_srv *srv, SoupServerMessage *msg, char **token)
{
    *token = hb_cookie(msg, "hb_account");
    if (!*token || strlen(*token) != 43) {
        hbu_error(msg, 401, "unauthorized", "account login required", NULL); return false;
    }
    if (strcmp(soup_server_message_get_method(msg), "GET")) {
        const char *provided = soup_message_headers_get_one(soup_server_message_get_request_headers(msg), "X-Harbor-CSRF");
        g_autofree char *expected = csrf_token(srv, *token);
        if (!hb_same_origin(msg) || !provided || strlen(provided) != 64 || sodium_memcmp(expected, provided, 64)) {
            hbu_error(msg, 403, "forbidden", "invalid request origin or CSRF token", NULL); return false;
        }
    }
    return true;
}

void hb_web_session(hb_srv *srv, SoupServerMessage *msg, const char *token, JsonBuilder *b)
{
    g_autofree char *cookie = g_strdup_printf("hb_account=%s; Path=/account/api; HttpOnly; Secure; SameSite=Strict; Max-Age=28800", token);
    soup_message_headers_append(soup_server_message_get_response_headers(msg), "Set-Cookie", cookie);
    g_autofree char *csrf = csrf_token(srv, token);
    json_builder_set_member_name(b, "csrf"); json_builder_add_string_value(b, csrf);
}

static void respond(SoupServerMessage *msg, JsonObject *o)
{
    JsonNode *node = json_node_new(JSON_NODE_OBJECT); json_node_set_object(node, o);
    g_autofree char *text = json_to_string(node, FALSE); json_node_free(node);
    hbu_respond_json(msg, 200, text);
}

void hb_account_session(hb_srv *srv, SoupServerMessage *msg)
{
    g_autofree char *account = NULL, *device = NULL;
    if (!hb_auth_check(srv, msg, &account, &device)) return;
    HbAcct *a = NULL;
    if (hbd_acct_by_id(srv->db, account, &a) != 0) { hbu_error(msg, 500, "server_error", "account lookup failed", NULL); return; }
    g_autofree char *token = hb_cookie(msg, "hb_account");
    g_autofree char *csrf = token ? csrf_token(srv, token) : g_strdup("");
    JsonObject *o = json_object_new(), *kdf = json_object_new();
    json_object_set_string_member(o, "email", a->email);
    json_object_set_string_member(o, "account_id", a->id);
    json_object_set_string_member(o, "device_id", device);
    json_object_set_string_member(o, "csrf", csrf);
    json_object_set_string_member(o, "wrapped_vk_pw", a->wrapped_vk_pw);
    json_object_set_boolean_member(o, "totp_enabled", a->totp_enabled);
    json_object_set_string_member(kdf, "salt", a->kdf_salt);
    json_object_set_int_member(kdf, "ops", a->kdf_ops); json_object_set_int_member(kdf, "mem", a->kdf_mem);
    json_object_set_object_member(o, "kdf", kdf);
    respond(msg, o); json_object_unref(o); hbd_acct_free(a);
}

static void web_headers(SoupServerMessage *msg)
{
    SoupMessageHeaders *h = soup_server_message_get_response_headers(msg);
    soup_message_headers_replace(h, "Cache-Control", "no-store");
    soup_message_headers_replace(h, "X-Content-Type-Options", "nosniff");
    soup_message_headers_replace(h, "Referrer-Policy", "no-referrer");
    soup_message_headers_replace(h, "Content-Security-Policy", "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
}

static void route(SoupServer *server, SoupServerMessage *msg, const char *path, GHashTable *query, gpointer u)
{
    hb_srv *srv = u; (void)server;
    web_headers(msg);
    const char *method = soup_server_message_get_method(msg);
    if (!strcmp(path, "/account")) { soup_server_message_set_redirect(msg, 303, "/account/"); return; }
    if (hb_web_path(msg)) {
        if (g_strcmp0(g_uri_get_scheme(soup_server_message_get_uri(msg)), "https")) { hbu_error(msg, 403, "https_required", "HTTPS required", NULL); return; }
        if (!hb_same_origin(msg)) { hbu_error(msg, 403, "forbidden", "invalid request origin", NULL); return; }
        if (!strcmp(path, "/account/api/config") && !strcmp(method, "GET")) {
            int open = hbm_registration_open(srv->db);
            if (open < 0) { hbu_error(msg, 500, "server_error", "configuration unavailable", NULL); return; }
            hbu_respond_json(msg, 200, open ? "{\"registration_open\":true,\"email_delivery\":false}" : "{\"registration_open\":false,\"email_delivery\":false}"); return;
        }
        if (!strcmp(path, "/account/api/session") && !strcmp(method, "GET")) { hb_account_session(srv, msg); return; }
        if (strcmp(method, "POST") && strcmp(method, "GET")) { hbu_error(msg, 405, "bad_request", "method not allowed", NULL); return; }
        g_autofree char *mapped = g_strconcat("/v1/", path + strlen("/account/api/"), NULL);
        hb_account_dispatch(srv, msg, mapped, query);
        if (!strcmp(mapped, "/v1/logout") && soup_server_message_get_status(msg) == 200)
            soup_message_headers_append(soup_server_message_get_response_headers(msg), "Set-Cookie", "hb_account=; Path=/account/api; HttpOnly; Secure; SameSite=Strict; Max-Age=0");
        return;
    }
    const char *name = NULL, *type = "text/javascript; charset=utf-8";
    if (!strcmp(path, "/account/")) { name = "account.html"; type = "text/html; charset=utf-8"; }
    if (!strcmp(path, "/account/admin.css")) { name = "admin.css"; type = "text/css; charset=utf-8"; }
    if (!strcmp(path, "/account/account.css")) { name = "account.css"; type = "text/css; charset=utf-8"; }
    const char *assets[] = {"account.js", "account-crypto.js", "wordlist.js", "vendor/libsodium-sumo.js", "vendor/libsodium-wrappers.js", "vendor/qrcode.js", "vendor/libsodium-sumo.LICENSE", "vendor/libsodium-wrappers-sumo.LICENSE", "vendor/qrcode.LICENSE", "vendor/sources.json"};
    for (size_t i = 0; i < G_N_ELEMENTS(assets); i++) {
        g_autofree char *expected = g_strconcat("/account/", assets[i], NULL);
        if (!strcmp(path, expected)) name = assets[i];
    }
    if (name && g_str_has_suffix(name, ".LICENSE")) type = "text/plain; charset=utf-8";
    if (name && g_str_has_suffix(name, ".json")) type = "application/json";
    if (!name || strcmp(method, "GET")) { soup_server_message_set_status(msg, 404, NULL); return; }
    g_autofree char *resource = g_strconcat("/com/harbor/admin/", name, NULL);
    g_autoptr(GBytes) bytes = g_resources_lookup_data(resource, G_RESOURCE_LOOKUP_FLAGS_NONE, NULL);
    if (!bytes) { soup_server_message_set_status(msg, 500, NULL); return; }
    gsize n; const char *data = g_bytes_get_data(bytes, &n);
    soup_server_message_set_status(msg, 200, NULL); soup_server_message_set_response(msg, type, SOUP_MEMORY_COPY, data, n);
}

static void early(SoupServer *server, SoupServerMessage *msg, const char *path, GHashTable *query, gpointer u)
{
    (void)server; (void)query; (void)u;
    if (!g_str_has_prefix(path, "/account/api/") || strcmp(soup_server_message_get_method(msg), "POST")) return;
    web_headers(msg);
    SoupMessageHeaders *h = soup_server_message_get_request_headers(msg);
    if (soup_message_headers_get_encoding(h) != SOUP_ENCODING_CONTENT_LENGTH || soup_message_headers_get_content_length(h) > 64 * 1024) {
        soup_message_body_set_accumulate(soup_server_message_get_request_body(msg), FALSE);
        hbu_error(msg, 413, "too_large", "JSON request must be no larger than 64 KiB", NULL);
    } else if (g_strcmp0(soup_message_headers_get_content_type(h, NULL), "application/json")) {
        soup_message_body_set_accumulate(soup_server_message_get_request_body(msg), FALSE);
        hbu_error(msg, 415, "unsupported_media_type", "application/json required", NULL);
    }
}

void hb_account_attach(hb_srv *srv)
{
    soup_server_add_early_handler(srv->soup, "/account", early, srv, NULL);
    soup_server_add_handler(srv->soup, "/account", route, srv, NULL);
}
