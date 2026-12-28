/* Real local configuration, Vault metadata and loopback authentication routing. */
#include "../src/hb-store.h"
#include <harbor/platform.h>
#include <glib/gstdio.h>
#include <sqlite3.h>

/* Observe real request completion, including cancellation, without sleeping. */
#include <libsoup/soup.h>
typedef struct { GAsyncReadyCallback callback; gpointer data; } ObservedHttp;
static guint http_callbacks;
static void observed_http_done(GObject *source, GAsyncResult *result, gpointer data)
{
    ObservedHttp *request = data;
    request->callback(source, result, request->data);
    http_callbacks++;
    g_free(request);
}
static void observed_http_send(SoupSession *session, SoupMessage *message, int priority,
                               GCancellable *cancel, GAsyncReadyCallback callback, gpointer data)
{
    ObservedHttp *request = g_new0(ObservedHttp, 1);
    request->callback = callback;
    request->data = data;
    soup_session_send_and_read_async(session, message, priority, cancel,
                                     observed_http_done, request);
}

static char *directory;
static hb_vault *vault;
static guint lookups;
static const char *fixture_dir(HbStore *store) { (void)store; return directory; }
static hb_vault *fixture_vault(HbStore *store) { (void)store; return vault; }
static hb_err unavailable_lookup(void *ctx, const char *service, const char *account, char **out)
{
    (void)ctx; (void)service; (void)account;
    (void)out; lookups++;
    return HB_ERR_UNSUPPORTED;
}
static hb_err unavailable_clear(void *ctx, const char *service, const char *account)
{
    (void)ctx; (void)service; (void)account;
    return HB_ERR_UNSUPPORTED;
}
static hb_err unavailable_store(void *ctx, const char *service, const char *account, const char *secret)
{
    (void)secret;
    return unavailable_clear(ctx, service, account);
}
#define hb_store_data_dir fixture_dir
#define hb_store_vault fixture_vault
#define soup_session_send_and_read_async observed_http_send
#include "../src/hb-sync.c"
#undef soup_session_send_and_read_async
int hb_opt_restart = 0;

static void setup(void)
{
    directory = g_dir_make_tmp("harbor-sync-server-XXXXXX", NULL);
    g_assert_nonnull(directory);
    g_autofree char *path = g_build_filename(directory, "vault.db", NULL);
    uint8_t key[32] = {7};
    g_assert_cmpint(hb_vault_open(path, key, &vault), ==, HB_OK);
}
static HbSyncService *service_new(void)
{
    HbSyncService *s = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    s->sync = hb_sync_new(vault);
    s->sess = soup_session_new();
    s->configured_server = server_config_load(s);
    return s;
}
static void service_free(HbSyncService *s)
{
    if (s->pool) g_thread_pool_free(s->pool, FALSE, TRUE);
    stop_triggers(s);
    ws_close_conn(s);
    soup_session_abort(s->sess);
    g_object_unref(s->sess);
    hb_sync_free(s->sync);
    if (s->vk) sodium_free(s->vk);
    wfree(&s->token);
    g_free(s->server_url);
    g_free(s->last_error);
    g_object_unref(s);
}
static void teardown(void)
{
    hb_vault_close(vault);
    GDir *dir = g_dir_open(directory, 0, NULL);
    const char *name;
    while ((name = g_dir_read_name(dir))) {
        g_autofree char *path = g_build_filename(directory, name, NULL);
        g_assert_cmpint(g_unlink(path), ==, 0);
    }
    g_dir_close(dir);
    g_assert_cmpint(g_rmdir(directory), ==, 0);
    g_clear_pointer(&directory, g_free);
}

