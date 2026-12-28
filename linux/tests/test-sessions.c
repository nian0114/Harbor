#include "../src/hb-sessions-view.c"
#include "hb-term-page.h"
#include <glib/gstdio.h>

int hb_opt_restart = 0;

static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 350000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}

static GtkWidget *danger_button(GtkWidget *widget)
{
    if (GTK_IS_BUTTON(widget) && gtk_widget_has_css_class(widget, "danger"))
        return widget;
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child)) {
        GtkWidget *button = danger_button(child);
        if (button) return button;
    }
    return NULL;
}

static void sessions(void)
{
    GtkApplication *app = gtk_application_new("dev.harbor.SessionTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    HbSessionsView *view = HB_SESSIONS_VIEW(hb_sessions_view_new());
    hb_window_add_tab(win, "vault", "Vault", "grid", GTK_WIDGET(view), FALSE, FALSE);
    gtk_window_present(GTK_WINDOW(win));
    pump();
    g_assert_true(gtk_widget_get_visible(view->empty));
    GtkWidget *terminal = NULL;
    hb_window_open_local(win, &terminal);
    char *id = g_strdup(hb_window_active_tab_id(win));
    hb_window_switch_tab(win, "vault");
    pump();
    GPtrArray *entries = hb_window_session_entries(win);
    g_assert_cmpuint(entries->len, ==, 1);
    HbSessionEntry *entry = g_ptr_array_index(entries, 0);
    g_assert_true(entry->page == terminal);
    g_assert_cmpstr(entry->id, ==, id);
    g_ptr_array_unref(entries);
    GtkWidget *child = gtk_widget_get_first_child(view->grid);
    SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
    g_assert_cmpstr(g_object_get_data(G_OBJECT(card->icon), "av-key"), ==, "local");
    gtk_widget_grab_focus(card->open);
    hb_window_set_tab_title(win, id, "renamed-session");
    reload(view);
    g_assert_true(child == gtk_widget_get_first_child(view->grid));
    g_assert_true(gtk_widget_has_focus(card->open));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(card->title)), ==, "renamed-session");
    g_signal_emit_by_name(card->open, "clicked");
    g_assert_cmpstr(hb_window_active_tab_id(win), ==, id);
    /* GtkStack keeps the outgoing page mapped until its transition ends. */
    pump();
    g_assert_cmpuint(view->refresh_source, ==, 0);
    hb_window_switch_tab(win, "vault");
    pump();
    g_signal_emit_by_name(card->close, "clicked");
    g_assert_true(card->closing);
    AdwDialog *dialog = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dialog);
    pump();
    g_assert_true(adw_dialog_close(dialog));
    gint64 close_deadline = g_get_monotonic_time() + 2000000;
    while (card->closing && g_get_monotonic_time() < close_deadline)
        pump();
    g_assert_false(card->closing);
    g_assert_true(hb_window_has_tab(win, id));

    /* A delayed confirmation must not close a replacement using the same ID. */
    CloseRequest *request = g_new0(CloseRequest, 1);
    g_weak_ref_init(&request->window, win);
    g_weak_ref_init(&request->page, terminal);
    g_weak_ref_init(&request->child, child);
    request->id = g_strdup(id);
    GtkWidget *late_open = g_object_ref(card->open);
    GtkWidget *late_close = g_object_ref(card->close);
    hb_window_close_tab(win, id);
    GtkWidget *replacement = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    hb_window_add_tab(win, id, "replacement", "grid", replacement, TRUE, FALSE);
    close_answer(TRUE, request);
    g_assert_true(hb_window_tab_page(win, id) == replacement);
    hb_window_switch_tab(win, "vault");
    pump();
    g_assert_true(gtk_widget_get_visible(view->empty));
    g_assert_null(gtk_widget_get_first_child(view->grid));

    g_signal_emit_by_name(late_open, "clicked");
    g_signal_emit_by_name(late_close, "clicked");
    g_assert_cmpstr(hb_window_active_tab_id(win), ==, "vault");
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_assert_true(hb_window_tab_page(win, id) == replacement);
    g_object_unref(late_open);
    g_object_unref(late_close);

    /* Accept through the actual confirmation button and observe tab removal. */
    hb_window_open_local(win, NULL);
    char *closing_id = g_strdup(hb_window_active_tab_id(win));
    hb_window_switch_tab(win, "vault");
    pump();
    child = gtk_widget_get_first_child(view->grid);
    card = g_object_get_data(G_OBJECT(child), "session-card");
    g_signal_emit_by_name(card->close, "clicked");
    dialog = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dialog);
    pump();
    GtkWidget *confirm = danger_button(GTK_WIDGET(dialog));
    g_assert_nonnull(confirm);
    g_signal_emit_by_name(confirm, "clicked");
    close_deadline = g_get_monotonic_time() + 2000000;
    while (hb_window_has_tab(win, closing_id) && g_get_monotonic_time() < close_deadline)
        pump();
    g_assert_false(hb_window_has_tab(win, closing_id));
    reload(view);
    g_assert_true(gtk_widget_get_visible(view->empty));
    g_free(closing_id);
    g_object_ref(view);
    gtk_window_destroy(GTK_WINDOW(win));
    g_assert_cmpuint(view->refresh_source, ==, 0);
    g_object_unref(view); g_object_unref(win); g_object_unref(app); g_free(id);
}

