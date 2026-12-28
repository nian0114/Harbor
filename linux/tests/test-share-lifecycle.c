#include <json-glib/json-glib.h>
/* Delayed real HTTP/WS responses exercise owner cancellation and replacement.
 * Only account discovery is substituted; engines, PTY and transport are real. */
#include <libsoup/soup.h>
#include "../src/hb-sync.h"

static guint account_generation = 1;
static const char *account_server, *account_token = "original-token";
static uint8_t account_key[32] = {7};
HbSyncService *hb_sync_service_default(void) { return (HbSyncService *)&account_generation; }
HbSyncState hb_sync_service_state(HbSyncService *s) { (void)s; return HB_SYNC_IDLE; }
guint hb_sync_service_generation(HbSyncService *s) { (void)s; return account_generation; }
const char *hb_sync_service_token(HbSyncService *s) { (void)s; return account_token; }
const char *hb_sync_service_server(HbSyncService *s) { (void)s; return account_server; }
const char *hb_sync_service_data_dir(HbSyncService *s) { (void)s; return NULL; }
const char *hb_sync_service_device_id(HbSyncService *s) { (void)s; return "fixture-device"; }
const char *hb_sync_service_device_name(HbSyncService *s) { (void)s; return "fixture-name"; }
gboolean hb_sync_service_vk_copy(HbSyncService *s, uint8_t out[32])
{ (void)s; memcpy(out, account_key, sizeof account_key); return TRUE; }

typedef struct { GAsyncReadyCallback callback; gpointer data; gboolean ws; } Observed;
static guint outstanding;
static void (*before_ws_result)(void), (*after_ws_start)(void);
static void observed_done(GObject *source, GAsyncResult *result, gpointer data)
{
    Observed *o = data;
    if (o->ws && before_ws_result) {
        void (*action)(void) = before_ws_result;
        before_ws_result = NULL;
        action();
    }
    o->callback(source, result, o->data);
    outstanding--;
    g_free(o);
}
static void observed_http(SoupSession *s, SoupMessage *m, int priority,
    GCancellable *cancel, GAsyncReadyCallback cb, gpointer data)
{
    Observed *o = g_new0(Observed, 1);
    *o = (Observed){cb, data, FALSE};
    outstanding++;
    soup_session_send_and_read_async(s, m, priority, cancel, observed_done, o);
}
static void observed_ws(SoupSession *s, SoupMessage *m, const char *origin,
    char **protocols, int priority, GCancellable *cancel, GAsyncReadyCallback cb, gpointer data)
{
    Observed *o = g_new0(Observed, 1);
    *o = (Observed){cb, data, TRUE};
    outstanding++;
    soup_session_websocket_connect_async(s, m, origin, protocols, priority, cancel, observed_done, o);
    if (after_ws_start) {
        void (*action)(void) = after_ws_start;
        after_ws_start = NULL;
        action();
    }
}
#define soup_session_send_and_read_async observed_http
#define soup_session_websocket_connect_async observed_ws
#include "../src/hb-share.c"
#undef soup_session_send_and_read_async
#undef soup_session_websocket_connect_async

static SoupServer *server;
static HbShareService *service;
static hb_session *local;
static char *base;
static GPtrArray *pending, *sockets, *deleted;
static GHashTable *created;
static gboolean hold_post;
static guint timeout_source, accepted, foreign_hits;

typedef struct { guint count; char *id, *error; gboolean stop; } Result;
static void complete(HbShareService *s, const char *id, const char *error, gpointer data)
{
    Result *r = data;
    r->count++;
    g_assert_cmpuint(r->count, ==, 1);
    r->id = g_strdup(id);
    r->error = g_strdup(error);
    if (r->stop) hb_share_service_stop_session(s, local);
}
static void clear_result(Result *r) { g_free(r->id); g_free(r->error); }
static void start(Result *r)
{
    hb_share_service_start(service, local, "fixture", "local", HB_SHARE_VIEW, complete, r);
}
static void stop_and_free_session(void)
{
    hb_share_service_stop_session(service, local);
    hb_session_close(local);
    hb_session_free(local);
    local = NULL;
}
static gboolean expired(gpointer data)
{ (void)data; g_error("Share lifecycle fixture timed out"); return G_SOURCE_REMOVE; }
#define WAIT_UNTIL(condition) do { while (!(condition)) g_main_context_iteration(NULL, TRUE); } while (0)

