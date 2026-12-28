/* Production Linux timers + core deadlines, with a controlled core clock.
 * GLib sources are real; tests make them ready without waiting 10/30 seconds. */
#include "../src/hb-sync.h"
#include <stdatomic.h>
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

static _Atomic int64_t now;
int64_t __wrap_hb_now_ms(void) { return atomic_load(&now); }

int64_t __wrap_hb_platform_monotonic_ms(void) { return atomic_load(&now); }

static ShareOwnerCtx *owner_new(HbShareService *service)
{
    atomic_store(&now, (int64_t)G_MAXUINT * 5 + 1234);
    ShareOwnerCtx *c = g_new0(ShareOwnerCtx, 1);
    c->svc = service;
    c->share_id = g_uuid_string_random();
    c->eng = hb_share_owner_new(c->share_id, account_key, HB_SHARE_COLLAB);
    c->parts = g_hash_table_new_full(g_direct_hash, g_direct_equal, NULL, svc_part_free);
    g_hash_table_insert(service->owners, g_strdup(c->share_id), c);
    return c;
}

static void incoming(ShareOwnerCtx *c, const void *data, size_t n, gboolean text)
{
    g_autoptr(GBytes) bytes = g_bytes_new(data, n);
    owner_ws_msg(NULL, text ? SOUP_WEBSOCKET_DATA_TEXT : SOUP_WEBSOCKET_DATA_BINARY, bytes, c);
}
static void control(ShareOwnerCtx *c, const char *json)
{ incoming(c, json, strlen(json), TRUE); }

static void due_in(ShareOwnerCtx *c, guint ms)
{
    g_assert_cmpuint(c->tick_src, !=, 0);
    GSource *source = g_main_context_find_source_by_id(NULL, c->tick_src);
    g_assert_nonnull(source);
    gint64 remaining = g_source_get_ready_time(source) - g_get_monotonic_time();
    g_assert_cmpint(remaining, <=, (gint64)ms * 1000);
    g_assert_cmpint(remaining, >=, ((gint64)ms - 100) * 1000);
}

static void fire(ShareOwnerCtx *c, int64_t elapsed)
{
    atomic_fetch_add(&now, elapsed);
    guint id = c->tick_src;
    g_assert_cmpuint(id, !=, 0);
    g_source_set_ready_time(g_main_context_find_source_by_id(NULL, id), 0);
    while (c->tick_src == id) g_main_context_iteration(NULL, TRUE);
    g_assert_null(g_main_context_find_source_by_id(NULL, id));
}

static void periodic(void)
{
    g_autoptr(HbShareService) service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    ShareOwnerCtx *c = owner_new(service);
    owner_arm_tick(c);
    g_assert_cmpuint(c->tick_src, ==, 0);
    control(c, "{\"t\":\"joined\",\"id\":2,\"role\":\"member\"}");
    due_in(c, 10000); /* incoming must start the timer, not just startup/mode changes */
    g_autofree char *meta = hb_share_owner_meta(c->eng, "timer", "local", "owner");
    hb_share_peer *member = hb_share_peer_new_member(c->share_id, account_key, meta, "dev", "member", NULL);
    const char *hello = "{\"t\":\"hello\",\"id\":2}";
    hb_share_peer_incoming(member, (const uint8_t *)hello, strlen(hello), true);
    hb_share_frame frame;
    g_assert_true(hb_share_peer_next_frame(member, &frame));
    incoming(c, frame.data, frame.len, FALSE);
    hb_share_frame_clear(&frame);
    hb_share_peer_free(member);
    g_assert_cmpint(hb_share_owner_count(c->eng), ==, 1);
    due_in(c, 10000);
    guint id = c->tick_src;
    gint64 ready = g_source_get_ready_time(g_main_context_find_source_by_id(NULL, id));
    owner_arm_tick(c);
    g_assert_cmpuint(c->tick_src, ==, id);
    g_assert_cmpint(g_source_get_ready_time(g_main_context_find_source_by_id(NULL, id)), ==, ready);
    fire(c, 10000);
    due_in(c, 10000);
    g_assert_cmpint(hb_share_owner_next_ms(c->eng), ==, atomic_load(&now) + 10000);
    /* An overdue deadline uses the existing 50ms minimum, without overflow. */
    atomic_fetch_add(&now, 10001);
    owner_arm_tick(c);
    due_in(c, 50);
    fire(c, 0);
    due_in(c, 10000);
    id = c->tick_src;
    hb_share_service_stop(service, c->share_id);
    g_assert_null(g_main_context_find_source_by_id(NULL, id));
    g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
}

static guint failures;
static void event(HbShareService *service, const char *id, int type, guint peer,
    const char *name, const char *device, const char *message, gpointer data)
{
    (void)name; (void)device; (void)message;
    if (type == HB_SH_EV_PAKE_FAIL) {
        g_assert_cmpuint(peer, ==, 2);
        failures++;
        if (GPOINTER_TO_INT(data)) hb_share_service_stop(service, id);
    }
}
static void pairing(gconstpointer stop_on_timeout)
{
    failures = 0;
    g_autoptr(HbShareService) service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    ShareOwnerCtx *c = owner_new(service);
    g_signal_connect(service, "owner-event", G_CALLBACK(event), (gpointer)stop_on_timeout);
    control(c, "{\"t\":\"joined\",\"id\":2,\"role\":\"guest\"}");
    g_autofree char *link = hb_share_owner_link(c->eng, "http://127.0.0.1:8787");
    hb_share_peer *guest = hb_share_peer_new_guest(link, hb_share_owner_code(c->eng), NULL);
    const char *hello = "{\"t\":\"hello\",\"id\":2}";
    hb_share_peer_incoming(guest, (const uint8_t *)hello, strlen(hello), true);
    hb_share_frame frame;
    g_assert_true(hb_share_peer_next_frame(guest, &frame));
    incoming(c, frame.data, frame.len, FALSE);
    hb_share_frame_clear(&frame);
    hb_share_peer_free(guest); /* deliberately never send PAKE3 */
    due_in(c, 10000);
    fire(c, 10000);           /* no authorized viewer: periodic broadcast stops */
    due_in(c, 20000);         /* PAKE3 deadline remains at +30s */
    g_assert_cmpuint(failures, ==, 0);
    atomic_fetch_add(&now, 20000);
    guint id = c->tick_src;
    g_source_set_ready_time(g_main_context_find_source_by_id(NULL, id), 0);
    while (!failures) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpuint(failures, ==, 1);
    g_assert_null(g_main_context_find_source_by_id(NULL, id));
    if (GPOINTER_TO_INT(stop_on_timeout)) {
        g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
    } else {
        g_assert_cmpint(hb_share_owner_next_ms(c->eng), ==, -1);
        g_assert_cmpuint(c->tick_src, ==, 0);
    }
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); hb_core_init();
    g_test_add_func("/share-timers/periodic-deadline-cancel", periodic);
    g_test_add_data_func("/share-timers/pairing-timeout", GINT_TO_POINTER(FALSE), pairing);
    g_test_add_data_func("/share-timers/stop-in-timeout", GINT_TO_POINTER(TRUE), pairing);
    return g_test_run();
}
