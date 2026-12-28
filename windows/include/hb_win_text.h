#ifndef HB_WIN_TEXT_H
#define HB_WIN_TEXT_H
#include "hb_win.h"
#include "hb_win_term_palette.h"

typedef struct hb_win_text hb_win_text;
hb_win_text *hb_win_text_new(HWND terminal, hb_vt *vt, int *history_offset);
void hb_win_text_free(hb_win_text *text);
int hb_win_text_layout(hb_win_text *text, int width);
void hb_win_text_prepare(hb_win_text *text, int cell_width, int cell_height);
BOOL hb_win_text_highlight(hb_win_text *text, int row, int col, COLORREF *color, const hb_win_term_palette *palette);
BOOL hb_win_text_message(hb_win_text *text, UINT msg, WPARAM wp, LPARAM lp);
#endif
