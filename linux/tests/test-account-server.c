/* Production service + GTK editor; only the application singleton and directory
 * are injected, leaving persistence, validation and state guards intact. */
#include "../src/hb-store.h"
#include <glib/gstdio.h>
static char *directory;
static const char *fixture_dir(HbStore *store) { (void)store; return directory; }
#define hb_store_data_dir fixture_dir
#include "../src/hb-sync.c"
#undef hb_store_data_dir
static HbSyncService *service;
static HbSyncService *fixture_service(void) { return service; }
static const char *fixture_service_dir(HbSyncService *s) { (void)s; return directory; }
#define hb_sync_service_default fixture_service
#define hb_sync_service_data_dir fixture_service_dir
#include "../src/hb-account-view.c"
#undef hb_sync_service_default
#undef hb_sync_service_data_dir
int hb_opt_restart = 0;

static GtkWidget *find_button(GtkWidget *widget, const char *label)
{
    if (GTK_IS_BUTTON(widget) &&
        !g_strcmp0(gtk_button_get_label(GTK_BUTTON(widget)), label)) return widget;
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child)) {
        GtkWidget *found = find_button(child, label);
        if (found) return found;
    }
    return NULL;
}
static void click(GtkWidget *widget, const char *label)
{
    GtkWidget *button = find_button(widget, label);
    g_assert_nonnull(button);
    g_signal_emit_by_name(button, "clicked");
}
static gboolean presented_frame(GtkWidget *widget, GdkFrameClock *clock, gpointer data)
{
    (void)widget; (void)clock;
    guint *frames = data;
    return ++*frames < 3 ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}
