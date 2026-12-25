#include "hb-linux-platform.h"
#include "hb-login.h"
#include <libsecret/secret.h>
#include <pwd.h>
#include <unistd.h>

typedef struct {
    char *data, *shell, *socket;
    HbTrayHooks hooks;
    HbTray *tray;
} LinuxPlatform;
static LinuxPlatform *platform;

/* Preserve the Secret Service schema names and lookup attributes. */
static const SecretSchema vault_schema = {
    .name = HB_VAULT_SERVICE,
    .attributes = {{"purpose", SECRET_SCHEMA_ATTRIBUTE_STRING}},
};
static const SecretSchema sync_schema = {
    .name = HB_SYNC_CREDENTIALS,
    .attributes = {{"purpose", SECRET_SCHEMA_ATTRIBUTE_STRING},
                   {"data_dir", SECRET_SCHEMA_ATTRIBUTE_STRING}},
};
static const SecretSchema *attributes(const char *service, const char *account,
                                      GHashTable **attrs)
{
    if (!strcmp(service, HB_VAULT_SERVICE) && !strcmp(account, "vault-dek")) {
        *attrs = secret_attributes_build(&vault_schema, "purpose", account, NULL);
        return &vault_schema;
    }
    if (!strcmp(service, HB_SYNC_CREDENTIALS) && g_path_is_absolute(account)) {
        *attrs = secret_attributes_build(&sync_schema, "purpose", "sync-creds",
                                         "data_dir", account, NULL);
        return &sync_schema;
    }
    return NULL;
}

static hb_err secret_error(GError *error)
{
    if (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER))
        return HB_ERR_UNSUPPORTED;
    if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return HB_ERR_CANCELLED;
    return HB_ERR_IO;
}

static hb_err credential_get(void *ctx, const char *service, const char *account, char **out)
{
    (void)ctx;
    g_autoptr(GHashTable) attrs = NULL;
    g_autoptr(GError) error = NULL;
    const SecretSchema *schema = attributes(service, account, &attrs);
    if (!schema) return HB_ERR_INVALID;
    char *value = secret_password_lookupv_sync(schema, attrs, NULL, &error);
    if (!value) return error ? secret_error(error) : HB_ERR_NOT_FOUND;
    *out = hb_secret_strdup(value);
    secret_password_free(value);
    return *out ? HB_OK : HB_ERR_NOMEM;
}

static hb_err credential_set(void *ctx, const char *service, const char *account, const char *secret)
{
    (void)ctx;
    g_autoptr(GHashTable) attrs = NULL;
    g_autoptr(GError) error = NULL;
    const SecretSchema *schema = attributes(service, account, &attrs);
    if (!schema) return HB_ERR_INVALID;
    const char *label = schema == &vault_schema ? "Harbor vault key" : "Harbor sync credentials";
    return secret_password_storev_sync(schema, attrs, SECRET_COLLECTION_DEFAULT, label,
                                       secret, NULL, &error) ? HB_OK : secret_error(error);
}

static hb_err credential_delete(void *ctx, const char *service, const char *account)
{
    (void)ctx;
    g_autoptr(GHashTable) attrs = NULL;
    g_autoptr(GError) error = NULL;
    const SecretSchema *schema = attributes(service, account, &attrs);
    if (!schema) return HB_ERR_INVALID;
    if (secret_password_clearv_sync(schema, attrs, NULL, &error)) return HB_OK;
    return error ? secret_error(error) : HB_ERR_NOT_FOUND;
}

/* v1 dispatches synchronously. Keep optional GTK metadata local to this call. */
typedef struct { const char *id, *tab; gboolean urgent; } Notification;
static GPrivate notification = G_PRIVATE_INIT(NULL);

hb_err hb_linux_notify(const char *title, const char *body, const char *id,
                       const char *tab, gboolean urgent)
{
    Notification info = {id, tab, urgent};
    gpointer old = g_private_get(&notification);
    g_private_set(&notification, &info);
    hb_err rc = hb_platform_notify(title, body);
    g_private_set(&notification, old);
    return rc;
}