static void persistence(void)
{
    setup();
    HbSyncService *s = service_new();
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, DEFAULT_SERVER);
    g_assert_true(hb_sync_service_configure_server(s, " https://sync.example.test/base/// ", NULL));
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://sync.example.test/base");
    g_assert_cmpint(s->state, ==, HB_SYNC_SIGNED_OUT);
    g_assert_cmpint(s->op_count, ==, 0);
    g_assert_null(s->token);
    g_assert_null(s->server_url);
    g_autofree char *path = server_config_path(s);
    struct stat st;
    g_assert_cmpint(stat(path, &st), ==, 0);
    g_assert_cmpuint(st.st_mode & 0777, ==, 0600);
    service_free(s);
    s = service_new();
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://sync.example.test/base");

    const char *invalid[] = {"http://outside.example", "https://u:p@example.test",
                             "https://example.test?q=a", "file:///tmp/server", ""};
    for (guint i = 0; i < G_N_ELEMENTS(invalid); i++) {
        g_autoptr(GError) error = NULL;
        g_assert_false(hb_sync_service_configure_server(s, invalid[i], &error));
        g_assert_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT);
        g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://sync.example.test/base");
    }
    for (int state = HB_SYNC_SYNCING; state <= HB_SYNC_ERROR; state++) {
        s->state = state;
        g_autoptr(GError) error = NULL;
        g_assert_false(hb_sync_service_configure_server(s, "https://new.example.test", &error));
        g_assert_error(error, G_IO_ERROR, G_IO_ERROR_BUSY);
    }
    s->state = HB_SYNC_SIGNED_OUT;
    s->op_count = 1;
    g_assert_false(hb_sync_service_configure_server(s, "https://new.example.test", NULL));
    s->op_count = 0;

    /* Deterministic failed rename, independent of uid/root filesystem permissions. */
    g_autofree char *backup = g_strconcat(path, ".original", NULL);
    g_assert_cmpint(g_rename(path, backup), ==, 0);
    g_assert_cmpint(g_mkdir(path, 0700), ==, 0);
    g_autoptr(GError) error = NULL;
    g_assert_false(hb_sync_service_configure_server(s, "https://new.example.test", &error));
    g_assert_error(error, G_IO_ERROR, G_IO_ERROR_FAILED);
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://sync.example.test/base");
    g_assert_cmpint(g_rmdir(path), ==, 0);
    g_assert_cmpint(g_rename(backup, path), ==, 0);
    g_autofree char *saved = server_config_load(s);
    g_assert_cmpstr(saved, ==, "https://sync.example.test/base");

    /* Ordinary logout and a full local wipe must both preserve configuration. */
    for (int wipe = 0; wipe < 2; wipe++) {
        g_assert_cmpint(hb_sync_set_account(s->sync, "account", "u@example.test",
            saved, "device"), ==, HB_OK);
        hb_sync_service_logout(s, wipe);
        g_assert_null(s->last_error);
        g_assert_cmpstr(hb_sync_service_configured_server(s), ==, saved);
        service_free(s);
        s = service_new();
        g_assert_cmpstr(hb_sync_service_configured_server(s), ==, saved);
    }
    /* A second data directory cannot see or overwrite the first selection. */
    char *first = directory;
    directory = g_dir_make_tmp("harbor-sync-server-other-XXXXXX", NULL);
    HbSyncService *other = service_new();
    g_assert_cmpstr(hb_sync_service_configured_server(other), ==, DEFAULT_SERVER);
    g_assert_true(hb_sync_service_configure_server(other, "http://[::1]:8788/", NULL));
    g_autofree char *other_path = server_config_path(other);
    service_free(other);
    g_unlink(other_path);
    g_rmdir(directory);
    g_free(directory);
    directory = first;
    service_free(s);
    s = service_new();
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, saved);
    service_free(s);
    teardown();
}

static void migration(void)
{
    setup();
    HbSyncService *s = service_new();
    g_assert_cmpint(hb_sync_set_account(s->sync, "old", "u@example.test",
        "https://legacy.example.test", "device"), ==, HB_OK);
    guint before = lookups;
    try_resume(s);
    g_assert_cmpuint(lookups, ==, before + 1);
    g_assert_cmpint(s->state, ==, HB_SYNC_SIGNED_OUT);
    g_assert_null(s->token);
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://legacy.example.test");
    g_assert_cmpint(hb_sync_logout_local(s->sync), ==, HB_OK);
    service_free(s);
    s = service_new();
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://legacy.example.test");
    /* Explicit selection survives stale metadata when credentials are unavailable. */
    g_assert_true(hb_sync_service_configure_server(s, "https://chosen.example.test", NULL));
    g_assert_cmpint(hb_sync_set_account(s->sync, "old", "u@example.test",
        "https://legacy.example.test", "device"), ==, HB_OK);
    try_resume(s);
    g_assert_cmpstr(hb_sync_service_configured_server(s), ==, "https://chosen.example.test");
    service_free(s);
    teardown();
}

