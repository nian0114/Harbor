#include "hb_win.h"
#include <stdlib.h>
#include <string.h>

/* HOSTKEY.extra contains one OpenSSH line followed by optional randomart.
 * Import only the key line; conflicts must never overwrite an existing key. */
hb_err hb_win_trust_save(hb_vault *vault, const char *extra)
{
    if (!vault || !extra || !extra[0]) return HB_ERR_INVALID;
    size_t length = strcspn(extra, "\r\n");
    if (!length || length > 16384) return HB_ERR_INVALID;
    char *line = malloc(length + 2);
    if (!line) return HB_ERR_NOMEM;
    memcpy(line, extra, length);
    line[length] = '\n'; line[length + 1] = 0;
    hb_import_result result = {0};
    hb_err error = hb_known_import_text(vault, line, &result);
    if (error == HB_OK && (result.nwarn ||
        (!result.created && !result.skipped))) error = HB_ERR_INVALID;
    hb_import_result_free(&result);
    free(line);
    return error;
}
