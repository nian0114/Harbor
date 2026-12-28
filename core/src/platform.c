#include "harbor/platform.h"
#include "fsutil.h"
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* Immutable while workers are running. */
static hb_platform_v1 host;
static bool active;

bool hb_platform_registered(void) { return active; }

hb_err hb_platform_register_v1(const hb_platform_v1 *s)
{
    if (!s || s->abi_version != HB_PLATFORM_ABI_V1 || s->struct_size < sizeof *s)
        return HB_ERR_INVALID;
    if (active) return HB_ERR_EXISTS;
    const char *paths[] = {s->home_dir,s->config_dir,s->cache_dir,s->data_dir,
                           s->temp_dir,s->shell,s->ssh_auth_sock};
    for (size_t i=0; i<sizeof paths/sizeof *paths; i++)
        if (paths[i] && !hb__path_absolute(paths[i])) return HB_ERR_INVALID;
    host = *s;
    active = true;
    return HB_OK;
}

void hb_platform_unregister_v1(void)
{
    hb_platform_v1 old = host;
    host = (hb_platform_v1){0};
    active = false;
    if (old.destroy) old.destroy(old.context);
}

uint64_t hb_platform_capabilities(void)
{
    uint64_t caps = HB_PLATFORM_SECURE_KEY; /* OpenSSH SK format support */
#if defined(__APPLE__) || defined(__linux__)
    caps |= HB_PLATFORM_PTY;
#endif
#ifdef HAVE_FIDO2
    caps |= HB_PLATFORM_FIDO2;
#endif
#if defined(__APPLE__) || defined(HAVE_PULSE)
    caps |= HB_PLATFORM_AUDIO;
#endif
    if (!active) return caps;
    if (host.credential_get && host.credential_set && host.credential_delete)
        caps |= HB_PLATFORM_CREDENTIALS;
    if (host.notify) caps |= HB_PLATFORM_NOTIFY;
    if (host.tray_set_visible) caps |= HB_PLATFORM_TRAY;
    if (host.autostart_set_enabled) caps |= HB_PLATFORM_AUTOSTART;
    if (host.window_attach) caps |= HB_PLATFORM_WINDOW_HOST;
    caps &= host.capabilities;
    if (!(caps & HB_PLATFORM_SECURE_KEY)) caps &= ~HB_PLATFORM_FIDO2;
    return caps;
}

hb_err hb_platform_probe(uint64_t bit)
{
    if (!bit || (bit & (bit-1))) return HB_ERR_INVALID;
    return (hb_platform_capabilities() & bit) ? HB_OK : HB_ERR_UNSUPPORTED;
}

const char *hb_platform_path(const char *name)
{
    if (!name) return NULL;
    if (!strcmp(name,"data")) return host.data_dir;
    if (!strcmp(name,"config")) return host.config_dir;
    if (!strcmp(name,"cache")) return host.cache_dir;
    if (!strcmp(name,"temp")) return active ? host.temp_dir : getenv("TMPDIR");
    if (!strcmp(name,"home")) return active ? host.home_dir : getenv("HOME");
    if (!strcmp(name,"shell")) return active ? host.shell : getenv("SHELL");
    if (!strcmp(name,"ssh_auth_sock")) return active ? host.ssh_auth_sock : getenv("SSH_AUTH_SOCK");
    return NULL;
}

int64_t hb_platform_monotonic_ms(void)
{
    if (host.monotonic_ms) return host.monotonic_ms(host.context);
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC,&t)) return 0;
    return (int64_t)t.tv_sec*1000 + t.tv_nsec/1000000;
}

static bool valid_key(const char *service,const char *account)
{
    return service && *service && account && *account;
}

hb_err hb_platform_credential_get(const char *service,const char *account,char **out)
{
    if (!out) return HB_ERR_INVALID;
    *out = NULL;
    if (!valid_key(service,account)) return HB_ERR_INVALID;
    if (hb_platform_probe(HB_PLATFORM_CREDENTIALS)) return HB_ERR_UNSUPPORTED;
    hb_err e = host.credential_get(host.context,service,account,out);
    if (e != HB_OK) {
        hb_secret_free(*out);
        *out = NULL;
    } else if (!*out) return HB_ERR_IO;
    return e;
}

hb_err hb_platform_credential_set(const char *service,const char *account,const char *secret)
{
    if (!valid_key(service,account) || !secret) return HB_ERR_INVALID;
    if (hb_platform_probe(HB_PLATFORM_CREDENTIALS)) return HB_ERR_UNSUPPORTED;
    return host.credential_set(host.context,service,account,secret);
}

hb_err hb_platform_credential_delete(const char *service,const char *account)
{
    if (!valid_key(service,account)) return HB_ERR_INVALID;
    if (hb_platform_probe(HB_PLATFORM_CREDENTIALS)) return HB_ERR_UNSUPPORTED;
    return host.credential_delete(host.context,service,account);
}

hb_err hb_platform_notify(const char *title,const char *body)
{
    if (!title || !body) return HB_ERR_INVALID;
    if (hb_platform_probe(HB_PLATFORM_NOTIFY)) return HB_ERR_UNSUPPORTED;
    return host.notify(host.context,title,body);
}

hb_err hb_platform_tray_set_visible(bool visible)
{
    if (hb_platform_probe(HB_PLATFORM_TRAY)) return HB_ERR_UNSUPPORTED;
    return host.tray_set_visible(host.context,visible);
}

hb_err hb_platform_autostart_set_enabled(bool enabled)
{
    if (hb_platform_probe(HB_PLATFORM_AUTOSTART)) return HB_ERR_UNSUPPORTED;
    return host.autostart_set_enabled(host.context,enabled);
}

hb_err hb_platform_window_attach(void *window)
{
    if (hb_platform_probe(HB_PLATFORM_WINDOW_HOST)) return HB_ERR_UNSUPPORTED;
    return host.window_attach(host.context,window);
}
