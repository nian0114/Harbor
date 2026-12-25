#pragma once
#include <harbor/platform.h>
#include "hb-tray.h"
#define HB_VAULT_SERVICE "dev.harbor.Harbor.VaultKey"
#define HB_SYNC_CREDENTIALS "dev.harbor.Harbor.Sync"

hb_err hb_linux_platform_register(const HbTrayHooks *hooks);
gboolean hb_linux_tray_available(void);
void hb_linux_tray_changed(void);
hb_err hb_linux_notify(const char *title, const char *body, const char *id,
                       const char *tab, gboolean urgent);
