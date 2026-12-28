#ifndef HB_WIN_RECOVERY_H
#define HB_WIN_RECOVERY_H
#include "hb_win.h"

typedef struct hb_win_recovery hb_win_recovery;
hb_win_recovery *hb_win_recovery_new(HWND terminal, HFONT ui_font);
void hb_win_recovery_free(hb_win_recovery *r);
void hb_win_recovery_bind(hb_win_recovery *r, const hb_ssh_opts *opts);
void hb_win_recovery_connected(hb_win_recovery *r);
void hb_win_recovery_ended(hb_win_recovery *r);
void hb_win_recovery_error(hb_win_recovery *r, int code);
BOOL hb_win_recovery_due(hb_win_recovery *r);
void hb_win_recovery_pause(hb_win_recovery *r);
BOOL hb_win_recovery_input(hb_win_recovery *r, const hb_input_event *event);
BOOL hb_win_recovery_command(hb_win_recovery *r, int id, hb_session *session);
int hb_win_recovery_layout(hb_win_recovery *r, int width, int height);
void hb_win_recovery_update(hb_win_recovery *r, hb_session *session);
#endif
