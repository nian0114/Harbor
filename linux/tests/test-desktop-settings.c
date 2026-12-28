#include "../src/hb-desktop-page.c"
#include "../../core/src/rd_priv.h"
#include <sqlite3.h>
#include <glib/gstdio.h>

int hb_opt_restart = 0;
static char *test_dir;

static void check_saved(hb_vault *vault, const char *id, int depth, gboolean deleted)
{
    hb_obj *host = NULL;
    g_assert_cmpint(hb_vault_get(vault, id, &host), ==, HB_OK);
    g_assert_cmpint(hb_obj_get_int(host, "rd_color_depth", 32), ==, depth);
    g_assert_cmpint(hb_obj_tombstone(host), ==, deleted);
    g_assert_cmpstr(hb_obj_get_str(host, "name"), ==, "current host");
    hb_obj_free(host);
}

static void depth_contract(void)
{
    HbDesktopPage page = {0};
    page.store = hb_store_default();
    hb_vault *vault = hb_store_vault(page.store);
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "current host");
    hb_obj_set_int(host, "rd_color_depth", 16);
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    page.host_id = g_strdup(hb_obj_id(host));
    page.color_depth = 8;
    page.depth_mb = g_object_ref_sink(gtk_menu_button_new());
    page.depth_status = g_object_ref_sink(gtk_label_new(""));
    depth_refresh(&page);
    g_assert_cmpstr(gtk_menu_button_get_label(GTK_MENU_BUTTON(page.depth_mb)), ==, "8-bit");

    /* Real event dispatch: server fallback changes display, never preference. */
    hb_rd_event event = {.type = HB_RD_EV_COLOR_DEPTH, .code = 32, .x = 8};
    rd_ev_one(&page, &event);
    g_assert_cmpint(page.color_depth, ==, 8);
    g_assert_cmpint(page.actual_depth, ==, 32);
    g_assert_cmpstr(gtk_menu_button_get_label(GTK_MENU_BUTTON(page.depth_mb)), ==, "32-bit");
    char *expected = g_strdup_printf(_("实际 %d-bit（请求 %d-bit）"), 32, 8);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(page.depth_status)), ==, expected);
    g_free(expected);
    check_saved(vault, page.host_id, 16, FALSE);
    event.code = 15;
    rd_ev_one(&page, &event);
    g_assert_cmpint(page.actual_depth, ==, 32);
    event.code = 24; event.x = 15;
    rd_ev_one(&page, &event);
    g_assert_cmpint(page.actual_depth, ==, 32);

    char *path = g_build_filename(test_dir, "vault.db", NULL);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_depth BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(save_depth(&page), !=, HB_OK);
    g_assert_cmpint(page.color_depth, ==, 8);
    g_assert_cmpint(page.actual_depth, ==, 32);
    check_saved(vault, page.host_id, 16, FALSE);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_depth", NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(save_depth(&page), ==, HB_OK);
    check_saved(vault, page.host_id, 8, FALSE);

    g_assert_cmpint(hb_vault_delete(vault, page.host_id), ==, HB_OK);
    page.color_depth = 24;
    g_assert_cmpint(save_depth(&page), ==, HB_ERR_NOT_FOUND);
    check_saved(vault, page.host_id, 8, TRUE);

    hb_obj *wrong = hb_obj_new("snippet");
    g_assert_cmpint(hb_vault_put(vault, wrong), ==, HB_OK);
    g_free(page.host_id);
    page.host_id = g_strdup(hb_obj_id(wrong));
    g_assert_cmpint(save_depth(&page), ==, HB_ERR_INVALID);
    page.color_depth = 15;
    g_assert_cmpint(save_depth(&page), ==, HB_ERR_INVALID);
    page.disposed = TRUE;
    g_assert_cmpint(save_depth(&page), ==, HB_ERR_INVALID);

    hb_obj_free(wrong); hb_obj_free(host);
    g_object_unref(page.depth_mb); g_object_unref(page.depth_status);
    g_free(page.host_id); sqlite3_close(db); g_free(path);
}

