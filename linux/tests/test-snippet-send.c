/* Real GTK pages, dialogs and guarded PTY queues. The test shell records bytes
 * instead of executing them; OSC markers drive the production input detector. */
#include "../src/hb-snippet-send.c"
#include "hb-term-page.h"
#include <glib/gstdio.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static char *fixture_dir, *fixture_shell;
static GHashTable *records;
static guint sequence, guarded_attempts, guarded_accepted;
static guint invalidate_on_attempt;
static gboolean fail_extraction, fail_render;
hb_err __real_hb_snippet_vars_checked(const char *, char ***, char ***, size_t *);
hb_err __wrap_hb_snippet_vars_checked(const char *body, char ***names, char ***defaults,
                                     size_t *count)
{
    if (fail_extraction) {
        fail_extraction = FALSE;
        *names = NULL; *defaults = NULL; *count = 0;
        return HB_ERR_NOMEM;
    }
    return __real_hb_snippet_vars_checked(body, names, defaults, count);
}
char *__real_hb_snippet_render(const char *, const char *const *, const char *const *, size_t);
char *__wrap_hb_snippet_render(const char *body, const char *const *names,
                              const char *const *values, size_t count)
{
    if (fail_render) { fail_render = FALSE; return NULL; }
    return __real_hb_snippet_render(body, names, values, count);
}

