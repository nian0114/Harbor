#ifndef HB_WIN_BUNDLE_FILE_H
#define HB_WIN_BUNDLE_FILE_H
#include <windows.h>
#include <harbor/common.h>
/* UTF-8 text up to 8 MiB, optional BOM removed. Caller frees *out. */
hb_err hb_win_bundle_read(const wchar_t *path, char **out);
/* Stage beside the destination, flush, then replace. */
hb_err hb_win_bundle_write(const wchar_t *path, const char *text);
#endif
