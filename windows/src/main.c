#include "hb_win.h"
#include "hb_win_form.h"
#include <commctrl.h>
#include <d2d1.h>
#include <dwrite.h>
#include <shellscalingapi.h>
#include <stdlib.h>

static hb_win_app app;

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR command, int show)
{
    WNDCLASSEXW wc = { .cbSize = sizeof(wc) };
    INITCOMMONCONTROLSEX controls = { sizeof(controls), ICC_STANDARD_CLASSES | ICC_TAB_CLASSES | ICC_LISTVIEW_CLASSES };
    HRESULT hr;
    MSG msg;
    (void)previous; (void)command;

    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    InitCommonControlsEx(&controls);
    hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) return 1;
    if (hb_core_init() != 0 || !hb_win_store_open(&app.store)) {
        MessageBoxW(NULL, L"Harbor could not open its encrypted local vault.",
                    L"Harbor", MB_ICONERROR | MB_OK);
        CoUninitialize();
        return 1;
    }

    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = hb_win_wndproc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    wc.hIcon = LoadIconW(NULL, IDI_APPLICATION);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = L"HarborWin32MainWindow";
    if (!RegisterClassExW(&wc)) return 1;

    app.page = HB_WIN_HOSTS;
    app.ui_font = CreateFontW(-14, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    app.title_font = CreateFontW(-25, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");

    app.hwnd = CreateWindowExW(0, wc.lpszClassName, L"Harbor",
        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT, 1360, 860,
        NULL, NULL, instance, &app);
    if (!app.hwnd) return 1;
    ShowWindow(app.hwnd, show);
    UpdateWindow(app.hwnd);
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (hb_win_command_key(&app, &msg)) continue;
        if (hb_win_form_key(&msg)) continue;
        if (hb_win_new_tab_key(&app, &msg)) continue;
        if (hb_win_navigation_key(&app, &msg)) continue;
        if (hb_win_workspace_key(&app, &msg)) continue;
        if (hb_win_sftp_key(&msg)) continue;
        if (hb_win_forward_key(&app, &msg)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    hb_win_store_close(&app.store);
    DeleteObject(app.ui_font);
    DeleteObject(app.title_font);
    CoUninitialize();
    return (int)msg.wParam;
}
