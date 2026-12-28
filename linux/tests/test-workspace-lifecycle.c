#include "../src/hb-workspace.c"
#include <glib/gstdio.h>

int hb_opt_restart = 0;
static GtkApplication *app;
hb_session *__real_hb_session_new_local_vt(const hb_pty_opts *, hb_vt *, int);
hb_session *__wrap_hb_session_new_local_vt(const hb_pty_opts *opts, hb_vt *reuse, int lines)
{
    hb_pty_opts local = *opts;
    local.shell = "/bin/cat";
    return __real_hb_session_new_local_vt(&local, reuse, lines);
}
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 100000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static void nested_close(gconstpointer data)
{
    guint mode = GPOINTER_TO_UINT(data);
    HbWorkspace *ws = HB_WORKSPACE(hb_workspace_new(hb_store_default()));
    GtkWidget *pages[3];
    for (guint i = 0; i < 3; i++) {
        pages[i] = hb_term_page_new_local(hb_store_default());
        if (!i) hb_workspace_seed(ws, pages[i]);
        else hb_workspace_add_pane(ws, pages[i], GTK_ORIENTATION_HORIZONTAL, .5);
    }
    GtkWidget *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), GTK_WIDGET(ws));
    gtk_window_present(GTK_WINDOW(win)); pump();
    guint removed = mode & 1 ? 2 : 1, remaining = removed == 2 ? 1 : 2;
    WsNode *leaf = leaf_of_page(ws, pages[removed]);
    GWeakRef old_paned, old_page;
    g_weak_ref_init(&old_paned, leaf->parent->w);
    g_weak_ref_init(&old_page, pages[removed]);
    if (mode & 2) hb_workspace_toggle_focus_mode(ws);
    g_assert_false(hb_workspace_close_page(ws, pages[removed])); pump();
    g_assert_null(g_weak_ref_get(&old_paned));
    g_assert_null(g_weak_ref_get(&old_page));
    g_assert_cmpuint(hb_workspace_pane_count(ws), ==, 2);
    g_assert_false(hb_workspace_is_focus_mode(ws));
    g_assert_true(ws->root->a->page == pages[0]);
    g_assert_true(ws->root->b->page == pages[remaining]);
    g_assert_true(gtk_paned_get_start_child(GTK_PANED(ws->root->w)) == ws->root->a->w);
    g_assert_true(gtk_paned_get_end_child(GTK_PANED(ws->root->w)) == ws->root->b->w);
    g_weak_ref_set(&old_paned, ws->root->w);
    g_assert_true(hb_workspace_close_page(ws, pages[0])); pump();
    g_assert_null(g_weak_ref_get(&old_paned));
    g_assert_true(ws->root->is_leaf);
    g_assert_true(ws->root->page == pages[remaining]);
    g_assert_true(hb_workspace_focused_page(ws) == pages[remaining]);
    g_assert_true(gtk_widget_get_first_child(ws->root_host) == ws->root->w);
    g_assert_null(gtk_widget_get_next_sibling(ws->root->w));
    GtkWidget *last = hb_workspace_take_last_page(ws);
    g_assert_true(last == pages[remaining]);
    g_assert_null(gtk_widget_get_parent(last));
    g_object_unref(last);
    g_weak_ref_clear(&old_paned); g_weak_ref_clear(&old_page);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    char *dir = g_dir_make_tmp("harbor-workspace-lifecycle-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.WorkspaceLifecycleTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_data_func("/workspace-close/nested-start", GUINT_TO_POINTER(0), nested_close);
    g_test_add_data_func("/workspace-close/nested-end", GUINT_TO_POINTER(1), nested_close);
    g_test_add_data_func("/workspace-close/focused-start", GUINT_TO_POINTER(2), nested_close);
    g_test_add_data_func("/workspace-close/focused-end", GUINT_TO_POINTER(3), nested_close);
    int result = g_test_run();
    g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_unlink(path);
    }
    g_dir_close(files); g_rmdir(dir); g_free(dir);
    return result;
}