static void depth_menu_retry(void)
{
    HbStore *store = hb_store_default();
    hb_vault *vault = hb_store_vault(store);
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "current host");
    hb_obj_set_str(host, "proto", "rdp");
    hb_obj_set_int(host, "rd_color_depth", 24);
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(host)), ==, HB_OK);
    /* A removed host must stop before any network worker is created. */
    HbDesktopPage *page = HB_DESKTOP_PAGE(hb_desktop_page_new(store, host));
    g_object_ref_sink(page);
    g_assert_true(page->failed);
    g_assert_null(page->rd);
    GtkWidget *canvas = page->canvas;
    GtkWidget *menu = gtk_popover_get_child(gtk_menu_button_get_popover(GTK_MENU_BUTTON(page->depth_mb)));
    GtkCheckButton *choice = NULL;
    guint options = 0;
    for (GtkWidget *child = gtk_widget_get_first_child(menu); child;
         child = gtk_widget_get_next_sibling(child)) {
        if (!GTK_IS_CHECK_BUTTON(child)) continue;
        int depth = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(child), "depth"));
        g_assert_cmpint(gtk_check_button_get_active(GTK_CHECK_BUTTON(child)), ==, depth == 24);
        if (depth == 16) choice = GTK_CHECK_BUTTON(child);
        options++;
    }
    g_assert_cmpuint(options, ==, 4);
    g_assert_nonnull(choice);
    hb_rd_event event = {.type = HB_RD_EV_COLOR_DEPTH, .code = 32, .x = 24};
    rd_ev_one(page, &event);
    guint generation = page->gen;
    gtk_check_button_set_active(choice, TRUE);
    g_assert_cmpuint(page->gen, >, generation);
    g_assert_cmpint(page->color_depth, ==, 16);
    g_assert_cmpint(page->actual_depth, ==, 0);
    g_assert_true(page->failed);
    g_assert_null(page->rd);
    g_assert_true(page->canvas == canvas);
    check_saved(vault, page->host_id, 24, TRUE);
    generation = page->gen;
    gtk_check_button_set_active(choice, TRUE);
    g_assert_cmpuint(page->gen, ==, generation);
    g_signal_emit_by_name(page->conn_view, "start-over");
    g_assert_cmpuint(page->gen, >, generation);
    g_assert_cmpint(page->color_depth, ==, 16);
    g_assert_true(page->canvas == canvas);
    check_saved(vault, page->host_id, 24, TRUE);
    g_object_unref(page);
    hb_obj_free(host);
}

static void deleted_route(void)
{
    HbDesktopPage page = {0};
    page.store = hb_store_default();
    g_strlcpy(page.proto, "rdp", sizeof page.proto);
    hb_vault *vault = hb_store_vault(page.store);
    hb_obj *host = hb_obj_new("host"), *via = hb_obj_new("host");
    hb_obj_set_str(host, "address", "127.0.0.1");
    hb_obj_set_str(host, "tunnel", "ssh");
    hb_obj_set_str(host, "via", hb_obj_id(via));
    hb_obj_set_str(via, "address", "127.0.0.1");
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_cmpint(hb_vault_put(vault, via), ==, HB_OK);
    page.host_id = g_strdup(hb_obj_id(host));
    GError *error = NULL;
    g_assert_true(load_host(&page, &error));
    g_assert_no_error(error);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(via)), ==, HB_OK);
    g_assert_false(load_host(&page, &error));
    g_assert_nonnull(error);
    g_clear_error(&error);
    hb_obj_free(host); hb_obj_free(via);
    g_free(page.host_id); g_free(page.hname); g_free(page.haddr);
    g_free(page.huser); g_free(page.hdomain); g_free(page.via_id);
    g_free(page.via_name); g_free(page.via_user);
}

/* Hold cleanup completions to exercise UI races without timing sleeps. */
static KillSet *hold_cleanup(HbDesktopPage *page)
{
    KillSet *pending = g_new0(KillSet, 1);
    g_weak_ref_init(&pending->page, page);
    page->closing_sessions++;
    return pending;
}

