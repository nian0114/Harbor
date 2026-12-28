#include "hb_win_text.h"
#include <commctrl.h>
#include <windowsx.h>
#include <stdlib.h>
#include <stdint.h>
#include <limits.h>
#include <wchar.h>

enum { TEXT_COPY = 610, TEXT_PASTE, TEXT_ALL, TEXT_FIND,
       TEXT_QUERY, TEXT_PREV, TEXT_NEXT, TEXT_CLOSE, TEXT_COUNT };

struct hb_win_text {
    HWND hwnd, query, prev, next, close, count;
    hb_vt *vt;
    int *offset, cw, ch;
    BOOL finding, selecting, selected;
    int64_t anchor_row, end_row;
    int anchor_col, end_col;
    hb_vt_match *matches;
    size_t nmatch, current;
    uint64_t generation;
};

static void refresh(hb_win_text *t)
{
    wchar_t query[256], count[64];
    char utf8[1024];
    free(t->matches); t->matches = NULL; t->nmatch = 0;
    GetWindowTextW(t->query, query, 256);
    if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, query, -1,
                             utf8, sizeof(utf8), NULL, NULL) && utf8[0])
        t->nmatch = hb_vt_search(t->vt, utf8, true, &t->matches);
    if (t->current >= t->nmatch) t->current = 0;
    swprintf_s(count, 64, L"%llu / %llu",
        (unsigned long long)(t->nmatch ? t->current + 1 : 0),
        (unsigned long long)t->nmatch);
    SetWindowTextW(t->count, count);
    EnableWindow(t->prev, t->nmatch != 0);
    EnableWindow(t->next, t->nmatch != 0);
    t->generation = hb_vt_generation(t->vt);
}

static void reveal(hb_win_text *t)
{
    refresh(t);
    if (t->nmatch) {
        int row = t->matches[t->current].row;
        *t->offset = row < 0 ? -row : 0;
    }
    InvalidateRect(t->hwnd, NULL, FALSE);
}

static void find_open(hb_win_text *t, BOOL show)
{
    t->finding = show;
    ShowWindow(t->query, show ? SW_SHOW : SW_HIDE);
    ShowWindow(t->prev, show ? SW_SHOW : SW_HIDE);
    ShowWindow(t->next, show ? SW_SHOW : SW_HIDE);
    ShowWindow(t->close, show ? SW_SHOW : SW_HIDE);
    ShowWindow(t->count, show ? SW_SHOW : SW_HIDE);
    RECT r; GetClientRect(t->hwnd, &r);
    SendMessageW(t->hwnd, WM_SIZE, 0, MAKELPARAM(r.right, r.bottom));
    if (show) {
        refresh(t); SetFocus(t->query);
        SendMessageW(t->query, EM_SETSEL, 0, -1);
    } else SetFocus(t->hwnd);
    InvalidateRect(t->hwnd, NULL, TRUE);
}

static LRESULT CALLBACK query_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                                   UINT_PTR id, DWORD_PTR data)
{
    hb_win_text *t = (hb_win_text *)data;
    if (msg == WM_KEYDOWN && (wp == VK_RETURN || wp == VK_ESCAPE)) {
        SendMessageW(t->hwnd, WM_COMMAND,
            wp == VK_ESCAPE ? TEXT_CLOSE :
                GetKeyState(VK_SHIFT) < 0 ? TEXT_PREV : TEXT_NEXT, 0);
        return 0;
    }
    if (msg == WM_CHAR && (wp == VK_RETURN || wp == VK_ESCAPE)) return 0;
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(hwnd, query_proc, id);
    return DefSubclassProc(hwnd, msg, wp, lp);
}

