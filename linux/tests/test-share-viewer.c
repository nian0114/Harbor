/* Real GTK viewer and terminal with a controlled peer event source. The share
 * engine and real WebSocket handoff have separate protocol/lifecycle fixtures. */
#include "../src/hb-share-page.c"
#include <glib/gstdio.h>

struct _HbStore { GObject parent; hb_vault *vault; };
G_DEFINE_TYPE(HbStore, hb_store, G_TYPE_OBJECT)
static HbStore *store;
static void hb_store_init(HbStore *s) { (void)s; }
static void hb_store_class_init(HbStoreClass *c)
{
    g_signal_new("changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 2, G_TYPE_STRING, G_TYPE_STRING);
}
HbStore *hb_store_default(void) { return store; }
hb_vault *hb_store_vault(HbStore *s) { return s->vault; }

struct _HbShareService { GObject parent; };
G_DEFINE_TYPE(HbShareService, hb_share_service, G_TYPE_OBJECT)
static HbShareService *service;
static void hb_share_service_init(HbShareService *s) { (void)s; }
static void hb_share_service_class_init(HbShareServiceClass *c)
{
    g_signal_new("peer-event", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 2, G_TYPE_POINTER, G_TYPE_POINTER);
    g_signal_new("peer-ended", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 2, G_TYPE_POINTER, G_TYPE_STRING);
}
HbShareService *hb_share_service_default(void) { return service; }
struct hb_share_peer_ctx { hb_vt *vt; int permission; guint releases; };
hb_vt *hb_share_peer_ctx_vt(hb_share_peer_ctx *p) { return p->vt; }
int hb_share_peer_ctx_perm(hb_share_peer_ctx *p) { return p->permission; }
const char *hb_share_peer_ctx_title(hb_share_peer_ctx *p) { (void)p; return "fixture"; }
void hb_share_service_release_peer(HbShareService *s, hb_share_peer_ctx *p)
{ g_assert_true(s == service); p->releases++; }
GType hb_window_get_type(void) { return GTK_TYPE_WINDOW; }
void hb_window_close_tab(HbWindow *w, const char *id) { (void)w; (void)id; }

static GString *sent;
static void output(const char *bytes, size_t len, void *data)
{ (void)data; g_string_append_len(sent, bytes, len); }
static void type_key(HbSharePage *page)
{
    g_autoptr(GListModel) controllers = gtk_widget_observe_controllers(page->term);
    gboolean handled = FALSE;
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        g_autoptr(GObject) controller = g_list_model_get_item(controllers, i);
        if (GTK_IS_EVENT_CONTROLLER_KEY(controller))
            g_signal_emit_by_name(controller, "key-pressed", GDK_KEY_a, 0, 0, &handled);
    }
    g_assert_true(handled);
}
static void emit(hb_share_peer_ctx *peer, hb_share_ev_type type)
{
    hb_share_event event = { .type = type };
    g_signal_emit_by_name(service, "peer-event", peer, &event);
}
static void waiting(HbSharePage *page)
{
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->title_lbl)), ==, _("正在连接共享会话…"));
    g_assert_true(gtk_widget_get_visible(page->connecting));
    g_assert_true(gtk_spinner_get_spinning(GTK_SPINNER(page->connecting)));
    g_assert_false(gtk_widget_get_visible(page->perm_lbl));
    g_assert_false(hb_terminal_external_writable(HB_TERMINAL(page->term)));
    g_assert_false(gtk_widget_get_visible(page->overlay_end));
}
static void viewer(gconstpointer data)
{
    gboolean end_before_snapshot = GPOINTER_TO_INT(data);
    g_autofree char *dir = g_dir_make_tmp("harbor-viewer-state-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(dir, "vault.db", NULL);
    uint8_t key[32] = {0};
    store = g_object_new(HB_TYPE_STORE, NULL);
    g_assert_cmpint(hb_vault_open(path, key, &store->vault), ==, HB_OK);
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    hb_share_peer_ctx peer = { .vt = hb_vt_new(24, 80, 20), .permission = HB_SHARE_COLLAB };
    sent = g_string_new(NULL);
    hb_vt_set_output_fn(peer.vt, output, NULL);
    HbSharePage *page = HB_SHARE_PAGE(g_object_ref_sink(hb_share_page_new(&peer)));
    waiting(page);
    type_key(page);
    g_assert_cmpuint(sent->len, ==, 0);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->notice)), ==, _("正在连接共享会话…"));
    emit(&peer, HB_SH_EV_RESIZE);
    emit(&peer, HB_SH_EV_PERM);
    emit(&peer, HB_SH_EV_PAKE_OK);
    waiting(page);
    hb_share_peer_ctx unrelated = {0};
    emit(&unrelated, HB_SH_EV_SNAPSHOT);
    waiting(page);

    if (!end_before_snapshot) {
        hb_vt_feed(peer.vt, "retained frame", 14);
        emit(&peer, HB_SH_EV_SNAPSHOT);
        g_autofree char *watching = g_strdup_printf(_("正在观看 %s"), "fixture");
        g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->title_lbl)), ==, watching);
        g_assert_false(gtk_widget_get_visible(page->connecting));
        g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(page->connecting)));
        g_assert_true(gtk_widget_get_visible(page->perm_lbl));
        g_assert_false(gtk_widget_get_visible(page->notice));
        g_assert_true(hb_terminal_external_writable(HB_TERMINAL(page->term)));
        type_key(page);
        g_assert_cmpstr(sent->str, ==, "a");
        peer.permission = HB_SHARE_VIEW;
        emit(&peer, HB_SH_EV_PERM);
        type_key(page);
        g_assert_cmpstr(sent->str, ==, "a");
        g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->notice)), ==, _("只读模式，输入未生效"));
        peer.permission = HB_SHARE_COLLAB;
        emit(&peer, HB_SH_EV_PERM);
        g_assert_true(hb_terminal_external_writable(HB_TERMINAL(page->term)));
    }
    g_signal_emit_by_name(service, "peer-ended", &peer, "owner_gone");
    g_assert_true(gtk_widget_get_visible(page->overlay_end));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->end_reason)), ==, _("所有者已离线"));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->title_lbl)), ==, _("共享已结束"));
    g_assert_false(gtk_widget_get_visible(page->connecting));
    g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(page->connecting)));
    g_assert_false(hb_terminal_external_writable(HB_TERMINAL(page->term)));
    emit(&peer, HB_SH_EV_SNAPSHOT);
    emit(&peer, HB_SH_EV_PERM);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page->title_lbl)), ==, _("共享已结束"));
    type_key(page);
    g_assert_cmpstr(sent->str, ==, end_before_snapshot ? "" : "a");
    if (!end_before_snapshot) {
        g_autofree char *screen = hb_share_page_screen(GTK_WIDGET(page));
        g_assert_nonnull(strstr(screen, "retained frame"));
    }
    g_object_unref(page);
    g_assert_cmpuint(peer.releases, ==, 1);
    emit(&peer, HB_SH_EV_SNAPSHOT); /* signals no longer own the destroyed page */
    hb_vt_free(peer.vt);
    g_string_free(sent, TRUE);
    hb_vault_close(store->vault);
    g_object_unref(store); g_object_unref(service);
    GDir *entries = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(entries))) {
        g_autofree char *file = g_build_filename(dir, name, NULL); g_unlink(file);
    }
    g_dir_close(entries); g_rmdir(dir);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); gtk_init(); hb_core_init();
    g_test_add_data_func("/share-viewer/snapshot-permission-end", GINT_TO_POINTER(FALSE), viewer);
    g_test_add_data_func("/share-viewer/end-before-snapshot", GINT_TO_POINTER(TRUE), viewer);
    return g_test_run();
}