static void answer_post(SoupServerMessage *message, guint status)
{
    if (status == 200) {
        SoupMessageBody *body = soup_server_message_get_request_body(message);
        g_autoptr(JsonParser) parser = json_parser_new();
        g_assert_true(json_parser_load_from_data(parser, body->data, body->length, NULL));
        const char *id = json_object_get_string_member(json_node_get_object(json_parser_get_root(parser)), "share_id");
        g_hash_table_add(created, g_strdup(id));
    }
    soup_server_message_set_status(message, status, NULL);
    soup_server_message_set_response(message, "application/json", SOUP_MEMORY_STATIC, "{}", 2);
}
static void reply(guint index, guint status)
{
    SoupServerMessage *message = g_ptr_array_index(pending, index);
    answer_post(message, status);
    soup_server_message_unpause(message);
}
static void serve(SoupServer *s, SoupServerMessage *m, const char *path,
    GHashTable *query, gpointer data)
{
    (void)s; (void)data;
    gboolean guest = query && !g_strcmp0(g_hash_table_lookup(query, "role"), "guest");
    g_assert_cmpstr(soup_message_headers_get_one(soup_server_message_get_request_headers(m),
        "Authorization"), ==, guest ? NULL : "Bearer original-token");
    const char *method = soup_server_message_get_method(m);
    if (!strcmp(method, "GET") && !strcmp(path, "/v1/shares")) {
        soup_server_message_pause(m);
        g_ptr_array_add(pending, g_object_ref(m));
    } else if (!strcmp(method, "POST")) {
        if (hold_post) {
            soup_server_message_pause(m);
            g_ptr_array_add(pending, g_object_ref(m));
        } else answer_post(m, 200);
    } else if (!strcmp(method, "DELETE")) {
        const char *id = strrchr(path, '/') + 1;
        /* Never race DELETE ahead of the delayed POST or delete a replacement. */
        g_assert_true(g_hash_table_remove(created, id));
        g_ptr_array_add(deleted, g_strdup(id));
        soup_server_message_set_status(m, 200, NULL);
        soup_server_message_set_response(m, "application/json", SOUP_MEMORY_STATIC, "{}", 2);
    }
}
static void websocket(SoupServer *s, SoupServerMessage *m, const char *path,
    SoupWebsocketConnection *w, gpointer data)
{
    (void)s; (void)m; (void)path; (void)data;
    accepted++;
    g_ptr_array_add(sockets, g_object_ref(w));
}
static char *listen_url(SoupServer *s)
{
    g_assert_true(soup_server_listen_local(s, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(s);
    char *url = g_uri_to_string(uris->data);
    url[strlen(url)-1] = 0;
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    return url;
}
static void setup(void)
{
    g_assert_cmpuint(outstanding, ==, 0);
    hold_post = TRUE;
    accepted = foreign_hits = 0;
    account_generation = 1;
    account_token = "original-token";
    pending = g_ptr_array_new_with_free_func(g_object_unref);
    sockets = g_ptr_array_new_with_free_func(g_object_unref);
    deleted = g_ptr_array_new_with_free_func(g_free);
    created = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    server = soup_server_new(NULL, NULL);
    soup_server_add_handler(server, NULL, serve, NULL, NULL);
    soup_server_add_websocket_handler(server, NULL, NULL, NULL, websocket, NULL, NULL);
    account_server = base = listen_url(server);
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    hb_pty_opts opts = {.shell="/bin/sh", .command="read answer", .rows=24, .cols=80};
    local = hb_session_new_local(&opts, 10);
    g_assert_nonnull(local);
    timeout_source = g_timeout_add_seconds(10, expired, NULL);
}
static void teardown(void)
{
    if (local) stop_and_free_session();
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(g_hash_table_size(created), ==, 0);
    g_clear_object(&service);
    soup_server_disconnect(server);
    g_object_unref(server);
    g_ptr_array_unref(pending);
    g_ptr_array_unref(sockets);
    g_ptr_array_unref(deleted);
    g_hash_table_unref(created);
    g_free(base);
    g_source_remove(timeout_source);
}

static void cancel_post(gconstpointer data)
{
    guint status = GPOINTER_TO_UINT(data);
    setup();
    Result result = {0};
    start(&result);
    WAIT_UNTIL(pending->len == 1);
    stop_and_free_session();
    g_assert_cmpstr(result.error, ==, _("共享已取消"));
    HbShareService *weak = service;
    g_object_add_weak_pointer(G_OBJECT(service), (gpointer *)&weak);
    g_clear_object(&service);
    reply(0, status);
    WAIT_UNTIL(outstanding == 0);
    g_assert_null(weak);
    g_assert_null(result.id);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_cmpuint(deleted->len, ==, status == 200 ? 1 : 0);
    g_assert_cmpuint(accepted, ==, 0);
    clear_result(&result);
    teardown();
}
static void replace_pending(void)
{
    setup();
    Result first = {0}, second = {0}, duplicate = {0};
    start(&first);
    WAIT_UNTIL(pending->len == 1);
    g_autofree char *old_id = g_strdup(hb_share_service_share_for_session(service, local));
    hb_share_service_stop_session(service, local);
    hold_post = FALSE;
    start(&second);
    WAIT_UNTIL(second.count == 1);
    g_assert_null(second.error);
    start(&duplicate);
    g_assert_nonnull(duplicate.error);
    reply(0, 200);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(accepted, ==, 1);
    g_assert_cmpuint(deleted->len, ==, 1);
    g_assert_cmpstr(g_ptr_array_index(deleted, 0), ==, old_id);
    g_assert_cmpstr(hb_share_service_share_for_session(service, local), ==, second.id);
    g_assert_cmpuint(first.count, ==, 1);
    clear_result(&first); clear_result(&second); clear_result(&duplicate);
    teardown();
}
static void cancel_ws(gconstpointer data)
{
    setup();
    hold_post = FALSE;
    if (GPOINTER_TO_INT(data)) before_ws_result = stop_and_free_session;
    else after_ws_start = stop_and_free_session;
    Result result = {0};
    start(&result);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpstr(result.error, ==, _("共享已取消"));
    g_assert_null(result.id);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
    g_assert_cmpuint(g_hash_table_size(service->by_sess), ==, 0);
    g_assert_cmpuint(deleted->len, ==, 1);
    clear_result(&result);
    teardown();
}
static void foreign(SoupServer *s, SoupServerMessage *m, const char *p, GHashTable *q, gpointer d)
{ (void)s; (void)m; (void)p; (void)q; (void)d; foreign_hits++; }
static void account_change(void)
{
    setup();
    Result result = {0};
    start(&result);
    WAIT_UNTIL(pending->len == 1);
    g_autoptr(SoupServer) other = soup_server_new(NULL, NULL);
    soup_server_add_handler(other, NULL, foreign, NULL, NULL);
    g_autofree char *other_url = listen_url(other);
    account_server = other_url;
    account_generation++;
    account_token = "replacement-token";
    reply(0, 200);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpstr(result.error, ==, _("共享已取消"));
    g_assert_false(hb_share_service_session_shared(service, local));
    g_assert_cmpuint(deleted->len, ==, 1);
    g_assert_cmpuint(foreign_hits, ==, 0);
    g_assert_cmpuint(accepted, ==, 0);
    clear_result(&result);
    soup_server_disconnect(other);
    teardown();
}
static void stop_on_active(HbShareService *s, const char *id, gpointer data)
{
    (void)data;
    ShareOwnerCtx *c = g_hash_table_lookup(s->owners, id);
    if (c && c->active) hb_share_service_stop_session(s, local);
}
static void reentrant_stop(gconstpointer data)
{
    setup();
    hold_post = FALSE;
    gboolean from_signal = GPOINTER_TO_INT(data);
    Result result = {.stop=!from_signal};
    if (from_signal) g_signal_connect(service, "share-changed", G_CALLBACK(stop_on_active), NULL);
    start(&result);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_cmpint(result.id != NULL, ==, !from_signal);
    g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
    g_assert_cmpuint(deleted->len, ==, 1);
    clear_result(&result);
    teardown();
}

typedef struct { guint count; hb_share_peer_ctx *peer; char *error; gboolean release; } Joined;
static GCancellable *join_cancel;
static void joined(HbShareService *s, gpointer peer, const char *error, gpointer data)
{
    Joined *r = data;
    g_assert_cmpuint(++r->count, ==, 1);
    r->peer = peer;
    r->error = g_strdup(error);
    if (r->release && peer) hb_share_service_release_peer(s, peer);
}
static void join(Joined *r, gboolean guest)
{
    g_autofree char *id = g_uuid_string_random();
    hb_share_owner *owner = hb_share_owner_new(id, account_key, HB_SHARE_VIEW);
    if (guest) {
        g_autofree char *link = hb_share_owner_link(owner, base);
        hb_share_service_join_guest(service, link, hb_share_owner_code(owner), join_cancel, joined, r);
    } else {
        g_autofree char *meta = hb_share_owner_meta(owner, "fixture", "local", "device");
        hb_share_service_join_member(service, id, meta, join_cancel, joined, r);
    }
    hb_share_owner_free(owner);
}
static void cancel_join(void) { g_cancellable_cancel(join_cancel); }
static void change_join_account(void) { account_generation++; }
static void cancel_peer(gconstpointer data)
{
    int scenario = GPOINTER_TO_INT(data);
    setup();
    join_cancel = g_cancellable_new();
    Joined result = {0};
    gboolean guest = scenario & 1;
    switch (scenario / 2) {
    case 0: cancel_join(); break;
    case 1: after_ws_start = cancel_join; break;
    case 2: before_ws_result = cancel_join; break;
    case 3: before_ws_result = change_join_account; break;
    }
    join(&result, guest);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_null(result.peer);
    g_assert_cmpstr(result.error, ==, _("共享已取消"));
    g_assert_cmpuint(service->peers->len, ==, 0);
    g_free(result.error);
    g_clear_object(&join_cancel);
    teardown();
}
static void release_join(void)
{
    setup();
    Joined result = {.release=TRUE};
    join(&result, TRUE);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_null(result.error);
    g_assert_cmpuint(service->peers->len, ==, 0);
    teardown();
}
static guint ended_events;
static gboolean release_on_event;
static void ended_peer(HbShareService *s, hb_share_peer_ctx *peer, hb_share_event *event, gpointer data)
{
    (void)data;
    if (event->type == HB_SH_EV_ENDED) {
        ended_events++;
        g_assert_cmpstr(event->text, ==, "stopped");
        if (release_on_event) hb_share_service_release_peer(s, peer);
    }
}
static void peer_end(gconstpointer data)
{
    setup();
    release_on_event = GPOINTER_TO_INT(data);
    ended_events = 0;
    Joined result = {0};
    g_signal_connect(service, "peer-event", G_CALLBACK(ended_peer), NULL);
    join(&result, TRUE);
    WAIT_UNTIL(outstanding == 0);
    g_assert_nonnull(result.peer);
    SoupWebsocketConnection *ws = g_ptr_array_index(sockets, 0);
    soup_websocket_connection_send_text(ws, "{\"t\":\"ended\",\"reason\":\"stopped\"}");
    WAIT_UNTIL(ended_events == 1);
    WAIT_UNTIL(soup_websocket_connection_get_state(ws) == SOUP_WEBSOCKET_STATE_CLOSED);
    if (!release_on_event) {
        g_assert_true(result.peer->ended);
        g_assert_null(result.peer->ws);
        g_assert_cmpuint(result.peer->fd_src, ==, 0);
        g_assert_cmpuint(result.peer->tick_src, ==, 0);
        g_assert_nonnull(hb_share_peer_ctx_vt(result.peer));
        hb_share_service_release_peer(service, result.peer);
    }
    g_assert_cmpuint(service->peers->len, ==, 0);
    teardown();
}
static void invalid_guest(void)
{
    setup();
    g_autofree char *id = g_uuid_string_random();
    hb_share_owner *owner = hb_share_owner_new(id, account_key, HB_SHARE_VIEW);
    g_autofree char *link = hb_share_owner_link(owner, base);
    const char *codes[] = {"", "12345", "1234567", "12a456", "12 456"};
    for (guint i=0; i<G_N_ELEMENTS(codes); i++) {
        Joined result = {0};
        hb_share_service_join_guest(service, link, codes[i], NULL, joined, &result);
        g_assert_cmpuint(result.count, ==, 1);
        g_assert_nonnull(result.error);
        g_free(result.error);
    }
    g_assert_cmpuint(outstanding, ==, 0);
    g_assert_cmpuint(service->peers->len, ==, 0);
    hb_share_owner_free(owner);
    teardown();
}

typedef struct { guint count, items; char *error; } Listed;
static void listed(HbShareService *s, GList *items, const char *error, gpointer data)
{
    Listed *result = data;
    g_assert_true(HB_IS_SHARE_SERVICE(s));
    result->count++;
    result->items = g_list_length(items);
    result->error = g_strdup(error);
    if (items) {
        HbShareItem *item = items->data;
        g_assert_cmpstr(item->share_id, ==, "11111111-2222-3333-4444-555555555555");
        g_assert_cmpstr(item->meta_b64, ==, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
        g_assert_cmpstr(item->owner_device, ==, "device-id");
        g_assert_cmpint(item->created, ==, 1234);
    }
}
static void reply_list(guint index, const char *body, guint status)
{
    SoupServerMessage *m = g_ptr_array_index(pending, index);
    /* The shared fallback WS handler may have prepared an error body. */
    soup_message_body_truncate(soup_server_message_get_response_body(m));
    soup_server_message_set_status(m, status, NULL);
    soup_server_message_set_response(m, "application/json", SOUP_MEMORY_COPY, body, strlen(body));
    g_autoptr(GBytes) wire = soup_message_body_flatten(soup_server_message_get_response_body(m));
    gsize n; const char *bytes = g_bytes_get_data(wire, &n);
    g_assert_cmpmem(bytes, n, body, strlen(body));
    soup_server_message_unpause(m);
}
static const char *valid_list = "{\"shares\":[{\"share_id\":\"11111111-2222-3333-4444-555555555555\","
    "\"meta\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\",\"owner_device\":\"device-id\",\"guest_expires\":0,\"created\":1234}]}";

static void list_lifetime(void)
{
    setup();
    Listed result = {0};
    hb_share_service_list(service, listed, &result);
    WAIT_UNTIL(pending->len == 1);
    stop_and_free_session();
    HbShareService *weak = service;
    g_object_add_weak_pointer(G_OBJECT(service), (gpointer *)&weak);
    g_clear_object(&service);
    g_assert_nonnull(weak); /* request owns the service until callback returns */
    reply_list(0, valid_list, 200);
    WAIT_UNTIL(outstanding == 0);
    g_assert_null(weak);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_cmpuint(result.items, ==, 1);
    g_assert_null(result.error);
    teardown();
}
static void list_account(void)
{
    setup();
    Listed result = {0};
    hb_share_service_list(service, listed, &result);
    WAIT_UNTIL(pending->len == 1);
    account_generation++;
    account_token = "replacement-token";
    reply_list(0, valid_list, 200);
    WAIT_UNTIL(outstanding == 0);
    g_assert_cmpuint(result.count, ==, 1);
    g_assert_cmpuint(result.items, ==, 0);
    g_assert_cmpstr(result.error, ==, _("共享已取消"));
    g_free(result.error);
    teardown();
}
static void list_invalid(void)
{
    setup();
    const char *invalid[] = {
        "not-json", "null", "[]", "{}", "{\"shares\":null}", "{\"shares\":{}}",
        "{\"shares\":[null]}", "{\"shares\":[42]}", "{\"shares\":[{}]}",
        "{\"shares\":[{\"share_id\":false}]}",
        "{\"shares\":[{\"share_id\":\"../path\"}]}",
        "{\"shares\":[{\"share_id\":\"11111111-2222-3333-4444-555555555555\","
        "\"meta\":7,\"owner_device\":\"device-id\",\"guest_expires\":0,\"created\":1234}]}",
        "{\"shares\":[{\"share_id\":\"11111111-2222-3333-4444-555555555555\","
        "\"meta\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\",\"owner_device\":[],\"guest_expires\":0,\"created\":1234}]}",
        "{\"shares\":[{\"share_id\":\"11111111-2222-3333-4444-555555555555\","
        "\"meta\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\",\"owner_device\":\"device-id\",\"guest_expires\":0,\"created\":\"1234\"}]}",
        "{\"shares\":[{\"share_id\":\"11111111-2222-3333-4444-555555555555\","
        "\"meta\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\",\"owner_device\":\"device-id\",\"guest_expires\":0,\"created\":1234},null]}"
    };
    for (guint i=0; i<G_N_ELEMENTS(invalid); i++) {
        Listed result = {0};
        hb_share_service_list(service, listed, &result);
        WAIT_UNTIL(pending->len == i+1);
        reply_list(i, invalid[i], 200);
        WAIT_UNTIL(outstanding == 0);
        g_assert_cmpuint(result.count, ==, 1);
        g_assert_cmpuint(result.items, ==, 0);
        g_assert_nonnull(result.error);
        g_free(result.error);
    }
    /* A malformed response must not poison a later retry or an empty result. */
    for (guint i=0; i<2; i++) {
        Listed result = {0};
        guint index = pending->len;
        hb_share_service_list(service, listed, &result);
        WAIT_UNTIL(pending->len == index+1);
        reply_list(index, i ? "{\"shares\":[]}" : valid_list, 200);
        WAIT_UNTIL(outstanding == 0);
        g_assert_cmpuint(result.count, ==, 1);
        g_assert_cmpuint(result.items, ==, i ? 0 : 1);
        g_assert_null(result.error);
    }
    teardown();
}

static void participant_identity(void)
{
    setup();
    hold_post = FALSE;
    Result result = {0};
    start(&result);
    WAIT_UNTIL(result.count == 1);
    g_assert_null(result.error);
    ShareOwnerCtx *c = g_hash_table_lookup(service->owners, result.id);
    hb_share_event ev = {.type=HB_SH_EV_JOINED, .id=2, .code=HB_SHARE_COLLAB,
                         .name="member", .device=""};
    owner_track(c, &ev);
    ev.type = HB_SH_EV_PAKE_OK; ev.id = 3; ev.name = "guest"; ev.device = "claimed-device";
    owner_track(c, &ev);
    GList *parts = hb_share_service_participants(service, result.id);
    g_assert_cmpuint(g_list_length(parts), ==, 2);
    for (GList *l = parts; l; l = l->next) {
        hb_share_part *p = l->data;
        g_assert_cmpint(p->guest, ==, p->id == 3);
        g_assert_cmpint(p->perm, ==, p->id == 3 ? HB_SHARE_VIEW : HB_SHARE_COLLAB);
    }
    g_list_free_full(parts, (GDestroyNotify)hb_share_part_free);
    int modes[] = {HB_SHARE_VIEW, HB_SHARE_COLLAB, HB_SHARE_VIEW};
    for (guint i = 0; i < G_N_ELEMENTS(modes); i++) {
        hb_share_service_set_mode(service, result.id, modes[i]);
        parts = hb_share_service_participants(service, result.id);
        for (GList *l = parts; l; l = l->next) {
            hb_share_part *p = l->data;
            g_assert_cmpint(p->perm, ==, p->guest ? HB_SHARE_VIEW : modes[i]);
        }
        g_list_free_full(parts, (GDestroyNotify)hb_share_part_free);
    }
    ev.type = HB_SH_EV_LEFT; ev.id = 3;
    owner_track(c, &ev);
    parts = hb_share_service_participants(service, result.id);
    g_assert_cmpuint(g_list_length(parts), ==, 1);
    g_assert_cmpuint(((hb_share_part *)parts->data)->id, ==, 2);
    g_list_free_full(parts, (GDestroyNotify)hb_share_part_free);
    clear_result(&result);
    teardown();
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_assert_cmpint(sodium_init(), >=, 0);
    g_test_add_data_func("/share/cancel-post-success", GUINT_TO_POINTER(200), cancel_post);
    g_test_add_data_func("/share/cancel-post-failure", GUINT_TO_POINTER(500), cancel_post);
    g_test_add_func("/share/replace-pending", replace_pending);
    g_test_add_data_func("/share/cancel-ws-pending", GINT_TO_POINTER(FALSE), cancel_ws);
    g_test_add_data_func("/share/cancel-ws-completed", GINT_TO_POINTER(TRUE), cancel_ws);
    g_test_add_func("/share/account-change", account_change);
    g_test_add_data_func("/share/stop-in-callback", GINT_TO_POINTER(FALSE), reentrant_stop);
    g_test_add_data_func("/share/stop-in-signal", GINT_TO_POINTER(TRUE), reentrant_stop);
    g_test_add_data_func("/share/member-canceled-before-start", GINT_TO_POINTER(0), cancel_peer);
    g_test_add_data_func("/share/guest-canceled-before-start", GINT_TO_POINTER(1), cancel_peer);
    g_test_add_data_func("/share/member-canceled-in-handshake", GINT_TO_POINTER(2), cancel_peer);
    g_test_add_data_func("/share/guest-canceled-in-handshake", GINT_TO_POINTER(3), cancel_peer);
    g_test_add_data_func("/share/member-canceled-at-handoff", GINT_TO_POINTER(4), cancel_peer);
    g_test_add_data_func("/share/guest-canceled-at-handoff", GINT_TO_POINTER(5), cancel_peer);
    g_test_add_data_func("/share/member-account-changed", GINT_TO_POINTER(6), cancel_peer);
    g_test_add_func("/share/release-in-join-callback", release_join);
    g_test_add_data_func("/share/ended-closes-connection", GINT_TO_POINTER(FALSE), peer_end);
    g_test_add_data_func("/share/release-in-ended-event", GINT_TO_POINTER(TRUE), peer_end);
    g_test_add_func("/share/invalid-guest-code", invalid_guest);
    g_test_add_func("/share/list-lifetime", list_lifetime);
    g_test_add_func("/share/list-account-change", list_account);
    g_test_add_func("/share/list-invalid-and-retry", list_invalid);
    g_test_add_func("/share-lifecycle/participant-identity", participant_identity);
    return g_test_run();
}
