/* GTK account page with real Vault and delayed loopback HTTP responses. */
#include "../src/hb-store.h"
#include <glib/gstdio.h>
static char *directory;
static const char *fixture_dir(HbStore *store) { (void)store; return directory; }
#define hb_store_data_dir fixture_dir
#include "../src/hb-sync.c"
#undef hb_store_data_dir
static HbSyncService *service;
static HbSyncService *fixture_service(void) { return service; }
#define hb_sync_service_default fixture_service
#include "../src/hb-account-view.c"
#undef hb_sync_service_default
int hb_opt_restart = 0;

typedef struct {
    hb_vault *vault;
    SoupServer *server;
    GPtrArray *held;
    AdwWindow *window;
    HbAccountView *view;
    guint lists, revokes;
    gboolean wipe;
} Fixture;

static const char *populated =
    "{\"devices\":[{\"id\":\"self\",\"name\":\"This device\",\"current\":true},"
    "{\"id\":\"other\",\"name\":\"Other device\",\"platform\":\"macos\",\"last_seen\":1000}]}";

#define WAIT_UNTIL(condition) G_STMT_START { \
    gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND; \
    while (!(condition) && g_get_monotonic_time() < deadline) { \
        g_main_context_iteration(NULL, FALSE); g_usleep(1000); \
    } \
    g_assert_true(condition); \
} G_STMT_END

