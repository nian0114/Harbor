/* Production Linux peer transport and GTK input, real core owner and local PTY.
 * The loopback relay routes encrypted frames; only account discovery is stubbed. */
#include "../src/hb-sync.h"
#include "../src/hb-terminal.h"
#include <string.h>

static const char *account_server;
static uint8_t account_key[32] = {7};
HbSyncService *hb_sync_service_default(void) { return (HbSyncService *)account_key; }
HbSyncState hb_sync_service_state(HbSyncService *s) { (void)s; return HB_SYNC_IDLE; }
guint hb_sync_service_generation(HbSyncService *s) { (void)s; return 1; }
const char *hb_sync_service_server(HbSyncService *s) { (void)s; return account_server; }
const char *hb_sync_service_token(HbSyncService *s) { (void)s; return "fixture-token"; }
const char *hb_sync_service_data_dir(HbSyncService *s) { (void)s; return NULL; }
const char *hb_sync_service_device_id(HbSyncService *s) { (void)s; return "fixture-device"; }
const char *hb_sync_service_device_name(HbSyncService *s) { (void)s; return "fixture-name"; }
gboolean hb_sync_service_vk_copy(HbSyncService *s, uint8_t out[32])
{ (void)s; memcpy(out, account_key, sizeof account_key); return TRUE; }

#include "../src/hb-share.c"

typedef struct {
    SoupServer *server;
    SoupWebsocketConnection *socket;
    HbShareService *service;
    hb_share_peer_ctx *peer;
    hb_share_owner *owner;
    hb_session *local;
    HbTerminal *terminal;
    gboolean guest, keyed, snapshot, ended;
    guint inputs, permission_events;
} Fixture;

#define WAIT_UNTIL(condition) do { while (!(condition)) g_main_context_iteration(NULL, TRUE); } while (0)
static gboolean expired(gpointer data)
{ (void)data; g_error("Shared input fixture timed out"); return G_SOURCE_REMOVE; }

static gboolean screen_has(hb_vt *vt, const char *needle)
{
    int rows, cols; hb_vt_size(vt, &rows, &cols);
    hb_vt_lock(vt);
    char *text = hb_vt_get_text(vt, 0, 0, rows - 1, cols - 1, false);
    hb_vt_unlock(vt);
    gboolean found = text && strstr(text, needle);
    g_free(text);
    return found;
}

