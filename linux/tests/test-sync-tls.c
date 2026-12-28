#include "tls-fixture.h"
#include "../src/hb-store.h"

static const char *fixture_directory(HbStore *store) { (void)store; return tls_directory; }
#define hb_store_data_dir fixture_directory
#include "../src/hb-sync.c"
#undef hb_store_data_dir

int hb_opt_restart = 0;

static void http_result(HbSyncService *service, guint status, const char *body,
                         JsonObject *obj, gpointer data)
{
    (void)service; (void)body; (void)data;
    g_assert_cmpuint(status, ==, tls_ok ? 200 : HTTP_SECURITY_ERROR);
    if (!tls_ok) {
        g_assert_cmpstr(jstr(obj, "error"), ==, "transport_security");
        g_assert_nonnull(strstr(jstr(obj, "message"), tls_error));
    }
    tls_completed = TRUE;
}

static void operation_result(HbSyncService *service, const HbSyncOpResult *result, gpointer data)
{
    (void)service; (void)data;
    g_assert_cmpint(result->ok, ==, tls_ok);
    if (!tls_ok) {
        g_assert_cmpstr(result->code, ==, "transport_security");
        g_assert_nonnull(strstr(result->message, tls_error));
    }
    tls_completed = TRUE;
}

static void check_ws(HbSyncService *service)
{
    service->state = HB_SYNC_IDLE;
    ws_connect(service);
    guint timer = g_timeout_add_seconds(10, tls_timeout, NULL);
    while (service->ws_request.pending) g_main_context_iteration(NULL, TRUE);
    g_source_remove(timer);
    g_assert_cmpint(service->ws_open, ==, tls_ok);
    if (!tls_ok) g_assert_nonnull(strstr(service->last_error, tls_error));
    ws_close_conn(service);
}

static void service_tls(void)
{
    tls_setup();
    HbSyncService *service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    /* This fixture substitutes only the store's local directory accessor. */
    service->store = (HbStore *)service;
    service->sess = tls_session;
    service->configured_server = g_strdup(tls_base);
    service->server_url = g_strdup(tls_base);
    service->token = g_strdup("fixture-secret");
    tls_ok = TRUE;
    http(service, tls_base, "POST", "/v1/prelogin", "{}", FALSE, NULL, http_result, NULL);
    tls_wait();
    tls_auth = "Bearer fixture-secret";
    service->state = HB_SYNC_IDLE;
    hb_sync_service_devices(service, operation_result, NULL);
    tls_wait();
    check_ws(service);
    g_assert_cmpuint(tls_hits, ==, 3);

    soup_session_abort(tls_session);
    tls_certificate("changed");
    tls_ok = FALSE;
    tls_error = _("服务器证书公钥已变化，连接已阻止。请核对指纹后重新信任。");
    /* A failed round must report the security reason without cancelling its
     * parent; account/round invalidation remains independent of TLS policy. */
    service->round_cancel = g_cancellable_new();
    http(service, tls_base, "POST", "/v1/objects", "{}", TRUE,
         service->round_cancel, http_result, NULL);
    tls_wait();
    g_assert_false(g_cancellable_is_cancelled(service->round_cancel));
    g_clear_object(&service->round_cancel);
    hb_sync_service_devices(service, operation_result, NULL);
    tls_wait();
    check_ws(service);
    service->state = HB_SYNC_SIGNED_OUT;
    hb_sync_service_login(service, tls_base, "user@example.test", "fixture-password",
                           "", operation_result, NULL);
    tls_wait();
    g_assert_cmpint(service->op_count, ==, 0);
    g_assert_cmpuint(tls_hits, ==, 3);

    tls_certificate("untrusted");
    tls_error = _("服务器证书未通过系统信任或主机名校验。");
    check_ws(service);
    hb_sync_service_devices(service, operation_result, NULL);
    tls_wait();
    g_assert_cmpuint(tls_hits, ==, 3);

    g_free(service->server_url);
    service->server_url = g_strdup_printf("https://127.0.0.1:%d", tls12_port);
    tls_error = _("服务器必须支持 TLS 1.3，连接已阻止。");
    hb_sync_service_devices(service, operation_result, NULL);
    tls_wait();
    check_ws(service);
    g_free(service->server_url); g_free(service->token); g_free(service->last_error);
    service->sess = NULL; service->store = NULL;
    g_object_unref(service);
    tls_cleanup();
}

int main(int argc, char **argv)
{
    g_assert_cmpint(argc, >=, 3);
    tls_files = argv[1]; tls12_port = atoi(argv[2]);
    argv[2] = argv[0]; argv += 2; argc -= 2;
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/sync/tls-service-entries", service_tls);
    return g_test_run();
}
