#include "hb_win.h"
#include <stdlib.h>
#include <string.h>
#include <sodium.h>

typedef struct {const wchar_t *title,*label; BOOL secret, allow_empty; const wchar_t *initial; char *value;} prompt;
static INT_PTR CALLBACK prompt_proc(HWND hwnd,UINT message,WPARAM wp,LPARAM lp)
{
    prompt *p=(prompt *)GetWindowLongPtrW(hwnd,DWLP_USER);
    if(message==WM_INITDIALOG) {
        p=(prompt *)lp; SetWindowLongPtrW(hwnd,DWLP_USER,(LONG_PTR)p);
        SetWindowTextW(hwnd,p->title);
        HINSTANCE instance=GetModuleHandleW(NULL);
        CreateWindowExW(0,L"STATIC",p->label,WS_CHILD|WS_VISIBLE|SS_NOPREFIX,18,18,430,50,hwnd,(HMENU)1000,instance,NULL);
        HWND edit=CreateWindowExW(WS_EX_CLIENTEDGE,L"EDIT",L"",
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|ES_AUTOHSCROLL|(p->secret?ES_PASSWORD:0),
            18,72,430,28,hwnd,(HMENU)1001,instance,NULL);
        SendMessageW(edit,EM_SETLIMITTEXT,4096,0);
        if (p->initial) SetWindowTextW(edit,p->initial);
        CreateWindowExW(0,L"BUTTON",L"Cancel",WS_CHILD|WS_VISIBLE|WS_TABSTOP,
            260,118,88,30,hwnd,(HMENU)IDCANCEL,instance,NULL);
        CreateWindowExW(0,L"BUTTON",L"Continue",WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_DEFPUSHBUTTON,
            358,118,90,30,hwnd,(HMENU)IDOK,instance,NULL);
        SetFocus(edit); return FALSE;
    }
    if (!p) return FALSE;
    if(message==WM_CLOSE) {EndDialog(hwnd,IDCANCEL);return TRUE;}
    if(message==WM_COMMAND) {
        if(LOWORD(wp)==IDCANCEL) {EndDialog(hwnd,IDCANCEL);return TRUE;}
        if(LOWORD(wp)==IDOK) {
            wchar_t buffer[4097];
            int length=GetDlgItemTextW(hwnd,1001,buffer,4097);
            int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,buffer,length,NULL,0,NULL,NULL);
            if(n>0 || (!length && p->allow_empty)) {
                p->value=sodium_malloc((size_t)n+1);
                if(p->value) {
                    if(n) WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,buffer,length,p->value,n,NULL,NULL);
                    p->value[n]=0;
                }
            }
            SecureZeroMemory(buffer,sizeof(buffer));
            SetDlgItemTextW(hwnd,1001,L"");
            if(p->value) EndDialog(hwnd,IDOK);
            return TRUE;
        }
    }
    return FALSE;
}
static char *show_prompt(HWND owner,const wchar_t *title,const wchar_t *label,BOOL secret,
                         BOOL allow_empty,const wchar_t *initial)
{
    /* Empty variable template tail: menu=0, class=0, title=0. */
    union {DWORD alignment; BYTE bytes[sizeof(DLGTEMPLATE)+6];} storage;
    memset(&storage, 0, sizeof(storage));
    DLGTEMPLATE *dialog=(DLGTEMPLATE *)storage.bytes;
    dialog->style=WS_POPUP|WS_CAPTION|WS_SYSMENU|DS_MODALFRAME|DS_CENTER;
    dialog->cx=310; dialog->cy=112;
    prompt p={title,label,secret,allow_empty,initial,NULL};
    DialogBoxIndirectParamW(GetModuleHandleW(NULL),dialog,owner,prompt_proc,(LPARAM)&p);
    return p.value;
}


char *hb_win_prompt(HWND owner,const wchar_t *title,const wchar_t *label,BOOL secret)
{
    return show_prompt(owner,title,label,secret,FALSE,NULL);
}

char *hb_win_prompt_value(HWND owner,const wchar_t *title,const wchar_t *label,const char *initial)
{
    wchar_t buffer[4097];
    if (!initial) initial="";
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,initial,-1,buffer,4097)) {
        SecureZeroMemory(buffer,sizeof(buffer));
        MessageBoxW(owner,L"The default value is too long or has invalid text.",title,MB_OK|MB_ICONERROR);
        return NULL;
    }
    char *value=show_prompt(owner,title,label,FALSE,TRUE,buffer);
    SecureZeroMemory(buffer,sizeof(buffer));
    return value;
}

