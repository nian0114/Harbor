/* Real menu actions, files and Vault; only the native file chooser is completed
 * by the fixture so cancellation and late portal replies are deterministic. */
#include "../src/hb-snippets-view.c"
#include <glib/gstdio.h>
#include <json-glib/json-glib.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static GTask *chooser;
static GtkWindow *chooser_parent;
static gboolean chooser_save;
static char *last_toast;
static char *fixture_dir;

void __real_hb_toast(GtkWidget *, const char *);
void __wrap_hb_toast(GtkWidget *widget, const char *message)
{
    g_free(last_toast); last_toast = g_strdup(message);
    __real_hb_toast(widget, message);
}
static void choose(GtkFileDialog *dialog, GtkWindow *parent, GCancellable *cancel,
                   GAsyncReadyCallback callback, gpointer data, gboolean save)
{
    g_assert_null(chooser);
    chooser = g_task_new(dialog, cancel, callback, data);
    chooser_parent = parent;
    chooser_save = save;
}
void __wrap_gtk_file_dialog_open(GtkFileDialog *d, GtkWindow *p, GCancellable *c,
                                GAsyncReadyCallback cb, gpointer ud)
{ choose(d, p, c, cb, ud, FALSE); }
void __wrap_gtk_file_dialog_save(GtkFileDialog *d, GtkWindow *p, GCancellable *c,
                                GAsyncReadyCallback cb, gpointer ud)
{ choose(d, p, c, cb, ud, TRUE); }
GFile *__wrap_gtk_file_dialog_open_finish(GtkFileDialog *d, GAsyncResult *r, GError **e)
{ g_assert_true(g_task_is_valid(r, d)); return g_task_propagate_pointer(G_TASK(r), e); }
GFile *__wrap_gtk_file_dialog_save_finish(GtkFileDialog *d, GAsyncResult *r, GError **e)
{ g_assert_true(g_task_is_valid(r, d)); return g_task_propagate_pointer(G_TASK(r), e); }

