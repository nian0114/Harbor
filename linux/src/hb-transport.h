#ifndef HB_TRANSPORT_H
#define HB_TRANSPORT_H

#include <libsoup/soup.h>
#include <harbor/client_policy.h>

/* Main-thread request policy. The returned cancellable is owned by message;
 * pass it to libsoup instead of parent. A policy rejection cancels only this
 * request. directory scopes public certificate pins independently of Vault. */
GCancellable *hb_transport_secure(SoupMessage *message, const char *directory,
                                  GCancellable *parent);
const char *hb_transport_error(SoupMessage *message);
char *hb_transport_pin(const char *directory, const char *server, GError **error);
/* Forget only the pin the user actually reviewed; NULL means no saved pin. */
gboolean hb_transport_forget_pin(const char *directory, const char *server,
                                 const char *reviewed_pin, GError **error);

/* HTTP and WebSocket handshakes use the same origin and port rules. */
static inline int hb_transport_port(GUri *uri)
{
    int port = g_uri_get_port(uri);
    if (port >= 0) return port;
    const char *scheme = g_uri_get_scheme(uri);
    return !g_ascii_strcasecmp(scheme, "https") ||
           !g_ascii_strcasecmp(scheme, "wss") ? 443 : 80;
}

static inline int hb_transport_scheme(GUri *uri)
{
    const char *s = g_uri_get_scheme(uri);
    if (!s) return 0;
    if (!g_ascii_strcasecmp(s, "https") || !g_ascii_strcasecmp(s, "wss")) return 2;
    if (!g_ascii_strcasecmp(s, "http") || !g_ascii_strcasecmp(s, "ws")) return 1;
    return 0;
}

static inline gboolean hb_transport_same_origin(GUri *a, GUri *b)
{
    if (!a || !b || g_uri_get_userinfo(a) || g_uri_get_userinfo(b) ||
        !hb_transport_scheme(a) || !hb_transport_scheme(b)) return FALSE;
    return hb_client_redirect_allowed(g_uri_get_host(a), hb_transport_port(a),
        hb_transport_scheme(a) == 2, g_uri_get_host(b), hb_transport_port(b),
        hb_transport_scheme(b) == 2);
}

static void hb_transport_redirect(SoupMessage *msg, gpointer unused)
{
    (void)unused;
    /* Default deny for every response, including subsequent redirect hops. */
    soup_message_add_flags(msg, SOUP_MESSAGE_NO_REDIRECT);
    guint status = soup_message_get_status(msg);
    if (status < 300 || status >= 400) return;
    const char *location = soup_message_headers_get_one(
        soup_message_get_response_headers(msg), "Location");
    if (!location) return;
    GUri *initial = g_object_get_data(G_OBJECT(msg), "hb-initial-origin");
    g_autoptr(GUri) next = g_uri_parse_relative(soup_message_get_uri(msg),
                                              location, G_URI_FLAGS_NONE, NULL);
    if (hb_transport_same_origin(initial, next)) {
        soup_message_remove_flags(msg, SOUP_MESSAGE_NO_REDIRECT);
    } else {
        /* Also disable the Location handler installed at queue time. */
        soup_message_headers_remove(soup_message_get_response_headers(msg), "Location");
    }
}

static inline void hb_transport_guard(SoupMessage *msg)
{
    g_object_set_data_full(G_OBJECT(msg), "hb-initial-origin",
                          g_uri_ref(soup_message_get_uri(msg)), (GDestroyNotify)g_uri_unref);
    g_signal_connect(msg, "got-headers", G_CALLBACK(hb_transport_redirect), NULL);
}

#endif
