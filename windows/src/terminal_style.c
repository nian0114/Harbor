#include "hb_win_terminal_style.h"

void hb_win_terminal_style_free(hb_win_terminal_style *style)
{
    for (int i = 0; i < 3; ++i) {
        if (style->variants[i]) DeleteObject(style->variants[i]);
        style->variants[i] = NULL;
    }
    style->base = NULL;
}

static HFONT style_font(hb_win_terminal_style *style, uint16_t attrs)
{
    unsigned index = ((attrs & HB_ATTR_BOLD) ? 1u : 0u) |
                     ((attrs & HB_ATTR_ITALIC) ? 2u : 0u);
    if (!index) return style->base;
    if (!style->variants[index - 1]) {
        LOGFONTW spec;
        if (GetObjectW(style->base, sizeof(spec), &spec) != sizeof(spec))
            return style->base;
        spec.lfWeight = index & 1 ? FW_BOLD : FW_NORMAL;
        spec.lfItalic = (BYTE)((index & 2) != 0);
        /* Decorations use the fixed terminal grid, including blank cells. */
        spec.lfUnderline = spec.lfStrikeOut = FALSE;
        style->variants[index - 1] = CreateFontIndirectW(&spec);
    }
    return style->variants[index - 1] ? style->variants[index - 1] : style->base;
}

static void horizontal(HDC dc, const RECT *r, int y)
{
    MoveToEx(dc, r->left, y, NULL);
    LineTo(dc, r->right, y);
}

void hb_win_terminal_style_draw(hb_win_terminal_style *style, HDC dc,
    const RECT *rect, const wchar_t *text, int length, uint16_t attrs,
    COLORREF foreground, COLORREF background)
{
    int saved = SaveDC(dc);
    if (!saved) return;
    IntersectClipRect(dc, rect->left, rect->top, rect->right, rect->bottom);
    SelectObject(dc, style_font(style, attrs));
    SetTextAlign(dc, TA_TOP | TA_LEFT);
    SetBkMode(dc, OPAQUE);
    SetBkColor(dc, background);
    if (attrs & HB_ATTR_DIM)
        foreground = RGB((GetRValue(foreground) + GetRValue(background)) / 2,
                         (GetGValue(foreground) + GetGValue(background)) / 2,
                         (GetBValue(foreground) + GetBValue(background)) / 2);
    SetTextColor(dc, foreground);
    BOOL hidden = (attrs & HB_ATTR_CONCEAL) != 0;
    /* OPAQUE with zero characters still paints the complete cell background.
     * Suppress glyphs and decorations rather than matching the old background:
     * selection/search may already have changed the actual cell background. */
    ExtTextOutW(dc, rect->left, rect->top, ETO_OPAQUE | ETO_CLIPPED,
        rect, hidden ? L"" : text, hidden ? 0 : (UINT)length, NULL);
    if (!hidden && (attrs & (HB_ATTR_UNDERLINE | HB_ATTR_DUNDERLINE | HB_ATTR_CURLY | HB_ATTR_STRIKE))) {
        HPEN pen = CreatePen(PS_SOLID, 1, foreground);
        HGDIOBJ previous = pen ? SelectObject(dc, pen) : NULL;
        if (pen) {
            int height = rect->bottom - rect->top;
            int low = rect->bottom - 2;
            if (attrs & HB_ATTR_CURLY) {
                MoveToEx(dc, rect->left, low, NULL);
                for (int x = rect->left + 1; x < rect->right; ++x)
                    LineTo(dc, x, low - (((x - rect->left) / 2) % 2));
                LineTo(dc, rect->right, low);
            } else if (attrs & HB_ATTR_DUNDERLINE) {
                horizontal(dc, rect, low);
                if (height >= 5) horizontal(dc, rect, low - 2);
            } else if (attrs & HB_ATTR_UNDERLINE) horizontal(dc, rect, low);
            if (attrs & HB_ATTR_STRIKE) horizontal(dc, rect, rect->top + height / 2);
            SelectObject(dc, previous);
            DeleteObject(pen);
        }
    }
    RestoreDC(dc, saved);
}

void hb_win_terminal_cursor_draw(hb_win_terminal_style *style, HDC dc,
    const RECT *rect, const wchar_t *text, int length, uint16_t attrs,
    int shape, COLORREF cursor, COLORREF glyph)
{
    RECT r = *rect;
    if (r.right <= r.left || r.bottom <= r.top) return;
    if (shape == 2 || shape == 3) {
        if (shape == 2 && r.bottom - r.top > 2) r.top = r.bottom - 2;
        if (shape == 3 && r.right - r.left > 2) r.right = r.left + 2;
        HBRUSH brush = CreateSolidBrush(cursor);
        if (brush) { FillRect(dc, &r, brush); DeleteObject(brush); }
        return;
    }
    /* Colors are explicit here; conceal still suppresses glyphs/decorations.
     * Dim/reverse must not reduce the contrast of the cursor's own colors. */
    attrs &= (uint16_t)~(HB_ATTR_DIM | HB_ATTR_REVERSE);
    hb_win_terminal_style_draw(style, dc, &r, text, length, attrs, glyph, cursor);
}
