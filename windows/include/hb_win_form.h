#ifndef HB_WIN_FORM_H
#define HB_WIN_FORM_H
#include <windows.h>

/* Only editor windows use dialog navigation; terminal keys remain untouched. */
BOOL hb_win_form_key(MSG *message);
void hb_win_form_begin(HWND form);
void hb_win_form_end(HWND form);
#endif
