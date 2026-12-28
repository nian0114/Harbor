#include "hb-form-editor.h"
#include <adwaita.h>
#include <glib/gi18n.h>
#include <string.h>

static void settle(void)
{
    gint64 until = g_get_monotonic_time() + 150000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}

static char *contents(GtkTextBuffer *buffer)
{
    GtkTextIter a, b;
    gtk_text_buffer_get_bounds(buffer, &a, &b);
    return gtk_text_buffer_get_text(buffer, &a, &b, FALSE);
}

static void editor_contract(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    GtkWidget *win = gtk_window_new(), *editor;
    g_object_ref_sink(win);
    GtkWidget *surface = hb_form_editor_new(mode, mode ? 0 : 140, &editor);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_box_append(GTK_BOX(box), surface);
    gtk_window_set_child(GTK_WINDOW(win), box);
    gtk_window_set_default_size(GTK_WINDOW(win), 800, 400);
    gtk_window_present(GTK_WINDOW(win)); settle();
    GtkTextBuffer *buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor));
    g_assert_true(gtk_text_buffer_get_enable_undo(buffer));
    const PangoFontDescription *font = pango_context_get_font_description(gtk_widget_get_pango_context(editor));
    g_assert_cmpint(pango_font_description_get_size(font), ==, 13 * PANGO_SCALE);
    g_assert_cmpint(pango_font_description_get_weight(font), ==, PANGO_WEIGHT_NORMAL);
    g_assert_null(strstr(pango_font_description_get_family(font), "Mono"));
    gtk_text_buffer_set_text(buffer, "first\nsecond\nthird", -1); settle();
    GtkTextIter iter;
    GdkRectangle first, second;
    gtk_text_buffer_get_start_iter(buffer, &iter);
    gtk_text_view_get_iter_location(GTK_TEXT_VIEW(editor), &iter, &first);
    gtk_text_buffer_get_iter_at_line(buffer, &iter, 1);
    gtk_text_view_get_iter_location(GTK_TEXT_VIEW(editor), &iter, &second);
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(surface, surface, &bounds));
    int expected_height = mode ? mode * (second.y - first.y) + 20 : 140;
    g_test_message("editor rows=%d: line=%d outer=%g", mode, second.y - first.y, bounds.size.height);
    g_assert_cmpfloat(bounds.size.height, ==, expected_height);

    /* Eight-space stops repeat past the explicitly supplied tab array. */
    gtk_text_buffer_set_text(buffer, "\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\tX", -1);
    settle();
    PangoLayout *space = gtk_widget_create_pango_layout(editor, " ");
    PangoRectangle advance;
    pango_layout_get_extents(space, NULL, &advance);
    double step = 8.0 * advance.width / PANGO_SCALE;
    g_object_unref(space);
    gtk_text_buffer_get_start_iter(buffer, &iter);
    gtk_text_view_get_iter_location(GTK_TEXT_VIEW(editor), &iter, &first);
    for (int i = 1; i <= 16; i++) {
        gtk_text_buffer_get_iter_at_offset(buffer, &iter, i);
        gtk_text_view_get_iter_location(GTK_TEXT_VIEW(editor), &iter, &second);
        g_assert_cmpint(second.y, ==, first.y);
        g_assert_cmpfloat_with_epsilon(second.x - first.x, i * step, 1.0);
    }

    const char *original = N_("  中文 draft\t{{value}}\n\nend  ");
    gtk_text_buffer_set_text(buffer, original, -1);
    gtk_text_buffer_begin_user_action(buffer);
    gtk_text_buffer_get_end_iter(buffer, &iter);
    gtk_text_buffer_insert(buffer, &iter, N_("\n追加 additional\ttext"), -1);
    gtk_text_buffer_end_user_action(buffer);
    g_autofree char *edited = contents(buffer);
    g_assert_cmpstr(edited, ==, N_("  中文 draft\t{{value}}\n\nend  \n追加 additional\ttext"));
    g_assert_true(gtk_widget_activate_action(editor, "text.undo", NULL));
    g_autofree char *undone = contents(buffer);
    g_assert_cmpstr(undone, ==, original);
    g_assert_true(gtk_widget_activate_action(editor, "text.redo", NULL));
    g_autofree char *redone = contents(buffer);
    g_assert_cmpstr(redone, ==, edited);

    GString *long_text = g_string_new("");
    for (int i = 0; i < 25; i++) g_string_append(long_text, "A long rule with spaces and tabs\tthat wraps in a narrow field\n");
    gtk_text_buffer_set_text(buffer, long_text->str, -1);
    gtk_window_set_default_size(GTK_WINDOW(win), 240, 400); settle();
    g_assert_true(gtk_widget_compute_bounds(surface, surface, &bounds));
    g_assert_cmpfloat(bounds.size.height, ==, expected_height);
    GtkAdjustment *scroll = gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(surface));
    g_assert_cmpfloat(gtk_adjustment_get_upper(scroll), >, gtk_adjustment_get_page_size(scroll));
    gtk_text_buffer_get_iter_at_offset(buffer, &iter, 5);
    GtkTextIter anchor;
    gtk_text_buffer_get_iter_at_offset(buffer, &anchor, 23);
    gtk_text_buffer_select_range(buffer, &iter, &anchor);
    g_assert_true(gtk_widget_grab_focus(editor));
    gtk_window_set_default_size(GTK_WINDOW(win), 800, 400); settle();
    g_autofree char *after_resize = contents(buffer);
    g_assert_cmpstr(after_resize, ==, long_text->str);
    g_assert_true(gtk_widget_compute_bounds(surface, surface, &bounds));
    g_assert_cmpfloat(bounds.size.height, ==, expected_height);
    GtkCssProvider *skin = gtk_css_provider_new();
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(skin),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    const char *themes[] = {"harbor-light", "nordic-mist", "warm-sand",
        "midnight-slate", "graphite-pro", "forest-night", "harbor-light"};
    for (guint i = 0; i < G_N_ELEMENTS(themes); i++) {
        g_autofree char *dir = g_path_get_dirname(TEST_STYLE_PATH);
        g_autofree char *path = g_strdup_printf("%s/theme-%s.css", dir, themes[i]);
        gtk_css_provider_load_from_path(skin, path); settle();
        g_assert_true(gtk_widget_compute_bounds(surface, surface, &bounds));
        g_assert_cmpfloat(bounds.size.height, ==, expected_height);
        g_assert_true(gtk_widget_has_focus(editor));
        g_assert_true(gtk_text_buffer_get_selection_bounds(buffer, &iter, &anchor));
        g_assert_cmpint(gtk_text_iter_get_offset(&iter), ==, 5);
        g_assert_cmpint(gtk_text_iter_get_offset(&anchor), ==, 23);
        g_autofree char *skinned = contents(buffer);
        g_assert_cmpstr(skinned, ==, long_text->str);
    }
    gtk_style_context_remove_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(skin));
    g_object_unref(skin);
    g_string_free(long_text, TRUE);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win);
}

