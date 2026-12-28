/* Real GTK monitor, SSH page and connection controller. Only the SSH worker
 * constructor is replaced by a local PTY; options still come from the Vault. */
#include "../src/hb-ssh-page.c"
#include "hb-term-page.h"
#include <glib/gstdio.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static guint ssh_calls;
static char *attempt_label;
hb_session *__wrap_hb_session_new_ssh(const hb_ssh_opts *opts, int rows, int cols, int scrollback)
{
    ssh_calls++;
    g_free(attempt_label);
    attempt_label = g_strdup(opts->target.label);
    hb_pty_opts local = {.rows=rows, .cols=cols};
    return hb_session_new_local_vt(&local, opts->reuse_vt, scrollback);
}
/* The real guarded queue is exercised with a harmless comment. Never install
 * shell files on the developer machine from these PTY-backed SSH fixtures. */
static guint installer_writes, installer_accepted;
void __real_hb_session_write(hb_session *s, const char *data, size_t len);
bool __real_hb_session_write_guarded(hb_session *s, hb_input_snapshot expected,
                                    const char *data, size_t len);
void __wrap_hb_session_write(hb_session *s, const char *data, size_t len)
{
    if (g_strstr_len(data, len, "HARBOR_SI_EOF")) {
        installer_writes++; installer_accepted++;
        return;
    }
    __real_hb_session_write(s, data, len);
}
bool __wrap_hb_session_write_guarded(hb_session *s, hb_input_snapshot expected,
                                    const char *data, size_t len)
{
    if (!g_strstr_len(data, len, "HARBOR_SI_EOF"))
        return __real_hb_session_write_guarded(s, expected, data, len);
    installer_writes++;
    const char comment[] = "# installer fixture\n";
    gboolean accepted = __real_hb_session_write_guarded(s, expected, comment, sizeof comment - 1);
    if (accepted) installer_accepted++;
    return accepted;
}
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 150000;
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
static GtkWidget *find_switch(GtkWidget *w)
{
    if (GTK_IS_SWITCH(w)) return w;
    for (GtkWidget *ch=gtk_widget_get_first_child(w); ch; ch=gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_switch(ch);
        if (found) return found;
    }
    return NULL;
}
static HbWindow *window_for(GtkWidget *page)
{
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    hb_window_add_tab(win, "fixture", "fixture", "terminal", page, TRUE, TRUE);
    hb_session_page_attach_tab(HB_SESSION_PAGE(page), GTK_WIDGET(win), "fixture");
    gtk_window_set_default_size(GTK_WINDOW(win), 700, 680);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static AdwDialog *open_watch(HbWindow *win, GtkWidget *page, const char *host)
{
    g_test_message("opening monitor: %.80s", host);
    g_signal_emit_by_name(hb_session_page_watch_button(HB_SESSION_PAGE(page)), "clicked");
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    pump();
    g_autofree char *expected = g_strdup_printf(_("会话监控 · %s"), host);
    GtkWidget *title = find_class(GTK_WIDGET(dlg), "hb-modal-title");
    g_assert_true(GTK_IS_LABEL(title));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(title)), ==, expected);
    g_assert_cmpstr(adw_dialog_get_title(dlg), ==, expected);
    g_assert_false(gtk_label_get_use_markup(GTK_LABEL(title)));
    return dlg;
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
static void close_dialog(AdwDialog *dlg)
{
    g_test_message("closing monitor");
    g_object_ref(dlg);
    adw_dialog_force_close(dlg); pump();
    g_object_unref(dlg);
}
static void close_window(HbWindow *win)
{
    g_test_message("closing window");
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    g_test_message("window closed");
}
static void ssh_attempt_identity(void)
{
    HbStore *store = hb_store_default();
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "build & deploy <prod>");
    hb_obj_set_str(host, "address", "target.invalid");
    hb_obj_set_str(host, "user", "fixture");
    hb_obj_set_str(host, "auth", "ask");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), host), ==, HB_OK);
    /* The onboarding object can predate the actual connection options. */
    hb_obj *old = hb_obj_copy(host);
    hb_obj_set_str(old, "name", "Onboarding only");
    guint calls = ssh_calls;
    HbSshPage *page = HB_SSH_PAGE(hb_ssh_page_new(store, old));
    HbWindow *win = window_for(GTK_WIDGET(page));
    g_assert_cmpuint(ssh_calls, ==, calls + 1);
    g_assert_cmpstr(attempt_label, ==, "build & deploy <prod>");
    hb_sess_event connected = {.type=HB_SESS_EV_CONNECTED};
    g_assert_true(hb_conn_ctl_handle_event(page->ctl, &connected));
    g_signal_emit_by_name(page->term, "title-changed", "remote OSC title");
    AdwDialog *dlg = open_watch(win, GTK_WIDGET(page), "build & deploy <prod>");
    capture(win, "watch-ssh.png");
    GtkSwitch *master = GTK_SWITCH(find_switch(GTK_WIDGET(dlg)));
    g_assert_true(gtk_switch_get_active(master));
    hb_session *original = hb_ssh_page_session(page);
    gtk_switch_set_active(master, FALSE);
    g_assert_false(page->watch_on);
    g_assert_true(hb_ssh_page_session(page) == original);
    close_dialog(dlg);
    hb_obj_set_str(host, "name", "next connection");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), host), ==, HB_OK);
    dlg = open_watch(win, GTK_WIDGET(page), "build & deploy <prod>");
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(find_switch(GTK_WIDGET(dlg)))));
    close_dialog(dlg);
    start_connect(page, FALSE);
    g_assert_cmpuint(ssh_calls, ==, calls + 2);
    dlg = open_watch(win, GTK_WIDGET(page), "next connection");
    close_dialog(dlg);
    hb_obj_set_str(host, "name", "");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), host), ==, HB_OK);
    start_connect(page, FALSE);
    dlg = open_watch(win, GTK_WIDGET(page), "target.invalid");
    close_dialog(dlg);
    /* A failed new attempt must not retain the old target's display identity. */
    g_assert_cmpint(hb_vault_delete(hb_store_vault(store), hb_obj_id(host)), ==, HB_OK);
    start_connect(page, FALSE);
    dlg = open_watch(win, GTK_WIDGET(page), "Onboarding only");
    close_dialog(dlg);
    close_window(win);
    hb_obj_free(old); hb_obj_free(host);
}
static void local_identity(void)
{
    GtkWidget *page = hb_term_page_new_local(hb_store_default());
    HbWindow *win = window_for(page);
    g_signal_emit_by_name(hb_session_page_terminal(HB_SESSION_PAGE(page)),
                          "title-changed", "untrusted local title");
    AdwDialog *dlg = open_watch(win, page, _("本地"));
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(find_switch(GTK_WIDGET(dlg)))));
    capture(win, "watch-local.png");
    close_dialog(dlg); close_window(win);
}
static void long_onboarding_title(void)
{
    hb_obj *host = hb_obj_new("host");
    GString *name = g_string_new("Long fixture ");
    for (guint i=0; i<40; i++) g_string_append(name, "deployment-cluster/");
    hb_obj_set_str(host, "name", name->str);
    /* Absent from Vault: no worker, so the onboarding label is the fallback. */
    guint calls = ssh_calls;
    GtkWidget *page = hb_ssh_page_new(hb_store_default(), host);
    HbWindow *win = window_for(page);
    g_assert_cmpuint(ssh_calls, ==, calls);
    g_assert_cmpint(gtk_widget_get_width(GTK_WIDGET(win)), <=, 960);
    AdwDialog *dlg = open_watch(win, page, name->str);
    GtkWidget *title = find_class(GTK_WIDGET(dlg), "hb-modal-title");
    g_assert_cmpint(gtk_label_get_ellipsize(GTK_LABEL(title)), ==, PANGO_ELLIPSIZE_END);
    g_assert_true(gtk_label_get_single_line_mode(GTK_LABEL(title)));
    g_assert_true(pango_layout_is_ellipsized(gtk_label_get_layout(GTK_LABEL(title))));
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(title, GTK_WIDGET(win), &bounds));
    g_assert_cmpfloat(bounds.origin.x, >=, 0);
    g_assert_cmpfloat(bounds.origin.x + bounds.size.width, <=, gtk_widget_get_width(GTK_WIDGET(win)));
    g_assert_cmpstr(gtk_widget_get_tooltip_text(title), ==, adw_dialog_get_title(dlg));
    capture(win, "watch-long.png");
    close_dialog(dlg); close_window(win);
    g_string_free(name, TRUE); hb_obj_free(host);
}
static GtkWidget *find_type(GtkWidget *w, GType type)
{
    if (G_TYPE_CHECK_INSTANCE_TYPE(w, type)) return w;
    for (GtkWidget *ch=gtk_widget_get_first_child(w); ch; ch=gtk_widget_get_next_sibling(ch)) {
        GtkWidget *found = find_type(ch, type);
        if (found) return found;
    }
    return NULL;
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
static void closed_controls(void)
{
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "lifetime");
    HbSshPage *page = HB_SSH_PAGE(hb_ssh_page_new(hb_store_default(), host));
    HbWindow *win = window_for(GTK_WIDGET(page));
    AdwDialog *dlg = g_object_ref(open_watch(win, GTK_WIDGET(page), "lifetime"));
    gtk_expander_set_expanded(GTK_EXPANDER(find_type(GTK_WIDGET(dlg), GTK_TYPE_EXPANDER)), TRUE);
    pump();
    GtkWidget *master = g_object_ref(find_switch(GTK_WIDGET(dlg)));
    GtkWidget *tester = g_object_ref(find_button(GTK_WIDGET(dlg), _("规则测试器")));
    GtkTextBuffer *buf = g_object_ref(gtk_text_view_get_buffer(
        GTK_TEXT_VIEW(find_type(GTK_WIDGET(dlg), GTK_TYPE_TEXT_VIEW))));
    close_dialog(dlg);
    /* Closed dialogs and separately retained controls must be inert. */
    g_assert_false(g_signal_has_handler_pending(tester,
        g_signal_lookup("clicked", GTK_TYPE_BUTTON), 0, TRUE));
    gtk_switch_set_active(GTK_SWITCH(master), FALSE);
    g_assert_true(page->watch_on);
    gtk_text_buffer_set_text(buf, "invalid rule", -1);
    g_signal_emit_by_name(tester, "clicked");
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    g_object_run_dispose(G_OBJECT(dlg));
    g_object_run_dispose(G_OBJECT(dlg));
    g_object_unref(dlg);
    gtk_switch_set_active(GTK_SWITCH(master), TRUE);
    gtk_text_buffer_set_text(buf, "still invalid", -1);
    g_signal_emit_by_name(tester, "clicked");
    g_object_unref(master); g_object_unref(tester); g_object_unref(buf);
    close_window(win); hb_obj_free(host);
}
static void closed_children(void)
{
    GtkWidget *page = hb_term_page_new_local(hb_store_default());
    HbWindow *win = window_for(page);
    AdwDialog *parent = open_watch(win, page, _("本地"));
    gtk_expander_set_expanded(GTK_EXPANDER(find_type(GTK_WIDGET(parent), GTK_TYPE_EXPANDER)), TRUE);
    pump();
    const char *entries[] = { _("规则测试器"), _("安装 shell 集成…") };
    const char *actions[] = { _("测试"), _("安装") };
    for (guint i=0; i<G_N_ELEMENTS(entries); i++) {
        GtkWidget *entry = find_button(GTK_WIDGET(parent), entries[i]);
        g_assert_nonnull(entry);
        g_signal_emit_by_name(entry, "clicked"); pump();
        AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
        g_assert_true(dlg != parent);
        g_object_ref(dlg);
        if (i == 1) {
            GtkDropDown *shells = GTK_DROP_DOWN(find_type(GTK_WIDGET(dlg), GTK_TYPE_DROP_DOWN));
            GListModel *model = gtk_drop_down_get_model(shells);
            g_assert_cmpuint(g_list_model_get_n_items(model), ==, 3);
            const char *names[] = {"bash", "zsh", "fish"};
            for (guint j = 0; j < G_N_ELEMENTS(names); j++) {
                g_assert_cmpstr(gtk_string_list_get_string(GTK_STRING_LIST(model), j), ==, names[j]);
                gtk_drop_down_set_selected(shells, j);
                g_assert_cmpuint(gtk_drop_down_get_selected(shells), ==, j);
            }
        }
        GtkWidget *run = g_object_ref(find_button(GTK_WIDGET(dlg), actions[i]));
        g_assert_true(g_signal_has_handler_pending(run,
            g_signal_lookup("clicked", GTK_TYPE_BUTTON), 0, TRUE));
        close_dialog(dlg);
        g_assert_false(g_signal_has_handler_pending(run,
            g_signal_lookup("clicked", GTK_TYPE_BUTTON), 0, TRUE));
        /* This must never run an installer after its form was closed. */
        g_signal_emit_by_name(run, "clicked");
        g_object_run_dispose(G_OBJECT(dlg));
        g_object_run_dispose(G_OBJECT(dlg));
        g_object_unref(dlg);
        g_signal_emit_by_name(run, "clicked");
        g_object_unref(run);
    }
    close_dialog(parent); close_window(win);
}
static AdwDialog *open_installer(HbWindow *win, AdwDialog *watch)
{
    gtk_expander_set_expanded(GTK_EXPANDER(find_type(GTK_WIDGET(watch), GTK_TYPE_EXPANDER)), TRUE);
    pump();
    g_signal_emit_by_name(find_button(GTK_WIDGET(watch), _("安装 shell 集成…")), "clicked"); pump();
    AdwDialog *installer = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_true(installer != watch);
    return installer;
}
static AdwDialog *confirm_install(HbWindow *win, AdwDialog *installer)
{
    g_signal_emit_by_name(find_button(GTK_WIDGET(installer), _("安装")), "clicked"); pump();
    AdwDialog *confirm = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_true(confirm != installer);
    g_assert_nonnull(find_button(GTK_WIDGET(confirm), _("执行")));
    return confirm;
}
static void stale_installer_confirmation(void)
{
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "installer identity");
    hb_obj_set_str(host, "address", "installer.invalid");
    hb_obj_set_str(host, "auth", "ask");
    g_assert_cmpint(hb_vault_put(hb_store_vault(hb_store_default()), host), ==, HB_OK);
    HbSshPage *page = HB_SSH_PAGE(hb_ssh_page_new(hb_store_default(), host));
    HbWindow *win = window_for(GTK_WIDGET(page));
    hb_sess_event connected = {.type=HB_SESS_EV_CONNECTED};
    g_assert_true(hb_conn_ctl_handle_event(page->ctl, &connected));
    AdwDialog *watch = open_watch(win, GTK_WIDGET(page), "installer identity");
    AdwDialog *installer = open_installer(win, watch);
    AdwDialog *confirm = confirm_install(win, installer);
    GtkWidget *execute = find_button(GTK_WIDGET(confirm), _("执行"));
    g_assert_nonnull(execute);
    installer_writes = installer_accepted = 0;
    start_connect(page, FALSE);
    g_assert_true(hb_conn_ctl_handle_event(page->ctl, &connected));
    g_signal_emit_by_name(execute, "clicked"); pump();
    g_assert_cmpuint(installer_writes, ==, 0);
    g_assert_true(gtk_widget_get_visible(find_class(GTK_WIDGET(installer), "hb-red")));
    /* Retrying the old form must not silently authorize its replacement. */
    g_signal_emit_by_name(find_button(GTK_WIDGET(installer), _("安装")), "clicked"); pump();
    g_assert_true(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == installer);
    close_dialog(installer); close_dialog(watch);

    const char *cases[] = {"cancel", "changed-input", "stop", "close-installer", "close-watch", "accept", "superseded"};
    for (guint i = 0; i < G_N_ELEMENTS(cases); i++) {
        g_test_message("installer confirmation: %s", cases[i]);
        start_connect(page, FALSE);
        g_assert_true(hb_conn_ctl_handle_event(page->ctl, &connected)); pump();
        watch = g_object_ref(open_watch(win, GTK_WIDGET(page), "installer identity"));
        installer = g_object_ref(open_installer(win, watch));
        confirm = g_object_ref(confirm_install(win, installer));
        installer_writes = installer_accepted = 0;
        if (i == 0) {
            g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("取消")), "clicked");
        } else if (i == 1) {
            hb_session_write(hb_ssh_page_session(page), "# new input", 11);
            g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("执行")), "clicked");
        } else if (i == 2) {
            hb_session *same_address = hb_ssh_page_session(page);
            hb_conn_ctl_stop(page->ctl);
            g_assert_true(hb_ssh_page_session(page) == same_address);
            g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("执行")), "clicked");
        } else if (i == 3 || i == 4) {
            close_dialog(i == 3 ? installer : watch);
            if (adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == confirm)
                g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("执行")), "clicked");
        } else if (i == 6) {
            AdwDialog *newer = g_object_ref(confirm_install(win, installer));
            g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("执行")), "clicked"); pump();
            g_assert_cmpuint(installer_writes, ==, 0);
            g_signal_emit_by_name(find_button(GTK_WIDGET(newer), _("执行")), "clicked"); pump();
            close_dialog(newer); g_object_unref(newer);
        } else {
            g_signal_emit_by_name(find_button(GTK_WIDGET(confirm), _("执行")), "clicked");
        }
        pump();
        g_assert_cmpuint(installer_writes, ==, (i == 1 || i >= 5) ? 1 : 0);
        g_assert_cmpuint(installer_accepted, ==, i >= 5 ? 1 : 0);
        if (i == 1)
            g_assert_true(gtk_widget_get_visible(find_class(GTK_WIDGET(installer), "hb-red")));
        close_dialog(confirm); close_dialog(installer); close_dialog(watch);
        g_object_unref(confirm); g_object_unref(installer); g_object_unref(watch);
    }
    close_window(win); hb_obj_free(host);
}
static void assert_dnd(const char *expected)
{
    hb_obj *settings = NULL;
    g_assert_cmpint(hb_vault_settings(hb_store_vault(hb_store_default()), &settings), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(settings, "watch_dnd"), ==, expected);
    hb_obj_free(settings);
}
static void assert_rule(const char *expected)
{
    hb_obj *settings = NULL;
    g_assert_cmpint(hb_vault_settings(hb_store_vault(hb_store_default()), &settings), ==, HB_OK);
    const char **rules = NULL;
    size_t count = hb_obj_get_strv(settings, "watch_rules", &rules);
    g_assert_cmpuint(count, ==, expected ? 1 : 0);
    if (expected) g_assert_cmpstr(rules[0], ==, expected);
    g_free(rules); hb_obj_free(settings);
}
static void replace_rules(GtkTextBuffer *buf, const char *text)
{
    GtkTextIter a, b;
    gtk_text_buffer_begin_user_action(buf);
    gtk_text_buffer_get_bounds(buf, &a, &b);
    gtk_text_buffer_delete(buf, &a, &b);
    gtk_text_buffer_insert(buf, &a, text, -1);
    gtk_text_buffer_end_user_action(buf);
}
static void rule_edits(void)
{
    GtkWidget *page = hb_term_page_new_local(hb_store_default());
    HbWindow *win = window_for(page);
    AdwDialog *dlg = open_watch(win, page, _("本地"));
    GtkWidget *expander = find_type(GTK_WIDGET(dlg), GTK_TYPE_EXPANDER);
    gtk_expander_set_expanded(GTK_EXPANDER(expander), TRUE); pump();
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(find_type(expander, GTK_TYPE_TEXT_VIEW)));
    replace_rules(buf, "compile: Build succeeded");
    assert_rule("compile: Build succeeded");
    /* A valid prefix followed by an invalid regex must keep the prior rules. */
    replace_rules(buf, "download: Done\nbroken: [");
    assert_rule("compile: Build succeeded");
    GtkWidget *error = find_class(expander, "hb-red");
    g_assert_true(gtk_widget_get_visible(error));
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(error)), "2"));
    /* A child dialog must not recreate the rule editor or lose an invalid draft. */
    GtkWidget *editor = find_type(expander, GTK_TYPE_TEXT_VIEW);
    GtkTextIter a, b;
    gtk_text_buffer_get_iter_at_offset(buf, &a, 4);
    gtk_text_buffer_get_iter_at_offset(buf, &b, 12);
    gtk_text_buffer_select_range(buf, &a, &b);
    g_assert_true(gtk_widget_grab_focus(editor));
    pump(); capture(win, "rules-editor.png");
    g_signal_emit_by_name(find_button(GTK_WIDGET(dlg), _("规则测试器")), "clicked");
    pump();
    AdwDialog *tester = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_true(tester != dlg);
    GtkWidget *sample = find_type(GTK_WIDGET(tester), GTK_TYPE_TEXT_VIEW);
    GtkWidget *sample_surface = find_class(GTK_WIDGET(tester), "hb-form-editor");
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(sample_surface, sample_surface, &bounds));
    g_assert_cmpfloat(bounds.size.height, ==, 140);
    g_assert_cmpfloat(bounds.size.width, >=, 460);
    g_assert_true(gtk_widget_compute_bounds(sample_surface, GTK_WIDGET(tester), &bounds));
    g_assert_cmpfloat(bounds.origin.y + bounds.size.height, <=, gtk_widget_get_height(GTK_WIDGET(tester)));
    g_assert_true(adw_dialog_get_focus(tester) == sample);
    GtkTextBuffer *sample_buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(sample));
    g_assert_true(gtk_text_buffer_get_enable_undo(sample_buf));
    gtk_text_buffer_set_text(sample_buf, "line one\nBuild succeeded\n", -1);
    GListModel *controllers = gtk_widget_observe_controllers(sample);
    GtkEventController *submit = NULL;
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GtkEventController *candidate = g_list_model_get_item(controllers, i);
        if (!g_strcmp0(gtk_event_controller_get_name(candidate), "watch-tester-submit"))
            submit = candidate;
        else g_object_unref(candidate);
    }
    g_object_unref(controllers);
    g_assert_nonnull(submit);
    GtkWidget *result = find_class(GTK_WIDGET(tester), "mono");
    gboolean handled = TRUE;
    g_signal_emit_by_name(submit, "key-pressed", GDK_KEY_Return, 0, 0, &handled);
    g_assert_false(handled);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(result)), ==, "");
    g_signal_emit_by_name(submit, "key-pressed", GDK_KEY_Return, 0, GDK_CONTROL_MASK, &handled);
    g_assert_true(handled);
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(result)), "compile"));
    GtkTextIter sa, sb;
    gtk_text_buffer_get_bounds(sample_buf, &sa, &sb);
    g_autofree char *sample_text = gtk_text_buffer_get_text(sample_buf, &sa, &sb, FALSE);
    g_assert_cmpstr(sample_text, ==, "line one\nBuild succeeded\n");
    gtk_text_buffer_set_text(sample_buf, "no match", -1);
    g_signal_emit_by_name(submit, "key-pressed", GDK_KEY_KP_Enter, 0, GDK_CONTROL_MASK, &handled);
    g_assert_true(handled);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(result)), ==, _("未命中"));
    pump(); capture(win, "rules-tester.png");
    close_dialog(tester);
    g_assert_false(g_signal_has_handler_pending(submit,
        g_signal_lookup("key-pressed", GTK_TYPE_EVENT_CONTROLLER_KEY), 0, TRUE));
    g_signal_emit_by_name(submit, "key-pressed", GDK_KEY_Return, 0, GDK_CONTROL_MASK, &handled);
    g_assert_false(handled);
    g_object_unref(submit);
    g_assert_true(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == dlg);
    g_assert_true(find_type(expander, GTK_TYPE_TEXT_VIEW) == editor);
    g_assert_true(gtk_widget_has_focus(editor));
    g_assert_true(gtk_text_buffer_get_selection_bounds(buf, &a, &b));
    g_assert_cmpint(gtk_text_iter_get_offset(&a), ==, 4);
    g_assert_cmpint(gtk_text_iter_get_offset(&b), ==, 12);
    gtk_text_buffer_get_bounds(buf, &a, &b);
    g_autofree char *draft = gtk_text_buffer_get_text(buf, &a, &b, FALSE);
    g_assert_cmpstr(draft, ==, "download: Done\nbroken: [");
    replace_rules(buf, "# intentionally no custom rules");
    assert_rule("# intentionally no custom rules");
    g_assert_false(gtk_widget_get_visible(error));
    replace_rules(buf, "");
    assert_rule(NULL);
    g_assert_false(gtk_widget_get_visible(error));
    close_dialog(dlg); close_window(win);
}
static void count_rule_apply(gpointer data, gboolean on, unsigned signals)
{
    (void)on; (void)signals;
    guint *count = g_object_get_data(G_OBJECT(data), "rule-applies");
    (*count)++;
}
static void rule_save_failure(void)
{
    GtkWidget *page = hb_term_page_new_local(hb_store_default());
    HbWindow *win = window_for(page);
    guint applied = 0;
    g_object_set_data(G_OBJECT(page), "rule-applies", &applied);
    HbWatchUiOps ops = {.page=page, .store=hb_store_default(),
        .apply=count_rule_apply, .apply_ud=page, .signals=HB_WATCH_SIG_RULES};
    hb_watch_ui_open(&ops);
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    GtkWidget *expander = find_type(GTK_WIDGET(dlg), GTK_TYPE_EXPANDER);
    gtk_expander_set_expanded(GTK_EXPANDER(expander), TRUE); pump();
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(find_type(expander, GTK_TYPE_TEXT_VIEW)));
    replace_rules(buf, "compile: Build succeeded");
    applied = 0;
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db, "CREATE TRIGGER deny_rules BEFORE UPDATE OF data ON objects "
        "BEGIN SELECT RAISE(ABORT,'denied'); END", NULL, NULL, NULL), ==, SQLITE_OK);
    replace_rules(buf, "download: Download complete");
    assert_rule("compile: Build succeeded");
    GtkWidget *error = find_class(expander, "hb-red");
    g_assert_true(gtk_widget_get_visible(error));
    g_assert_cmpuint(applied, ==, 0);
    GtkWidget *retry = find_button(expander, _("重试"));
    g_assert_nonnull(retry);
    g_assert_true(gtk_widget_get_visible(retry));
    GtkTextIter a, b;
    gtk_text_buffer_get_bounds(buf, &a, &b);
    gtk_text_buffer_select_range(buf, &a, &b);
    g_autofree char *draft = gtk_text_buffer_get_text(buf, &a, &b, FALSE);
    g_assert_cmpstr(draft, ==, "download: Download complete");
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_rules", NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db);
    g_signal_emit_by_name(retry, "clicked");
    assert_rule("download: Download complete");
    g_assert_cmpuint(applied, ==, 1);
    g_assert_false(gtk_widget_get_visible(error));
    g_assert_false(gtk_widget_get_visible(retry));
    g_assert_true(gtk_text_buffer_get_selection_bounds(buf, &a, &b));
    g_assert_cmpint(gtk_text_iter_get_offset(&a), ==, 0);
    g_assert_cmpint(gtk_text_iter_get_offset(&b), ==, strlen(draft));
    replace_rules(buf, "invalid");
    g_assert_true(gtk_widget_get_visible(error));
    g_assert_false(gtk_widget_get_visible(retry));
    assert_rule("download: Download complete");
    close_dialog(dlg); close_window(win);
}
static void advanced_settings(void)
{
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "name", "settings");
    HbSshPage *page = HB_SSH_PAGE(hb_ssh_page_new(hb_store_default(), host));
    HbWindow *win = window_for(GTK_WIDGET(page));
    AdwDialog *dlg = open_watch(win, GTK_WIDGET(page), "settings");
    GtkWidget *expander = find_type(GTK_WIDGET(dlg), GTK_TYPE_EXPANDER);
    g_assert_nonnull(expander);
    g_assert_false(gtk_expander_get_expanded(GTK_EXPANDER(expander)));
    GtkWidget *master = find_switch(GTK_WIDGET(dlg));
    g_assert_true(adw_dialog_get_focus(dlg) == master);
    GtkWidget *signals = find_class(GTK_WIDGET(dlg), "watch-signals");
    g_assert_nonnull(signals);
    unsigned bits[] = {HB_WATCH_SIG_EOF, HB_WATCH_SIG_RULES, HB_WATCH_SIG_INPUT,
                       HB_WATCH_SIG_OSC133,
                       HB_WATCH_SIG_IDLE, HB_WATCH_SIG_TERMNOTIFY};
    GtkWidget *row = gtk_widget_get_first_child(signals);
    for (guint i=0; i<G_N_ELEMENTS(bits); i++, row=gtk_widget_get_next_sibling(row)) {
        g_assert_nonnull(row);
        GtkWidget *sw = find_switch(row);
        g_assert_cmpuint(GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(sw), "bit")), ==, bits[i]);
        gboolean before = gtk_switch_get_active(GTK_SWITCH(sw));
        gtk_switch_set_active(GTK_SWITCH(sw), !before);
        g_assert_cmpint((page->watch_signals & bits[i]) != 0, ==, !before);
        gtk_switch_set_active(GTK_SWITCH(sw), before);
    }
    g_assert_null(row);
    pump(); capture(win, "watch-collapsed.png");
    gtk_expander_set_expanded(GTK_EXPANDER(expander), TRUE); pump();
    GtkWidget *rules = find_type(expander, GTK_TYPE_TEXT_VIEW);
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(rules));
    gtk_text_buffer_set_text(buf, "draft without colon", -1);
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buf, &end);
    gtk_text_buffer_place_cursor(buf, &end);
    gtk_expander_set_expanded(GTK_EXPANDER(expander), FALSE);
    gtk_expander_set_expanded(GTK_EXPANDER(expander), TRUE);
    g_assert_true(find_type(expander, GTK_TYPE_TEXT_VIEW) == rules);
    GtkTextIter a, b;
    gtk_text_buffer_get_bounds(buf, &a, &b);
    g_autofree char *draft = gtk_text_buffer_get_text(buf, &a, &b, FALSE);
    g_assert_cmpstr(draft, ==, "draft without colon");
    gtk_text_buffer_get_iter_at_mark(buf, &a, gtk_text_buffer_get_insert(buf));
    g_assert_cmpint(gtk_text_iter_get_offset(&a), ==, 19);

    GtkWidget *entry = find_class(expander, "watch-dnd");
    GtkWidget *error = find_class(expander, "watch-dnd-error");
    g_assert_nonnull(entry);
    gtk_editable_set_text(GTK_EDITABLE(entry), "22:00-08:00");
    g_signal_emit_by_name(entry, "activate");
    assert_dnd("22:00-08:00");
    g_assert_false(gtk_widget_get_visible(error));
    const char *invalid[] = {"25:00-08:00", "22:60-08:00", "22:00-08:00x", "22:"};
    for (guint i=0; i<G_N_ELEMENTS(invalid); i++) {
        gtk_editable_set_text(GTK_EDITABLE(entry), invalid[i]);
        g_signal_emit_by_name(entry, "activate");
        assert_dnd("22:00-08:00");
        g_assert_true(gtk_widget_get_visible(error));
        g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(entry)), ==, invalid[i]);
    }
    /* Real Vault write failure leaves the schedule and editor draft intact. */
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db, "CREATE TRIGGER deny_watch BEFORE UPDATE OF data ON objects "
        "BEGIN SELECT RAISE(ABORT,'denied'); END", NULL, NULL, NULL), ==, SQLITE_OK);
    gtk_editable_set_text(GTK_EDITABLE(entry), "09:00-10:30");
    g_signal_emit_by_name(entry, "activate");
    assert_dnd("22:00-08:00");
    g_assert_true(gtk_widget_get_visible(error));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(entry)), ==, "09:00-10:30");
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_watch", NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db);
    g_signal_emit_by_name(entry, "activate");
    assert_dnd("09:00-10:30");
    g_assert_false(gtk_widget_get_visible(error));
    g_assert_true(gtk_widget_grab_focus(entry));
    pump();
    gtk_editable_set_text(GTK_EDITABLE(entry), "10:00-11:30");
    assert_dnd("09:00-10:30");
    GtkWidget *done = find_button(GTK_WIDGET(dlg), _("完成"));
    g_assert_true(gtk_widget_grab_focus(done));
    pump();
    assert_dnd("10:00-11:30");
    g_assert_true(gtk_widget_grab_focus(entry));
    pump(); capture(win, "watch-advanced.png");
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(done, GTK_WIDGET(win), &bounds));
    g_assert_cmpfloat(bounds.origin.y, >=, 0);
    g_assert_cmpfloat(bounds.origin.y + bounds.size.height, <=, gtk_widget_get_height(GTK_WIDGET(win)));
    /* Closing also commits a complete edit that has not lost focus yet. */
    gtk_editable_set_text(GTK_EDITABLE(entry), "12:00-13:00");
    close_dialog(dlg);
    assert_dnd("12:00-13:00");
    dlg = open_watch(win, GTK_WIDGET(page), "settings");
    gtk_expander_set_expanded(GTK_EXPANDER(find_type(GTK_WIDGET(dlg), GTK_TYPE_EXPANDER)), TRUE);
    pump();
    entry = find_class(GTK_WIDGET(dlg), "watch-dnd");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(entry)), ==, "12:00-13:00");
    gtk_editable_set_text(GTK_EDITABLE(entry), "");
    g_signal_emit_by_name(entry, "activate");
    assert_dnd("");
    close_dialog(dlg); close_window(win); hb_obj_free(host);
}
static void notifications_after_close(void)
{
    HbWindow *closed = hb_window_new(app);
    g_object_ref_sink(closed);
    HbWindow *live = hb_window_new(app);
    g_object_ref_sink(live);
    gtk_window_present(GTK_WINDOW(closed));
    gtk_window_present(GTK_WINDOW(live)); pump();
    hb_notify_clear();
    GtkWidget *badge = find_class(GTK_WIDGET(live), "hb-badge");
    g_assert_nonnull(badge);
    g_assert_false(gtk_widget_get_visible(badge));
    gpointer weak = closed;
    g_object_add_weak_pointer(G_OBJECT(closed), &weak);
    close_window(closed);
    g_assert_null(weak);
    hb_notify_post("info", "Fixture", "Notification after another window closed", NULL);
    pump();
    g_assert_true(gtk_widget_get_visible(badge));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(gtk_widget_get_first_child(badge))), ==, "1");
    hb_notify_mark_all_read();
    g_assert_false(gtk_widget_get_visible(badge));
    close_window(live);
    hb_notify_clear();
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    char *dir = g_dir_make_tmp("harbor-watch-dialog-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.WatchDialogTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    init_test_store();
    g_test_add_func("/watch-dialog/window-notifications-after-close", notifications_after_close);
    g_test_add_func("/watch-dialog/ssh-attempt-identity", ssh_attempt_identity);
    g_test_add_func("/watch-dialog/local-identity", local_identity);
    g_test_add_func("/watch-dialog/long-onboarding-title", long_onboarding_title);
    g_test_add_func("/watch-dialog/closed-controls", closed_controls);
    g_test_add_func("/watch-dialog/closed-children", closed_children);
    g_test_add_func("/watch-dialog/advanced-settings", advanced_settings);
    g_test_add_func("/watch-dialog/rule-edits", rule_edits);
    g_test_add_func("/watch-dialog/rule-save-failure", rule_save_failure);
    g_test_add_func("/watch-dialog/stale-installer-confirmation", stale_installer_confirmation);
    int result = g_test_run();
    g_object_unref(app); g_free(attempt_label);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        char *path = g_build_filename(dir, name, NULL); g_unlink(path); g_free(path);
    }
    g_dir_close(files); g_rmdir(dir); g_free(dir);
    return result;
}
