#include "../src/hb-snippets-view.c"
#include <glib/gstdio.h>
#include <sqlite3.h>

int hb_opt_restart = 0;
static GtkApplication *app;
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

static void save_failure(gconstpointer data)
{
    gboolean existing = GPOINTER_TO_INT(data);
    HbStore *store = hb_store_default();
    hb_obj *saved = hb_obj_new("snippet");
    hb_obj_set_str(saved, "title", "Original");
    hb_obj_set_str(saved, "body", "old command");
    hb_obj_set_str(saved, "scope", "global");
    if (existing) g_assert_cmpint(hb_vault_put(hb_store_vault(store), saved), ==, HB_OK);
    GtkWidget *view = hb_snippets_view_new(store);
    GtkWidget *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    open_edit_dialog(HB_SNIPPETS_VIEW(view), existing ? saved : NULL, NULL, NULL);
    pump();
    AdwDialog *dlg = g_object_ref(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    GtkWidget *title = find_type(GTK_WIDGET(dlg), GTK_TYPE_ENTRY);
    GtkWidget *editor = find_type(GTK_WIDGET(dlg), GTK_TYPE_TEXT_VIEW);
    GtkTextBuffer *buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor));
    gtk_editable_set_text(GTK_EDITABLE(title), "Draft");
    const char *draft = N_("  中文\t{{value}}\n\nnext  ");
    gtk_text_buffer_set_text(buffer, draft, -1);
    GtkTextIter a, b;
    gtk_text_buffer_get_iter_at_offset(buffer, &a, 2);
    gtk_text_buffer_get_iter_at_offset(buffer, &b, 8);
    gtk_text_buffer_select_range(buffer, &a, &b);
    sqlite3 *db = NULL;
    g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    const char *trigger = existing
        ? "CREATE TRIGGER deny_snippet BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END"
        : "CREATE TRIGGER deny_snippet BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END";
    g_assert_cmpint(sqlite3_exec(db, trigger, NULL, NULL, NULL), ==, SQLITE_OK);
    GtkWidget *save = find_button(GTK_WIDGET(dlg), _("保存"));
    EditCtx *context = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
    GtkEventController *keys = g_object_ref(context->submit_keys);
    gboolean handled = TRUE;
    g_signal_emit_by_name(keys, "key-pressed", GDK_KEY_Return, 0, 0, &handled);
    g_assert_false(handled);
    g_assert_false(gtk_widget_get_visible(context->save_error));
    if (existing) g_signal_emit_by_name(save, "clicked");
    else {
        g_signal_emit_by_name(keys, "key-pressed", GDK_KEY_Return, 0, GDK_CONTROL_MASK, &handled);
        g_assert_true(handled);
    }
    pump();
    g_assert_true(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == dlg);
    GtkWidget *error = find_class(GTK_WIDGET(dlg), "hb-red");
    g_assert_nonnull(error);
    g_assert_true(gtk_widget_get_visible(error));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(title)), ==, "Draft");
    g_autofree char *retained = tv_text(GTK_TEXT_VIEW(editor));
    g_assert_cmpstr(retained, ==, draft);
    g_assert_true(gtk_text_buffer_get_selection_bounds(buffer, &a, &b));
    g_assert_cmpint(gtk_text_iter_get_offset(&a), ==, 2);
    g_assert_cmpint(gtk_text_iter_get_offset(&b), ==, 8);
    if (existing) {
        hb_obj *current = NULL;
        g_assert_cmpint(hb_vault_get(hb_store_vault(store), hb_obj_id(saved), &current), ==, HB_OK);
        g_assert_cmpstr(hb_obj_get_str(current, "body"), ==, "old command");
        hb_obj_free(current);
    }
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_snippet", NULL, NULL, NULL), ==, SQLITE_OK);
    sqlite3_close(db);
    if (existing) g_signal_emit_by_name(save, "clicked");
    else {
        g_signal_emit_by_name(keys, "key-pressed", GDK_KEY_KP_Enter, 0, GDK_CONTROL_MASK, &handled);
        g_assert_true(handled);
    }
    pump();
    g_assert_false(g_signal_has_handler_pending(keys,
        g_signal_lookup("key-pressed", GTK_TYPE_EVENT_CONTROLLER_KEY), 0, TRUE));
    g_signal_emit_by_name(keys, "key-pressed", GDK_KEY_Return, 0, GDK_CONTROL_MASK, &handled);
    g_assert_false(handled);
    g_object_unref(keys);
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    hb_obj **items = NULL;
    size_t count = 0;
    g_assert_cmpint(hb_vault_list(hb_store_vault(store), "snippet", &items, &count), ==, HB_OK);
    guint drafts = 0;
    for (size_t i = 0; i < count; i++) {
        if (!g_strcmp0(hb_obj_get_str(items[i], "title"), "Draft")) {
            drafts++;
            g_assert_cmpstr(hb_obj_get_str(items[i], "body"), ==, draft);
            if (existing) g_assert_cmpstr(hb_obj_id(items[i]), ==, hb_obj_id(saved));
        }
        hb_vault_delete(hb_store_vault(store), hb_obj_id(items[i]));
        hb_obj_free(items[i]);
    }
    g_free(items);
    g_assert_cmpuint(drafts, ==, 1);
    g_object_unref(dlg);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    hb_obj_free(saved);
}
static void closed_editor(void)
{
    GtkWidget *view = hb_snippets_view_new(hb_store_default());
    GtkWidget *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    open_edit_dialog(HB_SNIPPETS_VIEW(view), NULL, "not saved", "draft"); pump();
    AdwDialog *dlg = g_object_ref(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    GtkWidget *save = g_object_ref(find_button(GTK_WIDGET(dlg), _("保存")));
    GtkWidget *scope = g_object_ref(find_type(GTK_WIDGET(dlg), GTK_TYPE_DROP_DOWN));
    g_assert_true(g_signal_has_handler_pending(save, g_signal_lookup("clicked", GTK_TYPE_BUTTON), 0, TRUE));
    adw_dialog_force_close(dlg); pump();
    g_assert_false(g_signal_has_handler_pending(save, g_signal_lookup("clicked", GTK_TYPE_BUTTON), 0, TRUE));
    g_signal_emit_by_name(save, "clicked");
    gtk_drop_down_set_selected(GTK_DROP_DOWN(scope), 2);
    g_object_run_dispose(G_OBJECT(dlg));
    g_object_run_dispose(G_OBJECT(dlg));
    g_object_unref(dlg);
    g_signal_emit_by_name(save, "clicked");
    g_object_unref(save); g_object_unref(scope);
    hb_obj **items = NULL; size_t count = 0;
    g_assert_cmpint(hb_vault_list(hb_store_vault(hb_store_default()), "snippet", &items, &count), ==, HB_OK);
    g_assert_cmpuint(count, ==, 0);
    hb_obj_list_free(items, count);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
}
static void stale_record(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    HbStore *store = hb_store_default();
    hb_obj *original = hb_obj_new("snippet");
    hb_obj_set_str(original, "title", "stale");
    hb_obj_set_str(original, "body", "original");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), original), ==, HB_OK);
    GtkWidget *view = hb_snippets_view_new(store);
    GtkWidget *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    open_edit_dialog(HB_SNIPPETS_VIEW(view), original, NULL, NULL); pump();
    AdwDialog *dlg = g_object_ref(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    EditCtx *editor = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
    gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor->body_tv)), "unsaved draft", -1);
    if (mode == 0) {
        g_assert_cmpint(hb_vault_delete(hb_store_vault(store), hb_obj_id(original)), ==, HB_OK);
    } else {
        sqlite3 *db = NULL;
        g_autofree char *path = g_build_filename(g_getenv("HARBOR_DATA_DIR"), "vault.db", NULL);
        g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
        char *sql = sqlite3_mprintf(mode == 1 ? "DELETE FROM objects WHERE id=%Q"
            : "UPDATE objects SET type='host' WHERE id=%Q", hb_obj_id(original));
        g_assert_cmpint(sqlite3_exec(db, sql, NULL, NULL, NULL), ==, SQLITE_OK);
        sqlite3_free(sql); sqlite3_close(db);
    }
    g_signal_emit_by_name(editor->save_button, "clicked"); pump();
    g_assert_true(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)) == dlg);
    g_assert_true(gtk_widget_get_visible(editor->save_error));
    g_autofree char *draft = tv_text(GTK_TEXT_VIEW(editor->body_tv));
    g_assert_cmpstr(draft, ==, "unsaved draft");
    hb_obj *current = NULL;
    hb_err err = hb_vault_get(hb_store_vault(store), hb_obj_id(original), &current);
    if (mode == 1) g_assert_cmpint(err, ==, HB_ERR_NOT_FOUND);
    else {
        g_assert_cmpint(err, ==, HB_OK);
        g_assert_cmpstr(hb_obj_get_str(current, "body"), ==, "original");
        g_assert_cmpint(hb_obj_tombstone(current), ==, mode == 0);
        g_assert_cmpstr(hb_obj_type(current), ==, mode == 0 ? "snippet" : "host");
    }
    hb_obj_free(current);
    hb_obj **items = NULL; size_t count = 0;
    g_assert_cmpint(hb_vault_list(hb_store_vault(store), "snippet", &items, &count), ==, HB_OK);
    g_assert_cmpuint(count, ==, 0); hb_obj_list_free(items, count);
    adw_dialog_force_close(dlg); pump(); g_object_unref(dlg);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    hb_obj_free(original);
}
static void retained_scope(gconstpointer data)
{
    gboolean group = GPOINTER_TO_INT(data);
    HbStore *store = hb_store_default();
    hb_obj *host = hb_obj_new("host"), *snippet = hb_obj_new("snippet");
    hb_obj_set_str(host, "name", "another host");
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), host), ==, HB_OK);
    GString *scope = g_string_new(group ? "group:" : "host:missing-host-id");
    if (group) for (int i = 0; i < 60; i++) g_string_append(scope, "ops/");
    hb_obj_set_str(snippet, "title", "scope fixture");
    hb_obj_set_str(snippet, "body", "original");
    hb_obj_set_str(snippet, "scope", scope->str);
    g_assert_cmpint(hb_vault_put(hb_store_vault(store), snippet), ==, HB_OK);
    GtkWidget *view = hb_snippets_view_new(store), *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    open_edit_dialog(HB_SNIPPETS_VIEW(view), snippet, NULL, NULL); pump();
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    EditCtx *editor = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
    gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor->body_tv)), "changed command", -1);
    g_signal_emit_by_name(editor->save_button, "clicked"); pump();
    hb_obj *stored = NULL;
    g_assert_cmpint(hb_vault_get(hb_store_vault(store), hb_obj_id(snippet), &stored), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(stored, "body"), ==, "changed command");
    g_assert_cmpstr(hb_obj_get_str(stored, "scope"), ==, scope->str);
    hb_obj_free(stored);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    hb_vault_delete(hb_store_vault(store), hb_obj_id(host));
    hb_vault_delete(hb_store_vault(store), hb_obj_id(snippet));
    hb_obj_free(host); hb_obj_free(snippet); g_string_free(scope, TRUE);
}
static void capture(GtkWidget *win, const char *name)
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
static graphene_rect_t bounds_in(GtkWidget *widget, GtkWidget *parent)
{
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(widget, parent, &bounds));
    return bounds;
}
static void form_layout(void)
{
    GtkWidget *view = hb_snippets_view_new(hb_store_default()), *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    open_edit_dialog(HB_SNIPPETS_VIEW(view), NULL, "layout draft", "  command\t{{value}}  "); pump();
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    EditCtx *editor = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
    GtkWidget *title = gtk_widget_get_parent(editor->title_e);
    GtkWidget *scope = gtk_widget_get_parent(editor->scope_dd);
    GtkWidget *row = gtk_widget_get_parent(title);
    GtkWidget *body = gtk_widget_get_parent(row);
    GtkWidget *command = gtk_widget_get_next_sibling(editor->group_row);
    g_assert_true(gtk_widget_get_first_child(body) == row);
    g_assert_true(gtk_widget_get_parent(scope) == row);
    g_assert_true(gtk_widget_get_next_sibling(row) == editor->host_row);
    g_assert_true(gtk_widget_get_next_sibling(editor->host_row) == editor->group_row);
    g_assert_true(gtk_widget_is_ancestor(editor->body_tv, command));
    g_assert_true(gtk_widget_get_next_sibling(command) == gtk_widget_get_parent(editor->run_sw));
    capture(win, "snippet-global.png");
    GtkWidget *original_editor = editor->body_tv;
    GtkTextBuffer *buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(original_editor));
    GtkTextIter a, b;
    gtk_text_buffer_get_iter_at_offset(buffer, &a, 2);
    gtk_text_buffer_get_iter_at_offset(buffer, &b, 7);
    gtk_text_buffer_select_range(buffer, &a, &b);
    g_assert_true(gtk_widget_grab_focus(original_editor));
    const int widths[] = {520, 430, 521, 520};
    for (guint i = 0; i < G_N_ELEMENTS(widths); i++) {
        adw_dialog_set_content_width(dlg, widths[i]);
        GtkWidget *title_label = gtk_widget_get_first_child(title);
        gtk_label_set_text(GTK_LABEL(title_label), i == 1
            ? "A long title label that wraps onto multiple lines" : _("标题"));
        for (guint mode = 0; mode < 3; mode++) {
            gtk_drop_down_set_selected(GTK_DROP_DOWN(editor->scope_dd), mode); pump();
            graphene_rect_t left = bounds_in(title, row), right = bounds_in(scope, row);
            g_assert_cmpfloat(left.origin.y, ==, right.origin.y);
            g_assert_cmpfloat_with_epsilon(left.size.width, right.size.width * 1.6, 1.3);
            g_assert_cmpfloat(right.origin.x - left.origin.x - left.size.width, ==, 12);
            GtkWidget *fields[] = {title, scope, editor->host_row, editor->group_row};
            for (guint f = 0; f < G_N_ELEMENTS(fields); f++) {
                if (!gtk_widget_get_visible(fields[f])) continue;
                GtkWidget *label = gtk_widget_get_first_child(fields[f]);
                GtkWidget *input = gtk_widget_get_next_sibling(label);
                const PangoFontDescription *font = pango_context_get_font_description(gtk_widget_get_pango_context(label));
                g_assert_cmpint(pango_font_description_get_size(font), ==, 12 * PANGO_SCALE);
                g_assert_cmpint(pango_font_description_get_weight(font), ==, 600);
                graphene_rect_t lb = bounds_in(label, fields[f]), ib = bounds_in(input, fields[f]);
                g_assert_cmpfloat(ib.origin.y - lb.origin.y - lb.size.height, ==, 5);
            }
            g_assert_cmpint(gtk_widget_get_visible(editor->host_row), ==, mode == 1);
            g_assert_cmpint(gtk_widget_get_visible(editor->group_row), ==, mode == 2);
            GtkWidget *prior = mode == 0 ? row : mode == 1 ? editor->host_row : editor->group_row;
            graphene_rect_t pb = bounds_in(prior, body), cb = bounds_in(command, body);
            g_assert_cmpfloat(cb.origin.y - pb.origin.y - pb.size.height, ==, 13);
            g_assert_true(editor->body_tv == original_editor);
            g_assert_true(gtk_widget_has_focus(original_editor));
            if (i == 1)
                g_assert_cmpint(pango_layout_get_line_count(gtk_label_get_layout(GTK_LABEL(title_label))), >, 1);
            g_autofree char *draft = tv_text(GTK_TEXT_VIEW(original_editor));
            g_assert_cmpstr(draft, ==, "  command\t{{value}}  ");
            g_assert_true(gtk_text_buffer_get_selection_bounds(buffer, &a, &b));
            g_assert_cmpint(gtk_text_iter_get_offset(&a), ==, 2);
            g_assert_cmpint(gtk_text_iter_get_offset(&b), ==, 7);
        }
    }
    pump(); capture(win, "snippet-group.png");
    g_assert_true(gtk_widget_grab_focus(editor->title_e));
    g_assert_true(gtk_widget_child_focus(row, GTK_DIR_TAB_FORWARD));
    GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(win));
    g_assert_true(focus == editor->scope_dd || gtk_widget_is_ancestor(focus, editor->scope_dd));
    adw_dialog_force_close(dlg); pump();
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
}
static void empty_values(void)
{
    HbStore *store = hb_store_default();
    for (int mode = 0; mode < 4; mode++) {
        gboolean existing = mode & 1, whitespace = mode & 2;
        hb_obj *original = hb_obj_new("snippet");
        hb_obj_set_str(original, "title", "old");
        hb_obj_set_str(original, "body", "old");
        if (existing) g_assert_cmpint(hb_vault_put(hb_store_vault(store), original), ==, HB_OK);
        GtkWidget *view = hb_snippets_view_new(store), *win = adw_application_window_new(app);
        g_object_ref_sink(win);
        adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
        gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
        gtk_window_present(GTK_WINDOW(win)); pump();
        open_edit_dialog(HB_SNIPPETS_VIEW(view), existing ? original : NULL, NULL, NULL); pump();
        AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
        EditCtx *editor = g_object_get_data(G_OBJECT(dlg), "snippet-editor");
        const char *body = whitespace ? "  \t\n  " : "";
        gtk_editable_set_text(GTK_EDITABLE(editor->title_e), whitespace ? "  " : "");
        gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor->body_tv)), body, -1);
        gtk_drop_down_set_selected(GTK_DROP_DOWN(editor->scope_dd), 2);
        gtk_editable_set_text(GTK_EDITABLE(editor->group_e), "ops");
        gtk_switch_set_active(GTK_SWITCH(editor->run_sw), TRUE);
        g_autofree char *draft = tv_text(GTK_TEXT_VIEW(editor->body_tv));
        g_assert_cmpstr(draft, ==, body);
        GtkWidget *placeholder = g_object_get_data(G_OBJECT(editor->body_tv), "form-placeholder");
        g_assert_nonnull(placeholder);
        g_assert_cmpint(gtk_widget_get_visible(placeholder), ==, !whitespace);
        pump();
        if (mode == 0) {
            graphene_rect_t hint = bounds_in(placeholder, editor->body_tv);
            g_assert_cmpfloat(hint.size.width, ==, gtk_widget_get_width(editor->body_tv) - 24);
            g_assert_cmpint(pango_layout_get_line_count(gtk_label_get_layout(GTK_LABEL(placeholder))), ==, 1);
            capture(win, "snippet-placeholder.png");
        }
        g_signal_emit_by_name(editor->save_button, "clicked"); pump();
        g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
        hb_obj **items = NULL; size_t count = 0;
        g_assert_cmpint(hb_vault_list(hb_store_vault(store), "snippet", &items, &count), ==, HB_OK);
        g_assert_cmpuint(count, ==, 1);
        g_assert_cmpstr(hb_obj_get_str(items[0], "title"), ==, whitespace ? "  " : _("未命名"));
        g_assert_cmpstr(hb_obj_get_str(items[0], "body"), ==, whitespace ? body : "echo hello");
        g_assert_cmpstr(hb_obj_get_str(items[0], "scope"), ==, "group:ops");
        g_assert_true(hb_obj_get_bool(items[0], "run", FALSE));
        if (existing) g_assert_cmpstr(hb_obj_id(items[0]), ==, hb_obj_id(original));
        hb_vault_delete(hb_store_vault(store), hb_obj_id(items[0]));
        hb_obj_list_free(items, count); hb_obj_free(original);
        gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    }
}
static void menu_new(void)
{
    GtkWidget *view = hb_snippets_view_new(hb_store_default());
    g_object_ref_sink(view);
    GtkWidget *win = adw_application_window_new(app);
    g_object_ref_sink(win);
    adw_application_window_set_content(ADW_APPLICATION_WINDOW(win), view);
    gtk_window_set_default_size(GTK_WINDOW(win), 900, 850);
    gtk_window_present(GTK_WINDOW(win)); pump();
    GtkWidget *menu = find_type(view, GTK_TYPE_MENU_BUTTON);
    g_assert_nonnull(menu);
    GMenuModel *model = gtk_menu_button_get_menu_model(GTK_MENU_BUTTON(menu));
    g_autofree char *action = NULL;
    g_assert_true(g_menu_model_get_item_attribute(model, 0, G_MENU_ATTRIBUTE_ACTION, "s", &action));
    g_assert_cmpstr(action, ==, "snip.new");
    g_assert_true(gtk_widget_activate_action(view, action, NULL)); pump();
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    g_assert_nonnull(g_object_get_data(G_OBJECT(dlg), "snippet-editor"));
    adw_dialog_force_close(dlg); pump();
    hb_snippets_view_show_hist(HB_SNIPPETS_VIEW(view), TRUE);
    g_assert_true(gtk_widget_activate_action(view, action, NULL)); pump();
    g_assert_null(adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win)));
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump();
    /* The action group can survive with an explicitly retained, detached page. */
    g_assert_true(gtk_widget_activate_action(view, action, NULL)); pump();
    g_object_unref(view);
}

