/* XTest events enter the real GDK/GTK event pipeline. The send entry point is
 * observed here; separate GTK/PTY tests verify the downstream delivery flow. */
#include "../src/hb-snippets-view.c"
#include <glib/gstdio.h>
#include <gdk/x11/gdkx.h>
#include <X11/XKBlib.h>
#include <X11/keysym.h>
#include <dlfcn.h>

int hb_opt_restart = 0;
static GtkApplication *app;
static Display *display;
static void *xtst;
static int (*fake_motion)(Display *, int, int, int, unsigned long);
static int (*fake_button)(Display *, unsigned int, Bool, unsigned long);
static int (*fake_key)(Display *, unsigned int, Bool, unsigned long);
static guint sends;
static char *sent_id;
void __wrap_hb_snippet_send(GtkWidget *win, HbStore *store, const char *id)
{
    g_assert_true(HB_IS_WINDOW(win));
    g_assert_nonnull(hb_store_vault(store));
    sends++;
    g_free(sent_id); sent_id = g_strdup(id);
}
static void pump_for(gint64 milliseconds)
{
    gint64 until = g_get_monotonic_time() + milliseconds * 1000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    } while (g_get_monotonic_time() < until);
}
static void pump(void) { pump_for(70); }
static GtkWidget *find_button(GtkWidget *w, const char *tooltip)
{
    if (GTK_IS_BUTTON(w) && !g_strcmp0(gtk_widget_get_tooltip_text(w), tooltip)) return w;
    for (GtkWidget *c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
        GtkWidget *found = find_button(c, tooltip);
        if (found) return found;
    }
    return NULL;
}
static void focus(GtkWidget *win)
{
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(win));
    XSetInputFocus(display, gdk_x11_surface_get_xid(surface), RevertToParent, CurrentTime);
    XFlush(display); pump();
    g_assert_true(gtk_window_is_active(GTK_WINDOW(win)));
}
typedef struct { GtkWidget *win, *card; HbSnippetsView *view; hb_obj *snippet; } Fixture;
static Fixture fixture(void)
{
    hb_vault *vault = hb_store_vault(hb_store_default());
    hb_obj **items = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(vault, "snippet", &items, &n), ==, HB_OK);
    for (size_t i = 0; i < n; i++) hb_vault_delete(vault, hb_obj_id(items[i]));
    hb_obj_list_free(items, n);
    hb_obj *s = hb_obj_new("snippet");
    hb_obj_set_str(s, "title", "Activation fixture");
    hb_obj_set_str(s, "body", "echo do-not-execute");
    hb_obj_set_str(s, "scope", "global");
    g_assert_cmpint(hb_vault_put(vault, s), ==, HB_OK);
    Fixture f = {0};
    f.snippet = s;
    f.view = HB_SNIPPETS_VIEW(hb_snippets_view_new(hb_store_default()));
    f.win = GTK_WIDGET(hb_window_new(app)); g_object_ref_sink(f.win);
    hb_window_add_tab(HB_WINDOW(f.win), "activation", "Snippets", "snippet",
                      GTK_WIDGET(f.view), TRUE, FALSE);
    gtk_window_set_default_size(GTK_WINDOW(f.win), 1100, 800);
    gtk_window_present(GTK_WINDOW(f.win)); pump(); focus(f.win);
    f.card = gtk_widget_get_first_child(f.view->list);
    g_assert_true(GTK_IS_BUTTON(f.card));
    sends = 0; g_clear_pointer(&sent_id, g_free);
    return f;
}
static void close_fixture(Fixture *f)
{
    gtk_window_destroy(GTK_WINDOW(f->win)); g_object_unref(f->win);
    hb_obj_free(f->snippet); pump();
}
static void move_to(GtkWidget *widget, double dx, double dy)
{
    GtkWidget *win = GTK_WIDGET(gtk_widget_get_root(widget));
    graphene_point_t point = GRAPHENE_POINT_INIT(dx, dy), out;
    g_assert_true(gtk_widget_compute_point(widget, win, &point, &out));
    Window child; int root_x, root_y;
    Window xid = gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(win)));
    XTranslateCoordinates(display, xid, DefaultRootWindow(display), (int)out.x, (int)out.y,
                          &root_x, &root_y, &child);
    fake_motion(display, -1, root_x, root_y, 0);
    XFlush(display); pump();
}
static void mouse(gboolean pressed)
{ fake_button(display, 1, pressed, 0); XFlush(display); pump(); }
static void key(KeySym sym, gboolean pressed)
{
    KeyCode code = XKeysymToKeycode(display, sym); g_assert_cmpuint(code, >, 0);
    fake_key(display, code, pressed, 0); XFlush(display); pump();
}
static void pointer_activation(void)
{
    Fixture f = fixture();
    int y = gtk_widget_get_height(f.card) - 15;
    move_to(f.card, 80, y); mouse(TRUE);
    g_assert_cmpuint(sends, ==, 0);
    mouse(FALSE); g_assert_cmpuint(sends, ==, 1);
    g_assert_cmpstr(sent_id, ==, hb_obj_id(f.snippet));
    close_fixture(&f);
}
static void pointer_cancel(gconstpointer data)
{
    int mode = GPOINTER_TO_INT(data);
    Fixture f = fixture();
    int y = gtk_widget_get_height(f.card) - 15;
    move_to(f.card, 80, y); mouse(TRUE);
    if (mode == 0) move_to(f.card, 110, y); /* drag stays inside */
    else if (mode == 1) {
        move_to(f.card, 80, gtk_widget_get_height(f.card) + 40);
        move_to(f.card, 80, y); /* returning cannot rearm */
    } else if (mode == 2) {
        hb_snippets_view_show_hist(f.view, TRUE); pump();
        hb_snippets_view_show_hist(f.view, FALSE); pump();
    } else if (mode == 3) {
        GtkWidget *other = gtk_application_window_new(app); g_object_ref_sink(other);
        gtk_window_present(GTK_WINDOW(other)); pump(); focus(other); focus(f.win);
        gtk_window_destroy(GTK_WINDOW(other)); g_object_unref(other); pump();
    } else move_to(f.card, 80, gtk_widget_get_height(f.card) + 40);
    mouse(FALSE); g_assert_cmpuint(sends, ==, 0);
    close_fixture(&f);
}
static void keyboard_activation(gconstpointer data)
{
    KeySym sym = GPOINTER_TO_UINT(data);
    Fixture f = fixture();
    g_assert_true(gtk_widget_grab_focus(f.card)); pump();
    key(sym, TRUE);
    if (sym == XK_space) g_assert_cmpuint(sends, ==, 0);
    pump_for(900); /* real XKB auto-repeat */
    key(sym, FALSE); pump_for(300);
    g_assert_cmpuint(sends, ==, 1);
    key(sym, TRUE); key(sym, FALSE); pump_for(300);
    g_assert_cmpuint(sends, ==, 2);
    close_fixture(&f);
}
static void keyboard_cancel(void)
{
    Fixture f = fixture();
    g_assert_true(gtk_widget_grab_focus(f.card)); pump();
    key(XK_Control_L, TRUE);
    key(XK_Return, TRUE); key(XK_Return, FALSE);
    key(XK_space, TRUE); key(XK_space, FALSE);
    key(XK_Control_L, FALSE); pump_for(350);
    g_assert_cmpuint(sends, ==, 0);
    key(XK_space, TRUE);
    g_assert_true(gtk_widget_grab_focus(f.view->search)); pump();
    g_assert_true(gtk_widget_grab_focus(f.card)); pump();
    key(XK_space, FALSE); pump_for(350);
    g_assert_cmpuint(sends, ==, 0);
    key(XK_space, TRUE); key(XK_space, FALSE); pump_for(350);
    g_assert_cmpuint(sends, ==, 1);
    close_fixture(&f);
}
static void child_actions(void)
{
    Fixture f = fixture();
    const char *tooltips[] = {_("编辑"), _("删除")};
    for (guint i = 0; i < G_N_ELEMENTS(tooltips); i++) {
        GtkWidget *button = find_button(f.card, tooltips[i]); g_assert_nonnull(button);
        move_to(button, gtk_widget_get_width(button) / 2., gtk_widget_get_height(button) / 2.);
        mouse(TRUE); mouse(FALSE);
        g_assert_cmpuint(sends, ==, 0);
        AdwDialog *dialog = adw_application_window_get_visible_dialog(ADW_APPLICATION_WINDOW(f.win));
        g_assert_nonnull(dialog); adw_dialog_force_close(dialog); pump();
    }
    close_fixture(&f);
}
static void native_activate_and_retired(void)
{
    Fixture f = fixture();
    GtkWidget *old = g_object_ref(f.card);
    g_assert_true(gtk_widget_activate(old)); pump_for(350);
    g_assert_cmpuint(sends, ==, 1);
    hb_snippets_view_show_hist(f.view, TRUE); pump();
    g_assert_true(gtk_widget_activate(old)); pump_for(350);
    g_assert_cmpuint(sends, ==, 1);
    hb_snippets_view_show_hist(f.view, FALSE); pump();
    hb_obj_set_str(f.snippet, "title", "Refresh");
    g_assert_cmpint(hb_vault_put(hb_store_vault(hb_store_default()), f.snippet), ==, HB_OK); pump();
    /* An already queued clicked/accessibility action on a retired card is inert. */
    g_signal_emit_by_name(old, "clicked"); pump();
    g_assert_cmpuint(sends, ==, 1);
    close_fixture(&f);
    g_signal_emit_by_name(old, "clicked"); pump();
    g_assert_cmpuint(sends, ==, 1);
    g_object_unref(old);
}
#include "store-fixture.h"

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    g_autofree char *dir = g_dir_make_tmp("harbor-snippet-activation-XXXXXX", NULL);
    g_setenv("HARBOR_DATA_DIR", dir, TRUE);
    adw_init(); hb_core_init();
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    app = gtk_application_new("dev.harbor.SnippetActivationTests", G_APPLICATION_NON_UNIQUE);
    g_assert_true(g_application_register(G_APPLICATION(app), NULL, NULL));
    init_test_store();
    display = gdk_x11_display_get_xdisplay(gdk_display_get_default());
    xtst = dlopen("libXtst.so.6", RTLD_NOW | RTLD_LOCAL);
    if (!xtst) g_error("X11 integration tests require libXtst.so.6: %s", dlerror());
    fake_motion = dlsym(xtst, "XTestFakeMotionEvent");
    fake_button = dlsym(xtst, "XTestFakeButtonEvent");
    fake_key = dlsym(xtst, "XTestFakeKeyEvent");
    g_assert_nonnull(fake_motion); g_assert_nonnull(fake_button); g_assert_nonnull(fake_key);
    g_assert_true(XkbSetAutoRepeatRate(display, XkbUseCoreKbd, 150, 40));
    g_test_add_func("/snippet-activation/pointer", pointer_activation);
    g_test_add_data_func("/snippet-activation/drag", GINT_TO_POINTER(0), pointer_cancel);
    g_test_add_data_func("/snippet-activation/leave-return", GINT_TO_POINTER(1), pointer_cancel);
    g_test_add_data_func("/snippet-activation/hide-return", GINT_TO_POINTER(2), pointer_cancel);
    g_test_add_data_func("/snippet-activation/window-switch", GINT_TO_POINTER(3), pointer_cancel);
    g_test_add_data_func("/snippet-activation/release-outside", GINT_TO_POINTER(4), pointer_cancel);
    g_test_add_data_func("/snippet-activation/return-repeat", GUINT_TO_POINTER(XK_Return), keyboard_activation);
    g_test_add_data_func("/snippet-activation/space-repeat", GUINT_TO_POINTER(XK_space), keyboard_activation);
    g_test_add_data_func("/snippet-activation/keypad-repeat", GUINT_TO_POINTER(XK_KP_Enter), keyboard_activation);
    g_test_add_func("/snippet-activation/keyboard-cancel", keyboard_cancel);
    g_test_add_func("/snippet-activation/child-actions", child_actions);
    g_test_add_func("/snippet-activation/native-and-retired", native_activate_and_retired);
    int result = g_test_run();
    dlclose(xtst); g_free(sent_id); g_object_unref(app);
    GDir *files = g_dir_open(dir, 0, NULL); const char *name;
    while (files && (name = g_dir_read_name(files))) {
        g_autofree char *path = g_build_filename(dir, name, NULL); g_remove(path);
    }
    if (files) g_dir_close(files);
    g_rmdir(dir);
    return result;
}