static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 60000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static hb_vault *vault(void) { return hb_store_vault(hb_store_default()); }
static guint snippets(void)
{
    hb_obj **items = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &items, &n), ==, HB_OK);
    hb_obj_list_free(items, n); return n;
}
static void reset(void)
{
    g_assert_null(chooser);
    hb_obj **items = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &items, &n), ==, HB_OK);
    for (size_t i = 0; i < n; i++)
        g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(items[i])), ==, HB_OK);
    hb_obj_list_free(items, n);
    g_clear_pointer(&last_toast, g_free);
}
static GtkWidget *window(HbSnippetsView **view)
{
    reset();
    *view = HB_SNIPPETS_VIEW(hb_snippets_view_new(hb_store_default()));
    GtkWidget *win = GTK_WIDGET(hb_window_new(app));
    g_object_ref_sink(win);
    hb_window_add_tab(HB_WINDOW(win), "snippet-files", "Snippets", "snippet",
                      GTK_WIDGET(*view), TRUE, FALSE);
    gtk_window_set_default_size(GTK_WINDOW(win), 1250, 800);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static void close_window(GtkWidget *win)
{ gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump(); }
static void start(HbSnippetsView *v, gboolean save)
{
    g_clear_pointer(&last_toast, g_free);
    g_assert_true(gtk_widget_activate_action(GTK_WIDGET(v), save ? "snip.export" : "snip.import", NULL));
    g_assert_nonnull(chooser);
    g_assert_cmpint(chooser_save, ==, save);
}
static void finish_file(const char *path)
{
    GTask *task = chooser; chooser = NULL;
    g_assert_nonnull(task);
    g_task_return_pointer(task, g_file_new_for_path(path), g_object_unref);
    g_object_unref(task); pump();
}
static void finish_error(int code)
{
    GTask *task = chooser; chooser = NULL;
    g_assert_nonnull(task);
    g_task_return_new_error(task, GTK_DIALOG_ERROR, code, "fixture chooser reply");
    g_object_unref(task); pump();
}
static char *fixture(const char *name, const char *contents)
{
    char *path = g_build_filename(fixture_dir, name, NULL);
    g_assert_true(g_file_set_contents(path, contents, -1, NULL));
    return path;
}
static void import_text(HbSnippetsView *v, const char *text)
{
    g_autofree char *path = fixture("import.json", text);
    start(v, FALSE); finish_file(path);
}
static void invalid_input(gconstpointer data)
{
    const char *input = data;
    HbSnippetsView *v; GtkWidget *win = window(&v);
    import_text(v, input);
    g_assert_cmpuint(snippets(), ==, 0);
    g_assert_cmpstr(last_toast, ==, _("JSON 解析失败，请检查格式"));
    close_window(win);
}
static void import_values(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    import_text(v,
        "[{\"title\":\"  Kept  \",\"body\":\"  echo {{value}}\\n\\tend  \",\"scope\":\"group:ops\",\"run\":true,"
          "\"id\":\"must-not-reuse\",\"_fv\":{},\"password\":\"must-not-import\"},"
        "{\"title\":\"Default\",\"body\":\"echo default\"},"
        "{\"title\":\"\",\"body\":\"bad\"},{\"title\":5,\"body\":\"bad\"},"
        "{\"title\":\"bad\",\"body\":false},{\"title\":\"bad\",\"body\":\"\"},"
        "{\"title\":\"bad\",\"body\":\"x\",\"run\":1},"
        "{\"title\":\"bad\",\"body\":\"x\",\"scope\":null},null]");
    g_assert_cmpstr(last_toast, ==, _("已导入 2 条代码片段，跳过 7 条。"));
    hb_obj **items = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &items, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 2);
    for (size_t i = 0; i < n; i++) {
        g_assert_cmpstr(hb_obj_id(items[i]), !=, "must-not-reuse");
        g_assert_null(hb_obj_get_str(items[i], "password"));
        if (!g_strcmp0(hb_obj_get_str(items[i], "title"), "  Kept  ")) {
            g_assert_cmpstr(hb_obj_get_str(items[i], "body"), ==, "  echo {{value}}\n\tend  ");
            g_assert_cmpstr(hb_obj_get_str(items[i], "scope"), ==, "group:ops");
            g_assert_true(hb_obj_get_bool(items[i], "run", false));
        } else {
            g_assert_cmpstr(hb_obj_get_str(items[i], "title"), ==, "Default");
            g_assert_cmpstr(hb_obj_get_str(items[i], "scope"), ==, "global");
            g_assert_false(hb_obj_get_bool(items[i], "run", true));
        }
    }
    hb_obj_list_free(items, n);
    import_text(v, "{\"title\":\"Single object\",\"body\":\"printf single\"}");
    g_assert_cmpuint(snippets(), ==, 3);
    g_assert_cmpstr(last_toast, ==, _("已导入 1 条代码片段，跳过 0 条。"));
    close_window(win);
}
static void invalid_rows(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    const char *inputs[] = {"[]", "[null,5,false,[]]", "{\"title\":\"  \\t\\n\",\"body\":\"x\"}", "42"};
    for (guint i = 0; i < G_N_ELEMENTS(inputs); i++) {
        import_text(v, inputs[i]);
        g_assert_cmpuint(snippets(), ==, 0);
        g_assert_cmpstr(last_toast, ==, i == 3 ? _("导入格式无效") : _("未识别到有效条目"));
    }
    close_window(win);
}
static void persistence_failure(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    sqlite3 *db = NULL;
    g_autofree char *dbpath = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(dbpath, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_snippet BEFORE INSERT ON objects "
        "WHEN json_extract(new.data,'$.title')='Blocked' BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    import_text(v, "[null,{\"title\":\"Saved\",\"body\":\"one\"},"
                   "{\"title\":\"Blocked\",\"body\":\"two\"},{\"title\":\"Not reached\",\"body\":\"three\"}]");
    g_assert_cmpuint(snippets(), ==, 1);
    g_assert_cmpstr(last_toast, ==, _("导入未完成：已写入 1 条，跳过 1 条。保存到保险库失败。"));
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_snippet", NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db);
    import_text(v, "{\"title\":\"Blocked\",\"body\":\"two\"}");
    g_assert_cmpuint(snippets(), ==, 2);
    g_assert_cmpstr(last_toast, ==, _("已导入 1 条代码片段，跳过 0 条。"));
    close_window(win);
}
static void chooser_contract(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    for (int save = 0; save < 2; save++) {
        start(v, save);
        g_assert_true(chooser_parent == GTK_WINDOW(win));
        GtkFileDialog *d = g_task_get_source_object(chooser);
        GListModel *filters = gtk_file_dialog_get_filters(d);
        g_assert_nonnull(filters);
        g_assert_cmpuint(g_list_model_get_n_items(filters), >, 0);
        if (save) g_assert_cmpstr(gtk_file_dialog_get_initial_name(d), ==, "harbor-snippets.json");
        finish_error(GTK_DIALOG_ERROR_DISMISSED);
        g_assert_null(last_toast);
        start(v, save); finish_error(GTK_DIALOG_ERROR_FAILED);
        g_assert_cmpstr(last_toast, ==, _("打开文件选择器失败，请重试。"));
    }
    g_assert_cmpuint(snippets(), ==, 0);
    close_window(win);
}
static void file_errors(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    g_autofree char *missing = g_build_filename(fixture_dir, "no-such-file", NULL);
    start(v, FALSE); finish_file(missing);
    g_assert_cmpstr(last_toast, ==, _("读取文件失败"));
    start(v, TRUE); finish_file(fixture_dir);
    g_assert_cmpstr(last_toast, ==, _("导出失败"));
    g_assert_cmpuint(snippets(), ==, 0);
    close_window(win);
}
static void late_reply(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    for (int save = 0; save < 2; save++) {
        HbSnippetsView *v; GtkWidget *win = window(&v);
        g_autofree char *path = fixture("late.json", "[{\"title\":\"Late\",\"body\":\"never\"}]");
        start(v, save);
        if (mode == 0) close_window(win);
        else if (mode == 1) hb_window_close_tab(HB_WINDOW(win), "snippet-files");
        else hb_snippets_view_show_hist(v, TRUE);
        pump(); finish_file(path);
        g_assert_cmpuint(snippets(), ==, 0);
        g_assert_null(last_toast);
        g_autofree char *contents = NULL;
        g_assert_true(g_file_get_contents(path, &contents, NULL, NULL));
        g_assert_cmpstr(contents, ==, "[{\"title\":\"Late\",\"body\":\"never\"}]");
        if (mode != 0) close_window(win);
    }
}
static void export_snapshot(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    import_text(v, "{\"title\":\"Snapshot\",\"body\":\"  echo {{x}}\\n\\tend  \",\"run\":true,\"scope\":\"host:missing\"}");
    start(v, TRUE);
    g_autofree char *path = g_build_filename(fixture_dir, "export.json", NULL);
    hb_obj **items = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(vault(), "snippet", &items, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 1);
    hb_obj_set_str(items[0], "title", "Changed while choosing");
    g_assert_cmpint(hb_vault_put(vault(), items[0]), ==, HB_OK);
    hb_obj_list_free(items, n);
    finish_file(path);
    g_assert_cmpstr(last_toast, ==, _("代码片段已导出"));
    g_autoptr(JsonParser) parser = json_parser_new();
    g_assert_true(json_parser_load_from_file(parser, path, NULL));
    JsonArray *array = json_node_get_array(json_parser_get_root(parser));
    g_assert_cmpuint(json_array_get_length(array), ==, 1);
    JsonObject *item = json_array_get_object_element(array, 0);
    g_assert_cmpstr(json_object_get_string_member(item, "title"), ==, "Snapshot");
    g_assert_cmpstr(json_object_get_string_member(item, "body"), ==, "  echo {{x}}\n\tend  ");
    g_assert_cmpstr(json_object_get_string_member(item, "scope"), ==, "host:missing");
    g_assert_true(json_object_get_boolean_member(item, "run"));
    g_assert_false(json_object_has_member(item, "_fv"));
    start(v, FALSE); finish_file(path); /* Linux/Mac core JSON round trip makes a new ID. */
    g_assert_cmpuint(snippets(), ==, 2);
    close_window(win);
}
static GtkWidget *find_button(GtkWidget *widget, const char *text)
{
    if (GTK_IS_BUTTON(widget) && !g_strcmp0(gtk_button_get_label(GTK_BUTTON(widget)), text))
        return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_button(c, text);
        if (found) return found;
    }
    return NULL;
}
static void text_dialog_closed_controls(void)
{
    HbSnippetsView *v; GtkWidget *win = window(&v);
    hb_dialog_text(GTK_WIDGET(v), _("导入警告"), "Plain <file> & warning");
    pump();
    AdwDialog *dialog = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dialog);
    GtkWidget *close = g_object_ref(find_button(GTK_WIDGET(dialog), _("关闭")));
    g_signal_emit_by_name(close, "clicked"); pump();
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_signal_emit_by_name(close, "clicked"); pump();
    close_window(win);
    g_signal_emit_by_name(close, "clicked"); pump();
    g_object_unref(close);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-snippet-files-XXXXXX", NULL);
    fixture_dir = dir;
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.SnippetFilesTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_data_func("/snippet-files/invalid-json", "{broken", invalid_input);
    g_test_add_data_func("/snippet-files/trailing-json", "[{}] trailing", invalid_input);
    g_test_add_func("/snippet-files/import-values", import_values);
    g_test_add_func("/snippet-files/invalid-rows", invalid_rows);
    g_test_add_func("/snippet-files/persistence-failure", persistence_failure);
    g_test_add_func("/snippet-files/chooser-contract", chooser_contract);
    g_test_add_func("/snippet-files/file-errors", file_errors);
    g_test_add_data_func("/snippet-files/closed-window", GINT_TO_POINTER(0), late_reply);
    g_test_add_data_func("/snippet-files/closed-page", GINT_TO_POINTER(1), late_reply);
    g_test_add_data_func("/snippet-files/hidden-page", GINT_TO_POINTER(2), late_reply);
    g_test_add_func("/snippet-files/export-snapshot", export_snapshot);
    g_test_add_func("/snippet-files/text-dialog-closed-controls", text_dialog_closed_controls);
    int result = g_test_run();
    g_assert_null(chooser);
    g_free(last_toast); g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir); return result;
}
