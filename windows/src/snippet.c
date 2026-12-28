#include "hb_win.h"
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

typedef struct {
    HFONT font;
    wchar_t target[512];
    wchar_t *text;
    BOOL run;
    hb_input_state state;
} snippet_preview;

static INT_PTR CALLBACK preview_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_INITDIALOG) {
        snippet_preview *p = (snippet_preview *)lp;
        RECT r; GetClientRect(hwnd, &r);
        HINSTANCE instance = GetModuleHandleW(NULL);
        SetWindowTextW(hwnd, L"Send snippet");
        CreateWindowExW(0, L"STATIC", p->target, WS_CHILD | WS_VISIBLE | SS_NOPREFIX,
            18, 16, r.right - 36, 40, hwnd, (HMENU)1001, instance, NULL);
        const wchar_t *notice = p->state == HB_INPUT_IDLE
            ? L"Review the command before sending. Embedded newlines may execute commands even without an appended Enter."
            : L"The terminal may be running a program. Verify the target before sending. Embedded newlines may execute commands.";
        CreateWindowExW(0, L"STATIC", notice, WS_CHILD | WS_VISIBLE,
            18, 60, r.right - 36, 48, hwnd, NULL, instance, NULL);
        HWND preview = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_MULTILINE | ES_READONLY |
            ES_AUTOVSCROLL | WS_VSCROLL, 18, 116, r.right - 36, r.bottom - 184,
            hwnd, (HMENU)1002, instance, NULL);
        SendMessageW(preview, EM_SETLIMITTEXT, 0x7ffffffe, 0);
        SetWindowTextW(preview, p->text);
        HWND cancel = CreateWindowExW(0, L"BUTTON", L"Cancel",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON,
            r.right - 270, r.bottom - 48, 90, 30, hwnd, (HMENU)IDCANCEL, instance, NULL);
        CreateWindowExW(0, L"BUTTON", p->run ? L"Paste and run" : L"Paste",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP, r.right - 168, r.bottom - 48,
            150, 30, hwnd, (HMENU)IDOK, instance, NULL);
        for (HWND child = GetWindow(hwnd, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT))
            SendMessageW(child, WM_SETFONT, (WPARAM)p->font, TRUE);
        SendMessageW(hwnd, DM_SETDEFID, IDCANCEL, 0);
        SetFocus(cancel);
        return FALSE;
    }
    if (msg == WM_COMMAND && (LOWORD(wp) == IDOK || LOWORD(wp) == IDCANCEL)) {
        /* Remove the expanded command from the native edit before teardown. */
        SetDlgItemTextW(hwnd, 1002, L"");
        EndDialog(hwnd, LOWORD(wp));
        return TRUE;
    }
    if (msg == WM_CLOSE) {
        SetDlgItemTextW(hwnd, 1002, L"");
        EndDialog(hwnd, IDCANCEL);
        return TRUE;
    }
    return FALSE;
}

static BOOL confirm(hb_win_app *a, const hb_win_input_target *target, const char *text, BOOL run)
{
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    if (!count) return FALSE;
    wchar_t *wide = calloc((size_t)count, sizeof(*wide));
    wchar_t *display = calloc((size_t)count * 2, sizeof(*display));
    if (!wide || !display) { free(wide); free(display); return FALSE; }
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, wide, count);
    /* Native edit controls need CRLF for the multiline preview only. */
    size_t pos = 0;
    for (int i = 0; wide[i]; ++i) {
        if (wide[i] == L'\n' && (!i || wide[i - 1] != L'\r')) display[pos++] = L'\r';
        display[pos++] = wide[i];
    }
    snippet_preview p = {.font = a->ui_font, .text = display, .run = run, .state = target->input.state};
    wchar_t title[450] = L"Terminal";
    GetWindowTextW(target->terminal, title, 450);
    swprintf_s(p.target, 512, L"Target: %ls", title);
    union { DWORD alignment; BYTE bytes[sizeof(DLGTEMPLATE) + 6]; } storage;
    memset(&storage, 0, sizeof(storage));
    DLGTEMPLATE *dialog = (DLGTEMPLATE *)storage.bytes;
    dialog->style = WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME | DS_CENTER;
    dialog->cx = 400; dialog->cy = 255;
    INT_PTR result = DialogBoxIndirectParamW(GetModuleHandleW(NULL), dialog, a->hwnd, preview_proc, (LPARAM)&p);
    SecureZeroMemory(wide, (size_t)count * sizeof(*wide));
    SecureZeroMemory(display, (size_t)count * 2 * sizeof(*display));
    free(wide); free(display);
    return result == IDOK;
}

