#include "hb-linux-platform.h"
#include "hb-store.h"
#include <glib/gstdio.h>

int hb_opt_restart;
static guint registrations, notifications;
static void receive_call(GDBusConnection *bus, const char *sender, const char *path,
                         const char *iface, const char *method, GVariant *args,
                         GDBusMethodInvocation *invocation, gpointer ctx)
{
    (void)bus; (void)sender; (void)path; (void)iface; (void)ctx;
    if (!strcmp(method, "RegisterStatusNotifierItem")) {
        registrations++;
        g_dbus_method_invocation_return_value(invocation, NULL);
    } else {
        g_assert_cmpstr(method, ==, "Notify");
        const char *title, *body;
        g_variant_get_child(args, 3, "&s", &title);
        g_variant_get_child(args, 4, "&s", &body);
        g_assert_cmpstr(title, ==, "Harbor");
        g_assert_cmpstr(body, ==, "fixture");
        notifications++;
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(u)", 1));
    }
}

static guint publish(GDBusConnection *bus, const char *path, const char *xml)
{
    static const GDBusInterfaceVTable vtable = {.method_call = receive_call};
    g_autoptr(GDBusNodeInfo) info = g_dbus_node_info_new_for_xml(xml, NULL);
    g_assert_nonnull(info);
    GDBusInterfaceInfo *iface = info->interfaces[0];
    g_assert_cmpuint(g_dbus_connection_register_object(bus, path, iface, &vtable,
                                                      NULL, NULL, NULL), >, 0);
    return g_bus_own_name_on_connection(bus, iface->name, G_BUS_NAME_OWNER_FLAGS_NONE,
                                        NULL, NULL, NULL, NULL);
}

#define WAIT_FOR(test) do { \
    gint64 until = g_get_monotonic_time() + 5000000; \
    while (!(test) && g_get_monotonic_time() < until) { \
        g_main_context_iteration(NULL, FALSE); g_usleep(1000); \
    } g_assert_true(test); \
} while (0)

int main(void)
{
    gtk_init();
    g_autoptr(GApplication) app = g_application_new("dev.harbor.PlatformTest", G_APPLICATION_DEFAULT_FLAGS);
    g_assert_true(g_application_register(app, NULL, NULL));
    g_assert_cmpint(hb_linux_platform_register(NULL), ==, HB_OK);
    g_assert_cmpint(hb_linux_platform_register(NULL), ==, HB_ERR_EXISTS);
    g_autofree char *data = g_build_filename(g_get_user_data_dir(), "harbor", NULL);
    g_assert_cmpstr(hb_platform_path("data"), ==, data);
    g_assert_cmpstr(hb_platform_path("cache"), ==, g_get_user_cache_dir());
    g_assert_cmpstr(hb_platform_path("home"), ==, g_get_home_dir());
    g_assert_cmpstr(hb_platform_path("shell"), ==, "/bin/sh");
    char *secret = NULL;
    g_assert_cmpint(hb_platform_credential_get(HB_VAULT_SERVICE, "vault-dek", &secret), ==, HB_ERR_UNSUPPORTED);
    g_assert_null(secret);
    g_assert_cmpint(hb_platform_credential_set(HB_SYNC_CREDENTIALS, data, "fixture"), ==, HB_ERR_UNSUPPORTED);
    g_assert_cmpint(hb_platform_credential_delete(HB_SYNC_CREDENTIALS, data), ==, HB_ERR_UNSUPPORTED);
    g_assert_true(hb_store_dek_fallback(hb_store_default()));
    g_assert_nonnull(hb_store_vault(hb_store_default()));
    g_autofree char *unit = g_build_filename(g_get_user_config_dir(), "systemd/user/dev.harbor.Harbor.service", NULL);
    g_autofree char *link = g_build_filename(g_get_user_config_dir(), "systemd/user/graphical-session.target.wants/dev.harbor.Harbor.service", NULL);
    g_assert_cmpint(hb_platform_autostart_set_enabled(true), ==, HB_OK);
    g_assert_true(g_file_test(link, G_FILE_TEST_IS_SYMLINK));
    g_autofree char *contents = NULL;
    g_assert_true(g_file_get_contents(link, &contents, NULL, NULL));
    g_assert_nonnull(strstr(contents, " --background"));
    g_assert_cmpint(hb_platform_autostart_set_enabled(false), ==, HB_OK);
    g_assert_false(g_file_test(unit, G_FILE_TEST_EXISTS));
    g_assert_false(g_file_test(link, G_FILE_TEST_IS_SYMLINK));
    g_assert_cmpint(g_mkdir(unit, 0700), ==, 0);
    g_assert_cmpint(hb_platform_autostart_set_enabled(false), ==, HB_ERR_IO);

    GDBusConnection *bus = g_application_get_dbus_connection(app);
    guint watcher = publish(bus, "/StatusNotifierWatcher",
        "<node><interface name='org.kde.StatusNotifierWatcher'>"
        "<method name='RegisterStatusNotifierItem'><arg type='s' direction='in'/></method></interface></node>");
    guint daemon = publish(bus, "/org/freedesktop/Notifications",
        "<node><interface name='org.freedesktop.Notifications'><method name='Notify'>"
        "<arg type='s'/><arg type='u'/><arg type='s'/><arg type='s'/><arg type='s'/>"
        "<arg type='as'/><arg type='a{sv}'/><arg type='i'/><arg type='u' direction='out'/>"
        "</method></interface></node>");
    g_assert_cmpint(hb_platform_tray_set_visible(true), ==, HB_OK);
    hb_platform_tray_set_visible(false);
    hb_platform_tray_set_visible(true);
    WAIT_FOR(hb_linux_tray_available());
    g_assert_cmpuint(registrations, ==, 1);
    g_assert_cmpint(hb_linux_notify("Harbor", "fixture", "watch-tab", "tab", TRUE), ==, HB_OK);
    WAIT_FOR(notifications == 1);
    g_bus_unown_name(watcher);
    WAIT_FOR(!hb_linux_tray_available());
    g_bus_unown_name(daemon);
    hb_platform_unregister_v1();
    g_assert_cmpint(hb_platform_notify("a", "b"), ==, HB_ERR_UNSUPPORTED);
    return 0;
}