hb_session *__real_hb_session_new_local_vt(const hb_pty_opts *, hb_vt *, int);
hb_session *__wrap_hb_session_new_local_vt(const hb_pty_opts *opts, hb_vt *reuse, int lines)
{
    g_autofree char *path = g_strdup_printf("%s/input-%u", fixture_dir, ++sequence);
    g_autofree char *env = g_strconcat("HARBOR_INPUT_RECORD=", path, NULL);
    const char *extras[] = {env, NULL};
    hb_pty_opts local = *opts;
    local.shell = fixture_shell; local.command = NULL; local.env_extra = extras;
    hb_session *s = __real_hb_session_new_local_vt(&local, reuse, lines);
    g_assert_nonnull(s);
    g_hash_table_replace(records, s, g_strdup(path));
    return s;
}
bool __real_hb_session_paste_guarded(hb_session *, hb_input_snapshot, const char *, bool);
bool __wrap_hb_session_paste_guarded(hb_session *s, hb_input_snapshot snapshot,
                                   const char *text, bool run)
{
    guarded_attempts++;
    if (invalidate_on_attempt == guarded_attempts) {
        invalidate_on_attempt = 0;
        const char *busy = "\033]133;C\007";
        hb_vt_feed(hb_session_vt(s), busy, strlen(busy));
    }
    gboolean ok = __real_hb_session_paste_guarded(s, snapshot, text, run);
    if (ok) guarded_accepted++;
    return ok;
}
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 100000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static GtkWidget *find_class(GtkWidget *w, const char *css)
{
    if (gtk_widget_has_css_class(w, css)) return w;
    for (GtkWidget *ch=gtk_widget_get_first_child(w); ch; ch=gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_class(ch, css);
        if (found) return found;
    }
    return NULL;
}
static void capture(HbWindow *win, const char *name)
{
    const char *dir = g_getenv("HARBOR_TEST_SCREENSHOTS");
    if (!dir) return;
    g_assert_cmpint(g_mkdir_with_parents(dir, 0700), ==, 0);
    GtkWidget *widget = GTK_WIDGET(win);
    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot,
        gtk_widget_get_width(widget), gtk_widget_get_height(widget));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    GdkTexture *texture = gsk_renderer_render_texture(
        gtk_native_get_renderer(GTK_NATIVE(win)), node, NULL);
    g_autofree char *path = g_build_filename(dir, name, NULL);
    g_assert_true(gdk_texture_save_to_png(texture, path));
    g_object_unref(texture); gsk_render_node_unref(node); g_object_unref(paintable);
}
static GtkWidget *find_button(GtkWidget *w, const char *label)
{
    if (GTK_IS_BUTTON(w) && !g_strcmp0(gtk_button_get_label(GTK_BUTTON(w)), label)) return w;
    for (GtkWidget *ch=gtk_widget_get_first_child(w); ch; ch=gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_button(ch, label);
        if (found) return found;
    }
    return NULL;
}
static HbTerminal *terminal(GtkWidget *page)
{ return hb_session_page_terminal(HB_SESSION_PAGE(page)); }
static hb_session *session(GtkWidget *page)
{ return hb_terminal_get_session(terminal(page)); }
static void state(GtkWidget *page, hb_input_state expected)
{
    hb_vt *vt = hb_session_vt(session(page));
    const char *mark = expected == HB_INPUT_IDLE ? "\r\033[2K\033]133;A\007\033]133;B\007"
                    : expected == HB_INPUT_BUSY ? "\033]133;C\007" : "\r\033[2KPassword: ";
    hb_vt_feed(vt, mark, strlen(mark));
    g_assert_cmpint(hb_session_input_state(session(page)).state, ==, expected);
}
static GtkWidget *new_page(void)
{
    GtkWidget *page = hb_term_page_new_local(hb_store_default());
    const char *path = g_hash_table_lookup(records, session(page));
    gint64 until = g_get_monotonic_time() + 3000000;
    while (!g_file_test(path, G_FILE_TEST_EXISTS) && g_get_monotonic_time() < until) pump();
    g_assert_true(g_file_test(path, G_FILE_TEST_EXISTS));
    pump();
    g_assert_cmpint(hb_session_input_state(session(page)).state, ==, HB_INPUT_UNKNOWN);
    return page;
}
static HbWindow *new_window(GtkWidget *page)
{
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    hb_window_add_tab(win, "first", "first", "terminal", page, TRUE, TRUE);
    gtk_window_set_default_size(GTK_WINDOW(win), 800, 700);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static void close_window(HbWindow *win)
{
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win); pump();
}
static hb_obj *snippet(const char *body, gboolean run)
{
    hb_obj *s = hb_obj_new("snippet");
    hb_obj_set_str(s, "title", "Fixture"); hb_obj_set_str(s, "body", body);
    hb_obj_set_bool(s, "run", run);
    g_assert_cmpint(hb_vault_put(hb_store_vault(hb_store_default()), s), ==, HB_OK);
    return s;
}
static void send(HbWindow *win, hb_obj *snip)
{ hb_snippet_send(GTK_WIDGET(win), hb_store_default(), hb_obj_id(snip)); pump(); }
static AdwDialog *dialog(HbWindow *win, gboolean confirm)
{
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    g_assert_cmpstr(adw_dialog_get_title(dlg), ==, confirm ? _("确认 Snippet 目标") : _("填写变量"));
    g_assert_cmpint(gtk_widget_get_width(adw_dialog_get_child(dlg)), ==, 520);
    GtkWidget *title = find_class(GTK_WIDGET(dlg), "hb-modal-title");
    g_assert_nonnull(title);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(title)), ==, adw_dialog_get_title(dlg));
    g_assert_cmpint(gtk_widget_get_width(title), >, 0);
    g_assert_cmpint(gtk_widget_get_height(title), >, 0);
    return dlg;
}
static void accept(AdwDialog *dlg)
{
    GtkWidget *button = find_button(GTK_WIDGET(dlg), _("发送"));
    g_assert_nonnull(button);
    g_signal_emit_by_name(button, "clicked"); pump();
}
static void expect_bytes(const char *path, const char *expected)
{
    pump();
    g_autofree char *bytes = NULL; gsize len;
    g_assert_true(g_file_get_contents(path, &bytes, &len, NULL));
    g_assert_cmpmem(bytes, len, expected, strlen(expected));
}
static void normal_delivery(gconstpointer data)
{
    gboolean run = GPOINTER_TO_INT(data);
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# {{value=default}}", run);
    hb_vt_feed(hb_session_vt(session(page)), "\033[?2004h", 8);
    send(win, s);
    AdwDialog *dlg = dialog(win, FALSE);
    VarCtx *v = g_object_get_data(G_OBJECT(dlg), "snippet-send");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(v->entries[0])), ==, "default");
    gtk_editable_set_text(GTK_EDITABLE(v->entries[0]), "hello");
    pump();
    if (!run) capture(win, "snippet-variables.png");
    accept(dlg);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    expect_bytes(path, run ? "\033[200~# hello\033[201~\r" : "\033[200~# hello\033[201~");
    /* Variable memory is reused, but still requires a fresh activation. */
    send(win, s); dlg = dialog(win, FALSE);
    v = g_object_get_data(G_OBJECT(dlg), "snippet-send");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(v->entries[0])), ==, "hello");
    adw_dialog_force_close(dlg); pump();
    expect_bytes(path, run ? "\033[200~# hello\033[201~\r" : "\033[200~# hello\033[201~");
    close_window(win); hb_obj_free(s);
}
static void confirmation(gconstpointer data)
{
    hb_input_state input = GPOINTER_TO_INT(data);
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    if (input != HB_INPUT_UNKNOWN) state(page, input);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# check", TRUE);
    send(win, s);
    AdwDialog *dlg = dialog(win, TRUE);
    g_assert_true(adw_dialog_get_focus(dlg) == find_button(GTK_WIDGET(dlg), _("取消")));
    expect_bytes(path, "");
    /* Repeated actions on a retained button must not deliver twice. */
    GtkWidget *ok = g_object_ref(find_button(GTK_WIDGET(dlg), _("发送")));
    accept(dlg);
    g_signal_emit_by_name(ok, "clicked"); pump();
    expect_bytes(path, "# check\r");
    g_object_unref(ok);
    close_window(win); hb_obj_free(s);
}
static void stale_target(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    g_autofree char *path = g_strdup(g_hash_table_lookup(records, session(page)));
    hb_obj *s = snippet("# {{v=test}}", TRUE);
    send(win, s);
    AdwDialog *dlg = g_object_ref(dialog(win, FALSE));
    hb_session *replacement = NULL;
    switch (mode) {
    case 0: { /* Close the owning tab and free its session while dialog lives. */
        hb_window_close_tab(win, "first"); break;
    }
    case 1: { /* Same-pointer rebinding is stale too. */
        hb_terminal_set_session(terminal(page), session(page)); break;
    }
    case 2: {
        hb_pty_opts opts = {0};
        replacement = __wrap_hb_session_new_local_vt(&opts, NULL, 100);
        hb_terminal_set_session(terminal(page), replacement); break;
    }
    case 3: {
        GtkWidget *other = new_page();
        hb_window_add_tab(win, "other", "other", "terminal", other, TRUE, TRUE);
        hb_window_switch_tab(win, "first"); break;
    }
    case 4: state(page, HB_INPUT_BUSY); state(page, HB_INPUT_IDLE); break;
    case 5: hb_terminal_set_offline_capture(terminal(page), TRUE); break;
    case 6: hb_session_close(session(page)); break;
    }
    guint before = guarded_attempts;
    accept(dlg);
    g_assert_cmpuint(guarded_attempts, ==, before);
    expect_bytes(path, "");
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_object_unref(dlg);
    close_window(win);
    if (replacement) hb_session_free(replacement);
    hb_obj_free(s);
}
static void stale_record(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# {{v=test}}", FALSE);
    send(win, s);
    AdwDialog *dlg = dialog(win, FALSE);
    if (mode == 0) {
        g_assert_cmpint(hb_vault_delete(hb_store_vault(hb_store_default()), hb_obj_id(s)), ==, HB_OK);
    } else {
        sqlite3 *db = NULL;
        g_autofree char *dbpath = g_build_filename(fixture_dir, "vault.db", NULL);
        g_assert_cmpint(sqlite3_open(dbpath, &db), ==, SQLITE_OK);
        char *sql = sqlite3_mprintf(mode == 1 ? "UPDATE objects SET type='host' WHERE id=%Q"
            : "DELETE FROM objects WHERE id=%Q", hb_obj_id(s));
        g_assert_cmpint(sqlite3_exec(db, sql, NULL, NULL, NULL), ==, SQLITE_OK);
        sqlite3_free(sql); sqlite3_close(db);
    }
    guint before = guarded_attempts;
    accept(dlg);
    g_assert_cmpuint(guarded_attempts, ==, before);
    expect_bytes(path, "");
    send(win, s); /* Tombstones/wrong types are also refused at the entry point. */
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    expect_bytes(path, "");
    close_window(win); hb_obj_free(s);
}
static void renamed_snapshot(void)
{
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# {{v=original}}", FALSE);
    send(win, s);
    AdwDialog *dlg = dialog(win, FALSE);
    hb_obj_set_str(s, "title", "Renamed snippet");
    hb_obj_set_str(s, "body", "# changed command");
    hb_obj_set_bool(s, "run", TRUE);
    g_assert_cmpint(hb_vault_put(hb_store_vault(hb_store_default()), s), ==, HB_OK);
    accept(dlg);
    /* Live ID is unchanged. An open request keeps its original body/run snapshot,
     * rather than silently replacing the command the user activated. */
    expect_bytes(path, "# original");
    send(win, s);
    expect_bytes(path, "# original# changed command\r");
    close_window(win); hb_obj_free(s);
}
static void preparation_failure(void)
{
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# {{v=retry}}", TRUE);
    guint before = guarded_attempts;
    fail_extraction = TRUE;
    send(win, s);
    g_assert_false(fail_extraction);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_assert_cmpuint(guarded_attempts, ==, before);
    expect_bytes(path, "");
    send(win, s);
    AdwDialog *dlg = dialog(win, FALSE);
    VarCtx *v = g_object_get_data(G_OBJECT(dlg), "snippet-send");
    GtkEditable *entry = GTK_EDITABLE(v->entries[0]);
    gtk_editable_set_text(entry, "retry");
    gtk_widget_grab_focus(GTK_WIDGET(entry)); pump();
    gtk_editable_select_region(entry, 1, 4);
    int initial_start, initial_end;
    g_assert_true(gtk_editable_get_selection_bounds(entry, &initial_start, &initial_end));
    g_assert_cmpint(initial_start, ==, 1); g_assert_cmpint(initial_end, ==, 4);
    fail_render = TRUE;
    g_signal_emit_by_name(v->ok, "clicked");
    g_assert_true(gtk_editable_get_selection_bounds(entry, &initial_start, &initial_end));
    pump();
    g_assert_false(fail_render);
    g_assert_true(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == dlg);
    g_assert_true(gtk_widget_get_visible(v->error));
    g_assert_cmpstr(gtk_editable_get_text(entry), ==, "retry");
    int start, end;
    g_assert_true(gtk_editable_get_selection_bounds(entry, &start, &end));
    g_assert_cmpint(start, ==, 1); g_assert_cmpint(end, ==, 4);
    g_assert_cmpuint(guarded_attempts, ==, before);
    expect_bytes(path, "");
    capture(win, "snippet-prepare-error.png");
    accept(dlg);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    expect_bytes(path, "# retry\r");
    close_window(win); hb_obj_free(s);
}

