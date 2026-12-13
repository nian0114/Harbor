#include "../agent_link.hpp"
#include "../preview.hpp"
#include "pair_session.hpp"
#include "../window_identity.hpp"
#include "../session_policy.hpp"
#include <dwmapi.h>
#include <algorithm>
#include <memory>
#include <string>
#include <vector>

namespace {
using harbor::WindowIdentity;
DWORD sessionId;
HWND list, output, outputSummary, startButton, stopButton, status;
HWND encodeBox, test120Box, hdrBox;
bool mfReady=false,encoding=false;
ULONGLONG nextUpdate=0;
enum { Refresh=1, Start, Stop, List, Pair=6, Confirm, Revoke, Share, Settings=12 };
HWND guide;
LRESULT CALLBACK guideProcedure(HWND window,UINT message,WPARAM w,LPARAM l) {
    switch (message) {
    case WM_CREATE: {
        auto field=CreateWindowExW(0,L"EDIT",L"",WS_CHILD|WS_VISIBLE|WS_TABSTOP|WS_VSCROLL|
            ES_MULTILINE|ES_READONLY|ES_AUTOVSCROLL,0,0,0,0,window,reinterpret_cast<HMENU>(1),
            GetModuleHandleW(nullptr),nullptr);
        if (!field) return -1;
        SendMessageW(field,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
        return 0;
    }
    case WM_SIZE:
        MoveWindow(GetDlgItem(window,1),12,12,std::max(0,int(LOWORD(l))-24),std::max(0,int(HIWORD(l))-24),TRUE);
        return 0;
    case WM_SETFOCUS:
        SetFocus(GetDlgItem(window,1));
        return 0;
    case WM_DESTROY:
        guide=nullptr;
        return 0;
    }
    return DefWindowProcW(window,message,w,l);
}
void showGuide(HWND parent) {
    if (!guide) {
        guide=CreateWindowExW(0,L"HarborSessionGuide",L"RDP settings (read-only)",
            WS_OVERLAPPEDWINDOW,CW_USEDEFAULT,CW_USEDEFAULT,680,520,parent,nullptr,GetModuleHandleW(nullptr),nullptr);
        if (!guide) return;
    }
    auto text=harbor::sessionGuide(harbor::readPolicy(harbor::frameInterval),
                                   harbor::readPolicy(harbor::graphicsPolicy));
    SetWindowTextW(GetDlgItem(guide,1),text.c_str());
    ShowWindow(guide,SW_RESTORE);
    SetForegroundWindow(guide);
}
HWND shareButton;
bool sharing=false;
HWND pairButton,confirmButton,revokeButton,pairInfo;
int shrink=0;
std::unique_ptr<harbor::PairSession> pairing;
hb_agent_pair shown{};

std::wstring digest(const uint8_t *bytes) {
    const wchar_t *hex=L"0123456789ABCDEF";
    std::wstring result;
    for (unsigned i=0;i<32;i++) {
        if (i && i%4==0) result+=L' ';
        result+=hex[bytes[i]>>4];
        result+=hex[bytes[i]&15];
    }
    return result;
}

void updatePair(HWND parent) {
    if (!pairing) return;
    if (pairing->done()) {
        KillTimer(parent,2);
        pairing.reset();
        shown={};
        EnableWindow(pairButton,TRUE);
        EnableWindow(confirmButton,FALSE);
        EnableWindow(revokeButton,FALSE);
        SetWindowTextW(pairInfo,L"Not paired. Start pairing in Harbor on the Mac first.");
        return;
    }
    auto state=pairing->snapshot();
    static bool connected=false;
    static bool active=false;
    if (state.action==shown.action && connected==pairing->connected() && active==sharing) return;
    active=sharing;
    connected=pairing->connected();
    shown=state;
    EnableWindow(confirmButton,state.action==HB_PAIR_OFFER);
    if (!state.action) {
        SetWindowTextW(pairInfo,L"Disconnecting...");
        return;
    }
    std::wstring line=state.action==HB_PAIR_GRANTED ? (connected ? (sharing?L"Window sharing active":L"Connected. No video shared.") : L"Connecting...") :
        state.action==HB_PAIR_WAIT ? L"Waiting for Mac approval" : L"Verify both fingerprints";
    line+=L"   "+std::to_wstring(state.ip[0])+L"."+std::to_wstring(state.ip[1])+L"."+
          std::to_wstring(state.ip[2])+L"."+std::to_wstring(state.ip[3])+L":"+
          std::to_wstring(state.port[0]*256+state.port[1]);
    line+=L"\r\nMac    "+digest(state.mac)+L"\r\nAgent  "+digest(state.agent);
    SetWindowTextW(pairInfo,line.c_str());
}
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
    const auto summary=sharing && preview ? preview->outputSummary() : std::wstring{};
    if (sharing && pairing) pairing->cancel();
    sharing=false;
    KillTimer(parent,1);
    consent.stop();
    target=nullptr;
    preview.reset();
    ShowWindow(output,SW_HIDE);
    if (!summary.empty()) {
        SetWindowTextW(outputSummary,summary.c_str());
        ShowWindow(outputSummary,SW_SHOWNA);
    }
    EnableWindow(stopButton,FALSE);
    EnableWindow(startButton,FALSE);
    EnableWindow(list,TRUE);
    EnableWindow(encodeBox,mfReady);
    EnableWindow(test120Box,mfReady);
    EnableWindow(hdrBox,TRUE);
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

void start(HWND parent,bool share=false) {
    if (share && (!pairing || !pairing->connected() || !mfReady)) return;
    auto approved=shown;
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
    auto question=std::wstring(share ? L"Share this window with the paired Mac?\nMac  "+digest(approved.mac)+L"\n\nPID " :
        L"Preview this window locally?\n\nPID ")+std::to_wstring(id.pid)+
        L"   HWND "+std::to_wstring(id.handle)+L"\n"+title;
    if (MessageBoxW(parent,question.c_str(),L"Harbor Agent",MB_YESNO|MB_DEFBUTTON2)!=IDYES) return;
    if (share && (!pairing || !pairing->connected() || !hb_pair_matches(&approved,&shown))) return;
    DWORD session=0;
    if (FAILED(remoteSession(session)) || !(token=consent.confirm(id,identify(selected),session))) {
        stop(parent,L"Window identity changed. Refresh the list.");
        return;
    }
    target=selected;
    ShowWindow(outputSummary,SW_HIDE);
    preview=std::make_unique<harbor::Preview>();
    sharing=share;
    if (sharing) preview->deliver=[header=id.header(token)](auto bytes,auto width,auto height,auto capture,auto encoded) {
        return sharing && pairing && consent.valid(token,identify(target)) &&
            pairing->sendPicture(header,bytes,width,height,capture,encoded);
    };
    encoding=share || (mfReady && SendMessageW(encodeBox,BM_GETCHECK,0,0)==BST_CHECKED);
    nextUpdate=0;
    const bool test120=encoding && SendMessageW(test120Box,BM_GETCHECK,0,0)==BST_CHECKED;
    const bool hdr=SendMessageW(hdrBox,BM_GETCHECK,0,0)==BST_CHECKED;
    if (FAILED(preview->start(item.Get(),output,encoding,token,test120,hdr)) || !SetTimer(parent,1,16,nullptr)) {
        stop(parent,hdr ? L"HDR capture unavailable. Capture stopped." : L"Unable to start Windows Graphics Capture.");
        return;
    }
    EnableWindow(list,FALSE);
    EnableWindow(encodeBox,FALSE);
    EnableWindow(test120Box,FALSE);
    EnableWindow(hdrBox,FALSE);
    EnableWindow(startButton,FALSE);
    EnableWindow(stopButton,TRUE);
    SetFocus(stopButton);
    SetWindowTextW(status,sharing?L"Sharing selected window":L"Preview active locally");
    EnableWindow(shareButton,FALSE);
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
        encodeBox=child(L"BUTTON",L"Test H.264",5,BS_AUTOCHECKBOX|WS_TABSTOP,308,155,102,30);
        test120Box=child(L"BUTTON",L"Try 120 FPS",10,BS_AUTOCHECKBOX|WS_TABSTOP,414,155,110,30);
        hdrBox=child(L"BUTTON",L"HDR to SDR",11,BS_AUTOCHECKBOX|WS_TABSTOP,528,155,124,30);
        if (!test120Box || !hdrBox) return -1;
        EnableWindow(test120Box,mfReady);
        status=child(L"STATIC",L"",0,SS_CENTERIMAGE,12,562-shrink,512,26);
        if (!child(L"BUTTON",L"RDP settings",Settings,WS_TABSTOP,528,562-shrink,124,26)) return -1;
        output=child(L"STATIC",L"",0,SS_BLACKRECT,12,197,640,360-shrink);
        outputSummary=child(L"STATIC",L"",0,SS_CENTER,12,212,640,72);
        if (!outputSummary) return -1;
        ShowWindow(outputSummary,SW_HIDE);
        pairButton=child(L"BUTTON",L"&Pair with Mac",Pair,WS_TABSTOP,12,592-shrink,132,30);
        confirmButton=child(L"BUTTON",L"&Confirm fingerprints",Confirm,WS_TABSTOP|WS_DISABLED,152,592-shrink,160,30);
        revokeButton=child(L"BUTTON",L"&Disconnect",Revoke,WS_TABSTOP|WS_DISABLED,320,592-shrink,120,30);
        shareButton=child(L"BUTTON",L"Share &window",Share,WS_TABSTOP|WS_DISABLED,450,592-shrink,202,30);
        if (!shareButton) return -1;
        pairInfo=child(L"STATIC",L"Not paired",0,SS_LEFT,12,630-shrink,640,64);
        if (!pairButton || !confirmButton || !revokeButton || !pairInfo) return -1;
        SendMessageW(pairInfo,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(ANSI_FIXED_FONT)),TRUE);
        if (!list || !startButton || !stopButton || !output || !status || !encodeBox) return -1;
        refresh(parent);
        return 0;
    }
    case WM_COMMAND:
        if (LOWORD(w)==Settings) showGuide(parent);
        if (LOWORD(w)==Pair && !pairing && SetTimer(parent,2,100,nullptr)) {
            pairing=std::make_unique<harbor::PairSession>();
            EnableWindow(pairButton,FALSE);
            EnableWindow(revokeButton,TRUE);
            SetWindowTextW(pairInfo,L"Requesting pairing over RDP...");
        }
        if (LOWORD(w)==Confirm && pairing) {
            pairing->confirm(shown);
            EnableWindow(confirmButton,FALSE);
        }
        if (LOWORD(w)==Revoke && pairing) pairing->cancel();
        if (LOWORD(w)==List && HIWORD(w)==LBN_SELCHANGE)
            EnableWindow(startButton,!preview && SendMessageW(list,LB_GETCURSEL,0,0)!=LB_ERR);
        if (LOWORD(w)==Refresh) refresh(parent);
        if (LOWORD(w)==Start) start(parent);
        if (LOWORD(w)==Share) start(parent,true);
        if (LOWORD(w)==Stop) stop(parent,sharing?L"Sharing stopped":L"Preview stopped");
        return 0;
    case harbor::frameReady:
        if (!preview || w!=token) return 0;
        preview->acknowledgeArrival();
        [[fallthrough]];
    case WM_TIMER:
        if (message==WM_TIMER && w==2) {
            updatePair(parent);
            EnableWindow(shareButton,mfReady && pairing && pairing->connected() && !preview &&
                         SendMessageW(list,LB_GETCURSEL,0,0)!=LB_ERR);
            return 0;
        }
        if (preview && !consent.valid(token,identify(target))) {
            stop(parent,!IsWindow(target) ? L"Window closed. Capture stopped." :
                        IsIconic(target) ? L"Window minimized. Capture stopped. Restore and confirm again." :
                        !IsWindowVisible(target) ? L"Window hidden. Capture stopped." :
                        L"Window identity unavailable or changed. Capture stopped.");
            return 0;
        }
        if (sharing && (!pairing || !pairing->connected() || !preview->available() ||
                        (pairing->takeKeyRequest() && !preview->requestKey()))) {
            stop(parent,L"Sharing ended. Native RDP active.");
            return 0;
        }
        if (sharing) {
            pairing->captureTick(preview->capability(),preview->outputSize());
            preview->feedback(pairing->takeFeedback());
        }
        if (preview) {
            const auto result=preview->draw();
            if (FAILED(result))
                stop(parent,result==HRESULT_FROM_WIN32(ERROR_TIMEOUT) ?
                    L"Video output timed out. Capture stopped." : L"Video unavailable. Capture stopped.");
        }
        if (preview && encoding && GetTickCount64()>=nextUpdate) {
            nextUpdate=GetTickCount64()+500;
            auto line=preview->status();
            SetWindowTextW(status,line.c_str());
        }
        return 0;
    case WM_WTSSESSION_CHANGE:
        if (w==WTS_SESSION_LOCK || w==WTS_REMOTE_DISCONNECT || w==WTS_SESSION_LOGOFF) {
            if (pairing) pairing->cancel();
            stop(parent,L"Session inactive. Preview stopped.");
        }
        return 0;
    case WM_DESTROY:
        pairing.reset();
        WTSUnRegisterSessionNotification(parent);
        preview.reset();
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(parent,message,w,l);
}
}

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR args,int show) {
    if (wcscmp(args,L"--version")==0) {
        constexpr char line[]="HarborAgent " HB_VERSION "\r\n";
        HANDLE out=GetStdHandle(STD_OUTPUT_HANDLE);
        if (!out || out==INVALID_HANDLE_VALUE) {
            AttachConsole(ATTACH_PARENT_PROCESS);
            out=GetStdHandle(STD_OUTPUT_HANDLE);
        }
        DWORD written=0;
        if (out && out!=INVALID_HANDLE_VALUE)
            return WriteFile(out,line,sizeof(line)-1,&written,nullptr) && written==sizeof(line)-1 ? 0 : 1;
        MessageBoxW(nullptr,L"HarborAgent " HB_VERSION,L"Harbor Agent",MB_OK);
        return 0;
    }
    if (FAILED(remoteSession(sessionId))) {
        MessageBoxW(nullptr,L"An active Remote Desktop session is required.",L"Harbor Agent",MB_OK);
        return 1;
    }
    if (FAILED(RoInitialize(RO_INIT_MULTITHREADED))) return 2;
    WSADATA sockets{};
    if (WSAStartup(MAKEWORD(2,2),&sockets) || ngtcp2_crypto_ossl_init()) return 5;
    WNDCLASSW cls{};
    cls.lpfnWndProc=procedure;
    cls.hInstance=instance;
    cls.lpszClassName=L"HarborAgentWindow";
    cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
    cls.hbrBackground=reinterpret_cast<HBRUSH>(COLOR_WINDOW+1);
    if (!RegisterClassW(&cls)) return 3;
    WNDCLASSW help=cls;
    help.lpfnWndProc=guideProcedure;
    help.lpszClassName=L"HarborSessionGuide";
    if (!RegisterClassW(&help)) return 3;
    DWORD style=WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX|WS_CLIPCHILDREN;
    RECT bounds{0,0,664,696};
    AdjustWindowRect(&bounds,style,FALSE);
    RECT work{};
    if (SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0)) {
        shrink=std::clamp<int>(bounds.bottom-bounds.top-(work.bottom-work.top),0,260);
        bounds.bottom-=shrink;
    }
    mfReady=SUCCEEDED(MFStartup(MF_VERSION));
    HWND window=CreateWindowExW(0,cls.lpszClassName,L"Harbor Agent " HB_VERSION,style,CW_USEDEFAULT,CW_USEDEFAULT,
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
    ngtcp2_crypto_ossl_free();
    WSACleanup();
    RoUninitialize();
    return 0;
}
