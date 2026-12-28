#pragma once
#include "hb-store.h"
#include <harbor/platform.h>

/* Each test process has its own data root and no desktop credentials provider.
 * Exercise the same private-file startup path as an isolated Linux session. */
static void init_test_store(void)
{
    const char *dir = g_getenv("HARBOR_DATA_DIR");
    g_assert_true(dir && g_path_is_absolute(dir));
    hb_platform_v1 platform = {
        .abi_version = HB_PLATFORM_ABI_V1, .struct_size = sizeof platform,
        .data_dir = dir, .config_dir = dir, .cache_dir = dir, .temp_dir = g_get_tmp_dir(),
        .home_dir = dir, .shell = "/bin/sh", .capabilities = HB_PLATFORM_PTY | HB_PLATFORM_AUDIO,
    };
    g_assert_cmpint(hb_platform_register_v1(&platform), ==, HB_OK);
    g_assert_nonnull(hb_store_vault(hb_store_default()));
    g_assert_true(hb_store_dek_fallback(hb_store_default()));
}
