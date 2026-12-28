#include "hb_win.h"
#include <stdio.h>
#include <string.h>
static DWORD WINAPI answer(void *cancel)
{
    HWND dialog = NULL;
    ULONGLONG deadline = GetTickCount64() + 5000;
    while (!dialog && GetTickCount64() < deadline) {
        dialog = FindWindowW(L"#32770", L"Harbor prompt fixture");
        Sleep(5);
    }
    if (!dialog) return 1;
    HWND edit = NULL;
    while (!edit && GetTickCount64() < deadline) {
        edit = GetDlgItem(dialog, 1001);
        Sleep(5);
    }
    if (!edit) { PostMessageW(dialog, WM_CLOSE, 0, 0); return 2; }
    if (cancel) PostMessageW(dialog, WM_CLOSE, 0, 0);
    else {
        if (!(GetWindowLongPtrW(edit, GWL_STYLE) & ES_PASSWORD)) return 2;
        SendMessageW(edit, WM_SETTEXT, 0, (LPARAM)L"fixture-\x4e2d");
        PostMessageW(dialog, WM_COMMAND, IDOK, 0);
    }
    return 0;
}

static BOOL matrix_equals(HWND dialog, unsigned mode)
{
    for (int row = 0; row < 3; ++row)
        for (int col = 0; col < 3; ++col)
            if ((IsDlgButtonChecked(dialog, 1010 + row * 3 + col) == BST_CHECKED) !=
                !!(mode & (1u << (8 - col * 3 - row)))) return FALSE;
    for (int i = 0; i < 3; ++i)
        if ((IsDlgButtonChecked(dialog, 1020 + i) == BST_CHECKED) != !!(mode & (04000u >> i))) return FALSE;
    return TRUE;
}

static DWORD WINAPI permission_answer(void *arg)
{
    int kind = (int)(INT_PTR)arg;
    HWND dialog = NULL;
    ULONGLONG deadline = GetTickCount64() + 5000;
    while (GetTickCount64() < deadline) {
        dialog = FindWindowW(L"#32770", L"Permissions");
        DWORD pid = 0;
        if (dialog) GetWindowThreadProcessId(dialog, &pid);
        if (pid == GetCurrentProcessId() && GetDlgItem(dialog, IDOK)) break;
        dialog = NULL; Sleep(5);
    }
    if (!dialog) return 1;
    SendMessageW(dialog, WM_NULL, 0, 0); /* Complete WM_INITDIALOG first. */
#define VERIFY(x) do { if (!(x)) { fprintf(stderr, "permissions line %d: %s\n", __LINE__, #x); \
    PostMessageW(dialog, WM_CLOSE, 0, 0); return 1; } } while (0)
    VERIFY(matrix_equals(dialog, 06754));
    if (kind == 1) {
        SetDlgItemTextW(dialog, 1001, L"7777");
        PostMessageW(GetDlgItem(dialog, 1001), WM_KEYDOWN, VK_ESCAPE, 0);
        return 0;
    }
    if (kind == 2) {
        SetDlgItemTextW(dialog, 1001, L"000");
        PostMessageW(GetDlgItem(dialog, 1001), WM_KEYDOWN, VK_RETURN, 0);
        return 0;
    }
    const wchar_t *invalid[] = {L"", L"88", L"888", L"-1", L"75", L"755 ", L" 755", L"77777", L"a755"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); ++i) {
        SetDlgItemTextW(dialog, 1001, invalid[i]);
        VERIFY(!IsWindowEnabled(GetDlgItem(dialog, IDOK)));
        SendMessageW(dialog, WM_COMMAND, IDOK, 0);
        VERIFY(IsWindow(dialog));
    }
    /* Every rwx bit must map to the right principal in both directions. */
    for (int row = 0; row < 3; ++row) {
        for (int col = 0; col < 3; ++col) {
            unsigned bit = 1u << (8 - col * 3 - row);
            wchar_t octal[8]; swprintf_s(octal, 8, L"%03o", bit);
            SetDlgItemTextW(dialog, 1001, octal);
            VERIFY(matrix_equals(dialog, bit));
            SetDlgItemTextW(dialog, 1001, L"000");
            SendDlgItemMessageW(dialog, 1010 + row * 3 + col, BM_CLICK, 0, 0);
            wchar_t actual[16]; GetDlgItemTextW(dialog, 1001, actual, 16);
            VERIFY(!wcscmp(actual, octal));
        }
    }
    for (int i = 0; i < 3; ++i) {
        SetDlgItemTextW(dialog, 1001, L"000");
        SendDlgItemMessageW(dialog, 1020 + i, BM_CLICK, 0, 0);
        VERIFY(matrix_equals(dialog, 04000u >> i));
    }
    /* Editing ordinary bits must retain existing special bits. */
    SetDlgItemTextW(dialog, 1001, L"7644");
    for (int col = 0; col < 3; ++col) SendDlgItemMessageW(dialog, 1016 + col, BM_CLICK, 0, 0);
    VERIFY(matrix_equals(dialog, 07755));
    wchar_t actual[16]; GetDlgItemTextW(dialog, 1001, actual, 16);
    VERIFY(!wcscmp(actual, L"7755"));
    VERIFY(IsWindowEnabled(GetDlgItem(dialog, IDOK)));
    PostMessageW(dialog, WM_COMMAND, IDOK, 0);
#undef VERIFY
    return 0;
}
int main(void)
{
    if (hb_core_init()) return 1;
    for (int cancel = 0; cancel < 2; ++cancel) {
        HANDLE thread = CreateThread(NULL, 0, answer, (void *)(INT_PTR)cancel, 0, NULL);
        if (!thread) return 2;
        char *reply = hb_win_prompt(NULL, L"Harbor prompt fixture", L"Disposable password input", TRUE);
        WaitForSingleObject(thread, 6000);
        DWORD result = 1;
        GetExitCodeThread(thread, &result);
        CloseHandle(thread);
        int ok = !result && (cancel ? reply == NULL :
            reply && !strcmp(reply, "fixture-\xe4\xb8\xad"));
        hb_secret_free(reply);
        if (!ok) return 3;
    }
    puts("Password prompt: Unicode input, masked edit and cancel: OK");
    HWND owner = CreateWindowExW(0, L"STATIC", L"Permissions test owner", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
        0, 0, 600, 400, NULL, NULL, GetModuleHandleW(NULL), NULL);
    HWND button = CreateWindowExW(0, L"BUTTON", L"Open permissions", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        10, 10, 160, 30, owner, NULL, GetModuleHandleW(NULL), NULL);
    if (!owner || !button) return 4;
    for (int kind = 0; kind < 3; ++kind) {
        SetFocus(button);
        unsigned mode = 06754;
        HANDLE thread = CreateThread(NULL, 0, permission_answer, (void *)(INT_PTR)kind, 0, NULL);
        if (!thread) return 5;
        BOOL applied = hb_win_permissions(owner, L"/fixture/\x4e2d\x6587 file.txt", &mode);
        WaitForSingleObject(thread, 6000);
        DWORD result = 1; GetExitCodeThread(thread, &result); CloseHandle(thread);
        if (result || applied != (kind != 1) || mode != (kind == 0 ? 07755u : kind == 1 ? 06754u : 0u)
            || GetFocus() != button) return 6;
    }
    DestroyWindow(owner);
    puts("Permissions: rwx matrix, octal validation, special bits, Enter/Escape and focus restoration: OK");
    return 0;
}