static void paste_history(void)
{
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    hb_session *sess = session(page);
    hb_session_set_history(sess, TRUE);
    hb_vault *vault = hb_store_vault(hb_store_default());
    const char *path = g_hash_table_lookup(records, sess);
    hb_session_paste(sess, "echo ");
    expect_bytes(path, "echo ");
    hb_vt_feed(hb_session_vt(sess), "echo ", 5);
    hb_obj *s = snippet("HB_SNIPPET_HISTORY", FALSE);
    send(win, s);
    accept(dialog(win, TRUE)); /* Unknown state without OSC shell integration. */
    expect_bytes(path, "echo HB_SNIPPET_HISTORY");
    char **commands = NULL; size_t count = 0;
    g_assert_cmpint(hb_vault_history_search(vault, "HB_SNIPPET_HISTORY", 10,
                                           &commands, &count), ==, HB_OK);
    g_assert_cmpuint(count, ==, 0);
    hb_strfreev(commands, count);
    /* Simulate the echo, then the user's later Return through the real session
     * and terminal event dispatch. The temporary Vault must get the whole line. */
    hb_vt_feed(hb_session_vt(sess), "HB_SNIPPET_HISTORY", strlen("HB_SNIPPET_HISTORY"));
    hb_session_key(sess, HB_KEY_ENTER, 0); pump();
    expect_bytes(path, "echo HB_SNIPPET_HISTORY\r");
    commands = NULL; count = 0;
    g_assert_cmpint(hb_vault_history_search(vault, "HB_SNIPPET_HISTORY", 10,
                                           &commands, &count), ==, HB_OK);
    g_assert_cmpuint(count, ==, 1);
    g_assert_cmpstr(commands[0], ==, "echo HB_SNIPPET_HISTORY");
    hb_strfreev(commands, count);
    close_window(win); hb_obj_free(s);
}

