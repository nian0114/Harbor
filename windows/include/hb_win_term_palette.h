#ifndef HB_WIN_TERM_PALETTE_H
#define HB_WIN_TERM_PALETTE_H
#include <harbor/vt.h>
#include <stddef.h>

/* Portable palette data uses 0xRRGGBB; convert to COLORREF at the GDI boundary. */
typedef struct {
    const char *id;
    uint32_t bg, fg, cursor, dim, selection, find, find_current;
    uint32_t ansi[16];
} hb_win_term_palette;
const hb_win_term_palette *hb_win_term_palette_at(size_t index);
const hb_win_term_palette *hb_win_term_palette_find(const char *id);
uint32_t hb_win_term_color(const hb_win_term_palette *palette, hb_color color, bool foreground);
uint32_t hb_win_term_blend(uint32_t background, uint32_t overlay, unsigned percent);
#endif
