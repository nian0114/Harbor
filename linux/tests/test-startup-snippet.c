/* Real SSH handshake, GTK page and dialogs. The remote forced command records
 * bytes without executing input; repeated signals only simulate duplicate UI
 * handoffs after an actual connection has succeeded. */
#include "../src/hb-ssh-page.c"
#include "../../core/tests/sshd_fixture.h"
#include <harbor/knownhosts.h>
#include <glib/gstdio.h>
#include <sys/wait.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static hb_sshd sshd;
static char *fixture_dir, *key_id;
static guint tab_serial;

static hb_vault *vault(void) { return hb_store_vault(hb_store_default()); }
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 20000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static GtkWidget *find_button(GtkWidget *w, const char *label)
{
    if (GTK_IS_BUTTON(w) && !g_strcmp0(gtk_button_get_label(GTK_BUTTON(w)), label)) return w;
    for (GtkWidget *ch = gtk_widget_get_first_child(w); ch; ch = gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_button(ch, label);
        if (found) return found;
    }
    return NULL;
}
static GtkWidget *find_entry(GtkWidget *w)
{
    if (GTK_IS_ENTRY(w)) return w;
    for (GtkWidget *ch = gtk_widget_get_first_child(w); ch; ch = gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_entry(ch);
        if (found) return found;
    }
    return NULL;
}
static guint dialog_count(HbWindow *win)
{ return g_list_model_get_n_items(adw_application_window_get_dialogs(ADW_APPLICATION_WINDOW(win))); }
static AdwDialog *dialog(HbWindow *win, gboolean confirm)
{
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    g_assert_cmpstr(adw_dialog_get_title(dlg), ==, confirm ? _("确认 Snippet 目标") : _("填写变量"));
    /* A synthetic click may otherwise precede AdwDialog's opening tick,
     * especially when the variable dialog presents the confirmation. */
    GtkWidget *widget = GTK_WIDGET(dlg);
    gint64 deadline = g_get_monotonic_time() + 2 * G_TIME_SPAN_SECOND;
    while (!gtk_widget_get_mapped(widget) && g_get_monotonic_time() < deadline) pump();
    g_assert_true(gtk_widget_get_mapped(widget));
    GdkFrameClock *clock = gtk_widget_get_frame_clock(widget);
    gint64 target = gdk_frame_clock_get_frame_counter(clock) + 2;
    while (gdk_frame_clock_get_frame_counter(clock) < target && g_get_monotonic_time() < deadline) {
        gtk_widget_queue_draw(widget);
        pump();
    }
    g_assert_cmpint(gdk_frame_clock_get_frame_counter(clock), >=, target);
    return dlg;
}
static void click(AdwDialog *dlg, const char *label)
{
    GtkWidget *button = find_button(GTK_WIDGET(dlg), label);
    g_assert_nonnull(button);
    g_signal_emit_by_name(button, "clicked"); pump();
}
static void accept(HbWindow *win, gboolean vars)
{
    if (vars) {
        AdwDialog *dlg = dialog(win, FALSE);
        GtkWidget *entry = find_entry(GTK_WIDGET(dlg));
        g_assert_nonnull(entry);
        gtk_editable_set_text(GTK_EDITABLE(entry), "filled");
        click(dlg, _("发送"));
    }
    click(dialog(win, TRUE), _("发送"));
    /* Wait for AdwDialog removal, including its final animation frame. */
    gint64 deadline = g_get_monotonic_time() + 2 * G_TIME_SPAN_SECOND;
    while (dialog_count(win) && g_get_monotonic_time() < deadline) pump();
    g_assert_cmpuint(dialog_count(win), ==, 0);
}
static hb_obj *snippet(gboolean vars, gboolean run)
{
    hb_obj *s = hb_obj_new("snippet");
    hb_obj_set_str(s, "title", "Startup fixture");
    hb_obj_set_str(s, "body", vars ? "# {{value=initial}}" : "# startup");
    hb_obj_set_bool(s, "run", run);
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    return s;
}
static hb_obj *host(const hb_obj *s)
{
    hb_obj *h = hb_obj_new("host");
    hb_obj_set_str(h, "name", "Startup <SSH> & fixture");
    hb_obj_set_str(h, "address", "127.0.0.1");
    hb_obj_set_str(h, "user", sshd.user);
    hb_obj_set_int(h, "port", sshd.port);
    hb_obj_set_str(h, "proto", "ssh");
    hb_obj_set_str(h, "auth", "key");
    hb_obj_set_str(h, "key_id", key_id);
    hb_obj_set_str(h, "startup_snippet", s ? hb_obj_id(s) : "");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    return h;
}
static HbWindow *window(void)
{
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 700);
    gtk_window_present(GTK_WINDOW(win));
    return win;
}
static HbSshPage *page(HbWindow *win, hb_obj *h)
{
    GtkWidget *p = hb_ssh_page_new(hb_store_default(), h);
    g_autofree char *tab = g_strdup_printf("startup-%u", ++tab_serial);
    hb_window_add_tab(win, tab, "SSH", "terminal", p, TRUE, TRUE);
    hb_session_page_attach_tab(HB_SESSION_PAGE(p), GTK_WIDGET(win), tab);
    return HB_SSH_PAGE(p);
}
static char *ready_after(HbSshPage *p, const char *previous)
{
    gint64 until = g_get_monotonic_time() + 10000000;
    do {
        pump();
        hb_session *s = hb_ssh_page_session(p);
        if (p->connecting || !s) continue;
        hb_vt *vt = hb_session_vt(s);
        hb_vt_lock(vt);
        int rows, cols;
        hb_vt_size(vt, &rows, &cols);
        /* First layout can shrink the 24-row SSH VT after output arrives.
         * Read scrollback too: readiness must not depend on visible rows. */
        int history = hb_vt_scrollback_count(vt);
        char *text = hb_vt_get_text(vt, -history, 0, rows - 1, cols - 1, FALSE);
        hb_vt_unlock(vt);
        char *mark = g_strrstr(text, "HARBOR_READY_");
        int pid = mark ? atoi(mark + strlen("HARBOR_READY_")) : 0;
        free(text);
        if (pid) {
            char *path = g_strdup_printf("%s/input-%d", fixture_dir, pid);
            if (!g_strcmp0(path, previous)) { g_free(path); continue; }
            g_assert_cmpint(hb_session_input_state(s).state, ==, HB_INPUT_UNKNOWN);
            g_assert_true(g_file_test(path, G_FILE_TEST_EXISTS));
            return path;
        }
    } while (g_get_monotonic_time() < until);
    hb_session *current = hb_ssh_page_session(p);
    hb_vt *vt = current ? hb_session_vt(current) : NULL;
    char *screen = NULL;
    int rows = 0, cols = 0, history = 0;
    if (vt) {
        hb_vt_lock(vt);
        hb_vt_size(vt, &rows, &cols);
        history = hb_vt_scrollback_count(vt);
        screen = hb_vt_get_text(vt, -history, 0, rows - 1, cols - 1, FALSE);
        hb_vt_unlock(vt);
    }
    g_autofree char *escaped = g_strescape(screen ? screen : "", NULL);
    g_free(screen);
    g_error("SSH fixture not ready: connecting=%d alive=%d input=%d rows=%d cols=%d history=%d; previous=%s; terminal=%.1500s",
        p->connecting, current && hb_session_alive(current),
        current ? (int)hb_session_input_state(current).state : -1,
        rows, cols, history, previous ? previous : "", escaped);
    return NULL;
}
static char *ready(HbSshPage *p) { return ready_after(p, NULL); }
static void expect_bytes(HbSshPage *p, const char *path, const char *expected)
{
    /* The barrier travels through the same live SSH queue. Seeing it proves
     * earlier stale callbacks did not enqueue anything before the barrier. */
    const char *barrier = "|barrier|";
    hb_session_write(hb_ssh_page_session(p), barrier, strlen(barrier));
    g_autofree char *want = g_strconcat(expected, barrier, NULL);
    gint64 until = g_get_monotonic_time() + 3000000;
    do {
        pump();
        g_autofree char *bytes = NULL;
        g_assert_true(g_file_get_contents(path, &bytes, NULL, NULL));
        if (g_str_has_suffix(bytes, barrier)) {
            g_assert_cmpstr(bytes, ==, want);
            return;
        }
    } while (g_get_monotonic_time() < until);
    g_error("SSH input barrier was not recorded");
}
static void close_window(HbWindow *win)
{ gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump(); }
static void duplicate_connected(HbSshPage *p)
{ g_signal_emit_by_name(p->ctl, "connected"); pump(); }