#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    char *dir = g_dir_make_tmp("harbor-snippet-editor-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.SnippetEditorTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    init_test_store();
    g_test_add_data_func("/snippet-editor/create-failure", GINT_TO_POINTER(0), save_failure);
    g_test_add_data_func("/snippet-editor/update-failure", GINT_TO_POINTER(1), save_failure);
    g_test_add_func("/snippet-editor/closed-controls", closed_editor);
    g_test_add_data_func("/snippet-editor/deleted", GINT_TO_POINTER(0), stale_record);
    g_test_add_data_func("/snippet-editor/missing", GINT_TO_POINTER(1), stale_record);
    g_test_add_data_func("/snippet-editor/wrong-type", GINT_TO_POINTER(2), stale_record);
    g_test_add_data_func("/snippet-editor/missing-host-scope", GINT_TO_POINTER(0), retained_scope);
    g_test_add_data_func("/snippet-editor/long-group-scope", GINT_TO_POINTER(1), retained_scope);
    g_test_add_func("/snippet-editor/form-layout", form_layout);
    g_test_add_func("/snippet-editor/empty-values", empty_values);
    g_test_add_func("/snippet-editor/menu-new", menu_new);
    int result = g_test_run();
    g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while ((name = g_dir_read_name(files))) {
        char *path = g_build_filename(dir, name, NULL); g_unlink(path); g_free(path);
    }
    g_dir_close(files); g_rmdir(dir); g_free(dir);
    return result;
}