static void reconnect_cleanup(void)
{
    HbStore *store = hb_store_default();
    hb_vault *vault = hb_store_vault(store);
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "proto", "rdp");
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(host)), ==, HB_OK);
    HbDesktopPage *page = HB_DESKTOP_PAGE(hb_desktop_page_new(store, host));
    g_object_ref_sink(page);
    KillSet *first = hold_cleanup(page), *last = hold_cleanup(page);
    reconnect_now(page);
    g_assert_true(page->restart_pending);
    g_assert_false(page->failed);
    g_assert_false(page->connected);
    page->color_depth = 16;
    g_signal_emit_by_name(page->conn_view, "start-over");
    g_assert_false(page->restart_reconnect);
    guint latest = page->gen;
    kill_done(first);
    g_assert_true(page->restart_pending);
    g_assert_false(page->failed);
    g_assert_cmpuint(page->closing_sessions, ==, 1);
    kill_done(last);
    g_assert_false(page->restart_pending);
    g_assert_cmpuint(page->closing_sessions, ==, 0);
    /* Exactly the latest request reaches load_host and fails before network. */
    g_assert_true(page->failed);
    g_assert_cmpuint(page->gen, ==, latest);
    g_assert_cmpint(page->color_depth, ==, 16);
    g_assert_null(page->rd);

    first = hold_cleanup(page);
    reconnect_now(page);
    hb_desktop_page_disconnect(page);
    kill_done(first);
    g_assert_true(page->stopped);
    g_assert_false(page->failed);
    g_assert_false(page->connecting_now);
    g_assert_false(page->restart_pending);

    first = hold_cleanup(page);
    reconnect_now(page);
    gpointer weak = page;
    g_object_add_weak_pointer(G_OBJECT(page), &weak);
    g_object_unref(page);
    g_assert_null(weak);
    /* Cleanup must not retain the page or restart after its final reference. */
    kill_done(first);
    hb_obj_free(host);
}

static void clipboard_defaults(void)
{
    HbDesktopPage page = {0};
    page.store = hb_store_default();
    hb_vault *vault = hb_store_vault(page.store);
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "current host");
    hb_obj_set_int(host, "rd_color_depth", 24);
    hb_obj_set_str(host, "rd_clipboard", "b2a");
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    page.host_id = g_strdup(hb_obj_id(host));
    page.clipboard = HB_RD_CLIP_NONE;
    char *path = g_build_filename(test_dir, "vault.db", NULL);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_clip BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(save_desktop_default(&page, TRUE), !=, HB_OK);
    hb_obj *saved = NULL;
    g_assert_cmpint(hb_vault_get(vault, page.host_id, &saved), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(saved, "rd_clipboard"), ==, "b2a");
    hb_obj_free(saved);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_clip", NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(save_desktop_default(&page, TRUE), ==, HB_OK);
    g_assert_cmpint(hb_vault_get(vault, page.host_id, &saved), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(saved, "rd_clipboard"), ==, "none");
    hb_obj_free(saved);
    check_saved(vault, page.host_id, 24, FALSE);
    g_assert_cmpint(hb_vault_delete(vault, page.host_id), ==, HB_OK);
    g_assert_cmpint(save_desktop_default(&page, TRUE), ==, HB_ERR_NOT_FOUND);
    check_saved(vault, page.host_id, 24, TRUE);
    page.clipboard = (hb_rd_clipboard_policy)-1;
    g_assert_cmpint(save_desktop_default(&page, TRUE), ==, HB_ERR_INVALID);
    sqlite3_close(db); g_free(path); g_free(page.host_id); hb_obj_free(host);
}