static BOOL same_field(const hb_obj *a, const hb_obj *b, const char *field)
{
    const char *av = hb_obj_get_str(a, field), *bv = hb_obj_get_str(b, field);
    return !strcmp(av ? av : "", bv ? bv : "");
}

void hb_win_snippet_send(hb_win_app *a, const char *id)
{
    hb_obj *snippet = NULL, *live = NULL;
    char **names = NULL, **defaults = NULL, **values = NULL, *text = NULL;
    size_t count = 0;
    const wchar_t *error = NULL;
    hb_win_input_target target;
    if (!a || !id) return;
    /* Own the object before any modal loop can refresh the list and its IDs. */
    if (hb_vault_get(a->store.vault, id, &snippet) != HB_OK || !snippet ||
        hb_obj_tombstone(snippet) || strcmp(hb_obj_type(snippet), "snippet")) {
        error = L"This snippet no longer exists."; goto done;
    }
    if (!hb_win_terminal_capture(hb_win_workspace_active(a->workspace), &target)) {
        error = L"Open a connected terminal first. Snippets cannot be sent during authentication, at a detected secret prompt, or after exit.";
        goto done;
    }
    if (!hb_win_terminal_in_scope(target.terminal, hb_obj_get_str(snippet, "scope"))) {
        error = L"This snippet is restricted to another host or group."; goto done;
    }
    const char *body = hb_obj_get_str(snippet, "body");
    if (!body || !*body) { error = L"This snippet has no command."; goto done; }
    if (hb_snippet_vars_checked(body, &names, &defaults, &count) != HB_OK) {
        error = L"Could not read snippet variables. Nothing was sent."; goto done;
    }
    if (count) {
        values = calloc(count, sizeof(*values));
        if (!values) { error = L"Could not allocate snippet variables."; goto done; }
    }
    for (size_t i = 0; i < count; ++i) {
        wchar_t label[4097];
        if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, names[i], -1, label, 4097)) {
            error = L"A snippet variable name is too long or has invalid text."; goto done;
        }
        values[i] = hb_win_prompt_value(a->hwnd, L"Snippet variable", label, defaults[i]);
        if (!values[i]) goto done;
    }
    text = hb_snippet_render(body, (const char *const *)names, (const char *const *)values, count);
    if (!text) { error = L"Could not prepare the complete command. Nothing was sent."; goto done; }
    if (!*text) { error = L"The expanded snippet is empty. Nothing was sent."; goto done; }
    BOOL run = hb_obj_get_bool(snippet, "run", false);
    if (!confirm(a, &target, text, run)) goto done;
    if (hb_vault_get(a->store.vault, hb_obj_id(snippet), &live) != HB_OK || !live ||
        hb_obj_tombstone(live) || strcmp(hb_obj_type(live), "snippet") ||
        !same_field(snippet, live, "body") || !same_field(snippet, live, "scope") ||
        hb_obj_get_bool(live, "run", false) != (bool)run) {
        error = L"The snippet changed or was deleted while you were reviewing it. Nothing was sent.";
        goto done;
    }
    if (!hb_win_terminal_deliver(&target, text, run)) {
        error = L"The original terminal changed, stopped accepting input, or the write failed. Check the terminal before trying again.";
        goto done;
    }
    hb_win_workspace_select(a->workspace, target.terminal);
    SendMessageW(a->hwnd, WM_COMMAND, MAKEWPARAM(101, BN_CLICKED), 0);
    SetFocus(target.terminal);
done:
    if (text) { SecureZeroMemory(text, strlen(text)); free(text); }
    if (values) {
        for (size_t i = 0; i < count; ++i) hb_secret_free(values[i]);
        free(values);
    }
    hb_strfreev(names, count); hb_strfreev(defaults, count);
    hb_obj_free(live); hb_obj_free(snippet);
    if (error) MessageBoxW(a->hwnd, error, L"Send snippet", MB_OK | MB_ICONWARNING);
}