static hb_err notify(void *ctx, const char *title, const char *body)
{
    (void)ctx;
    GApplication *app = g_application_get_default();
    if (!app || !g_application_get_is_registered(app) || !g_application_get_dbus_connection(app))
        return HB_ERR_UNSUPPORTED;
    Notification *info = g_private_get(&notification);
    g_autoptr(GNotification) n = g_notification_new(title);
    g_notification_set_body(n, body);
    if (info && info->tab)
        g_notification_set_default_action_and_target(n, "app.show-tab", "s", info->tab);
    if (info && info->urgent) g_notification_set_priority(n, G_NOTIFICATION_PRIORITY_HIGH);
    g_application_send_notification(app, info ? info->id : NULL, n);
    return HB_OK;
}

static hb_err tray_visible(void *ctx, bool visible)
{
    LinuxPlatform *p = ctx;
    if (!visible) g_clear_pointer(&p->tray, hb_tray_free);
    else if (!p->tray) p->tray = hb_tray_new(&p->hooks);
    return HB_OK;
}

gboolean hb_linux_tray_available(void)
{
    return platform && hb_tray_available(platform->tray);
}

void hb_linux_tray_changed(void)
{
    if (platform) hb_tray_sessions_changed(platform->tray);
}

static hb_err autostart(void *ctx, bool enabled)
{
    (void)ctx;
    return hb_login_set_enabled(enabled, NULL) ? HB_OK : HB_ERR_IO;
}

static int64_t monotonic_ms(void *ctx)
{
    (void)ctx;
    return g_get_monotonic_time() / 1000;
}

static void destroy(void *ctx)
{
    LinuxPlatform *p = ctx;
    if (platform == p) platform = NULL;
    hb_tray_free(p->tray);
    g_free(p->data);
    g_free(p->shell);
    g_free(p->socket);
    g_free(p);
}

hb_err hb_linux_platform_register(const HbTrayHooks *hooks)
{
    LinuxPlatform *p = g_new0(LinuxPlatform, 1);
    if (hooks) p->hooks = *hooks;
    const char *root = g_getenv("HARBOR_DATA_DIR");
    p->data = root && *root ? g_canonicalize_filename(root, NULL)
                            : g_build_filename(g_get_user_data_dir(), "harbor", NULL);
    const char *shell = g_getenv("SHELL");
    if (!shell || !g_path_is_absolute(shell)) {
        struct passwd *pw = getpwuid(getuid());
        shell = pw && pw->pw_shell && g_path_is_absolute(pw->pw_shell) ? pw->pw_shell : "/bin/sh";
    }
    p->shell = g_strdup(shell);
    const char *socket = g_getenv("SSH_AUTH_SOCK");
    if (socket && g_path_is_absolute(socket)) p->socket = g_strdup(socket);
    hb_platform_v1 services = {
        .abi_version = HB_PLATFORM_ABI_V1, .struct_size = sizeof services,
        .capabilities = HB_PLATFORM_CREDENTIALS | HB_PLATFORM_SECURE_KEY | HB_PLATFORM_FIDO2 |
                        HB_PLATFORM_AUDIO | HB_PLATFORM_PTY | HB_PLATFORM_NOTIFY |
                        HB_PLATFORM_TRAY | HB_PLATFORM_AUTOSTART,
        .data_dir = p->data, .config_dir = g_get_user_config_dir(),
        .cache_dir = g_get_user_cache_dir(), .temp_dir = g_get_tmp_dir(),
        .home_dir = g_get_home_dir(), .shell = p->shell, .ssh_auth_sock = p->socket,
        .monotonic_ms = monotonic_ms, .credential_get = credential_get,
        .credential_set = credential_set, .credential_delete = credential_delete,
        .notify = notify, .tray_set_visible = tray_visible, .autostart_set_enabled = autostart,
        .context = p, .destroy = destroy,
    };
    hb_err rc = hb_platform_register_v1(&services);
    if (rc == HB_OK) platform = p;
    else destroy(p);
    return rc;
}
