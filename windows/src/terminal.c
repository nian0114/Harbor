#include "hb_win.h"
#include "hb_win_pty.h"
#include "hb_win_text.h"
#include "hb_win_recovery.h"
#include "hb_win_terminal_style.h"
#include "hb_win_term_palette.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <wchar.h>

#define WM_HB_TERM_OUTPUT (WM_APP + 41)
#define WM_HB_TERM_EXIT   (WM_APP + 42)
#define CURSOR_TIMER 2

typedef struct {
    HWND hwnd;
    uint64_t generation, broadcast_revision;
    hb_input_state broadcast_state;
    volatile LONG64 input_revision;
    volatile LONG pending_output;
    volatile LONG output_lost;
    HFONT font, ui_font;
    hb_win_terminal_style style;
    const hb_win_term_palette *palette;
    hb_win_pty *pty;
    hb_vt *vt;
    hb_win_text *text;
    hb_win_recovery *recovery;
    BOOL retry_error;
    int text_top;
    hb_session *session;
    hb_obj *source; /* host configuration only; no decrypted credential cache */
    BOOL ended;
    hb_vault *vault; /* owned by the main window, outlives owned terminals */
    BOOL connected;
    BOOL ever_connected;
    int64_t log_id;
    ULONGLONG log_started;
    BOOL prompting;
    HANDLE reader;
    HANDLE output; /* owned until the reader has joined */
    volatile LONG stopping;
    BOOL owns_font;
    WCHAR pending_high_surrogate;
    int cell_width, cell_height;
    int cols, rows;
    int history_offset;
    int wheel_delta;
    BOOL cursor_hidden, cursor_blinks, cursor_visible, cursor_active;
    int cursor_row, cursor_col, cursor_shape;

} win_terminal;

static hb_input_snapshot local_broadcast_state(win_terminal *t);
static uint64_t next_generation; /* UI thread only; protects recycled HWNDs. */

/* Cursor animation has its own timer. It must never enter the transport
 * polling handler, which may display modal authentication/trust prompts. */
static void terminal_cursor_reset(win_terminal *t)
{
    t->cursor_hidden = FALSE;
    KillTimer(t->hwnd, CURSOR_TIMER);
    UINT interval = GetCaretBlinkTime();
    if (interval && interval != INFINITE && t->cursor_blinks &&
        t->cursor_visible && !t->history_offset && !t->ended &&
        GetFocus() == t->hwnd && IsWindowVisible(t->hwnd))
        SetTimer(t->hwnd, CURSOR_TIMER, interval, NULL);
    InvalidateRect(t->hwnd, NULL, FALSE);
}

static void terminal_log_finish(win_terminal *t, const char *result, const char *reason)
{
    if (t->log_id <= 0) return;
    int64_t duration = (int64_t)((GetTickCount64() - t->log_started) / 1000);
    hb_vault_log_finish(t->vault, t->log_id, result, reason, duration);
    t->log_id = 0;
}

static void terminal_log_start(win_terminal *t, const hb_ssh_opts *opts)
{
    hb_log row = {0};
    row.user = opts->target.user;
    row.host = opts->target.label ? opts->target.label : opts->target.host;
    row.host_id = t->source ? hb_obj_id(t->source) : NULL;
    row.proto = "SSH";
    row.result = "connecting";
    row.duration_s = -1;
    t->log_started = GetTickCount64();
    hb_vault_log_add(t->vault, &row, &t->log_id);
}

static void terminal_status(win_terminal *t, const wchar_t *status)
{
    wchar_t name[256] = L"SSH", title[512];
    const char *label = t->source ? hb_obj_get_str(t->source, "name") : NULL;
    if (label) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, label, -1, name, 256);
    swprintf_s(title, 512, L"%ls — %ls", name, status);
    SetWindowTextW(t->hwnd, title);
}

static void terminal_input(win_terminal *t, const hb_input_event *event)
{
    if (hb_win_workspace_input(GetParent(t->hwnd), t->hwnd, event)) return;
    ++t->broadcast_revision;
    InterlockedIncrement64(&t->input_revision);
    terminal_cursor_reset(t);
    if (hb_win_recovery_input(t->recovery, event)) {
        hb_win_recovery_update(t->recovery, t->session);
        return;
    }
    if (t->source && !t->connected) return;
    switch (event->kind) {
    case HB_INPUT_EVENT_KEY: hb_vt_key(t->vt, event->key, event->mods); break;
    case HB_INPUT_EVENT_UNICHAR: hb_vt_unichar(t->vt, event->unichar, event->mods); break;
    case HB_INPUT_EVENT_PASTE: hb_vt_paste(t->vt, event->bytes); break;
    default: break;
    }
}

static void terminal_reconnect(win_terminal *t)
{
    t->prompting = TRUE;
    HWND root = GetAncestor(t->hwnd, GA_ROOT);
    BOOL enabled = IsWindowEnabled(root);
    if (enabled) EnableWindow(root, FALSE);
    hb_win_recovery_pause(t->recovery);
    hb_win_host_reconnect(root, t->hwnd, hb_obj_copy(t->source));
    if (enabled) EnableWindow(root, TRUE);
    t->prompting = FALSE;
}

static void terminal_send(const char *bytes, size_t len, void *ud)
{
    win_terminal *t = ud;
    if (t->session) { hb_session_write(t->session, bytes, len); return; }
    ++t->broadcast_revision;
    InterlockedIncrement64(&t->input_revision);
    size_t offset = 0;
    while (offset < len && !InterlockedCompareExchange(&t->stopping, 0, 0)) {
        DWORD wrote = 0;
        DWORD chunk = (DWORD)((len - offset) > 0x7fffffffu ? 0x7fffffffu : len - offset);
        if (FAILED(hb_win_pty_write(t->pty, bytes + offset, chunk, &wrote)) || !wrote)
            break;
        offset += wrote;
    }
}

/* Release the clipboard before writing to ConPTY. */
static void terminal_paste(win_terminal *t)
{
    char *utf8 = NULL;
    size_t utf8_capacity = 0;
    if (!OpenClipboard(t->hwnd)) return;
    HANDLE data = GetClipboardData(CF_UNICODETEXT);
    if (data) {
        const wchar_t *text = GlobalLock(data);
        SIZE_T capacity = GlobalSize(data) / sizeof(wchar_t), length = 0;
        if (text) {
            while (length < capacity && text[length]) ++length;
            if (length && length < capacity && length <= INT_MAX) {
                int count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                    text, (int)length, NULL, 0, NULL, NULL);
                if (count > 0) {
                    utf8 = malloc((size_t)count + 1);
                    if (utf8) {
                        WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                            text, (int)length, utf8, count, NULL, NULL);
                        utf8[count] = 0;
                        utf8_capacity = (size_t)count + 1;
                    }
                }
            }
            GlobalUnlock(data);
        }
    }
    CloseClipboard();
    if (utf8) {
        /* ConPTY uses CR for Enter; collapse CRLF without doubling it. */
        char *out = utf8;
        for (char *in = utf8; *in; ++in) {
            if (*in == '\r' && in[1] == '\n') ++in;
            *out++ = *in == '\n' ? '\r' : *in;
        }
        *out = 0;
        t->history_offset = 0;
        hb_input_event event = {.kind=HB_INPUT_EVENT_PASTE, .bytes=utf8, .len=strlen(utf8)};
        terminal_input(t, &event);
        SecureZeroMemory(utf8, utf8_capacity);
        free(utf8);
    }
}

