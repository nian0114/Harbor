#include "../src/hb-transport.h"
#include <glib/gstdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *fixtures;
static int tls12_port;
static char *directory, *base;
static SoupServer *server;
static SoupSession *session;
static GPtrArray *websockets;
static guint hits;
static gboolean finished, expected_ok, is_ws;
static guint wrote;
static SoupMessage *request_message;

static void serve(SoupServer *s, SoupServerMessage *message, const char *path,
                   GHashTable *query, gpointer data)
{
    (void)s; (void)query; (void)data;
    hits++;
    g_assert_cmpstr(soup_message_headers_get_one(
        soup_server_message_get_request_headers(message), "Authorization"), ==, "Bearer fixture-secret");
    if (!strcmp(path, "/redirect")) {
        soup_server_message_set_redirect(message, SOUP_STATUS_FOUND, "/ok");
    } else {
        soup_server_message_set_status(message, SOUP_STATUS_OK, NULL);
        soup_server_message_set_response(message, "text/plain", SOUP_MEMORY_STATIC, "ok", 2);
    }
}

static void websocket(SoupServer *s, SoupServerMessage *m, const char *path,
                       SoupWebsocketConnection *connection, gpointer data)
{
    (void)s; (void)path; (void)data;
    hits++;
    g_assert_cmpstr(soup_message_headers_get_one(soup_server_message_get_request_headers(m),
                                               "Authorization"), ==, "Bearer fixture-secret");
    g_ptr_array_add(websockets, g_object_ref(connection));
}

static void certificate(const char *name, const char *key_name)
{
    g_autofree char *pem = g_strdup_printf("%s/%s.pem", fixtures, name);
    g_autofree char *key = g_strdup_printf("%s/%s.key", fixtures, key_name);
    g_autoptr(GError) error = NULL;
    g_autoptr(GTlsCertificate) cert = g_tls_certificate_new_from_files(pem, key, &error);
    g_assert_no_error(error);
    soup_server_set_tls_certificate(server, cert);
}

static void received(GObject *source, GAsyncResult *result, gpointer data)
{
    (void)data;
    g_autoptr(GError) error = NULL;
    if (is_ws) {
        g_autoptr(SoupWebsocketConnection) ws = soup_session_websocket_connect_finish(
            SOUP_SESSION(source), result, &error);
        g_assert_cmpint(ws != NULL, ==, expected_ok);
        if (ws) soup_websocket_connection_close(ws, 1000, NULL);
    } else {
        g_autoptr(GBytes) bytes = soup_session_send_and_read_finish(
            SOUP_SESSION(source), result, &error);
        g_assert_cmpint(bytes != NULL, ==, expected_ok);
    }
    if (expected_ok) {
        g_assert_no_error(error);
        g_assert_null(hb_transport_error(request_message));
    } else {
        g_assert_nonnull(error);
        g_assert_cmpuint(wrote, ==, 0);
    }
    finished = TRUE;
}

static void wrote_headers(SoupMessage *message, gpointer data)
{
    (void)message; (void)data;
    wrote++;
}

static gboolean timeout(gpointer data)
{
    (void)data;
    g_error("TLS fixture timed out");
    return G_SOURCE_REMOVE;
}

/* A response alone cannot prove non-disclosure: also observe the actual
 * server and libsoup's write signal, with bearer and POST body present. */
static void exchange(SoupMessage *message, GCancellable *cancel, gboolean ws, gboolean ok)
{
    guint before = hits;
    is_ws = ws; expected_ok = ok; finished = FALSE; wrote = 0;
    request_message = message;
    g_signal_connect(message, "wrote-headers", G_CALLBACK(wrote_headers), NULL);
    if (ws)
        soup_session_websocket_connect_async(session, message, NULL, NULL,
                                              G_PRIORITY_DEFAULT, cancel, received, NULL);
    else
        soup_session_send_and_read_async(session, message, G_PRIORITY_DEFAULT,
                                         cancel, received, NULL);
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    while (!finished) g_main_context_iteration(NULL, TRUE);
    g_source_remove(timer);
    if (!ok) g_assert_cmpuint(hits, ==, before);
}

static SoupMessage *request_method(const char *url, gboolean ws, gboolean ok,
                                   GCancellable *parent, const char *method)
{
    SoupMessage *message = soup_message_new(method, url);
    soup_message_headers_append(soup_message_get_request_headers(message),
                                "Authorization", "Bearer fixture-secret");
    if (!strcmp(method, "POST")) {
        g_autoptr(GBytes) body = g_bytes_new_static("private-password", 16);
        soup_message_set_request_body_from_bytes(message, "text/plain", body);
    }
    GCancellable *cancel = hb_transport_secure(message, directory, parent);
    exchange(message, cancel, ws, ok);
    return message;
}

static SoupMessage *request(const char *url, gboolean ws, gboolean ok,
                            GCancellable *parent)
{
    return request_method(url, ws, ok, parent, ws ? "GET" : "POST");
}

static void new_connection(void)
{
    soup_session_abort(session);
    g_ptr_array_set_size(websockets, 0);
}