static AdwDialog *shown_dialog(AdwWindow *window, const char *context)
{
    AdwDialog *dialog = adw_window_get_visible_dialog(window);
    g_assert_nonnull(dialog);
    g_assert_nonnull(g_object_get_data(G_OBJECT(dialog), context));
    /* libadwaita 1.5 opens its sheet on the second frame after mapping.
     * Wait for actual frames before simulating a user's click. */
    guint frames = 0;
    guint tick = gtk_widget_add_tick_callback(GTK_WIDGET(dialog), presented_frame, &frames, NULL);
    gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
    while (frames < 3 && g_get_monotonic_time() < deadline) {
        g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
    if (frames < 3) gtk_widget_remove_tick_callback(GTK_WIDGET(dialog), tick);
    g_assert_cmpuint(frames, ==, 3);
    return g_object_ref(dialog);
}
static AdwDialog *open_editor(AdwWindow *window, HbAccountView *view)
{
    click(GTK_WIDGET(view), _("配置服务器"));
    return shown_dialog(window, "server-editor");
}
static AdwDialog *open_certificate(AdwWindow *window, AdwDialog *editor)
{
    click(GTK_WIDGET(editor), _("服务器证书"));
    return shown_dialog(window, "server-certificate");
}
static void close_check(AdwWindow *window, AdwDialog *dialog)
{
    gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
    while (adw_window_get_visible_dialog(window) == dialog &&
           g_get_monotonic_time() < deadline)
        g_main_context_iteration(NULL, FALSE);
    g_assert_true(adw_window_get_visible_dialog(window) != dialog);
    g_object_unref(dialog);
}

static void certificate_editor(AdwWindow *window, HbAccountView *view)
{
    const char *origin = "https://new.example.test:443";
    guint8 bytes[32] = {1};
    g_autofree char *encoded = g_base64_encode(bytes, sizeof bytes);
    g_autofree char *first = g_strconcat("sha256/", encoded, NULL);
    g_autofree char *record = g_strdup_printf("%s\n%s\n", origin, first);
    g_autofree char *pins = g_build_filename(directory, "tls-pins", NULL);
    g_autofree char *name = g_compute_checksum_for_string(G_CHECKSUM_SHA256, origin, -1);
    g_autofree char *path = g_build_filename(pins, name, NULL);
    g_assert_cmpint(g_mkdir(pins, 0700), ==, 0);
    g_assert_true(g_file_set_contents_full(path, record, -1,
        G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL));
    AdwDialog *editor = open_editor(window, view);
    ServerEditor *edit = g_object_get_data(G_OBJECT(editor), "server-editor");
    gtk_editable_set_text(GTK_EDITABLE(edit->address), "https://unsaved.example.test");
    AdwDialog *dialog = open_certificate(window, editor);
    ServerCertificate *cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    g_assert_cmpstr(cert->server, ==, "https://new.example.test/base");
    g_assert_cmpstr(cert->pin, ==, first);
    GtkWidget *cancel = find_button(GTK_WIDGET(dialog), _("取消"));
    g_assert_true(adw_dialog_get_default_widget(dialog) == cancel);
    g_assert_true(adw_dialog_get_focus(dialog) == cancel);
    click(GTK_WIDGET(dialog), _("取消"));
    close_check(window, dialog);
    g_assert_true(g_file_test(path, G_FILE_TEST_IS_REGULAR));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(edit->address)), ==, "https://unsaved.example.test");

    /* A confirmation that reviewed an older key cannot erase its replacement. */
    dialog = open_certificate(window, editor);
    cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    bytes[0] = 2;
    g_autofree char *next_encoded = g_base64_encode(bytes, sizeof bytes);
    g_autofree char *replacement = g_strconcat("sha256/", next_encoded, NULL);
    g_autofree char *next_record = g_strdup_printf("%s\n%s\n", origin, replacement);
    g_assert_true(g_file_set_contents_full(path, next_record, -1,
        G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL));
    click(GTK_WIDGET(dialog), _("重新信任"));
    g_assert_true(adw_window_get_visible_dialog(window) == dialog);
    g_assert_true(gtk_widget_get_visible(cert->error));
    g_autofree char *actual = hb_transport_pin(directory, origin, NULL);
    g_assert_cmpstr(actual, ==, replacement);
    click(GTK_WIDGET(dialog), _("取消"));
    close_check(window, dialog);

    /* A real storage-policy failure keeps the reviewed key and retry action. */
    dialog = open_certificate(window, editor);
    cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    g_assert_cmpstr(cert->pin, ==, replacement);
    g_assert_cmpint(g_chmod(path, 0644), ==, 0);
    click(GTK_WIDGET(dialog), _("重新信任"));
    g_assert_true(adw_window_get_visible_dialog(window) == dialog);
    g_assert_true(gtk_widget_get_visible(cert->error));
    g_assert_true(g_file_test(path, G_FILE_TEST_IS_REGULAR));
    g_assert_cmpint(g_chmod(path, 0600), ==, 0);
    click(GTK_WIDGET(dialog), _("重新信任"));
    close_check(window, dialog);
    g_assert_false(g_file_test(path, G_FILE_TEST_EXISTS));
    g_assert_null(service->sess); /* Viewing/resetting trust never authenticates. */
    g_assert_null(service->token);
    g_assert_cmpint(service->state, ==, HB_SYNC_SIGNED_OUT);

    dialog = open_certificate(window, editor);
    cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    g_assert_null(cert->pin);
    g_assert_false(gtk_widget_get_visible(cert->error));
    g_assert_null(find_button(GTK_WIDGET(dialog), _("重新信任")));
    click(GTK_WIDGET(dialog), _("完成"));
    close_check(window, dialog);

    g_assert_true(g_file_set_contents_full(path, "corrupt", -1,
        G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL));
    dialog = open_certificate(window, editor);
    cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    g_assert_true(gtk_widget_get_visible(cert->error));
    g_assert_null(find_button(GTK_WIDGET(dialog), _("重新信任")));
    click(GTK_WIDGET(dialog), _("完成"));
    close_check(window, dialog);
    click(GTK_WIDGET(editor), _("取消"));
    close_check(window, editor);
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://new.example.test/base");
    g_assert_cmpint(g_unlink(path), ==, 0);
    g_assert_cmpint(g_rmdir(pins), ==, 0);

    g_assert_true(hb_sync_service_configure_server(service, "http://127.0.0.1:8787", NULL));
    editor = open_editor(window, view);
    dialog = open_certificate(window, editor);
    cert = g_object_get_data(G_OBJECT(dialog), "server-certificate");
    g_assert_null(cert->pin);
    g_assert_false(gtk_widget_get_visible(cert->error));
    g_assert_null(find_button(GTK_WIDGET(dialog), _("重新信任")));
    click(GTK_WIDGET(dialog), _("完成"));
    close_check(window, dialog);
    click(GTK_WIDGET(editor), _("取消"));
    close_check(window, editor);
    g_assert_false(g_file_test(pins, G_FILE_TEST_EXISTS));
    g_assert_true(hb_sync_service_configure_server(service, "https://new.example.test/base", NULL));
}