static void workspace_states(void)
{
    for (int state = HB_SESSION_CONNECTING; state <= HB_SESSION_FAILED; state++)
        g_assert_cmpint(hb_workspace_combine_state(state, state), ==, state);
    g_assert_cmpint(hb_workspace_combine_state(HB_SESSION_BUSY, HB_SESSION_SENSITIVE), ==, HB_SESSION_SENSITIVE);
    g_assert_cmpint(hb_workspace_combine_state(HB_SESSION_RECONNECTING, HB_SESSION_READY), ==, HB_SESSION_RECONNECTING);
    GtkApplication *app = gtk_application_new("dev.harbor.WorkspaceTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    HbSessionsView *view = HB_SESSIONS_VIEW(hb_sessions_view_new());
    hb_window_add_tab(win, "vault", "Vault", "grid", GTK_WIDGET(view), FALSE, FALSE);
    GtkWidget *first = hb_term_page_new_local(hb_store_default());
    GtkWidget *second = hb_term_page_new_local(hb_store_default());
    GList *pages = g_list_append(NULL, first);
    pages = g_list_append(pages, second);
    hb_window_open_workspace(win, pages);
    g_list_free(pages);
    char *id = g_strdup(hb_window_active_tab_id(win));
    hb_window_switch_tab(win, "vault");
    gtk_window_present(GTK_WINDOW(win));
    pump();
    GPtrArray *entries = hb_window_session_entries(win);
    g_assert_cmpuint(entries->len, ==, 1);
    HbSessionEntry *entry = g_ptr_array_index(entries, 0);
    g_assert_true(HB_IS_WORKSPACE(entry->page));
    GPtrArray *leaves = hb_workspace_pages(HB_WORKSPACE(entry->page));
    g_assert_cmpuint(leaves->len, ==, 2);
    g_assert_true(g_ptr_array_index(leaves, 0) == first);
    g_assert_true(g_ptr_array_index(leaves, 1) == second);
    g_assert_false(hb_workspace_is_broadcast(HB_WORKSPACE(entry->page)));
    g_assert_false(entry->shared);
    g_assert_cmpint(entry->state, !=, HB_SESSION_ENDED);
    g_ptr_array_unref(leaves);
    g_ptr_array_unref(entries);
    GtkWidget *child = gtk_widget_get_first_child(view->grid);
    for (int i = 0; i < 2; i++) {
        GtkWidget *pane = i == 0 ? first : second;
        hb_term_page_feed_input(HB_TERM_PAGE(pane), "exit\n");
        gint64 deadline = g_get_monotonic_time() + 5000000;
        while (hb_session_alive(hb_term_page_session(HB_TERM_PAGE(pane))) &&
               g_get_monotonic_time() < deadline) pump();
        g_assert_false(hb_session_alive(hb_term_page_session(HB_TERM_PAGE(pane))));
        entries = hb_window_session_entries(win);
        g_assert_cmpuint(entries->len, ==, 1);
        entry = g_ptr_array_index(entries, 0);
        if (i == 0) g_assert_cmpint(entry->state, !=, HB_SESSION_ENDED);
        else g_assert_cmpint(entry->state, ==, HB_SESSION_ENDED);
        g_ptr_array_unref(entries);
    }
    reload(view);
    g_assert_true(child == gtk_widget_get_first_child(view->grid));
    SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
    g_signal_emit_by_name(card->close, "clicked");
    g_assert_false(hb_window_has_tab(win, id));
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    reload(view);
    g_assert_true(gtk_widget_get_visible(view->empty));
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win); g_object_unref(app); g_free(id);
}

