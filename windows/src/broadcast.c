#include "hb_win.h"
#include "hb_win_layout.h"
#include <string.h>

/* A native modal selection dialog: Return defaults to Cancel, so a shortcut's
 * trailing key cannot silently authorize replication to unknown/busy shells. */
typedef struct {
    const hb_win_broadcast_choice *choices;
    int count;
    unsigned selected;
    HFONT font;
} broadcast_dialog;
static INT_PTR CALLBACK choose_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    broadcast_dialog *d=(broadcast_dialog *)GetWindowLongPtrW(hwnd,DWLP_USER);
    if(msg==WM_INITDIALOG) {
        d=(broadcast_dialog *)lp;
        SetWindowLongPtrW(hwnd,DWLP_USER,(LONG_PTR)d);
        SetWindowTextW(hwnd,L"Choose broadcast targets");
        HINSTANCE instance=GetModuleHandleW(NULL);
        HWND label=CreateWindowExW(0,L"STATIC",
            L"Typed keys and pasted text go to every checked terminal.\r\n"
            L"Busy or unknown targets may be running a program. Verify them before enabling.\r\n"
            L"Sensitive input, changed sessions or changed input contexts stop broadcasting.",
            WS_CHILD|WS_VISIBLE|SS_NOPREFIX,18,16,610,62,hwnd,(HMENU)1000,instance,NULL);
        SendMessageW(label,WM_SETFONT,(WPARAM)d->font,TRUE);
        for(int i=0;i<d->count;++i) {
            HWND choice=CreateWindowExW(0,L"BUTTON",d->choices[i].label,
                WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_AUTOCHECKBOX|BS_MULTILINE,
                18,88+i*44,610,40,hwnd,(HMENU)(INT_PTR)(1010+i),instance,NULL);
            SendMessageW(choice,WM_SETFONT,(WPARAM)d->font,TRUE);
            SendMessageW(choice,BM_SETCHECK,d->choices[i].checked?BST_CHECKED:BST_UNCHECKED,0);
            EnableWindow(choice,d->choices[i].allowed);
        }
        int y=100+d->count*44;
        HWND cancel=CreateWindowExW(0,L"BUTTON",L"Cancel",
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_DEFPUSHBUTTON,
            380,y,100,30,hwnd,(HMENU)IDCANCEL,instance,NULL);
        HWND enable=CreateWindowExW(0,L"BUTTON",L"Enable broadcast",
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_PUSHBUTTON,
            490,y,138,30,hwnd,(HMENU)IDOK,instance,NULL);
        SendMessageW(cancel,WM_SETFONT,(WPARAM)d->font,TRUE);
        SendMessageW(enable,WM_SETFONT,(WPARAM)d->font,TRUE);
        RECT client={0,0,646,y+48}; AdjustWindowRectEx(&client,(DWORD)GetWindowLongPtrW(hwnd,GWL_STYLE),FALSE,0);
        RECT owner; GetWindowRect(GetWindow(hwnd,GW_OWNER),&owner);
        int width=client.right-client.left,height=client.bottom-client.top;
        SetWindowPos(hwnd,NULL,owner.left+(owner.right-owner.left-width)/2,
            owner.top+(owner.bottom-owner.top-height)/2,width,height,SWP_NOZORDER);
        SendMessageW(hwnd,DM_SETDEFID,IDCANCEL,0); SetFocus(cancel);
        return FALSE;
    }
    if(msg==WM_CLOSE) {EndDialog(hwnd,IDCANCEL);return TRUE;}
    if(msg==WM_COMMAND && d) {
        if(LOWORD(wp)==IDCANCEL) {EndDialog(hwnd,IDCANCEL);return TRUE;}
        if(LOWORD(wp)==IDOK) {
            unsigned mask=0; int count=0;
            for(int i=0;i<d->count;++i) if(d->choices[i].allowed &&
                SendDlgItemMessageW(hwnd,1010+i,BM_GETCHECK,0,0)==BST_CHECKED) {
                mask|=1u<<i; ++count;
            }
            if(count<2) {
                SetDlgItemTextW(hwnd,1000,L"Select at least two available terminals. No input has been sent.");
                return TRUE;
            }
            d->selected=mask; EndDialog(hwnd,IDOK); return TRUE;
        }
    }
    return FALSE;
}
BOOL hb_win_broadcast_choose(HWND owner,const hb_win_broadcast_choice *choices,int count,unsigned *selected)
{
    if(!choices || !selected || count<2 || count>HB_WIN_PANES) return FALSE;
    union {DWORD alignment; BYTE bytes[sizeof(DLGTEMPLATE)+6];} storage;
    memset(&storage,0,sizeof(storage));
    DLGTEMPLATE *dialog=(DLGTEMPLATE *)storage.bytes;
    dialog->style=WS_POPUP|WS_CAPTION|WS_SYSMENU|DS_MODALFRAME|DS_CENTER;
    dialog->cx=440; dialog->cy=260;
    hb_win_app *app=(hb_win_app *)GetWindowLongPtrW(owner,GWLP_USERDATA);
    broadcast_dialog d={choices,count,0,app?app->ui_font:(HFONT)GetStockObject(DEFAULT_GUI_FONT)};
    if(DialogBoxIndirectParamW(GetModuleHandleW(NULL),dialog,owner,choose_proc,(LPARAM)&d)!=IDOK) return FALSE;
    *selected=d.selected;
    return TRUE;
}
