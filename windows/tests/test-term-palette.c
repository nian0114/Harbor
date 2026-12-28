#include "hb_win_term_palette.h"
#include <stdio.h>
#include <string.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)
int main(void)
{
    static const char *ids[] = {"harbor", "nord", "catppuccin", "gruvbox",
        "everforest", "solarized", "paper-warm", "light", "ubuntu"};
    static const uint32_t backgrounds[] = {0x162028,0x2e3440,0x1e1e2e,0x282828,
        0x272e33,0x002b36,0xfdf6e3,0xf2f5f7,0x2c1024};
    CHECK(hb_win_term_palette_find(NULL) == hb_win_term_palette_at(0));
    CHECK(hb_win_term_palette_find("missing") == hb_win_term_palette_at(0));
    CHECK(!hb_win_term_palette_at(9));
    for (size_t i = 0; i < 9; ++i) {
        const hb_win_term_palette *p = hb_win_term_palette_at(i);
        CHECK(p && !strcmp(p->id, ids[i]));
        CHECK(hb_win_term_palette_find(ids[i]) == p);
        CHECK(p->bg == backgrounds[i]);
        hb_color c = {0};
        CHECK(hb_win_term_color(p, c, false) == p->bg);
        CHECK(hb_win_term_color(p, c, true) == p->fg);
        c.type = HB_COLOR_DEFAULT_BG;
        CHECK(hb_win_term_color(p, c, true) == p->fg);
        c.type = HB_COLOR_INDEXED;
        for (unsigned j = 0; j < 16; ++j) {
            c.idx = (uint8_t)j;
            CHECK(hb_win_term_color(p, c, true) == p->ansi[j]);
        }
        c.idx = 16; CHECK(hb_win_term_color(p, c, true) == 0);
        c.idx = 21; CHECK(hb_win_term_color(p, c, true) == 0x0000ff);
        c.idx = 46; CHECK(hb_win_term_color(p, c, true) == 0x00ff00);
        c.idx = 196; CHECK(hb_win_term_color(p, c, true) == 0xff0000);
        c.idx = 231; CHECK(hb_win_term_color(p, c, true) == 0xffffff);
        c.idx = 232; CHECK(hb_win_term_color(p, c, true) == 0x080808);
        c.idx = 255; CHECK(hb_win_term_color(p, c, true) == 0xeeeeee);
        c.type = HB_COLOR_RGB; c.r=18; c.g=52; c.b=86;
        CHECK(hb_win_term_color(p, c, true) == 0x123456);
        CHECK(hb_win_term_color(p, c, false) == 0x123456);
    }
    /* Dim foreground moves toward either light or dark background. */
    CHECK(hb_win_term_blend(0xffffff, 0, 55) == 0x737373);
    CHECK(hb_win_term_blend(0, 0xffffff, 55) == 0x8c8c8c);
    CHECK(hb_win_term_blend(0x123456, 0xaabbcc, 0) == 0x123456);
    CHECK(hb_win_term_blend(0x123456, 0xaabbcc, 100) == 0xaabbcc);
    CHECK(hb_win_term_blend(0, 0xffffff, 200) == 0xffffff);
    CHECK(hb_win_term_blend(0, 0xffffff, 25) == 0x404040);
    CHECK(hb_win_term_blend(0, 0xffffff, 35) == 0x595959);
    CHECK(hb_win_term_blend(0, 0xffffff, 70) == 0xb3b3b3);
    puts("Terminal palettes, indexed/true color and contrast blending: OK");
    return 0;
}
