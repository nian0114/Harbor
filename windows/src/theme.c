#include "hb_win.h"
#include <commctrl.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define C(v) RGB(((v)>>16)&255, ((v)>>8)&255, (v)&255)
/* Same IDs and semantic surface colors as prototype/styles.css and macOS. */
static const hb_win_palette palettes[] = {
    {"harbor-light", L"Harbor Classic", L"Default · Harbor teal",
     C(0xeff4f5),C(0xf7fafb),C(0xdfedf1),C(0xffffff),C(0xd9e3e7),C(0x16242c),C(0x50646e),C(0x879ba5),C(0x0d7a9e),C(0x18272f),C(0xbdd0d9),C(0x1a4050),C(0xe8f8fc)},
    {"nordic-mist", L"Nordic Mist", L"Frost white",
     C(0xf3f6fa),C(0xfafcff),C(0xe6eefb),C(0xffffff),C(0xdce3ec),C(0x141e30),C(0x4c5c74),C(0x8897ae),C(0x2563eb),C(0xe3eaf2),C(0x475569),C(0xf2f7ff),C(0x173679)},
    {"warm-sand", L"Warm Sand", L"Warm paper",
     C(0xf3ede4),C(0xfaf6f0),C(0xece2d4),C(0xfffdf9),C(0xe2d7c8),C(0x26201b),C(0x665a4f),C(0x9c8f81),C(0xc8622e),C(0x2a231f),C(0xd7cbc0),C(0x4d3527),C(0xfdede1)},
    {"midnight-slate", L"Midnight Slate", L"Deep blue",
     C(0x131a2b),C(0x0f1524),C(0x1c2740),C(0x1a2338),C(0x26334f),C(0xe7eefb),C(0x9aa9c4),C(0x687897),C(0x3b8bff),C(0x0c1220),C(0x9db0ce),C(0x172e54),C(0xebf3ff)},
    {"graphite-pro", L"Graphite Pro", L"Carbon gray",
     C(0x17191e),C(0x131519),C(0x242731),C(0x20232b),C(0x2d313d),C(0xeceef4),C(0x9da3b2),C(0x6c7383),C(0x6b72ff),C(0x111216),C(0xa5aab8),C(0x252642),C(0xefeffe)},
    {"forest-night", L"Forest Night", L"Soft forest green",
     C(0x111d18),C(0x0d1713),C(0x1a2d25),C(0x172720),C(0x243b32),C(0xe4f2ec),C(0x92afa3),C(0x617d72),C(0x1eb880),C(0x0b1411),C(0x9dbab0),C(0x143629),C(0xdefce9)}
};
static BOOL system_dark(void)
{
    DWORD light = 1, bytes = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &bytes);
    return !light;
}
void hb_win_theme_free(hb_win_theme *t)
{
    if (t->content) DeleteObject(t->content);
    if (t->sidebar) DeleteObject(t->sidebar);
    if (t->card) DeleteObject(t->card);
    if (t->name_font) DeleteObject(t->name_font);
    if (t->detail_font) DeleteObject(t->detail_font);
    t->name_font = t->detail_font = NULL;
    t->content = t->sidebar = t->card = NULL;
}
void hb_win_theme_load(hb_win_app *a)
{
    hb_win_theme *t = &a->theme;
    hb_obj *settings = NULL;
    int index = 0;
    BOOL dark = FALSE;
    if (hb_vault_settings(a->store.vault, &settings) == HB_OK && settings) {
        const char *skin = hb_obj_get_str(settings, "app_theme");
        const char *mode = hb_obj_get_str(settings, "ui_theme");
        for (int i = 0; skin && i < 6; ++i)
            if (!strcmp(skin, palettes[i].id)) index = i;
        dark = mode && !strcmp(mode, "dark");
        if (mode && !strcmp(mode, "system")) dark = system_dark();
        else if (!mode) dark = index >= 3;
    }
    hb_obj_free(settings);
    index = index % 3 + (dark ? 3 : 0);
    t->selected = index;
    t->palette = &palettes[index];
    HIGHCONTRASTW contrast = {sizeof(contrast), 0, NULL};
    t->high_contrast = SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0)
        && (contrast.dwFlags & HCF_HIGHCONTRASTON);
    if (t->high_contrast) {
        t->accessible = palettes[index];
        t->accessible.content = t->accessible.sidebar = t->accessible.card = GetSysColor(COLOR_WINDOW);
        t->accessible.text = t->accessible.secondary = t->accessible.muted = GetSysColor(COLOR_WINDOWTEXT);
        t->accessible.active = GetSysColor(COLOR_HIGHLIGHT);
        t->accessible.accent = GetSysColor(COLOR_HIGHLIGHTTEXT);
        t->accessible.line = GetSysColor(COLOR_WINDOWTEXT);
        t->accessible.titlebar = GetSysColor(COLOR_WINDOW);
        t->accessible.tab_text = GetSysColor(COLOR_WINDOWTEXT);
        t->accessible.tab_active = GetSysColor(COLOR_HIGHLIGHT);
        t->accessible.tab_active_text = GetSysColor(COLOR_HIGHLIGHTTEXT);
        t->palette = &t->accessible;
    }
    hb_win_theme_free(t);
    t->content = CreateSolidBrush(t->palette->content);
    t->sidebar = CreateSolidBrush(t->palette->sidebar);
    t->card = CreateSolidBrush(t->palette->card);
    t->name_font = CreateFontW(-12,0,0,0,FW_SEMIBOLD,FALSE,FALSE,FALSE,
        DEFAULT_CHARSET,OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,
        DEFAULT_PITCH|FF_SWISS,L"Segoe UI");
    t->detail_font = CreateFontW(-10,0,0,0,FW_NORMAL,FALSE,FALSE,FALSE,
        DEFAULT_CHARSET,OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,
        DEFAULT_PITCH|FF_SWISS,L"Segoe UI");
    if (a->hwnd) RedrawWindow(a->hwnd, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN);
}
void hb_win_theme_create_cards(hb_win_app *a)
{
    for (int i = 0; i < 6; ++i) {
        a->theme.cards[i] = CreateWindowExW(0, L"BUTTON", palettes[i].name,
            WS_CHILD | WS_TABSTOP | BS_OWNERDRAW, 0, 0, 240, 110,
            a->hwnd, (HMENU)(INT_PTR)(630+i), GetModuleHandleW(NULL), NULL);
        SendMessageW(a->theme.cards[i], WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    }
}
void hb_win_theme_layout(hb_win_app *a, int width)
{
    int card_width = (width - 320 - 24) / 3;
    if (card_width < 1) card_width = 1;
    for (int i = 0; i < 6; ++i) {
        MoveWindow(a->theme.cards[i], 270+(i%3)*(card_width+12),
                   212+(i/3)*120, card_width, 110, TRUE);
        ShowWindow(a->theme.cards[i], a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    }
}
BOOL hb_win_theme_select(hb_win_app *a, int index)
{
    if (index < 0 || index >= 6) return FALSE;
    hb_obj *settings = NULL;
    if (hb_vault_settings(a->store.vault, &settings) != HB_OK || !settings) return FALSE;
    hb_obj_set_str(settings, "app_theme", palettes[index].id);
    hb_obj_set_str(settings, "ui_theme", index < 3 ? "light" : "dark");
    hb_err result = hb_vault_put(a->store.vault, settings);
    hb_obj_free(settings);
    if (result != HB_OK) return FALSE;
    hb_win_theme_load(a);
    SendMessageW(a->settings_ui_theme, CB_SETCURSEL, index < 3 ? 1 : 2, 0);
    return TRUE;
}
static void fill(HDC dc, const RECT *r, COLORREF color)
{
    SetDCBrushColor(dc, color);
    FillRect(dc, r, (HBRUSH)GetStockObject(DC_BRUSH));
}
static void rounded(HDC dc, RECT r, int radius, COLORREF bg, COLORREF border)
{
    SetDCBrushColor(dc, bg); SetDCPenColor(dc, border);
    HGDIOBJ brush = SelectObject(dc, GetStockObject(DC_BRUSH));
    HGDIOBJ pen = SelectObject(dc, GetStockObject(DC_PEN));
    RoundRect(dc, r.left, r.top, r.right, r.bottom, radius, radius);
    SelectObject(dc, pen); SelectObject(dc, brush);
}
static void preview(HDC dc, RECT r, const hb_win_palette *p)
{
    rounded(dc, r, 7, p->content, p->line);
    int saved = SaveDC(dc);
    HRGN region = CreateRoundRectRgn(r.left+1,r.top+1,r.right-1,r.bottom-1,7,7);
    SelectClipRgn(dc, region); DeleteObject(region);
    RECT bar = {r.left, r.top, r.right, r.top+14}; fill(dc, &bar, p->titlebar);
    for (int i=0; i<3; ++i) {
        RECT dot = {r.left+7+i*7, r.top+5, r.left+11+i*7, r.top+9};
        rounded(dc, dot, 4, p->muted, p->muted);
    }
    RECT tab={r.left+32,r.top+4,r.left+50,r.top+11}; fill(dc,&tab,p->secondary);
    tab.left+=23;tab.right+=29;fill(dc,&tab,p->accent);
    int split = r.left + (r.right-r.left)*24/100;
    RECT side={r.left,r.top+14,split,r.bottom};fill(dc,&side,p->sidebar);
    for(int i=0;i<3;++i) {
        RECT line={r.left+6,r.top+22+i*10,split-6,r.top+26+i*10};
        fill(dc,&line,i?p->line:p->accent);
    }
    int cw=(r.right-split-18)/2;
    for(int i=0;i<4;++i) {
        int x=split+6+(i%2)*(cw+6), y=r.top+20+(i/2)*19;
        RECT card={x,y,x+cw,y+14};rounded(dc,card,3,p->card,p->line);
        RECT icon={x+4,y+4,x+10,y+10};fill(dc,&icon,p->accent);
        RECT line={x+14,y+5,x+cw-4,y+8};fill(dc,&line,p->muted);
    }
    RestoreDC(dc,saved);
}
static void theme_card(hb_win_app *a, const DRAWITEMSTRUCT *d)
{
    int index=(int)d->CtlID-630;
    const hb_win_palette *p=a->theme.palette, *candidate=&palettes[index];
    HDC dc=d->hDC;
    RECT r=d->rcItem;
    fill(dc,&r,p->content);
    BOOL selected=index==a->theme.selected;
    RECT frame=r;InflateRect(&frame,-2,-2);
    if(selected) rounded(dc,r,12,p->active,p->active);
    rounded(dc,frame,10,p->card,selected?p->accent:p->line);
    RECT mini={r.left+10,r.top+10,r.right-10,r.top+74};
    preview(dc,mini,candidate);
    SetBkMode(dc,TRANSPARENT);SelectObject(dc,a->theme.name_font);
    SetTextColor(dc,selected?p->accent:p->text);
    RECT text={r.left+10,r.top+81,r.right-10,r.bottom-6};
    DrawTextW(dc,candidate->name,-1,&text,DT_SINGLELINE|DT_TOP|DT_NOPREFIX);
    SIZE name;GetTextExtentPoint32W(dc,candidate->name,(int)wcslen(candidate->name),&name);
    if(selected) TextOutW(dc,text.left+name.cx+4,text.top,L"\x2713",1);
    RECT detail=text;detail.left+=name.cx+(selected?25:12);
    SetTextColor(dc,p->muted);
    SelectObject(dc,a->theme.detail_font);
    /* Keep both labels complete even on a narrow window. */
    DrawTextW(dc,candidate->detail,-1,&detail,DT_SINGLELINE|DT_RIGHT|DT_TOP|DT_NOPREFIX);
    if(d->itemState & ODS_FOCUS) {InflateRect(&frame,-4,-4);DrawFocusRect(dc,&frame);}
}
static BOOL draw_control(hb_win_app *a, const DRAWITEMSTRUCT *d)
{
    const hb_win_palette *p=a->theme.palette;
    if(d->CtlType==ODT_BUTTON && d->CtlID>=630 && d->CtlID<636) {
        theme_card(a,d);return TRUE;
    }
    if(d->CtlType==ODT_BUTTON) {
        BOOL nav=d->CtlID>=100 && d->CtlID<100+HB_WIN_PAGE_COUNT;
        BOOL selected=nav && (int)d->CtlID==100+(int)a->page;
        BOOL pressed=(d->itemState&ODS_SELECTED)!=0;
        BOOL disabled=(d->itemState&ODS_DISABLED)!=0;
        BOOL primary=d->CtlID==301 || d->CtlID==304 || d->CtlID==514;
        RECT r=d->rcItem, box=r;
        fill(d->hDC,&r,nav?p->sidebar:p->content);
        InflateRect(&box,-1,-1);
        COLORREF bg=selected||pressed?p->active:nav?p->sidebar:primary?(a->theme.high_contrast?p->active:p->accent):p->card;
        rounded(d->hDC,box,10,bg,nav?bg:p->line);
        SetBkMode(d->hDC,TRANSPARENT);
        SetTextColor(d->hDC,disabled?p->muted:selected?p->accent:
            primary&&!pressed?(a->theme.high_contrast?GetSysColor(COLOR_HIGHLIGHTTEXT):RGB(255,255,255)):p->text);
        SelectObject(d->hDC,a->ui_font);
        wchar_t text[256];GetWindowTextW(d->hwndItem,text,256);
        RECT label=r;
        if(nav) label.left+=18;
        DrawTextW(d->hDC,text,-1,&label,DT_SINGLELINE|DT_VCENTER|(nav?DT_LEFT:DT_CENTER)|DT_NOPREFIX);
        if(d->itemState&ODS_FOCUS) {InflateRect(&box,-4,-4);DrawFocusRect(d->hDC,&box);}
        return TRUE;
    }
    if(d->CtlType==ODT_LISTBOX) {
        BOOL selected=(d->itemState&ODS_SELECTED)!=0;
        fill(d->hDC,&d->rcItem,selected?p->active:p->card);
        if(d->itemID!=(UINT)-1) {
            LRESULT length=SendMessageW(d->hwndItem,LB_GETTEXTLEN,d->itemID,0);
            if(length>=0 && length<65536) {
                wchar_t *text=calloc((size_t)length+1,sizeof(*text));
                if(text) {
                    SendMessageW(d->hwndItem,LB_GETTEXT,d->itemID,(LPARAM)text);
                    SetBkMode(d->hDC,TRANSPARENT);SelectObject(d->hDC,a->ui_font);
                    SetTextColor(d->hDC,selected?p->accent:p->text);
                    RECT label=d->rcItem;label.left+=14;label.right-=10;
                    DrawTextW(d->hDC,text,-1,&label,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
                    free(text);
                }
            }
        }
        if(d->itemState&ODS_FOCUS) DrawFocusRect(d->hDC,&d->rcItem);
        return TRUE;
    }
    return FALSE;
}
BOOL hb_win_theme_message(hb_win_app *a, HWND window, UINT message,
                          WPARAM wp, LPARAM lp, LRESULT *result)
{
    if(!a || !a->theme.palette) return FALSE;
    hb_win_theme *t=&a->theme; const hb_win_palette *p=t->palette;
    *result=0;
    switch(message) {
    case WM_DRAWITEM:
        {
            int saved=SaveDC(((const DRAWITEMSTRUCT *)lp)->hDC);
            BOOL drawn=draw_control(a,(const DRAWITEMSTRUCT *)lp);
            RestoreDC(((const DRAWITEMSTRUCT *)lp)->hDC,saved);
            if(drawn) {*result=TRUE;return TRUE;}
        }
        break;
    case WM_MEASUREITEM: {
        MEASUREITEMSTRUCT *m=(MEASUREITEMSTRUCT *)lp;
        if(m->CtlType==ODT_LISTBOX) {m->itemHeight=40;*result=TRUE;return TRUE;}
        break;
    }
    case WM_ERASEBKGND: {
        RECT r;GetClientRect(window,&r);
        FillRect((HDC)wp,&r,window==a->sidebar || window==a->navigation?t->sidebar:t->content);
        *result=1;return TRUE;
    }
    case WM_CTLCOLORSTATIC:
    case WM_CTLCOLOREDIT:
    case WM_CTLCOLORLISTBOX:
    case WM_CTLCOLORBTN: {
        HWND control=(HWND)lp;
        BOOL side=control==a->sidebar || GetParent(control)==a->sidebar || GetParent(control)==a->navigation;
        BOOL input=message==WM_CTLCOLOREDIT || message==WM_CTLCOLORLISTBOX;
        COLORREF bg=side?p->sidebar:input?p->card:p->content;
        SetBkColor((HDC)wp,bg);
        SetTextColor((HDC)wp,control==a->status?p->secondary:p->text);
        *result=(LRESULT)(side?t->sidebar:input?t->card:t->content);
        return TRUE;
    }
    }
    return FALSE;
}