static void pump_for(gint64 duration)
{
    gint64 deadline = g_get_monotonic_time() + duration;
    do { g_main_context_iteration(NULL, FALSE); g_usleep(1000); }
    while (g_get_monotonic_time() < deadline);
}
static GtkWidget *find_text(GtkWidget *widget, const char *text, gboolean button)
{
    const char *value = button && GTK_IS_BUTTON(widget) ? gtk_button_get_label(GTK_BUTTON(widget)) :
        !button && GTK_IS_LABEL(widget) ? gtk_label_get_text(GTK_LABEL(widget)) : NULL;
    if (value && !strcmp(value, text)) return widget;
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child)) {
        GtkWidget *found = find_text(child, text, button);
        if (found) return found;
    }
    return NULL;
}
static void click(GtkWidget *widget, const char *label)
{
    GtkWidget *button = find_text(widget, label, TRUE);
    g_assert_nonnull(button);
    g_signal_emit_by_name(button, "clicked");
}
static void serve(SoupServer *server, SoupServerMessage *message, const char *path,
                  GHashTable *query, gpointer data)
{
    (void)server; (void)query;
    Fixture *f = data;
    const char *authorization = soup_message_headers_get_one(
        soup_server_message_get_request_headers(message), "Authorization");
    g_assert_cmpstr(authorization, ==, "Bearer fixture-token");
    if (!strcmp(path, "/v1/devices")) {
        g_assert_cmpstr(soup_server_message_get_method(message), ==, "GET");
        f->lists++;
    } else {
        g_assert_cmpstr(path, ==, "/v1/devices/other/revoke");
        g_assert_cmpstr(soup_server_message_get_method(message), ==, "POST");
        f->revokes++;
        SoupMessageBody *body = soup_server_message_get_request_body(message);
        f->wipe = strstr(body->data, "true") != NULL;
    }
    soup_server_message_pause(message);
    g_ptr_array_add(f->held, g_object_ref(message));
}
static void answer(Fixture *f, guint index, guint status, const char *body)
{
    SoupServerMessage *message = g_ptr_array_steal_index(f->held, index);
    soup_server_message_set_status(message, status, NULL);
    soup_server_message_set_response(message, "application/json", SOUP_MEMORY_COPY, body, strlen(body));
    soup_server_message_unpause(message);
    g_object_unref(message);
}
static void activate(Fixture *f, const char *email)
{
    g_assert_cmpint(hb_sync_set_account(service->sync, email, email,
        service->server_url, "device"), ==, HB_OK);
    ++service->gen;
    set_state(service, HB_SYNC_IDLE);
    (void)f;
}
static void setup(Fixture *f, gconstpointer data)
{
    (void)data;
    directory = g_dir_make_tmp("harbor-account-devices-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(directory, "vault.db", NULL);
    uint8_t key[32] = {2};
    g_assert_cmpint(hb_vault_open(path, key, &f->vault), ==, HB_OK);
    service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    service->sync = hb_sync_new(f->vault);
    service->sess = soup_session_new();
    service->token = g_strdup("fixture-token");
    f->server = soup_server_new(NULL, NULL);
    f->held = g_ptr_array_new_with_free_func(g_object_unref);
    soup_server_add_handler(f->server, NULL, serve, f, NULL);
    g_assert_true(soup_server_listen_local(f->server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, NULL));
    GSList *uris = soup_server_get_uris(f->server);
    g_autofree char *raw = g_uri_to_string(uris->data);
    service->server_url = hb_sync_check_server(raw);
    g_slist_free_full(uris, (GDestroyNotify)g_uri_unref);
    activate(f, "first@example.test");
    f->window = ADW_WINDOW(g_object_ref_sink(adw_window_new()));
    gtk_window_set_default_size(GTK_WINDOW(f->window), 1100, 760);
    f->view = HB_ACCOUNT_VIEW(hb_account_view_new(NULL));
    adw_window_set_content(f->window, GTK_WIDGET(f->view));
    gtk_window_present(GTK_WINDOW(f->window));
}
static void teardown(Fixture *f, gconstpointer data)
{
    (void)data;
    gtk_window_destroy(GTK_WINDOW(f->window));
    g_object_unref(f->window);
    while (f->held->len) answer(f, 0, 503, "{}");
    WAIT_UNTIL(service->op_count == 0);
    g_ptr_array_unref(f->held);
    soup_session_abort(service->sess);
    g_object_unref(service->sess);
    g_object_unref(f->server);
    hb_sync_free(service->sync);
    g_free(service->server_url);
    wfree(&service->token);
    g_free(service->last_error);
    g_object_unref(service);
    hb_vault_close(f->vault);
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
static void list_states(Fixture *f, gconstpointer data)
{
    (void)data;
    g_assert_nonnull(find_text(GTK_WIDGET(f->view), _("正在获取设备列表…"), FALSE));
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, "{\"devices\":[]}");
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    g_assert_nonnull(find_text(GTK_WIDGET(f->view), _("暂无已登录设备"), FALSE));
    for (int i = 0; i < 3; i++) emit_changed(service);
    pump_for(650000); /* Covers the former 300ms rebuild/request feedback loop. */
    g_assert_cmpuint(f->lists, ==, 1);
    g_assert_cmpuint(f->view->dev_src, ==, 0);
    g_assert_cmpuint(f->held->len, ==, 0);

    refresh_devices(f->view);
    refresh_devices(f->view);
    WAIT_UNTIL(f->held->len == 1);
    g_assert_cmpuint(f->lists, ==, 2);
    answer(f, 0, 503, "{\"error\":\"offline\",\"message\":\"fixture offline\"}");
    WAIT_UNTIL(f->view->dev_phase == DEV_FAILED);
    g_assert_nonnull(find_text(GTK_WIDGET(f->view), "fixture offline", FALSE));
    emit_changed(service);
    pump_for(650000);
    g_assert_cmpuint(f->lists, ==, 2);
    click(GTK_WIDGET(f->view), _("重试"));
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    g_assert_cmpuint(f->view->devices->len, ==, 2);
    g_assert_nonnull(find_text(GTK_WIDGET(f->view), "Other device", FALSE));
    g_assert_null(find_text(GTK_WIDGET(f->view), _("重试"), TRUE));
    g_assert_false(device_can_revoke(f->view, "self"));
    g_assert_true(device_can_revoke(f->view, "other"));

    const char *invalid[] = {"{}", "{\"devices\":null}", "{\"devices\":[null]}",
        "{\"devices\":[{}]}", "{\"devices\":[{\"id\":\"x\",\"created\":\"bad\"}]}"};
    for (guint i = 0; i < G_N_ELEMENTS(invalid); i++) {
        refresh_devices(f->view);
        WAIT_UNTIL(f->held->len == 1);
        answer(f, 0, 200, invalid[i]);
        WAIT_UNTIL(f->view->dev_phase == DEV_FAILED);
        g_assert_nonnull(find_text(GTK_WIDGET(f->view), _("重试"), TRUE));
        g_assert_cmpuint(f->view->devices->len, ==, 2);
    }
}
static void identity(Fixture *f, gconstpointer data)
{
    (void)data;
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    GtkWidget *old_row_action = g_object_ref(find_text(GTK_WIDGET(f->view), _("吊销"), TRUE));
    refresh_devices(f->view);
    WAIT_UNTIL(f->held->len == 1);
    activate(f, "second@example.test");
    g_assert_null(f->view->devices);
    g_assert_null(find_text(GTK_WIDGET(f->view), "Other device", FALSE));
    g_signal_emit_by_name(old_row_action, "clicked");
    g_assert_null(adw_window_get_visible_dialog(f->window));
    g_object_unref(old_row_action);
    WAIT_UNTIL(f->held->len == 2);
    /* Return new empty data first, then the stale private device list. */
    answer(f, 1, 200, "{\"devices\":[]}");
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(service->op_count == 0);
    g_assert_cmpuint(f->view->devices->len, ==, 0);
    g_assert_nonnull(find_text(GTK_WIDGET(f->view), _("暂无已登录设备"), FALSE));

    refresh_devices(f->view);
    WAIT_UNTIL(f->held->len == 1);
    ++service->gen;
    set_state(service, HB_SYNC_SIGNED_OUT);
    g_assert_null(f->view->devices);
    g_assert_cmpuint(f->view->dev_src, ==, 0);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(service->op_count == 0);
    g_assert_null(f->view->devices);
    g_assert_nonnull(f->view->em_e);

    activate(f, "second@example.test");
    WAIT_UNTIL(f->held->len == 1);
    /* Even a same-account new login rejects the previous session's request. */
    activate(f, "second@example.test");
    WAIT_UNTIL(f->held->len == 2);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(service->op_count == 1);
    g_assert_null(f->view->devices);
    g_assert_cmpint(f->view->dev_phase, ==, DEV_LOADING);
    answer(f, 0, 200, "{\"devices\":[]}");
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
}
static gboolean frame_tick(GtkWidget *widget, GdkFrameClock *clock, gpointer data)
{
    (void)widget; (void)clock;
    return ++*(guint *)data < 3 ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}
static AdwDialog *revoke_dialog(Fixture *f)
{
    click(GTK_WIDGET(f->view), _("吊销"));
    AdwDialog *dialog = adw_window_get_visible_dialog(f->window);
    g_assert_nonnull(dialog);
    guint frames = 0;
    gtk_widget_add_tick_callback(GTK_WIDGET(dialog), frame_tick, &frames, NULL);
    WAIT_UNTIL(frames == 3);
    return g_object_ref(dialog);
}
static void close_dialog(Fixture *f, AdwDialog *dialog)
{
    WAIT_UNTIL(adw_window_get_visible_dialog(f->window) != dialog);
    g_object_unref(dialog);
}
static void revoke_flow(Fixture *f, gconstpointer data)
{
    (void)data;
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    AdwDialog *dialog = revoke_dialog(f);
    click(GTK_WIDGET(dialog), _("取消"));
    close_dialog(f, dialog);
    g_assert_cmpuint(f->revokes, ==, 0);

    dialog = revoke_dialog(f);
    RevCtx *ctx = g_object_get_data(G_OBJECT(dialog), "device-revoke");
    gtk_check_button_set_active(GTK_CHECK_BUTTON(ctx->wipe_cb), TRUE);
    click(GTK_WIDGET(dialog), _("吊销"));
    WAIT_UNTIL(f->held->len == 1);
    g_assert_true(f->wipe);
    g_assert_true(ctx->pending);
    g_assert_false(gtk_widget_get_sensitive(ctx->go));
    g_signal_emit_by_name(ctx->go, "clicked");
    pump_for(50000);
    g_assert_cmpuint(f->revokes, ==, 1);
    g_assert_cmpuint(f->lists, ==, 1);
    answer(f, 0, 503, "{\"error\":\"offline\",\"message\":\"revoke failed\"}");
    WAIT_UNTIL(!ctx->pending);
    g_assert_true(adw_window_get_visible_dialog(f->window) == dialog);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(ctx->error)), ==, "revoke failed");
    g_assert_true(gtk_widget_get_sensitive(ctx->go));
    g_assert_true(gtk_check_button_get_active(GTK_CHECK_BUTTON(ctx->wipe_cb)));
    click(GTK_WIDGET(dialog), _("吊销"));
    WAIT_UNTIL(f->held->len == 1);
    g_assert_cmpuint(f->lists, ==, 1);
    answer(f, 0, 200, "{}");
    WAIT_UNTIL(f->held->len == 1 && f->lists == 2);
    close_dialog(f, dialog);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);

    dialog = revoke_dialog(f);
    activate(f, "another@example.test");
    click(GTK_WIDGET(dialog), _("吊销"));
    close_dialog(f, dialog);
    g_assert_cmpuint(f->revokes, ==, 2);
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);

    /* Closing a pending dialog does not roll back a remote operation. A late
     * success refreshes the list without touching destroyed dialog controls. */
    dialog = revoke_dialog(f);
    click(GTK_WIDGET(dialog), _("吊销"));
    WAIT_UNTIL(f->held->len == 1);
    click(GTK_WIDGET(dialog), _("取消"));
    close_dialog(f, dialog);
    answer(f, 0, 200, "{}");
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, "{\"devices\":[]}");
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
}
static void lifecycle(Fixture *f, gconstpointer data)
{
    (void)data;
    WAIT_UNTIL(f->held->len == 1);
    GWeakRef weak;
    g_weak_ref_init(&weak, f->view);
    adw_window_set_content(f->window, NULL);
    f->view = NULL;
    g_assert_null(g_weak_ref_get(&weak));
    answer(f, 0, 200, populated);
    WAIT_UNTIL(service->op_count == 0);
    g_weak_ref_clear(&weak);

    f->view = HB_ACCOUNT_VIEW(hb_account_view_new(NULL));
    adw_window_set_content(f->window, GTK_WIDGET(f->view));
    WAIT_UNTIL(f->held->len == 1);
    answer(f, 0, 200, populated);
    WAIT_UNTIL(f->view->dev_phase == DEV_LOADED);
    AdwDialog *dialog = revoke_dialog(f);
    click(GTK_WIDGET(dialog), _("吊销"));
    WAIT_UNTIL(f->held->len == 1);
    g_weak_ref_init(&weak, f->view);
    adw_window_set_content(f->window, NULL);
    f->view = NULL;
    g_assert_null(g_weak_ref_get(&weak));
    answer(f, 0, 200, "{}");
    WAIT_UNTIL(service->op_count == 0);
    close_dialog(f, dialog);
    g_weak_ref_clear(&weak);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    g_test_add("/account-devices/states", Fixture, NULL, setup, list_states, teardown);
    g_test_add("/account-devices/identity", Fixture, NULL, setup, identity, teardown);
    g_test_add("/account-devices/revoke", Fixture, NULL, setup, revoke_flow, teardown);
    g_test_add("/account-devices/lifecycle", Fixture, NULL, setup, lifecycle, teardown);
    return g_test_run();
}
