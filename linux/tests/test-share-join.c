/* Production GTK form and validation, with an explicitly delayed transport
 * boundary. The separate share lifecycle fixture exercises real WebSockets. */
#include "../src/hb-share-join.c"

static hb_share_join_cb completion;
static gpointer completion_data;
static GCancellable *pending;
static guint starts, opens, releases;
static gboolean inline_error;
static char *sent_link, *sent_code;
static char service_marker, peer_marker;
static GtkWidget *opened_window;

GType hb_window_get_type(void) { return ADW_TYPE_WINDOW; }
HbShareService *hb_share_service_default(void) { return (HbShareService *)&service_marker; }
void hb_share_service_join_guest(HbShareService *service, const char *link,
    const char *code, GCancellable *cancel, hb_share_join_cb cb, gpointer data)
{
    g_assert_true(service == hb_share_service_default());
    g_assert_null(completion);
    starts++;
    g_free(sent_link); sent_link = g_strdup(link);
    g_free(sent_code); sent_code = g_strdup(code);
    if (inline_error) { cb(service, NULL, "fixture inline failure", data); return; }
    completion = cb; completion_data = data;
    pending = g_object_ref(cancel);
}
void hb_share_service_release_peer(HbShareService *service, hb_share_peer_ctx *peer)
{
    g_assert_true(service == hb_share_service_default());
    g_assert_true(peer == (hb_share_peer_ctx *)&peer_marker);
    releases++;
}
const char *hb_share_peer_ctx_title(hb_share_peer_ctx *peer)
{ (void)peer; return "fixture"; }
void hb_share_open_viewer(GtkWidget *window, hb_share_peer_ctx *peer, const char *title)
{
    g_assert_true(peer == (hb_share_peer_ctx *)&peer_marker);
    g_assert_cmpstr(title, ==, "fixture");
    opened_window = window; opens++;
}
static void finish(const char *error)
{
    g_assert_nonnull(completion);
    hb_share_join_cb cb = completion;
    gpointer data = completion_data;
    completion = NULL; completion_data = NULL;
    g_clear_object(&pending);
    cb(hb_share_service_default(), error ? NULL : &peer_marker, error, data);
}

#define WAIT_UNTIL(condition) G_STMT_START { \
    gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND; \
    while (!(condition) && g_get_monotonic_time() < deadline) { \
        g_main_context_iteration(NULL, FALSE); g_usleep(1000); \
    } \
    g_assert_true(condition); \
} G_STMT_END