static void terminal_scroll(win_terminal *t, int lines)
{
    int available = hb_vt_altscreen(t->vt) ? 0 : hb_vt_scrollback_count(t->vt);
    t->history_offset += lines;
    if (t->history_offset < 0) t->history_offset = 0;
    if (t->history_offset > available) t->history_offset = available;
    InvalidateRect(t->hwnd, NULL, FALSE);
}

static DWORD WINAPI terminal_reader(void *arg)
{
    win_terminal *t = arg;
    HANDLE output = t->output;
    char buffer[16384];
    for (;;) {
        DWORD got = 0;
        if (!ReadFile(output, buffer, sizeof(buffer), &got, NULL) || !got) break;
        /* Only the UI thread touches the VT and writes replies to ConPTY.
         * Keep draining while ClosePseudoConsole waits during destruction. */
        if (InterlockedCompareExchange(&t->stopping, 0, 0)) continue;
        InterlockedIncrement(&t->pending_output);
        InterlockedIncrement64(&t->input_revision);
        char *copy = malloc(got);
        if (!copy) {
            InterlockedExchange(&t->output_lost, 1);
            InterlockedDecrement(&t->pending_output);
            continue;
        }
        memcpy(copy, buffer, got);
        if (!PostMessageW(t->hwnd, WM_HB_TERM_OUTPUT, got, (LPARAM)copy)) {
            free(copy);
            InterlockedExchange(&t->output_lost, 1);
            InterlockedDecrement(&t->pending_output);
            break;
        }
    }
    PostMessageW(t->hwnd, WM_HB_TERM_EXIT, 0, 0);
    return 0;
}

static void terminal_measure(win_terminal *t, HDC dc)
{
    TEXTMETRICW tm;
    SIZE size;
    HGDIOBJ previous = SelectObject(dc, t->font);
    GetTextMetricsW(dc, &tm);
    t->cell_height = tm.tmHeight > 0 ? tm.tmHeight : 18;
    if (GetTextExtentPoint32W(dc, L"M", 1, &size) && size.cx > 0)
        t->cell_width = size.cx;
    else t->cell_width = 9;
    if (previous && previous != HGDI_ERROR) SelectObject(dc, previous);
}

static COLORREF win_color(uint32_t color)
{
    return RGB((color >> 16) & 255, (color >> 8) & 255, color & 255);
}

static win_terminal *terminal_state(HWND hwnd)
{
    wchar_t name[64];
    if (!GetClassNameW(hwnd, name, 64) || wcscmp(name, L"HarborWin32Terminal")) return NULL;
    return (win_terminal *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
}

void hb_win_terminal_apply_theme(HWND hwnd, const char *id)
{
    win_terminal *t = terminal_state(hwnd);
    if (!t) return;
    t->palette = hb_win_term_palette_find(id);
    InvalidateRect(hwnd, NULL, FALSE);
}

static int cell_text(const hb_cell *cell, wchar_t *text)
{
    int n = 0;
    for (int i = 0; i < HB_VT_MAX_CHARS && cell->chars[i]; ++i) {
        uint32_t cp = cell->chars[i];
        if (cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)) cp = 0xfffd;
        if (cp <= 0xffff) text[n++] = (wchar_t)cp;
        else {
            cp -= 0x10000;
            text[n++] = (wchar_t)(0xd800 + (cp >> 10));
            text[n++] = (wchar_t)(0xdc00 + (cp & 0x3ff));
        }
    }
    return n;
}

