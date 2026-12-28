/* Real History widgets, Vault rows and synchronous change notifications. */
#include "../src/hb-snippets-view.c"
#include <glib/gstdio.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static char *last_toast;
void __real_hb_toast(GtkWidget *, const char *);
void __wrap_hb_toast(GtkWidget *widget, const char *text)
{
    g_free(last_toast); last_toast = g_strdup(text);
    __real_hb_toast(widget, text);
}
static hb_vault *vault(void) { return hb_store_vault(hb_store_default()); }
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 60000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static hb_obj *host(const char *name)
{
    hb_obj *h = hb_obj_new("host");
    hb_obj_set_str(h, "name", name);
    hb_obj_set_str(h, "proto", "ssh");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    return h;
}
static void add(const char *id, const char *command)
{ g_assert_cmpint(hb_vault_history_add(vault(), id, command), ==, HB_OK); }
static GtkWidget *window(HbSnippetsView **view)
{
    *view = HB_SNIPPETS_VIEW(hb_snippets_view_new(hb_store_default()));
    GtkWidget *win = GTK_WIDGET(hb_window_new(app));
    g_object_ref_sink(win);
    hb_window_add_tab(HB_WINDOW(win), "history", "History", "terminal",
                      GTK_WIDGET(*view), TRUE, FALSE);
    gtk_window_set_default_size(GTK_WINDOW(win), 1250, 800);
    gtk_window_present(GTK_WINDOW(win));
    hb_snippets_view_show_hist(*view, TRUE); pump();
    return win;
}
static void close_window(GtkWidget *win)
{ gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump(); }
static GtkWidget *row(HbSnippetsView *v, const char *command)
{
    for (GtkWidget *r = gtk_widget_get_first_child(v->h_list); r; r = gtk_widget_get_next_sibling(r)) {
        if (!gtk_widget_has_css_class(r, "hb-table-row")) continue;
        GtkWidget *label = gtk_widget_get_first_child(r);
        if (!g_strcmp0(gtk_label_get_text(GTK_LABEL(label)), command)) return r;
    }
    return NULL;
}
static guint rows(HbSnippetsView *v)
{
    guint n = 0;
    for (GtkWidget *r = gtk_widget_get_first_child(v->h_list); r; r = gtk_widget_get_next_sibling(r))
        n += gtk_widget_has_css_class(r, "hb-table-row");
    return n;
}
static guint host_index(HbSnippetsView *v, const char *id)
{
    for (guint i = 0; i < v->h_hosts->len; i++)
        if (!g_strcmp0(g_ptr_array_index(v->h_hosts, i), id)) return i;
    return GTK_INVALID_LIST_POSITION;
}
static void select_host(HbSnippetsView *v, const char *id)
{
    guint index = host_index(v, id);
    g_assert_cmpuint(index, !=, GTK_INVALID_LIST_POSITION);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(v->h_host_sel), index); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, id);
}
static const char *host_option(HbSnippetsView *v, const char *id)
{
    guint index = host_index(v, id);
    g_assert_cmpuint(index, !=, GTK_INVALID_LIST_POSITION);
    return gtk_string_list_get_string(
        GTK_STRING_LIST(gtk_drop_down_get_model(GTK_DROP_DOWN(v->h_host_sel))), index);
}
static void host_names(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    hb_obj *a = host("Alpha <prod> & commands"), *b = host("Beta fixture");
    add(hb_obj_id(a), "alpha command one");
    add(hb_obj_id(b), "beta command");
    add(hb_obj_id(a), "alpha command two");
    add(NULL, "local command");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    g_assert_cmpuint(rows(v), ==, 4);
    const char *commands[] = {"alpha command one", "alpha command two", "beta command", "local command"};
    const char *labels[] = {"Alpha <prod> & commands", "Alpha <prod> & commands", "Beta fixture", _("本地")};
    for (guint i = 0; i < G_N_ELEMENTS(commands); i++) {
        GtkWidget *r = row(v, commands[i]); g_assert_nonnull(r);
        GtkWidget *label = gtk_widget_get_next_sibling(gtk_widget_get_first_child(r));
        g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(label)), ==, labels[i]);
    }
    g_assert_cmpstr(host_option(v, hb_obj_id(a)), ==, labels[0]);
    g_assert_cmpstr(host_option(v, hb_obj_id(b)), ==, labels[2]);
    g_assert_cmpuint(v->h_hosts->len, ==, 4);
    select_host(v, hb_obj_id(a));
    g_assert_cmpuint(rows(v), ==, 2);
    close_window(win); hb_obj_free(a); hb_obj_free(b);
}
static void local_selection(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    hb_obj *h = host("Remote fixture");
    add(hb_obj_id(h), "remote command"); add(NULL, "local command");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    select_host(v, "");
    g_assert_cmpuint(rows(v), ==, 1);
    hb_snippets_view_show_hist(v, FALSE);
    hb_snippets_view_show_hist(v, TRUE); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, "");
    g_assert_cmpuint(rows(v), ==, 1);
    add(hb_obj_id(h), "another remote command"); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, "");
    g_assert_cmpuint(rows(v), ==, 1);
    close_window(win); hb_obj_free(h);
}
static void host_updates(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    hb_obj *h = host("Before rename");
    add(hb_obj_id(h), "kept command");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    select_host(v, hb_obj_id(h));
    hb_obj_set_str(h, "name", "After rename");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, hb_obj_id(h));
    g_assert_cmpstr(host_option(v, hb_obj_id(h)), ==, "After rename");
    GtkWidget *r = row(v, "kept command"); g_assert_nonnull(r);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(gtk_widget_get_next_sibling(
        gtk_widget_get_first_child(r)))), ==, "After rename");
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(h)), ==, HB_OK); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, hb_obj_id(h));
    g_assert_cmpstr(host_option(v, hb_obj_id(h)), ==, hb_obj_id(h));
    g_assert_cmpuint(rows(v), ==, 1);
    add("host-not-synced-on-this-device", "other command"); pump();
    g_assert_cmpuint(host_index(v, "host-not-synced-on-this-device"), !=, GTK_INVALID_LIST_POSITION);
    g_assert_cmpstr(hist_host_filter(v), ==, hb_obj_id(h));
    g_assert_cmpuint(rows(v), ==, 1);
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK); pump();
    g_assert_cmpstr(hist_host_filter(v), ==, hb_obj_id(h)); /* no silent broadening */
    g_assert_cmpuint(rows(v), ==, 0);
    close_window(win); hb_obj_free(h);
}
static void search_state(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    hb_obj *h = host("Search fixture");
    add(hb_obj_id(h), "find first"); add(NULL, "unrelated");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GtkWidget *search = v->h_search, *filter = v->h_host_sel;
    gtk_editable_set_text(GTK_EDITABLE(search), "find");
    g_signal_emit_by_name(search, "search-changed");
    g_assert_true(gtk_widget_grab_focus(search));
    gtk_editable_select_region(GTK_EDITABLE(search), 1, 3); pump();
    GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(win));
    add(hb_obj_id(h), "find second"); pump();
    g_assert_true(v->h_search == search && v->h_host_sel == filter);
    g_assert_true(gtk_root_get_focus(GTK_ROOT(win)) == focus);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(search)), ==, "find");
    int a, b;
    g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(search), &a, &b));
    g_assert_cmpint(a, ==, 1); g_assert_cmpint(b, ==, 3);
    g_assert_cmpuint(rows(v), ==, 2);
    hb_obj_set_str(h, "name", "Search renamed");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK); pump();
    g_assert_true(gtk_root_get_focus(GTK_ROOT(win)) == focus);
    g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(search), &a, &b));
    g_assert_cmpint(a, ==, 1); g_assert_cmpint(b, ==, 3);
    close_window(win); hb_obj_free(h);
}
static GtkWidget *find_button(GtkWidget *widget, const char *text)
{
    g_assert_true(GTK_IS_WIDGET(widget));
    if (GTK_IS_BUTTON(widget) &&
        (!g_strcmp0(gtk_button_get_label(GTK_BUTTON(widget)), text) ||
         !g_strcmp0(gtk_widget_get_tooltip_text(widget), text))) return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_button(c, text);
        if (found) return found;
    }
    return NULL;
}
static void click(GtkWidget *button)
{ g_assert_nonnull(button); g_signal_emit_by_name(button, "clicked"); pump(); }
static gboolean history_setting(void)
{
    hb_obj *settings = NULL;
    g_assert_cmpint(hb_vault_settings(vault(), &settings), ==, HB_OK);
    gboolean enabled = hb_obj_get_bool(settings, "history_enabled", true);
    hb_obj_free(settings); return enabled;
}
static void set_history_setting(gboolean enabled)
{
    hb_obj *settings = NULL;
    g_assert_cmpint(hb_vault_settings(vault(), &settings), ==, HB_OK);
    hb_obj_set_bool(settings, "history_enabled", enabled);
    g_assert_cmpint(hb_vault_put(vault(), settings), ==, HB_OK);
    hb_obj_free(settings);
}
static bool count_entry(const hb_history_entry *entry, void *data)
{ (void)entry; (*(guint *)data)++; return true; }
static guint history_count(void)
{
    guint count = 0;
    g_assert_cmpint(hb_vault_history_foreach(vault(), NULL, NULL, count_entry, &count), ==, HB_OK);
    return count;
}
static AdwDialog *clear_dialog(GtkWidget *win, HbSnippetsView *v)
{
    click(find_button(GTK_WIDGET(v), _("清空历史")));
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    g_assert_cmpstr(adw_dialog_get_title(dlg), ==, _("清空命令历史"));
    return dlg;
}
static void retired_rows(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    add(NULL, "kept command");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GtkWidget *r = row(v, "kept command");
    GtkWidget *del = g_object_ref(find_button(r, _("删除")));
    GtkWidget *convert = g_object_ref(find_button(r, _("存为代码片段")));
    add(NULL, "new command"); pump(); /* rebuild removes the old row */
    click(del);
    g_assert_nonnull(row(v, "kept command"));
    click(convert);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_object_unref(del); g_object_unref(convert); close_window(win);
}
static void closed_controls(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    set_history_setting(TRUE); add(NULL, "kept after close");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GtkWidget *r = row(v, "kept after close");
    GtkWidget *del = g_object_ref(find_button(r, _("删除")));
    GtkWidget *convert = g_object_ref(find_button(r, _("存为代码片段")));
    GtkWidget *sw = g_object_ref(v->hist_sw);
    close_window(win);
    click(del); click(convert);
    gtk_switch_set_active(GTK_SWITCH(sw), FALSE); pump();
    g_assert_cmpuint(history_count(), ==, 1);
    g_assert_true(history_setting());
    g_object_unref(del); g_object_unref(convert); g_object_unref(sw);
}
static void clear_history(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    add(NULL, "local clear fixture"); add("remote-source", "remote clear fixture");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = clear_dialog(win, v);
    click(find_button(GTK_WIDGET(dlg), _("取消")));
    g_assert_cmpuint(history_count(), ==, 2);
    dlg = clear_dialog(win, v);
    click(find_button(GTK_WIDGET(dlg), _("清空")));
    g_assert_cmpuint(history_count(), ==, 0);
    g_assert_cmpuint(rows(v), ==, 0);
    close_window(win);
}
static void clear_detached_page(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    add(NULL, "kept after page closes");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = g_object_ref(clear_dialog(win, v));
    hb_window_close_tab(HB_WINDOW(win), "history"); pump();
    click(find_button(GTK_WIDGET(dlg), _("清空")));
    g_assert_cmpuint(history_count(), ==, 1);
    g_object_unref(dlg); close_window(win);
}
static void closed_confirmation_controls(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    add(NULL, "kept after confirmation closes");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    AdwDialog *dlg = g_object_ref(clear_dialog(win, v));
    GtkWidget *accept = g_object_ref(find_button(GTK_WIDGET(dlg), _("清空")));
    GtkWidget *cancel = g_object_ref(find_button(GTK_WIDGET(dlg), _("取消")));
    click(cancel);
    click(accept); click(cancel); /* retained dialog must also be inert */
    g_assert_cmpuint(history_count(), ==, 1);
    g_object_unref(dlg);
    click(accept); click(cancel); /* closures cannot outlive the dialog */
    g_assert_cmpuint(history_count(), ==, 1);
    g_object_unref(accept); g_object_unref(cancel); close_window(win);
}
typedef struct {
    guint calls;
    gboolean accepted;
    GtkWidget *destroy_on_reply;
} ConfirmationReply;
static void confirmed(gboolean accepted, gpointer ud)
{
    ConfirmationReply *reply = ud;
    reply->calls++;
    reply->accepted = accepted;
    if (reply->destroy_on_reply) gtk_window_destroy(GTK_WINDOW(reply->destroy_on_reply));
}
static void confirmation_lifecycle(void)
{
    for (int mode = 0; mode < 4; mode++) {
        HbSnippetsView *v; GtkWidget *win = window(&v);
        ConfirmationReply reply = {0};
        AdwDialog *dlg = hb_dialog_confirm(GTK_WIDGET(v), "Confirmation fixture", "Text",
                                          _("清空"), TRUE, confirmed, &reply);
        pump();
        GtkWidget *accept = g_object_ref(find_button(GTK_WIDGET(dlg), _("清空")));
        if (mode == 0 || mode == 3) {
            if (mode == 3) g_object_ref(dlg);
            close_window(win); win = NULL;
            if (mode == 3) {
                click(accept); /* retained, unrooted dialog cannot accept */
                g_assert_cmpuint(reply.calls, ==, 0);
                g_object_unref(dlg);
            }
        } else if (mode == 1) {
            adw_dialog_force_close(dlg); pump();
        } else {
            reply.destroy_on_reply = win;
            click(accept); /* callback may destroy the window and dialog */
        }
        g_assert_cmpuint(reply.calls, ==, 1);
        g_assert_cmpint(reply.accepted, ==, mode == 2);
        click(accept);
        g_assert_cmpuint(reply.calls, ==, 1);
        g_object_unref(accept);
        if (win) close_window(win);
    }
}
static void write_failures(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    set_history_setting(TRUE); add(NULL, "retry fixture");
    HbSnippetsView *v; GtkWidget *win = window(&v);
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_history BEFORE DELETE ON history BEGIN SELECT RAISE(ABORT,'denied'); END;"
        "CREATE TRIGGER deny_settings BEFORE UPDATE ON objects WHEN old.id='settings' BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    click(find_button(row(v, "retry fixture"), _("删除")));
    g_assert_cmpuint(history_count(), ==, 1);
    g_assert_cmpstr(last_toast, ==, _("删除命令历史失败，请重试。"));
    AdwDialog *dlg = clear_dialog(win, v);
    click(find_button(GTK_WIDGET(dlg), _("清空")));
    g_assert_cmpuint(history_count(), ==, 1);
    g_assert_cmpstr(last_toast, ==, _("清空命令历史失败，请重试。"));
    gtk_switch_set_active(GTK_SWITCH(v->hist_sw), FALSE); pump();
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(v->hist_sw)));
    g_assert_true(history_setting());
    g_assert_cmpstr(last_toast, ==, _("保存历史记录设置失败，请重试。"));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_history; DROP TRIGGER deny_settings",
                               NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db);
    gtk_switch_set_active(GTK_SWITCH(v->hist_sw), FALSE); pump();
    g_assert_false(history_setting());
    set_history_setting(TRUE); pump();
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(v->hist_sw)));
    click(find_button(row(v, "retry fixture"), _("删除")));
    g_assert_cmpuint(history_count(), ==, 0);
    close_window(win);
}
typedef struct { char *text; gboolean done; } ClipboardRead;
static void clipboard_ready(GObject *source, GAsyncResult *result, gpointer ud)
{
    ClipboardRead *read = ud;
    GError *error = NULL;
    read->text = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(source), result, &error);
    g_assert_no_error(error);
    read->done = TRUE;
}
static void assert_clipboard(GdkClipboard *clipboard, const char *expected)
{
    ClipboardRead read = {0};
    gdk_clipboard_read_text_async(clipboard, NULL, clipboard_ready, &read);
    gint64 deadline = g_get_monotonic_time() + 2000000;
    while (!read.done && g_get_monotonic_time() < deadline) pump();
    g_assert_true(read.done);
    g_assert_cmpstr(read.text, ==, expected);
    g_free(read.text);
}
static void copy_command(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    const char *command = "printf '  {{value}}  '\n\t# exact clipboard";
    add(NULL, command);
    HbSnippetsView *v; GtkWidget *win = window(&v);
    GdkClipboard *clipboard = gtk_widget_get_clipboard(win);
    GtkWidget *copy = g_object_ref(find_button(row(v, command), _("复制")));
    click(copy);
    assert_clipboard(clipboard, command);
    gdk_clipboard_set_text(clipboard, "clipboard must survive");
    hb_snippets_view_show_hist(v, FALSE);
    click(copy); /* hidden history does not steal the clipboard */
    assert_clipboard(clipboard, "clipboard must survive");
    hb_snippets_view_show_hist(v, TRUE); /* retires the old button */
    click(copy);
    assert_clipboard(clipboard, "clipboard must survive");
    close_window(win); click(copy);
    assert_clipboard(clipboard, "clipboard must survive");
    g_object_unref(copy);
}
static void convert_to_snippet(void)
{
    g_assert_cmpint(hb_vault_history_clear(vault()), ==, HB_OK);
    const char *command = "printf '{{value}}'\\n\t# fixture";
    add(NULL, command);
    HbSnippetsView *v; GtkWidget *win = window(&v);
    click(find_button(row(v, command), _("存为代码片段")));
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    EditCtx *edit = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
    g_assert_nonnull(edit);
    g_autofree char *body = tv_text(GTK_TEXT_VIEW(edit->body_tv));
    g_assert_cmpstr(body, ==, command);
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(edit->run_sw)));
    gtk_editable_set_text(GTK_EDITABLE(edit->title_e), "History conversion fixture");
    click(edit->save_button);
    hb_obj **snippets = NULL; size_t count = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &snippets, &count), ==, HB_OK);
    guint found = 0;
    for (size_t i = 0; i < count; i++) {
        if (!g_strcmp0(hb_obj_get_str(snippets[i], "title"), "History conversion fixture")) {
            g_assert_cmpstr(hb_obj_get_str(snippets[i], "body"), ==, command);
            g_assert_false(hb_obj_get_bool(snippets[i], "run", true));
            found++;
        }
    }
    g_assert_cmpuint(found, ==, 1); hb_obj_list_free(snippets, count);
    g_assert_cmpuint(history_count(), ==, 1);
    close_window(win);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-history-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.HistoryTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_func("/history/host-names", host_names);
    g_test_add_func("/history/local-selection", local_selection);
    g_test_add_func("/history/host-updates", host_updates);
    g_test_add_func("/history/search-state", search_state);
    g_test_add_func("/history/retired-rows", retired_rows);
    g_test_add_func("/history/closed-controls", closed_controls);
    g_test_add_func("/history/clear-history", clear_history);
    g_test_add_func("/history/clear-detached-page", clear_detached_page);
    g_test_add_func("/history/closed-confirmation-controls", closed_confirmation_controls);
    g_test_add_func("/history/confirmation-lifecycle", confirmation_lifecycle);
    g_test_add_func("/history/write-failures", write_failures);
    g_test_add_func("/history/copy-command", copy_command);
    g_test_add_func("/history/convert-to-snippet", convert_to_snippet);
    int result = g_test_run();
    g_free(last_toast);
    g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir);
    return result;
}