static void editor(void)
{
    directory = g_dir_make_tmp("harbor-account-server-XXXXXX", NULL);
    g_autofree char *db = g_build_filename(directory, "vault.db", NULL);
    hb_vault *vault = NULL;
    uint8_t key[32] = {3};
    g_assert_cmpint(hb_vault_open(db, key, &vault), ==, HB_OK);
    service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    service->sync = hb_sync_new(vault);
    g_assert_true(hb_sync_service_configure_server(service, "https://saved.example.test", NULL));
    AdwWindow *window = ADW_WINDOW(g_object_ref_sink(adw_window_new()));
    gtk_window_set_default_size(GTK_WINDOW(window), 900, 700);
    HbAccountView *view = HB_ACCOUNT_VIEW(hb_account_view_new(NULL));
    adw_window_set_content(window, GTK_WIDGET(view));
    gtk_window_present(GTK_WINDOW(window));
    gtk_editable_set_text(GTK_EDITABLE(view->em_e), "draft@example.test");
    gtk_editable_set_text(GTK_EDITABLE(view->pw_e), "draft-password");
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(view->server_label)), ==, "https://saved.example.test");
    GtkWidget *original_email = view->em_e;

    /* Cancel never writes a draft or clears the independent login form. */
    AdwDialog *dialog = open_editor(window, view);
    ServerEditor *ctx = g_object_get_data(G_OBJECT(dialog), "server-editor");
    g_assert_true(gtk_editable_get_editable(GTK_EDITABLE(ctx->address)));
    gtk_editable_set_text(GTK_EDITABLE(ctx->address), "https://cancelled.example.test");
    click(GTK_WIDGET(dialog), _("取消"));
    close_check(window, dialog);
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://saved.example.test");

    /* Validation errors and actual filesystem failures retain the editor draft. */
    dialog = open_editor(window, view);
    ctx = g_object_get_data(G_OBJECT(dialog), "server-editor");
    gtk_editable_set_text(GTK_EDITABLE(ctx->address), "http://unsafe.example.test");
    click(GTK_WIDGET(dialog), _("保存服务器"));
    g_assert_true(adw_window_get_visible_dialog(window) == dialog);
    g_assert_true(gtk_widget_get_visible(ctx->error));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(ctx->address)), ==, "http://unsafe.example.test");
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://saved.example.test");
    g_autofree char *path = server_config_path(service);
    g_autofree char *backup = g_strconcat(path, ".original", NULL);
    g_assert_cmpint(g_rename(path, backup), ==, 0);
    g_assert_cmpint(g_mkdir(path, 0700), ==, 0);
    gtk_editable_set_text(GTK_EDITABLE(ctx->address), " https://new.example.test/base/// ");
    click(GTK_WIDGET(dialog), _("保存服务器"));
    g_assert_true(adw_window_get_visible_dialog(window) == dialog);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(ctx->error)), ==, _("服务器地址保存失败，请重试。"));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(ctx->address)), ==, " https://new.example.test/base/// ");
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://saved.example.test");
    g_assert_cmpint(g_rmdir(path), ==, 0);
    g_assert_cmpint(g_rename(backup, path), ==, 0);
    click(GTK_WIDGET(dialog), _("保存服务器"));
    close_check(window, dialog);
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://new.example.test/base");
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(view->server_label)), ==, "https://new.example.test/base");
    g_assert_true(view->em_e == original_email);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(view->em_e)), ==, "draft@example.test");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(view->pw_e)), ==, "draft-password");
    g_assert_cmpint(service->state, ==, HB_SYNC_SIGNED_OUT);
    g_assert_cmpint(service->op_count, ==, 0);
    g_assert_null(service->sess);
    g_assert_null(service->token);

    certificate_editor(window, view);

    /* A form already open cannot bypass a newly started account operation. */
    dialog = open_editor(window, view);
    ctx = g_object_get_data(G_OBJECT(dialog), "server-editor");
    gtk_editable_set_text(GTK_EDITABLE(ctx->address), "https://race.example.test");
    service->op_count = 1;
    click(GTK_WIDGET(dialog), _("保存服务器"));
    g_assert_true(adw_window_get_visible_dialog(window) == dialog);
    g_assert_true(gtk_widget_get_visible(ctx->error));
    g_assert_cmpstr(hb_sync_service_configured_server(service), ==, "https://new.example.test/base");
    click(GTK_WIDGET(dialog), _("取消"));
    close_check(window, dialog);
    dialog = open_editor(window, view);
    ctx = g_object_get_data(G_OBJECT(dialog), "server-editor");
    g_assert_false(gtk_editable_get_editable(GTK_EDITABLE(ctx->address)));
    g_assert_null(find_button(GTK_WIDGET(dialog), _("保存服务器")));
    click(GTK_WIDGET(dialog), _("完成"));
    close_check(window, dialog);
    service->op_count = 0;

    /* Signed-in configuration is visible but cannot change the account origin. */
    service->server_url = g_strdup("https://new.example.test/base");
    set_state(service, HB_SYNC_IDLE);
    if (view->dev_src) { g_source_remove(view->dev_src); view->dev_src = 0; }
    dialog = open_editor(window, view);
    ctx = g_object_get_data(G_OBJECT(dialog), "server-editor");
    g_assert_false(gtk_editable_get_editable(GTK_EDITABLE(ctx->address)));
    g_assert_null(find_button(GTK_WIDGET(dialog), _("保存服务器")));
    click(GTK_WIDGET(dialog), _("完成"));
    close_check(window, dialog);

    /* The dialog is safe to close after its account view has been destroyed. */
    g_clear_pointer(&service->server_url, g_free);
    set_state(service, HB_SYNC_SIGNED_OUT);
    dialog = open_editor(window, view);
    AdwDialog *certificate = open_certificate(window, dialog);
    adw_window_set_content(window, NULL);
    gtk_window_destroy(GTK_WINDOW(window));
    g_object_unref(certificate);
    g_object_unref(dialog);
    g_object_unref(window);
    hb_sync_free(service->sync);
    g_object_unref(service);
    hb_vault_close(vault);
    GDir *dir = g_dir_open(directory, 0, NULL);
    const char *name;
    while ((name = g_dir_read_name(dir))) {
        g_autofree char *file = g_build_filename(directory, name, NULL);
        g_assert_cmpint(g_unlink(file), ==, 0);
    }
    g_dir_close(dir);
    g_assert_cmpint(g_rmdir(directory), ==, 0);
    g_clear_pointer(&directory, g_free);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    g_test_add_func("/account/server-editor", editor);
    return g_test_run();
}