hb_win_text *hb_win_text_new(HWND hwnd, hb_vt *vt, int *offset)
{
    hb_win_text *t = calloc(1, sizeof(*t));
    if (!t) return NULL;
    t->hwnd = hwnd; t->vt = vt; t->offset = offset; t->cw = 9; t->ch = 18;
    const wchar_t *classes[] = {L"EDIT", L"BUTTON", L"BUTTON", L"BUTTON", L"STATIC"};
    const wchar_t *titles[] = {L"", L"Previous", L"Next", L"Close", L"0 / 0"};
    int ids[] = {TEXT_QUERY, TEXT_PREV, TEXT_NEXT, TEXT_CLOSE, TEXT_COUNT};
    HWND *handles[] = {&t->query, &t->prev, &t->next, &t->close, &t->count};
    for (int i = 0; i < 5; ++i) {
        *handles[i] = CreateWindowExW(i == 0 ? WS_EX_CLIENTEDGE : 0,
            classes[i], titles[i], WS_CHILD | (i == 4 ? 0 : WS_TABSTOP) |
            (i == 0 ? ES_AUTOHSCROLL : i < 4 ? BS_OWNERDRAW : 0), 0, 0, 1, 28, hwnd,
            (HMENU)(INT_PTR)ids[i], GetModuleHandleW(NULL), NULL);
        SendMessageW(*handles[i], WM_SETFONT, (WPARAM)GetStockObject(DEFAULT_GUI_FONT), TRUE);
    }
    SendMessageW(t->query, EM_SETCUEBANNER, TRUE, (LPARAM)L"Find in terminal");
    SendMessageW(t->query, EM_SETLIMITTEXT, 255, 0);
    SetWindowSubclass(t->query, query_proc, 1, (DWORD_PTR)t);
    return t;
}

void hb_win_text_free(hb_win_text *t)
{
    if (!t) return;
    if (GetCapture() == t->hwnd) ReleaseCapture();
    RemoveWindowSubclass(t->query, query_proc, 1);
    free(t->matches); free(t);
}

int hb_win_text_layout(hb_win_text *t, int width)
{
    if (!t) return 0;
    int edit = width > 310 ? width - 310 : 40;
    MoveWindow(t->query, 0, 2, edit, 28, TRUE);
    MoveWindow(t->count, edit + 4, 7, 76, 24, TRUE);
    MoveWindow(t->prev, edit + 82, 2, 76, 28, TRUE);
    MoveWindow(t->next, edit + 162, 2, 60, 28, TRUE);
    MoveWindow(t->close, edit + 226, 2, 60, 28, TRUE);
    return t->finding ? 34 : 0;
}

void hb_win_text_prepare(hb_win_text *t, int cw, int ch)
{
    if (!t) return;
    t->cw = cw; t->ch = ch;
    if (t->finding && t->generation != hb_vt_generation(t->vt)) refresh(t);
}

static void bounds(hb_win_text *t, int64_t *r0, int *c0, int64_t *r1, int *c1)
{
    *r0 = t->anchor_row; *c0 = t->anchor_col;
    *r1 = t->end_row; *c1 = t->end_col;
    if (*r0 > *r1 || (*r0 == *r1 && *c0 > *c1)) {
        int64_t r = *r0; *r0 = *r1; *r1 = r;
        int c = *c0; *c0 = *c1; *c1 = c;
    }
}

static COLORREF highlight_color(COLORREF background, uint32_t overlay, unsigned percent)
{
    uint32_t bg = ((uint32_t)GetRValue(background) << 16) |
                  ((uint32_t)GetGValue(background) << 8) | GetBValue(background);
    uint32_t rgb = hb_win_term_blend(bg, overlay, percent);
    return RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255);
}

