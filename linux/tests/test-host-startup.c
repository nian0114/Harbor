/* Real host form/dropdown/save path and Vault change notifications. */
#include "../src/hb-host-form.c"
#include <glib/gstdio.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static guint serial;

static hb_vault *vault(void) { return hb_store_vault(hb_store_default()); }
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 50000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static HbWindow *window(void)
{
    HbWindow *win = hb_window_new(app);
    g_object_ref_sink(win);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static void close_window(HbWindow *win)
{ gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win); pump(); }
static void capture(HbWindow *win, HostForm *f, const char *name)
{
    const char *dir = g_getenv("HARBOR_TEST_SCREENSHOTS");
    if (!dir) return;
    g_assert_cmpint(g_mkdir_with_parents(dir, 0700), ==, 0);
    GtkWidget *scroll = gtk_widget_get_ancestor(f->snip_dd, GTK_TYPE_SCROLLED_WINDOW);
    g_assert_nonnull(scroll);
    graphene_rect_t rect;
    g_assert_true(gtk_widget_compute_bounds(f->snip_dd, f->body, &rect));
    GtkAdjustment *adjustment = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(scroll));
    gtk_adjustment_set_value(adjustment, rect.origin.y - 50);
    gtk_widget_grab_focus(f->snip_dd); pump();
    GdkPaintable *paintable = gtk_widget_paintable_new(GTK_WIDGET(win));
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot,
        gtk_widget_get_width(GTK_WIDGET(win)), gtk_widget_get_height(GTK_WIDGET(win)));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    GdkTexture *texture = gsk_renderer_render_texture(
        gtk_native_get_renderer(GTK_NATIVE(win)), node, NULL);
    g_autofree char *path = g_build_filename(dir, name, NULL);
    g_assert_true(gdk_texture_save_to_png(texture, path));
    g_object_unref(texture); gsk_render_node_unref(node); g_object_unref(paintable);
}
static hb_obj *snippet(const char *title)
{
    hb_obj *s = hb_obj_new("snippet");
    hb_obj_set_str(s, "title", title);
    hb_obj_set_str(s, "name", "Wrong field");
    hb_obj_set_str(s, "body", "# fixture");
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    return s;
}
static hb_obj *host(const char *canonical, const char *legacy)
{
    hb_obj *h = hb_obj_new("host");
    hb_obj_set_str(h, "proto", "ssh");
    hb_obj_set_str(h, "address", "fixture.invalid");
    hb_obj_set_str(h, "name", "Startup form fixture");
    hb_obj_set_str(h, "auth", "ask");
    hb_obj_set_str(h, "startup_snippet", canonical);
    hb_obj_set_str(h, "snippet", legacy);
    g_assert_cmpint(hb_vault_put(vault(), h), ==, HB_OK);
    return h;
}
static HostForm *open_form(HbWindow *win, hb_obj *host)
{
    hb_host_form_open(GTK_WIDGET(win), hb_store_default(), hb_obj_id(host)); pump();
    AdwDialog *dlg = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(win));
    g_assert_nonnull(dlg);
    HostForm *f = g_object_get_data(G_OBJECT(dlg), "hb-form");
    g_assert_nonnull(f);
    g_assert_cmpint(gtk_widget_get_width(adw_dialog_get_child(dlg)), ==, 520);
    return f;
}
static const char *selection(HostForm *f)
{
    guint selected = gtk_drop_down_get_selected(GTK_DROP_DOWN(f->snip_dd));
    g_assert_cmpuint(selected, <, f->snip_ids->len);
    const char *id = g_ptr_array_index(f->snip_ids, selected);
    return id ? id : "";
}
static const char *selection_label(HostForm *f)
{
    GtkDropDown *dd = GTK_DROP_DOWN(f->snip_dd);
    return gtk_string_list_get_string(GTK_STRING_LIST(gtk_drop_down_get_model(dd)),
                                      gtk_drop_down_get_selected(dd));
}
static void select_id(HostForm *f, const char *id)
{
    for (guint i = 0; i < f->snip_ids->len; i++)
        if (!g_strcmp0(g_ptr_array_index(f->snip_ids, i), id)) {
            gtk_drop_down_set_selected(GTK_DROP_DOWN(f->snip_dd), i); return;
        }
    g_error("Expected snippet ID is missing from dropdown");
}
static void saved_selection(HostForm *f, const char *host_id, const char *expected)
{
    g_signal_emit_by_name(f->save_btn, "clicked"); pump();
    hb_obj *stored = NULL;
    g_assert_cmpint(hb_vault_get(vault(), host_id, &stored), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(stored, "startup_snippet"), ==, expected);
    hb_obj_free(stored);
}
static GtkWidget *find_label(GtkWidget *widget, const char *text)
{
    if (GTK_IS_LABEL(widget) && !g_strcmp0(gtk_label_get_text(GTK_LABEL(widget)), text))
        return widget;
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child)) {
        GtkWidget *found = find_label(child, text);
        if (found) return found;
    }
    return NULL;
}
static void titles_and_refresh(void)
{
    hb_obj *a = snippet("Same <title> & fixture"), *b = snippet("Same <title> & fixture");
    hb_obj *h = host(hb_obj_id(b), NULL);
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(b));
    g_assert_cmpstr(selection_label(f), ==, "Same <title> & fixture");
    hb_obj_set_str(b, "title", "Renamed <title> & fixture");
    g_assert_cmpint(hb_vault_put(vault(), b), ==, HB_OK);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(b));
    g_assert_cmpstr(selection_label(f), ==, "Renamed <title> & fixture");
    capture(win, f, "startup-host-title.png");
    g_autofree char *long_title = g_strnfill(600, 'W');
    hb_obj_set_str(b, "title", long_title);
    g_assert_cmpint(hb_vault_put(vault(), b), ==, HB_OK); pump();
    g_assert_cmpstr(selection(f), ==, hb_obj_id(b));
    g_assert_cmpstr(selection_label(f), ==, long_title);
    GtkWidget *long_label = find_label(f->snip_dd, long_title);
    g_assert_nonnull(long_label);
    g_assert_cmpint(gtk_label_get_ellipsize(GTK_LABEL(long_label)), ==, PANGO_ELLIPSIZE_END);
    g_assert_cmpstr(gtk_widget_get_tooltip_text(long_label), ==, long_title);
    g_assert_cmpint(gtk_widget_get_width(adw_dialog_get_child(f->dlg)), ==, 520);
    select_id(f, hb_obj_id(a));
    hb_obj_set_str(b, "title", "Another title");
    g_assert_cmpint(hb_vault_put(vault(), b), ==, HB_OK);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(a)); /* preserve unsaved selection */
    saved_selection(f, hb_obj_id(h), hb_obj_id(a));
    f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(a));
    g_assert_cmpstr(selection_label(f), ==, "Same <title> & fixture");
    close_window(win); hb_obj_free(h); hb_obj_free(a); hb_obj_free(b);
}
static void deleted_selection(void)
{
    hb_obj *s = snippet("Deleted form fixture"), *h = host(hb_obj_id(s), NULL);
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    hb_obj *replacement = snippet("Deleted form fixture");
    g_assert_cmpstr(selection(f), ==, hb_obj_id(s));
    g_autofree char *label = g_strdup_printf(_("不可用的代码片段：%s"), hb_obj_id(s));
    g_assert_cmpstr(selection_label(f), ==, label);
    capture(win, f, "startup-host-unavailable.png");
    saved_selection(f, hb_obj_id(h), hb_obj_id(s));
    f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(s));
    g_assert_cmpint(hb_vault_undelete(vault(), hb_obj_id(s)), ==, HB_OK);
    g_assert_cmpstr(selection_label(f), ==, "Deleted form fixture");
    g_assert_cmpstr(selection(f), ==, hb_obj_id(s));
    close_window(win); hb_obj_free(h); hb_obj_free(s); hb_obj_free(replacement);
}
static void legacy_reference(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    g_autofree char *title = g_strdup_printf("Legacy fixture %u", ++serial);
    hb_obj *s = snippet(title), *other = mode == 1 ? snippet(title) : NULL;
    const char *legacy = mode == 2 ? "missing legacy title" : mode == 3 ? hb_obj_id(s) : title;
    const char *canonical = mode == 4 ? "" : mode == 5 ? "missing-canonical-id" : NULL;
    hb_obj *h = host(canonical, legacy);
    const char *expected = canonical ? canonical : (mode == 0 || mode == 3) ? hb_obj_id(s) : legacy;
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, expected);
    if (mode == 1) {
        /* Resolving a duplicate while the form is open must not silently pick
         * a command. Only explicit selection changes the retained reference. */
        g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(other)), ==, HB_OK);
        g_assert_cmpstr(selection(f), ==, legacy);
    }
    saved_selection(f, hb_obj_id(h), expected);
    f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, expected);
    close_window(win); hb_obj_free(h); hb_obj_free(s);
    if (other) hb_obj_free(other);
}
static void explicit_clear(void)
{
    hb_obj *s = snippet("Clear legacy fixture"), *h = host(NULL, "Clear legacy fixture");
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, hb_obj_id(s));
    select_id(f, NULL);
    hb_obj_set_str(s, "title", "Renamed after clear");
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    g_assert_cmpstr(selection(f), ==, "");
    saved_selection(f, hb_obj_id(h), "");
    f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, "");
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void missing_id_is_not_a_title(void)
{
    const char *missing = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
    hb_obj *s = snippet(missing), *h = host(NULL, missing);
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    g_assert_cmpstr(selection(f), ==, missing);
    g_assert_cmpstr(selection(f), !=, hb_obj_id(s));
    saved_selection(f, hb_obj_id(h), missing);
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
static void closed_form(void)
{
    hb_obj *s = snippet("Closed form fixture"), *h = host(hb_obj_id(s), NULL);
    HbWindow *win = window(); HostForm *f = open_form(win, h);
    AdwDialog *dlg = g_object_ref(f->dlg);
    adw_dialog_force_close(dlg); pump();
    g_assert_true(f->dead);
    g_assert_cmpuint(f->snippet_changed, ==, 0);
    hb_obj_set_str(s, "title", "Changed after close");
    g_assert_cmpint(hb_vault_put(vault(), s), ==, HB_OK);
    g_assert_cmpstr(selection_label(f), ==, "Closed form fixture");
    g_object_unref(dlg); pump();
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(s)), ==, HB_OK);
    close_window(win); hb_obj_free(h); hb_obj_free(s);
}
#include "store-fixture.h"