static void card_layout(void)
{
    HbSessionEntry entry = {.id = "test-card", .icon = "local"};
    GtkWidget *child = new_card(&entry);
    SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
    GtkWidget *box = gtk_flow_box_child_get_child(GTK_FLOW_BOX_CHILD(child));
    GtkWidget *win = gtk_window_new();
    g_object_ref_sink(win);
    gtk_window_set_child(GTK_WINDOW(win), child);
    gtk_label_set_text(GTK_LABEL(card->title),
        "A very long session name that must never cover the close button");
    gtk_label_set_text(GTK_LABEL(card->detail), "Connected and monitoring a long-running command");
    gtk_widget_set_visible(card->shared, TRUE);
    int minimum;
    gtk_widget_measure(box, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, NULL, NULL, NULL);
    g_assert_cmpint(minimum, ==, 300);
    gtk_widget_measure(box, GTK_ORIENTATION_VERTICAL, 300, &minimum, NULL, NULL, NULL);
    g_assert_cmpint(minimum, ==, 66);
    gtk_window_present(GTK_WINDOW(win));
    pump();
    g_assert_cmpint(gtk_widget_get_width(card->icon), ==, 38);
    g_assert_cmpint(gtk_widget_get_height(card->icon), ==, 38);
    g_assert_cmpint(gtk_widget_get_width(card->close), ==, 26);
    g_assert_cmpint(gtk_widget_get_height(card->close), ==, 26);
    graphene_rect_t title, shared, close;
    g_assert_true(gtk_widget_compute_bounds(card->title, box, &title));
    g_assert_true(gtk_widget_compute_bounds(card->shared, box, &shared));
    g_assert_true(gtk_widget_compute_bounds(card->close, box, &close));
    g_assert_cmpfloat(title.origin.y, ==, shared.origin.y);
    g_assert_cmpfloat(title.origin.x + title.size.width, <=, shared.origin.x);
    g_assert_cmpfloat(shared.origin.x + shared.size.width, <=, close.origin.x);
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win);
}

static void empty_layout(void)
{
    GtkWidget *win = gtk_window_new();
    g_object_ref_sink(win);
    HbSessionsView *view = HB_SESSIONS_VIEW(hb_sessions_view_new());
    gtk_widget_set_visible(view->grid, FALSE);
    GtkWidget *hint = gtk_widget_get_last_child(view->empty);
    gtk_label_set_text(GTK_LABEL(hint),
        "Connect from Hosts, or create a local terminal or a split workspace. "
        "Your active sessions will appear here so you can return to them. "
        "This longer localized description must wrap and remain reachable in a short window.");
    gtk_window_set_child(GTK_WINDOW(win), GTK_WIDGET(view));
    gtk_window_set_default_size(GTK_WINDOW(win), 640, 240);
    gtk_window_present(GTK_WINDOW(win));
    pump();
    GtkWidget *scroll = gtk_widget_get_last_child(GTK_WIDGET(view));
    GtkAdjustment *adj = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(scroll));
    g_assert_true(gtk_scrolled_window_get_overlay_scrolling(GTK_SCROLLED_WINDOW(scroll)));
    g_assert_cmpfloat(gtk_adjustment_get_upper(adj), >, gtk_adjustment_get_page_size(adj));
    gtk_adjustment_set_value(adj, gtk_adjustment_get_upper(adj));
    pump();
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(hint, scroll, &bounds));
    g_assert_cmpfloat(bounds.origin.y + bounds.size.height, <=, gtk_widget_get_height(scroll) - 60);
    int narrow_height = gtk_widget_get_height(hint);
    gtk_window_set_default_size(GTK_WINDOW(win), 1000, 700);
    pump();
    g_assert_true(hint == gtk_widget_get_last_child(view->empty));
    g_assert_cmpint(gtk_widget_get_height(hint), <=, narrow_height);
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win);
}

#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    char *dir = g_dir_make_tmp("harbor-sessions-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    init_test_store();
    g_test_add_func("/sessions/live-cards-and-stale-close", sessions);
    g_test_add_func("/sessions/card-layout", card_layout);
    g_test_add_func("/sessions/workspace-states", workspace_states);
    g_test_add_func("/sessions/empty-layout", empty_layout);
    int result = g_test_run();
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        char *path = g_build_filename(dir, name, NULL); g_unlink(path); g_free(path);
    }
    g_dir_close(files); g_rmdir(dir); g_free(dir);
    return result;
}
