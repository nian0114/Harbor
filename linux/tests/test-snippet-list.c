/* Real Vault change notifications and Snippets list/search widgets. */
#include "../src/hb-snippets-view.c"
#include <glib/gstdio.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static AdwToast *undo_toast;
static char *last_message;
void __real_adw_toast_overlay_add_toast(AdwToastOverlay *, AdwToast *);
void __wrap_adw_toast_overlay_add_toast(AdwToastOverlay *overlay, AdwToast *toast)
{
    if (adw_toast_get_button_label(toast)) g_set_object(&undo_toast, toast);
    __real_adw_toast_overlay_add_toast(overlay, toast);
}
void __real_hb_toast(GtkWidget *, const char *);
void __wrap_hb_toast(GtkWidget *widget, const char *message)
{
    g_free(last_message); last_message = g_strdup(message);
    __real_hb_toast(widget, message);
}
static hb_vault *vault(void) { return hb_store_vault(hb_store_default()); }
static void pump(void)
{
    gint64 deadline = g_get_monotonic_time() + 60000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < deadline);
}
static void reset(void)
{
    g_clear_object(&undo_toast);
    g_clear_pointer(&last_message, g_free);
    hb_obj **items = NULL; size_t count = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &items, &count), ==, HB_OK);
    for (size_t i = 0; i < count; i++)
        g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(items[i])), ==, HB_OK);
    hb_obj_list_free(items, count);
}
static hb_obj *host(const char *name)
{
    hb_obj *h = hb_obj_new("host");
    hb_obj_set_str(h, "name", name);
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    return h;
}
static hb_obj *snippet(const char *title, const char *body, const char *scope)
{
    hb_obj *s = hb_obj_new("snippet");
    hb_obj_set_str(s, "title", title);
    hb_obj_set_str(s, "body", body);
    if (scope) hb_obj_set_str(s, "scope", scope);
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    return s;
}
static GtkWidget *window(HbSnippetsView **v)
{
    *v = HB_SNIPPETS_VIEW(hb_snippets_view_new(hb_store_default()));
    GtkWidget *win = GTK_WIDGET(hb_window_new(app));
    g_object_ref_sink(win);
    hb_window_add_tab(HB_WINDOW(win), "snippet-list", "Snippets", "snippet",
                      GTK_WIDGET(*v), TRUE, FALSE);
    gtk_window_set_default_size(GTK_WINDOW(win), 1000, 800);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static void close_window(GtkWidget *win)
{ gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump(); }
static GtkWidget *card(HbSnippetsView *v, hb_obj *s)
{
    for (GtkWidget *c = gtk_widget_get_first_child(v->list); c; c = gtk_widget_get_next_sibling(c))
        if (!g_strcmp0(g_object_get_data(G_OBJECT(c), "sid"), hb_obj_id(s))) return c;
    return NULL;
}
static GtkWidget *find_class(GtkWidget *widget, const char *cls)
{
    if (gtk_widget_has_css_class(widget, cls)) return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_class(c, cls);
        if (found) return found;
    }
    return NULL;
}
static void assert_scope(HbSnippetsView *v, hb_obj *s, const char *text)
{
    GtkWidget *c = card(v, s); g_assert_nonnull(c);
    GtkWidget *tag = find_class(c, "hb-tag"); g_assert_nonnull(tag);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(tag)), ==, text);
}
static guint cards(HbSnippetsView *v)
{
    guint n = 0;
    for (GtkWidget *c = gtk_widget_get_first_child(v->list); c; c = gtk_widget_get_next_sibling(c))
        n += gtk_widget_has_css_class(c, "snip-card");
    return n;
}
static void query(HbSnippetsView *v, const char *text)
{
    gtk_editable_set_text(GTK_EDITABLE(v->search), text);
    g_signal_emit_by_name(v->search, "search-changed"); pump();
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(v->search)), ==, text);
}
static void labels(void)
{
    reset();
    hb_obj *h = host("Production <db> & tools");
    g_autofree char *scope = g_strconcat("host:", hb_obj_id(h), NULL);
    hb_obj *a = snippet("Host fixture", "echo host", scope);
    hb_obj *b = snippet("Group fixture", "echo group", "group:prod");
    hb_obj *c = snippet("Global fixture", "echo global", "global");
    hb_obj *d = snippet("Default fixture", "echo default", NULL);
    hb_obj *e = snippet("Missing fixture", "echo missing", "host:missing-id");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    assert_scope(v, a, _("主机: Production <db> & tools"));
    assert_scope(v, b, _("分组: prod"));
    assert_scope(v, c, _("全局"));
    assert_scope(v, d, _("全局"));
    assert_scope(v, e, _("主机: missing-id"));
    close_window(win);
    hb_obj_free(a); hb_obj_free(b); hb_obj_free(c); hb_obj_free(d); hb_obj_free(e); hb_obj_free(h);
}
static void visible_search(void)
{
    reset();
    hb_obj *h = host(N_("Production 数据库"));
    g_autofree char *scope = g_strconcat("host:", hb_obj_id(h), NULL);
    hb_obj *a = snippet("Restart service", "sudo systemctl restart {{unit}}", scope);
    hb_obj *b = snippet("Prune", "docker system prune", "group:Ops");
    hb_obj *c = snippet("Inspect", "uname -a", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    const char *host_queries[] = {"production", N_("数据库"), _("主机:"), "restart", "{{unit}}", scope,
                                  " \tPRODUCTION\n ", "\xe3\x80\x80PRODUCTION\xc2\xa0"};
    for (guint i = 0; i < G_N_ELEMENTS(host_queries); i++) {
        query(v, host_queries[i]); g_assert_cmpuint(cards(v), ==, 1); g_assert_nonnull(card(v, a));
    }
    const char *group_queries[] = {_("分组:"), "ops", "group:Ops", "docker"};
    for (guint i = 0; i < G_N_ELEMENTS(group_queries); i++) {
        query(v, group_queries[i]); g_assert_cmpuint(cards(v), ==, 1); g_assert_nonnull(card(v, b));
    }
    query(v, _("全局")); g_assert_cmpuint(cards(v), ==, 1); g_assert_nonnull(card(v, c));
    query(v, " \t\n\xe3\x80\x80"); g_assert_cmpuint(cards(v), ==, 3);
    query(v, "no match"); g_assert_cmpuint(cards(v), ==, 0);
    query(v, ""); g_assert_cmpuint(cards(v), ==, 3);
    close_window(win); hb_obj_free(a); hb_obj_free(b); hb_obj_free(c); hb_obj_free(h);
}
static void host_updates(void)
{
    reset();
    hb_obj *h = host("Before rename");
    g_autofree char *scope = g_strconcat("host:", hb_obj_id(h), NULL);
    hb_obj *s = snippet("Updates", "echo updates", scope);
    HbSnippetsView *v; GtkWidget *win = window(&v);
    hb_obj_set_str(h, "name", "After rename");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK); pump();
    assert_scope(v, s, _("主机: After rename"));
    g_autofree char *missing = g_strdup_printf(_("主机: %s"), hb_obj_id(h));
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(h)), ==, HB_OK); pump();
    assert_scope(v, s, missing);
    g_assert_cmpint(hb_vault_undelete(vault(), hb_obj_id(h)), ==, HB_OK); pump();
    assert_scope(v, s, _("主机: After rename"));
    hb_snippets_view_show_hist(v, TRUE);
    hb_obj_set_str(h, "name", "Hidden update");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    hb_snippets_view_show_hist(v, FALSE); pump();
    assert_scope(v, s, _("主机: Hidden update"));
    hb_obj_set_str(h, "name", "");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK); pump();
    assert_scope(v, s, missing);
    close_window(win); hb_obj_free(s); hb_obj_free(h);
}
static void search_state(void)
{
    reset();
    hb_obj *h = host("Needle host");
    g_autofree char *scope = g_strconcat("host:", hb_obj_id(h), NULL);
    hb_obj *s = snippet("Search fixture", "echo original", scope);
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GtkWidget *search = v->search;
    const char *text = " Needle ";
    query(v, text);
    g_assert_true(gtk_widget_grab_focus(search));
    gtk_editable_select_region(GTK_EDITABLE(search), 2, 5); pump();
    GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(win));
    for (int step = 0; step < 4; step++) {
        if (step < 2) {
            hb_obj_set_str(h, "name", step == 0 ? "Other host" : "Needle renamed");
            g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
        } else {
            hb_obj_set_str(s, "scope", "global");
            hb_obj_set_str(s, "body", step == 2 ? "echo needle" : "echo other");
            g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
        }
        pump();
        g_assert_true(search == v->search);
        g_assert_true(gtk_root_get_focus(GTK_ROOT(win)) == focus);
        g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(search)), ==, text);
        int a, b;
        g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(search), &a, &b));
        g_assert_cmpint(a, ==, 2); g_assert_cmpint(b, ==, 5);
        g_assert_cmpuint(cards(v), ==, step == 0 || step == 3 ? 0 : 1);
    }
    close_window(win); hb_obj_free(s); hb_obj_free(h);
}
static GtkWidget *find_button(GtkWidget *widget, const char *label)
{
    g_assert_true(GTK_IS_WIDGET(widget));
    if (GTK_IS_BUTTON(widget) &&
        (!g_strcmp0(gtk_button_get_label(GTK_BUTTON(widget)), label) ||
         !g_strcmp0(gtk_widget_get_tooltip_text(widget), label))) return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_button(c, label);
        if (found) return found;
    }
    return NULL;
}
static void click(GtkWidget *button)
{ g_assert_nonnull(button); g_signal_emit_by_name(button, "clicked"); pump(); }
static hb_obj *stored(hb_obj *s)
{
    hb_obj *o = NULL;
    g_assert_cmpint(hb_vault_get(vault(), hb_obj_id(s), &o), ==, HB_OK);
    return o;
}
static void assert_deleted(hb_obj *s, gboolean deleted)
{
    hb_obj *o = stored(s);
    g_assert_cmpint(hb_obj_tombstone(o), ==, deleted);
    hb_obj_free(o);
}
static AdwDialog *delete_dialog(HbSnippetsView *v, GtkWidget *win, hb_obj *s)
{
    click(find_button(card(v, s), _("删除")));
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    g_assert_cmpstr(adw_dialog_get_title(dlg), ==, _("删除代码片段"));
    GtkWidget *button = find_button(GTK_WIDGET(dlg), _("删除"));
    g_assert_true(gtk_widget_has_css_class(button, "danger"));
    return dlg;
}
static void confirm_delete(HbSnippetsView *v, GtkWidget *win, hb_obj *s)
{
    AdwDialog *dlg = delete_dialog(v, win, s);
    click(find_button(GTK_WIDGET(dlg), _("删除")));
}
static void deletion_roundtrip(void)
{
    reset();
    hb_obj *s = snippet("Prod <db> & \"ops\"", "  echo {{value}}\\n\tend  ", "group:ops");
    hb_obj_set_bool(s, "run", true);
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = delete_dialog(v, win, s);
    GtkWidget *label = find_class(GTK_WIDGET(dlg), "hb-modal-msg");
    g_assert_nonnull(label);
    g_autofree char *prompt = g_strdup_printf(_("确定删除 %s？删除后 9 秒内可撤销。"),
                                             hb_obj_get_str(s, "title"));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(label)), ==, prompt);
    click(find_button(GTK_WIDGET(dlg), _("取消")));
    assert_deleted(s, FALSE); g_assert_null(undo_toast);
    confirm_delete(v, win, s);
    assert_deleted(s, TRUE); g_assert_cmpuint(cards(v), ==, 0);
    g_assert_nonnull(undo_toast);
    g_assert_cmpuint(adw_toast_get_timeout(undo_toast), ==, 9);
    click(find_button(win, _("撤销")));
    assert_deleted(s, FALSE); g_assert_cmpuint(cards(v), ==, 1);
    hb_obj *restored = stored(s);
    g_assert_cmpstr(hb_obj_get_str(restored, "body"), ==, hb_obj_get_str(s, "body"));
    g_assert_cmpstr(hb_obj_get_str(restored, "scope"), ==, "group:ops");
    g_assert_true(hb_obj_get_bool(restored, "run", false));
    hb_obj_free(restored);
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    g_signal_emit_by_name(undo_toast, "button-clicked"); pump();
    assert_deleted(s, TRUE); /* an old toast cannot undo the next deletion */
    close_window(win); hb_obj_free(s);
}
static void retired_controls(void)
{
    reset();
    hb_obj *s = snippet("Retired", "echo retired", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GtkWidget *edit = g_object_ref(find_button(card(v, s), _("编辑")));
    GtkWidget *del = g_object_ref(find_button(card(v, s), _("删除")));
    hb_obj *other = snippet("Refresh", "echo refresh", "global"); pump();
    click(edit); click(del);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    assert_deleted(s, FALSE);
    close_window(win);
    click(edit); click(del);
    assert_deleted(s, FALSE);
    g_object_unref(edit); g_object_unref(del);
    hb_obj_free(s); hb_obj_free(other);
}
static void pending_delete(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    reset();
    hb_obj *s = snippet("Pending", "echo pending", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = g_object_ref(delete_dialog(v, win, s));
    if (mode == 0) hb_window_close_tab(HB_WINDOW(win), "snippet-list");
    else hb_snippets_view_show_hist(v, TRUE);
    pump(); click(find_button(GTK_WIDGET(dlg), _("删除")));
    assert_deleted(s, FALSE); g_assert_null(undo_toast);
    g_object_unref(dlg); close_window(win); hb_obj_free(s);
}
static void replace_type(hb_obj *s)
{
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    char *sql = sqlite3_mprintf("UPDATE objects SET type='host' WHERE id=%Q", hb_obj_id(s));
    g_assert_cmpint(sqlite3_exec(db, sql, NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_free(sql); sqlite3_close(db);
}
static void stale_delete(gconstpointer data)
{
    gboolean wrong_type = GPOINTER_TO_INT(data);
    reset();
    hb_obj *s = snippet("Changed object", "echo original", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = delete_dialog(v, win, s);
    if (wrong_type) {
        replace_type(s);
    } else g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    hb_obj *before = stored(s);
    g_autofree char *revision = hb_obj_to_json(before);
    hb_obj_free(before);
    click(find_button(GTK_WIDGET(dlg), _("删除")));
    hb_obj *after = stored(s);
    g_autofree char *after_revision = hb_obj_to_json(after);
    g_assert_cmpstr(after_revision, ==, revision);
    g_assert_cmpint(hb_obj_tombstone(after), ==, !wrong_type);
    hb_obj_free(after);
    g_assert_null(undo_toast);
    g_assert_cmpstr(last_message, ==, _("删除失败，数据未更改"));
    close_window(win); hb_obj_free(s);
}
static void undo_after_navigation(void)
{
    reset();
    hb_obj *s = snippet("Navigate", "echo navigate", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    confirm_delete(v, win, s);
    g_assert_nonnull(undo_toast);
    hb_window_close_tab(HB_WINDOW(win), "snippet-list"); pump();
    click(find_button(win, _("撤销")));
    assert_deleted(s, FALSE);
    close_window(win); hb_obj_free(s);
}
static void changed_undo(gconstpointer data)
{
    gboolean wrong_type = GPOINTER_TO_INT(data);
    reset();
    hb_obj *s = snippet("Old undo", "echo old", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    confirm_delete(v, win, s);
    g_assert_nonnull(undo_toast);
    if (wrong_type) {
        replace_type(s);
    } else {
        g_assert_cmpint(hb_vault_undelete(vault(), hb_obj_id(s)), ==, HB_OK);
    }
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    click(find_button(win, _("撤销")));
    assert_deleted(s, TRUE);
    g_assert_cmpstr(last_message, ==, _("撤销失败，数据未恢复"));
    close_window(win); hb_obj_free(s);
}
static void delete_failures(void)
{
    reset();
    hb_obj *s = snippet("Write failure", "echo retry", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_delete BEFORE UPDATE ON objects "
        "WHEN old.type='snippet' BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    confirm_delete(v, win, s);
    assert_deleted(s, FALSE); g_assert_nonnull(card(v, s));
    g_assert_null(undo_toast);
    g_assert_cmpstr(last_message, ==, _("删除失败，数据未更改"));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_delete", NULL, NULL, NULL), ==, SQLITE_OK);
    confirm_delete(v, win, s); assert_deleted(s, TRUE);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_undo BEFORE UPDATE ON objects "
        "WHEN old.type='snippet' BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    click(find_button(win, _("撤销")));
    assert_deleted(s, TRUE);
    g_assert_cmpstr(last_message, ==, _("撤销失败，数据未恢复"));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_undo", NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db); close_window(win); hb_obj_free(s);
}
static void expired_undo(void)
{
    reset();
    hb_obj *s = snippet("Expired", "echo expired", "global");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    confirm_delete(v, win, s); g_assert_nonnull(undo_toast);
    /* A paused/queued native toast must not extend the deletion capability. */
    adw_toast_set_timeout(undo_toast, 0);
    gint64 deadline = g_get_monotonic_time() + 9200000;
    while (g_get_monotonic_time() < deadline) pump();
    g_signal_emit_by_name(undo_toast, "button-clicked"); pump();
    assert_deleted(s, TRUE);
    close_window(win); hb_obj_free(s);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-snippet-list-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.SnippetListTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_func("/snippet-list/scope-labels", labels);
    g_test_add_func("/snippet-list/visible-search", visible_search);
    g_test_add_func("/snippet-list/host-updates", host_updates);
    g_test_add_func("/snippet-list/search-state", search_state);
    g_test_add_func("/snippet-list/delete-roundtrip", deletion_roundtrip);
    g_test_add_func("/snippet-list/retired-controls", retired_controls);
    g_test_add_data_func("/snippet-list/delete-closed-page", GINT_TO_POINTER(0), pending_delete);
    g_test_add_data_func("/snippet-list/delete-hidden-page", GINT_TO_POINTER(1), pending_delete);
    g_test_add_data_func("/snippet-list/delete-already-deleted", GINT_TO_POINTER(0), stale_delete);
    g_test_add_data_func("/snippet-list/delete-wrong-type", GINT_TO_POINTER(1), stale_delete);
    g_test_add_func("/snippet-list/undo-after-navigation", undo_after_navigation);
    g_test_add_data_func("/snippet-list/undo-changed-revision", GINT_TO_POINTER(0), changed_undo);
    g_test_add_data_func("/snippet-list/undo-wrong-type", GINT_TO_POINTER(1), changed_undo);
    g_test_add_func("/snippet-list/delete-write-failures", delete_failures);
    g_test_add_func("/snippet-list/expired-undo", expired_undo);
    int result = g_test_run();
    g_clear_object(&undo_toast); g_clear_pointer(&last_message, g_free);
    g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir);
    return result;
}
