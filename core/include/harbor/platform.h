#ifndef HB_PLATFORM_H
#define HB_PLATFORM_H

#include "common.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Versioned host services. Callbacks and strings are borrowed until unregister.
 * v1 callers set struct_size to sizeof(hb_platform_v1). New versions use new
 * entry points so existing structure layouts and event numbers stay stable. */
#define HB_PLATFORM_ABI_V1 1u
enum {
    HB_PLATFORM_CREDENTIALS = 1u << 0,
    HB_PLATFORM_SECURE_KEY  = 1u << 1,
    HB_PLATFORM_FIDO2       = 1u << 2,
    HB_PLATFORM_AUDIO       = 1u << 3,
    HB_PLATFORM_PTY         = 1u << 4,
    HB_PLATFORM_NOTIFY      = 1u << 5,
    HB_PLATFORM_TRAY        = 1u << 6,
    HB_PLATFORM_AUTOSTART   = 1u << 7,
    HB_PLATFORM_WINDOW_HOST = 1u << 8,
};

typedef struct {
    uint32_t abi_version;
    uint32_t struct_size;
    uint64_t capabilities;
    const char *data_dir;
    const char *config_dir;
    const char *cache_dir;
    const char *temp_dir;
    const char *home_dir;
    const char *shell;
    const char *ssh_auth_sock;
    int64_t (*monotonic_ms)(void *context);
    hb_err (*credential_get)(void *context, const char *service,
                             const char *account, char **secret);
    hb_err (*credential_set)(void *context, const char *service,
                             const char *account, const char *secret);
    hb_err (*credential_delete)(void *context, const char *service,
                                const char *account);
    hb_err (*notify)(void *context, const char *title, const char *body);
    hb_err (*tray_set_visible)(void *context, bool visible);
    hb_err (*autostart_set_enabled)(void *context, bool enabled);
    hb_err (*window_attach)(void *context, void *native_window);
    void *context;
    void (*destroy)(void *context);
} hb_platform_v1;

/* Register before workers start. Join workers before unregister. Successful
 * registration transfers context cleanup to destroy. Absolute paths only.
 * NULL disables the corresponding ambient default. Callbacks are synchronous.
 * Credential getters transfer hb_secret_strdup strings on all returns.
 * Clock must be thread-safe, nonnegative and monotonic. NULL window detaches.
 * SECURE_KEY denotes OpenSSH SK format support, FIDO2 hardware operations. */
bool hb_platform_registered(void);
hb_err hb_platform_probe(uint64_t capability);
hb_err hb_platform_register_v1(const hb_platform_v1 *services);
void hb_platform_unregister_v1(void);
uint64_t hb_platform_capabilities(void);
const char *hb_platform_path(const char *name); /* data/config/cache/temp/home/shell/ssh_auth_sock */
int64_t hb_platform_monotonic_ms(void);
hb_err hb_platform_credential_get(const char *service, const char *account, char **secret);
hb_err hb_platform_credential_set(const char *service, const char *account, const char *secret);
hb_err hb_platform_credential_delete(const char *service, const char *account);
hb_err hb_platform_notify(const char *title, const char *body);
hb_err hb_platform_tray_set_visible(bool visible);
hb_err hb_platform_autostart_set_enabled(bool enabled);
hb_err hb_platform_window_attach(void *native_window);

#ifdef __cplusplus
}
#endif
#endif
