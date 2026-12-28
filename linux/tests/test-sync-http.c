/* Exercise production HTTP dispatch against a real loopback HTTP listener. */
#include <libsoup/soup.h>

/* Observe completion of the real production callback, without a timing sleep. */
typedef struct { GAsyncReadyCallback callback; gpointer data; } ObservedWs;
static guint handshake_callbacks;
static void observed_ws_done(GObject *source, GAsyncResult *result, gpointer data)
{
    ObservedWs *observed = data;
    observed->callback(source, result, observed->data);
    handshake_callbacks++;
    g_free(observed);
}
static void observed_ws_connect(SoupSession *session, SoupMessage *message,
    const char *origin, char **protocols, int priority, GCancellable *cancel,
    GAsyncReadyCallback callback, gpointer data)
{
    ObservedWs *observed = g_new0(ObservedWs, 1);
    observed->callback = callback;
    observed->data = data;
    soup_session_websocket_connect_async(session, message, origin, protocols,
        priority, cancel, observed_ws_done, observed);
}
#define soup_session_websocket_connect_async observed_ws_connect
#include "../src/hb-sync.c"
#undef soup_session_websocket_connect_async

int hb_opt_restart = 0;
static const char *expected_auth;
static guint received, completed;
static guint expected_status = 200;

static void serve(SoupServer *server, SoupServerMessage *msg,
                  const char *path, GHashTable *query, gpointer data)
{
    (void)server; (void)path; (void)query; (void)data;
    const char *auth = soup_message_headers_get_one(
        soup_server_message_get_request_headers(msg), "Authorization");
    g_assert_cmpstr(auth, ==, expected_auth);
    received++;
    soup_server_message_set_status(msg, SOUP_STATUS_OK, NULL);
    soup_server_message_set_response(msg, "application/json",
                                    SOUP_MEMORY_STATIC, "{}", 2);
}

static void done(HbSyncService *s, guint status, const char *body,
                 JsonObject *obj, gpointer data)
{
    (void)s; (void)body; (void)obj; (void)data;
    g_assert_cmpuint(status, ==, expected_status);
    completed++;
}

static gboolean timeout(gpointer data)
{
    (void)data;
    g_error("HTTP fixture timed out");
    return G_SOURCE_REMOVE;
}

static void credentials(void)
{
    g_autoptr(SoupServer) server = soup_server_new(NULL, NULL);
    g_autoptr(GError) error = NULL;
    soup_server_add_handler(server, NULL, serve, NULL, NULL);
    g_assert_true(soup_server_listen_local(server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, &error));
    GSList *uris = soup_server_get_uris(server);
    g_autofree char *raw_url = g_uri_to_string(uris->data);
    g_autofree char *url = hb_sync_check_server(raw_url);
    g_assert_nonnull(url);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    HbSyncService service = {0};
    service.sess = soup_session_new();
    service.token = "existing-account-token";
    const char *paths[] = {"/v1/prelogin", "/v1/login", "/v1/register",
        "/v1/recover/start", "/v1/recover/finish", "/v1/objects", "/v1/logout"};
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    for (guint i = 0; i < G_N_ELEMENTS(paths); i++) {
        gboolean authed = i == 5;
        expected_auth = i >= 5 ? "Bearer existing-account-token" : NULL;
        http(&service, url, "POST", paths[i], "{}", authed, NULL, done, NULL);
        while (completed <= i) g_main_context_iteration(NULL, TRUE);
        g_assert_cmpuint(received, ==, i + 1);
    }
    expected_status = 0;
    http(&service, NULL, "POST", "/v1/login", NULL, FALSE, NULL, done, NULL);
    g_assert_cmpuint(completed, ==, G_N_ELEMENTS(paths) + 1);
    g_autoptr(GCancellable) cancel = g_cancellable_new();
    g_cancellable_cancel(cancel);
    http(&service, url, "POST", "/v1/login", NULL, FALSE, cancel, done, NULL);
    while (completed < G_N_ELEMENTS(paths) + 2) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpuint(received, ==, G_N_ELEMENTS(paths));
    g_source_remove(timer);
    g_object_unref(service.sess);
}

static char *redirect_target;
static char *chain_target;
static guint redirected_hits, origin_hits;
static guint redirect_status;

static void redirect_server(SoupServer *srv, SoupServerMessage *msg,
                            const char *path, GHashTable *query, gpointer data)
{
    (void)srv; (void)query; (void)data;
    origin_hits++;
    g_assert_cmpstr(soup_message_headers_get_one(
        soup_server_message_get_request_headers(msg), "Authorization"),
        ==, "Bearer redirect-token");
    if (!strcmp(path, "/start")) {
        soup_server_message_set_redirect(msg, redirect_status, redirect_target);
    } else if (!strcmp(path, "/chain")) {
        soup_server_message_set_redirect(msg, redirect_status, chain_target);
    } else {
        soup_server_message_set_status(msg, 200, NULL);
        soup_server_message_set_response(msg, "application/json",
                                        SOUP_MEMORY_STATIC, "{}", 2);
    }
}