static void fixture_setup(void)
{
    directory = g_dir_make_tmp("harbor-pin-store-XXXXXX", NULL);
    websockets = g_ptr_array_new_with_free_func(g_object_unref);
    server = soup_server_new(NULL, NULL);
    certificate("first", "first");
    soup_server_add_handler(server, "/ok", serve, NULL, NULL);
    soup_server_add_handler(server, "/redirect", serve, NULL, NULL);
    soup_server_add_websocket_handler(server, "/ws", NULL, NULL, websocket, NULL, NULL);
    g_autoptr(GError) error = NULL;
    g_assert_true(soup_server_listen_local(server, 0,
        SOUP_SERVER_LISTEN_IPV4_ONLY | SOUP_SERVER_LISTEN_HTTPS, &error));
    g_assert_no_error(error);
    GSList *uris = soup_server_get_uris(server);
    g_autofree char *url = g_uri_to_string(uris->data);
    base = g_strndup(url, strlen(url) - 1);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    g_autofree char *ca = g_build_filename(fixtures, "ca.pem", NULL);
    g_autoptr(GTlsDatabase) database = g_tls_file_database_new(ca, &error);
    g_assert_no_error(error);
    session = soup_session_new_with_options("tls-database", database, "timeout", 10, NULL);
}

static char *saved_pin(void)
{
    g_autoptr(GError) error = NULL;
    char *pin = hb_transport_pin(directory, base, &error);
    g_assert_no_error(error);
    return pin;
}