typedef struct {
    const wchar_t *filename;
    HWND owner;
    unsigned mode;
    BOOL updating;
} permissions;

/* Use dialog units and the dialog font for all controls, including the native
 * checkboxes. Window text gives each box its complete accessible name. */
static HWND permission_control(HWND dialog, const wchar_t *cls, const wchar_t *text,
                               DWORD style, int id, int x, int y, int w, int h)
{
    RECT r = {x, y, x + w, y + h};
    MapDialogRect(dialog, &r);
    HWND child = CreateWindowExW(!wcscmp(cls, L"EDIT") ? WS_EX_CLIENTEDGE : 0, cls, text,
        WS_CHILD | WS_VISIBLE | style, r.left, r.top, r.right - r.left, r.bottom - r.top,
        dialog, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
    SendMessageW(child, WM_SETFONT, SendMessageW(dialog, WM_GETFONT, 0, 0), TRUE);
    return child;
}

static void permissions_matrix(HWND hwnd, unsigned mode)
{
    /* Rows are r/w/x, columns are owner/group/others, as in the Linux view. */
    for (int row = 0; row < 3; ++row)
        for (int col = 0; col < 3; ++col)
            CheckDlgButton(hwnd, 1010 + row * 3 + col,
                mode & (1u << (8 - col * 3 - row)) ? BST_CHECKED : BST_UNCHECKED);
    for (int i = 0; i < 3; ++i)
        CheckDlgButton(hwnd, 1020 + i, mode & (04000u >> i) ? BST_CHECKED : BST_UNCHECKED);
}

static BOOL permissions_read(HWND hwnd, permissions *p)
{
    wchar_t octal[16];
    int n = GetWindowTextLengthW(GetDlgItem(hwnd, 1001));
    GetDlgItemTextW(hwnd, 1001, octal, 16);
    BOOL valid = (n == 3 || n == 4) && wcsspn(octal, L"01234567") == (size_t)n;
    EnableWindow(GetDlgItem(hwnd, IDOK), valid);
    SetDlgItemTextW(hwnd, 1002, valid ? L"" : L"Enter three or four octal digits (0 to 7), or use the checkboxes.");
    if (valid) {
        p->mode = (unsigned)wcstoul(octal, NULL, 8);
        permissions_matrix(hwnd, p->mode);
    }
    return valid;
}

static void permissions_octal(HWND hwnd, permissions *p)
{
    wchar_t text[8];
    swprintf_s(text, 8, p->mode & 07000 ? L"%04o" : L"%03o", p->mode);
    p->updating = TRUE;
    SetDlgItemTextW(hwnd, 1001, text);
    p->updating = FALSE;
    permissions_read(hwnd, p);
}

static INT_PTR CALLBACK permissions_proc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp)
{
    permissions *p = (permissions *)GetWindowLongPtrW(hwnd, DWLP_USER);
    if (message == WM_INITDIALOG) {
        p = (permissions *)lp;
        SetWindowLongPtrW(hwnd, DWLP_USER, (LONG_PTR)p);
        SetWindowTextW(hwnd, L"Permissions");
        permission_control(hwnd, L"STATIC", p->filename, SS_PATHELLIPSIS | SS_NOPREFIX,
                           1000, 12, 12, 320, 24);
        const wchar_t *heads[] = {L"Owner", L"Group", L"Others"};
        const wchar_t *names[] = {L"Read", L"Write", L"Execute"};
        for (int col = 0; col < 3; ++col) {
            permission_control(hwnd, L"STATIC", heads[col], 0, -1, 12 + col * 108, 42, 104, 12);
            for (int row = 0; row < 3; ++row) {
                wchar_t name[64];
                swprintf_s(name, 64, L"%ls: %ls", heads[col], names[row]);
                permission_control(hwnd, L"BUTTON", name, WS_TABSTOP | BS_AUTOCHECKBOX,
                                   1010 + row * 3 + col, 12 + col * 108, 58 + row * 20, 104, 16);
            }
        }
        permission_control(hwnd, L"STATIC", L"Special permissions", 0, -1, 12, 124, 320, 12);
        const wchar_t *special[] = {L"Set user ID", L"Set group ID", L"Sticky bit"};
        for (int i = 0; i < 3; ++i)
            permission_control(hwnd, L"BUTTON", special[i], WS_TABSTOP | BS_AUTOCHECKBOX,
                               1020 + i, 12 + i * 108, 140, 104, 16);
        permission_control(hwnd, L"STATIC", L"&Octal permissions", 0, -1, 12, 172, 100, 12);
        HWND octal = permission_control(hwnd, L"EDIT", L"", WS_TABSTOP | ES_AUTOHSCROLL,
                                       1001, 120, 169, 72, 18);
        SendMessageW(octal, EM_SETLIMITTEXT, 4, 0);
        permission_control(hwnd, L"STATIC", L"", 0, 1002, 12, 196, 320, 28);
        permission_control(hwnd, L"BUTTON", L"Cancel", WS_TABSTOP | BS_PUSHBUTTON,
                           IDCANCEL, 198, 232, 62, 22);
        permission_control(hwnd, L"BUTTON", L"Apply", WS_TABSTOP | BS_DEFPUSHBUTTON,
                           IDOK, 270, 232, 62, 22);
        permissions_octal(hwnd, p);
        SetFocus(GetDlgItem(hwnd, 1010));
        return FALSE;
    }
    if (!p) return FALSE;
    if (message == WM_CTLCOLORSTATIC || message == WM_CTLCOLOREDIT || message == WM_CTLCOLORBTN)
        return SendMessageW(p->owner, message, wp, lp);
    if (message == WM_CTLCOLORDLG)
        return SendMessageW(p->owner, WM_CTLCOLORSTATIC, wp, (LPARAM)hwnd);
    if (message == WM_CLOSE) { EndDialog(hwnd, IDCANCEL); return TRUE; }
    if (message == WM_COMMAND) {
        int id = LOWORD(wp);
        if (id == IDCANCEL) { EndDialog(hwnd, IDCANCEL); return TRUE; }
        if (id == IDOK) {
            if (permissions_read(hwnd, p)) EndDialog(hwnd, IDOK);
            else SetFocus(GetDlgItem(hwnd, 1001));
            return TRUE;
        }
        if (id == 1001 && HIWORD(wp) == EN_CHANGE && !p->updating) {
            permissions_read(hwnd, p);
            return TRUE;
        }
        if (HIWORD(wp) == BN_CLICKED && ((id >= 1010 && id < 1019) || (id >= 1020 && id < 1023))) {
            p->mode = 0;
            for (int row = 0; row < 3; ++row)
                for (int col = 0; col < 3; ++col)
                    if (IsDlgButtonChecked(hwnd, 1010 + row * 3 + col) == BST_CHECKED)
                        p->mode |= 1u << (8 - col * 3 - row);
            for (int i = 0; i < 3; ++i)
                if (IsDlgButtonChecked(hwnd, 1020 + i) == BST_CHECKED) p->mode |= 04000u >> i;
            permissions_octal(hwnd, p);
            return TRUE;
        }
    }
    return FALSE;
}