static void terminal_paint(win_terminal *t, HDC dc, const RECT *client)
{
    int saved = SaveDC(dc);
    if (!saved) return;
    int row, col, rows, cols, cursor_row = 0, cursor_col = 0;
    bool cursor_visible = false, blink = false;
    int shape = 1;
    hb_vt_size(t->vt, &rows, &cols);
    hb_vt_cursor(t->vt, &cursor_row, &cursor_col, &cursor_visible, &blink, &shape);
    BOOL active = GetFocus() == t->hwnd && IsWindowVisible(t->hwnd) &&
        !t->ended && !t->history_offset;
    if (t->cursor_active != active ||
        t->cursor_row != cursor_row || t->cursor_col != cursor_col ||
        t->cursor_shape != shape || t->cursor_blinks != blink ||
        t->cursor_visible != cursor_visible) {
        t->cursor_row = cursor_row; t->cursor_col = cursor_col;
        t->cursor_shape = shape; t->cursor_blinks = blink;
        t->cursor_visible = cursor_visible; t->cursor_active = active;
        terminal_cursor_reset(t);
    }
    HBRUSH background = CreateSolidBrush(win_color(t->palette->bg));
    FillRect(dc, client, background);
    DeleteObject(background);
    SetBkMode(dc, OPAQUE);
    SetTextAlign(dc, TA_TOP | TA_LEFT);
    SelectObject(dc, t->font);
    hb_win_text_prepare(t->text, t->cell_width, t->cell_height);
    for (row = 0; row < rows; ++row) {
        int top = t->text_top + row * t->cell_height;
        if (top >= client->bottom || top + t->cell_height <= client->top) continue;
        for (col = 0; col < cols; ++col) {
            hb_cell cell;
            wchar_t chars[HB_VT_MAX_CHARS * 2];
            int x = col * t->cell_width, y = t->text_top + row * t->cell_height;
            RECT bg;
            if (!hb_vt_get_cell(t->vt, row - t->history_offset, col, &cell)) continue;
            bg.left = x; bg.top = y; bg.bottom = y + t->cell_height;
            bg.right = x + t->cell_width * (cell.width == 2 ? 2 : 1);
            uint32_t fg_rgb = hb_win_term_color(t->palette, cell.fg, TRUE);
            uint32_t bg_rgb = hb_win_term_color(t->palette, cell.bg, FALSE);
            if (cell.attrs & HB_ATTR_REVERSE) { uint32_t swap = fg_rgb; fg_rgb = bg_rgb; bg_rgb = swap; }
            /* Match Mac contrast reduction before selection/search overlays. */
            if (cell.attrs & HB_ATTR_DIM) {
                fg_rgb = hb_win_term_blend(bg_rgb, fg_rgb, 55);
                cell.attrs &= (uint16_t)~HB_ATTR_DIM;
            }
            COLORREF fg = win_color(fg_rgb), bg_color = win_color(bg_rgb);
            hb_win_text_highlight(t->text, row - t->history_offset, col, &bg_color, t->palette);
            int n = cell_text(&cell, chars);
            uint16_t decorations = HB_ATTR_UNDERLINE | HB_ATTR_DUNDERLINE | HB_ATTR_CURLY | HB_ATTR_STRIKE;
            BOOL blank = (cell.attrs & HB_ATTR_CONCEAL) ||
                ((!n || (n == 1 && chars[0] == L' ')) && !(cell.attrs & decorations));
            /* The background fill already covers undecorated empty cells.
             * Preserve colored blanks, reverse video and selection/search. */
            if (!blank || bg_color != win_color(t->palette->bg))
                hb_win_terminal_style_draw(&t->style, dc, &bg,
                n ? chars : L" ", n ? n : 1, cell.attrs, fg, bg_color);
            if (cell.width == 2) ++col;
        }
    }
    if (!t->history_offset && !t->ended && !t->cursor_hidden && cursor_visible && cursor_row >= 0 && cursor_row < rows && cursor_col >= 0 && cursor_col < cols) {
        hb_cell cell = {0};
        int left = cursor_col;
        if (hb_vt_get_cell(t->vt, cursor_row, cursor_col, &cell)) {
            /* A cursor may address the trailing half of a wide glyph.
             * Block/underline cover the complete glyph; a bar keeps its column. */
            if (shape != 3 && cell.width == 0 && left > 0) {
                hb_cell previous;
                if (hb_vt_get_cell(t->vt, cursor_row, left - 1, &previous) && previous.width == 2) {
                    cell = previous;
                    --left;
                }
            }
            int width = cell.width == 2 && shape != 3 ? 2 : 1;
            if (left + width > cols) width = cols - left;
            RECT cursor = { left * t->cell_width, t->text_top + cursor_row * t->cell_height,
                (left + width) * t->cell_width,
                t->text_top + (cursor_row + 1) * t->cell_height };
            wchar_t chars[HB_VT_MAX_CHARS * 2];
            int n = cell_text(&cell, chars);
            if (GetFocus() == t->hwnd) {
                hb_win_terminal_cursor_draw(&t->style, dc, &cursor,
                    n ? chars : L" ", n ? n : 1, cell.attrs, shape,
                    win_color(t->palette->cursor), win_color(t->palette->bg));
            } else {
                HBRUSH outline = CreateSolidBrush(win_color(t->palette->cursor));
                if (outline) { FrameRect(dc, &cursor, outline); DeleteObject(outline); }
            }
        }
    }
    RestoreDC(dc, saved);
}

static void terminal_relayout(win_terminal *t, int width, int height)
{
    int cols = width / (t->cell_width > 0 ? t->cell_width : 9);
    int rows = height / (t->cell_height > 0 ? t->cell_height : 18);
    if (cols < 2) cols = 2;
    if (rows < 1) rows = 1;
    if (cols != t->cols || rows != t->rows) {
        t->cols = cols; t->rows = rows;
        hb_vt_resize(t->vt, rows, cols);
        if (t->session) hb_session_resize(t->session, rows, cols);
        else hb_win_pty_resize(t->pty, (SHORT)cols, (SHORT)rows);
    }
}

static hb_key terminal_key(WPARAM key)
{
    switch (key) {
    case VK_RETURN: return HB_KEY_ENTER;
    case VK_TAB: return HB_KEY_TAB;
    case VK_BACK: return HB_KEY_BACKSPACE;
    case VK_ESCAPE: return HB_KEY_ESCAPE;
    case VK_UP: return HB_KEY_UP;
    case VK_DOWN: return HB_KEY_DOWN;
    case VK_LEFT: return HB_KEY_LEFT;
    case VK_RIGHT: return HB_KEY_RIGHT;
    case VK_INSERT: return HB_KEY_INS;
    case VK_DELETE: return HB_KEY_DEL;
    case VK_HOME: return HB_KEY_HOME;
    case VK_END: return HB_KEY_END;
    case VK_PRIOR: return HB_KEY_PAGEUP;
    case VK_NEXT: return HB_KEY_PAGEDOWN;
    default:
        if (key >= VK_F1 && key <= VK_F12) return (hb_key)(HB_KEY_F1 + key - VK_F1);
        return HB_KEY_NONE;
    }
}

