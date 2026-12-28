#include "tls-fixture.h"
#include "../src/hb-sync.h"

/* Account discovery is the fixture boundary; all share engines and HTTP/WSS
 * operations below are the production implementation. */
static guint account_marker;
static uint8_t account_key[32] = {7};
static const char *account_server;
HbSyncService *hb_sync_service_default(void) { return (HbSyncService *)&account_marker; }
HbSyncState hb_sync_service_state(HbSyncService *s) { (void)s; return HB_SYNC_IDLE; }
guint hb_sync_service_generation(HbSyncService *s) { (void)s; return 1; }
const char *hb_sync_service_token(HbSyncService *s) { (void)s; return "fixture-secret"; }
const char *hb_sync_service_server(HbSyncService *s) { (void)s; return account_server; }
const char *hb_sync_service_data_dir(HbSyncService *s) { (void)s; return tls_directory; }
const char *hb_sync_service_device_id(HbSyncService *s) { (void)s; return "fixture-device"; }
const char *hb_sync_service_device_name(HbSyncService *s) { (void)s; return "fixture-name"; }
gboolean hb_sync_service_vk_copy(HbSyncService *s, uint8_t out[32])
{ (void)s; memcpy(out, account_key, sizeof account_key); return TRUE; }

#include "../src/hb-share.c"

static hb_share_peer_ctx *joined;
static char *started;
static char *last_changed;

static void changed(HbShareService *service, const char *id, gpointer data)
{
    (void)service; (void)data;
    g_free(last_changed);
    last_changed = g_strdup(id);
}

static void result(const char *error)
{
    g_assert_cmpint(error == NULL, ==, tls_ok);
    if (!tls_ok) g_assert_nonnull(strstr(error, tls_error));
    tls_completed = TRUE;
}

static void list_result(HbShareService *service, GList *items, const char *error, gpointer data)
{ (void)service; (void)data; g_assert_null(items); result(error); }

static void join_result(HbShareService *service, gpointer peer, const char *error, gpointer data)
{
    (void)service; (void)data;
    g_assert_cmpint(peer != NULL, ==, tls_ok);
    joined = peer;
    result(error);
}

static void start_result(HbShareService *service, const char *id, const char *error, gpointer data)
{
    if (error && data) {
        g_assert_false(hb_share_service_session_shared(service, data));
        g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
        /* Closing from a failed start callback must already be a no-op. */
        hb_share_service_stop_session(service, data);
    }
    g_assert_cmpint(id != NULL, ==, tls_ok);
    started = g_strdup(id);
    result(error);
}

static void check_peers(HbShareService *service, hb_share_owner *owner)
{
    g_autofree char *meta = hb_share_owner_meta(owner, "fixture", "local", "device");
    tls_auth = "Bearer fixture-secret";
    hb_share_service_join_member(service, hb_share_owner_id(owner), meta, NULL, join_result, NULL);
    tls_wait();
    if (joined) hb_share_service_release_peer(service, joined);
    g_autofree char *link = hb_share_owner_link(owner, account_server);
    tls_auth = NULL; /* Guest handshakes must not carry the account token. */
    hb_share_service_join_guest(service, link, hb_share_owner_code(owner), NULL, join_result, NULL);
    tls_wait();
    if (joined) hb_share_service_release_peer(service, joined);
    g_assert_cmpuint(service->peers->len, ==, 0);
}