static void startup_target(void)
{
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    const char *path = g_hash_table_lookup(records, session(page));
    hb_obj *s = snippet("# {{v=startup}}", TRUE);
    hb_snippet_send_to_session(page, session(page), hb_store_default(), hb_obj_id(s));
    pump();
    AdwDialog *dlg = dialog(win, FALSE);
    GtkWidget *other = new_page();
    hb_window_add_tab(win, "other", "other", "terminal", other, TRUE, TRUE);
    accept(dlg);
    expect_bytes(path, "# startup\r");
    expect_bytes(g_hash_table_lookup(records, session(other)), "");
    hb_snippet_send_to_session(page, session(page), hb_store_default(), hb_obj_id(s));
    pump(); dlg = dialog(win, FALSE);
    hb_terminal_set_session(terminal(page), session(page));
    accept(dlg);
    expect_bytes(path, "# startup\r");
    close_window(win); hb_obj_free(s);
}
static void broadcast(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    GtkWidget *one = new_page(), *two = new_page();
    GtkWidget *workspace = hb_workspace_new(hb_store_default());
    HbWorkspace *ws = HB_WORKSPACE(workspace);
    hb_workspace_seed(ws, one);
    hb_workspace_add_pane(ws, two, GTK_ORIENTATION_HORIZONTAL, .5);
    HbWindow *win = new_window(workspace);
    state(one, HB_INPUT_IDLE); state(two, HB_INPUT_IDLE);
    g_autofree char *path1 = g_strdup(g_hash_table_lookup(records, session(one)));
    g_autofree char *path2 = g_strdup(g_hash_table_lookup(records, session(two)));
    hb_vt_feed(hb_session_vt(session(one)), "\033[?2004h", 8);
    GtkWidget *bc = find_button(workspace, _("广播"));
    g_assert_nonnull(bc); g_signal_emit_by_name(bc, "clicked");
    g_signal_emit_by_name(terminal(one), "title-changed", "build <prod> & logs");
    g_signal_emit_by_name(terminal(two), "title-changed", "deploy <stage>");
    hb_obj *s = snippet("# {{v=broadcast}}", TRUE);
    send(win, s); accept(dialog(win, FALSE));
    AdwDialog *dlg = dialog(win, TRUE);
    GtkWidget *msg = find_class(GTK_WIDGET(dlg), "hb-modal-msg");
    g_assert_true(GTK_IS_LABEL(msg));
    g_assert_false(gtk_label_get_use_markup(GTK_LABEL(msg)));
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(msg)), "build <prod> & logs"));
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(msg)), "deploy <stage>"));
    if (!mode) capture(win, "snippet-broadcast-confirm.png");
    guint before = guarded_attempts;
    switch (mode) {
    case 1: { /* Adding then removing a pane cannot restore an old approval. */
        GtkWidget *third = new_page();
        hb_workspace_add_pane(ws, third, GTK_ORIENTATION_VERTICAL, .5);
        hb_workspace_close_page(ws, third); break;
    }
    case 2: g_signal_emit_by_name(bc, "clicked"); g_signal_emit_by_name(bc, "clicked"); break;
    case 3: state(two, HB_INPUT_SENSITIVE); break;
    case 4: hb_workspace_close_page(ws, two); break;
    case 5: hb_vault_delete(hb_store_vault(hb_store_default()), hb_obj_id(s)); break;
    case 6: invalidate_on_attempt = guarded_attempts + 2; break;
    }
    accept(dlg);
    expect_bytes(path1, mode == 0 || mode == 6 ? "\033[200~# broadcast\033[201~\r" : "");
    expect_bytes(path2, mode ? "" : "# broadcast\r");
    g_assert_cmpuint(guarded_attempts - before, ==, mode == 0 || mode == 6 ? 2 : 0);
    g_assert_cmpuint(invalidate_on_attempt, ==, 0);
    close_window(win); hb_obj_free(s);
}
static void workspace_focus(void)
{
    GtkWidget *one = new_page(), *two = new_page();
    HbWorkspace *ws = HB_WORKSPACE(hb_workspace_new(hb_store_default()));
    hb_workspace_seed(ws, one); hb_workspace_add_pane(ws, two, GTK_ORIENTATION_HORIZONTAL, .5);
    HbWindow *win = new_window(GTK_WIDGET(ws));
    state(one, HB_INPUT_IDLE); state(two, HB_INPUT_IDLE);
    hb_obj *s = snippet("# {{v=focus}}", FALSE);
    send(win, s); AdwDialog *dlg = dialog(win, FALSE);
    hb_workspace_move_focus(ws, 0); hb_workspace_move_focus(ws, 1);
    g_assert_true(hb_workspace_focused_page(ws) == two);
    accept(dlg);
    expect_bytes(g_hash_table_lookup(records, session(one)), "");
    expect_bytes(g_hash_table_lookup(records, session(two)), "");
    close_window(win); hb_obj_free(s);
}
static void refused_input(void)
{
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_SENSITIVE);
    hb_obj *s = snippet("# safe", TRUE);
    send(win, s);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    expect_bytes(g_hash_table_lookup(records, session(page)), "");
    state(page, HB_INPUT_IDLE);
    invalidate_on_attempt = guarded_attempts + 1; /* Change between UI validation and enqueue. */
    guint accepted = guarded_accepted;
    send(win, s);
    g_assert_cmpuint(invalidate_on_attempt, ==, 0);
    g_assert_cmpuint(guarded_accepted, ==, accepted);
    expect_bytes(g_hash_table_lookup(records, session(page)), "");
    close_window(win); hb_obj_free(s);
}
static void disposed_dialog(gconstpointer data)
{
    gboolean dispose = GPOINTER_TO_INT(data);
    GtkWidget *page = new_page();
    HbWindow *win = new_window(page);
    state(page, HB_INPUT_IDLE);
    g_autofree char *path = g_strdup(g_hash_table_lookup(records, session(page)));
    hb_obj *s = snippet("# {{v=cancel}}", TRUE);
    send(win, s);
    AdwDialog *dlg = g_object_ref(dialog(win, FALSE));
    GtkWidget *ok = g_object_ref(find_button(GTK_WIDGET(dlg), _("发送")));
    GtkWidget *cancel = g_object_ref(find_button(GTK_WIDGET(dlg), _("取消")));
    guint before = guarded_attempts;
    if (dispose) gtk_window_destroy(GTK_WINDOW(win));
    else adw_dialog_force_close(dlg);
    pump(); g_object_unref(dlg);
    g_signal_emit_by_name(ok, "clicked");
    g_signal_emit_by_name(cancel, "clicked"); pump();
    g_assert_cmpuint(guarded_attempts, ==, before);
    expect_bytes(path, "");
    g_object_unref(ok); g_object_unref(cancel);
    close_window(win); hb_obj_free(s);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    fixture_dir = g_dir_make_tmp("harbor-snippet-send-XXXXXX", NULL);
    fixture_shell = g_build_filename(fixture_dir, "bash", NULL);
    const char *script =
        "#!/usr/bin/python3\nimport os, termios\n"
        "a=termios.tcgetattr(0)\n"
        "a[0] &= ~(termios.ICRNL|termios.INLCR|termios.IGNCR)\n"
        "a[3] &= ~(termios.ECHO|termios.ICANON)\n"
        "a[6][termios.VMIN]=1\n"
        "termios.tcsetattr(0,termios.TCSANOW,a)\n"
        "f=os.open(os.environ['HARBOR_INPUT_RECORD'],os.O_WRONLY|os.O_CREAT,0o600)\n"
        "os.write(1,b'fixture> ')\n"
        "while True:\n"
        " b=os.read(0,65536)\n"
        " if not b: break\n"
        " os.write(f,b)\n";
    g_assert_true(g_file_set_contents(fixture_shell, script, -1, NULL));
    g_assert_cmpint(g_chmod(fixture_shell, 0700), ==, 0);
    records = g_hash_table_new_full(g_direct_hash, g_direct_equal, NULL, g_free);
    g_setenv("HARBOR_DATA_DIR", fixture_dir, TRUE);
    adw_init(); hb_core_init();
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.SnippetSendTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_data_func("/snippet-send/paste", GINT_TO_POINTER(0), normal_delivery);
    g_test_add_data_func("/snippet-send/run", GINT_TO_POINTER(1), normal_delivery);
    g_test_add_data_func("/snippet-send/busy-confirmation", GINT_TO_POINTER(HB_INPUT_BUSY), confirmation);
    g_test_add_data_func("/snippet-send/unknown-confirmation", GINT_TO_POINTER(HB_INPUT_UNKNOWN), confirmation);
    const char *modes[] = {"closed-tab","same-session-rebound","replacement","tab-away-back","input-away-back","offline","ended"};
    for (guint i=0; i<G_N_ELEMENTS(modes); i++) {
        g_autofree char *name = g_strconcat("/snippet-send/", modes[i], NULL);
        g_test_add_data_func(name, GINT_TO_POINTER(i), stale_target);
    }
    g_test_add_data_func("/snippet-send/deleted", GINT_TO_POINTER(0), stale_record);
    g_test_add_data_func("/snippet-send/wrong-type", GINT_TO_POINTER(1), stale_record);
    g_test_add_data_func("/snippet-send/missing", GINT_TO_POINTER(2), stale_record);
    g_test_add_func("/snippet-send/startup", startup_target);
    g_test_add_func("/snippet-send/paste-history", paste_history);
    g_test_add_func("/snippet-send/preparation-failure", preparation_failure);
    g_test_add_func("/snippet-send/renamed-snapshot", renamed_snapshot);
    const char *bc_modes[] = {"delivery","membership-away-back","toggle-away-back","sensitive","closed-pane","deleted","partial"};
    for (guint i=0; i<G_N_ELEMENTS(bc_modes); i++) {
        g_autofree char *name = g_strconcat("/snippet-send/broadcast/", bc_modes[i], NULL);
        g_test_add_data_func(name, GINT_TO_POINTER(i), broadcast);
    }
    g_test_add_func("/snippet-send/workspace-focus", workspace_focus);
    g_test_add_func("/snippet-send/refused-input", refused_input);
    g_test_add_data_func("/snippet-send/cancelled-controls", GINT_TO_POINTER(0), disposed_dialog);
    g_test_add_data_func("/snippet-send/disposed-controls", GINT_TO_POINTER(1), disposed_dialog);
    int result = g_test_run();
    g_object_unref(app); g_hash_table_unref(records);
    GDir *files = g_dir_open(fixture_dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(fixture_dir, name, NULL); g_unlink(path);
    }
    g_dir_close(files); g_rmdir(fixture_dir); g_free(fixture_dir); g_free(fixture_shell);
    return result;
}