static void placeholder_contract(void)
{
    GtkWidget *win = gtk_window_new(), *editor;
    g_object_ref_sink(win);
    GtkWidget *surface = hb_form_editor_new(3, 0, &editor);
    gtk_window_set_child(GTK_WINDOW(win), surface);
    gtk_window_set_default_size(GTK_WINDOW(win), 430, 100);
    hb_form_editor_set_placeholder(editor, "sudo systemctl restart {{service}}");
    gtk_window_present(GTK_WINDOW(win)); settle();
    GtkWidget *label = g_object_get_data(G_OBJECT(editor), "form-placeholder");
    GtkTextBuffer *buffer = g_object_ref(gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor)));
    g_assert_true(gtk_widget_get_visible(label));
    g_assert_false(gtk_widget_get_can_target(label));
    g_assert_false(gtk_text_buffer_get_can_undo(buffer));
    g_autofree char *empty = contents(buffer);
    g_assert_cmpstr(empty, ==, "");
    g_signal_emit_by_name(editor, "preedit-changed", N_("中"));
    g_assert_false(gtk_widget_get_visible(label));
    g_assert_cmpint(gtk_text_buffer_get_char_count(buffer), ==, 0);
    g_signal_emit_by_name(editor, "preedit-changed", "");
    g_assert_true(gtk_widget_get_visible(label));
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(buffer, &end);
    gtk_text_buffer_begin_user_action(buffer);
    gtk_text_buffer_insert(buffer, &end, N_("中文\t{{value}}"), -1);
    gtk_text_buffer_end_user_action(buffer);
    g_assert_false(gtk_widget_get_visible(label));
    gtk_text_buffer_undo(buffer);
    g_assert_true(gtk_widget_get_visible(label));
    gtk_text_buffer_redo(buffer);
    g_assert_false(gtk_widget_get_visible(label));
    g_autofree char *typed = contents(buffer);
    g_assert_cmpstr(typed, ==, N_("中文\t{{value}}"));
    gtk_text_buffer_set_text(buffer, "", -1);
    gtk_window_set_default_size(GTK_WINDOW(win), 180, 100); settle();
    graphene_rect_t hint;
    g_assert_true(gtk_widget_compute_bounds(label, editor, &hint));
    g_assert_cmpfloat(hint.origin.x, ==, 12);
    g_assert_cmpfloat(hint.size.width, ==, gtk_widget_get_width(editor) - 24);
    g_assert_cmpfloat(hint.origin.x + hint.size.width, ==, gtk_widget_get_width(editor) - 12);
    g_assert_true(gtk_widget_get_visible(label));
    g_assert_cmpint(pango_layout_get_line_count(gtk_label_get_layout(GTK_LABEL(label))), >, 1);
    const PangoFontDescription *font = pango_context_get_font_description(gtk_widget_get_pango_context(label));
    g_assert_cmpint(pango_font_description_get_size(font), ==, 13 * PANGO_SCALE);
    g_assert_cmpint(pango_font_description_get_weight(font), ==, PANGO_WEIGHT_NORMAL);
    gtk_window_destroy(GTK_WINDOW(win)); g_object_unref(win);
    gtk_text_buffer_set_text(buffer, "retained after editor destruction", -1);
    g_object_unref(buffer);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); adw_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_test_add_data_func("/form-editor/rules", GINT_TO_POINTER(2), editor_contract);
    g_test_add_data_func("/form-editor/snippet", GINT_TO_POINTER(3), editor_contract);
    g_test_add_data_func("/form-editor/test-sample", GINT_TO_POINTER(0), editor_contract);
    g_test_add_func("/form-editor/placeholder", placeholder_contract);
    int result = g_test_run();
    gtk_style_context_remove_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css));
    g_object_unref(css);
    return result;
}