static void shared_credential(void)
{
    HbWindow *win = window();
    hb_obj *cred = hb_obj_new("cred"), *h = host(NULL, NULL);
    hb_obj_set_str(cred, "name", "Shared fixture");
    g_assert_cmpint(hb_vault_create_credential(vault(), cred, "shared"), ==, HB_OK);
    g_assert_cmpint(hb_vault_set_secret(vault(), hb_obj_id(h), "password", "stale"), ==, HB_OK);
    HostForm *f = open_form(win, h);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f->auth_dd), 2);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f->cred_dd), 1);
    g_assert_cmpstr(selected_credential(f), ==, hb_obj_id(cred));
    g_assert_false(gtk_widget_get_visible(f->pw_box));
    g_signal_emit_by_name(f->save_btn, "clicked"); pump();
    char *secret = hb_vault_get_host_password(vault(), hb_obj_id(h));
    g_assert_cmpstr(secret, ==, "shared"); hb_secret_free(secret);
    f = open_form(win, h);
    g_assert_cmpstr(selected_credential(f), ==, hb_obj_id(cred));
    g_assert_cmpint(hb_vault_delete(vault(), hb_obj_id(cred)), ==, HB_OK);
    g_signal_emit_by_name(f->save_btn, "clicked"); pump();
    g_assert_true(gtk_widget_get_visible(f->err_l));
    g_assert_null(hb_vault_get_host_password(vault(), hb_obj_id(h)));
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f->cred_dd), 0);
    g_signal_emit_by_name(f->save_btn, "clicked"); pump();
    g_assert_null(hb_vault_get_host_password(vault(), hb_obj_id(h)));
    close_window(win); hb_obj_free(cred); hb_obj_free(h);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-host-startup-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.HostStartupTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_func("/host-startup/credential", shared_credential);
    g_test_add_func("/host-startup/titles-and-refresh", titles_and_refresh);
    g_test_add_func("/host-startup/deleted-selection", deleted_selection);
    g_test_add_data_func("/host-startup/legacy-unique", GINT_TO_POINTER(0), legacy_reference);
    g_test_add_data_func("/host-startup/legacy-ambiguous", GINT_TO_POINTER(1), legacy_reference);
    g_test_add_data_func("/host-startup/legacy-missing", GINT_TO_POINTER(2), legacy_reference);
    g_test_add_data_func("/host-startup/legacy-id", GINT_TO_POINTER(3), legacy_reference);
    g_test_add_data_func("/host-startup/canonical-empty", GINT_TO_POINTER(4), legacy_reference);
    g_test_add_data_func("/host-startup/canonical-missing", GINT_TO_POINTER(5), legacy_reference);
    g_test_add_func("/host-startup/explicit-clear", explicit_clear);
    g_test_add_func("/host-startup/missing-id-not-title", missing_id_is_not_a_title);
    g_test_add_func("/host-startup/closed-form", closed_form);
    int result = g_test_run();
    g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir);
    return result;
}
