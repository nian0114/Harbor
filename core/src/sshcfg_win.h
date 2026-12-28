#ifndef HB_SSHCFG_WIN_H
#define HB_SSHCFG_WIN_H
#include "harbor/common.h"
#include <stdio.h>

char *hb_cfg_win_home(void);
char *hb_cfg_win_user(void);
int hb_cfg_win_open(const char *path);
FILE *hb_cfg_win_fopen(const char *path);
int hb_cfg_win_match(const char *pattern, const char *text);
/* Sorted UTF-8 paths; no matches is an empty success. Caller frees each path. */
hb_err hb_cfg_win_glob(const char *pattern, char ***paths, size_t *count);
#endif
