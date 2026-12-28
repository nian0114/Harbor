/* Real window, workspace and PTYs. Sharing state and dialog delivery are
 * controlled; the SSH worker is replaced by a PTY to exercise retry lifetimes. */
#include "hb-window.h"
#include "hb-term-page.h"
#include "hb-ssh-page.h"
#include <harbor/ssh.h>
#include "hb-session-page.h"
#include "hb-workspace.h"
#include "hb-share.h"
#include "hb-watch-ui.h"
#include "hb-store.h"
#include <glib/gstdio.h>
#include <glib/gi18n.h>

int hb_opt_restart = 0;
static hb_session *shared_session;
static gboolean starting;
static GtkWidget *opened_page;
static hb_session *opened_session;
static guint opened_count, watch_opened;
static gboolean reject_ssh;
static guint ssh_starts;
hb_session *__wrap_hb_session_new_ssh(const hb_ssh_opts *opts, int rows, int cols, int scrollback)
{
    ssh_starts++;
    if (reject_ssh) return NULL;
    hb_pty_opts local = {.rows=rows, .cols=cols};
    return hb_session_new_local_vt(&local, opts->reuse_vt, scrollback);
}

static HbWatchUiOps watch_ops;
void __wrap_hb_watch_ui_open(const HbWatchUiOps *ops)
{
    g_assert_nonnull(ops->page);
    g_assert_true(ops->session(ops->session_ud) == hb_terminal_get_session(
        hb_session_page_terminal(HB_SESSION_PAGE(ops->page))));
    watch_ops = *ops;
    watch_opened++;
}

