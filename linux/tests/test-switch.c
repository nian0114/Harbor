#include "hb-switch.h"
#include <adwaita.h>
#include <string.h>

static void settle(void)
{
    gint64 until = g_get_monotonic_time() + 200000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}

static GtkWidget *slider(GtkWidget *sw)
{
    for (GtkWidget *child = gtk_widget_get_first_child(sw); child;
         child = gtk_widget_get_next_sibling(child))
        if (!strcmp(gtk_widget_get_css_name(child), "slider")) return child;
    g_assert_not_reached();
}

static void assert_geometry(GtkWidget *sw, gboolean on, gboolean rtl)
{
    int minimum, natural;
    gtk_widget_measure(sw, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
    g_assert_cmpint(minimum, ==, 38);
    g_assert_cmpint(natural, ==, 38);
    gtk_widget_measure(sw, GTK_ORIENTATION_VERTICAL, -1, &minimum, &natural, NULL, NULL);
    g_assert_cmpint(minimum, ==, 20);
    g_assert_cmpint(natural, ==, 20);
    graphene_rect_t bounds, track;
    g_assert_true(gtk_widget_compute_bounds(sw, sw, &track));
    g_assert_cmpfloat(track.size.width, ==, 38);
    g_assert_cmpfloat(track.size.height, ==, 20);
    g_assert_true(gtk_widget_compute_bounds(slider(sw), sw, &bounds));
    g_assert_cmpfloat(bounds.size.width, ==, 16);
    g_assert_cmpfloat(bounds.size.height, ==, 16);
    g_assert_cmpfloat(bounds.origin.x - track.origin.x, ==, (on != rtl) ? 20 : 2);
    g_assert_cmpfloat(bounds.origin.y - track.origin.y, ==, 2);
}

static void changed(GtkSwitch *sw, GParamSpec *pspec, guint *count)
{
    (void)sw; (void)pspec;
    (*count)++;
}

static void geometry_and_activation(void)
{
    GtkWidget *win = gtk_window_new();
    g_object_ref_sink(win);
    GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    GtkWidget *label = gtk_label_new("Monitor");
    GtkWidget *sw = hb_switch_new();
    gtk_widget_set_valign(sw, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(row), label);
    gtk_box_append(GTK_BOX(row), sw);
    gtk_window_set_child(GTK_WINDOW(win), row);
    gtk_window_present(GTK_WINDOW(win));
    g_assert_cmpint(gtk_accessible_get_accessible_role(GTK_ACCESSIBLE(sw)), ==, GTK_ACCESSIBLE_ROLE_SWITCH);
    g_assert_true(gtk_widget_get_focusable(sw));
    guint notifications = 0;
    g_signal_connect(sw, "notify::active", G_CALLBACK(changed), &notifications);
    GtkCssProvider *skin = gtk_css_provider_new();
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(skin),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    const char *themes[] = {"harbor-light", "nordic-mist", "warm-sand",
        "midnight-slate", "graphite-pro", "forest-night", "harbor-light"};
    for (guint i = 0; i < G_N_ELEMENTS(themes); i++) {
        g_test_message("switch geometry: %s", themes[i]);
        g_autofree char *file = g_strdup_printf("%s/theme-%s.css", TEST_DATA_DIR, themes[i]);
        gtk_css_provider_load_from_path(skin, file);
        settle();
        int row_width = gtk_widget_get_width(row);
        for (int rtl = 0; rtl < 2; rtl++) {
            gtk_widget_set_direction(sw, rtl ? GTK_TEXT_DIR_RTL : GTK_TEXT_DIR_LTR);
            for (int on = 0; on < 2; on++) {
                gtk_switch_set_active(GTK_SWITCH(sw), on);
                settle();
                assert_geometry(sw, on, rtl);
                g_assert_cmpint(gtk_widget_get_width(row), ==, row_width);
                gtk_widget_set_state_flags(sw, GTK_STATE_FLAG_PRELIGHT | GTK_STATE_FLAG_FOCUS_VISIBLE, FALSE);
                settle();
                assert_geometry(sw, on, rtl);
                gtk_widget_unset_state_flags(sw, GTK_STATE_FLAG_PRELIGHT | GTK_STATE_FLAG_FOCUS_VISIBLE);
            }
        }
        guint before = notifications;
        gboolean active = gtk_switch_get_active(GTK_SWITCH(sw));
        g_assert_true(gtk_widget_activate(sw));
        settle();
        g_assert_cmpint(gtk_switch_get_active(GTK_SWITCH(sw)), ==, !active);
        g_assert_cmpuint(notifications, ==, before + 1);
        assert_geometry(sw, !active, TRUE);
        g_assert_cmpint(gtk_widget_get_width(row), ==, row_width);
    }
    gtk_style_context_remove_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(skin));
    g_object_unref(skin);
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    GtkCssProvider *css = gtk_css_provider_new();
    g_autofree char *file = g_build_filename(TEST_DATA_DIR, "style.css", NULL);
    gtk_css_provider_load_from_path(css, file);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_test_add_func("/switch/geometry-and-activation", geometry_and_activation);
    int result = g_test_run();
    gtk_style_context_remove_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(css));
    g_object_unref(css);
    return result;
}