static void route_owner(Fixture *f)
{
    hb_share_frame frame;
    while (hb_share_owner_next_frame(f->owner, &frame)) {
        if (frame.is_text) {
            if (g_strstr_len((char *)frame.data, frame.len, "\"pake_ok\""))
                f->keyed = TRUE;
        } else if (f->socket && (!frame.to || frame.to == 2) &&
                   (!f->guest || f->keyed || frame.data[0] > HB_FR_NOTICE)) {
            soup_websocket_connection_send_binary(f->socket, frame.data, frame.len);
        }
        hb_share_frame_clear(&frame);
    }
    hb_share_event event;
    while (hb_share_owner_next_event(f->owner, &event))
        hb_share_event_clear(&event);
}
static gboolean owner_ready(int fd, GIOCondition condition, gpointer data)
{
    (void)fd; g_assert_false(condition & (G_IO_ERR | G_IO_HUP));
    route_owner(data); return G_SOURCE_CONTINUE;
}
static gboolean local_ready(int fd, GIOCondition condition, gpointer data)
{
    (void)fd; (void)condition; Fixture *f = data;
    hb_sess_event event;
    while (hb_session_next_event(f->local, &event)) hb_sess_event_clear(&event);
    return G_SOURCE_CONTINUE;
}
static void from_peer(SoupWebsocketConnection *socket, gint type, GBytes *message, gpointer data)
{
    (void)socket; Fixture *f = data;
    gsize n; const uint8_t *bytes = g_bytes_get_data(message, &n);
    g_autofree uint8_t *routed = NULL;
    if (type == SOUP_WEBSOCKET_DATA_BINARY) {
        g_assert_cmpuint(n, >=, 17);
        /* Peer is id 2, owner id 1; both are authenticated frame fields. */
        g_assert_cmpuint(bytes[4], ==, 1);
        g_assert_cmpuint(bytes[8], ==, 2);
        if (bytes[0] == HB_FR_INPUT) {
            f->inputs++;
            /* The application payload must not travel as plaintext. */
            for (gsize i=0; i+7<=n; i++) g_assert_cmpint(memcmp(bytes+i, "PASTE42", 7), !=, 0);
        }
        /* Like the real relay, stamp the authenticated connection id. */
        routed = g_memdup2(bytes, n);
        memset(routed + 5, 0, 4); routed[8] = 2;
        bytes = routed;
    }
    hb_share_owner_incoming(f->owner, bytes, n, type == SOUP_WEBSOCKET_DATA_TEXT);
    route_owner(f);
}
static void connected(SoupServer *server, SoupServerMessage *message,
    const char *path, SoupWebsocketConnection *socket, gpointer data)
{
    (void)server; (void)path; Fixture *f = data;
    g_assert_cmpstr(soup_message_headers_get_one(soup_server_message_get_request_headers(message),
        "Authorization"), ==, f->guest ? NULL : "Bearer fixture-token");
    f->socket = g_object_ref(socket);
    g_signal_connect(socket, "message", G_CALLBACK(from_peer), f);
    const char *joined = f->guest ? "{\"t\":\"joined\",\"id\":2,\"role\":\"guest\"}" :
                                    "{\"t\":\"joined\",\"id\":2,\"role\":\"member\"}";
    hb_share_owner_incoming(f->owner, (const uint8_t *)joined, strlen(joined), true);
    soup_websocket_connection_send_text(socket, "{\"t\":\"hello\",\"id\":2}");
    route_owner(f);
}
static void joined(HbShareService *service, gpointer peer,
    const char *error, gpointer data)
{
    (void)service; Fixture *f = data;
    g_assert_null(error); g_assert_nonnull(peer);
    f->peer = peer;
    hb_terminal_set_external_vt(f->terminal, hb_share_peer_ctx_vt(peer));
}
static void peer_event(HbShareService *service, hb_share_peer_ctx *peer,
    hb_share_event *event, gpointer data)
{
    (void)service; Fixture *f = data;
    g_assert_true(peer == f->peer);
    if (event->type == HB_SH_EV_SNAPSHOT) f->snapshot = TRUE;
    if (event->type == HB_SH_EV_PERM) f->permission_events++;
    if (event->type == HB_SH_EV_ENDED) f->ended = TRUE;
    hb_terminal_set_external_writable(f->terminal, f->snapshot && !f->ended &&
        hb_share_peer_ctx_perm(peer) == HB_SHARE_COLLAB);
}
static void key(Fixture *f, guint value)
{
    g_autoptr(GListModel) controllers = gtk_widget_observe_controllers(GTK_WIDGET(f->terminal));
    gboolean handled = FALSE;
    for (guint i=0; i<g_list_model_get_n_items(controllers); i++) {
        g_autoptr(GObject) controller = g_list_model_get_item(controllers, i);
        if (GTK_IS_EVENT_CONTROLLER_KEY(controller))
            g_signal_emit_by_name(controller, "key-pressed", value, 0, 0, &handled);
    }
    g_assert_true(handled);
}
static void no_queued_input(Fixture *f)
{
    hb_share_frame frame;
    g_assert_false(hb_share_peer_next_frame(f->peer->eng, &frame));
}
static void input(gconstpointer data)
{
    Fixture f = {.guest = GPOINTER_TO_INT(data)};
    guint timeout = g_timeout_add_seconds(10, expired, NULL);
    f.server = soup_server_new(NULL, NULL);
    soup_server_add_websocket_handler(f.server, NULL, NULL, NULL, connected, &f, NULL);
    g_assert_true(soup_server_listen_local(f.server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(f.server);
    g_autofree char *url = g_uri_to_string(uris->data);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    account_server = url;
    f.service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    f.terminal = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    g_signal_connect(f.service, "peer-event", G_CALLBACK(peer_event), &f);
    hb_pty_opts opts = {.shell="/bin/sh", .rows=24, .cols=80,
        .command="stty -echo; printf 'input-ready\\n'; while IFS= read -r line; do "
        "if [ \"$line\" = QUERY ]; then printf '\\033[6n\\033[cquery-done\\n'; "
        "else printf '%s' \"$line\" | od -An -tx1 -v; fi; done"};
    f.local = hb_session_new_local(&opts, 100);
    g_assert_nonnull(f.local);
    guint local_source = g_unix_fd_add(hb_session_event_fd(f.local), G_IO_IN, local_ready, &f);
    WAIT_UNTIL(screen_has(hb_session_vt(f.local), "input-ready"));
    g_autofree char *id = g_uuid_string_random();
    f.owner = hb_share_owner_new(id, account_key, HB_SHARE_COLLAB);
    hb_share_owner_attach(f.owner, f.local);
    guint owner_source = g_unix_fd_add(hb_share_owner_fd(f.owner), G_IO_IN, owner_ready, &f);
    if (f.guest) {
        g_autofree char *link = hb_share_owner_link(f.owner, url);
        hb_share_service_join_guest(f.service, link, hb_share_owner_code(f.owner), NULL, joined, &f);
    } else {
        g_autofree char *meta = hb_share_owner_meta(f.owner, "input", "local", "fixture");
        hb_share_service_join_member(f.service, id, meta, NULL, joined, &f);
    }
    WAIT_UNTIL(f.snapshot);
    g_test_message("Initial snapshot received");
    g_assert_true(screen_has(hb_share_peer_ctx_vt(f.peer), "input-ready"));
    if (!f.guest) {
        key(&f, GDK_KEY_a);
        key(&f, GDK_KEY_Up);
        GdkClipboard *clipboard = gtk_widget_get_clipboard(GTK_WIDGET(f.terminal));
        gdk_clipboard_set_text(clipboard, "PASTE42\n");
        hb_terminal_paste_clipboard(f.terminal);
        WAIT_UNTIL(screen_has(hb_session_vt(f.local), "61 1b 5b 41 50 41 53 54 45 34 32"));
        g_test_message("Owner PTY received key, arrow and clipboard bytes");
        g_assert_cmpuint(f.inputs, >, 0);
    } else {
        g_assert_cmpint(hb_share_peer_ctx_perm(f.peer), ==, HB_SHARE_VIEW);
        hb_terminal_set_external_writable(f.terminal, TRUE); /* stale controller cannot grant access */
        key(&f, GDK_KEY_a);
        no_queued_input(&f);
        g_assert_cmpuint(f.inputs, ==, 0);
    }
    guint inputs = f.inputs;
    /* A terminal query in a remote DELTA may emit an automatic VT response.
     * It must neither echo into the owner's shell nor deadlock the peer mutex. */
    hb_session_write(f.local, "QUERY\n", 6);
    WAIT_UNTIL(screen_has(hb_share_peer_ctx_vt(f.peer), "query-done"));
    no_queued_input(&f);
    g_assert_cmpuint(f.inputs, ==, inputs);
    if (!f.guest) {
        guint before = f.permission_events;
        hb_share_owner_set_mode(f.owner, HB_SHARE_VIEW);
        route_owner(&f);
        WAIT_UNTIL(f.permission_events > before);
        hb_terminal_set_external_writable(f.terminal, TRUE);
        key(&f, GDK_KEY_a);
        no_queued_input(&f);
        before = f.permission_events;
        hb_share_owner_set_mode(f.owner, HB_SHARE_COLLAB);
        route_owner(&f);
        WAIT_UNTIL(f.permission_events > before);
        key(&f, GDK_KEY_b);
        key(&f, GDK_KEY_Return);
        WAIT_UNTIL(screen_has(hb_session_vt(f.local), "62"));
        g_assert_cmpuint(f.inputs, >, inputs);
    }
    soup_websocket_connection_send_text(f.socket, "{\"t\":\"ended\",\"reason\":\"stopped\"}");
    WAIT_UNTIL(f.ended);
    hb_terminal_set_external_writable(f.terminal, TRUE);
    key(&f, GDK_KEY_a);
    no_queued_input(&f);
    hb_terminal_set_external_vt(f.terminal, NULL);
    hb_share_service_release_peer(f.service, f.peer);
    g_object_unref(f.terminal);
    g_object_unref(f.service);
    g_source_remove(owner_source);
    g_source_remove(local_source);
    hb_share_owner_free(f.owner);
    hb_session_close(f.local); hb_session_free(f.local);
    soup_server_disconnect(f.server);
    g_clear_object(&f.socket); g_object_unref(f.server);
    g_source_remove(timeout);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); gtk_init(); hb_core_init();
    g_test_add_data_func("/share-input/member-key-paste-revoke-end", GINT_TO_POINTER(FALSE), input);
    g_test_add_data_func("/share-input/guest-read-only", GINT_TO_POINTER(TRUE), input);
    return g_test_run();
}
