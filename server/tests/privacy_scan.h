#ifndef HB_TEST_PRIVACY_SCAN_H
#define HB_TEST_PRIVACY_SCAN_H

static bool privacy_read(const char *path, gchar **contents, gsize *len)
{
    g_autoptr(GError) error = NULL;
    if (g_file_get_contents(path, contents, len, &error))
        return true;
    if ((g_str_has_suffix(path, ".db-wal") || g_str_has_suffix(path, ".db-shm")) &&
        g_error_matches(error, G_FILE_ERROR, G_FILE_ERROR_NOENT))
        return false;
    g_printerr("Privacy scan failed: %s\n", error->message);
    CHECK(false);
    return false;
}

#endif
