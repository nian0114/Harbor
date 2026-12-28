/* Interactive Windows test: real encrypted Vault, variable dialogs and preview;
 * terminal acceptance is a deterministic stand-in for the transport boundary.
 * Real ConPTY delivery is exercised by test-windows-snippets.ps1. */
#include "hb_win.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

static int failures, errors, sent, pages, variables, previews;
static HWND first, second, active, delivered;
static uint64_t generation, revision;
static BOOL available, allow_scope;
static char received[1024];
static BOOL received_run;
static hb_win_app app;
static hb_obj *record;
static ULONGLONG deadline;
enum scenario { ACCEPT, CANCEL_VARIABLE, CANCEL_PREVIEW, STALE, REPLACED,
                CLOSED, EDITED, DELETED, SWITCH_TAB, ACCEPT_PASTE, LITERAL };
static enum scenario scenario;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); ++failures; } } while (0)

static int WINAPI fixture_message(HWND owner, LPCWSTR text, LPCWSTR title, UINT flags)
{
    (void)owner; (void)text; (void)title; (void)flags;
    ++errors; return IDOK;
}
#define MessageBoxW fixture_message
#include "../src/snippet.c"
#undef MessageBoxW

HWND hb_win_workspace_active(HWND workspace) { (void)workspace; return active; }
BOOL hb_win_terminal_capture(HWND hwnd, hb_win_input_target *target)
{
    if (!available || hwnd != first) return FALSE;
    *target = (hb_win_input_target){hwnd, generation, {HB_INPUT_UNKNOWN, revision}};
    return TRUE;
}
BOOL hb_win_terminal_in_scope(HWND hwnd, const char *scope)
{
    (void)hwnd; (void)scope; return allow_scope;
}
BOOL hb_win_terminal_deliver(const hb_win_input_target *target, const char *text, BOOL run)
{
    hb_win_input_target live;
    if (!hb_win_terminal_capture(target->terminal, &live) ||
        live.generation != target->generation || live.input.revision != target->input.revision)
        return FALSE;
    ++revision; ++sent;
    delivered = target->terminal;
    snprintf(received, sizeof(received), "%s", text); received_run = run;
    return TRUE;
}
BOOL hb_win_workspace_select(HWND workspace, HWND terminal)
{ (void)workspace; active = terminal; return TRUE; }
static LRESULT CALLBACK fixture_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_COMMAND && LOWORD(wp) == 101 && HIWORD(wp) == BN_CLICKED) {
        app.page = HB_WIN_SESSIONS;
        ++pages;
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

typedef struct { const wchar_t *title; HWND found; } dialog_search;
static BOOL CALLBACK find_dialog(HWND hwnd, LPARAM data)
{
    dialog_search *search = (dialog_search *)data;
    wchar_t title[64], cls[64];
    GetClassNameW(hwnd, cls, 64);
    GetWindowTextW(hwnd, title, 64);
    if (!wcscmp(cls, L"#32770") && !wcscmp(title, search->title)) {
        search->found = hwnd; return FALSE;
    }
    return TRUE;
}
static HWND own_dialog(const wchar_t *title)
{
    dialog_search search = {title, NULL};
    EnumThreadWindows(GetCurrentThreadId(), find_dialog, (LPARAM)&search);
    return search.found;
}

static void CALLBACK drive(HWND hwnd, UINT msg, UINT_PTR timer, DWORD tick)
{
    (void)hwnd; (void)msg; (void)timer; (void)tick;
    HWND variable = own_dialog(L"Snippet variable");
    HWND preview = own_dialog(L"Send snippet");
    HWND dialog = variable ? variable : preview;
    if (GetTickCount64() > deadline) {
        CHECK(FALSE);
        if (dialog) SendMessageW(dialog, WM_CLOSE, 0, 0);
        return;
    }
    if (variable && GetDlgItem(variable, IDOK)) {
        wchar_t value[128];
        GetDlgItemTextW(variable, 1001, value, 128);
        CHECK(!wcscmp(value, variables == 0 ? L"/tmp/default" : L"old"));
        CHECK(!(GetWindowLongPtrW(GetDlgItem(variable, 1001), GWL_STYLE) & ES_PASSWORD));
        ++variables;
        if (scenario == CANCEL_VARIABLE) { SendMessageW(variable, WM_CLOSE, 0, 0); return; }
        SetDlgItemTextW(variable, 1001, variables == 1 ? L"path-\x4e2d" : L"");
        SendMessageW(variable, WM_COMMAND, IDOK, 0);
    } else if (preview && GetDlgItem(preview, IDOK)) {
        wchar_t value[256], label[64];
        GetDlgItemTextW(preview, 1002, value, 256);
        CHECK(!wcscmp(value, scenario == LITERAL ? L"echo literal" : L"echo path-\x4e2d [] path-\x4e2d"));
        GetDlgItemTextW(preview, IDOK, label, 64);
        CHECK(!wcscmp(label, hb_obj_get_bool(record, "run", false) ? L"Paste and run" : L"Paste"));
        CHECK(LOWORD(SendMessageW(preview, DM_GETDEFID, 0, 0)) == IDCANCEL);
        ++previews;
        if (scenario == STALE) ++revision;
        if (scenario == REPLACED) ++generation;
        if (scenario == CLOSED) available = FALSE;
        if (scenario == SWITCH_TAB) active = second;
        if (scenario == EDITED) {
            hb_obj_set_str(record, "body", "different command");
            CHECK(hb_vault_put(app.store.vault, record) == HB_OK);
        }
        if (scenario == DELETED) CHECK(hb_vault_delete(app.store.vault, hb_obj_id(record)) == HB_OK);
        SendMessageW(preview, WM_COMMAND, scenario == CANCEL_PREVIEW ? IDCANCEL : IDOK, 0);
    }
}

int main(void)
{
    const char *directory = getenv("HARBOR_DATA_DIR");
    if (!directory || hb_core_init() != HB_OK) return 1;
    char path[4096];
    snprintf(path, sizeof(path), "%s/snippets.db", directory);
    const uint8_t dek[32] = {19};
    if (hb_vault_open(path, dek, &app.store.vault) != HB_OK) return 1;
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = fixture_proc; wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"HarborSnippetFixture";
    if (!RegisterClassW(&wc)) return 1;
    app.hwnd = CreateWindowExW(0, wc.lpszClassName, L"Snippet fixture", WS_OVERLAPPEDWINDOW,
        0, 0, 640, 480, NULL, NULL, GetModuleHandleW(NULL), NULL);
    first = CreateWindowExW(0, L"STATIC", L"Original terminal", WS_CHILD,
        0, 0, 20, 20, app.hwnd, NULL, GetModuleHandleW(NULL), NULL);
    second = CreateWindowExW(0, L"STATIC", L"Other terminal", WS_CHILD,
        0, 0, 20, 20, app.hwnd, NULL, GetModuleHandleW(NULL), NULL);
    CHECK(app.hwnd && first && second);
    app.ui_font = (HFONT)GetStockObject(DEFAULT_GUI_FONT);
    ShowWindow(app.hwnd, SW_SHOW);
    for (scenario = ACCEPT; scenario <= LITERAL; ++scenario) {
        sent = errors = variables = previews = pages = 0;
        available = allow_scope = TRUE; active = first;
        app.page = HB_WIN_SNIPPETS;
        generation = 1; revision = 1; delivered = NULL;
        record = hb_obj_new("snippet");
        hb_obj_set_str(record, "body", scenario == LITERAL ? "echo literal" : "echo {{path=/tmp/default}} [{{empty=old}}] {{path}}");
        hb_obj_set_bool(record, "run", scenario % 2 == 0);
        CHECK(hb_vault_put(app.store.vault, record) == HB_OK);
        deadline = GetTickCount64() + 5000;
        UINT_PTR timer = SetTimer(app.hwnd, 42, 20, drive);
        CHECK(timer != 0);
        hb_win_snippet_send(&app, hb_obj_id(record));
        KillTimer(app.hwnd, timer);
        BOOL accepted = scenario == ACCEPT || scenario == SWITCH_TAB || scenario == ACCEPT_PASTE || scenario == LITERAL;
        CHECK(sent == (accepted ? 1 : 0));
        CHECK(pages == sent);
        CHECK(app.page == (accepted ? HB_WIN_SESSIONS : HB_WIN_SNIPPETS));
        CHECK(variables == (scenario == LITERAL ? 0 : scenario == CANCEL_VARIABLE ? 1 : 2));
        CHECK(previews == (scenario == CANCEL_VARIABLE ? 0 : 1));
        CHECK(errors == (scenario >= STALE && scenario <= DELETED ? 1 : 0));
        if (accepted) {
            CHECK(delivered == first && active == first);
            CHECK(!strcmp(received, scenario == LITERAL ? "echo literal" : "echo path-\xe4\xb8\xad [] path-\xe4\xb8\xad"));
            CHECK(received_run == hb_obj_get_bool(record, "run", false));
        }
        hb_obj_free(record);
    }
    /* No dialogs or writes for unavailable targets, wrong scope or wrong type. */
    record = hb_obj_new("snippet");
    hb_obj_set_str(record, "body", "echo plain");
    CHECK(hb_vault_put(app.store.vault, record) == HB_OK);
    errors = sent = 0; active = first; available = FALSE;
    hb_win_snippet_send(&app, hb_obj_id(record));
    CHECK(errors == 1 && sent == 0);
    available = TRUE; allow_scope = FALSE;
    hb_win_snippet_send(&app, hb_obj_id(record));
    CHECK(errors == 2 && sent == 0);
    hb_obj_free(record);
    record = hb_obj_new("host");
    CHECK(hb_vault_put(app.store.vault, record) == HB_OK);
    hb_win_snippet_send(&app, hb_obj_id(record));
    CHECK(errors == 3 && sent == 0);
    hb_obj_free(record);
    DestroyWindow(app.hwnd);
    hb_vault_close(app.store.vault);
    printf("Snippet dialogs and original-target delivery: %d failures\n", failures);
    return failures ? 1 : 0;
}