static void invalid_files(void)
{
    setup();
    HbSyncService *s = service_new();
    g_autofree char *path = server_config_path(s);
    const char *bad[] = {"[]", "null", "{}", "{", "{\"server\":1}",
                        "{\"server\":null}", "{\"server\":\"http://outside.example\"}"};
    for (guint i = 0; i < G_N_ELEMENTS(bad); i++) {
        g_assert_true(g_file_set_contents(path, bad[i], -1, NULL));
        g_assert_null(server_config_load(s));
    }
    g_autofree char *large = g_strnfill(8192, 'x');
    g_assert_true(g_file_set_contents(path, large, -1, NULL));
    g_assert_null(server_config_load(s));
    g_unlink(path);
    g_assert_cmpint(mkfifo(path, 0600), ==, 0);
    g_assert_null(server_config_load(s));
    g_unlink(path);
    service_free(s);
    teardown();
}

static guint requests, completions;
static const char *expected_path;
static void serve(SoupServer *server, SoupServerMessage *message, const char *path,
                  GHashTable *query, gpointer data)
{
    (void)server; (void)query; (void)data;
    requests++;
    g_assert_cmpstr(path, ==, expected_path);
    g_assert_null(soup_message_headers_get_one(
        soup_server_message_get_request_headers(message), "Authorization"));
    soup_server_message_set_status(message, 503, NULL);
    soup_server_message_set_response(message, "application/json", SOUP_MEMORY_STATIC,
                                     "{\"error\":\"unavailable\"}", 23);
}
static void completed(HbSyncService *s, const HbSyncOpResult *result, gpointer data)
{
    (void)s; (void)data;
    g_assert_false(result->ok);
    completions++;
}
static gboolean timeout(gpointer data)
{
    (void)data;
    g_error("Authentication did not complete");
    return G_SOURCE_REMOVE;
}
static void routes(void)
{
    setup();
    HbSyncService *s = service_new();
    s->pool = g_thread_pool_new(work_runner, NULL, HASH_THREADS, FALSE, NULL);
    g_autoptr(SoupServer) server = soup_server_new(NULL, NULL);
    soup_server_add_handler(server, NULL, serve, NULL, NULL);
    g_assert_true(soup_server_listen_local(server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(server);
    g_autofree char *url = g_uri_to_string(uris->data);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    g_assert_true(hb_sync_service_configure_server(s, url, NULL));
    g_assert_cmpuint(requests, ==, 0);
    /* Guard stale modal addresses before any network or crypto work begins. */
    hb_sync_service_login(s, "https://old.example.test", "u@example.test", "pw", NULL, completed, NULL);
    hb_sync_service_register(s, "https://old.example.test", "u@example.test", "pw", completed, NULL);
    hb_sync_service_recover(s, "https://old.example.test", "u@example.test", "", "pw", completed, NULL);
    g_assert_cmpuint(completions, ==, 3);
    g_assert_cmpuint(requests, ==, 0);
    g_assert_cmpint(s->op_count, ==, 0);
    guint timer = g_timeout_add_seconds(20, timeout, NULL);
    const char *paths[] = {"/v1/prelogin", "/v1/register", "/v1/recover/start"};
    uint8_t entropy[32] = {5};
    char words[256];
    g_assert_cmpint(hb_bip39_encode(entropy, words, sizeof words), ==, 0);
    for (guint i = 0; i < G_N_ELEMENTS(paths); i++) {
        guint before = completions;
        expected_path = paths[i];
        /* Even API callers supplying an equivalent trailing slash use the saved endpoint. */
        const char *address = url;
        if (i == 0) hb_sync_service_login(s, address, "u@example.test", "password", NULL, completed, NULL);
        if (i == 1) hb_sync_service_register(s, address, "u@example.test", "password", completed, NULL);
        if (i == 2) hb_sync_service_recover(s, address, "u@example.test", words, "password", completed, NULL);
        g_assert_false(hb_sync_service_configure_server(s, "https://new.example.test", NULL));
        while (completions == before) g_main_context_iteration(NULL, TRUE);
        g_assert_cmpuint(requests, ==, i + 1);
        g_assert_cmpint(s->state, ==, HB_SYNC_SIGNED_OUT);
        g_assert_cmpint(s->op_count, ==, 0);
    }
    g_source_remove(timer);
    g_autofree char *saved = server_config_load(s);
    g_assert_cmpstr(saved, ==, hb_sync_service_configured_server(s));
    service_free(s);
    teardown();
}


static SoupServerMessage *held_message;
static guint device_callbacks;
static char *device_code;
static gboolean device_ok;
static guint device_count;
static void hold_request(SoupServer *server, SoupServerMessage *message,
                         const char *path, GHashTable *query, gpointer data)
{
    (void)server; (void)path; (void)query; (void)data;
    g_assert_null(held_message);
    held_message = g_object_ref(message);
    soup_server_message_pause(message);
}
static void device_done(HbSyncService *s, const HbSyncOpResult *result, gpointer data)
{
    (void)s; (void)data;
    device_callbacks++;
    device_ok = result->ok;
    g_free(device_code);
    device_code = g_strdup(result->code);
    device_count = result->devices ? result->devices->len : 0;
}
static void answer_request(guint status, const char *body)
{
    soup_server_message_set_status(held_message, status, NULL);
    soup_server_message_set_response(held_message, "application/json",
                                    SOUP_MEMORY_COPY, body, strlen(body));
    soup_server_message_unpause(held_message);
    g_clear_object(&held_message);
}
static void stale_account_responses(void)
{
    setup();
    HbSyncService *s = service_new();
    g_autoptr(SoupServer) server = soup_server_new(NULL, NULL);
    soup_server_add_handler(server, NULL, hold_request, NULL, NULL);
    g_assert_true(soup_server_listen_local(server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(server);
    g_autofree char *raw_url = g_uri_to_string(uris->data);
    s->server_url = hb_sync_check_server(raw_url);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    s->state = HB_SYNC_IDLE;
    s->token = g_strdup("new-account-token");
    g_assert_cmpint(hb_sync_set_account(s->sync, "new", "new@example.test",
        s->server_url, "new-device"), ==, HB_OK);
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    const char *bodies[] = {
        "{\"devices\":[{\"id\":\"old-device\",\"name\":\"Private device\"}]}",
        "{\"error\":\"unauthorized\"}",
        "{\"error\":\"device_revoked\",\"wipe\":true}",
        "{}"
    };
    for (guint i = 0; i < G_N_ELEMENTS(bodies); i++) {
        guint before = device_callbacks;
        if (i == 3) hb_sync_service_totp_enable(s, "123456", device_done, NULL);
        else hb_sync_service_devices(s, device_done, NULL);
        while (!held_message) g_main_context_iteration(NULL, TRUE);
        ++s->gen; /* A new account session owns the service before the response. */
        answer_request(i == 1 || i == 2 ? 401 : 200, bodies[i]);
        while (device_callbacks == before) g_main_context_iteration(NULL, TRUE);
        g_assert_false(device_ok);
        g_assert_cmpstr(device_code, ==, "cancelled");
        g_assert_cmpuint(device_count, ==, 0);
        g_assert_cmpint(s->state, ==, HB_SYNC_IDLE);
        g_assert_cmpstr(s->token, ==, "new-account-token");
        g_assert_false(s->totp_enabled);
        g_assert_cmpint(s->op_count, ==, 0);
        g_assert_cmpstr(hb_sync_service_email(s), ==, "new@example.test");
    }
    /* A current unauthorized response still logs out, but must finish callbacks
     * and release the operation count so configuration/relogin remain usable. */
    guint before = device_callbacks;
    hb_sync_service_devices(s, device_done, NULL);
    while (!held_message) g_main_context_iteration(NULL, TRUE);
    answer_request(401, "{\"error\":\"unauthorized\"}");
    while (device_callbacks == before) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpint(s->state, ==, HB_SYNC_SIGNED_OUT);
    g_assert_null(s->token);
    g_assert_false(device_ok);
    g_assert_cmpstr(device_code, ==, "cancelled");
    g_assert_cmpint(s->op_count, ==, 0);
    g_source_remove(timer);
    g_clear_pointer(&device_code, g_free);
    service_free(s);
    teardown();
}

static void hold_pull(SoupServer *server, SoupServerMessage *message,
                      const char *path, GHashTable *query, gpointer data)
{
    (void)server;
    g_assert_cmpstr(path, ==, "/v1/objects");
    g_assert_cmpstr(soup_server_message_get_method(message), ==, "GET");
    g_assert_nonnull(query);
    g_object_set_data_full(G_OBJECT(message), "since",
                           g_strdup(g_hash_table_lookup(query, "since")), g_free);
    soup_server_message_pause(message);
    g_ptr_array_add(data, g_object_ref(message));
}
static void answer_pull(GPtrArray *held, const char *body)
{
    SoupServerMessage *message = g_ptr_array_steal_index(held, 0);
    soup_server_message_set_status(message, 200, NULL);
    soup_server_message_set_response(message, "application/json", SOUP_MEMORY_COPY,
                                     body, strlen(body));
    soup_server_message_unpause(message);
    g_object_unref(message);
}
static void scope_pending_pull(void)
{
    setup();
    HbSyncService *s = service_new();
    g_autoptr(SoupServer) server = soup_server_new(NULL, NULL);
    g_autoptr(GPtrArray) held = g_ptr_array_new_with_free_func(g_object_unref);
    soup_server_add_handler(server, NULL, hold_pull, held, NULL);
    g_assert_true(soup_server_listen_local(server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(server);
    g_autofree char *url = g_uri_to_string(uris->data);
    s->server_url = hb_sync_check_server(url);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    uint8_t vk[32] = {9};
    g_assert_cmpint(hb_sync_set_vk(s->sync, vk), ==, HB_OK);
    s->has_vk = TRUE;
    s->state = HB_SYNC_IDLE;
    s->token = g_strdup("scope-token");
    hb_sync_pull_stats stats;
    g_assert_cmpint(hb_sync_apply_pull(s->sync,
        "{\"objects\":[],\"next\":42,\"more\":false}", &stats), ==, HB_OK);
    guint timer = g_timeout_add_seconds(10, timeout, NULL);
    guint before = http_callbacks;
    sync_kick(s);
    while (!held->len) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpstr(g_object_get_data(g_ptr_array_index(held, 0), "since"), ==, "42");
    g_autoptr(GCancellable) original = g_object_ref(s->round_cancel);
    hb_sync_service_set_scope(s, "history", FALSE);
    g_assert_true(s->round_cancel == original);
    g_autofree char *db_path = g_build_filename(directory, "vault.db", NULL);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(db_path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db, "CREATE TRIGGER fail_scope BEFORE INSERT ON meta "
        "WHEN new.key='sync.scope.history' BEGIN SELECT RAISE(ABORT,'scope failure'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    hb_sync_service_set_scope(s, "history", TRUE);
    g_assert_false(hb_sync_scope_get(s->sync, "history"));
    g_assert_true(s->round_cancel == original);
    g_assert_false(g_cancellable_is_cancelled(original));
    g_assert_true(s->busy);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER fail_scope", NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_close(db), ==, SQLITE_OK);
    hb_sync_service_set_scope(s, "history", TRUE);
    g_assert_true(g_cancellable_is_cancelled(original));
    /* The old response must not advance the freshly reset cursor to 43. */
    answer_pull(held, "{\"objects\":[],\"next\":43,\"more\":false}");
    while (!held->len || http_callbacks == before) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpstr(g_object_get_data(g_ptr_array_index(held, 0), "since"), ==, "0");
    g_assert_cmpint(s->state, ==, HB_SYNC_SYNCING);
    g_assert_true(s->busy);
    g_assert_null(s->last_error);
    g_autofree char *path = NULL;
    g_assert_cmpint(hb_sync_pull_path(s->sync, &path), ==, HB_OK);
    g_assert_cmpstr(path, ==, "/v1/objects?since=0&limit=500");
    answer_pull(held, "{\"objects\":[],\"next\":43,\"more\":false}");
    while (http_callbacks < before + 2) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpint(s->state, ==, HB_SYNC_IDLE);
    g_assert_false(s->busy);
    g_assert_cmpuint(held->len, ==, 0);
    g_source_remove(timer);
    g_clear_object(&s->round_cancel);
    g_free(s->status);
    service_free(s);
    teardown();
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    hb_platform_v1 platform = {
        .abi_version = HB_PLATFORM_ABI_V1, .struct_size = sizeof platform,
        .capabilities = HB_PLATFORM_CREDENTIALS,
        .credential_get = unavailable_lookup, .credential_set = unavailable_store,
        .credential_delete = unavailable_clear,
    };
    g_assert_cmpint(hb_platform_register_v1(&platform), ==, HB_OK);
    g_assert_cmpint(sodium_init(), >=, 0);
    g_test_add_func("/sync-server/persistence", persistence);
    g_test_add_func("/sync-server/migration-without-credentials", migration);
    g_test_add_func("/sync-server/invalid-files", invalid_files);
    g_test_add_func("/sync-server/auth-routes", routes);
    g_test_add_func("/sync-server/stale-account-responses", stale_account_responses);
    g_test_add_func("/sync-server/scope-pending-pull", scope_pending_pull);
    return g_test_run();
}
