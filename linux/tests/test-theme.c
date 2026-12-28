#include "hb-term-theme.h"
#include <math.h>
#include <string.h>

static void test_lookup(void)
{
    const HbTermTheme *harbor = hb_term_theme_get("harbor");
    g_assert_nonnull(harbor);
    g_assert_cmpstr(harbor->id, ==, "harbor");
    g_assert_true(hb_term_theme_get(NULL) == harbor);
    g_assert_true(hb_term_theme_get("missing") == harbor);
    g_assert_cmpstr(hb_term_theme_get("solarized")->id, ==, "solarized");
    const char *ids[] = { "harbor", "nord", "catppuccin", "gruvbox",
        "everforest", "solarized", "paper-warm", "light", "ubuntu" };
    for (gsize i = 0; i < G_N_ELEMENTS(ids); i++)
        g_assert_cmpstr(hb_term_theme_get(ids[i])->id, ==, ids[i]);
    g_assert_cmpfloat_with_epsilon(harbor->bg.red, 22.0 / 255.0, 0.0001);
}

static void test_palette(void)
{
    const HbTermTheme *theme = hb_term_theme_get("harbor");
    GdkRGBA c;
    hb_term_theme_indexed(theme, 16, &c);
    g_assert_cmpfloat(c.red, ==, 0.0);
    g_assert_cmpfloat(c.green, ==, 0.0);
    g_assert_cmpfloat(c.blue, ==, 0.0);
    hb_term_theme_indexed(theme, 231, &c);
    g_assert_cmpfloat(c.red, ==, 1.0);
    g_assert_cmpfloat(c.green, ==, 1.0);
    g_assert_cmpfloat(c.blue, ==, 1.0);
    hb_term_theme_indexed(theme, 232, &c);
    g_assert_cmpfloat_with_epsilon(c.red, 8.0 / 255.0, 0.0001);
    hb_term_theme_indexed(theme, 255, &c);
    g_assert_cmpfloat_with_epsilon(c.red, 238.0 / 255.0, 0.0001);
}

static void test_gtk_css(void)
{
    gtk_init();
    hb_term_theme_install_css();
    hb_term_theme_install_css(); /* installing twice is harmless */
    GtkWidget *view = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    g_object_ref_sink(view);
    gtk_widget_add_css_class(view, "hb-term-view");
    gtk_widget_add_css_class(view, "theme-harbor");
    g_assert_true(gtk_widget_has_css_class(view, "theme-harbor"));
    g_object_unref(view);
}

int main(int argc, char **argv)
{
    gboolean gtk = argc > 1 && strcmp(argv[1], "--gtk") == 0;
    if (gtk) {
        argc--;
        argv[1] = NULL;
    }
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/theme/lookup", test_lookup);
    g_test_add_func("/theme/indexed-palette", test_palette);
    if (gtk)
        g_test_add_func("/theme/gtk-css", test_gtk_css);
    return g_test_run();
}
