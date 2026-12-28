#ifndef HB_WIN_THEME_H
#define HB_WIN_THEME_H
#include <windows.h>
struct hb_win_app;
typedef struct {
    const char *id;
    const wchar_t *name, *detail;
    COLORREF content, sidebar, active, card, line, text, secondary, muted, accent, titlebar;
    COLORREF tab_text, tab_active, tab_active_text;
} hb_win_palette;
typedef struct {
    const hb_win_palette *palette;
    HBRUSH content, sidebar, card;
    HWND cards[6];
    HFONT name_font, detail_font;
    int selected;
    BOOL high_contrast;
    hb_win_palette accessible;
} hb_win_theme;
void hb_win_theme_load(struct hb_win_app *app);
void hb_win_theme_free(hb_win_theme *theme);
void hb_win_theme_create_cards(struct hb_win_app *app);
void hb_win_theme_layout(struct hb_win_app *app, int width);
BOOL hb_win_theme_select(struct hb_win_app *app, int index);
BOOL hb_win_theme_message(struct hb_win_app *app, HWND window, UINT message,
                          WPARAM wp, LPARAM lp, LRESULT *result);
#endif
