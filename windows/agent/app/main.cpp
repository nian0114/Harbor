#include "../preview.hpp"
#include "../window_identity.hpp"
#include <dwmapi.h>
#include <memory>
#include <string>
#include <vector>

namespace {
using harbor::WindowIdentity;
DWORD sessionId;
HWND list, output, startButton, stopButton, status;
HWND encodeBox;
bool mfReady=false,encoding=false;
ULONGLONG nextUpdate=0;
enum { Refresh=1, Start, Stop, List };
std::vector<WindowIdentity> choices;
harbor::WindowConsent consent;
std::unique_ptr<harbor::Preview> preview;
HWND target;
uint64_t token;

WindowIdentity identify(HWND window) {
    DWORD pid=0, session=0;
    DWORD thread=GetWindowThreadProcessId(window,&pid);
    DWORD hidden=0;
    if (!thread || pid==GetCurrentProcessId() || !IsWindowVisible(window) ||
        GetAncestor(window,GA_ROOT)!=window || !ProcessIdToSessionId(pid,&session) ||
        session!=sessionId || IsIconic(window) ||
        FAILED(DwmGetWindowAttribute(window,DWMWA_CLOAKED,&hidden,sizeof(hidden))) || hidden) return {};
    HANDLE process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if (!process) return {};
    FILETIME birth{},end{},kernel{},user{};
    auto ok=GetProcessTimes(process,&birth,&end,&kernel,&user);
    CloseHandle(process);
    if (!ok) return {};
    return {reinterpret_cast<uintptr_t>(window),session,pid,thread,
            (uint64_t(birth.dwHighDateTime)<<32)|birth.dwLowDateTime};
}

BOOL CALLBACK addWindow(HWND window, LPARAM) {
    auto id=identify(window);
    if (!id.handle) return TRUE;
    wchar_t title[256]{};
    if (!GetWindowTextW(window,title,ARRAYSIZE(title))) return TRUE;
    std::wstring entry=L"PID "+std::to_wstring(id.pid)+L"  HWND "+std::to_wstring(id.handle)+L"    "+title;
    if (SendMessageW(list,LB_ADDSTRING,0,reinterpret_cast<LPARAM>(entry.c_str()))>=0)
        choices.push_back(id);
    return TRUE;
}

void stop(HWND parent,const wchar_t* reason) {
    KillTimer(parent,1);
    consent.stop();
    target=nullptr;
    preview.reset();
    ShowWindow(output,SW_HIDE);
    EnableWindow(stopButton,FALSE);
    EnableWindow(startButton,FALSE);
    EnableWindow(list,TRUE);
    EnableWindow(encodeBox,mfReady);
    SendMessageW(list,LB_SETCURSEL,-1,0);
    SetWindowTextW(status,reason);
    InvalidateRect(parent,nullptr,TRUE);
}

void refresh(HWND parent) {
    stop(parent,L"Local preview only");
    SendMessageW(list,LB_RESETCONTENT,0,0);
    choices.clear();
    EnumWindows(addWindow,0);
    if (choices.empty()) SetWindowTextW(status,L"No available windows");
}

void start(HWND parent) {
    auto index=static_cast<size_t>(SendMessageW(list,LB_GETCURSEL,0,0));
    if (index>=choices.size() || preview) return;
    auto id=choices[index];
    HWND selected=reinterpret_cast<HWND>(id.handle);
    ComPtr<IGraphicsCaptureItem> item;
    if (identify(selected)!=id || FAILED(captureItem(selected,&item))) {
        stop(parent,L"Window unavailable. Refresh the list.");
        return;
    }
    wchar_t title[256]{};
    if (!GetWindowTextW(selected,title,ARRAYSIZE(title))) return;
    auto question=L"Preview this window locally?\n\nPID "+std::to_wstring(id.pid)+
        L"   HWND "+std::to_wstring(id.handle)+L"\n"+title;
    if (MessageBoxW(parent,question.c_str(),L"Harbor Agent",MB_YESNO|MB_DEFBUTTON2)!=IDYES) return;
    DWORD session=0;
    if (FAILED(remoteSession(session)) || !(token=consent.confirm(id,identify(selected),session))) {
        stop(parent,L"Window identity changed. Refresh the list.");
        return;
    }
    target=selected;
    preview=std::make_unique<harbor::Preview>();
    encoding=mfReady && SendMessageW(encodeBox,BM_GETCHECK,0,0)==BST_CHECKED;
    nextUpdate=0;
    if (FAILED(preview->start(item.Get(),output,encoding)) || !SetTimer(parent,1,16,nullptr)) {
        stop(parent,L"Unable to start Windows Graphics Capture.");
        return;
    }
    EnableWindow(list,FALSE);
    EnableWindow(encodeBox,FALSE);
    EnableWindow(startButton,FALSE);
    EnableWindow(stopButton,TRUE);
    SetFocus(stopButton);
    SetWindowTextW(status,L"Preview active locally");
    ShowWindow(output,SW_SHOW);
}

LRESULT CALLBACK procedure(HWND parent,UINT message,WPARAM w,LPARAM l) {
    switch (message) {
    case WM_CREATE: {
        auto child=[&](const wchar_t* cls,const wchar_t* label,int id,DWORD style,int x,int y,int width,int height) {
            HWND c=CreateWindowExW(0,cls,label,WS_CHILD|WS_VISIBLE|style,x,y,width,height,
                parent,reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),GetModuleHandleW(nullptr),nullptr);
            SendMessageW(c,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
            return c;
        };
        list=child(L"LISTBOX",L"",List,LBS_NOTIFY|WS_BORDER|WS_VSCROLL|WS_TABSTOP,12,12,640,135);
        child(L"BUTTON",L"&Refresh",Refresh,WS_TABSTOP,12,155,90,30);
        startButton=child(L"BUTTON",L"&Preview",Start,WS_TABSTOP,110,155,90,30);
        stopButton=child(L"BUTTON",L"&Stop",Stop,WS_TABSTOP,208,155,90,30);
        encodeBox=child(L"BUTTON",L"Test H.264 hardware encoding",5,BS_AUTOCHECKBOX|WS_TABSTOP,312,155,340,30);
        status=child(L"STATIC",L"",0,SS_CENTERIMAGE,12,562,640,26);
        output=child(L"STATIC",L"",0,SS_BLACKRECT,12,197,640,360);
        if (!list || !startButton || !stopButton || !output || !status || !encodeBox) return -1;
        refresh(parent);
        return 0;
    }
    case WM_COMMAND:
        if (LOWORD(w)==List && HIWORD(w)==LBN_SELCHANGE)
            EnableWindow(startButton,!preview && SendMessageW(list,LB_GETCURSEL,0,0)!=LB_ERR);
        if (LOWORD(w)==Refresh) refresh(parent);
        if (LOWORD(w)==Start) start(parent);
        if (LOWORD(w)==Stop) stop(parent,L"Preview stopped");
        return 0;
    case WM_TIMER:
        if (preview && (!consent.valid(token,identify(target)) || FAILED(preview->draw())))
            stop(parent,L"Window unavailable. Preview stopped.");
        if (preview && encoding && GetTickCount64()>=nextUpdate) {
            nextUpdate=GetTickCount64()+500;
            auto count=preview->encoded();
            auto line=count<0 ? std::wstring(L"Local preview active. Hardware encoder unavailable.") :
                L"Local preview active. Hardware H.264 frames encoded: "+std::to_wstring(count);
            SetWindowTextW(status,line.c_str());
        }
        return 0;
    case WM_WTSSESSION_CHANGE:
        if (w==WTS_SESSION_LOCK || w==WTS_REMOTE_DISCONNECT || w==WTS_SESSION_LOGOFF)
            stop(parent,L"Session inactive. Preview stopped.");
        return 0;
    case WM_DESTROY:
        WTSUnRegisterSessionNotification(parent);
        preview.reset();
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(parent,message,w,l);
}
}

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR,int show) {
    if (FAILED(remoteSession(sessionId))) {
        MessageBoxW(nullptr,L"An active Remote Desktop session is required.",L"Harbor Agent",MB_OK);
        return 1;
    }
    if (FAILED(RoInitialize(RO_INIT_MULTITHREADED))) return 2;
    WNDCLASSW cls{};
    cls.lpfnWndProc=procedure;
    cls.hInstance=instance;
    cls.lpszClassName=L"HarborAgentWindow";
    cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
    cls.hbrBackground=reinterpret_cast<HBRUSH>(COLOR_WINDOW+1);
    if (!RegisterClassW(&cls)) return 3;
    DWORD style=WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX|WS_CLIPCHILDREN;
    RECT bounds{0,0,664,596};
    AdjustWindowRect(&bounds,style,FALSE);
    mfReady=SUCCEEDED(MFStartup(MF_VERSION));
    HWND window=CreateWindowExW(0,cls.lpszClassName,L"Harbor Agent",style,CW_USEDEFAULT,CW_USEDEFAULT,
        bounds.right-bounds.left,bounds.bottom-bounds.top,nullptr,nullptr,instance,nullptr);
    if (!window || !WTSRegisterSessionNotification(window,NOTIFY_FOR_THIS_SESSION)) return 4;
    ShowWindow(window,show);
    MSG msg{};
    while (GetMessageW(&msg,nullptr,0,0)>0) {
        if (!IsDialogMessageW(window,&msg)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    if (mfReady) MFShutdown();
    RoUninitialize();
    return 0;
}