typedef struct { AdwWindow *window; AdwDialog *dialog; JoinForm *form; char *link; } Fixture;
static gboolean frame(GtkWidget *widget, GdkFrameClock *clock, gpointer data)
{ (void)widget; (void)clock; return ++*(guint *)data < 3; }
static Fixture fixture(void)
{
    Fixture f = {0};
    starts = opens = releases = 0; inline_error = FALSE; opened_window = NULL;
    f.window = ADW_WINDOW(g_object_ref_sink(adw_window_new()));
    gtk_window_set_default_size(GTK_WINDOW(f.window), 700, 600);
    gtk_window_present(GTK_WINDOW(f.window));
    f.dialog = g_object_ref(hb_share_join_present(GTK_WIDGET(f.window)));
    f.form = join_form(f.dialog);
    guint frames = 0;
    gtk_widget_add_tick_callback(GTK_WIDGET(f.dialog), frame, &frames, NULL);
    WAIT_UNTIL(frames == 3);
    g_autofree char *id = g_uuid_string_random();
    uint8_t key[32] = {5};
    hb_share_owner *owner = hb_share_owner_new(id, key, HB_SHARE_VIEW);
    f.link = hb_share_owner_link(owner, "https://relay.example.test");
    hb_share_owner_free(owner);
    gtk_editable_set_text(GTK_EDITABLE(f.form->link), f.link);
    gtk_editable_set_text(GTK_EDITABLE(f.form->code), "482 913");
    return f;
}
static void submit(Fixture *f) { g_signal_emit_by_name(f->form->submit, "clicked"); }
static void dispose(Fixture *f)
{
    if (!f->form->closed) adw_dialog_close(f->dialog);
    g_assert_null(completion);
    gpointer weak = f->dialog;
    g_object_add_weak_pointer(G_OBJECT(f->dialog), &weak);
    gtk_window_destroy(GTK_WINDOW(f->window));
    g_object_unref(f->dialog);
    g_object_unref(f->window);
    WAIT_UNTIL(!weak);
    g_free(f->link);
    g_clear_pointer(&sent_link, g_free); g_clear_pointer(&sent_code, g_free);
}
static void invalid(void)
{
    Fixture f = fixture();
    const char *codes[] = {"", "12345", "1234567", "12a456", N_("１２３４５６")};
    for (guint i=0; i<G_N_ELEMENTS(codes); i++) {
        gtk_editable_set_text(GTK_EDITABLE(f.form->code), codes[i]); submit(&f);
        g_assert_true(gtk_widget_get_visible(f.form->error));
        g_assert_null(f.form->request);
    }
    gtk_editable_set_text(GTK_EDITABLE(f.form->code), "482 913");
    g_autofree char *missing = g_strdup(f.link);
    *strchr(missing, '#') = 0;
    const char *links[] = {"", "https://example.test", "harbor://share/x?s=bad#bad", missing};
    for (guint i=0; i<G_N_ELEMENTS(links); i++) {
        gtk_editable_set_text(GTK_EDITABLE(f.form->link), links[i]); submit(&f);
        g_assert_true(gtk_widget_get_visible(f.form->error));
        g_assert_null(f.form->request);
    }
    g_assert_cmpuint(starts, ==, 0);
    g_assert_false(f.form->closed);
    dispose(&f);
}
static void retry(gconstpointer data)
{
    Fixture f = fixture();
    inline_error = GPOINTER_TO_INT(data);
    g_autofree char *draft = g_strdup_printf("  %s  ", f.link);
    gtk_editable_set_text(GTK_EDITABLE(f.form->link), draft);
    submit(&f);
    if (!inline_error) {
        g_assert_false(gtk_widget_get_sensitive(f.form->submit));
        g_assert_false(gtk_widget_get_sensitive(f.form->link));
        g_assert_false(gtk_widget_get_sensitive(f.form->code));
        submit(&f); /* Programmatic activation also cannot duplicate a request. */
        g_assert_cmpuint(starts, ==, 1);
        finish("fixture network failure");
    }
    g_assert_cmpstr(sent_link, ==, f.link);
    g_assert_cmpstr(sent_code, ==, "482913");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(f.form->link)), ==, draft);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(f.form->code)), ==, "482 913");
    g_assert_true(gtk_widget_get_visible(f.form->error));
    g_assert_true(gtk_widget_get_sensitive(f.form->submit));
    g_assert_false(f.form->closed);
    g_assert_null(f.form->request);
    inline_error = FALSE; submit(&f);
    g_assert_cmpuint(starts, ==, 2);
    g_assert_false(gtk_widget_get_visible(f.form->error));
    finish(NULL);
    g_assert_true(f.form->closed);
    g_assert_cmpuint(opens, ==, 1); g_assert_cmpuint(releases, ==, 0);
    g_assert_true(opened_window == GTK_WIDGET(f.window));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(f.form->link)), ==, "");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(f.form->code)), ==, "");
    dispose(&f);
}
static void canceled(gconstpointer data)
{
    Fixture f = fixture();
    GtkWidget *retained = g_object_ref(f.form->submit);
    submit(&f);
    if (GPOINTER_TO_INT(data)) gtk_window_destroy(GTK_WINDOW(f.window));
    else adw_dialog_close(f.dialog);
    g_assert_true(f.form->closed);
    g_assert_true(g_cancellable_is_cancelled(pending));
    /* Deliberately deliver success despite cancellation, to test the UI guard. */
    finish(NULL);
    g_assert_cmpuint(opens, ==, 0); g_assert_cmpuint(releases, ==, 1);
    dispose(&f);
    g_signal_emit_by_name(retained, "clicked");
    g_assert_cmpuint(starts, ==, 1);
    g_object_unref(retained);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    g_test_add_func("/share-join/invalid-draft", invalid);
    g_test_add_data_func("/share-join/async-failure-retry", GINT_TO_POINTER(FALSE), retry);
    g_test_add_data_func("/share-join/inline-failure-retry", GINT_TO_POINTER(TRUE), retry);
    g_test_add_data_func("/share-join/close-form", GINT_TO_POINTER(FALSE), canceled);
    g_test_add_data_func("/share-join/close-window", GINT_TO_POINTER(TRUE), canceled);
    return g_test_run();
}