static void tls_policy(void)
{
    fixture_setup();
    g_autofree char *url = g_strconcat(base, "/ok", NULL);
    g_autofree char *ws = g_strdup_printf("wss%s/ws", base + 5);
    g_assert_null(saved_pin());
    g_autoptr(SoupMessage) first = request_method(url, FALSE, TRUE, NULL, "GET");
    g_assert_cmpuint(hits, ==, 1);
    g_autofree char *pin = saved_pin();
    g_autofree char *expected_path = g_build_filename(fixtures, "expected.pin", NULL);
    g_autofree char *expected = NULL;
    g_assert_true(g_file_get_contents(expected_path, &expected, NULL, NULL));
    g_assert_cmpstr(pin, ==, expected);
    g_autoptr(SoupMessage) pooled = request_method(url, FALSE, TRUE, NULL, "GET");
    g_assert_cmpuint(soup_message_get_connection_id(first), ==,
                     soup_message_get_connection_id(pooled));
    /* Reset between preparing a request and sending it must not repin the
     * certificate cached by the old pooled TLS connection. */
    g_autoptr(SoupMessage) queued = soup_message_new("GET", url);
    soup_message_headers_append(soup_message_get_request_headers(queued),
                                 "Authorization", "Bearer fixture-secret");
    GCancellable *queued_cancel = hb_transport_secure(queued, directory, NULL);
    g_assert_true(hb_transport_forget_pin(directory, base, pin, NULL));
    exchange(queued, queued_cancel, FALSE, FALSE);
    g_assert_nonnull(hb_transport_error(queued));
    g_assert_null(saved_pin());
    g_autoptr(SoupMessage) fresh = request_method(url, FALSE, TRUE, NULL, "GET");
    g_assert_cmpuint(soup_message_get_connection_id(first), !=,
                     soup_message_get_connection_id(fresh));
    g_autoptr(SoupMessage) ws_first = request(ws, TRUE, TRUE, NULL);
    g_autofree char *ws_pin = hb_transport_pin(directory, ws, NULL);
    g_assert_cmpstr(ws_pin, ==, pin);
    new_connection();
    certificate("renewed", "first");
    g_autoptr(SoupMessage) renewed = request(url, FALSE, TRUE, NULL);
    g_autofree char *renewed_pin = saved_pin();
    g_assert_cmpstr(renewed_pin, ==, pin);
    new_connection();
    certificate("changed", "changed");
    g_autoptr(GCancellable) parent = g_cancellable_new();
    g_autoptr(SoupMessage) changed = request(url, FALSE, FALSE, parent);
    g_assert_false(g_cancellable_is_cancelled(parent));
    g_assert_nonnull(strstr(hb_transport_error(changed), pin));
    g_autoptr(SoupMessage) changed_ws = request(ws, TRUE, FALSE, NULL);
    g_assert_nonnull(hb_transport_error(changed_ws));
    g_autofree char *unchanged = saved_pin();
    g_assert_cmpstr(unchanged, ==, pin);
    g_assert_true(hb_transport_forget_pin(directory, base, pin, NULL));
    g_autoptr(SoupMessage) trusted_again = request(url, FALSE, TRUE, NULL);
    g_autofree char *replacement = saved_pin();
    g_assert_cmpstr(replacement, !=, pin);
    g_assert_false(hb_transport_forget_pin(directory, base, pin, NULL));
    new_connection();
    certificate("untrusted", "untrusted");
    g_autoptr(SoupMessage) untrusted = request(url, FALSE, FALSE, NULL);
    g_assert_nonnull(hb_transport_error(untrusted));
    g_assert_true(hb_transport_forget_pin(directory, base, replacement, NULL));
    g_autoptr(SoupMessage) still_untrusted = request(ws, TRUE, FALSE, NULL);
    g_assert_null(saved_pin());
    new_connection();
    certificate("wrong", "wrong");
    g_autoptr(SoupMessage) wrong_host = request(url, FALSE, FALSE, NULL);
    g_assert_nonnull(hb_transport_error(wrong_host));
    g_assert_null(saved_pin());
    new_connection();
    certificate("first", "first");
    g_autoptr(SoupMessage) restored = request_method(url, FALSE, TRUE, NULL, "GET");

    /* A pooled connection must re-read storage, not rely on an old approval. */
    g_autofree char *key = g_compute_checksum_for_string(G_CHECKSUM_SHA256, base, -1);
    g_autofree char *path = g_build_filename(directory, "tls-pins", key, NULL);
    g_autofree char *record = NULL;
    g_assert_true(g_file_get_contents(path, &record, NULL, NULL));
    g_assert_true(g_file_set_contents(path, "corrupt", -1, NULL));
    g_autoptr(SoupMessage) corrupt = request_method(url, FALSE, FALSE, NULL, "GET");
    g_assert_nonnull(hb_transport_error(corrupt));
    g_assert_cmpuint(soup_message_get_connection_id(restored), ==,
                     soup_message_get_connection_id(corrupt));
    g_assert_false(hb_transport_forget_pin(directory, base, pin, NULL));
    g_assert_true(g_file_set_contents(path, record, -1, NULL));
    g_assert_cmpint(g_chmod(path, 0600), ==, 0);
    g_assert_cmpint(g_chmod(path, 0644), ==, 0);
    g_autoptr(SoupMessage) permissions = request(ws, TRUE, FALSE, NULL);
    g_assert_cmpint(g_chmod(path, 0600), ==, 0);
    g_autofree char *backup = g_strconcat(path, ".backup", NULL);
    g_assert_cmpint(g_rename(path, backup), ==, 0);
    g_assert_cmpint(symlink(backup, path), ==, 0);
    g_autoptr(SoupMessage) symlinked = request(url, FALSE, FALSE, NULL);
    g_assert_cmpint(g_unlink(path), ==, 0);
    g_assert_cmpint(g_rename(backup, path), ==, 0);

    g_assert_true(hb_transport_forget_pin(directory, base, pin, NULL));
    g_autofree char *pin_dir = g_build_filename(directory, "tls-pins", NULL);
    g_assert_cmpint(g_chmod(pin_dir, 0500), ==, 0);
    g_autoptr(SoupMessage) unwritable = request(url, FALSE, FALSE, NULL);
    g_assert_nonnull(hb_transport_error(unwritable));
    g_assert_cmpint(g_chmod(pin_dir, 0700), ==, 0);
    g_assert_null(saved_pin());
    g_autoptr(SoupMessage) retry = request(url, FALSE, TRUE, NULL);

    g_autofree char *old_tls = g_strdup_printf("https://127.0.0.1:%d/ok", tls12_port);
    g_autoptr(SoupMessage) tls12 = request(old_tls, FALSE, FALSE, NULL);
    g_assert_cmpint(soup_message_get_tls_protocol_version(tls12), ==, G_TLS_PROTOCOL_VERSION_TLS_1_2);
    g_assert_nonnull(hb_transport_error(tls12));
    g_autofree char *old_ws = g_strdup_printf("wss://127.0.0.1:%d/ws", tls12_port);
    g_autoptr(SoupMessage) tls12_ws = request(old_ws, TRUE, FALSE, NULL);

    g_autoptr(SoupMessage) insecure = request("http://example.invalid/private", FALSE, FALSE, NULL);
    g_assert_nonnull(hb_transport_error(insecure));
    g_cancellable_cancel(parent);
    g_autoptr(SoupMessage) cancelled = request(url, FALSE, FALSE, parent);
    g_assert_null(hb_transport_error(cancelled));
    g_autofree char *redirect = g_strconcat(base, "/redirect", NULL);
    g_autoptr(SoupMessage) redirected = request(redirect, FALSE, TRUE, NULL);

    new_connection();
    g_object_unref(session);
    soup_server_disconnect(server);
    g_object_unref(server);
    g_ptr_array_unref(websockets);
    g_assert_true(hb_transport_forget_pin(directory, base, pin, NULL));
    g_assert_cmpint(g_rmdir(pin_dir), ==, 0);
    g_assert_cmpint(g_rmdir(directory), ==, 0);
    g_free(directory); g_free(base);
}

int main(int argc, char **argv)
{
    g_assert_cmpint(argc, >=, 3);
    fixtures = argv[1]; tls12_port = atoi(argv[2]);
    /* Consume fixture arguments before GLib's test argument parser. */
    argv[2] = argv[0]; argv += 2; argc -= 2;
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/transport/tls-pin-policy", tls_policy);
    return g_test_run();
}