static void once_and_reconnect(gconstpointer data)
{
    gboolean run = GPOINTER_TO_INT(data);
    hb_obj *s = snippet(TRUE, run), *h = host(s);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *first = ready(p);
    g_assert_cmpuint(dialog_count(win), ==, 1);
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 1);
    accept(win, TRUE);
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    expect_bytes(p, first, run ? "# filled\r" : "# filled");
    if (run) {
        hb_session_close(hb_ssh_page_session(p));
        reconnect_now(p); /* production reconnect path retains scrollback */
    } else {
        start_connect(p, FALSE); /* explicit start-over path */
    }
    g_autofree char *second = ready_after(p, first);
    g_assert_cmpstr(first, !=, second);
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 1);
    accept(win, TRUE);
    expect_bytes(p, second, run ? "# filled\r" : "# filled");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void original_target(void)
{
    hb_obj *s = snippet(TRUE, FALSE), *h = host(s), *peer_host = host(NULL);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *first = ready(p);
    HbSshPage *peer = page(win, peer_host);
    g_autofree char *other = ready(peer);
    g_assert_true(hb_window_active_page(win) == GTK_WIDGET(peer));
    accept(win, TRUE);
    expect_bytes(p, first, "# filled");
    expect_bytes(peer, other, "");
    close_window(win); hb_obj_free(h); hb_obj_free(peer_host); hb_obj_free(s);
}
static void cancelled(gconstpointer data)
{
    gboolean vars = GPOINTER_TO_INT(data);
    hb_obj *s = snippet(vars, TRUE), *h = host(s);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *path = ready(p);
    click(dialog(win, !vars), _("取消"));
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    expect_bytes(p, path, "");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void stale_reconnect(gconstpointer data)
{
    gboolean vars = GPOINTER_TO_INT(data);
    hb_obj *s = snippet(vars, TRUE), *h = host(s);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *first = ready(p);
    AdwDialog *old = g_object_ref(dialog(win, !vars));
    start_connect(p, FALSE);
    g_autofree char *second = ready(p);
    click(old, _("发送")); g_object_unref(old);
    g_assert_cmpuint(dialog_count(win), ==, 1);
    accept(win, vars);
    expect_bytes(p, second, vars ? "# filled\r" : "# startup\r");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void deleted_pending(void)
{
    hb_obj *s = snippet(TRUE, TRUE), *h = host(s);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *path = ready(p);
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    click(dialog(win, FALSE), _("发送"));
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    expect_bytes(p, path, "");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void deleted_before_connected(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    gboolean delete_host = mode != 0;
    hb_obj *s = snippet(TRUE, TRUE), *h = host(s);
    if (mode == 2) {
        hb_obj_set_str(h, "os", "debian");
        g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    }
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    const char *id = hb_obj_id(delete_host ? h : s);
    g_assert_cmpint(hb_vault_delete(vault(), id), ==, HB_OK);
    g_autofree char *path = ready(p);
    hb_obj *current = NULL;
    g_assert_cmpint(hb_vault_get(vault(), id, &current), ==, HB_OK);
    g_assert_true(hb_obj_tombstone(current));
    if (delete_host) {
        g_assert_cmpstr(hb_obj_get_str(current, "os"), ==, mode == 2 ? "debian" : NULL);
        g_assert_false(hb_obj_has(current, "last_connected"));
    }
    hb_obj_free(current);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    g_assert_cmpint(hb_vault_undelete(vault(), id), ==, HB_OK);
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    expect_bytes(p, path, "");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void live_host_metadata(gconstpointer data)
{
    gboolean pinned = GPOINTER_TO_INT(data);
    hb_obj *h = host(NULL);
    hb_obj_set_str(h, "os", pinned ? "debian" : "auto");
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *path = ready(p);
    hb_obj *current = NULL;
    g_assert_cmpint(hb_vault_get(vault(), hb_obj_id(h), &current), ==, HB_OK);
    g_assert_false(hb_obj_tombstone(current));
    g_assert_cmpstr(hb_obj_get_str(current, "os"), ==, pinned ? "debian" : "ubuntu");
    g_assert_cmpint(hb_obj_get_int(current, "last_connected", 0), >, 0);
    hb_obj_free(current);
    expect_bytes(p, path, "");
    close_window(win); hb_obj_free(h);
}
static void legacy_startup(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    hb_obj *s = snippet(FALSE, FALSE);
    g_autofree char *title = g_strdup_printf("Legacy %s", hb_obj_id(s));
    hb_obj_set_str(s, "title", title);
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    hb_obj *other = NULL;
    if (mode == 1 || mode == 4) {
        other = snippet(FALSE, TRUE);
        hb_obj_set_str(other, "title", mode == 1 ? title : hb_obj_id(s));
        g_assert_cmpint(hb_vault_put(vault(), other), ==, HB_OK);
    }
    hb_obj *h = host(NULL);
    hb_obj_set_str(h, "startup_snippet", mode == 2 ? "" :
                                         mode == 5 ? "missing-canonical-id" : NULL);
    hb_obj_set_str(h, "snippet", mode == 3 || mode == 4 ? hb_obj_id(s) : title);
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    if (mode == 4)
        g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *path = ready(p);
    gboolean sends = mode == 0 || mode == 3;
    if (sends) accept(win, FALSE);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    duplicate_connected(p);
    g_assert_cmpuint(dialog_count(win), ==, 0);
    expect_bytes(p, path, sends ? "# startup" : "");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
    if (other) hb_obj_free(other);
}
static void closed_pending(void)
{
    hb_obj *s = snippet(TRUE, TRUE), *h = host(s);
    HbWindow *win = window(); HbSshPage *p = page(win, h);
    g_autofree char *path = ready(p);
    AdwDialog *old = g_object_ref(dialog(win, FALSE));
    GtkWidget *button = g_object_ref(find_button(GTK_WIDGET(old), _("发送")));
    close_window(win);
    g_object_unref(old);
    g_signal_emit_by_name(button, "clicked"); pump();
    g_autofree char *bytes = NULL;
    g_assert_true(g_file_get_contents(path, &bytes, NULL, NULL));
    g_assert_cmpstr(bytes, ==, "");
    g_object_unref(button); hb_obj_free(h); hb_obj_free(s);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    fixture_dir = g_dir_make_tmp("harbor-startup-XXXXXX", NULL);
    g_assert_nonnull(fixture_dir);
    g_autofree char *script_path = g_build_filename(fixture_dir, "recorder.py", NULL);
    const char *script =
        "import os, sys, tty\n"
        "cmd=os.environ.get('SSH_ORIGINAL_COMMAND','')\n"
        "if cmd:\n"
        " if 'os-release' in cmd: print('ID=ubuntu\\nPRETTY_NAME=Fixture')\n"
        " sys.exit(0)\n"
        "tty.setraw(0)\n"
        "path=os.path.join(os.path.dirname(__file__),'input-'+str(os.getpid()))\n"
        "f=os.open(path,os.O_WRONLY|os.O_CREAT,0o600)\n"
        "os.write(1,('HARBOR_READY_'+str(os.getpid())+'\\r\\n').encode())\n"
        "os.write(1,b'\\r\\n'*32)\n"
        "while True:\n"
        " b=os.read(0,65536)\n"
        " if not b: break\n"
        " os.write(f,b)\n";
    g_assert_true(g_file_set_contents(script_path, script, -1, NULL));
    g_snprintf(sshd.extra_cfg, sizeof sshd.extra_cfg, "ForceCommand /usr/bin/python3 %s\n", script_path);
    int rc = hb_sshd_start(&sshd);
    if (rc == 77) return 77;
    g_assert_cmpint(rc, ==, 0);
    pid_t child = fork();
    g_assert_cmpint(child, >=, 0);
    if (child > 0) {
        int status = 0;
        g_assert_cmpint(waitpid(child, &status, 0), ==, child);
        hb_sshd_stop(&sshd);
        GDir *dir = g_dir_open(fixture_dir, 0, NULL);
        const char *name;
        while (dir && (name = g_dir_read_name(dir))) {
            g_autofree char *path = g_build_filename(fixture_dir, name, NULL);
            g_remove(path);
        }
        if (dir) g_dir_close(dir);
        g_rmdir(fixture_dir); g_free(fixture_dir);
        return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    }
    g_setenv("HARBOR_DATA_DIR", fixture_dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.StartupSnippetTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    hb_obj *k = hb_obj_new("key");
    hb_obj_set_str(k, "name", "Fixture key");
    g_assert_cmpint(hb_vault_create_key(vault(), k, sshd.key, NULL), ==, HB_OK);
    key_id = g_strdup(hb_obj_id(k)); hb_obj_free(k);
    hb_import_result imported = {0};
    g_assert_cmpint(hb_known_import_text(vault(), sshd.khline, &imported), ==, HB_OK);
    hb_import_result_free(&imported);
    g_test_add_data_func("/startup/once-paste-reconnect", GINT_TO_POINTER(0), once_and_reconnect);
    g_test_add_data_func("/startup/once-run-reconnect", GINT_TO_POINTER(1), once_and_reconnect);
    g_test_add_func("/startup/original-target", original_target);
    g_test_add_data_func("/startup/cancel-vars", GINT_TO_POINTER(1), cancelled);
    g_test_add_data_func("/startup/cancel-confirm", GINT_TO_POINTER(0), cancelled);
    g_test_add_data_func("/startup/stale-vars", GINT_TO_POINTER(1), stale_reconnect);
    g_test_add_data_func("/startup/stale-confirm", GINT_TO_POINTER(0), stale_reconnect);
    g_test_add_func("/startup/deleted-pending", deleted_pending);
    g_test_add_func("/startup/closed-pending", closed_pending);
    g_test_add_data_func("/startup/deleted-snippet-before-connected", GINT_TO_POINTER(0), deleted_before_connected);
    g_test_add_data_func("/startup/deleted-host-auto-os", GINT_TO_POINTER(1), deleted_before_connected);
    g_test_add_data_func("/startup/deleted-host-pinned-os", GINT_TO_POINTER(2), deleted_before_connected);
    g_test_add_data_func("/startup/live-host-auto-os", GINT_TO_POINTER(0), live_host_metadata);
    g_test_add_data_func("/startup/live-host-pinned-os", GINT_TO_POINTER(1), live_host_metadata);
    g_test_add_data_func("/startup/legacy-unique-title", GINT_TO_POINTER(0), legacy_startup);
    g_test_add_data_func("/startup/legacy-ambiguous-title", GINT_TO_POINTER(1), legacy_startup);
    g_test_add_data_func("/startup/legacy-explicit-clear", GINT_TO_POINTER(2), legacy_startup);
    g_test_add_data_func("/startup/legacy-live-id", GINT_TO_POINTER(3), legacy_startup);
    g_test_add_data_func("/startup/legacy-deleted-id-not-title", GINT_TO_POINTER(4), legacy_startup);
    g_test_add_data_func("/startup/legacy-canonical-missing", GINT_TO_POINTER(5), legacy_startup);
    int result = g_test_run();
    g_object_unref(app); g_free(key_id);
    return result;
}
