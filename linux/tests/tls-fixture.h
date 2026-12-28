/* Real TLS peers for service-entry tests. Only local storage/account discovery
 * is substituted by the callers; libsoup and the transport guard are real. */
#include <libsoup/soup.h>
#include <glib/gstdio.h>
#include "../src/hb-transport.h"

static const char *tls_files;
static int tls12_port;
static char *tls_directory, *tls_base;
static SoupServer *tls_server;
static SoupSession *tls_session;
static GPtrArray *tls_sockets;
static guint tls_hits;
static const char *tls_auth;
static gboolean tls_completed, tls_ok, tls_rotate_after_post;
static const char *tls_error;

static void tls_certificate(const char *name)
{
    g_autofree char *pem = g_strdup_printf("%s/%s.pem", tls_files, name);
    g_autofree char *key = g_strdup_printf("%s/%s.key", tls_files, name);
    g_autoptr(GError) error = NULL;
    g_autoptr(GTlsCertificate) cert = g_tls_certificate_new_from_files(pem, key, &error);
    g_assert_no_error(error);
    soup_server_set_tls_certificate(tls_server, cert);
}

static void tls_count(SoupServerMessage *message)
{
    tls_hits++;
    g_assert_cmpstr(soup_message_headers_get_one(
        soup_server_message_get_request_headers(message), "Authorization"), ==, tls_auth);
}

static void tls_serve(SoupServer *server, SoupServerMessage *message,
                      const char *path, GHashTable *query, gpointer data)
{
    (void)server; (void)path; (void)query; (void)data;
    /* Leave upgrades unhandled so libsoup can perform the WebSocket handshake
     * after the ordinary HTTP callback. Its handler records accepted joins. */
    const char *upgrade = soup_message_headers_get_one(
        soup_server_message_get_request_headers(message), "Upgrade");
    if (upgrade && !g_ascii_strcasecmp(upgrade, "websocket")) return;
    tls_count(message);
    static const char body[] = "{\"devices\":[],\"shares\":[]}";
    soup_server_message_set_status(message, SOUP_STATUS_OK, NULL);
    soup_server_message_set_response(message, "application/json", SOUP_MEMORY_STATIC,
                                     body, sizeof body - 1);
    if (tls_rotate_after_post && !strcmp(soup_server_message_get_method(message), "POST")) {
        tls_rotate_after_post = FALSE;
        soup_message_headers_replace(soup_server_message_get_response_headers(message),
                                      "Connection", "close");
        tls_certificate("changed");
    }
}

static void tls_websocket(SoupServer *server, SoupServerMessage *message,
                          const char *path, SoupWebsocketConnection *connection, gpointer data)
{
    (void)server; (void)path; (void)data;
    tls_count(message);
    g_ptr_array_add(tls_sockets, g_object_ref(connection));
}

static gboolean tls_timeout(gpointer data)
{
    (void)data;
    g_error("Service TLS test timed out");
    return G_SOURCE_REMOVE;
}

static void tls_wait(void)
{
    guint timer = g_timeout_add_seconds(10, tls_timeout, NULL);
    while (!tls_completed) g_main_context_iteration(NULL, TRUE);
    g_source_remove(timer);
    tls_completed = FALSE;
}

static void tls_setup(void)
{
    tls_directory = g_dir_make_tmp("harbor-service-tls-XXXXXX", NULL);
    tls_sockets = g_ptr_array_new_with_free_func(g_object_unref);
    tls_server = soup_server_new(NULL, NULL);
    tls_certificate("first");
    soup_server_add_handler(tls_server, NULL, tls_serve, NULL, NULL);
    soup_server_add_websocket_handler(tls_server, NULL, NULL, NULL, tls_websocket, NULL, NULL);
    g_assert_true(soup_server_listen_local(tls_server, 0,
        SOUP_SERVER_LISTEN_IPV4_ONLY | SOUP_SERVER_LISTEN_HTTPS, NULL));
    GSList *uris = soup_server_get_uris(tls_server);
    tls_base = g_uri_to_string(uris->data);
    tls_base[strlen(tls_base) - 1] = 0;
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    g_autofree char *ca = g_build_filename(tls_files, "ca.pem", NULL);
    g_autoptr(GTlsDatabase) database = g_tls_file_database_new(ca, NULL);
    tls_session = soup_session_new_with_options("tls-database", database, "timeout", 10, NULL);
}

static void tls_cleanup(void)
{
    soup_session_abort(tls_session);
    g_object_unref(tls_session);
    g_ptr_array_unref(tls_sockets);
    soup_server_disconnect(tls_server);
    g_object_unref(tls_server);
    g_autofree char *pin = hb_transport_pin(tls_directory, tls_base, NULL);
    g_assert_nonnull(pin);
    g_assert_true(hb_transport_forget_pin(tls_directory, tls_base, pin, NULL));
    g_autofree char *pins = g_build_filename(tls_directory, "tls-pins", NULL);
    g_assert_cmpint(g_rmdir(pins), ==, 0);
    g_assert_cmpint(g_rmdir(tls_directory), ==, 0);
    g_free(tls_directory); g_free(tls_base);
}
