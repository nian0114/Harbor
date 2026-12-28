#include "hb_win_recovery.h"
#include <harbor/offline_input.h>
#include <stdlib.h>
#include <wchar.h>

struct hb_win_recovery {
    HWND terminal, status, send, discard, pause;
    hb_offline_input *input;
    char *identity;
    BOOL connected, previously_connected, offline, limit_reported;
    unsigned failures, actions;
    ULONGLONG retry_at;
};

hb_win_recovery *hb_win_recovery_new(HWND terminal, HFONT ui_font)
{
    hb_win_recovery *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->terminal = terminal;
    r->input = hb_offline_input_new();
    if (!r->input) { free(r); return NULL; }
    HINSTANCE instance = GetModuleHandleW(NULL);
    r->status = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE | SS_LEFT | SS_ENDELLIPSIS | SS_NOPREFIX,
        0, 0, 200, 32, terminal, (HMENU)620, instance, NULL);
    r->send = CreateWindowExW(0, L"BUTTON", L"Send buffered…", WS_CHILD | WS_TABSTOP | BS_OWNERDRAW,
        0, 0, 124, 28, terminal, (HMENU)621, instance, NULL);
    r->discard = CreateWindowExW(0, L"BUTTON", L"Discard", WS_CHILD | WS_TABSTOP | BS_OWNERDRAW,
        0, 0, 76, 28, terminal, (HMENU)622, instance, NULL);
    r->pause = CreateWindowExW(0, L"BUTTON", L"Stop retry", WS_CHILD | WS_TABSTOP | BS_OWNERDRAW,
        0, 0, 84, 28, terminal, (HMENU)623, instance, NULL);
    HWND controls[] = {r->status, r->send, r->discard, r->pause};
    for (size_t i = 0; i < sizeof(controls)/sizeof(*controls); ++i)
        SendMessageW(controls[i], WM_SETFONT, (WPARAM)(ui_font ? ui_font : GetStockObject(DEFAULT_GUI_FONT)), TRUE);
    return r;
}

void hb_win_recovery_free(hb_win_recovery *r)
{
    if (!r) return;
    hb_offline_input_free(r->input);
    free(r->identity); free(r);
}

void hb_win_recovery_bind(hb_win_recovery *r, const hb_ssh_opts *opts)
{
    if (!r) return;
    char *identity = hb_ssh_input_identity(opts);
    hb_offline_input_bind(r->input, identity); /* route changes clear all queued input */
    free(r->identity); r->identity = identity;
    r->connected = FALSE;
}

void hb_win_recovery_connected(hb_win_recovery *r)
{
    if (!r) return;
    r->connected = r->previously_connected = TRUE;
    r->offline = FALSE; r->retry_at = 0; r->failures = 0;
}

void hb_win_recovery_ended(hb_win_recovery *r)
{
    if (r) r->connected = FALSE;
}

void hb_win_recovery_error(hb_win_recovery *r, int code)
{
    if (!r) return;
    r->connected = FALSE;
    BOOL network = code == HB_SSH_ERR_DISCONNECTED || code == HB_SSH_ERR_RESOLVE ||
        code == HB_SSH_ERR_REFUSED || code == HB_SSH_ERR_UNREACHABLE ||
        code == HB_SSH_ERR_TIMEOUT;
    r->retry_at = 0;
    if (network && r->previously_connected) {
        r->offline = TRUE;
        unsigned delay = r->failures < 5 ? 1u << r->failures : 30;
        if (r->failures < 6) ++r->failures;
        r->retry_at = GetTickCount64() + delay * 1000u;
    }
}

BOOL hb_win_recovery_due(hb_win_recovery *r)
{
    if (!r || !r->retry_at || GetTickCount64() < r->retry_at) return FALSE;
    r->retry_at = 0;
    return TRUE;
}

void hb_win_recovery_pause(hb_win_recovery *r)
{
    if (r) r->retry_at = 0;
}

BOOL hb_win_recovery_input(hb_win_recovery *r, const hb_input_event *event)
{
    if (!r || r->connected || !r->offline) return FALSE;
    if (!hb_offline_input_append_event(r->input, event) && !r->limit_reported) {
        r->limit_reported = TRUE;
        MessageBeep(MB_ICONWARNING);
    }
    return TRUE;
}