static void clipboard_lifetimes(void)
{
    GtkApplication *app = gtk_application_new("dev.harbor.DesktopClipboardTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    hb_obj *host = hb_obj_new("host"); /* Missing in Vault: no network worker. */
    hb_obj_set_str(host, "proto", "rdp");
    hb_obj_set_str(host, "rd_clipboard", "b2a");
    HbDesktopPage *page = HB_DESKTOP_PAGE(hb_desktop_page_new(hb_store_default(), host));
    g_assert_cmpint(page->clipboard, ==, HB_RD_CLIP_RECEIVE);
    hb_window_add_tab(win, "remote", "Remote", "monitor", GTK_WIDGET(page), TRUE, FALSE);
    hb_desktop_page_attach_tab(page, GTK_WIDGET(win), "remote");
    hb_window_add_tab(win, "other", "Other", "grid", gtk_box_new(GTK_ORIENTATION_VERTICAL, 0), FALSE, FALSE);
    hb_window_switch_tab(win, "remote");

    /* Use the real core input queue without starting a network worker. */
    hb_rd transport = {.cmd_w = -1};
    pthread_mutex_init(&transport.in_mu, NULL);
    atomic_init(&transport.view_only, false);
    atomic_init(&transport.clipboard_policy, HB_RD_CLIP_RECEIVE);
    page->rd = &transport; page->rd_live = TRUE;
    GtkWidget *menu = gtk_popover_get_child(gtk_menu_button_get_popover(GTK_MENU_BUTTON(page->clipboard_mb)));
    GtkCheckButton *choices[4] = {0};
    for (GtkWidget *child = gtk_widget_get_first_child(menu); child; child = gtk_widget_get_next_sibling(child))
        if (GTK_IS_CHECK_BUTTON(child))
            choices[GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(child), "clipboard"))] = GTK_CHECK_BUTTON(child);
    guint generation = page->gen;
    for (guint i = 0; i < 4; i++) {
        g_assert_nonnull(choices[i]);
        gtk_check_button_set_active(choices[i], TRUE);
        g_assert_cmpint(atomic_load(&transport.clipboard_policy), ==, i);
        g_assert_cmpint(page->clipboard, ==, i);
        g_assert_cmpuint(page->gen, ==, generation); /* No reconnect. */
    }
    gtk_check_button_set_active(choices[0], TRUE);
    page->connected = TRUE;
    ClipboardRead *same_tab = clipboard_read_new(page);
    hb_window_switch_tab(win, "remote");
    clipboard_read_complete(same_tab, "current");
    g_assert_cmpuint(transport.in_len, ==, 1);
    g_assert_cmpstr(transport.in_q[0].text, ==, "current");
    clipboard_read_complete(clipboard_read_new(page), "current");
    g_assert_cmpuint(transport.in_len, ==, 1); /* Echo suppression. */

    ClipboardRead *old = clipboard_read_new(page);
    cancel_clipboard_read(page); page->gen++;
    ClipboardRead *current = clipboard_read_new(page);
    clipboard_read_complete(old, "old connection");
    g_assert_true(page->clip_busy);
    g_assert_true(page->clip_cancel == current->cancel);
    clipboard_read_complete(current, "new connection");
    g_assert_cmpuint(transport.in_len, ==, 2);
    old = clipboard_read_new(page);
    page->gen++;
    clipboard_read_complete(old, "stale generation");
    g_assert_cmpuint(transport.in_len, ==, 2);

    old = clipboard_read_new(page);
    page->connected = FALSE;
    gtk_check_button_set_active(choices[3], TRUE);
    gtk_check_button_set_active(choices[0], TRUE);
    page->connected = TRUE;
    clipboard_read_complete(old, "revoked then restored");
    g_assert_cmpuint(transport.in_len, ==, 2);
    old = clipboard_read_new(page);
    hb_window_switch_tab(win, "other");
    clipboard_read_complete(old, "inactive tab");
    g_assert_cmpuint(transport.in_len, ==, 2);
    hb_window_switch_tab(win, "remote");

    GtkCheckButton *readonly = GTK_CHECK_BUTTON(g_object_ref_sink(gtk_check_button_new()));
    old = clipboard_read_new(page);
    hb_window_switch_tab(win, "other");
    hb_window_switch_tab(win, "remote");
    clipboard_read_complete(old, "returned after leaving");
    g_assert_cmpuint(transport.in_len, ==, 2);
    old = clipboard_read_new(page);
    gtk_check_button_set_active(readonly, TRUE);
    on_ro_toggle(readonly, page);
    g_assert_true(atomic_load(&transport.view_only));
    clipboard_read_complete(old, "readonly");
    g_assert_cmpuint(transport.in_len, ==, 2);
    hb_rd_event incoming = {.type = HB_RD_EV_CLIPBOARD, .text = "received while readonly"};
    rd_ev_one(page, &incoming);
    g_assert_cmpstr(page->last_remote_clip, ==, incoming.text);
    gtk_check_button_set_active(choices[1], TRUE);
    incoming.text = "blocked by send-only";
    rd_ev_one(page, &incoming);
    g_assert_null(page->last_remote_clip);
    gtk_check_button_set_active(choices[2], TRUE);
    hb_window_switch_tab(win, "other");
    rd_ev_one(page, &incoming);
    g_assert_null(page->last_remote_clip);
    page->connected = FALSE;
    gtk_check_button_set_active(readonly, FALSE); on_ro_toggle(readonly, page);
    g_assert_false(atomic_load(&transport.view_only));
    g_object_unref(readonly);

    old = clipboard_read_new(page);
    page->rd = NULL; page->rd_live = FALSE;
    gpointer weak = page;
    g_object_add_weak_pointer(G_OBJECT(page), &weak);
    hb_window_close_tab(win, "remote");
    g_assert_null(weak);
    clipboard_read_complete(old, "closed page");
    for (size_t i = 0; i < transport.in_len; i++) free(transport.in_q[i].text);
    free(transport.in_q); pthread_mutex_destroy(&transport.in_mu);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); g_object_unref(app);
    hb_obj_free(host);
}