static void service_tls(void)
{
    g_assert_cmpint(sodium_init(), >=, 0);
    tls_setup();
    account_server = tls_base;
    HbShareService *service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    g_signal_connect(service, "share-changed", G_CALLBACK(changed), NULL);
    g_object_unref(service->sess);
    service->sess = g_object_ref(tls_session);
    g_autofree char *id = g_uuid_string_random();
    hb_share_owner *owner = hb_share_owner_new(id, account_key, HB_SHARE_VIEW);
    g_assert_nonnull(owner);
    tls_ok = TRUE;
    tls_auth = "Bearer fixture-secret";
    hb_share_service_list(service, list_result, NULL);
    tls_wait();
    check_peers(service, owner);
    g_assert_cmpuint(tls_hits, ==, 3);

    /* A real local session supplies the owner output tap. These peers test
     * transport handoff only; the fixture does not simulate a relay/PAKE. */
    hb_pty_opts opts = { .shell = "/bin/sh", .command = "read answer", .rows = 24, .cols = 80 };
    hb_session *local = hb_session_new_local(&opts, 10);
    g_assert_nonnull(local);
    tls_auth = "Bearer fixture-secret";
    hb_share_service_start(service, local, "fixture", "local", HB_SHARE_VIEW, start_result, NULL);
    tls_wait();
    g_assert_cmpuint(tls_hits, ==, 5);
    hb_share_service_stop_session(service, local);
    g_assert_cmpstr(last_changed, ==, started);
    g_assert_false(hb_share_service_session_shared(service, local));
    g_clear_pointer(&started, g_free);
    guint timer = g_timeout_add_seconds(10, tls_timeout, NULL);
    while (tls_hits < 6) g_main_context_iteration(NULL, TRUE);
    g_source_remove(timer);

    soup_session_abort(tls_session);
    tls_certificate("changed");
    tls_ok = FALSE;
    tls_error = _("服务器证书公钥已变化，连接已阻止。请核对指纹后重新信任。");
    hb_share_service_list(service, list_result, NULL);
    tls_wait();
    hb_share_service_start(service, local, "fixture", "local", HB_SHARE_VIEW, start_result, local);
    tls_wait();
    g_assert_false(hb_share_service_session_shared(service, local));
    check_peers(service, owner);
    g_assert_cmpuint(tls_hits, ==, 6);

    /* Retrying the same terminal after the rejected POST can start and stop. */
    tls_certificate("first");
    tls_ok = TRUE;
    tls_auth = "Bearer fixture-secret";
    hb_share_service_start(service, local, "retry", "local", HB_SHARE_VIEW, start_result, local);
    tls_wait();
    g_assert_true(hb_share_service_session_shared(service, local));
    hb_share_service_stop_session(service, local);
    g_assert_cmpstr(last_changed, ==, started);
    g_clear_pointer(&started, g_free);
    timer = g_timeout_add_seconds(10, tls_timeout, NULL);
    while (tls_hits < 9) g_main_context_iteration(NULL, TRUE);
    g_source_remove(timer);

    /* Also rotate between a successful owner REST create and its WSS join. */
    tls_ok = FALSE;
    tls_certificate("first");
    tls_auth = "Bearer fixture-secret";
    tls_rotate_after_post = TRUE;
    hb_share_service_start(service, local, "fixture", "local", HB_SHARE_VIEW, start_result, local);
    tls_wait();
    g_assert_cmpuint(tls_hits, ==, 10);
    g_assert_cmpuint(g_hash_table_size(service->owners), ==, 0);
    g_assert_false(hb_share_service_session_shared(service, local));

    g_autofree char *old_server = g_strdup_printf("https://127.0.0.1:%d", tls12_port);
    account_server = old_server;
    tls_error = _("服务器必须支持 TLS 1.3，连接已阻止。");
    hb_share_service_list(service, list_result, NULL);
    tls_wait();
    check_peers(service, owner);
    hb_session_close(local);
    hb_session_free(local);
    hb_share_owner_free(owner);
    g_object_unref(service);
    g_clear_pointer(&last_changed, g_free);
    tls_cleanup();
}

int main(int argc, char **argv)
{
    g_assert_cmpint(argc, >=, 3);
    tls_files = argv[1]; tls12_port = atoi(argv[2]);
    argv[2] = argv[0]; argv += 2; argc -= 2;
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/share/tls-service-entries", service_tls);
    return g_test_run();
}