BOOL hb_win_text_highlight(hb_win_text *t, int row, int col, COLORREF *color, const hb_win_term_palette *palette)
{
    if (!t) return FALSE;
    if (t->selected) {
        int64_t r0, r1, absolute = (int64_t)hb_vt_total_pushed(t->vt) + row;
        int c0, c1; bounds(t, &r0, &c0, &r1, &c1);
        if (absolute >= r0 && absolute <= r1 &&
            (absolute != r0 || col >= c0) && (absolute != r1 || col < c1)) {
            *color = highlight_color(*color, palette->selection, 25); return TRUE;
        }
    }
    if (t->finding) {
        /* Matches are row ordered; skip history outside the painted row. */
        size_t low = 0, high = t->nmatch;
        while (low < high) {
            size_t mid = low + (high - low) / 2;
            if (t->matches[mid].row < row) low = mid + 1;
            else high = mid;
        }
        for (size_t i = low; i < t->nmatch && t->matches[i].row == row; ++i) {
            hb_vt_match *m = &t->matches[i];
            if (m->row == row && col >= m->col && col < m->col + m->len) {
                *color = highlight_color(*color, i == t->current ? palette->find_current : palette->find,
                    i == t->current ? 70 : 35);
                return TRUE;
            }
        }
    }
    return FALSE;
}

static void copy(hb_win_text *t)
{
    if (!t->selected) return;
    int64_t r0, r1; int c0, c1, rows, cols;
    char *text;
    hb_vt_lock(t->vt);
    bounds(t, &r0, &c0, &r1, &c1);
    int64_t pushed = (int64_t)hb_vt_total_pushed(t->vt);
    hb_vt_size(t->vt, &rows, &cols);
    r0 -= pushed; r1 -= pushed;
    int oldest = -hb_vt_scrollback_count(t->vt);
    if (r0 < oldest) { r0 = oldest; c0 = 0; }
    if (r1 >= rows) { r1 = rows - 1; c1 = cols; }
    text = r0 <= r1 ? hb_vt_get_text(t->vt, (int)r0, c0, (int)r1, c1, false) : NULL;
    hb_vt_unlock(t->vt);
    if (!text) return;
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    HGLOBAL data = n > 0 ? GlobalAlloc(GMEM_MOVEABLE, (size_t)n * sizeof(wchar_t)) : NULL;
    if (data) {
        wchar_t *wide = GlobalLock(data);
        if (wide) {
            MultiByteToWideChar(CP_UTF8, 0, text, -1, wide, n);
            GlobalUnlock(data);
            if (OpenClipboard(t->hwnd)) {
                if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, data)) data = NULL;
                CloseClipboard();
            }
        }
        if (data) GlobalFree(data);
    }
    free(text);
}

static void point(hb_win_text *t, LPARAM lp, int64_t *row, int *col)
{
    hb_vt_lock(t->vt);
    int rows, cols; hb_vt_size(t->vt, &rows, &cols);
    int y = GET_Y_LPARAM(lp) - (t->finding ? 34 : 0);
    int r = y < 0 ? 0 : y / t->ch;
    if (r >= rows) r = rows - 1;
    int x = GET_X_LPARAM(lp);
    *col = x < 0 ? 0 : (x + t->cw / 2) / t->cw;
    if (*col > cols) *col = cols;
    *row = (int64_t)hb_vt_total_pushed(t->vt) + r - *t->offset;
    hb_vt_unlock(t->vt);
}