const char *__wrap_hb_share_service_share_for_session(HbShareService *s, hb_session *session)
{
    (void)s;
    return session && session == shared_session ? "fixture" : NULL;
}
gboolean __wrap_hb_share_service_starting(HbShareService *s, const char *id)
{ (void)s; (void)id; return starting; }
void __wrap_hb_share_dialog_present(GtkWidget *page, hb_session *session,
                                    const char *title, const char *host)
{
    g_assert_nonnull(title);
    g_assert_cmpstr(host, ==, "localhost");
    opened_page = page;
    opened_session = session;
    opened_count++;
}
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 250000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static GskRenderNode *snapshot_node(GtkWidget *widget)
{
    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot,
        gtk_widget_get_width(widget), gtk_widget_get_height(widget));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_object_unref(paintable);
    return node;
}
static void capture(GtkWidget *widget, const char *name)
{
    const char *dir = g_getenv("HARBOR_TEST_SCREENSHOTS");
    if (!dir) return;
    pump();
    g_assert_cmpint(g_mkdir_with_parents(dir, 0700), ==, 0);
    GskRenderNode *node = snapshot_node(widget);
    g_assert_nonnull(node);
    GskRenderer *renderer = gtk_native_get_renderer(gtk_widget_get_native(widget));
    GdkTexture *texture = gsk_renderer_render_texture(renderer, node, NULL);
    char *path = g_build_filename(dir, name, NULL);
    g_assert_true(gdk_texture_save_to_png(texture, path));
    g_free(path); g_object_unref(texture); gsk_render_node_unref(node);
}
static GtkWidget *find_class(GtkWidget *root, const char *css)
{
    if (gtk_widget_has_css_class(root, css)) return root;
    for (GtkWidget *w = gtk_widget_get_first_child(root); w; w = gtk_widget_get_next_sibling(w)) {
        GtkWidget *found = find_class(w, css);
        if (found) return found;
    }
    return NULL;
}
static void set_shared(hb_session *session, gboolean is_starting)
{
    shared_session = session; starting = is_starting;
    g_signal_emit_by_name(hb_share_service_default(), "share-changed", "fixture");
}
static void activate(GtkWidget *page, GtkWidget *button)
{
    guint previous = opened_count;
    g_assert_true(gtk_widget_is_sensitive(button));
    gtk_widget_grab_focus(GTK_WIDGET(hb_session_page_terminal(HB_SESSION_PAGE(page))));
    GtkWidget *container = gtk_widget_get_parent(button);
    for (guint i = 0; i < 8 && !gtk_widget_has_focus(button); i++)
        g_assert_true(gtk_widget_child_focus(container, GTK_DIR_TAB_FORWARD));
    g_assert_true(gtk_widget_has_focus(button));
    g_signal_emit_by_name(button, "clicked");
    g_assert_cmpuint(opened_count, ==, previous + 1);
    g_assert_true(opened_page == page);
    g_assert_true(opened_session == hb_terminal_get_session(
        hb_session_page_terminal(HB_SESSION_PAGE(page))));
}
static void activate_watch(GtkWidget *page, GtkWidget *button, gboolean enabled)
{
    guint before = watch_opened;
    gtk_widget_grab_focus(GTK_WIDGET(hb_session_page_terminal(HB_SESSION_PAGE(page))));
    GtkWidget *container = gtk_widget_get_parent(button);
    for (guint i = 0; i < 8 && !gtk_widget_has_focus(button); i++)
        g_assert_true(gtk_widget_child_focus(container, GTK_DIR_TAB_FORWARD));
    g_assert_true(gtk_widget_has_focus(button));
    g_signal_emit_by_name(button, "clicked");
    g_assert_cmpuint(watch_opened, ==, before + 1);
    g_assert_true(watch_ops.page == page);
    g_assert_cmpint(watch_ops.on, ==, enabled);
    g_assert_cmpint(gtk_widget_has_css_class(button, "watch-on"), ==, enabled);
}
static void watch_rendered(GtkWidget *button, gboolean rendered)
{
    pump();
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gtk_widget_snapshot_child(gtk_widget_get_parent(button), button, snapshot);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    if (rendered) { g_assert_nonnull(node); gsk_render_node_unref(node); }
    else g_assert_null(node);
}
static void ssh_watch_entry(void)
{
    GtkApplication *app = gtk_application_new("dev.harbor.WatchEntryTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    /* Missing Vault host prevents a network worker; this exercises the real
     * SSH onboarding page and its page-owned monitor without live credentials. */
    hb_obj *host = hb_obj_new("host");
    g_autofree char *long_name = g_strnfill(800, 'W');
    g_autofree char *long_address = g_strnfill(800, 'a');
    hb_obj_set_str(host, "name", long_name);
    hb_obj_set_str(host, "address", long_address);
    GtkWidget *page = hb_ssh_page_new(hb_store_default(), host);
    hb_window_add_tab(win, "ssh-fixture", "SSH fixture", "server", page, TRUE, FALSE);
    hb_ssh_page_attach_tab(HB_SSH_PAGE(page), GTK_WIDGET(win), "ssh-fixture");
    gtk_window_present(GTK_WINDOW(win)); pump();
    g_assert_cmpint(gtk_widget_get_width(GTK_WIDGET(win)), <=, 1400);
    GtkWidget *name = find_class(page, "connect-name");
    GtkWidget *address = find_class(page, "connect-sub");
    g_assert_true(pango_layout_is_ellipsized(gtk_label_get_layout(GTK_LABEL(name))));
    g_assert_true(pango_layout_is_ellipsized(gtk_label_get_layout(GTK_LABEL(address))));
    g_assert_cmpstr(gtk_widget_get_tooltip_text(name), ==, long_name);
    g_autofree char *sub = g_strdup_printf("SSH %s:22", long_address);
    g_assert_cmpstr(gtk_widget_get_tooltip_text(address), ==, sub);
    g_signal_emit_by_name(hb_session_page_terminal(HB_SESSION_PAGE(page)),
                          "title-changed", long_name);
    pump();
    g_assert_cmpint(gtk_widget_get_width(GTK_WIDGET(win)), <=, 1400);
    GtkWidget *watch = hb_session_page_watch_button(HB_SESSION_PAGE(page));
    g_assert_nonnull(watch);
    g_assert_true(gtk_widget_has_css_class(gtk_widget_get_parent(watch), "hb-tab-actions"));
    g_assert_null(find_class(page, "hb-watch-action"));
    activate_watch(page, watch, TRUE);
    g_assert_true(watch_ops.is_ssh);
    g_assert_cmpstr(watch_ops.host_id, ==, hb_obj_id(host));
    GtkWidget *icon = gtk_button_get_child(GTK_BUTTON(watch));
    watch_ops.apply(watch_ops.apply_ud, FALSE, watch_ops.signals);
    g_assert_true(gtk_button_get_child(GTK_BUTTON(watch)) == icon);
    g_assert_true(gtk_widget_has_focus(watch));
    activate_watch(page, watch, FALSE);
    g_assert_cmpstr(gtk_widget_get_tooltip_text(watch), ==, _("监控 关"));
    /* A held button cannot reopen its removed SSH page. */
    g_object_ref(watch);
    hb_window_close_tab(win, "ssh-fixture"); pump();
    guint before = watch_opened;
    g_signal_emit_by_name(watch, "clicked");
    g_assert_cmpuint(watch_opened, ==, before);
    g_object_unref(watch);
    hb_obj_free(host);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); g_object_unref(app);
}
static void ssh_retry_lifetime(void)
{
    GtkApplication *app = gtk_application_new("dev.harbor.SshRetryTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    HbStore *store = hb_store_default();
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "address", "fixture.invalid");
    hb_obj_set_str(host, "auth", "ask");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), host), ==, HB_OK);
    guint before = ssh_starts;
    GtkWidget *page = hb_ssh_page_new(store, host);
    hb_window_add_tab(win, "retry", "Retry", "terminal", page, TRUE, TRUE);
    hb_ssh_page_attach_tab(HB_SSH_PAGE(page), GTK_WIDGET(win), "retry");
    gtk_window_present(GTK_WINDOW(win)); pump();
    HbTerminal *terminal = hb_session_page_terminal(HB_SESSION_PAGE(page));
    GtkWidget *onboarding = find_class(page, "connect-wrap");
    g_assert_nonnull(onboarding);
    g_assert_cmpuint(ssh_starts, ==, before + 1);
    g_assert_nonnull(hb_terminal_get_session(terminal));
    /* Re-reading the Vault can fail after the old worker was released. */
    g_assert_cmpint(hb_vault_delete(hb_store_vault(store), hb_obj_id(host)), ==, HB_OK);
    g_signal_emit_by_name(onboarding, "start-over");
    g_assert_null(hb_ssh_page_session(HB_SSH_PAGE(page)));
    g_assert_null(hb_terminal_get_session(terminal));
    pump(); /* the old event source must not poll a freed session */
    g_assert_cmpuint(ssh_starts, ==, before + 1);
    g_assert_cmpint(hb_vault_undelete(hb_store_vault(store), hb_obj_id(host)), ==, HB_OK);
    g_signal_emit_by_name(onboarding, "start-over"); pump();
    g_assert_nonnull(hb_ssh_page_session(HB_SSH_PAGE(page)));
    g_assert_true(hb_terminal_get_session(terminal) == hb_ssh_page_session(HB_SSH_PAGE(page)));
    reject_ssh = TRUE;
    g_signal_emit_by_name(onboarding, "start-over");
    g_assert_null(hb_ssh_page_session(HB_SSH_PAGE(page)));
    g_assert_null(hb_terminal_get_session(terminal));
    pump();
    reject_ssh = FALSE;
    g_signal_emit_by_name(onboarding, "start-over"); pump();
    g_assert_nonnull(hb_ssh_page_session(HB_SSH_PAGE(page)));
    g_assert_true(hb_terminal_get_session(terminal) == hb_ssh_page_session(HB_SSH_PAGE(page)));
    g_assert_cmpuint(ssh_starts, ==, before + 4);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); g_object_unref(app);
    hb_obj_free(host);
}
static void entries(void)
{
    GtkApplication *app = gtk_application_new("dev.harbor.ShareEntryTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    hb_window_add_tab(win, "vault", "Vault", "grid", gtk_box_new(GTK_ORIENTATION_VERTICAL, 0),
                      FALSE, FALSE);
    GtkWidget *first = NULL;
    hb_window_open_local(win, &first);
    char *id = g_strdup(hb_window_active_tab_id(win));
    GtkWidget *button = hb_session_page_share_button(HB_SESSION_PAGE(first));
    GtkWidget *actions = gtk_widget_get_parent(button);
    GtkWidget *watch = hb_session_page_watch_button(HB_SESSION_PAGE(first));
    g_assert_nonnull(watch);
    g_assert_true(gtk_widget_get_parent(watch) == actions);
    g_assert_null(find_class(first, "hb-watch-action"));
    GtkWidget *tab = gtk_widget_get_parent(actions);
    GtkWidget *dot = find_class(tab, "hb-tab-dot");
    GtkWidget *status = find_class(hb_session_page_status_widget(HB_SESSION_PAGE(first)),
                                  "hb-share-status");
    g_assert_true(gtk_widget_has_css_class(actions, "hb-tab-actions"));
    g_assert_null(find_class(first, "hb-share-action")); /* no toolbar duplicate */
    gtk_window_present(GTK_WINDOW(win)); pump();
    gtk_widget_grab_focus(GTK_WIDGET(hb_session_page_terminal(HB_SESSION_PAGE(first))));
    pump();
    g_assert_cmpint(gtk_widget_get_width(actions), >, 0);
    GskRenderNode *node = snapshot_node(actions);
    g_assert_null(node); /* CSS hides the action until hover or keyboard focus. */
    watch_rendered(watch, FALSE);
    capture(GTK_WIDGET(win), "tab-hidden.png");
    gtk_widget_set_state_flags(tab, GTK_STATE_FLAG_PRELIGHT, FALSE);
    pump();
    node = snapshot_node(actions);
    g_assert_nonnull(node);
    gsk_render_node_unref(node);
    watch_rendered(watch, TRUE);
    capture(GTK_WIDGET(win), "tab-hover.png");
    gtk_widget_unset_state_flags(tab, GTK_STATE_FLAG_PRELIGHT);
    activate(first, button);
    pump();
    node = snapshot_node(actions);
    g_assert_nonnull(node);
    gsk_render_node_unref(node);
    capture(GTK_WIDGET(win), "tab-focused.png");
    activate_watch(first, watch, FALSE);
    watch_rendered(watch, TRUE);
    GtkWidget *watch_icon = gtk_button_get_child(GTK_BUTTON(watch));
    watch_ops.apply(watch_ops.apply_ud, TRUE, watch_ops.signals);
    g_assert_true(gtk_widget_has_css_class(watch, "watch-on"));
    g_assert_true(gtk_button_get_child(GTK_BUTTON(watch)) == watch_icon);
    g_assert_true(gtk_widget_has_focus(watch));
    g_assert_cmpstr(gtk_widget_get_tooltip_text(watch), ==, _("监控 开"));
    g_assert_false(gtk_widget_get_visible(status));
    hb_session *session = hb_term_page_session(HB_TERM_PAGE(first));
    set_shared(session, TRUE);
    g_assert_false(gtk_widget_has_css_class(button, "share-on"));
    g_assert_false(gtk_widget_get_visible(status));
    set_shared(session, FALSE);
    g_assert_true(gtk_widget_has_css_class(button, "share-on"));
    g_assert_true(gtk_widget_get_visible(status));
    capture(GTK_WIDGET(win), "tab-sharing.png");
    g_assert_false(gtk_widget_get_visible(dot));
    hb_window_switch_tab(win, "vault"); pump();
    g_assert_false(gtk_widget_is_visible(button));
    g_assert_false(gtk_widget_is_visible(watch));
    g_assert_true(gtk_widget_get_visible(dot));
    g_assert_true(gtk_widget_has_css_class(dot, "share"));
    hb_window_switch_tab(win, id); pump();
    g_assert_false(gtk_widget_get_visible(dot));

    hb_window_split_active(win, GTK_ORIENTATION_HORIZONTAL); pump();
    GtkWidget *workspace = hb_window_active_page(win);
    g_assert_true(HB_IS_WORKSPACE(workspace));
    g_assert_false(gtk_widget_get_visible(actions));
    g_assert_null(gtk_widget_get_first_child(actions));
    g_assert_true(gtk_widget_has_css_class(gtk_widget_get_parent(button), "pane-head"));
    GtkWidget *second = hb_workspace_focused_page(HB_WORKSPACE(workspace));
    g_assert_true(second != first);
    GtkWidget *second_button = hb_session_page_share_button(HB_SESSION_PAGE(second));
    GtkWidget *second_watch = hb_session_page_watch_button(HB_SESSION_PAGE(second));
    g_assert_true(gtk_widget_has_css_class(gtk_widget_get_parent(watch), "pane-head"));
    gtk_widget_grab_focus(GTK_WIDGET(hb_session_page_terminal(HB_SESSION_PAGE(second))));
    watch_rendered(watch, FALSE);
    GtkWidget *pane = gtk_widget_get_parent(gtk_widget_get_parent(watch));
    gtk_widget_set_state_flags(pane, GTK_STATE_FLAG_PRELIGHT, FALSE);
    watch_rendered(watch, TRUE);
    watch_rendered(second_watch, FALSE);
    gtk_widget_unset_state_flags(pane, GTK_STATE_FLAG_PRELIGHT);
    activate_watch(first, watch, TRUE);
    watch_rendered(watch, TRUE);
    activate_watch(second, second_watch, FALSE);
    activate(first, button);
    pump();
    GtkWidget *bar = hb_session_page_status_widget(HB_SESSION_PAGE(first));
    g_assert_true(gtk_widget_get_root(bar) == GTK_ROOT(win));
    g_assert_true(gtk_widget_get_mapped(bar));
    g_assert_cmpint(gtk_widget_get_height(bar), >, 0);
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(bar, workspace, &bounds));
    g_test_message("workspace footer y=%g height=%g available=%d",
        bounds.origin.y, bounds.size.height, gtk_widget_get_height(workspace));
    g_assert_cmpfloat(bounds.origin.y + bounds.size.height, <=, gtk_widget_get_height(workspace));
    capture(GTK_WIDGET(win), "workspace-sharing.png");
    activate(second, second_button);
    pump();
    GtkWidget *second_bar = hb_session_page_status_widget(HB_SESSION_PAGE(second));
    g_assert_true(hb_workspace_focused_page(HB_WORKSPACE(workspace)) == second);
    g_assert_true(gtk_widget_get_root(second_bar) == GTK_ROOT(win));
    g_assert_true(gtk_widget_get_mapped(second_bar));
    g_assert_cmpint(gtk_widget_get_height(second_bar), >, 0);
    capture(GTK_WIDGET(win), "workspace.png");
    g_assert_true(hb_workspace_is_shared(HB_WORKSPACE(workspace)));
    /* The unshared second pane must not clear the first pane's tab indicator. */
    set_shared(session, FALSE);
    hb_window_switch_tab(win, "vault"); pump();
    g_assert_true(gtk_widget_has_css_class(dot, "share"));
    hb_window_switch_tab(win, id); pump();

    /* Reparenting back to a single tab retains the very same action/state. */
    hb_workspace_close_page(HB_WORKSPACE(workspace), second); pump();
    g_assert_true(hb_window_active_page(win) == first);
    g_assert_true(hb_session_page_share_button(HB_SESSION_PAGE(first)) == button);
    g_assert_true(gtk_widget_get_parent(button) == actions);
    g_assert_true(gtk_widget_get_visible(actions));
    g_assert_true(gtk_widget_has_css_class(button, "share-on"));
    activate(first, button);
    g_assert_true(hb_session_page_watch_button(HB_SESSION_PAGE(first)) == watch);
    g_assert_true(gtk_widget_get_parent(watch) == actions);
    activate_watch(first, watch, TRUE);

    set_shared(NULL, FALSE);
    hb_term_page_feed_input(HB_TERM_PAGE(first), "exit\n");
    gint64 deadline = g_get_monotonic_time() + 3000000;
    while (!hb_session_page_is_dead(HB_SESSION_PAGE(first)) &&
           g_get_monotonic_time() < deadline) pump();
    g_assert_true(hb_session_page_is_dead(HB_SESSION_PAGE(first)));
    g_assert_false(gtk_widget_is_sensitive(button));
    guint previous = opened_count;
    g_signal_emit_by_name(button, "clicked");
    g_assert_cmpuint(opened_count, ==, previous);
    hb_session_page_reconnect(HB_SESSION_PAGE(first)); pump();
    g_assert_false(hb_session_page_is_dead(HB_SESSION_PAGE(first)));
    activate(first, button);
    g_assert_false(gtk_widget_get_visible(status));
    activate_watch(first, watch, TRUE);
    set_shared(hb_term_page_session(HB_TERM_PAGE(first)), FALSE);
    g_assert_true(gtk_widget_get_visible(status));

    /* External references to a detached old action cannot invoke a dead page. */
    g_object_ref(button); g_object_ref(watch);
    set_shared(NULL, FALSE);
    hb_window_close_tab(win, id); pump();
    previous = opened_count;
    g_signal_emit_by_name(button, "clicked");
    g_assert_cmpuint(opened_count, ==, previous);
    g_object_unref(button);
    previous = watch_opened;
    g_signal_emit_by_name(watch, "clicked");
    g_assert_cmpuint(watch_opened, ==, previous);
    g_object_unref(watch);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); g_object_unref(app); g_free(id);
    g_signal_emit_by_name(hb_share_service_default(), "share-changed", "fixture");
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    char *dir = g_dir_make_tmp("harbor-share-entry-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    init_test_store();
    g_test_add_func("/share-entry/tab-pane-reconnect", entries);
    g_test_add_func("/watch-entry/ssh-onboarding", ssh_watch_entry);
    g_test_add_func("/ssh-entry/retry-lifetime", ssh_retry_lifetime);
    int result = g_test_run();
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        char *path = g_build_filename(dir, name, NULL); g_unlink(path); g_free(path);
    }
    g_dir_close(files); g_rmdir(dir); g_free(dir);
    return result;
}
