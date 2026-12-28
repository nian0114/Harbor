#include "hb_win_form.h"
#include <stdio.h>
#include <wchar.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)
static int command, default_id;

static LRESULT CALLBACK form_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == DM_GETDEFID) return MAKELONG(default_id, DC_HASDEFID);
    if (msg == WM_COMMAND && HIWORD(wp) == BN_CLICKED) {
        command = LOWORD(wp);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static BOOL key(UINT code)
{
    MSG msg = {0};
    msg.hwnd = GetFocus(); msg.message = WM_KEYDOWN; msg.wParam = code;
    msg.lParam = 1;
    BOOL handled = hb_win_form_key(&msg);
    if (!handled) { TranslateMessage(&msg); DispatchMessageW(&msg); }
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        if (!hb_win_form_key(&msg)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
    }
    return handled;
}

static int check_form(const wchar_t *name, int save_id)
{
    HINSTANCE instance = GetModuleHandleW(NULL);
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = form_proc; wc.hInstance = instance; wc.lpszClassName = name;
    CHECK(RegisterClassW(&wc));
    default_id = save_id;
    HWND owner = CreateWindowExW(0, L"STATIC", L"Owner", WS_OVERLAPPEDWINDOW,
        0, 0, 400, 300, NULL, NULL, instance, NULL);
    CHECK(owner);
    HWND opener = CreateWindowExW(0, L"BUTTON", L"Open editor",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 10, 10, 120, 24, owner,
        (HMENU)200, instance, NULL);
    CHECK(opener);
    ShowWindow(owner, SW_SHOW); SetActiveWindow(owner); SetFocus(opener);
    HWND form = CreateWindowExW(0, name, L"Keyboard test", WS_OVERLAPPEDWINDOW,
        0, 0, 400, 300, owner, NULL, instance, NULL);
    CHECK(form);
    HWND first = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        10, 10, 200, 24, form, (HMENU)100, instance, NULL);
    HWND disabled = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_DISABLED,
        10, 40, 200, 24, form, (HMENU)101, instance, NULL);
    HWND body = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP |
        ES_MULTILINE | ES_WANTRETURN, 10, 70, 200, 80, form, (HMENU)102, instance, NULL);
    HWND cancel = CreateWindowExW(0, L"BUTTON", L"Cancel", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        10, 160, 90, 24, form, (HMENU)710, instance, NULL);
    HWND save = CreateWindowExW(0, L"BUTTON", L"Save", WS_CHILD | WS_VISIBLE | WS_TABSTOP |
        BS_DEFPUSHBUTTON, 120, 160, 90, 24, form, (HMENU)(INT_PTR)save_id, instance, NULL);
    CHECK(first && disabled && body && cancel && save);
    hb_win_form_begin(form);
    CHECK(!IsWindowEnabled(owner));
    ShowWindow(form, SW_SHOW); SetActiveWindow(form); SetFocus(first);
    CHECK(GetFocus() == first);
    command = 0;
    CHECK(key(VK_TAB)); CHECK(GetFocus() == body); CHECK(command == 0);
    key(VK_RETURN);
    wchar_t text[16]; GetWindowTextW(body, text, 16);
    CHECK(!wcscmp(text, L"\r\n")); CHECK(command == 0);
    BYTE saved_keys[256], shifted[256];
    CHECK(GetKeyboardState(saved_keys));
    memcpy(shifted, saved_keys, sizeof(shifted)); shifted[VK_SHIFT] |= 0x80;
    CHECK(SetKeyboardState(shifted));
    CHECK(key(VK_TAB)); CHECK(GetFocus() == first); CHECK(command == 0);
    CHECK(SetKeyboardState(saved_keys));
    CHECK(key(VK_TAB)); CHECK(GetFocus() == body);
    CHECK(key(VK_TAB)); CHECK(GetFocus() == cancel);
    CHECK(key(VK_RETURN)); CHECK(command == 710);
    SetFocus(first); command = 0;
    CHECK(key(VK_RETURN)); CHECK(command == save_id);
    command = 0;
    CHECK(key(VK_ESCAPE)); CHECK(command == IDCANCEL);
    hb_win_form_end(form);
    CHECK(IsWindowEnabled(owner)); CHECK(GetFocus() == opener);
    DestroyWindow(form);
    DestroyWindow(owner);
    CHECK(UnregisterClassW(name, instance));
    return 0;
}

int main(void)
{
    CHECK(check_form(L"HarborHostForm", 411) == 0);
    CHECK(check_form(L"HarborKeyForm", 611) == 0);
    CHECK(check_form(L"HarborSnippetForm", 711) == 0);
    CHECK(check_form(L"HarborForwardForm", IDOK) == 0);
    HWND unrelated = CreateWindowExW(0, L"STATIC", L"Terminal stand-in", WS_OVERLAPPED,
        0, 0, 100, 100, NULL, NULL, GetModuleHandleW(NULL), NULL);
    CHECK(unrelated);
    MSG msg = {0}; msg.hwnd = unrelated; msg.message = WM_KEYDOWN;
    const UINT keys[] = { VK_TAB, VK_RETURN, VK_ESCAPE };
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); ++i) {
        msg.wParam = keys[i]; CHECK(!hb_win_form_key(&msg));
    }
    DestroyWindow(unrelated);
    puts("Native editor keyboard navigation: OK");
    return 0;
}