static void redirect_sink(SoupServer *srv, SoupServerMessage *msg,
                          const char *path, GHashTable *query, gpointer data)
{
    (void)srv; (void)path; (void)query; (void)data;
    redirected_hits++;
    soup_server_message_set_status(msg, 200, NULL);
}

static char *listen_url(SoupServer *srv)
{
    g_assert_true(soup_server_listen_local(srv, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(srv);
    char *url = g_uri_to_string(uris->data);
    url[strlen(url)-1] = 0;
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    return url;
}

static void redirects(void)
{
    g_autoptr(SoupServer) origin = soup_server_new(NULL, NULL);
    g_autoptr(SoupServer) sink = soup_server_new(NULL, NULL);
    soup_server_add_handler(origin, NULL, redirect_server, NULL, NULL);
    soup_server_add_handler(sink, NULL, redirect_sink, NULL, NULL);
    g_autofree char *url = listen_url(origin);
    g_autofree char *other = listen_url(sink);
    HbSyncService service = {0};
    service.sess = soup_session_new();
    service.token = "redirect-token";
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    const guint codes[] = {301, 302, 303, 307, 308};
    for (guint i = 0; i < G_N_ELEMENTS(codes); i++) {
        redirect_status = codes[i];
        for (guint post = 0; post < 2; post++) {
            for (guint same = 0; same < 2; same++) {
                redirect_target = same ? "/finish" : other;
                /* libsoup does not automatically replay POST for 307/308. */
                gboolean follows = same && (!post || codes[i] < 307);
                expected_status = follows ? 200 : codes[i];
                guint before = completed, hits = origin_hits;
                http(&service, url, post ? "POST" : "GET", "/start",
                     post ? "{}" : NULL, TRUE, NULL, done, NULL);
                while (completed == before) g_main_context_iteration(NULL, TRUE);
                g_assert_cmpuint(origin_hits - hits, ==, follows ? 2 : 1);
                g_assert_cmpuint(redirected_hits, ==, 0);
            }
        }
        redirect_target = "/chain";
        chain_target = other;
        expected_status = codes[i];
        guint before = completed, hits = origin_hits;
        http(&service, url, "GET", "/start", NULL, TRUE, NULL, done, NULL);
        while (completed == before) g_main_context_iteration(NULL, TRUE);
        g_assert_cmpuint(origin_hits - hits, ==, 2);
        g_assert_cmpuint(redirected_hits, ==, 0);
    }
    g_source_remove(timer);
    g_object_unref(service.sess);
}

static void ws_redirect_done(GObject *source, GAsyncResult *res, gpointer data)
{
    (void)data;
    g_autoptr(GError) error = NULL;
    SoupWebsocketConnection *conn = soup_session_websocket_connect_finish(
        SOUP_SESSION(source), res, &error);
    g_assert_null(conn);
    g_assert_nonnull(error);
    completed++;
}

static void websocket_redirects(void)
{
    g_autoptr(SoupServer) origin = soup_server_new(NULL, NULL);
    g_autoptr(SoupServer) sink = soup_server_new(NULL, NULL);
    soup_server_add_handler(origin, NULL, redirect_server, NULL, NULL);
    soup_server_add_handler(sink, NULL, redirect_sink, NULL, NULL);
    g_autofree char *url = listen_url(origin);
    g_autofree char *other = listen_url(sink);
    g_autofree char *endpoint = g_strconcat(url, "/start", NULL);
    g_autoptr(SoupSession) session = soup_session_new();
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    const guint codes[] = {301, 302, 303, 307, 308};
    redirect_target = other;
    for (guint i = 0; i < G_N_ELEMENTS(codes); i++) {
        redirect_status = codes[i];
        g_autoptr(SoupMessage) msg = soup_message_new("GET", endpoint);
        hb_transport_guard(msg);
        soup_message_headers_append(soup_message_get_request_headers(msg),
                                    "Authorization", "Bearer redirect-token");
        guint before = completed, hits = origin_hits, sink_hits = redirected_hits;
        soup_session_websocket_connect_async(session, msg, NULL, NULL,
            G_PRIORITY_DEFAULT, NULL, ws_redirect_done, NULL);
        while (completed == before) g_main_context_iteration(NULL, TRUE);
        g_assert_cmpuint(origin_hits - hits, ==, 1);
        g_assert_cmpuint(redirected_hits, ==, sink_hits);
    }
    g_source_remove(timer);
}

static guint accepted_handshakes;
static void accepted_ws(SoupServer *server, SoupServerMessage *message,
                        const char *path, SoupWebsocketConnection *connection,
                        gpointer data)
{
    (void)server; (void)message; (void)path; (void)connection; (void)data;
    accepted_handshakes++;
}

static void stale_handshake(gconstpointer data)
{
    gboolean success = GPOINTER_TO_INT(data);
    g_autoptr(SoupServer) server = soup_server_new(NULL, NULL);
    if (success)
        soup_server_add_websocket_handler(server, "/v1/ws", NULL, NULL, accepted_ws, NULL, NULL);
    g_autofree char *url = listen_url(server);
    HbSyncService *service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    service->sess = soup_session_new();
    service->server_url = g_strdup(url);
    service->token = g_strdup("fixture-token");
    service->state = HB_SYNC_IDLE;
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    for (guint replacement = 0; replacement < 2; replacement++) {
        guint before = handshake_callbacks, accepted = accepted_handshakes;
        service->state = HB_SYNC_IDLE;
        hb_request_cancel(&service->ws_request);
        ws_connect(service);
        g_assert_true(service->ws_request.pending);
        /* Invalidate before delivering the pending real network handshake. */
        ws_close_conn(service);
        if (replacement) {
            uint64_t ticket;
            g_assert_cmpint(hb_request_begin(&service->ws_request, &ticket), ==, HB_OK);
        } else {
            service->state = HB_SYNC_SIGNED_OUT;
            ++service->gen;
        }
        while (handshake_callbacks == before) g_main_context_iteration(NULL, TRUE);
        g_assert_cmpuint(accepted_handshakes - accepted, ==, success ? 1 : 0);
        g_assert_null(service->ws);
        g_assert_false(service->ws_open);
        g_assert_cmpint(service->ws_request.pending, ==, replacement);
        g_assert_cmpuint(service->ws_retry_src, ==, 0);
        g_assert_cmpuint(service->ws_check_src, ==, 0);
    }
    g_source_remove(timer);
    ws_close_conn(service);
    soup_session_abort(service->sess);
    g_object_unref(service->sess);
    g_free(service->token);
    g_free(service->server_url);
    g_object_unref(service);
}

static void origins(void)
{
    g_autoptr(GUri) initial = g_uri_parse("https://example.test/path", 0, NULL);
    const struct { const char *url; gboolean same; } cases[] = {
        {"https://EXAMPLE.test:443/next", TRUE},
        {"wss://example.test/next", TRUE},
        {"http://example.test/next", FALSE},
        {"https://example.test:444/next", FALSE},
        {"https://example.test.evil/next", FALSE},
        {"https://user@example.test/next", FALSE},
        {"file:///next", FALSE},
    };
    for (guint i = 0; i < G_N_ELEMENTS(cases); i++) {
        g_autoptr(GUri) next = g_uri_parse(cases[i].url, 0, NULL);
        g_assert_cmpint(hb_transport_same_origin(initial, next), ==, cases[i].same);
    }
}

static void server_addresses(void)
{
    const struct { const char *input, *output; } valid[] = {
        {"https://sync.example", "https://sync.example"},
        {"  HTTPS://sync.example/  ", "https://sync.example"},
        {"https://sync.example:443/", "https://sync.example:443"},
        {"http://LOCALHOST:8787/", "http://LOCALHOST:8787"},
        {"http://127.2.3.4", "http://127.2.3.4"},
        {"http://[::1]:8787/", "http://[::1]:8787"},
        {"https://[2001:db8::1]", "https://[2001:db8::1]"},
        {"https://sync.example/a%2Fb/", "https://sync.example/a%2Fb"},
    };
    for (guint i = 0; i < G_N_ELEMENTS(valid); i++) {
        g_autofree char *out = hb_sync_check_server(valid[i].input);
        g_assert_cmpstr(out, ==, valid[i].output);
        g_autoptr(SoupMessage) msg = soup_message_new("GET", out);
        g_assert_nonnull(msg);
    }
    const char *invalid[] = {NULL, "", "http://remote.example",
        "http://127.evil.example", "http://127.1", "http://127.0.0.999",
        "http://[::ffff:127.0.0.1]", "ftp://localhost",
        "https://user:password@sync.example/path",
        "https://sync.example?x=1", "https://sync.example/path#fragment",
        "https://sync.example/path?", "https://sync.example/#",
        "https://sync.example:65536", "https://"};
    for (guint i = 0; i < G_N_ELEMENTS(invalid); i++) {
        g_autofree char *out = hb_sync_check_server(invalid[i]);
        g_assert_null(out);
    }
    g_autofree char *large = g_strnfill(2001, 'a');
    g_assert_null(hb_sync_check_server(large));
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/sync-http/credentials", credentials);
    g_test_add_func("/sync-http/server-addresses", server_addresses);
    g_test_add_func("/sync-http/redirects", redirects);
    g_test_add_func("/sync-http/origins", origins);
    g_test_add_func("/sync-http/websocket-redirects", websocket_redirects);
    g_test_add_data_func("/sync-http/stale-ws-success", GINT_TO_POINTER(TRUE), stale_handshake);
    g_test_add_data_func("/sync-http/stale-ws-failure", GINT_TO_POINTER(FALSE), stale_handshake);
    return g_test_run();
}
