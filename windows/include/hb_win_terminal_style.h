#ifndef HB_WIN_TERMINAL_STYLE_H
#define HB_WIN_TERMINAL_STYLE_H
#include <windows.h>
#include <harbor/vt.h>

/* Base font is borrowed. The three style variants are created lazily and owned. */
typedef struct { HFONT base, variants[3]; } hb_win_terminal_style;
void hb_win_terminal_style_free(hb_win_terminal_style *style);
void hb_win_terminal_style_draw(hb_win_terminal_style *style, HDC dc,
    const RECT *rect, const wchar_t *text, int length, uint16_t attrs,
    COLORREF foreground, COLORREF background);
/* shape: VT block=1, underline=2, bar=3. Glyph color is the terminal
 * background, keeping block-cursor text readable on the theme cursor color. */
void hb_win_terminal_cursor_draw(hb_win_terminal_style *style, HDC dc,
    const RECT *rect, const wchar_t *text, int length, uint16_t attrs,
    int shape, COLORREF cursor, COLORREF glyph);
#endif