void hb_win_recovery_update(hb_win_recovery *r, hb_session *session)
{
    if (!r) return;
    size_t bytes = hb_offline_input_size(r->input);
    if (!bytes && !hb_offline_input_full(r->input)) r->limit_reported = FALSE;
    wchar_t status[256];
    if (r->retry_at) {
        ULONGLONG now = GetTickCount64();
        unsigned seconds = r->retry_at > now ? (unsigned)((r->retry_at-now+999)/1000) : 0;
        swprintf_s(status, 256, L"Disconnected · retry in %us · %zu/16384 buffered", seconds, bytes);
    } else if (hb_offline_input_full(r->input)) {
        swprintf_s(status, 256, L"Buffer full · %zu/16384 · further input rejected", bytes);
    } else if (bytes) {
        swprintf_s(status, 256, L"%zu/16384 buffered · confirm sending to the new shell", bytes);
    } else {
        swprintf_s(status, 256, r->connected
            ? L"Connected · standard SSH starts a new shell on reconnect"
            : r->offline ? L"Disconnected · input stays in memory until confirmed"
                         : r->previously_connected ? L"SSH exited · reconnect opens a new shell"
                         : L"SSH · terminal history stays on this device");
    }
    SetWindowTextW(r->status, status);
    EnableWindow(r->send, bytes && r->connected && session && hb_session_alive(session));
    EnableWindow(r->discard, bytes != 0 || hb_offline_input_full(r->input));
    EnableWindow(r->pause, r->retry_at != 0);
    unsigned actions = (bytes ? 1u : 0u) |
        (bytes || hb_offline_input_full(r->input) ? 2u : 0u) |
        (r->retry_at ? 4u : 0u);
    if (actions != r->actions) {
        r->actions = actions;
        /* The terminal owns its visible grid. Recompute rows when the action
         * strip changes height; never leave controls over terminal cells. */
        PostMessageW(r->terminal, WM_SIZE, 0, 0);
    }
}

int hb_win_recovery_layout(hb_win_recovery *r, int width, int height)
{
    if (!r) return 0;
    HWND buttons[] = {r->send, r->discard, r->pause};
    const int natural[] = {124, 76, 84};
    int total = 0, count = 0;
    for (int i = 0; i < 3; ++i) if (r->actions & (1u << i)) {
        total += natural[i]; ++count;
    }
    if (count) total += 4 * (count - 1);
    BOOL stacked = count && width < total + 260;
    int reserved = stacked ? 66 : 36;
    int y = height > reserved ? height - reserved : 0;
    int label_width = width - 12 - (stacked || !count ? 0 : total + 8);
    if (label_width < 1) label_width = 1;
    MoveWindow(r->status, 6, y + (stacked ? 3 : 9), label_width, 22, TRUE);
    int available = width > 12 ? width - 12 : 0;
    BOOL compress = total > available;
    if (compress) total = available;
    int x = width - 6 - total;
    if (x < 0) x = 0;
    int remaining = total, left = count;
    for (int i = 0; i < 3; ++i) {
        BOOL visible = (r->actions & (1u << i)) != 0;
        if (visible) {
            int button_width = natural[i];
            int budget = left > 0 ? (remaining - 4 * (left - 1)) / left : 0;
            if (compress && button_width > budget) button_width = budget;
            if (left == 1) button_width = remaining;
            if (button_width < 0) button_width = 0;
            MoveWindow(buttons[i], x, y + (stacked ? 30 : 4), button_width, 28, TRUE);
            x += button_width + 4; remaining -= button_width + 4; --left;
        }
        ShowWindow(buttons[i], visible ? SW_SHOWNA : SW_HIDE);
    }
    return reserved;
}

BOOL hb_win_recovery_command(hb_win_recovery *r, int id, hb_session *session)
{
    if (!r || id < 621 || id > 623) return FALSE;
    if (id == 623) hb_win_recovery_pause(r);
    if (id == 622) hb_offline_input_clear(r->input);
    if (id == 621 && r->connected && session && hb_offline_input_size(r->input)) {
        uint64_t revision = hb_offline_input_revision(r->input);
        hb_input_snapshot snapshot = hb_session_input_state(session);
        HWND root = GetAncestor(r->terminal, GA_ROOT);
        BOOL enabled = IsWindowEnabled(root);
        if (enabled) EnableWindow(root, FALSE);
        int choice = MessageBoxW(r->terminal,
            L"Send the buffered input to this tab's new shell?\n\n"
            L"The previous remote process has not been restored. Input may run commands "
            L"or enter data into the current program. Choose No to keep it buffered, "
            L"or use Discard to erase it.",
            L"Send buffered input", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
        if (choice == IDYES && !hb_offline_input_replay(r->input, r->identity, revision, session, snapshot))
            MessageBoxW(r->terminal,
                L"The session or input context changed, or currently requests a secret. "
                L"Nothing was queued; the buffer is retained. Review the terminal and try again.",
                L"Input was not sent", MB_OK | MB_ICONINFORMATION);
        if (enabled) EnableWindow(root, TRUE);
    }
    hb_win_recovery_update(r, session);
    return TRUE;
}