static LRESULT CALLBACK terminal_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    win_terminal *t = (win_terminal *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        t = ((CREATESTRUCTW *)lp)->lpCreateParams;
        t->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)t);
    }
    if (!t) return DefWindowProcW(hwnd, msg, wp, lp);
    if (hb_win_text_message(t->text, msg, wp, lp)) return 0;
    if (msg == WM_DRAWITEM || (msg >= WM_CTLCOLORMSGBOX && msg <= WM_CTLCOLORSTATIC)) {
        hb_win_app *app = (hb_win_app *)GetWindowLongPtrW(GetAncestor(hwnd, GA_ROOT), GWLP_USERDATA);
        LRESULT result;
        if (hb_win_theme_message(app, hwnd, msg, wp, lp, &result)) return result;
    }
    switch (msg) {
    case WM_COMMAND:
        if (LOWORD(wp) >= 621 && LOWORD(wp) <= 623) {
            t->prompting = TRUE;
            hb_win_recovery_command(t->recovery, LOWORD(wp), t->session);
            t->prompting = FALSE;
            return 0;
        }
        if (LOWORD(wp) == 584 && t->ended && t->source && !t->prompting) {
            terminal_reconnect(t);
            return 0;
        }
        break;
    case WM_CREATE:
        t->text = hb_win_text_new(hwnd, t->vt, &t->history_offset);
        if (t->session) t->recovery = hb_win_recovery_new(hwnd, t->ui_font);
        return 0;
    case WM_SETTEXT: {
        LRESULT result = DefWindowProcW(hwnd, msg, wp, lp);
        hb_win_workspace_title(GetParent(hwnd), hwnd, (const wchar_t *)lp);
        return result;
    }
    case WM_SIZE: {
        HDC dc = GetDC(hwnd);
        RECT r; GetClientRect(hwnd, &r);
        terminal_measure(t, dc); ReleaseDC(hwnd, dc);
        t->text_top = hb_win_text_layout(t->text, r.right);
        terminal_relayout(t, r.right, r.bottom - t->text_top - hb_win_recovery_layout(t->recovery, r.right, r.bottom));
        return 0;
    }
    case WM_PASTE:
        terminal_paste(t);
        return 0;
    case WM_MOUSEWHEEL:
        t->wheel_delta += GET_WHEEL_DELTA_WPARAM(wp);
        terminal_scroll(t, (t->wheel_delta / WHEEL_DELTA) * 3);
        t->wheel_delta %= WHEEL_DELTA;
        return 0;
    case WM_SETFOCUS:
        hb_win_workspace_focus(GetParent(hwnd), hwnd);
        hb_vt_focus(t->vt, true); terminal_cursor_reset(t); return 0;
    case WM_KILLFOCUS:
        hb_vt_focus(t->vt, false);
        KillTimer(hwnd, CURSOR_TIMER);
        t->cursor_hidden = FALSE;
        InvalidateRect(hwnd, NULL, FALSE);
        return 0;
    case WM_SHOWWINDOW:
        if (!wp) {
            KillTimer(hwnd, CURSOR_TIMER);
            t->cursor_active = FALSE;
            t->cursor_hidden = FALSE;
        }
        InvalidateRect(hwnd, NULL, FALSE);
        break;
    case WM_SETTINGCHANGE:
        terminal_cursor_reset(t); break;
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN: {
        BOOL shift = GetKeyState(VK_SHIFT) < 0;
        if ((wp == 'V' && shift && GetKeyState(VK_CONTROL) < 0)
            || (wp == VK_INSERT && shift)) {
            terminal_paste(t);
            return 0;
        }
        if (shift && (wp == VK_PRIOR || wp == VK_NEXT)) {
            terminal_scroll(t, (wp == VK_PRIOR ? 1 : -1) * (t->rows > 1 ? t->rows - 1 : 1));
            return 0;
        }
        t->history_offset = 0;
        hb_key key = terminal_key(wp);
        if (key != HB_KEY_NONE) {
            int mods = (GetKeyState(VK_SHIFT) < 0 ? HB_MOD_SHIFT : 0)
                | (GetKeyState(VK_MENU) < 0 ? HB_MOD_ALT : 0)
                | (GetKeyState(VK_CONTROL) < 0 ? HB_MOD_CTRL : 0);
            terminal_input(t, &(hb_input_event){.kind=HB_INPUT_EVENT_KEY, .key=key, .mods=mods});
            InvalidateRect(hwnd, NULL, FALSE);
            return 0;
        }
        if ((GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0)
            && wp >= 'A' && wp <= 'Z') {
            int mods = (GetKeyState(VK_SHIFT) < 0 ? HB_MOD_SHIFT : 0)
                | (GetKeyState(VK_MENU) < 0 ? HB_MOD_ALT : 0)
                | (GetKeyState(VK_CONTROL) < 0 ? HB_MOD_CTRL : 0);
            /* Win32 letter virtual keys are always uppercase. libvterm needs
             * the unshifted lowercase codepoint for ordinary Ctrl+C/Ctrl+L;
             * uppercase would encode CSI-u instead of the control byte. */
            uint32_t cp=(uint32_t)wp;
            if(!shift) cp+='a'-'A';
            terminal_input(t, &(hb_input_event){.kind=HB_INPUT_EVENT_UNICHAR, .unichar=cp, .mods=mods});
            InvalidateRect(hwnd, NULL, FALSE);
            return 0;
        }
        break;
    }
    case WM_CHAR:
        t->history_offset = 0;
        /* Enter/Tab/Backspace are already encoded by WM_KEYDOWN. */
        if (wp < 0x20 || wp == 0x7f) return 0;
        if (wp >= 0xd800 && wp <= 0xdbff) {
            t->pending_high_surrogate = (WCHAR)wp;
            return 0;
        }
        if (wp >= 0xdc00 && wp <= 0xdfff && t->pending_high_surrogate) {
            uint32_t cp = 0x10000 + (((uint32_t)t->pending_high_surrogate - 0xd800) << 10)
                + ((uint32_t)wp - 0xdc00);
            t->pending_high_surrogate = 0;
            terminal_input(t, &(hb_input_event){.kind=HB_INPUT_EVENT_UNICHAR, .unichar=cp});
            InvalidateRect(hwnd, NULL, FALSE);
            return 0;
        }
        t->pending_high_surrogate = 0;
        if (wp >= 0x20) {
            terminal_input(t, &(hb_input_event){.kind=HB_INPUT_EVENT_UNICHAR, .unichar=(uint32_t)wp});
            InvalidateRect(hwnd, NULL, FALSE);
        }
        return 0;
    case WM_TIMER: {
        if (wp == CURSOR_TIMER) {
            UINT interval = GetCaretBlinkTime();
            if (!interval || interval == INFINITE || GetFocus() != hwnd || !IsWindowVisible(hwnd) || t->history_offset ||
                t->ended || !t->cursor_blinks || !t->cursor_visible) {
                terminal_cursor_reset(t);
            } else {
                t->cursor_hidden = !t->cursor_hidden;
                InvalidateRect(hwnd, NULL, FALSE);
            }
            return 0;
        }
        if (wp != 1) break;
        if (!t->session && t->pty && hb_win_pty_exited(t->pty)) {
            /* Child exit does not close ConPTY's output pipe. Close the
             * console while the reader still drains final output. */
            hb_win_pty_close(t->pty, 0, NULL); t->pty = NULL;
            WaitForSingleObject(t->reader, INFINITE);
            CloseHandle(t->reader); t->reader = NULL;
            CloseHandle(t->output); t->output = NULL;
            KillTimer(hwnd, 1);
        }
        if (!t->session || t->prompting) return 0;
        KillTimer(hwnd, 1); /* Modal dialogs must not reenter event processing. */
        hb_sess_event event;
        while (hb_session_next_event(t->session, &event)) {
            wchar_t title[1024] = L"";
            if (event.text) MultiByteToWideChar(CP_UTF8, 0, event.text, -1, title, 1024);
            switch (event.type) {
            case HB_SESS_EV_STAGE:
                SetWindowTextW(hwnd, title); break;
            case HB_SESS_EV_HOSTKEY: {
                t->prompting = TRUE;
                HWND root = GetAncestor(hwnd, GA_ROOTOWNER);
                BOOL enabled = IsWindowEnabled(root);
                if (enabled) EnableWindow(root, FALSE);
                wchar_t fingerprint[2048] = L"", text[4096];
                if (event.text2) MultiByteToWideChar(CP_UTF8, 0, event.text2, -1, fingerprint, 2048);
                swprintf_s(text, 4096, event.code
                    ? L"WARNING: the host key has changed. Verify the new fingerprint using a trusted channel before continuing.\n\n%ls\n%ls\n\nTrust this key for this connection only? Saved keys will remain unchanged."
                    : L"Verify the host fingerprint using a trusted channel.\n\n%ls\n%ls\n\nYes: save this key and continue.\nNo: continue once without saving.\nCancel: reject the connection.",
                    title, fingerprint);
                int choice = MessageBoxW(hwnd, text, L"SSH host identity",
                    event.code ? MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING
                               : MB_YESNOCANCEL | MB_DEFBUTTON3 | MB_ICONWARNING);
                BOOL accept = event.code ? choice == IDYES
                                         : choice == IDYES || choice == IDNO;
                if (!event.code && choice == IDYES &&
                    hb_win_trust_save(t->vault, event.extra) != HB_OK) {
                    MessageBoxW(hwnd, L"Could not save this host key. The connection will be rejected. Retry after checking Known Hosts.",
                        L"Host key was not saved", MB_OK | MB_ICONERROR);
                    accept = FALSE;
                }
                if (enabled) EnableWindow(root, TRUE);
                t->prompting = FALSE;
                if (!accept) terminal_log_finish(t, "cancelled", "Host identity was not accepted");
                hb_session_hostkey_reply(t->session, accept);
                break;
            }
            case HB_SESS_EV_PROMPT: {
                t->prompting = TRUE;
                HWND root = GetAncestor(hwnd, GA_ROOTOWNER);
                BOOL enabled = IsWindowEnabled(root);
                if (enabled) EnableWindow(root, FALSE);
                char *secret = hb_win_prompt(hwnd, L"SSH authentication", title, TRUE);
                if (!secret) terminal_log_finish(t, "cancelled", "Authentication was cancelled");
                hb_session_prompt_reply(t->session, secret);
                hb_secret_free(secret);
                if (enabled) EnableWindow(root, TRUE);
                t->prompting = FALSE;
                break;
            }
            case HB_SESS_EV_CONNECTED:
                if (t->source) hb_win_forward_autostart(GetAncestor(hwnd,GA_ROOTOWNER),hb_obj_id(t->source));
                t->connected = TRUE; t->ever_connected = TRUE;
                t->retry_error = FALSE;
                hb_win_recovery_connected(t->recovery);
                if (t->log_id > 0) hb_vault_log_finish(t->vault, t->log_id, "ok", NULL, -1);
                terminal_status(t, L"SSH");
                break;
            case HB_SESS_EV_ERROR: {
                terminal_log_finish(t, "failed", event.text);
                hb_win_recovery_error(t->recovery, event.code);
                t->connected = FALSE;
                t->retry_error = event.code == HB_SSH_ERR_DISCONNECTED ||
                    event.code == HB_SSH_ERR_REFUSED || event.code == HB_SSH_ERR_RESOLVE ||
                    event.code == HB_SSH_ERR_UNREACHABLE || event.code == HB_SSH_ERR_TIMEOUT;
                if (t->retry_error) break;
                t->prompting = TRUE;
                HWND root = GetAncestor(hwnd, GA_ROOTOWNER);
                BOOL enabled = IsWindowEnabled(root);
                if (enabled) EnableWindow(root, FALSE);
                MessageBoxW(hwnd, title, L"SSH connection", MB_OK | MB_ICONERROR);
                if (enabled) EnableWindow(root, TRUE);
                t->prompting = FALSE;
                break;
            }
            case HB_SESS_EV_EXIT:
                terminal_log_finish(t, t->ever_connected && !event.code ? "ok" : "failed", event.text);
                t->connected = FALSE; t->ended = TRUE;
                terminal_cursor_reset(t);
                hb_win_recovery_ended(t->recovery);
                terminal_status(t, L"SSH (exited)");
                break;
            default: break;
            }
            hb_sess_event_clear(&event);
        }
        hb_win_recovery_update(t->recovery, t->connected ? t->session : NULL);
        if (t->ended && hb_win_recovery_due(t->recovery)) terminal_reconnect(t);
        terminal_scroll(t, 0);
        InvalidateRect(hwnd, NULL, FALSE);
        SetTimer(hwnd, 1, 30, NULL);
        return 0;
    }
    case WM_HB_TERM_OUTPUT: {
        uint64_t before = hb_vt_total_pushed(t->vt);
        hb_vt_feed(t->vt, (const char *)lp, (size_t)wp);
        (void)local_broadcast_state(t); /* preserve observed secret/alternate-screen transitions */
        uint64_t after = hb_vt_total_pushed(t->vt);
        if (t->history_offset && after > before) {
            uint64_t offset = (uint64_t)t->history_offset + after - before;
            int available = hb_vt_scrollback_count(t->vt);
            t->history_offset = offset > (uint64_t)available ? available : (int)offset;
        }
        terminal_scroll(t, 0);
        free((void *)lp);
        InterlockedDecrement(&t->pending_output);
        InvalidateRect(hwnd, NULL, FALSE);
        return 0;
    }
    case WM_HB_TERM_EXIT:
        t->ended = TRUE;
        terminal_cursor_reset(t);
        SetWindowTextW(hwnd, L"Harbor — Local (exited)");
        return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        BeginPaint(hwnd, &ps);
        /* Thousands of per-cell GDI calls against the display stall the UI
         * thread on remote desktops. Render the same grid into a local frame
         * and submit only the invalidated region in one display operation. */
        RECT client; GetClientRect(hwnd, &client);
        HDC frame = CreateCompatibleDC(ps.hdc);
        HBITMAP bitmap = frame && client.right > 0 && client.bottom > 0
            ? CreateCompatibleBitmap(ps.hdc, client.right, client.bottom) : NULL;
        HGDIOBJ previous = bitmap ? SelectObject(frame, bitmap) : NULL;
        BOOL buffered = previous && previous != HGDI_ERROR;
        HDC target = buffered ? frame : ps.hdc;
        if (buffered) IntersectClipRect(frame, ps.rcPaint.left, ps.rcPaint.top,
                                       ps.rcPaint.right, ps.rcPaint.bottom);
        hb_vt_lock(t->vt);
        terminal_paint(t, target, &ps.rcPaint);
        hb_vt_unlock(t->vt);
        if (buffered) {
            BitBlt(ps.hdc, ps.rcPaint.left, ps.rcPaint.top,
                ps.rcPaint.right - ps.rcPaint.left, ps.rcPaint.bottom - ps.rcPaint.top,
                frame, ps.rcPaint.left, ps.rcPaint.top, SRCCOPY);
            SelectObject(frame, previous);
        }
        if (bitmap) DeleteObject(bitmap);
        if (frame) DeleteDC(frame);
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_CLOSE:
        if (t->prompting) return 0;
        DestroyWindow(hwnd);
        return 0;
    case WM_DESTROY: {
        /* Owner destruction also takes this path without WM_CLOSE. */
        terminal_log_finish(t, t->ever_connected ? "ok" : "cancelled", "Tab closed");
        hb_win_workspace_remove(GetParent(hwnd), hwnd);
        hb_win_text_free(t->text); t->text = NULL;
        KillTimer(hwnd, 1);
        KillTimer(hwnd, CURSOR_TIMER);
        InterlockedExchange(&t->stopping, 1);
        if (t->pty) hb_win_pty_close(t->pty, 800, NULL);
        t->pty = NULL;
        if (t->reader) {
            WaitForSingleObject(t->reader, INFINITE);
            CloseHandle(t->reader);
        }
        if (t->output) CloseHandle(t->output);
        MSG pending;
        BOOL quit_pending = FALSE;
        int quit_code = 0;
        while (PeekMessageW(&pending, hwnd, WM_HB_TERM_OUTPUT,
                            WM_HB_TERM_EXIT, PM_REMOVE)) {
            if (pending.message == WM_QUIT) {
                /* WM_QUIT ignores PeekMessage's window and message filters.
                 * Preserve an owner's quit request while draining our buffers. */
                quit_pending = TRUE;
                quit_code = (int)pending.wParam;
            } else if (pending.message == WM_HB_TERM_OUTPUT) free((void *)pending.lParam);
        }
        if (quit_pending) PostQuitMessage(quit_code);
        if (t->session) hb_session_free(t->session);
        else hb_vt_free(t->vt);
        hb_obj_free(t->source);
        hb_win_recovery_free(t->recovery);
        hb_win_terminal_style_free(&t->style);
        if (t->owns_font) DeleteObject(t->font);
        free(t);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        return 0;
    }
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static void terminal_open(HWND owner, HFONT base_font, hb_vault *vault, const hb_ssh_opts *ssh, const hb_obj *source, const hb_win_slot *slot, const hb_win_tab_source *copy)
{
    if (copy && !hb_win_workspace_copy_valid(copy)) return;
    if (slot && !hb_win_workspace_slot_valid(GetDlgItem(owner, 580), slot)) return;
    static BOOL registered;
    WNDCLASSW wc = {0};
    win_terminal *t = calloc(1, sizeof(*t));
    if (!t) return;
    t->vault = vault; t->ui_font = base_font;
    t->cols = 80; t->rows = 24; t->cell_width = 9; t->cell_height = 18;
    int font_size = 13, scrollback = 10000;
    t->generation = ++next_generation;
    t->palette = hb_win_term_palette_find(NULL);
    hb_obj *settings = NULL;
    if (vault && hb_vault_settings(vault, &settings) == HB_OK && settings) {
        t->palette = hb_win_term_palette_find(hb_obj_get_str(settings, "theme"));
        int64_t size = hb_obj_get_int(settings, "font_size", 13);
        int64_t lines = hb_obj_get_int(settings, "scrollback", 10000);
        if (size >= 6 && size <= 48) font_size = (int)size;
        if (lines >= 0 && lines <= 1000000) scrollback = (int)lines;
    }
    hb_obj_free(settings);
    t->font = CreateFontW(-MulDiv(font_size, (int)GetDpiForWindow(owner), 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, FIXED_PITCH | FF_MODERN, L"Cascadia Mono");
    if (t->font) t->owns_font = TRUE;
    else if (base_font) t->font = base_font;
    else t->font = (HFONT)GetStockObject(SYSTEM_FIXED_FONT);
    t->style.base = t->font;
    if (ssh) {
        t->session = hb_session_new_ssh(ssh, t->rows, t->cols, scrollback);
        if (t->session) t->vt = hb_session_vt(t->session);
    } else {
        t->vt = hb_vt_new(t->rows, t->cols, scrollback);
        if (t->vt) hb_vt_set_output_fn(t->vt, terminal_send, t);
        hb_win_pty_opts opts = { NULL, NULL, (SHORT)t->cols, (SHORT)t->rows };
        if (t->vt && FAILED(hb_win_pty_spawn(&opts, &t->pty))) {
            hb_vt_free(t->vt); t->vt = NULL;
        }
    }
    if (!t->vt) {
        hb_win_terminal_style_free(&t->style);
        if (t->owns_font) DeleteObject(t->font);
        free(t);
        MessageBoxW(owner, L"Could not create the terminal session.", L"Harbor", MB_OK | MB_ICONERROR);
        return;
    }
    if (!registered) {
        wc.lpfnWndProc = terminal_proc; wc.hInstance = GetModuleHandleW(NULL);
        wc.hCursor = LoadCursorW(NULL, IDC_IBEAM); wc.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH);
        wc.lpszClassName = L"HarborWin32Terminal";
        registered = RegisterClassW(&wc) != 0 || GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
    }
    if (!registered) {
        if (t->session) hb_session_free(t->session);
        else { hb_win_pty_close(t->pty, 500, NULL); hb_vt_free(t->vt); }
        hb_win_terminal_style_free(&t->style);
        if (t->owns_font) DeleteObject(t->font);
        free(t); return;
    }
    HWND workspace = GetDlgItem(owner, 580);
    if (!workspace) {
        if (t->session) hb_session_free(t->session);
        else { hb_win_pty_close(t->pty, 500, NULL); hb_vt_free(t->vt); }
        hb_win_terminal_style_free(&t->style);
        if (t->owns_font) DeleteObject(t->font);
        free(t); return;
    }
    HWND hwnd = CreateWindowExW(0, L"HarborWin32Terminal", L"Harbor — Local",
        WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN, 0, 42, 980, 640,
        workspace, NULL, GetModuleHandleW(NULL), t);
    if (!hwnd) {
        if (t->session) hb_session_free(t->session);
        else { hb_win_pty_close(t->pty, 500, NULL); hb_vt_free(t->vt); }
        hb_win_terminal_style_free(&t->style);
        if (t->owns_font) DeleteObject(t->font);
        free(t); return;
    }
    if (!(copy ? hb_win_workspace_copy_attach(copy, hwnd) : hb_win_workspace_attach(workspace, hwnd, slot))) { DestroyWindow(hwnd); return; }
    SendMessageW(owner, WM_COMMAND, 101, 0); /* reveal Sessions */
    if (t->session) {
        t->source = hb_obj_copy(source);
        hb_win_recovery_bind(t->recovery, ssh);
        terminal_log_start(t, ssh);
        terminal_status(t, L"SSH connecting");
        SetTimer(hwnd, 1, 30, NULL);
        SetFocus(hwnd);
        return;
    }
    if (DuplicateHandle(GetCurrentProcess(), hb_win_pty_output(t->pty),
                        GetCurrentProcess(), &t->output, 0, FALSE,
                        DUPLICATE_SAME_ACCESS))
        t->reader = CreateThread(NULL, 0, terminal_reader, t, 0, NULL);
    if (!t->reader) {
        MessageBoxW(hwnd, L"Could not start terminal output reader.", L"Harbor", MB_OK | MB_ICONERROR);
        SendMessageW(hwnd, WM_CLOSE, 0, 0);
        return;
    }
    SetTimer(hwnd, 1, 30, NULL);
    SetFocus(hwnd);
}


void hb_win_local_open(HWND owner, HFONT font, hb_vault *vault)
{
    terminal_open(owner, font, vault, NULL, NULL, NULL, NULL);
}

void hb_win_ssh_open(HWND owner, HFONT font, hb_vault *vault, const hb_ssh_opts *opts, const hb_obj *source)
{
    terminal_open(owner, font, vault, opts, source, NULL, NULL);
}


BOOL hb_win_terminal_can_duplicate(HWND hwnd)
{
    win_terminal *t=terminal_state(hwnd);
    return t && !t->prompting && (!t->session || (t->source && (t->connected || t->ended)));
}
void hb_win_terminal_duplicate(const hb_win_tab_source *source)
{
    if(!hb_win_workspace_copy_valid(source)) return;
    win_terminal *t=terminal_state(source->terminal);
    HWND owner=GetAncestor(source->workspace,GA_ROOT);
    hb_win_app *app=(hb_win_app *)GetWindowLongPtrW(owner,GWLP_USERDATA);
    if(!app) return;
    if(t->source) {
        hb_obj *host=hb_obj_copy(t->source);
        if(host) hb_win_host_duplicate(app,host,source);
    } else terminal_open(owner,app->ui_font,app->store.vault,NULL,NULL,NULL,source);
}
void hb_win_ssh_copy(hb_win_app *app,const hb_ssh_opts *opts,const hb_obj *host,
                    const hb_win_tab_source *source)
{
    terminal_open(app->hwnd,app->ui_font,app->store.vault,opts,host,NULL,source);
}

BOOL hb_win_terminal_can_reconnect(HWND hwnd)
{
    win_terminal *t = terminal_state(hwnd);
    return t && t->source && t->ended && !t->prompting;
}

BOOL hb_win_ssh_restart(HWND hwnd, const hb_ssh_opts *opts, const hb_obj *source)
{
    win_terminal *t = terminal_state(hwnd);
    if (!t || !t->ended || !t->source) return FALSE;
    hb_obj *copy = hb_obj_copy(source);
    if (!copy) return FALSE;
    hb_vt *vt = t->session ? hb_session_steal_vt(t->session) : t->vt;
    if (!vt) { hb_obj_free(copy); return FALSE; }
    KillTimer(hwnd, 1);
    if (t->session) hb_session_free(t->session);
    t->session = NULL;
    const char note[] = "\r\n[Harbor: reconnected SSH starts a new shell; local history is retained.]\r\n";
    hb_vt_feed(vt, note, sizeof(note) - 1);
    hb_win_recovery_bind(t->recovery, opts);
    t->generation = ++next_generation;
    hb_ssh_opts retry = *opts; retry.reuse_vt = vt;
    t->session = hb_session_new_ssh(&retry, t->rows, t->cols, 0);
    if (!t->session) {
        hb_obj_free(copy);
        MessageBoxW(hwnd, L"Could not restart SSH. History has been retained; retry when ready.",
            L"Reconnect", MB_OK | MB_ICONERROR);
        return FALSE;
    }
    hb_obj_free(t->source); t->source = copy;
    t->connected = FALSE; t->ever_connected = FALSE; t->ended = FALSE;
    terminal_cursor_reset(t);
    terminal_log_start(t, opts);
    terminal_status(t, L"SSH reconnecting");
    SetTimer(hwnd, 1, 30, NULL);
    InvalidateRect(hwnd, NULL, FALSE);
    return TRUE;
}

BOOL hb_win_terminal_matches_host(HWND hwnd, const char *id)
{
    win_terminal *t = terminal_state(hwnd);
    return t && t->source && id && !strcmp(hb_obj_id(t->source), id);
}


/* ConPTY cannot report POSIX ECHO/foreground state. Never infer IDLE; detect
 * recognizable secret prompts and require confirmation for every other input. */
static BOOL local_secret_prompt(hb_vt *vt)
{
    int row, col;
    hb_vt_cursor(vt,&row,&col,NULL,NULL,NULL);
    char *text=hb_vt_get_text(vt,row,0,row,col,true);
    if (!text) return TRUE;
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text,-1,NULL,0);
    wchar_t *wide=n>0?malloc((size_t)n*sizeof(*wide)):NULL;
    BOOL sensitive=TRUE;
    if (wide && MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text,-1,wide,n)) {
        CharLowerBuffW(wide,(DWORD)(n-1));
        size_t end=wcslen(wide);
        while(end && (wide[end-1]==L' ' || wide[end-1]==L'\t')) --end;
        sensitive=FALSE;
        if(end && (wide[end-1]==L':' || wide[end-1]==0xff1a)) {
            const wchar_t *words[]={L"pass",L"pin",L"token",L"otp",L"verification code",
                                    L"\x5bc6\x7801",L"\x53e3\x4ee4"};
            for(size_t i=0;i<sizeof(words)/sizeof(words[0]);++i)
                if(wcsstr(wide,words[i])) sensitive=TRUE;
        }
    }
    free(wide); free(text);
    return sensitive;
}