BOOL hb_win_text_message(hb_win_text *t, UINT msg, WPARAM wp, LPARAM lp)
{
    if (!t) return FALSE;
    if (msg == WM_COPY) { copy(t); return TRUE; }
    if (msg == WM_KEYDOWN) {
        BOOL ctrl = GetKeyState(VK_CONTROL) < 0, shift = GetKeyState(VK_SHIFT) < 0;
        if (ctrl && shift && wp == 'C') { copy(t); return TRUE; }
        if (ctrl && shift && wp == 'F') { find_open(t, TRUE); return TRUE; }
        if (wp == VK_F3) { SendMessageW(t->hwnd, WM_COMMAND, shift ? TEXT_PREV : TEXT_NEXT, 0); return TRUE; }
        if (wp == VK_ESCAPE && (t->finding || t->selected)) {
            t->selected = FALSE; find_open(t, FALSE); return TRUE;
        }
    }
    if (msg == WM_COMMAND) {
        switch (LOWORD(wp)) {
        case TEXT_COPY: copy(t); return TRUE;
        case TEXT_PASTE: SendMessageW(t->hwnd, WM_PASTE, 0, 0); return TRUE;
        case TEXT_FIND: find_open(t, TRUE); return TRUE;
        case TEXT_CLOSE: find_open(t, FALSE); return TRUE;
        case TEXT_QUERY:
            if (HIWORD(wp) == EN_CHANGE) { t->current = 0; reveal(t); }
            return TRUE;
        case TEXT_PREV: case TEXT_NEXT:
            refresh(t);
            if (t->nmatch)
                t->current = (t->current + (LOWORD(wp) == TEXT_NEXT ? 1 : t->nmatch - 1)) % t->nmatch;
            reveal(t); return TRUE;
        case TEXT_ALL: {
            hb_vt_lock(t->vt);
            int rows, cols; hb_vt_size(t->vt, &rows, &cols);
            t->anchor_row = (int64_t)hb_vt_total_pushed(t->vt) - hb_vt_scrollback_count(t->vt);
            t->anchor_col = 0;
            t->end_row = (int64_t)hb_vt_total_pushed(t->vt) + rows - 1;
            t->end_col = cols; t->selected = TRUE;
            hb_vt_unlock(t->vt);
            InvalidateRect(t->hwnd, NULL, FALSE); return TRUE;
        }
        }
    }
    if (msg == WM_CONTEXTMENU) {
        HMENU menu = CreatePopupMenu();
        if (!menu) return TRUE;
        AppendMenuW(menu, MF_STRING | (t->selected ? 0 : MF_GRAYED), TEXT_COPY, L"Copy\tCtrl+Shift+C");
        AppendMenuW(menu, MF_STRING, TEXT_PASTE, L"Paste\tCtrl+Shift+V");
        AppendMenuW(menu, MF_STRING, TEXT_ALL, L"Select all");
        AppendMenuW(menu, MF_STRING, TEXT_FIND, L"Find\tCtrl+Shift+F");
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        if (p.x == -1 && p.y == -1) {p.x = 8; p.y = 8; ClientToScreen(t->hwnd, &p);}
        HWND hwnd = t->hwnd; /* Popup dispatch can destroy the terminal. */
        int action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
            p.x, p.y, 0, hwnd, NULL);
        DestroyMenu(menu);
        if (action && IsWindow(hwnd)) SendMessageW(hwnd, WM_COMMAND, action, 0);
        return TRUE;
    }
    if (msg == WM_LBUTTONDOWN && (!hb_vt_mouse_mode(t->vt) || GetKeyState(VK_SHIFT) < 0)) {
        SetFocus(t->hwnd); SetCapture(t->hwnd);
        t->selecting = TRUE; t->selected = FALSE;
        point(t, lp, &t->anchor_row, &t->anchor_col);
        t->end_row = t->anchor_row; t->end_col = t->anchor_col;
        return TRUE;
    }
    if (msg == WM_MOUSEMOVE && t->selecting) {
        point(t, lp, &t->end_row, &t->end_col);
        t->selected = t->end_row != t->anchor_row || t->end_col != t->anchor_col;
        InvalidateRect(t->hwnd, NULL, FALSE); return TRUE;
    }
    if (msg == WM_LBUTTONUP && t->selecting) {
        point(t, lp, &t->end_row, &t->end_col);
        t->selected = t->end_row != t->anchor_row || t->end_col != t->anchor_col;
        t->selecting = FALSE; ReleaseCapture();
        InvalidateRect(t->hwnd, NULL, FALSE); return TRUE;
    }
    if (msg == WM_CAPTURECHANGED) t->selecting = FALSE;
    return FALSE;
}