#include "store-fixture.h"

static void audio_and_credential(void)
{
    HbDesktopPage page = {0};
    page.store = hb_store_default();
    page.audio_btn = g_object_ref_sink(gtk_button_new());
    strcpy(page.proto, "vnc");
    audio_refresh(&page);
    g_assert_false(gtk_widget_get_sensitive(page.audio_btn));
    on_audio_toggle(NULL, &page);
    g_assert_false(page.audio);
    strcpy(page.proto, "rdp");
    audio_refresh(&page);
    g_assert_true(gtk_widget_get_sensitive(page.audio_btn));
    on_audio_toggle(NULL, &page);
    g_assert_true(page.audio);
    g_assert_true(gtk_widget_has_css_class(page.audio_btn, "on"));
    on_audio_toggle(NULL, &page);
    g_assert_false(page.audio);
    g_object_unref(page.audio_btn);
    hb_vault *vault = hb_store_vault(page.store);
    hb_obj *host = hb_obj_new("host");
    page.host_id = g_strdup(hb_obj_id(host));
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    hb_obj *target = password_save_target(&page);
    g_assert_nonnull(target);
    hb_obj_free(target);
    hb_obj_set_str(host, "cred_id", "unavailable");
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_null(password_save_target(&page));
    g_free(page.host_id); hb_obj_free(host);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    test_dir = g_dir_make_tmp("harbor-depth-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", test_dir, TRUE);
    adw_init(); hb_core_init();
    init_test_store();
    g_test_add_func("/desktop/audio-and-shared-credential", audio_and_credential);
    g_test_add_func("/desktop/color-depth-contract", depth_contract);
    g_test_add_func("/desktop/color-depth-menu-retry", depth_menu_retry);
    g_test_add_func("/desktop/deleted-route", deleted_route);
    g_test_add_func("/desktop/reconnect-cleanup", reconnect_cleanup);
    g_test_add_func("/desktop/clipboard-defaults", clipboard_defaults);
    g_test_add_func("/desktop/clipboard-lifetimes", clipboard_lifetimes);
    int result = g_test_run();
    GDir *files = g_dir_open(test_dir, 0, NULL);
    const char *name;
    while ((name = g_dir_read_name(files))) {
        char *path = g_build_filename(test_dir, name, NULL);
        g_unlink(path); g_free(path);
    }
    g_dir_close(files); g_rmdir(test_dir); g_free(test_dir);
    return result;
}