BOOL hb_win_terminal_in_scope(HWND hwnd, const char *scope)
{
    hb_win_input_target target;
    if (!hb_win_terminal_capture(hwnd, &target)) return FALSE;
    if (!scope || !*scope || !strcmp(scope, "global")) return TRUE;
    win_terminal *t = (win_terminal *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (!t->source) return FALSE;
    if (!strncmp(scope, "host:", 5)) return !strcmp(scope + 5, hb_obj_id(t->source));
    if (!strncmp(scope, "group:", 6)) {
        const char *group = hb_obj_get_str(t->source, "group");
        return group && *group && !strcmp(scope + 6, group);
    }
    return FALSE;
}

BOOL hb_win_terminal_capture(HWND hwnd,hb_win_input_target *target)
{
    wchar_t cls[64];
    if (!target || !IsWindow(hwnd) || !GetClassNameW(hwnd,cls,64) ||
        wcscmp(cls,L"HarborWin32Terminal")) return FALSE;
    win_terminal *t=(win_terminal *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if (!t || t->ended || t->prompting || !t->vt) return FALSE;
    hb_input_snapshot input;
    if (t->source) {
        if (!t->connected || !t->session) return FALSE;
        input=hb_session_input_state(t->session);
        if (input.state==HB_INPUT_SENSITIVE || input.state==HB_INPUT_CONNECTING ||
            input.state==HB_INPUT_ENDED) return FALSE;
    } else {
        if (!t->pty || hb_win_pty_exited(t->pty) ||
            InterlockedCompareExchange(&t->pending_output,0,0) ||
            InterlockedCompareExchange(&t->output_lost,0,0)) return FALSE;
        uint64_t revision=(uint64_t)InterlockedCompareExchange64(&t->input_revision,0,0);
        if (local_secret_prompt(t->vt) ||
            revision!=(uint64_t)InterlockedCompareExchange64(&t->input_revision,0,0) ||
            InterlockedCompareExchange(&t->pending_output,0,0)) return FALSE;
        input=(hb_input_snapshot){HB_INPUT_UNKNOWN,revision};
    }
    *target=(hb_win_input_target){hwnd,t->generation,input};
    return TRUE;
}

BOOL hb_win_terminal_deliver(const hb_win_input_target *target,const char *body,BOOL run)
{
    hb_win_input_target live;
    if (!target || !body || !hb_win_terminal_capture(target->terminal,&live) ||
        live.generation!=target->generation || live.input.revision!=target->input.revision ||
        live.input.state!=target->input.state) return FALSE;
    win_terminal *t=(win_terminal *)GetWindowLongPtrW(target->terminal,GWLP_USERDATA);
    size_t capacity = strlen(body) + 1;
    char *normalized=_strdup(body);
    if (!normalized) return FALSE;
    char *out=normalized;
    for(const char *in=body;*in;++in) {
        if(*in=='\r' && in[1]=='\n') ++in;
        *out++=*in=='\n'?'\r':*in;
    }
    *out=0;
    hb_input_event events[2]={{.kind=HB_INPUT_EVENT_PASTE,.bytes=normalized,.len=strlen(normalized)},
                              {.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_ENTER}};
    BOOL ok=FALSE;
    if(t->session) {
        ok=hb_session_write_events_guarded(t->session,target->input,events,run?2:1);
    } else {
        char *bytes=NULL; size_t length=0;
        if(hb_vt_encode_input(t->vt,events,run?2:1,&bytes,&length)) {
            /* Encoding does not pump messages. The reader can still observe
             * output, so compare again immediately before writing. */
            if(hb_win_terminal_capture(target->terminal,&live) &&
               live.input.revision==target->input.revision &&
               (uint64_t)InterlockedCompareExchange64(&t->input_revision,
                   (LONG64)(target->input.revision + 1),
                   (LONG64)target->input.revision)==target->input.revision) {
                ++t->broadcast_revision;
                DWORD written=0;
                ok=SUCCEEDED(hb_win_pty_write(t->pty,bytes,(DWORD)length,&written)) &&
                    written==length;
            }
            hb_secret_free(bytes);
        }
    }
    SecureZeroMemory(normalized,capacity); free(normalized);
    if(ok) terminal_cursor_reset(t);
    return ok;
}

void hb_win_local_open_at(hb_win_app *app, const hb_win_slot *slot)
{
    terminal_open(app->hwnd, app->ui_font, app->store.vault, NULL, NULL, slot, NULL);
}
void hb_win_ssh_open_at(hb_win_app *app, const hb_ssh_opts *opts, const hb_obj *source, const hb_win_slot *slot)
{
    terminal_open(app->hwnd, app->ui_font, app->store.vault, opts, source, slot, NULL);
}
BOOL hb_win_terminal_is_terminal(HWND hwnd)
{
    return terminal_state(hwnd) != NULL;
}


/* Continuous broadcast authorizes the observed input context, rather than
 * each normal local echo byte. Snippet/dialog approvals still use the stricter
 * input_revision, which changes on every output read. ConPTY has no reliable
 * foreground-process signal: its ordinary state remains explicitly UNKNOWN. */
static hb_input_snapshot local_broadcast_state(win_terminal *t)
{
    hb_input_state state = t->ended || !t->pty || hb_win_pty_exited(t->pty) ? HB_INPUT_ENDED
        : local_secret_prompt(t->vt) ? HB_INPUT_SENSITIVE
        : hb_vt_altscreen(t->vt) ? HB_INPUT_BUSY : HB_INPUT_UNKNOWN;
    if (state != t->broadcast_state) {
        t->broadcast_state = state; ++t->broadcast_revision;
    }
    return (hb_input_snapshot){state, t->broadcast_revision};
}
BOOL hb_win_terminal_live(HWND hwnd)
{
    win_terminal *t = terminal_state(hwnd);
    if (!t || t->ended) return FALSE;
    return t->session ? hb_session_alive(t->session) : t->pty && !hb_win_pty_exited(t->pty);
}
uint64_t hb_win_terminal_generation(HWND hwnd)
{
    win_terminal *t=terminal_state(hwnd);
    return t?t->generation:0;
}
BOOL hb_win_terminal_broadcast_capture(HWND hwnd, hb_win_input_target *target)
{
    win_terminal *t = terminal_state(hwnd);
    if (!target || !t || t->prompting || t->ended || !t->vt) return FALSE;
    hb_input_snapshot context;
    if (t->source) {
        if (!t->connected || !t->session) return FALSE;
        context = hb_session_input_state(t->session);
    } else {
        if (InterlockedCompareExchange(&t->output_lost, 0, 0)) return FALSE;
        context = local_broadcast_state(t);
    }
    if (context.state != HB_INPUT_IDLE && context.state != HB_INPUT_BUSY &&
        context.state != HB_INPUT_UNKNOWN) return FALSE;
    *target = (hb_win_input_target){hwnd, t->generation, context};
    return TRUE;
}
BOOL hb_win_terminal_broadcast_write(hb_win_input_target *target, const hb_input_event *event)
{
    hb_win_input_target live;
    if (!target || !event || !hb_win_terminal_broadcast_capture(target->terminal, &live) ||
        live.generation != target->generation || live.input.state != target->input.state ||
        live.input.revision != target->input.revision) return FALSE;
    win_terminal *t = terminal_state(target->terminal);
    BOOL ok = FALSE;
    if (t->session) {
        ok = hb_session_write_events_guarded(t->session, target->input, event, 1);
    } else {
        hb_win_input_target ready;
        if (!hb_win_terminal_capture(target->terminal, &ready)) return FALSE;
        char *bytes = NULL; size_t length = 0;
        if (!hb_vt_encode_input(t->vt, event, 1, &bytes, &length)) return FALSE;
        if (!InterlockedCompareExchange(&t->pending_output, 0, 0) &&
            !InterlockedCompareExchange(&t->output_lost, 0, 0) &&
            (uint64_t)InterlockedCompareExchange64(&t->input_revision,
                (LONG64)(ready.input.revision + 1), (LONG64)ready.input.revision) == ready.input.revision) {
            DWORD written = 0;
            ++t->broadcast_revision;
            ok = SUCCEEDED(hb_win_pty_write(t->pty, bytes, (DWORD)length, &written)) && written == length;
        }
        hb_secret_free(bytes);
    }
    if (ok) {
        /* Advance only by this write, never adopt a newly observed context:
         * intervening output/state changes must invalidate the authorization. */
        ++target->input.revision;
        t->history_offset = 0;
        terminal_cursor_reset(t);
    }
    return ok;
}
