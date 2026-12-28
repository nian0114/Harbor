#include "../src/hb-window.h"
#include "../src/hb-store.h"
#include <harbor/harbor_core.h>
#include <glib/gstdio.h>
#include <adwaita.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static AdwToast *last_toast;
void __real_adw_toast_overlay_add_toast(AdwToastOverlay *, AdwToast *);
void __wrap_adw_toast_overlay_add_toast(AdwToastOverlay *overlay, AdwToast *toast)
{
    g_set_object(&last_toast, toast);
    __real_adw_toast_overlay_add_toast(overlay, toast);
}
static void pump(void)
{
    gint64 until = g_get_monotonic_time() + 60000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
typedef struct { guint calls, destroys; GtkWidget *close; gboolean dismiss, active; } Reply;
static void action(gpointer ud)
{
    Reply *r = ud;
    r->calls++;
    r->active = TRUE;
    if (r->close) gtk_window_destroy(GTK_WINDOW(r->close));
    if (r->dismiss) adw_toast_dismiss(last_toast);
    g_assert_cmpuint(r->destroys, ==, 0);
    r->active = FALSE;
}
static void destroyed(gpointer ud)
{
    Reply *r = ud;
    g_assert_false(r->active);
    r->destroys++;
}
static GtkWidget *window(void)
{
    g_clear_object(&last_toast);
    GtkWidget *win = GTK_WIDGET(hb_window_new(app));
    g_object_ref_sink(win);
    gtk_window_set_default_size(GTK_WINDOW(win), 1000, 800);
    gtk_window_present(GTK_WINDOW(win)); pump();
    return win;
}
static void close_window(GtkWidget *win)
{
    gtk_window_destroy(GTK_WINDOW(win));
    g_object_unref(win);
    g_clear_object(&last_toast); pump();
}
static void toast_action(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    GtkWidget *win = window();
    Reply reply = {0};
    hb_window_toast_action2(HB_WINDOW(win), "Toast fixture", "Undo fixture", 9,
                            G_CALLBACK(action), destroyed, &reply);
    pump(); g_assert_nonnull(last_toast);
    g_assert_cmpuint(adw_toast_get_timeout(last_toast), ==, 9);
    if (mode == 0) {
        g_signal_emit_by_name(last_toast, "button-clicked");
        g_signal_emit_by_name(last_toast, "button-clicked");
        g_assert_cmpuint(reply.calls, ==, 1);
        adw_toast_dismiss(last_toast); pump();
    } else if (mode == 1) {
        adw_toast_dismiss(last_toast); pump();
        g_assert_cmpuint(reply.destroys, ==, 1);
        g_signal_emit_by_name(last_toast, "button-clicked");
        g_assert_cmpuint(reply.calls, ==, 0);
    } else if (mode == 2 || mode == 4) {
        reply.close = mode == 2 ? win : NULL;
        reply.dismiss = mode == 4;
        g_signal_emit_by_name(last_toast, "button-clicked"); pump();
        g_signal_emit_by_name(last_toast, "button-clicked");
        g_assert_cmpuint(reply.calls, ==, 1);
    } else {
        gtk_window_destroy(GTK_WINDOW(win)); pump();
        g_signal_emit_by_name(last_toast, "button-clicked");
        g_assert_cmpuint(reply.calls, ==, 0);
    }
    close_window(win);
    g_assert_cmpuint(reply.destroys, ==, 1);
}
static GtkWidget *find_button(GtkWidget *widget, const char *label)
{
    if (GTK_IS_BUTTON(widget) && !g_strcmp0(gtk_button_get_label(GTK_BUTTON(widget)), label))
        return widget;
    for (GtkWidget *c = gtk_widget_get_first_child(widget); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_button(c, label);
        if (found) return found;
    }
    return NULL;
}
static void action_preempts_info(void)
{
    GtkWidget *win = window();
    Reply reply = {0};
    hb_window_toast(HB_WINDOW(win), "Previous failure"); pump();
    hb_window_toast_action2(HB_WINDOW(win), "Retry succeeded", "Undo retry", 9,
                            G_CALLBACK(action), destroyed, &reply);
    pump();
    GtkWidget *button = find_button(win, "Undo retry");
    g_assert_nonnull(button);
    g_assert_true(gtk_widget_get_mapped(button));
    g_signal_emit_by_name(button, "clicked"); pump();
    g_assert_cmpuint(reply.calls, ==, 1);
    close_window(win);
    g_assert_cmpuint(reply.destroys, ==, 1);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-toast-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.ToastTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    g_test_add_data_func("/toast/once", GINT_TO_POINTER(0), toast_action);
    g_test_add_data_func("/toast/dismissed", GINT_TO_POINTER(1), toast_action);
    g_test_add_data_func("/toast/close-from-action", GINT_TO_POINTER(2), toast_action);
    g_test_add_data_func("/toast/closed-window", GINT_TO_POINTER(3), toast_action);
    g_test_add_data_func("/toast/dismiss-from-action", GINT_TO_POINTER(4), toast_action);
    g_test_add_func("/toast/action-preempts-info", action_preempts_info);
    int result = g_test_run();
    g_clear_object(&last_toast); g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir);
    return result;
}
