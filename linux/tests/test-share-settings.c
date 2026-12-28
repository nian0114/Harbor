/* Production viewer settings/controller with isolated Vault and peer transport. */
#include "../src/hb-share-page.c"
#include <glib/gstdio.h>

struct _HbStore { GObject parent; hb_vault *vault; };
G_DEFINE_TYPE(HbStore, hb_store, G_TYPE_OBJECT)
static void hb_store_init(HbStore *s) { (void)s; }
static void hb_store_class_init(HbStoreClass *c)
{
    g_signal_new("changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
                 NULL, NULL, NULL, G_TYPE_NONE, 2, G_TYPE_STRING, G_TYPE_STRING);
}
hb_vault *hb_store_vault(HbStore *s) { return s->vault; }
static hb_vt *peer_vt;
static guint releases, clipboard_events;
hb_vt *hb_share_peer_ctx_vt(hb_share_peer_ctx *ctx) { (void)ctx; return peer_vt; }
void hb_share_service_release_peer(HbShareService *svc, hb_share_peer_ctx *ctx)
{ (void)svc; (void)ctx; releases++; }
static void event(const hb_vt_event *e, void *data)
{ (void)data; if (e->type == HB_VT_EV_CLIPBOARD) clipboard_events++; }

static void live_settings(void)
{
    HbStore *store = g_object_new(HB_TYPE_STORE, NULL);
    char *dir = g_dir_make_tmp("harbor-viewer-settings-XXXXXX", NULL);
    char *path = g_build_filename(dir, "vault.db", NULL);
    uint8_t key[32] = {0};
    g_assert_cmpint(hb_vault_open(path, key, &store->vault), ==, HB_OK);
    peer_vt = hb_vt_new(24, 80, 100);
    hb_vt_set_event_fn(peer_vt, event, NULL);
    hb_vt_feed(peer_vt, "retained", 8);
    HbSharePage *page = g_object_ref_sink(g_object_new(HB_TYPE_SHARE_PAGE, NULL));
    page->store = store;
    page->ctx = (hb_share_peer_ctx *)peer_vt;
    page->term = hb_terminal_new();
    GtkWidget *terminal = g_object_ref_sink(page->term);
    gtk_box_append(GTK_BOX(page), terminal);
    hb_terminal_set_external_vt(HB_TERMINAL(terminal), peer_vt);
    page->settings_handler = g_signal_connect(store, "changed",
        G_CALLBACK(viewer_settings_changed), page);
    gulong handler = page->settings_handler;
    page->sig_dead = g_signal_connect(terminal, "dead-input", G_CALLBACK(on_dead_input), page);
    gulong dead_handler = page->sig_dead;
    hb_obj *settings = NULL;
    g_assert_cmpint(hb_vault_settings(store->vault, &settings), ==, HB_OK);
    hb_obj_set_str(settings, "theme", "nord");
    hb_obj_set_int(settings, "font_size", 10);
    hb_obj_set_double(settings, "line_height", 1.2);
    hb_obj_set_bool(settings, "osc52", true);
    g_assert_cmpint(hb_vault_put(store->vault, settings), ==, HB_OK);
    g_signal_emit_by_name(store, "changed", "settings", hb_obj_id(settings));
    g_assert_true(gtk_widget_has_css_class(GTK_WIDGET(page), "theme-nord"));
    double cw, ch;
    hb_terminal_cell_size(HB_TERMINAL(terminal), &cw, &ch);
    g_assert_cmpfloat_with_epsilon(ch, 12, .001);
    hb_obj_set_str(settings, "theme", "harbor");
    hb_obj_set_int(settings, "font_size", 20);
    hb_obj_set_double(settings, "line_height", 1.5);
    g_assert_cmpint(hb_vault_put(store->vault, settings), ==, HB_OK);
    g_signal_emit_by_name(store, "changed", "host", "unrelated");
    hb_terminal_cell_size(HB_TERMINAL(terminal), &cw, &ch);
    g_assert_cmpfloat_with_epsilon(ch, 12, .001);
    g_signal_emit_by_name(store, "changed", "settings", hb_obj_id(settings));
    g_assert_true(page->term == terminal);
    g_assert_false(gtk_widget_has_css_class(GTK_WIDGET(page), "theme-nord"));
    g_assert_true(gtk_widget_has_css_class(GTK_WIDGET(page), "theme-harbor"));
    hb_terminal_cell_size(HB_TERMINAL(terminal), &cw, &ch);
    g_assert_cmpfloat_with_epsilon(ch, 30, .001);
    int rows, cols; hb_vt_size(peer_vt, &rows, &cols);
    g_assert_cmpint(rows, ==, 24); g_assert_cmpint(cols, ==, 80);
    hb_cell cell; hb_vt_get_cell(peer_vt, 0, 0, &cell);
    g_assert_cmpuint(cell.chars[0], ==, 'r');
    const char *osc = "\x1b]52;c;aGk=\a";
    hb_vt_feed(peer_vt, osc, strlen(osc));
    g_assert_cmpuint(clipboard_events, ==, 0);
    hb_vt_resize(peer_vt, 25, 80);
    hb_terminal_set_font(HB_TERMINAL(terminal), "Monospace", 13, 1.5);
    fit_term(page);
    int width, height;
    gtk_widget_get_size_request(terminal, &width, &height);
    g_assert_cmpint(height, ==, 516);
    g_object_run_dispose(G_OBJECT(page));
    g_assert_false(g_signal_handler_is_connected(terminal, dead_handler));
    g_assert_false(g_signal_handler_is_connected(store, handler));
    g_signal_emit_by_name(store, "changed", "settings", hb_obj_id(settings));
    g_object_run_dispose(G_OBJECT(page));
    g_assert_cmpuint(releases, ==, 1);
    g_object_unref(page);
    g_signal_emit_by_name(terminal, "dead-input", "ignored");
    g_object_unref(terminal); hb_vt_free(peer_vt);
    hb_obj_free(settings); hb_vault_close(store->vault); g_object_unref(store);
    GDir *entries = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(entries))) {
        char *file = g_build_filename(dir, name, NULL); g_unlink(file); g_free(file);
    }
    g_dir_close(entries); g_rmdir(dir); g_free(path); g_free(dir);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); gtk_init(); hb_core_init();
    g_test_add_func("/viewer/live-settings-and-disposal", live_settings);
    return g_test_run();
}