BOOL hb_win_permissions(HWND owner, const wchar_t *filename, unsigned *mode)
{
    if (!mode) return FALSE;
    union { DWORD alignment; BYTE bytes[256]; } storage;
    memset(&storage, 0, sizeof(storage));
    DLGTEMPLATE *dialog = (DLGTEMPLATE *)storage.bytes;
    dialog->style = WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME | DS_CENTER | DS_SETFONT;
    dialog->cx = 344; dialog->cy = 266;
    /* Empty menu/class/title, followed by point size and a UTF-16 font name. */
    WORD *tail = (WORD *)(storage.bytes + sizeof(*dialog));
    tail += 3; *tail++ = 9;
    const wchar_t face[] = L"Segoe UI";
    memcpy(tail, face, sizeof(face));
    permissions p = {.filename = filename ? filename : L"", .owner = owner, .mode = *mode & 07777};
    HWND focus = GetFocus();
    INT_PTR result = DialogBoxIndirectParamW(GetModuleHandleW(NULL), dialog,
        owner ? GetAncestor(owner, GA_ROOT) : NULL, permissions_proc, (LPARAM)&p);
    if (IsWindow(focus) && IsWindowEnabled(focus) && IsWindowVisible(focus)) SetFocus(focus);
    if (result != IDOK) return FALSE;
    *mode = p.mode;
    return TRUE;
}
