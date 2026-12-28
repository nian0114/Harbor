#include "hb_win_terminal_style.h"
#include <stdio.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static void clear(HDC dc, COLORREF color)
{
    RECT all = {0, 0, 64, 40};
    HBRUSH brush = CreateSolidBrush(color);
    FillRect(dc, &all, brush);
    DeleteObject(brush);
}

int main(void)
{
    HDC dc = CreateCompatibleDC(NULL);
    CHECK(dc);
    BITMAPINFO info = {0};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = 64;
    info.bmiHeader.biHeight = -40;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = NULL;
    HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    CHECK(bitmap && bits);
    HGDIOBJ old_bitmap = SelectObject(dc, bitmap);
    HFONT font = CreateFontW(-20, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        NONANTIALIASED_QUALITY, FIXED_PITCH | FF_MODERN, L"Consolas");
    CHECK(font);
    hb_win_terminal_style style = {0};
    style.base = font;
    const RECT cell = {8, 4, 40, 28};
    COLORREF outside = RGB(11, 13, 17), background = RGB(35, 70, 110);
    COLORREF foreground = RGB(235, 210, 190);

    /* Selection/search background differs from the terminal's normal color.
     * Conceal must suppress glyphs AND all decorations in every combination. */
    clear(dc, outside);
    hb_win_terminal_style_draw(&style, dc, &cell, L"SECRET", 6,
        HB_ATTR_CONCEAL | HB_ATTR_BOLD | HB_ATTR_ITALIC | HB_ATTR_CURLY |
        HB_ATTR_STRIKE | HB_ATTR_DIM, foreground, background);
    for (int y = 0; y < 40; ++y)
        for (int x = 0; x < 64; ++x)
            CHECK(GetPixel(dc, x, y) == ((x >= 8 && x < 40 && y >= 4 && y < 28)
                ? background : outside));

    clear(dc, outside);
    hb_win_terminal_style_draw(&style, dc, &cell, L" ", 1,
        HB_ATTR_DUNDERLINE | HB_ATTR_STRIKE, foreground, background);
    CHECK(GetPixel(dc, 10, 26) == foreground);
    CHECK(GetPixel(dc, 10, 24) == foreground);
    CHECK(GetPixel(dc, 10, 16) == foreground);
    CHECK(GetPixel(dc, 10, 25) == background);
    CHECK(GetPixel(dc, 40, 26) == outside);

    clear(dc, outside);
    hb_win_terminal_style_draw(&style, dc, &cell, L" ", 1,
        HB_ATTR_DIM | HB_ATTR_UNDERLINE, foreground, background);
    CHECK(GetPixel(dc, 10, 26) == RGB(135, 140, 150));
    clear(dc, outside);
    hb_win_terminal_style_draw(&style, dc, &cell, L" ", 1,
        HB_ATTR_CURLY, foreground, background);
    CHECK(GetPixel(dc, 9, 26) == foreground);
    CHECK(GetPixel(dc, 11, 25) == foreground);

    for (int i = 1; i <= 3; ++i) {
        uint16_t attrs = (i & 1 ? HB_ATTR_BOLD : 0) | (i & 2 ? HB_ATTR_ITALIC : 0);
        HGDIOBJ before = GetCurrentObject(dc, OBJ_FONT);
        hb_win_terminal_style_draw(&style, dc, &cell, L"MMMMMMMM", 8, attrs, foreground, background);
        CHECK(GetCurrentObject(dc, OBJ_FONT) == before);
        CHECK(style.variants[i - 1]);
        LOGFONTW spec;
        CHECK(GetObjectW(style.variants[i - 1], sizeof(spec), &spec) == sizeof(spec));
        CHECK(spec.lfWeight == (i & 1 ? FW_BOLD : FW_NORMAL));
        CHECK(spec.lfItalic == ((i & 2) != 0));
        CHECK(GetPixel(dc, 40, 12) == outside);
    }
    COLORREF cursor = RGB(94,196,158), glyph = RGB(22,32,40);
    /* Thin cursors change only their two-pixel stroke and preserve the glyph. */
    for (int shape = 2; shape <= 3; ++shape) {
        clear(dc, outside);
        hb_win_terminal_cursor_draw(&style, dc, &cell, L"M", 1, 0,
            shape, cursor, glyph);
        for (int y = 0; y < 40; ++y)
            for (int x = 0; x < 64; ++x) {
                BOOL stroke = x >= 8 && x < 40 && y >= 4 && y < 28 &&
                    (shape == 2 ? y >= 26 : x < 10);
                CHECK(GetPixel(dc, x, y) == (stroke ? cursor : outside));
            }
    }
    clear(dc, outside);
    HGDIOBJ before = GetCurrentObject(dc, OBJ_FONT);
    COLORREF old_text = GetTextColor(dc), old_bg = GetBkColor(dc);
    hb_win_terminal_cursor_draw(&style, dc, &cell, L"M", 1,
        HB_ATTR_BOLD | HB_ATTR_REVERSE | HB_ATTR_DIM, 1, cursor, glyph);
    CHECK(GetCurrentObject(dc, OBJ_FONT) == before);
    CHECK(GetTextColor(dc) == old_text && GetBkColor(dc) == old_bg);
    int glyph_pixels = 0, cursor_pixels = 0;
    for (int y = 4; y < 28; ++y)
        for (int x = 8; x < 40; ++x) {
            COLORREF pixel = GetPixel(dc, x, y);
            if (pixel == glyph) ++glyph_pixels;
            if (pixel == cursor) ++cursor_pixels;
        }
    CHECK(glyph_pixels > 0 && cursor_pixels > 0);
    CHECK(GetPixel(dc, 40, 12) == outside);
    /* Block cursor must not reveal a concealed cell, including decorations. */
    clear(dc, outside);
    hb_win_terminal_cursor_draw(&style, dc, &cell, L"SECRET", 6,
        HB_ATTR_CONCEAL | HB_ATTR_UNDERLINE | HB_ATTR_STRIKE, 1, cursor, glyph);
    for (int y = 0; y < 40; ++y)
        for (int x = 0; x < 64; ++x)
            CHECK(GetPixel(dc, x, y) == ((x >= 8 && x < 40 && y >= 4 && y < 28)
                ? cursor : outside));
    const RECT tiny = {8,4,9,5};
    clear(dc, outside);
    hb_win_terminal_cursor_draw(&style, dc, &tiny, L"", 0, 0, 2, cursor, glyph);
    CHECK(GetPixel(dc,8,4) == cursor && GetPixel(dc,8,3) == outside);
    hb_win_terminal_style_free(&style);
    CHECK(!style.base && !style.variants[0] && !style.variants[1] && !style.variants[2]);
    LOGFONTW spec;
    CHECK(GetObjectW(font, sizeof(spec), &spec) == sizeof(spec)); /* borrowed */
    CHECK(DeleteObject(font));
    SelectObject(dc, old_bitmap);
    CHECK(DeleteObject(bitmap));
    CHECK(DeleteDC(dc));
    puts("Terminal GDI styles: conceal, decorations, dim, clipping, font ownership: OK");
    return 0;
}
