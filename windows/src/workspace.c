#include "hb_win.h"
#include "hb_win_layout.h"
#include <commctrl.h>
#include <windowsx.h>
#include <imm.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

typedef struct workspace workspace;
typedef struct {
    workspace *owner;
    hb_win_slot slot;
    HWND content, header, close, picker, hosts, local, connect, broadcast;
    hb_obj **choices;
    size_t choice_count;
    BOOL opening, laying_out;
    int scroll;
} pane;
typedef struct {
    uint64_t id;
    wchar_t title[512], custom_title[81];
    double tab_width, tab_from, tab_to;
    int tab_cells;
    BOOL collapsed;
    hb_win_layout layout;
    pane *panes[HB_WIN_PANES]; /* model creation order */
    BOOL broadcasting, broadcast_prompt;
    unsigned participants;
    uint64_t broadcast_revision;
    hb_win_input_target targets[HB_WIN_PANES];
    wchar_t broadcast_note[128];
} workspace_tab;
struct workspace {
    HWND hwnd, tabs, close, add, reconnect, layout_button, broadcast, tab_tooltip;
    HWND rename_edit, rename_previous;
    uint64_t rename_tab;
    BOOL rename_composing, rename_changing, tab_menu_open;
    HIMAGELIST tab_images;
    int tab_mode, tab_base, tab_space;
    BOOL tab_laying_out, tab_animating;
    ULONGLONG tab_started;
    hb_win_app *app;
    workspace_tab **items;
    size_t count, capacity;
    int active, hover_gap;
    uint64_t next_id, drag_tab, drag_serial;
    unsigned tab_activation_keys;
    BOOL destroying, close_pending;
    struct {
        HWND origin, content;
        pane *identity;
        hb_win_slot source, target;
        POINT start, point;
        BOOL tab, active, detach, tab_target;
        hb_win_dock zone;
        HWND source_layer, preview, hint;
        RECT preview_from, preview_to;
        ULONGLONG preview_started;
        BOOL preview_set;
    } gesture;
};
static workspace *state(HWND hwnd) {return (workspace *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);}
static void arrange(workspace *w);
static void tabs_layout(workspace *w);
static void tabs_tick(workspace *w);
static void tabs_finish(workspace *w);
static void rename_place(workspace *w);
static void rename_finish(workspace *w,BOOL commit,BOOL restore);
static void rename_begin(workspace *w,workspace_tab *t);
static void rename_normalize(workspace *w);
static void tab_menu(workspace *w,workspace_tab *t,POINT at);
static LRESULT CALLBACK rename_proc(HWND,UINT,WPARAM,LPARAM,UINT_PTR,DWORD_PTR);
static void activate(workspace *w,int index);
static void close_pane(workspace *w,hb_win_slot slot,BOOL whole_tab);
static void close_tab(workspace *w,uint64_t id);
static void layout_menu(workspace *w,workspace_tab *tab,POINT at);
static LRESULT CALLBACK header_proc(HWND,UINT,WPARAM,LPARAM);
static LRESULT CALLBACK picker_proc(HWND,UINT,WPARAM,LPARAM);
static LRESULT CALLBACK picker_control_proc(HWND,UINT,WPARAM,LPARAM,UINT_PTR,DWORD_PTR);
static void picker_layout(pane *p);
static void broadcast_stop(workspace *w,workspace_tab *t,const wchar_t *reason);
static void broadcast_choose(workspace *w,workspace_tab *t,unsigned selected);
static BOOL broadcast_validate(workspace *w,workspace_tab *t);
static void broadcast_refresh(workspace *w);
static void gesture_cancel(workspace *w);
static BOOL gesture_begin(workspace *w,HWND hwnd,hb_win_slot slot,BOOL tab,POINT point);
static BOOL gesture_event(workspace *w,HWND hwnd,UINT msg,WPARAM wp,LPARAM lp);
static void gesture_tick(workspace *w);
static LRESULT CALLBACK layer_proc(HWND,UINT,WPARAM,LPARAM);
static workspace_tab *tab_find(workspace *w,uint64_t id)
{
    if(w && !w->destroying) for(size_t i=0;i<w->count;++i)
        if(w->items[i]->id==id) return w->items[i];
    return NULL;
}
static workspace_tab *current(workspace *w)
{
    return w && w->active>=0 && (size_t)w->active<w->count?w->items[w->active]:NULL;
}
static pane *slot_find(workspace *w,hb_win_slot slot)
{
    workspace_tab *t=tab_find(w,slot.tab);
    int i=t?hb_win_layout_index(&t->layout,slot.pane):-1;
    return i>=0?t->panes[i]:NULL;
}
static pane *focused(workspace_tab *t)
{
    return t && t->layout.count?t->panes[t->layout.focused]:NULL;
}
static BOOL splittable(workspace_tab *t)
{
    pane *p=focused(t);
    return p && (!p->content || hb_win_terminal_is_terminal(p->content));
}
static HWND focus_target(pane *p)
{
    return p?(p->content?p->content:p->local):NULL;
}
static COLORREF broadcast_green(workspace *w)
{
    if(w->app->theme.high_contrast) return GetSysColor(COLOR_WINDOWTEXT);
    COLORREF bg=w->app->theme.palette->card;
    return GetRValue(bg)+GetGValue(bg)+GetBValue(bg)>384?RGB(18,120,65):RGB(63,217,127);
}
static void cancel_drag(workspace *w)
{
    gesture_cancel(w);
    w->drag_serial=0; w->drag_tab=0; w->hover_gap=-1;
    if(GetCapture()==w->hwnd) ReleaseCapture();
    InvalidateRect(w->hwnd,NULL,FALSE);
}
static void title_update(workspace *w,workspace_tab *t)
{
    wchar_t title[512]=L"Workspace";
    if(!t->layout.workspace && t->layout.count)
        GetWindowTextW(t->panes[0]->content,title,512);
    for(size_t i=0;i<w->count;++i) if(w->items[i]==t) {
        wcscpy_s(t->title,512,t->custom_title[0]?t->custom_title:title);
        TOOLINFOW tool={0};tool.cbSize=TTTOOLINFOW_V2_SIZE;tool.hwnd=w->tabs;
        tool.uId=(UINT_PTR)t->id;tool.lpszText=t->title;
        SendMessageW(w->tab_tooltip,TTM_UPDATETIPTEXTW,0,(LPARAM)&tool);
        tabs_layout(w);
        NotifyWinEvent(EVENT_OBJECT_NAMECHANGE,w->tabs,OBJID_CLIENT,(LONG)i+1);
        break;
    }
    InvalidateRect(w->tabs,NULL,FALSE);
}
static void view_free(pane *p)
{
    if(!p) return;
    if(p->owner->gesture.identity==p) gesture_cancel(p->owner);
    if(p->header) DestroyWindow(p->header);
    if(p->picker) DestroyWindow(p->picker);
    hb_obj_list_free(p->choices,p->choice_count);
    free(p);
}
static HWND button(workspace *w,HWND parent,const wchar_t *text,int id)
{
    HWND h=CreateWindowExW(0,L"BUTTON",text,WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_OWNERDRAW,
        0,0,20,20,parent,(HMENU)(INT_PTR)id,GetModuleHandleW(NULL),NULL);
    SendMessageW(h,WM_SETFONT,(WPARAM)w->app->ui_font,TRUE);
    return h;
}
static pane *view_new(workspace *w,uint64_t tab,uint64_t id,HWND content)
{
    pane *p=calloc(1,sizeof(*p));
    if(!p) return NULL;
    p->owner=w; p->slot=(hb_win_slot){tab,id}; p->content=content;
    p->header=CreateWindowExW(0,L"HarborPaneHeader",L"Pane",WS_CHILD|WS_CLIPCHILDREN|WS_TABSTOP,
        0,0,1,1,w->hwnd,NULL,GetModuleHandleW(NULL),p);
    if(!p->header) {view_free(p); return NULL;}
    p->close=button(w,p->header,L"Close pane",589);
    p->broadcast=button(w,p->header,L"Broadcasting",594);
    ShowWindow(p->broadcast,SW_HIDE);
    wchar_t title[512]=L"Choose a host";
    if(content) GetWindowTextW(content,title,512);
    SetWindowTextW(p->header,title);
    if(!content) {
        p->picker=CreateWindowExW(0,L"HarborPanePicker",L"Choose a host",WS_CHILD|WS_CLIPCHILDREN,
            0,0,1,1,w->hwnd,NULL,GetModuleHandleW(NULL),p);
        if(!p->picker) {view_free(p); return NULL;}
        p->local=button(w,p->picker,L"Local terminal",590);
        p->connect=button(w,p->picker,L"Connect SSH",592);
        p->hosts=CreateWindowExW(WS_EX_CLIENTEDGE,L"LISTBOX",L"SSH hosts",
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|WS_VSCROLL|LBS_NOTIFY|LBS_NOINTEGRALHEIGHT,
            0,0,1,1,p->picker,(HMENU)591,GetModuleHandleW(NULL),NULL);
        SendMessageW(p->hosts,WM_SETFONT,(WPARAM)w->app->ui_font,TRUE);
        SetWindowSubclass(p->local,picker_control_proc,1,(DWORD_PTR)p);
        SetWindowSubclass(p->hosts,picker_control_proc,1,(DWORD_PTR)p);
        SetWindowSubclass(p->connect,picker_control_proc,1,(DWORD_PTR)p);
        if(hb_vault_list(w->app->store.vault,"host",&p->choices,&p->choice_count)==HB_OK) {
            for(size_t i=0;i<p->choice_count;++i) {
                hb_obj *o=p->choices[i];
                const char *proto=hb_obj_get_str(o,"proto");
                if(hb_obj_tombstone(o) || (proto && *proto && strcmp(proto,"ssh"))) continue;
                wchar_t name[256]=L"SSH",address[256]=L"",line[520];
                const char *n=hb_obj_get_str(o,"name"),*a=hb_obj_get_str(o,"address");
                if(n) MultiByteToWideChar(CP_UTF8,0,n,-1,name,256);
                if(a) MultiByteToWideChar(CP_UTF8,0,a,-1,address,256);
                swprintf_s(line,520,L"%ls  %ls",name,address);
                LRESULT index=SendMessageW(p->hosts,LB_ADDSTRING,0,(LPARAM)line);
                if(index>=0) SendMessageW(p->hosts,LB_SETITEMDATA,index,(LPARAM)i);
            }
        }
        if(SendMessageW(p->hosts,LB_GETCOUNT,0,0)>0) SendMessageW(p->hosts,LB_SETCURSEL,0,0);
        else EnableWindow(p->connect,FALSE);
    }
    return p;
}
static workspace_tab *tab_new(workspace *w,pane *existing,HWND content)
{
    if(w->count==w->capacity) {
        size_t cap=w->capacity?w->capacity*2:8;
        workspace_tab **items=realloc(w->items,cap*sizeof(*items));
        if(!items) return NULL;
        w->items=items; w->capacity=cap;
    }
    workspace_tab *t=calloc(1,sizeof(*t));
    if(!t) return NULL;
    t->id=++w->next_id; t->tab_cells=-1;
    pane *p=existing?existing:view_new(w,t->id,++w->next_id,content);
    if(!p) {free(t); return NULL;}
    TCITEMW item={0}; item.mask=TCIF_TEXT; item.pszText=L"Workspace";
    if(TabCtrl_InsertItem(w->tabs,(int)w->count,&item)<0) {
        if(!existing) view_free(p);
        free(t); return NULL;
    }
    p->slot.tab=t->id; t->panes[0]=p;
    hb_win_layout_init(&t->layout,p->slot.pane,p->content!=NULL);
    w->items[w->count++]=t;
    /* The classic common-controls implementation rejects the v6 reserved field. */
    TOOLINFOW tool={0};tool.cbSize=TTTOOLINFOW_V2_SIZE;tool.hwnd=w->tabs;
    tool.uId=(UINT_PTR)t->id;tool.uFlags=TTF_SUBCLASS|TTF_TRANSPARENT;
    tool.lpszText=t->title;
    SendMessageW(w->tab_tooltip,TTM_ADDTOOLW,0,(LPARAM)&tool);
    title_update(w,t);
    return t;
}
/* Native item text acts as a pixel-measured layout spacer. TCM_GETITEM below
 * exposes the original title to MSAA/UIA clients; geometry, hit testing, tab
 * selection and overflow remain owned by the system tab control. */
static BOOL tabs_animate(workspace *w)
{
    BOOL enabled=TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION,0,&enabled,0);
    return enabled && IsWindowVisible(w->hwnd) && !IsIconic(w->app->hwnd);
}
static void tabs_tools(workspace *w)
{
    for(size_t i=0;i<w->count;++i) {
        TOOLINFOW tool={0};tool.cbSize=TTTOOLINFOW_V2_SIZE;tool.hwnd=w->tabs;
        tool.uId=(UINT_PTR)w->items[i]->id;
        if(w->items[i]->id!=w->rename_tab) TabCtrl_GetItemRect(w->tabs,(int)i,&tool.rect);
        SendMessageW(w->tab_tooltip,TTM_NEWTOOLRECTW,0,(LPARAM)&tool);
    }
}
static void tabs_apply(workspace *w,BOOL reveal)
{
    if(!w->tabs || !w->count) return;
    /* Paint invalidations coalesce normally while these item updates run. */
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        int cells=(int)((t->tab_width-w->tab_base)/w->tab_space+.5);
        if(cells<0) cells=0;
        if(cells>255) cells=255;
        if(cells!=t->tab_cells) {
            wchar_t spacer[256];
            for(int n=0;n<cells;++n) spacer[n]=0x200a;
            spacer[cells]=0;
            TCITEMW item={0};item.mask=TCIF_TEXT|TCIF_IMAGE;item.pszText=spacer;item.iImage=0;
            TabCtrl_SetItem(w->tabs,(int)i,&item);t->tab_cells=cells;
        }
    }
    if(reveal && w->active>=0) TabCtrl_SetCurSel(w->tabs,w->active);
    tabs_tools(w);
    rename_place(w);
    RedrawWindow(w->tabs,NULL,NULL,RDW_INVALIDATE|RDW_ALLCHILDREN);
}
static void tabs_sample(workspace *w)
{
    if(!w->tab_animating) return;
    double t=(double)(GetTickCount64()-w->tab_started)/260.;
    if(t>1.) t=1.;
    /* CSS ease: solve cubic-bezier(.25,.1,.25,1) against elapsed time. */
    double lo=0.,hi=1.;
    for(int i=0;i<16;++i) {
        double u=(lo+hi)/2.,v=1.-u;
        double x=3.*v*v*u*.25+3.*v*u*u*.25+u*u*u;
        if(x<t) lo=u;else hi=u;
    }
    double u=(lo+hi)/2.,v=1.-u;
    double eased=3.*v*v*u*.1+3.*v*u*u+u*u*u;
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *tab=w->items[i];
        tab->tab_width=t>=1.?tab->tab_to:tab->tab_from+(tab->tab_to-tab->tab_from)*eased;
    }
    if(t>=1.) {w->tab_animating=FALSE;KillTimer(w->hwnd,5);}
}
static void tabs_finish(workspace *w)
{
    if(!w->tabs) return;
    w->tab_animating=FALSE;KillTimer(w->hwnd,5);
    for(size_t i=0;i<w->count;++i) w->items[i]->tab_width=w->items[i]->tab_to;
    tabs_apply(w,TRUE);
}
static void tabs_tick(workspace *w)
{
    if(!tabs_animate(w)) {tabs_finish(w);return;}
    tabs_sample(w);tabs_apply(w,!w->tab_animating);
}
static BOOL tab_files(workspace_tab *t)
{
    pane *p=focused(t);
    wchar_t cls[64]={0};
    if(p && p->content) GetClassNameW(p->content,cls,64);
    return !t->layout.workspace && !wcscmp(cls,L"HarborSftpTab");
}
static void tabs_layout(workspace *w)
{
    if(w->destroying || w->tab_laying_out || !w->tabs || !w->count) return;
    w->tab_laying_out=TRUE;
    tabs_sample(w);
    HDC dc=GetDC(w->tabs);HGDIOBJ font=SelectObject(dc,w->app->ui_font);
    if(!w->tab_base) {
        TCITEMW item={0};item.mask=TCIF_TEXT|TCIF_IMAGE;item.pszText=L"";item.iImage=0;
        TabCtrl_SetItem(w->tabs,0,&item);w->items[0]->tab_cells=-1;
        RECT r;TabCtrl_GetItemRect(w->tabs,0,&r);w->tab_base=r.right-r.left;
        if(w->tab_base<1) w->tab_base=42;
        wchar_t hair=0x200a;SIZE space;GetTextExtentPoint32W(dc,&hair,1,&space);
        w->tab_space=space.cx>0?space.cx:1;
    }
    RECT client;GetClientRect(w->tabs,&client);
    double total=0.;
    for(size_t i=0;i<w->count;++i) {
        SIZE text;GetTextExtentPoint32W(dc,w->items[i]->title,(int)wcslen(w->items[i]->title),&text);
        int width=(text.cx>180?180:text.cx)+54;
        if((int)i==w->active && width<156) width=156;
        if(w->items[i]->id==w->rename_tab && width<190) width=190;
        total+=width;
    }
    BOOL overflow=total>client.right-8,changed=FALSE,different=FALSE;
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        BOOL compact=(int)i!=w->active && t->id!=w->rename_tab &&
            (w->tab_mode==1 || (tab_files(t) && w->count>1) || (!w->tab_mode && overflow));
        SIZE text;GetTextExtentPoint32W(dc,t->title,(int)wcslen(t->title),&text);
        int width=compact?w->tab_base:(text.cx>180?180:text.cx)+54;
        if((int)i==w->active && width<156) width=156;
        if(t->id==w->rename_tab && width<190) width=190;
        t->collapsed=compact;
        if(t->tab_to!=width) changed=TRUE;
        t->tab_to=width;
        if(!t->tab_width) t->tab_width=width;
        if(t->tab_width!=t->tab_to) different=TRUE;
    }
    SelectObject(dc,font);ReleaseDC(w->tabs,dc);
    if(changed) {
        for(size_t i=0;i<w->count;++i) w->items[i]->tab_from=w->items[i]->tab_width;
        w->tab_started=GetTickCount64();
        w->tab_animating=different && tabs_animate(w);
        if(w->tab_animating) SetTimer(w->hwnd,5,15,NULL);
        else tabs_finish(w);
    } else if(!tabs_animate(w) && w->tab_animating) tabs_finish(w);
    tabs_apply(w,!w->tab_animating);
    w->tab_laying_out=FALSE;
}
void hb_win_workspace_reload_tab_mode(HWND hwnd)
{
    workspace *w=state(hwnd);if(!w || w->destroying) return;
    hb_obj *settings=NULL;w->tab_mode=0;
    if(hb_vault_settings(w->app->store.vault,&settings)==HB_OK && settings) {
        const char *mode=hb_obj_get_str(settings,"tab_mode");
        w->tab_mode=mode && !strcmp(mode,"always")?1:mode && !strcmp(mode,"never")?2:0;
    }
    hb_obj_free(settings);tabs_layout(w);
}
static void tab_icon(workspace_tab *t,HDC dc,RECT r,COLORREF color)
{
    int x=r.left,y=(r.top+r.bottom-16)/2;
    HPEN pen=CreatePen(PS_SOLID,1,color);HGDIOBJ old=SelectObject(dc,pen);
    HGDIOBJ brush=SelectObject(dc,GetStockObject(NULL_BRUSH));
    pane *p=focused(t);
    if(p && hb_win_new_tab_is(p->content)) {
        MoveToEx(dc,x+8,y+2,NULL);LineTo(dc,x+8,y+14);
        MoveToEx(dc,x+2,y+8,NULL);LineTo(dc,x+14,y+8);
    } else if(tab_files(t)) {
        MoveToEx(dc,x,y+3,NULL);LineTo(dc,x+6,y+3);LineTo(dc,x+8,y+5);
        LineTo(dc,x+16,y+5);LineTo(dc,x+16,y+14);LineTo(dc,x,y+14);LineTo(dc,x,y+3);
    } else {
        RoundRect(dc,x,y,x+16,y+16,3,3);
        if(t->layout.workspace) {MoveToEx(dc,x+8,y,NULL);LineTo(dc,x+8,y+16);}
        else {
            MoveToEx(dc,x+3,y+4,NULL);LineTo(dc,x+7,y+8);LineTo(dc,x+3,y+12);
            MoveToEx(dc,x+9,y+12,NULL);LineTo(dc,x+13,y+12);
        }
    }
    SelectObject(dc,brush);SelectObject(dc,old);DeleteObject(pen);
}
/* Preserve native hit testing, accessibility and overflow; replace painting only. */
static void paint_tabs(workspace *w, HDC dc)
{
    const hb_win_palette *p=w->app->theme.palette;
    RECT client; GetClientRect(w->tabs,&client);
    int saved=SaveDC(dc);
    HBRUSH background=CreateSolidBrush(p->titlebar);
    FillRect(dc,&client,background); DeleteObject(background);
    SelectObject(dc,w->app->ui_font); SetBkMode(dc,TRANSPARENT);
    int selected=TabCtrl_GetCurSel(w->tabs);
    for(int i=0;i<TabCtrl_GetItemCount(w->tabs);++i) {
        RECT r;
        if(!TabCtrl_GetItemRect(w->tabs,i,&r) || r.right<=0 || r.left>=client.right) continue;
        r.top=2; r.bottom=34; InflateRect(&r,-3,0);
        if(i==selected) {
            HBRUSH fill=CreateSolidBrush(p->tab_active);
            HGDIOBJ old_brush=SelectObject(dc,fill);
            HGDIOBJ old_pen=SelectObject(dc,GetStockObject(NULL_PEN));
            RoundRect(dc,r.left,r.top,r.right,r.bottom,8,8);
            SelectObject(dc,old_pen); SelectObject(dc,old_brush); DeleteObject(fill);
        }
        wchar_t title[256]={0};
        TCITEMW item={0}; item.mask=TCIF_TEXT; item.pszText=title; item.cchTextMax=256;
        TabCtrl_GetItem(w->tabs,i,&item);
        SetTextColor(dc,i==selected?p->tab_active_text:p->tab_text);
        RECT icon=r;icon.left+=w->items[i]->collapsed?(r.right-r.left-16)/2:12;
        tab_icon(w->items[i],dc,icon,i==selected?p->tab_active_text:p->tab_text);
        if(!w->items[i]->collapsed && w->items[i]->id!=w->rename_tab) {
            RECT text=r; text.left+=38;text.right-=12;
            DrawTextW(dc,title,-1,&text,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
        }
        if(GetFocus()==w->tabs && TabCtrl_GetCurFocus(w->tabs)==i &&
           !(SendMessageW(w->tabs,WM_QUERYUISTATE,0,0)&UISF_HIDEFOCUS)) {
            InflateRect(&r,-2,-2); DrawFocusRect(dc,&r);
        }
    }
    RestoreDC(dc,saved);
}
static LRESULT CALLBACK tabs_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,
                                  UINT_PTR id,DWORD_PTR data)
{
    workspace *w=(workspace *)data;
    if((msg==TCM_GETITEMW || msg==TCM_GETITEMA) && wp<w->count) {
        LRESULT result=DefSubclassProc(hwnd,msg,wp,lp);
        if(result && msg==TCM_GETITEMW) {
            TCITEMW *item=(TCITEMW *)lp;
            if((item->mask&TCIF_TEXT) && item->pszText && item->cchTextMax>0)
                wcsncpy_s(item->pszText,(size_t)item->cchTextMax,w->items[wp]->title,_TRUNCATE);
        } else if(result) {
            TCITEMA *item=(TCITEMA *)lp;
            if((item->mask&TCIF_TEXT) && item->pszText && item->cchTextMax>0) {
                char title[2048]={0};
                WideCharToMultiByte(CP_ACP,0,w->items[wp]->title,-1,title,2048,NULL,NULL);
                strncpy_s(item->pszText,(size_t)item->cchTextMax,title,_TRUNCATE);
            }
        }
        return result;
    }
    if(gesture_event(w,hwnd,msg,wp,lp)) return 0;
    if(msg==WM_HSCROLL) {
        LRESULT result=DefSubclassProc(hwnd,msg,wp,lp);tabs_tools(w);rename_place(w);return result;
    }
    if(msg==WM_COMMAND && (HWND)lp==w->rename_edit) {
        if(HIWORD(wp)==EN_KILLFOCUS) rename_finish(w,TRUE,FALSE);
        if(HIWORD(wp)==EN_CHANGE) rename_normalize(w);
        return 0;
    }
    if(msg==WM_CTLCOLOREDIT && (HWND)lp==w->rename_edit) {
        LRESULT result;
        if(hb_win_theme_message(w->app,hwnd,msg,wp,lp,&result)) return result;
    }
    switch(msg) {
    case WM_LBUTTONDOWN: {
        POINT pt={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        TCHITTESTINFO hit={0}; hit.pt=pt;
        int index=TabCtrl_HitTest(hwnd,&hit);
        ClientToScreen(hwnd,&pt);
        if(index>=0 && (size_t)index<w->count &&
           gesture_begin(w,hwnd,focused(w->items[index])->slot,TRUE,pt)) return 0;
        break;
    }
    case WM_CONTEXTMENU: {
        POINT pt={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        int index=TabCtrl_GetCurSel(hwnd);
        if(pt.x!=-1 || pt.y!=-1) {
            POINT local=pt; ScreenToClient(hwnd,&local);
            TCHITTESTINFO hit={0}; hit.pt=local;
            index=TabCtrl_HitTest(hwnd,&hit);
        } else {
            RECT r; GetWindowRect(hwnd,&r); pt.x=r.left+12; pt.y=r.bottom;
        }
        if(index>=0 && (size_t)index<w->count) tab_menu(w,w->items[index],pt);
        return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_SETFOCUS: case WM_KILLFOCUS:
        InvalidateRect(hwnd,NULL,FALSE); break;
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd,&ps); paint_tabs(w,ps.hdc); EndPaint(hwnd,&ps); return 0;
    }
    case WM_PRINTCLIENT: paint_tabs(w,(HDC)wp); return 0;
    case WM_NCDESTROY: RemoveWindowSubclass(hwnd,tabs_proc,id); break;
    }
    return DefSubclassProc(hwnd,msg,wp,lp);
}
static hb_win_rect bounds(workspace *w,workspace_tab *t)
{
    RECT r; GetClientRect(w->hwnd,&r);
    int margin=t->layout.workspace?6:0;
    return (hb_win_rect){margin,42+margin,r.right-2*margin,
        r.bottom-42-2*margin-(t->layout.workspace?33:0)};
}
static void move(HWND h,int x,int y,int width,int height)
{
    if(h) MoveWindow(h,x,y,width>0?width:0,height>0?height:0,TRUE);
}
static void arrange(workspace *w)
{
    RECT r; GetClientRect(w->hwnd,&r);
    int width=r.right;
    move(w->tabs,0,0,width-350,36);
    tabs_layout(w);
    move(w->layout_button,width-346,0,76,32);
    move(w->reconnect,width-266,0,96,32);
    move(w->add,width-166,0,80,32);
    move(w->close,width-82,0,80,32);
    move(w->broadcast,6,r.bottom-28,198,22);
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        hb_win_rect boxes[HB_WIN_NODES],gaps[HB_WIN_NODES];
        hb_win_layout_rects(&t->layout,bounds(w,t),boxes,gaps);
        BOOL shown=(int)i==w->active;
        for(int j=0;j<t->layout.count;++j) {
            pane *p=t->panes[j];
            hb_win_rect box={0};
            for(int n=0;n<HB_WIN_NODES;++n) if(t->layout.nodes[n].pane==p->slot.pane) {box=boxes[n]; break;}
            int edge=t->layout.workspace?1:0;
            int head=t->layout.workspace?((!p->content && t->layout.count==1)?27:32):0;
            if(head>box.height-2*edge) head=box.height>2*edge?box.height-2*edge:0;
            move(p->header,box.x+edge,box.y+edge,box.width-2*edge,head);
            move(p->close,box.width-2*edge-28,6,20,20);
            int badge_width=box.width-2*edge-40;
            if(badge_width>94) badge_width=94;
            move(p->broadcast,box.width-2*edge-34-badge_width,6,badge_width,20);
            ShowWindow(p->broadcast,shown && t->broadcasting && p->content?SW_SHOW:SW_HIDE);
            ShowWindow(p->close,t->layout.count>1?SW_SHOW:SW_HIDE);
            ShowWindow(p->header,shown && t->layout.workspace?SW_SHOW:SW_HIDE);
            HWND body=p->content?p->content:p->picker;
            move(body,box.x+edge,box.y+edge+head,box.width-2*edge,box.height-2*edge-head);
            ShowWindow(body,shown?SW_SHOW:SW_HIDE);
            InvalidateRect(p->header,NULL,FALSE);
        }
    }
    pane *p=focused(current(w));
    EnableWindow(w->close,w->count!=0);
    EnableWindow(w->layout_button,splittable(current(w)));
    EnableWindow(w->reconnect,p && hb_win_terminal_can_reconnect(p->content));
    broadcast_refresh(w);
    InvalidateRect(w->hwnd,NULL,FALSE);
}
static void activate(workspace *w,int index)
{
    if(index<0 || (size_t)index>=w->count) return;
    if(index!=w->active) {rename_finish(w,TRUE,FALSE);cancel_drag(w);}
    w->active=index; TabCtrl_SetCurSel(w->tabs,index);
    InvalidateRect(w->tabs,NULL,FALSE);
    arrange(w);
    if(IsWindowVisible(w->hwnd)) SetFocus(focus_target(focused(current(w))));
}
static void pane_focus(pane *p,BOOL transfer)
{
    workspace *w=p->owner;
    workspace_tab *t=tab_find(w,p->slot.tab);
    if(!t || current(w)!=t) return;
    int index=hb_win_layout_index(&t->layout,p->slot.pane);
    if(index<0) return;
    if(index!=t->layout.focused) {
        t->layout.focused=index;
        InvalidateRect(w->hwnd,NULL,FALSE);
        for(int i=0;i<t->layout.count;++i) InvalidateRect(t->panes[i]->header,NULL,FALSE);
    }
    EnableWindow(w->reconnect,hb_win_terminal_can_reconnect(p->content));
    if(transfer) SetFocus(focus_target(p));
}
static void picker_open(pane *p,BOOL local)
{
    workspace *w=p->owner;
    hb_win_slot slot=p->slot;
    if(p->opening || slot_find(w,slot)!=p || p->content ||
       !IsWindowVisible(p->picker) || !IsWindowEnabled(w->app->hwnd)) return;
    char *id=NULL;
    if(!local) {
        LRESULT sel=SendMessageW(p->hosts,LB_GETCURSEL,0,0);
        if(sel==LB_ERR) return;
        LRESULT index=SendMessageW(p->hosts,LB_GETITEMDATA,sel,0);
        if(index<0 || (size_t)index>=p->choice_count) return;
        const char *key=hb_obj_id(p->choices[index]);
        id=key?_strdup(key):NULL;
        if(!id) return;
    }
    p->opening=TRUE;
    /* Credential dialogs pump messages. Address the original slot explicitly;
     * a late completion must never fall back to a newly focused picker/tab. */
    EnableWindow(w->app->hwnd,FALSE);
    if(local) hb_win_local_open_at(w->app,&slot);
    else hb_win_host_open_at(w->app,id,&slot);
    free(id);
    EnableWindow(w->app->hwnd,TRUE);
    p=slot_find(w,slot);
    if(p) {p->opening=FALSE; pane_focus(p,TRUE);}
}
static void picker_layout(pane *p)
{
    if(p->laying_out || !p->picker) return;
    p->laying_out=TRUE;
    RECT r; GetClientRect(p->picker,&r);
    int height=r.bottom>208?r.bottom:208;
    if(p->scroll>height-r.bottom) p->scroll=height-r.bottom;
    if(p->scroll<0) p->scroll=0;
    SCROLLINFO info={sizeof(info),SIF_RANGE|SIF_PAGE|SIF_POS,0,height-1,(UINT)r.bottom,p->scroll,0};
    SetScrollInfo(p->picker,SB_VERT,&info,TRUE);
    GetClientRect(p->picker,&r);
    int button_width=r.right-24;
    if(button_width>200) button_width=200;
    move(p->local,12,34-p->scroll,button_width,30);
    move(p->hosts,12,76-p->scroll,r.right-24,height-128);
    move(p->connect,12,height-40-p->scroll,button_width,28);
    InvalidateRect(p->picker,NULL,TRUE);
    p->laying_out=FALSE;
}
static LRESULT CALLBACK picker_control_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR data)
{
    pane *p=(pane *)data;
    if(msg==WM_SETFOCUS && p->picker) {
        pane_focus(p,FALSE);
        RECT r,client; GetWindowRect(hwnd,&r);
        MapWindowPoints(NULL,p->picker,(POINT *)&r,2); GetClientRect(p->picker,&client);
        if(r.top<0) p->scroll+=r.top;
        else if(r.bottom>client.bottom) p->scroll+=r.bottom-client.bottom;
        picker_layout(p);
    }
    if(msg==WM_NCDESTROY) RemoveWindowSubclass(hwnd,picker_control_proc,id);
    return DefSubclassProc(hwnd,msg,wp,lp);
}
static LRESULT CALLBACK picker_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    pane *p=(pane *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(msg==WM_NCCREATE) {
        p=((CREATESTRUCTW *)lp)->lpCreateParams;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)p);
    }
    if(!p) return DefWindowProcW(hwnd,msg,wp,lp);
    LRESULT result;
    if(hb_win_theme_message(p->owner->app,hwnd,msg,wp,lp,&result)) return result;
    switch(msg) {
    case WM_SIZE: picker_layout(p); return 0;
    case WM_VSCROLL: {
        SCROLLINFO info={sizeof(info),SIF_ALL,0,0,0,0,0};
        GetScrollInfo(hwnd,SB_VERT,&info);
        switch(LOWORD(wp)) {
        case SB_LINEUP: p->scroll-=24; break;
        case SB_LINEDOWN: p->scroll+=24; break;
        case SB_PAGEUP: p->scroll-=(int)info.nPage; break;
        case SB_PAGEDOWN: p->scroll+=(int)info.nPage; break;
        case SB_THUMBTRACK: case SB_THUMBPOSITION: p->scroll=info.nTrackPos; break;
        case SB_TOP: p->scroll=0; break;
        case SB_BOTTOM: p->scroll=info.nMax; break;
        }
        picker_layout(p); return 0;
    }
    case WM_MOUSEWHEEL:
        p->scroll-=GET_WHEEL_DELTA_WPARAM(wp)*48/WHEEL_DELTA; picker_layout(p); return 0;
    case WM_COMMAND:
        if(LOWORD(wp)==590 && HIWORD(wp)==BN_CLICKED) {picker_open(p,TRUE); return 0;}
        if((LOWORD(wp)==592 && HIWORD(wp)==BN_CLICKED) ||
           (LOWORD(wp)==591 && HIWORD(wp)==LBN_DBLCLK)) {picker_open(p,FALSE); return 0;}
        if(LOWORD(wp)==591 && HIWORD(wp)==LBN_SETFOCUS) pane_focus(p,FALSE);
        break;
    case WM_SETFOCUS: pane_focus(p,TRUE); return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd,&ps);
        RECT r; GetClientRect(hwnd,&r);
        FillRect(ps.hdc,&r,p->owner->app->theme.card);
        r.left+=12; r.right-=12; r.top+=8-p->scroll; r.bottom=r.top+20;
        SetBkMode(ps.hdc,TRANSPARENT);
        SetTextColor(ps.hdc,p->owner->app->theme.palette->secondary);
        SelectObject(ps.hdc,p->owner->app->ui_font);
        DrawTextW(ps.hdc,L"Choose a session",-1,&r,DT_SINGLELINE|DT_END_ELLIPSIS|DT_NOPREFIX);
        EndPaint(hwnd,&ps); return 0;
    }
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static LRESULT CALLBACK header_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    pane *p=(pane *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(msg==WM_NCCREATE) {
        p=((CREATESTRUCTW *)lp)->lpCreateParams;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)p);
    }
    if(!p) return DefWindowProcW(hwnd,msg,wp,lp);
    if(gesture_event(p->owner,hwnd,msg,wp,lp)) return 0;
    if(msg==WM_DRAWITEM && ((DRAWITEMSTRUCT *)lp)->CtlID==594) {
        const DRAWITEMSTRUCT *d=(const DRAWITEMSTRUCT *)lp;
        workspace_tab *t=tab_find(p->owner,p->slot.tab);
        int index=t?hb_win_layout_index(&t->layout,p->slot.pane):-1;
        BOOL included=index>=0 && (t->participants&(1u<<index));
        FillRect(d->hDC,&d->rcItem,p->owner->app->theme.card);
        SetBkMode(d->hDC,TRANSPARENT);
        SetTextColor(d->hDC,included?broadcast_green(p->owner):p->owner->app->theme.palette->muted);
        SelectObject(d->hDC,p->owner->app->ui_font);
        RECT r=d->rcItem;
        DrawTextW(d->hDC,included?L"Broadcasting":L"Excluded",-1,&r,
            DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
        if(d->itemState&ODS_FOCUS) DrawFocusRect(d->hDC,&r);
        return TRUE;
    }
    if(msg==WM_DRAWITEM && ((DRAWITEMSTRUCT *)lp)->CtlID==589) {
        const DRAWITEMSTRUCT *d=(const DRAWITEMSTRUCT *)lp;
        FillRect(d->hDC,&d->rcItem,p->owner->app->theme.card);
        HPEN pen=CreatePen(PS_SOLID,1,p->owner->app->theme.palette->secondary);
        HGDIOBJ old=SelectObject(d->hDC,pen);
        int x=(d->rcItem.left+d->rcItem.right)/2,y=(d->rcItem.top+d->rcItem.bottom)/2;
        MoveToEx(d->hDC,x-4,y-4,NULL); LineTo(d->hDC,x+5,y+5);
        MoveToEx(d->hDC,x+4,y-4,NULL); LineTo(d->hDC,x-5,y+5);
        SelectObject(d->hDC,old); DeleteObject(pen);
        if(d->itemState&ODS_FOCUS) DrawFocusRect(d->hDC,&d->rcItem);
        return TRUE;
    }
    LRESULT result;
    if(hb_win_theme_message(p->owner->app,hwnd,msg,wp,lp,&result)) return result;
    switch(msg) {
    case WM_LBUTTONDOWN: {
        POINT pt={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)}; ClientToScreen(hwnd,&pt);
        if(gesture_begin(p->owner,hwnd,p->slot,FALSE,pt)) pane_focus(p,TRUE);
        return 0;
    }
    case WM_SETFOCUS: pane_focus(p,FALSE); InvalidateRect(hwnd,NULL,FALSE); return 0;
    case WM_KILLFOCUS: InvalidateRect(hwnd,NULL,FALSE); return 0;
    case WM_COMMAND:
        if(LOWORD(wp)==594 && IsWindowVisible(p->broadcast)) {
            workspace *w=p->owner; workspace_tab *t=tab_find(w,p->slot.tab);
            if(!t || !broadcast_validate(w,t)) return 0;
            int index=hb_win_layout_index(&t->layout,p->slot.pane);
            if(index<0) return 0;
            unsigned bit=1u<<index;
            if(t->participants&bit) {
                t->participants&=~bit;
                ++t->broadcast_revision;
                if(!t->participants) broadcast_stop(w,t,L"");
                else arrange(w);
                pane_focus(focused(t),TRUE);
            } else {
                unsigned selected=t->participants|bit;
                broadcast_stop(w,t,L""); broadcast_choose(w,t,selected);
            }
            return 0;
        }
        if(LOWORD(wp)==589) {
            if(IsWindowVisible(p->close)) close_pane(p->owner,p->slot,FALSE);
            return 0;
        }
        break;
    case WM_PAINT: {
        workspace_tab *t=tab_find(p->owner,p->slot.tab);
        PAINTSTRUCT ps; BeginPaint(hwnd,&ps);
        RECT r; GetClientRect(hwnd,&r);
        FillRect(ps.hdc,&r,p->owner->app->theme.card);
        wchar_t title[512]=L"Choose a host";
        if(p->content) GetWindowTextW(p->content,title,512);
        r.left+=12; r.right-=t && t->layout.count>1?36:12;
        if(t && t->broadcasting && p->content) r.right-=100;
        SetBkMode(ps.hdc,TRANSPARENT);
        int index=t?hb_win_layout_index(&t->layout,p->slot.pane):-1;
        SetTextColor(ps.hdc,t && t->broadcasting && index>=0 && (t->participants&(1u<<index))
            ?broadcast_green(p->owner):focused(t)==p?p->owner->app->theme.palette->text:p->owner->app->theme.palette->muted);
        SelectObject(ps.hdc,p->owner->app->ui_font);
        DrawTextW(ps.hdc,title,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
        if(GetFocus()==hwnd) DrawFocusRect(ps.hdc,&r);
        EndPaint(hwnd,&ps); return 0;
    }
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static void remove_view(workspace *w,workspace_tab *t,int index,BOOL keep_view)
{
    pane *p=t->panes[index];
    BOOL active=current(w)==t;
    BOOL session=t->layout.workspace || hb_win_terminal_is_terminal(p->content);
    broadcast_stop(w,t,L"Broadcast stopped: panes changed");
    cancel_drag(w);
    if(t->layout.count==1 && w->rename_tab==t->id) rename_finish(w,FALSE,TRUE);
    if(!hb_win_layout_remove(&t->layout,p->slot.pane)) return;
    memmove(t->panes+index,t->panes+index+1,(size_t)(t->layout.count-index)*sizeof(p));
    if(!keep_view) view_free(p);
    if(!t->layout.count) {
        for(size_t i=0;i<w->count;++i) if(w->items[i]==t) {
            TOOLINFOW tool={0};tool.cbSize=TTTOOLINFOW_V2_SIZE;tool.hwnd=w->tabs;tool.uId=(UINT_PTR)t->id;
            SendMessageW(w->tab_tooltip,TTM_DELTOOLW,0,(LPARAM)&tool);
            TabCtrl_DeleteItem(w->tabs,(int)i);
            memmove(w->items+i,w->items+i+1,(w->count-i-1)*sizeof(*w->items));
            --w->count;
            if(active) {
                w->active=-1;
                if(session) {
                    for(size_t n=i;n<w->count;++n) {
                        workspace_tab *next=w->items[n];
                        if(next->layout.workspace || hb_win_terminal_is_terminal(next->panes[0]->content)) {
                            w->active=(int)n; break;
                        }
                    }
                    for(int n=(int)i-1;w->active<0 && n>=0;--n) {
                        workspace_tab *next=w->items[n];
                        if(next->layout.workspace || hb_win_terminal_is_terminal(next->panes[0]->content)) w->active=n;
                    }
                } else {
                    /* Non-session closure chooses adjacent pages, skipping SFTP. */
                    int adjacent[2]={(int)i,(int)i-1};
                    for(int n=0;n<2 && w->active<0;++n) {
                        int at=adjacent[n];
                        if(at>=0 && (size_t)at<w->count) {
                            workspace_tab *next=w->items[at];
                            if(next->layout.workspace || hb_win_terminal_is_terminal(next->panes[0]->content) ||
                               hb_win_new_tab_is(next->panes[0]->content)) w->active=at;
                        }
                    }
                }
                TabCtrl_SetCurSel(w->tabs,w->active);
            } else if((int)i<w->active) --w->active;
            break;
        }
        free(t);
    } else title_update(w,t);
    if(active && w->active>=0) activate(w,w->active);
    else arrange(w); /* background removal preserves focus and text selection */
    /* The selected workspace tab may be hidden behind a Vault section.
     * Background teardown must not rerender that section or disturb its edit. */
    if(active && w->active<0 && w->app->page==HB_WIN_SESSIONS)
        SendMessageW(w->app->hwnd,WM_COMMAND,100+w->app->vault_page,0);
}
static void close_pane(workspace *w,hb_win_slot slot,BOOL whole_tab)
{
    pane *p=slot_find(w,slot);
    workspace_tab *t=tab_find(w,slot.tab);
    if(!p || p->opening) return;
    if(!whole_tab && t->layout.count<=1) {close_tab(w,t->id);return;}
    if(p->content) SendMessageW(p->content,WM_CLOSE,0,0);
    else remove_view(w,t,hb_win_layout_index(&t->layout,slot.pane),FALSE);
}
typedef struct {
    hb_win_slot slot;
    HWND content;
    uint64_t generation;
    BOOL pending_files;
} close_target;
/* Modal prompts pump window messages. Bind consent to the original scope,
 * including ended/empty panes, and never close a replacement or new session.
 * Output and an ordinary process exit do not change that identity. */
static BOOL confirm_close(workspace *w,uint64_t tab)
{
    if(!w || w->destroying || w->close_pending || !IsWindowEnabled(w->app->hwnd)) return FALSE;
    size_t count=0,live=0,files=0;
    for(size_t i=0;i<w->count;++i) if(!tab || w->items[i]->id==tab) count+=(size_t)w->items[i]->layout.count;
    if(!count) return !tab;
    close_target *targets=calloc(count,sizeof(*targets));
    if(!targets) return FALSE;
    wchar_t names[3072]=L"";size_t at=0;
    for(size_t i=0;i<w->count;++i) if(!tab || w->items[i]->id==tab) {
        workspace_tab *t=w->items[i];
        for(int j=0;j<t->layout.count;++j) {
            pane *p=t->panes[j];
            if(p->opening) {free(targets);return FALSE;}
            BOOL pending=!tab && hb_win_sftp_pending(p->content);
            targets[at++]=(close_target){p->slot,p->content,hb_win_terminal_generation(p->content),pending};
            if(pending) ++files;
            if(hb_win_terminal_live(p->content)) {
                if(live<6) {
                    wchar_t title[320]=L"Terminal";GetWindowTextW(p->content,title,320);
                    wcsncat_s(names,3072,L"\r\n  ",_TRUNCATE);wcsncat_s(names,3072,title,_TRUNCATE);
                }
                ++live;
            }
        }
    }
    if(!live && !files) {free(targets);return TRUE;}
    if(live>6) wcsncat_s(names,3072,L"\r\n  ...",_TRUNCATE);
    wchar_t question[4096];
    swprintf_s(question,4096,
        L"%llu terminal session(s) are still running or connecting.%ls\r\n\r\n"
        L"%ls will end local processes and disconnect remote sessions."
        L" Remote programs may stop when their SSH connection closes.%ls\r\n\r\nClose now?",
        (unsigned long long)live,names,tab?L"Closing this tab":L"Closing Harbor",
        files?L"\r\nPending file transfers and editing-copy watches will stop. Local editing copies will be retained; pending edits will not be uploaded.":L"");
    HWND hwnd=w->hwnd,focus=GetFocus();
    uint64_t active=current(w)?current(w)->id:0;
    w->close_pending=TRUE;
    int choice=MessageBoxW(w->app->hwnd,question,tab?L"Close tab":L"Close Harbor",
        MB_OKCANCEL|MB_DEFBUTTON2|MB_ICONWARNING);
    if(!IsWindow(hwnd) || state(hwnd)!=w || w->destroying) {free(targets);return FALSE;}
    w->close_pending=FALSE;
    BOOL valid=choice==IDOK;size_t remaining=0;
    for(size_t i=0;i<w->count;++i) if(!tab || w->items[i]->id==tab) remaining+=(size_t)w->items[i]->layout.count;
    if(remaining!=count) valid=FALSE;
    for(size_t i=0;valid && i<count;++i) {
        close_target *target=&targets[i];pane *p=slot_find(w,target->slot);
        valid=p && !p->opening && p->content==target->content &&
            hb_win_terminal_generation(p->content)==target->generation &&
            (tab || target->pending_files || !hb_win_sftp_pending(p->content));
    }
    free(targets);
    if((current(w)?current(w)->id:0)==active && IsWindow(focus) &&
       IsWindowVisible(focus) && IsWindowEnabled(focus)) SetFocus(focus);
    else if(current(w) && IsWindowVisible(hwnd)) pane_focus(focused(current(w)),TRUE);
    if(choice==IDOK && !valid) SetWindowTextW(w->app->status,
        L"Close cancelled: the original tabs or sessions changed. Review them and close again.");
    return valid;
}
BOOL hb_win_workspace_confirm_close(HWND hwnd)
{
    return confirm_close(state(hwnd),0);
}
static void close_tab(workspace *w,uint64_t id)
{
    workspace_tab *t=tab_find(w,id);
    if(!t || !confirm_close(w,id) || !(t=tab_find(w,id))) return;
    hb_win_slot slots[HB_WIN_PANES];
    int count=t->layout.count;
    for(int i=0;i<count;++i) slots[i]=t->panes[i]->slot;
    for(int i=count-1;i>=0;--i) {
        close_pane(w,slots[i],TRUE);
        if(slot_find(w,slots[i])) break; /* a page declined its close */
    }
}
static BOOL split(workspace *w,workspace_tab *t,BOOL down)
{
    if(!splittable(t) || t->layout.count>=HB_WIN_PANES) return FALSE;
    pane *p=view_new(w,t->id,++w->next_id,NULL);
    if(!p) return FALSE;
    broadcast_stop(w,t,L"Broadcast stopped: panes changed");
    if(!hb_win_layout_split(&t->layout,focused(t)->slot.pane,p->slot.pane,FALSE,down)) {
        view_free(p); return FALSE;
    }
    cancel_drag(w);
    t->panes[t->layout.count-1]=p;
    title_update(w,t);
    arrange(w);
    if(current(w)==t && IsWindowVisible(w->hwnd)) pane_focus(p,TRUE);
    return TRUE;
}
static void grid(workspace *w,workspace_tab *t)
{
    if(!splittable(t)) return;
    broadcast_stop(w,t,L"Broadcast stopped: layout changed");
    while(t->layout.count<4) if(!split(w,t,FALSE)) return;
    t->layout.focused=0;
    cancel_drag(w);
    hb_win_layout_grid(&t->layout);
    title_update(w,t); arrange(w);
    if(current(w)==t) pane_focus(focused(t),TRUE);
}
static void detach(workspace *w,hb_win_slot slot)
{
    workspace_tab *t=tab_find(w,slot.tab);
    pane *p=slot_find(w,slot);
    if(!p || t->layout.count<2 || p->opening) return;
    if(!p->content) {close_pane(w,slot,FALSE); return;}
    int index=hb_win_layout_index(&t->layout,slot.pane);
    if(!tab_new(w,p,NULL)) return;
    remove_view(w,t,index,TRUE);
    activate(w,(int)w->count-1);
}
static void layout_menu(workspace *w,workspace_tab *t,POINT at)
{
    if(!t) return;
    uint64_t tab_id=t->id;
    hb_win_slot slot=focused(t)->slot;
    HMENU menu=CreatePopupMenu();
    if(!menu) return;
    UINT enabled=splittable(t)?MF_ENABLED:MF_GRAYED;
    UINT more=enabled | (t->layout.count>=HB_WIN_PANES?MF_GRAYED:0);
    AppendMenuW(menu,MF_STRING|more,1,L"Split right\tCtrl+D");
    AppendMenuW(menu,MF_STRING|more,2,L"Split down\tCtrl+Shift+D");
    AppendMenuW(menu,MF_STRING|enabled,3,L"2 x 2 grid");
    AppendMenuW(menu,MF_STRING|(t->layout.count>1?MF_ENABLED:MF_GRAYED),4,L"Move pane to new tab");
    AppendMenuW(menu,MF_STRING|(t->layout.count>1?MF_ENABLED:MF_GRAYED),5,L"Close pane\tCtrl+Shift+W");
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,MF_STRING,6,L"Close tab\tCtrl+W");
    UINT command=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,at.x,at.y,0,w->hwnd,NULL);
    DestroyMenu(menu);
    t=tab_find(w,tab_id);
    pane *p=slot_find(w,slot);
    if(!t || !p) return;
    if(command==1 || command==2) {
        t->layout.focused=hb_win_layout_index(&t->layout,slot.pane);
        split(w,t,command==2);
    } else if(command==3) grid(w,t);
    else if(command==4) detach(w,slot);
    else if(command==5) close_pane(w,slot,FALSE);
    else if(command==6) close_tab(w,tab_id);
}
static BOOL tab_renameable(workspace_tab *t)
{
    pane *p=focused(t);
    return t && (t->layout.workspace || (p && hb_win_terminal_is_terminal(p->content)));
}
static size_t rename_length(const wchar_t *text,BOOL draft)
{
    size_t n=0;
    for(int chars=0;text[n] && chars<40;++chars) {
        unsigned c=text[n];
        if(c>=0xd800 && c<=0xdbff) {
            if(text[n+1]<0xdc00 || text[n+1]>0xdfff) {
                /* Native edits may notify between the two WM_CHAR units. */
                if(draft && !text[n+1]) ++n;
                break;
            }
            n+=2;
        } else {
            if(c>=0xdc00 && c<=0xdfff) break;
            ++n;
        }
    }
    return n;
}
static BOOL rename_space(wchar_t c)
{
    return c==L' ' || (c>=9 && c<=13) || c==0x85 || c==0xa0 || c==0x1680 ||
        (c>=0x2000 && c<=0x200a) || c==0x2028 || c==0x2029 || c==0x202f ||
        c==0x205f || c==0x3000 || c==0xfeff;
}
static void rename_normalize(workspace *w)
{
    if(!w->rename_tab || w->rename_composing || w->rename_changing) return;
    wchar_t text[512];GetWindowTextW(w->rename_edit,text,512);
    size_t n=rename_length(text,TRUE);
    if(!text[n]) return;
    DWORD start=0,end=0;SendMessageW(w->rename_edit,EM_GETSEL,(WPARAM)&start,(LPARAM)&end);
    text[n]=0;w->rename_changing=TRUE;
    SetWindowTextW(w->rename_edit,text);
    SendMessageW(w->rename_edit,EM_SETSEL,start>n?n:start,end>n?n:end);
    w->rename_changing=FALSE;
}
static void rename_place(workspace *w)
{
    if(!w->rename_tab || !w->rename_edit) return;
    for(size_t i=0;i<w->count;++i) if(w->items[i]->id==w->rename_tab) {
        RECT r;TabCtrl_GetItemRect(w->tabs,(int)i,&r);
        SetWindowPos(w->rename_edit,HWND_TOP,r.left+38,(r.top+r.bottom-22)/2,
            136,22,SWP_NOACTIVATE);
        return;
    }
}
static void rename_finish(workspace *w,BOOL commit,BOOL restore)
{
    if(!w->rename_tab) return;
    workspace_tab *t=tab_find(w,w->rename_tab);
    HWND previous=w->rename_previous;
    BOOL focused_edit=GetFocus()==w->rename_edit;
    if(commit && t && tab_renameable(t)) {
        wchar_t text[512];GetWindowTextW(w->rename_edit,text,512);
        wchar_t *start=text;while(rename_space(*start)) ++start;
        size_t n=wcslen(start);
        while(n && rename_space(start[n-1])) --n;
        start[n]=0;start[rename_length(start,FALSE)]=0;
        if(start[0] && wcscmp(start,t->title)) wcscpy_s(t->custom_title,81,start);
    }
    w->rename_tab=0;w->rename_previous=NULL;w->rename_composing=FALSE;
    ShowWindow(w->rename_edit,SW_HIDE);
    if(t) title_update(w,t);
    else tabs_layout(w);
    if(restore && focused_edit && IsWindowVisible(w->hwnd)) {
        HWND next=previous;
        if(!next || next==w->rename_edit || !IsWindow(next) ||
           !IsWindowVisible(next) || !IsWindowEnabled(next))
            next=focus_target(focused(current(w)));
        SetFocus(next?next:w->tabs);
    }
}
static void rename_begin(workspace *w,workspace_tab *t)
{
    if(!tab_renameable(t) || !IsWindowVisible(w->hwnd) || !IsWindowEnabled(w->app->hwnd)) return;
    rename_finish(w,TRUE,FALSE);cancel_drag(w);
    w->rename_previous=GetFocus();w->rename_tab=t->id;
    SendMessageW(w->tab_tooltip,TTM_POP,0,0);
    SetWindowTextW(w->rename_edit,t->title);rename_normalize(w);
    tabs_layout(w);tabs_finish(w);
    /* Reveal an inactive edited tab without selecting or activating it. */
    for(size_t i=0;i<w->count;++i) if(w->items[i]==t) {
        RECT r,client;TabCtrl_GetItemRect(w->tabs,(int)i,&r);GetClientRect(w->tabs,&client);
        if(r.left<0 || r.right>client.right)
            SendMessageW(w->tabs,WM_HSCROLL,MAKEWPARAM(SB_THUMBPOSITION,(WORD)i),0);
        break;
    }
    rename_place(w);ShowWindow(w->rename_edit,SW_SHOW);
    SetFocus(w->rename_edit);SendMessageW(w->rename_edit,EM_SETSEL,0,-1);
}
static LRESULT CALLBACK rename_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,
                                    UINT_PTR id,DWORD_PTR data)
{
    workspace *w=(workspace *)data;
    if(msg==WM_IME_STARTCOMPOSITION) w->rename_composing=TRUE;
    if(msg==WM_IME_ENDCOMPOSITION) {
        LRESULT result=DefSubclassProc(hwnd,msg,wp,lp);
        w->rename_composing=FALSE;rename_normalize(w);return result;
    }
    if(msg==WM_NCDESTROY) RemoveWindowSubclass(hwnd,rename_proc,id);
    return DefSubclassProc(hwnd,msg,wp,lp);
}
static void tab_menu(workspace *w,workspace_tab *t,POINT at)
{
    if(!tab_renameable(t) || !IsWindowVisible(w->hwnd) || !IsWindowEnabled(w->app->hwnd)) return;
    rename_finish(w,TRUE,FALSE);cancel_drag(w);
    hb_win_layout layout=t->layout;
    hb_win_slot slot=focused(t)->slot;
    HWND contents[HB_WIN_PANES];uint64_t generations[HB_WIN_PANES];
    for(int i=0;i<t->layout.count;++i) {
        contents[i]=t->panes[i]->content;
        generations[i]=hb_win_terminal_generation(contents[i]);
    }
    HMENU menu=CreatePopupMenu();if(!menu) return;
    BOOL single=!t->layout.workspace && hb_win_terminal_can_duplicate(contents[0]);
    if(single) {
        AppendMenuW(menu,MF_STRING,5,L"Duplicate tab");
        AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    }
    AppendMenuW(menu,MF_STRING,1,L"Rename tab	F2");
    if(single) {
        AppendMenuW(menu,MF_STRING,2,L"Split right	Ctrl+D");
        AppendMenuW(menu,MF_STRING,3,L"Split down	Ctrl+Shift+D");
    }
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,MF_STRING,4,L"Close tab	Ctrl+W");
    HWND owner=w->hwnd;w->tab_menu_open=TRUE;
    UINT command=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,at.x,at.y,0,owner,NULL);
    DestroyMenu(menu);
    if(!IsWindow(owner) || state(owner)!=w) return;
    w->tab_menu_open=FALSE;
    t=tab_find(w,slot.tab);
    if(!t || !IsWindowVisible(w->hwnd) || !IsWindowEnabled(w->app->hwnd) ||
       memcmp(&layout,&t->layout,sizeof(layout))) return;
    for(int i=0;i<t->layout.count;++i)
        if(contents[i]!=t->panes[i]->content ||
           generations[i]!=hb_win_terminal_generation(contents[i])) return;
    if(command==1) rename_begin(w,t);
    else if(command==2 || command==3) split(w,t,command==3);
    else if(command==4) close_tab(w,t->id);
    else if(command==5) {
        hb_win_tab_source source={w->hwnd,contents[0],slot,generations[0]};
        hb_win_terminal_duplicate(&source);
    }
}
/* Gesture windows contain only feedback; input and session ownership stay in
 * the original controls. They cannot become focus or hit-test targets. */
static LRESULT CALLBACK layer_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    if(msg==WM_NCHITTEST) return HTTRANSPARENT;
    if(msg==WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if(msg==WM_ERASEBKGND) return 1;
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static uint32_t pixel(COLORREF color,unsigned alpha)
{
    return (alpha<<24) | ((GetRValue(color)*alpha/255)<<16) |
        ((GetGValue(color)*alpha/255)<<8) | (GetBValue(color)*alpha/255);
}
static BOOL rounded(int x,int y,int width,int height,int radius)
{
    int dx=x<radius?radius-x-1:x>=width-radius?x-(width-radius):0;
    int dy=y<radius?radius-y-1:y>=height-radius?y-(height-radius):0;
    return dx*dx+dy*dy<=radius*radius;
}
/* style: 0 pane source, 1 tab source, 2 docking preview, 3 floating hint,
 * 4 tab destination, 5 full-width detach band. */
static void layer_show(workspace *w,HWND *slot,RECT r,int style,const wchar_t *text)
{
    int width=r.right-r.left,height=r.bottom-r.top;
    if(width<1 || height<1) {if(*slot) ShowWindow(*slot,SW_HIDE); return;}
    if(!*slot) *slot=CreateWindowExW(WS_EX_LAYERED|WS_EX_TRANSPARENT|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW,
        L"HarborWorkspaceDragLayer",L"",WS_POPUP,0,0,1,1,w->app->hwnd,NULL,GetModuleHandleW(NULL),NULL);
    if(!*slot) return;
    const hb_win_palette *p=w->app->theme.palette;
    COLORREF color=style==0?p->content:style==1?p->titlebar:style==3?p->card:p->accent;
    ULONG_PTR stamp=(ULONG_PTR)(color ^ p->text ^ p->accent)+1;
    RECT old; GetWindowRect(*slot,&old);
    wchar_t previous[640]; GetWindowTextW(*slot,previous,640);
    if(IsWindowVisible(*slot) && EqualRect(&old,&r) && !wcscmp(previous,text) &&
       (ULONG_PTR)GetPropW(*slot,L"HarborDragColor")==stamp &&
       (INT_PTR)GetPropW(*slot,L"HarborDragStyle")==style+1) {
        if(style==3) SetWindowPos(*slot,HWND_TOP,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE);
        return;
    }
    SetWindowTextW(*slot,text);
    SetPropW(*slot,L"HarborDragColor",(HANDLE)stamp);
    SetPropW(*slot,L"HarborDragStyle",(HANDLE)(INT_PTR)(style+1));
    HDC screen=GetDC(NULL),dc=CreateCompatibleDC(screen);
    BITMAPINFO info={0}; info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth=width; info.bmiHeader.biHeight=-height;
    info.bmiHeader.biPlanes=1; info.bmiHeader.biBitCount=32; info.bmiHeader.biCompression=BI_RGB;
    uint32_t *bits=NULL;
    HBITMAP bitmap=CreateDIBSection(screen,&info,DIB_RGB_COLORS,(void **)&bits,NULL,0);
    if(!dc || !bitmap) {
        if(bitmap) DeleteObject(bitmap);
        if(dc) DeleteDC(dc);
        ReleaseDC(NULL,screen); return;
    }
    HGDIOBJ saved=SelectObject(dc,bitmap);
    unsigned alpha=style==0?148:style==1?140:style==3?240:(style==4 || style==6)?61:36;
    int radius=style==5?0:8;
    for(int y=0;y<height;++y) for(int x=0;x<width;++x) {
        int stroke=style==0?1:2;
        BOOL edge=x<stroke || y<stroke || x>=width-stroke || y>=height-stroke;
        BOOL border=edge && (style!=1 && style!=6) && (style!=0 || ((x+y)/4)%2==0);
        bits[y*width+x]=rounded(x,y,width,height,radius)
            ?pixel(border?p->accent:color,border?255:alpha):0;
    }
    if(style==3) {
        /* GDI does not retain alpha. Draw into opaque RGB then premultiply. */
        RECT body={2,2,width-2,height-2};
        HBRUSH brush=CreateSolidBrush(color); FillRect(dc,&body,brush); DeleteObject(brush);
        SelectObject(dc,w->app->ui_font); SetBkMode(dc,TRANSPARENT); SetTextColor(dc,p->text);
        RECT label={13,8,width-13,height-8};
        DrawTextW(dc,text,-1,&label,DT_LEFT|DT_WORDBREAK|DT_NOPREFIX);
        GdiFlush();
        for(int y=2;y<height-2;++y) for(int x=2;x<width-2;++x) {
            uint32_t c=bits[y*width+x];
            bits[y*width+x]=rounded(x,y,width,height,radius)
                ?pixel(RGB((c>>16)&255,(c>>8)&255,c&255),240):0;
        }
    }
    POINT destination={r.left,r.top},origin={0,0}; SIZE size={width,height};
    BLENDFUNCTION blend={AC_SRC_OVER,0,255,AC_SRC_ALPHA};
    UpdateLayeredWindow(*slot,screen,&destination,&size,dc,&origin,0,&blend,ULW_ALPHA);
    SetWindowPos(*slot,HWND_TOP,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_SHOWWINDOW);
    SelectObject(dc,saved); DeleteObject(bitmap); DeleteDC(dc); ReleaseDC(NULL,screen);
}
static void gesture_cancel(workspace *w)
{
    HWND origin=w->gesture.origin;
    HWND layers[]={w->gesture.source_layer,w->gesture.preview,w->gesture.hint};
    memset(&w->gesture,0,sizeof(w->gesture));
    KillTimer(w->hwnd,3);
    if(origin && GetCapture()==origin) ReleaseCapture();
    for(size_t i=0;i<sizeof(layers)/sizeof(*layers);++i) if(layers[i]) DestroyWindow(layers[i]);
    if(origin) SetCursor(LoadCursorW(NULL,IDC_ARROW));
}
static BOOL tab_source(workspace *w,workspace_tab *source)
{
    if(!source || source->layout.workspace || source->layout.count!=1 ||
       !hb_win_terminal_is_terminal(source->panes[0]->content)) return FALSE;
    for(size_t i=0;i<w->count;++i) if(w->items[i]!=source &&
        splittable(w->items[i]) && w->items[i]->layout.count<HB_WIN_PANES) return TRUE;
    return FALSE;
}
static BOOL gesture_valid(workspace *w)
{
    if(!w->gesture.origin || w->destroying || !IsWindowVisible(w->hwnd) ||
       !IsWindowEnabled(w->app->hwnd) || IsIconic(w->app->hwnd) ||
       GetForegroundWindow()!=w->app->hwnd || GetCapture()!=w->gesture.origin) return FALSE;
    pane *p=slot_find(w,w->gesture.source);
    workspace_tab *t=tab_find(w,w->gesture.source.tab);
    if(!p || p!=w->gesture.identity || p->content!=w->gesture.content || p->opening) return FALSE;
    if(w->gesture.tab) {
        if(w->gesture.origin!=w->tabs || !IsWindowVisible(w->tabs) || !tab_source(w,t)) return FALSE;
        RECT client,cell,visible; GetClientRect(w->tabs,&client);
        for(size_t i=0;i<w->count;++i) if(w->items[i]==t)
            return TabCtrl_GetItemRect(w->tabs,(int)i,&cell) && IntersectRect(&visible,&cell,&client);
        return FALSE;
    }
    return current(w)==t && p->header==w->gesture.origin && t->layout.workspace &&
        IsWindowVisible(p->header) && IsWindowEnabled(p->header);
}
static BOOL gesture_begin(workspace *w,HWND hwnd,hb_win_slot slot,BOOL tab,POINT point)
{
    pane *p=slot_find(w,slot);
    workspace_tab *t=tab_find(w,slot.tab);
    if(!p || p->opening || !IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd) ||
       !IsWindowEnabled(w->app->hwnd) || GetForegroundWindow()!=w->app->hwnd ||
       WindowFromPoint(point)!=hwnd || (tab?!tab_source(w,t):(!t->layout.workspace || current(w)!=t)))
        return FALSE;
    cancel_drag(w);
    w->gesture.origin=hwnd; w->gesture.identity=p; w->gesture.source=slot;
    w->gesture.content=p->content; w->gesture.tab=tab;
    w->gesture.start=w->gesture.point=point;
    SetCapture(hwnd);
    SetTimer(w->hwnd,3,16,NULL);
    SetCursor(LoadCursorW(NULL,IDC_HAND));
    return TRUE;
}
static BOOL pane_rect(workspace *w,workspace_tab *t,uint64_t id,RECT *r)
{
    hb_win_rect boxes[HB_WIN_NODES],gaps[HB_WIN_NODES];
    hb_win_layout_rects(&t->layout,bounds(w,t),boxes,gaps);
    for(int i=0;i<HB_WIN_NODES;++i) if(t->layout.nodes[i].pane==id) {
        hb_win_rect b=boxes[i];
        *r=(RECT){b.x,b.y,b.x+b.width,b.y+b.height};
        MapWindowPoints(w->hwnd,NULL,(POINT *)r,2); return TRUE;
    }
    return FALSE;
}
static int tab_at(workspace *w,POINT point)
{
    RECT r; GetWindowRect(w->tabs,&r);
    if(!PtInRect(&r,point)) return -1;
    ScreenToClient(w->tabs,&point);
    TCHITTESTINFO hit={0}; hit.pt=point;
    int index=TabCtrl_HitTest(w->tabs,&hit);
    return index>=0 && (size_t)index<w->count?index:-1;
}
static hb_win_dock dock_zone(RECT r,POINT point,BOOL tab)
{
    double x=(double)(point.x-r.left)/(r.right-r.left),y=(double)(point.y-r.top)/(r.bottom-r.top);
    if(!tab && x>=.25 && x<=.75 && y>=.25 && y<=.75) return HB_WIN_DOCK_CENTER;
    double distance=x; hb_win_dock zone=HB_WIN_DOCK_LEFT;
    if(1-x<distance) {distance=1-x; zone=HB_WIN_DOCK_RIGHT;}
    if(y<distance) {distance=y; zone=HB_WIN_DOCK_TOP;}
    if(1-y<distance) zone=HB_WIN_DOCK_BOTTOM;
    return zone;
}
typedef struct { workspace *w; POINT point; BOOL owned; } gesture_hit;
static BOOL CALLBACK gesture_window(HWND hwnd,LPARAM data)
{
    gesture_hit *hit=(gesture_hit *)data;
    workspace *w=hit->w;
    if(hwnd==w->gesture.preview || hwnd==w->gesture.source_layer || hwnd==w->gesture.hint ||
       !IsWindowVisible(hwnd)) return TRUE;
    RECT r; GetWindowRect(hwnd,&r);
    if(!PtInRect(&r,hit->point)) return TRUE;
    hit->owned=hwnd==w->app->hwnd;
    return FALSE;
}
static BOOL point_owned(workspace *w,POINT pt)
{
    /* WindowFromPoint can return our transparent feedback or skip static
     * windows. Inspect z-order underneath feedback so an occluding window
     * cannot inherit a previously valid drop target. */
    gesture_hit hit={w,pt,FALSE};
    EnumWindows(gesture_window,(LPARAM)&hit);
    return hit.owned;
}
static RECT preview_present(workspace *w,ULONGLONG now)
{
    double elapsed=(double)(now-w->gesture.preview_started)/120.;
    if(elapsed>=1.) return w->gesture.preview_to;
    /* cubic-bezier(.22,1,.36,1): solve its time coordinate before y. */
    double lo=0.,hi=1.;
    for(int i=0;i<14;++i) {
        double t=(lo+hi)/2.,u=1.-t;
        double x=3.*u*u*t*.22+3.*u*t*t*.36+t*t*t;
        if(x<elapsed) lo=t; else hi=t;
    }
    double u=1.-(lo+hi)/2.,ease=1.-u*u*u;
    RECT a=w->gesture.preview_from,b=w->gesture.preview_to;
    return (RECT){a.left+(LONG)((b.left-a.left)*ease),a.top+(LONG)((b.top-a.top)*ease),
        a.right+(LONG)((b.right-a.right)*ease),a.bottom+(LONG)((b.bottom-a.bottom)*ease)};
}
static void preview_show(workspace *w,RECT target,int style,const wchar_t *text)
{
    ULONGLONG now=GetTickCount64();
    if(style!=2 || !w->gesture.preview_set) {
        w->gesture.preview_from=w->gesture.preview_to=target;
        w->gesture.preview_started=now;
    } else if(!EqualRect(&target,&w->gesture.preview_to)) {
        w->gesture.preview_from=preview_present(w,now);
        w->gesture.preview_to=target; w->gesture.preview_started=now;
    }
    /* This functional 120ms transition is independent of future reduced-motion
     * entrance effects. It never changes the actual hit-tested drop target. */
    w->gesture.preview_set=style==2;
    layer_show(w,&w->gesture.preview,preview_present(w,now),style,text);
}
static void gesture_tick(workspace *w)
{
    if(!w->gesture.origin) return;
    if(!gesture_valid(w) || !point_owned(w,w->gesture.point)) {gesture_cancel(w); return;}
    if(!w->gesture.active) return;
    POINT pt=w->gesture.point;
    pane *p=w->gesture.identity;
    workspace_tab *source=tab_find(w,w->gesture.source.tab);
    RECT from={0};
    if(w->gesture.tab) {
        for(size_t i=0;i<w->count;++i) if(w->items[i]==source) {
            RECT client; GetClientRect(w->tabs,&client);
            TabCtrl_GetItemRect(w->tabs,(int)i,&from);
            IntersectRect(&from,&from,&client);
            MapWindowPoints(w->tabs,NULL,(POINT *)&from,2); break;
        }
    } else pane_rect(w,source,p->slot.pane,&from);
    layer_show(w,&w->gesture.source_layer,from,w->gesture.tab?1:0,L"Drag source");
    w->gesture.target=(hb_win_slot){0}; w->gesture.detach=FALSE; w->gesture.tab_target=FALSE;
    RECT preview={0}; int style=2;
    const wchar_t *action=L"Move to a pane edge or the tab bar";
    if(point_owned(w,pt)) {
        RECT main,strip; GetWindowRect(w->app->hwnd,&main); GetWindowRect(w->tabs,&strip);
        if(!w->gesture.tab && source->layout.count>1 &&
           pt.x>=main.left && pt.x<main.right && pt.y>=main.top && pt.y<=strip.bottom+8) {
            w->gesture.detach=TRUE;
            preview=(RECT){main.left,strip.top,main.right,strip.bottom};
            style=5; action=p->content?L"Move to a new tab":L"Remove empty pane";
        } else {
            workspace_tab *target=current(w);
            if(w->gesture.tab) {
                int index=tab_at(w,pt);
                if(index>=0 && w->items[index]!=source && splittable(w->items[index]) &&
                   w->items[index]->layout.count<HB_WIN_PANES) {
                    target=w->items[index];
                    w->gesture.target=focused(target)->slot;
                    w->gesture.tab_target=TRUE; w->gesture.zone=HB_WIN_DOCK_RIGHT;
                    TabCtrl_GetItemRect(w->tabs,index,&preview);
                    MapWindowPoints(w->tabs,NULL,(POINT *)&preview,2);
                    style=target==current(w)?6:4; action=L"Merge into this workspace";
                }
            }
            if(!w->gesture.target.tab && target && splittable(target) &&
               (w->gesture.tab?(target!=source && target->layout.count<HB_WIN_PANES):target==source)) {
                for(int i=0;i<target->layout.count;++i) {
                    pane *dest=target->panes[i]; RECT area;
                    if(dest==p || dest->opening || !pane_rect(w,target,dest->slot.pane,&area) ||
                       !PtInRect(&area,pt)) continue;
                    w->gesture.target=dest->slot;
                    w->gesture.zone=dock_zone(area,pt,w->gesture.tab);
                    preview=area;
                    switch(w->gesture.zone) {
                    case HB_WIN_DOCK_LEFT: preview.right=(area.left+area.right)/2; action=L"Dock to the left"; break;
                    case HB_WIN_DOCK_RIGHT: preview.left=(area.left+area.right)/2; action=L"Dock to the right"; break;
                    case HB_WIN_DOCK_TOP: preview.bottom=(area.top+area.bottom)/2; action=L"Dock above"; break;
                    case HB_WIN_DOCK_BOTTOM: preview.top=(area.top+area.bottom)/2; action=L"Dock below"; break;
                    case HB_WIN_DOCK_CENTER: action=L"Swap pane positions"; break;
                    }
                    InflateRect(&preview,-3,-3);
                    break;
                }
            }
        }
    }
    if(w->gesture.detach || w->gesture.target.tab) preview_show(w,preview,style,action);
    else {
        w->gesture.preview_set=FALSE;
        if(w->gesture.preview) ShowWindow(w->gesture.preview,SW_HIDE);
    }
    wchar_t title[256]=L"Empty pane",hint[640];
    if(p->content) GetWindowTextW(p->content,title,256);
    swprintf_s(hint,640,L"%ls\n%ls",title,action);
    RECT owner; GetWindowRect(w->app->hwnd,&owner);
    int width=owner.right-pt.x-12;
    if(width>320) width=320;
    if(width<180) width=180;
    HDC dc=GetDC(w->hwnd); HGDIOBJ font=SelectObject(dc,w->app->ui_font);
    RECT text={0,0,width-26,0}; DrawTextW(dc,hint,-1,&text,DT_CALCRECT|DT_WORDBREAK|DT_NOPREFIX);
    if(text.right>width-26) width=text.right+26; /* do not clip an unbreakable hostname */
    SelectObject(dc,font); ReleaseDC(w->hwnd,dc);
    RECT tooltip={pt.x+12,pt.y-16,pt.x+12+width,pt.y+text.bottom};
    layer_show(w,&w->gesture.hint,tooltip,3,hint);
    SetCursor(LoadCursorW(NULL,IDC_HAND));
}
static BOOL merge_tab(workspace *w,hb_win_slot src,hb_win_slot dst,hb_win_dock zone)
{
    workspace_tab *source=tab_find(w,src.tab),*target=tab_find(w,dst.tab);
    pane *p=slot_find(w,src),*dest=slot_find(w,dst);
    if(!source || !target || source==target || !p || !dest || !tab_source(w,source) ||
       !splittable(target) || p->opening || dest->opening) return FALSE;
    hb_win_layout model=target->layout;
    if(!hb_win_layout_insert(&model,dst.pane,src.pane,TRUE,zone)) return FALSE;
    /* This transaction allocates no window, session or VT. Both trees are
     * valid before the source tab is removed and its original view is moved. */
    broadcast_stop(w,target,L"Broadcast stopped: panes changed");
    target->layout=model;
    target->panes[model.count-1]=p;
    p->slot.tab=target->id;
    remove_view(w,source,0,TRUE);
    title_update(w,target);
    for(size_t i=0;i<w->count;++i) if(w->items[i]==target) {activate(w,(int)i); break;}
    return TRUE;
}
static BOOL gesture_event(workspace *w,HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    if(!w->gesture.origin || w->gesture.origin!=hwnd) return FALSE;
    if(msg==WM_CANCELMODE || msg==WM_CAPTURECHANGED || msg==WM_DESTROY ||
       msg==WM_NCDESTROY || (msg==WM_SHOWWINDOW && !wp) ||
       (msg==WM_ENABLE && !wp)) {
        gesture_cancel(w); return FALSE;
    }
    if(msg==WM_SETCURSOR) {SetCursor(LoadCursorW(NULL,IDC_HAND)); return TRUE;}
    if(msg!=WM_MOUSEMOVE && msg!=WM_LBUTTONUP) return FALSE;
    if(!gesture_valid(w)) {gesture_cancel(w); return TRUE;}
    POINT pt={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)}; ClientToScreen(hwnd,&pt);
    w->gesture.point=pt;
    if(!point_owned(w,pt)) {gesture_cancel(w); return TRUE;}
    if(msg==WM_MOUSEMOVE) {
        int dx=pt.x-w->gesture.start.x,dy=pt.y-w->gesture.start.y;
        int threshold=w->gesture.tab?10:8;
        if(!w->gesture.active && dx*dx+dy*dy>=threshold*threshold) w->gesture.active=TRUE;
        gesture_tick(w); return TRUE;
    }
    gesture_tick(w);
    if(!w->gesture.origin) return TRUE;
    hb_win_slot source=w->gesture.source,target=w->gesture.target;
    hb_win_dock zone=w->gesture.zone;
    BOOL active=w->gesture.active,tab=w->gesture.tab,out=w->gesture.detach;
    BOOL owned=point_owned(w,pt);
    gesture_cancel(w);
    if(!active) {
        if(tab && owned) for(size_t i=0;i<w->count;++i) if(w->items[i]->id==source.tab) {activate(w,(int)i); break;}
        return TRUE;
    }
    if(!owned) return TRUE;
    if(out) detach(w,source);
    else if(target.tab && tab) merge_tab(w,source,target,zone);
    else if(target.tab==source.tab) {
        workspace_tab *t=tab_find(w,source.tab);
        if(t && hb_win_layout_dock(&t->layout,source.pane,target.pane,zone)) {
            broadcast_stop(w,t,L"Broadcast stopped: layout changed");
            arrange(w); pane_focus(focused(t),TRUE);
        }
    }
    return TRUE;
}
static BOOL same_target(const hb_win_input_target *a,const hb_win_input_target *b)
{
    return a->terminal==b->terminal && a->generation==b->generation &&
        a->input.state==b->input.state && a->input.revision==b->input.revision;
}
static void broadcast_refresh(workspace *w)
{
    workspace_tab *t=current(w);
    ShowWindow(w->broadcast,t && t->layout.workspace?SW_SHOW:SW_HIDE);
    if(!t) return;
    int total=0,included=0;
    for(int i=0;i<t->layout.count;++i) {
        pane *p=t->panes[i];
        if(hb_win_terminal_live(p->content)) ++total;
        if(t->broadcasting && (t->participants&(1u<<i))) ++included;
        const wchar_t *label=t->participants&(1u<<i)?L"Broadcasting":L"Excluded";
        wchar_t old[64]; GetWindowTextW(p->broadcast,old,64);
        if(wcscmp(old,label)) {SetWindowTextW(p->broadcast,label); InvalidateRect(p->broadcast,NULL,FALSE);}
    }
    wchar_t title[80]=L"Keyboard broadcast: off",old[80];
    if(t->broadcasting) swprintf_s(title,80,L"Keyboard broadcast: %d/%d",included,total);
    GetWindowTextW(w->broadcast,old,80);
    if(wcscmp(old,title)) SetWindowTextW(w->broadcast,title);
    EnableWindow(w->broadcast,!t->broadcast_prompt && (t->broadcasting || total>=2));
}
static void broadcast_stop(workspace *w,workspace_tab *t,const wchar_t *reason)
{
    if(!t || !t->broadcasting) return;
    t->broadcasting=FALSE; t->participants=0;
    ++t->broadcast_revision;
    memset(t->targets,0,sizeof(t->targets));
    swprintf_s(t->broadcast_note,128,L"%ls",reason?reason:L"");
    if(!w->destroying) arrange(w);
}
static BOOL broadcast_validate(workspace *w,workspace_tab *t)
{
    if(!t || !t->broadcasting) return FALSE;
    for(int i=0;i<t->layout.count;++i) if(t->participants&(1u<<i)) {
        hb_win_input_target live;
        if(!hb_win_terminal_broadcast_capture(t->panes[i]->content,&live) ||
           !same_target(&live,&t->targets[i])) {
            broadcast_stop(w,t,L"Broadcast stopped: target or input state changed");
            return FALSE;
        }
    }
    return TRUE;
}
static void broadcast_choose(workspace *w,workspace_tab *t,unsigned selected)
{
    if(!t || !t->layout.workspace || t->broadcast_prompt || t->broadcasting ||
       !IsWindowEnabled(w->app->hwnd)) return;
    hb_win_slot slots[HB_WIN_PANES];
    HWND windows[HB_WIN_PANES],hwnd=w->hwnd;
    hb_win_input_target approval[HB_WIN_PANES]={{0}},contexts[HB_WIN_PANES]={{0}};
    hb_win_broadcast_choice choices[HB_WIN_PANES]={{0}};
    wchar_t labels[HB_WIN_PANES][640];
    int count=t->layout.count,source=t->layout.focused,available=0;
    uint64_t tab=t->id;
    for(int i=0;i<count;++i) {
        pane *p=t->panes[i]; slots[i]=p->slot; windows[i]=p->content;
        wchar_t title[400]=L"Empty picker";
        if(p->content) GetWindowTextW(p->content,title,400);
        BOOL allowed=hb_win_terminal_capture(p->content,&approval[i]) &&
            hb_win_terminal_broadcast_capture(p->content,&contexts[i]);
        const wchar_t *context=!allowed?L"Unavailable / connecting / sensitive":
            contexts[i].input.state==HB_INPUT_IDLE?L"Idle":
            contexts[i].input.state==HB_INPUT_BUSY?L"Busy - verify the running program":L"Unknown - verify this terminal";
        swprintf_s(labels[i],640,L"Pane %d: %ls\r\n%ls%ls",
            i+1,title,context,i==source?L" (current input source)":L"");
        choices[i]=(hb_win_broadcast_choice){labels[i],allowed,allowed && (selected&(1u<<i))};
        if(allowed) ++available;
    }
    if(available<2 || !choices[source].allowed) {
        swprintf_s(t->broadcast_note,128,L"Broadcast needs two available terminals and an available input source");
        InvalidateRect(w->hwnd,NULL,FALSE); return;
    }
    t->broadcast_prompt=TRUE; broadcast_refresh(w);
    unsigned mask=0;
    BOOL accepted=hb_win_broadcast_choose(w->app->hwnd,choices,count,&mask);
    if(!IsWindow(hwnd) || state(hwnd)!=w || !(t=tab_find(w,tab))) return;
    t->broadcast_prompt=FALSE;
    if(accepted) {
        BOOL valid=t->layout.count==count && t->layout.focused==source && (mask&(1u<<source));
        for(int i=0;valid && i<count;++i) {
            pane *p=t->panes[i];
            if(p->slot.pane!=slots[i].pane || p->content!=windows[i]) {valid=FALSE;break;}
            if(mask&(1u<<i)) {
                hb_win_input_target live,context;
                valid=hb_win_terminal_capture(p->content,&live) && same_target(&live,&approval[i]) &&
                    hb_win_terminal_broadcast_capture(p->content,&context) && same_target(&context,&contexts[i]);
            }
        }
        if(valid) {
            t->broadcasting=TRUE; t->participants=mask;
            ++t->broadcast_revision;
            memcpy(t->targets,contexts,sizeof(contexts));
            *t->broadcast_note=0;
        } else swprintf_s(t->broadcast_note,128,L"Broadcast not enabled: selection, session or input changed");
    }
    arrange(w);
    if(current(w)==t) pane_focus(focused(t),TRUE);
}
BOOL hb_win_workspace_capture(HWND hwnd,hb_win_workspace_target *target)
{
    if(!target) return FALSE;
    memset(target,0,sizeof(*target));
    workspace *w=state(hwnd);
    workspace_tab *t=current(w);
    if(!w || w->destroying || w->close_pending || !IsWindowVisible(hwnd) ||
       !splittable(t) || t->broadcast_prompt) return FALSE;
    for(int i=0;i<t->layout.count;++i) if(t->panes[i]->opening) return FALSE;
    target->workspace=hwnd; target->slot=focused(t)->slot; target->layout=t->layout;
    target->broadcast_revision=t->broadcast_revision;
    for(int i=0;i<t->layout.count;++i) {
        target->contents[i]=t->panes[i]->content;
        target->generations[i]=hb_win_terminal_generation(t->panes[i]->content);
    }
    return TRUE;
}
static workspace_tab *command_target(const hb_win_workspace_target *target)
{
    if(!target || !target->workspace) return NULL;
    hb_win_workspace_target live;
    if(!hb_win_workspace_capture(target->workspace,&live) ||
       live.slot.tab!=target->slot.tab || live.slot.pane!=target->slot.pane ||
       live.layout.count!=target->layout.count || live.layout.serial!=target->layout.serial ||
       live.layout.root!=target->layout.root || live.layout.workspace!=target->layout.workspace ||
       live.broadcast_revision!=target->broadcast_revision) return NULL;
    for(int i=0;i<live.layout.count;++i)
        if(live.layout.panes[i].id!=target->layout.panes[i].id ||
           live.contents[i]!=target->contents[i] || live.generations[i]!=target->generations[i]) return NULL;
    for(int i=0;i<HB_WIN_NODES;++i) {
        const hb_win_split *a=&live.layout.nodes[i],*b=&target->layout.nodes[i];
        if(a->serial!=b->serial || a->pane!=b->pane || a->a!=b->a || a->b!=b->b ||
           a->down!=b->down || a->ratio!=b->ratio) return NULL;
    }
    return current(state(target->workspace));
}
BOOL hb_win_workspace_action_available(const hb_win_workspace_target *target,hb_win_workspace_action action)
{
    workspace_tab *t=command_target(target);
    if(!t) return FALSE;
    switch(action) {
    case HB_WIN_WORKSPACE_SPLIT_RIGHT: case HB_WIN_WORKSPACE_SPLIT_DOWN:
        return t->layout.count<HB_WIN_PANES;
    case HB_WIN_WORKSPACE_GRID: return TRUE;
    case HB_WIN_WORKSPACE_DETACH: return t->layout.count>1 && focused(t)->content;
    case HB_WIN_WORKSPACE_BROADCAST_STOP: return t->broadcasting;
    case HB_WIN_WORKSPACE_BROADCAST_START: {
        if(!t->layout.workspace || t->broadcasting) return FALSE;
        int available=0;
        for(int i=0;i<t->layout.count;++i) {
            hb_win_input_target ready,context;
            BOOL allowed=hb_win_terminal_capture(t->panes[i]->content,&ready) &&
                hb_win_terminal_broadcast_capture(t->panes[i]->content,&context);
            if(!allowed && i==t->layout.focused) return FALSE;
            if(allowed) ++available;
        }
        return available>=2;
    }
    default: return FALSE;
    }
}
BOOL hb_win_workspace_execute(const hb_win_workspace_target *target,hb_win_workspace_action action)
{
    if(!hb_win_workspace_action_available(target,action)) return FALSE;
    workspace *w=state(target->workspace);
    workspace_tab *t=current(w);
    if(!IsWindowEnabled(w->app->hwnd)) return FALSE;
    switch(action) {
    case HB_WIN_WORKSPACE_SPLIT_RIGHT: case HB_WIN_WORKSPACE_SPLIT_DOWN:
        return split(w,t,action==HB_WIN_WORKSPACE_SPLIT_DOWN);
    case HB_WIN_WORKSPACE_GRID: grid(w,t); break;
    case HB_WIN_WORKSPACE_DETACH: detach(w,target->slot); break;
    case HB_WIN_WORKSPACE_BROADCAST_START: broadcast_choose(w,t,~0u); break;
    case HB_WIN_WORKSPACE_BROADCAST_STOP: broadcast_stop(w,t,L""); pane_focus(focused(t),TRUE); break;
    default: return FALSE;
    }
    return TRUE;
}
/* Route the original event before the source writes it. Preflight every target,
 * then guard each enqueue; no fresh target/context is silently adopted. A
 * failure after sending starts consumes this event and stops, never retries
 * it in a replacement session or duplicates it through the ordinary path. */
BOOL hb_win_workspace_input(HWND hwnd,HWND source,const hb_input_event *event)
{
    workspace *w=state(hwnd);
    workspace_tab *t=current(w);
    if(!w || w->destroying || !t || !t->broadcasting || !event ||
       !IsWindowVisible(hwnd) || !IsWindowEnabled(w->app->hwnd)) return FALSE;
    int index=-1;
    for(int i=0;i<t->layout.count;++i) if(t->panes[i]->content==source) {index=i;break;}
    if(index<0 || !(t->participants&(1u<<index))) return FALSE;
    if(!broadcast_validate(w,t)) return FALSE;
    for(int i=0;i<t->layout.count;++i) if(t->participants&(1u<<i)) {
        hb_win_input_target ready;
        if(!hb_win_terminal_capture(t->panes[i]->content,&ready)) {
            broadcast_stop(w,t,L"Broadcast stopped: a target is not ready");
            return FALSE; /* nothing replicated; direct source input remains manual */
        }
    }
    /* Source first: if it cannot accept input, do not send to other panes. */
    if(!hb_win_terminal_broadcast_write(&t->targets[index],event)) {
        broadcast_stop(w,t,L"Broadcast stopped: input changed before delivery");
        return TRUE;
    }
    for(int i=0;i<t->layout.count;++i) if(i!=index && (t->participants&(1u<<i))) {
        if(!hb_win_terminal_broadcast_write(&t->targets[i],event)) {
            broadcast_stop(w,t,L"Broadcast stopped: partial delivery; check each terminal");
            return TRUE;
        }
    }
    return TRUE;
}
static int hit_gap(workspace *w,POINT point,hb_win_rect *area)
{
    workspace_tab *t=current(w);
    if(!t || !t->layout.workspace) return -1;
    hb_win_rect boxes[HB_WIN_NODES],gaps[HB_WIN_NODES];
    hb_win_layout_rects(&t->layout,bounds(w,t),boxes,gaps);
    for(int i=0;i<HB_WIN_NODES;++i) {
        hb_win_rect g=gaps[i];
        if(g.width>0 && g.height>0 && point.x>=g.x && point.x<g.x+g.width &&
           point.y>=g.y && point.y<g.y+g.height) {
            if(area) *area=boxes[i];
            return i;
        }
    }
    return -1;
}
static void paint(workspace *w,HDC dc)
{
    RECT r; GetClientRect(w->hwnd,&r);
    FillRect(dc,&r,w->app->theme.content);
    workspace_tab *t=current(w);
    SetBkMode(dc,TRANSPARENT); SelectObject(dc,w->app->ui_font);
    const hb_win_palette *colors=w->app->theme.palette;
    SetTextColor(dc,colors->secondary);
    if(!t) {
        r.top=70;
        DrawTextW(dc,L"Open a local terminal or connect to an SSH host.",-1,&r,DT_CENTER|DT_TOP);
        return;
    }
    if(!t->layout.workspace) return;
    hb_win_rect boxes[HB_WIN_NODES],gaps[HB_WIN_NODES];
    hb_win_layout_rects(&t->layout,bounds(w,t),boxes,gaps);
    for(int i=0;i<HB_WIN_NODES;++i) {
        hb_win_split *n=&t->layout.nodes[i];
        if(!n->serial) continue;
        if(n->pane) {
            hb_win_rect box=boxes[i];
            RECT edge={box.x,box.y,box.x+box.width,box.y+box.height};
            int index=hb_win_layout_index(&t->layout,n->pane);
            COLORREF color=t->broadcasting && index>=0 && (t->participants&(1u<<index))
                ?RGB(63,217,127):focused(t)->slot.pane==n->pane?colors->accent:colors->line;
            HBRUSH brush=CreateSolidBrush(color);
            FrameRect(dc,&edge,brush); DeleteObject(brush);
        } else if(i==w->hover_gap || (w->drag_tab==t->id && w->drag_serial==n->serial)) {
            hb_win_rect gap=gaps[i];
            RECT handle={gap.x,gap.y,gap.x+gap.width,gap.y+gap.height};
            if(n->down) {int inset=gap.width/5; handle.left+=inset; handle.right-=inset; handle.top+=2; handle.bottom-=2;}
            else {int inset=gap.height/5; handle.top+=inset; handle.bottom-=inset; handle.left+=2; handle.right-=2;}
            HBRUSH brush=CreateSolidBrush(colors->accent); FillRect(dc,&handle,brush); DeleteObject(brush);
        }
    }
    r.top=r.bottom-31; r.left=216;
    wchar_t status[256];
    if(*t->broadcast_note) swprintf_s(status,256,L"%ls",t->broadcast_note);
    else swprintf_s(status,256,L"%d panes    Ctrl+D / Ctrl+Shift+D: split    Ctrl+Shift+B: broadcast",
        t->layout.count);
    DrawTextW(dc,status,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
}
static LRESULT CALLBACK workspace_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    workspace *w=state(hwnd);
    if(msg==WM_NCCREATE) {
        w=((CREATESTRUCTW *)lp)->lpCreateParams; w->hwnd=hwnd;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)w);
    }
    if(!w) return DefWindowProcW(hwnd,msg,wp,lp);
    if(msg==WM_DRAWITEM && ((DRAWITEMSTRUCT *)lp)->CtlID==593) {
        const DRAWITEMSTRUCT *d=(const DRAWITEMSTRUCT *)lp;
        workspace_tab *t=current(w);
        const hb_win_palette *palette=w->app->theme.palette;
        BOOL on=t && t->broadcasting;
        COLORREF green=broadcast_green(w);
        COLORREF fill=palette->card,border=palette->line,fg=palette->text;
        if(on) {
            fill=RGB((18*GetRValue(green)+82*GetRValue(palette->content))/100,
                     (18*GetGValue(green)+82*GetGValue(palette->content))/100,
                     (18*GetBValue(green)+82*GetBValue(palette->content))/100);
            border=RGB((46*GetRValue(green)+54*GetRValue(border))/100,
                       (46*GetGValue(green)+54*GetGValue(border))/100,
                       (46*GetBValue(green)+54*GetBValue(border))/100);
            fg=green;
        }
        if(w->app->theme.high_contrast && on) {
            fill=GetSysColor(COLOR_HIGHLIGHT);fg=GetSysColor(COLOR_HIGHLIGHTTEXT);border=fg;
        }
        if(d->itemState&ODS_DISABLED) fg=palette->muted;
        FillRect(d->hDC,&d->rcItem,w->app->theme.content);
        HBRUSH brush=CreateSolidBrush(fill);HPEN pen=CreatePen(PS_SOLID,1,border);
        HGDIOBJ oldbrush=SelectObject(d->hDC,brush),oldpen=SelectObject(d->hDC,pen);
        RECT r=d->rcItem;
        RoundRect(d->hDC,r.left,r.top,r.right,r.bottom,12,12);
        SelectObject(d->hDC,oldpen);SelectObject(d->hDC,oldbrush);DeleteObject(pen);DeleteObject(brush);
        wchar_t label[80];GetWindowTextW(d->hwndItem,label,80);
        SetBkMode(d->hDC,TRANSPARENT);SetTextColor(d->hDC,fg);SelectObject(d->hDC,w->app->ui_font);
        InflateRect(&r,-8,0);
        DrawTextW(d->hDC,label,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_CENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
        if(d->itemState&ODS_FOCUS) {InflateRect(&r,4,-3);DrawFocusRect(d->hDC,&r);}
        return TRUE;
    }
    LRESULT result;
    if(hb_win_theme_message(w->app,hwnd,msg,wp,lp,&result)) return result;
    switch(msg) {
    case WM_CREATE:
        w->active=-1; w->hover_gap=-1;
        w->tabs=CreateWindowExW(0,WC_TABCONTROLW,L"",
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|TCS_SINGLELINE|TCS_FOCUSNEVER|WS_CLIPCHILDREN,
            0,0,500,36,hwnd,(HMENU)581,GetModuleHandleW(NULL),NULL);
        SendMessageW(w->tabs,WM_SETFONT,(WPARAM)w->app->ui_font,TRUE);
        TabCtrl_SetItemSize(w->tabs,0,34);
        TabCtrl_SetPadding(w->tabs,7,0);TabCtrl_SetMinTabWidth(w->tabs,0);
        w->tab_images=ImageList_Create(16,16,ILC_COLOR32,1,0);
        HBITMAP spacer=CreateBitmap(16,16,1,32,NULL);
        if(w->tab_images && spacer) ImageList_Add(w->tab_images,spacer,NULL);
        if(spacer) DeleteObject(spacer);
        TabCtrl_SetImageList(w->tabs,w->tab_images);
        w->tab_tooltip=CreateWindowExW(WS_EX_TOPMOST,TOOLTIPS_CLASSW,NULL,
            WS_POPUP|TTS_ALWAYSTIP|TTS_NOPREFIX,CW_USEDEFAULT,CW_USEDEFAULT,CW_USEDEFAULT,CW_USEDEFAULT,
            hwnd,NULL,GetModuleHandleW(NULL),NULL);
        SendMessageW(w->tab_tooltip,CCM_SETUNICODEFORMAT,TRUE,0);
        SendMessageW(w->tab_tooltip,TTM_SETMAXTIPWIDTH,0,480);
        hb_win_workspace_reload_tab_mode(hwnd);
        SetWindowSubclass(w->tabs,tabs_proc,1,(DWORD_PTR)w);
        w->rename_edit=CreateWindowExW(0,L"EDIT",L"",
            WS_CHILD|WS_BORDER|ES_AUTOHSCROLL,0,0,136,22,w->tabs,(HMENU)598,GetModuleHandleW(NULL),NULL);
        SendMessageW(w->rename_edit,WM_SETFONT,(WPARAM)w->app->ui_font,FALSE);
        SendMessageW(w->rename_edit,EM_SETLIMITTEXT,80,0);
        SetWindowSubclass(w->rename_edit,rename_proc,1,(DWORD_PTR)w);
        w->add=button(w,hwnd,L"+ New tab",583);
        w->close=button(w,hwnd,L"Close tab",582);
        w->reconnect=button(w,hwnd,L"Reconnect",584);
        w->layout_button=button(w,hwnd,L"Layout",585);
        w->broadcast=button(w,hwnd,L"Keyboard broadcast: off",593);
        ShowWindow(w->broadcast,SW_HIDE);
        SetTimer(hwnd,4,150,NULL);
        return 0;
    case WM_SIZE: arrange(w); gesture_tick(w); return 0;
    case WM_TIMER:
        if(wp==3) {gesture_tick(w); return 0;}
        if(wp==5) {tabs_tick(w);return 0;}
        if(wp==4) {
            for(size_t i=0;i<w->count;++i) if(w->items[i]->broadcasting) broadcast_validate(w,w->items[i]);
            broadcast_refresh(w); return 0;
        }
        break;
    case WM_SETFOCUS: SetFocus(focus_target(focused(current(w)))); return 0;
    case WM_SHOWWINDOW:
        if(!wp) {
            if(w->tab_menu_open) EndMenu();
            rename_finish(w,TRUE,FALSE);
            tabs_finish(w);
            SendMessageW(w->tab_tooltip,TTM_POP,0,0);
            cancel_drag(w);
            HWND page=hb_win_workspace_active(hwnd);
            if(hb_win_new_tab_is(page)) SendMessageW(page,WM_CANCELMODE,0,0);
        }
        break;
    case WM_CANCELMODE: case WM_CAPTURECHANGED:
        if(msg==WM_CANCELMODE) {
            SendMessageW(w->tab_tooltip,TTM_POP,0,0);
            HWND page=hb_win_workspace_active(hwnd);
            if(hb_win_new_tab_is(page)) SendMessageW(page,WM_CANCELMODE,0,0);
        }
        cancel_drag(w); return 0;
    case WM_LBUTTONDOWN: case WM_LBUTTONDBLCLK: {
        POINT point={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        int n=hit_gap(w,point,NULL);
        workspace_tab *t=current(w);
        if(n>=0 && IsWindowEnabled(w->app->hwnd)) {
            if(msg==WM_LBUTTONDBLCLK) {
                cancel_drag(w); hb_win_layout_ratio(&t->layout,t->layout.nodes[n].serial,.5); arrange(w);
            } else {
                w->drag_tab=t->id; w->drag_serial=t->layout.nodes[n].serial;
                SetCapture(hwnd); InvalidateRect(hwnd,NULL,FALSE);
            }
        }
        return 0;
    }
    case WM_MOUSEMOVE: {
        POINT point={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        workspace_tab *t=current(w);
        if(w->drag_serial) {
            if(!t || t->id!=w->drag_tab || GetCapture()!=hwnd ||
               !IsWindowVisible(hwnd) || !IsWindowEnabled(w->app->hwnd)) {cancel_drag(w); return 0;}
            hb_win_rect boxes[HB_WIN_NODES],gaps[HB_WIN_NODES];
            hb_win_layout_rects(&t->layout,bounds(w,t),boxes,gaps);
            for(int i=0;i<HB_WIN_NODES;++i) if(t->layout.nodes[i].serial==w->drag_serial) {
                hb_win_split *n=&t->layout.nodes[i];
                hb_win_rect r=boxes[i];
                int size=n->down?r.height:r.width;
                int pos=n->down?point.y-r.y:point.x-r.x;
                if(size>0) hb_win_layout_ratio(&t->layout,n->serial,(double)pos/size);
                SetCursor(LoadCursorW(NULL,n->down?IDC_SIZENS:IDC_SIZEWE));
                arrange(w); return 0;
            }
            cancel_drag(w);
        } else {
            int gap=hit_gap(w,point,NULL);
            if(gap!=w->hover_gap) {w->hover_gap=gap; InvalidateRect(hwnd,NULL,FALSE);}
            if(gap>=0) {
                TRACKMOUSEEVENT track={sizeof(track),TME_LEAVE,hwnd,0}; TrackMouseEvent(&track);
                SetCursor(LoadCursorW(NULL,t->layout.nodes[gap].down?IDC_SIZENS:IDC_SIZEWE));
            }
        }
        return 0;
    }
    case WM_MOUSELEAVE: w->hover_gap=-1; InvalidateRect(hwnd,NULL,FALSE); return 0;
    case WM_LBUTTONUP: if(w->drag_serial) cancel_drag(w); return 0;
    case WM_SETCURSOR: {
        POINT point; GetCursorPos(&point); ScreenToClient(hwnd,&point);
        int gap=hit_gap(w,point,NULL);
        workspace_tab *t=current(w);
        if(gap>=0) {SetCursor(LoadCursorW(NULL,t->layout.nodes[gap].down?IDC_SIZENS:IDC_SIZEWE)); return TRUE;}
        break;
    }
    case WM_NOTIFY:
        if(((NMHDR *)lp)->idFrom==581 && ((NMHDR *)lp)->code==TCN_SELCHANGE) {
            activate(w,TabCtrl_GetCurSel(w->tabs)); return 0;
        }
        break;
    case WM_COMMAND:
        if(LOWORD(wp)==593 && current(w) && current(w)->layout.workspace) {
            workspace_tab *t=current(w);
            if(t->broadcasting) {broadcast_stop(w,t,L""); pane_focus(focused(t),TRUE);}
            else broadcast_choose(w,t,~0u);
            return 0;
        }
        if(LOWORD(wp)==584) {
            pane *p=focused(current(w));
            if(p && p->content) SendMessageW(p->content,WM_COMMAND,584,0);
            arrange(w); return 0;
        }
        if(LOWORD(wp)==583) {hb_win_new_tab_open(w->app); return 0;}
        if(LOWORD(wp)==582 && current(w)) {close_tab(w,current(w)->id); return 0;}
        if(LOWORD(wp)==585) {
            RECT r; GetWindowRect(w->layout_button,&r);
            layout_menu(w,current(w),(POINT){r.left,r.bottom}); return 0;
        }
        break;
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd,&ps); paint(w,ps.hdc); EndPaint(hwnd,&ps); return 0;
    }
    case WM_DESTROY:
        w->rename_tab=0;
        w->destroying=TRUE;
        KillTimer(hwnd,4);KillTimer(hwnd,5);
        if(w->tab_tooltip) DestroyWindow(w->tab_tooltip);
        w->tab_tooltip=NULL;
        cancel_drag(w);
        while(w->count) {
            workspace_tab *t=w->items[--w->count];
            for(int i=0;i<t->layout.count;++i) {
                if(t->panes[i]->content) DestroyWindow(t->panes[i]->content);
                view_free(t->panes[i]);
            }
            free(t);
        }
        return 0;
    case WM_NCDESTROY:
        if(w->tab_images) ImageList_Destroy(w->tab_images);
        free(w->items); free(w); SetWindowLongPtrW(hwnd,GWLP_USERDATA,0); break;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
HWND hb_win_workspace_create(hb_win_app *app)
{
    WNDCLASSW wc={0};
    wc.hInstance=GetModuleHandleW(NULL); wc.hCursor=LoadCursorW(NULL,IDC_ARROW);
    wc.lpfnWndProc=header_proc; wc.lpszClassName=L"HarborPaneHeader";
    if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return NULL;
    wc.lpfnWndProc=picker_proc; wc.lpszClassName=L"HarborPanePicker";
    if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return NULL;
    wc.lpfnWndProc=layer_proc; wc.lpszClassName=L"HarborWorkspaceDragLayer";
    if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return NULL;
    wc.style=CS_DBLCLKS; wc.lpfnWndProc=workspace_proc; wc.lpszClassName=L"HarborWorkspace";
    if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return NULL;
    workspace *w=calloc(1,sizeof(*w)); if(!w) return NULL;
    w->app=app;
    HWND hwnd=CreateWindowExW(0,wc.lpszClassName,L"",WS_CHILD|WS_CLIPCHILDREN,
        270,202,800,500,app->hwnd,(HMENU)580,wc.hInstance,w);
    /* A created window owns w through WM_NCDESTROY. */
    return hwnd;
}
BOOL hb_win_workspace_add(HWND hwnd,HWND content)
{
    workspace *w=state(hwnd);
    if(!w || w->destroying || !tab_new(w,NULL,content)) return FALSE;
    activate(w,(int)w->count-1);
    return TRUE;
}
BOOL hb_win_workspace_copy_valid(const hb_win_tab_source *source)
{
    if(!source) return FALSE;
    workspace *w=state(source->workspace);
    workspace_tab *t=tab_find(w,source->slot.tab);
    pane *p=slot_find(w,source->slot);
    return w && !w->close_pending && t && !t->layout.workspace && t->layout.count==1 &&
        p && p->content==source->terminal &&
        source->generation==hb_win_terminal_generation(p->content) &&
        hb_win_terminal_can_duplicate(p->content) &&
        IsWindowVisible(w->hwnd) && IsWindowEnabled(w->app->hwnd);
}
BOOL hb_win_workspace_copy_attach(const hb_win_tab_source *source,HWND terminal)
{
    if(!hb_win_workspace_copy_valid(source)) return FALSE;
    workspace *w=state(source->workspace);
    workspace_tab *original=tab_find(w,source->slot.tab);
    size_t index=0;
    while(w->items[index]!=original) ++index;
    workspace_tab *copy=tab_new(w,NULL,terminal);
    if(!copy) return FALSE;
    /* Native item indices own no session identity; refresh all layout spacers
     * after moving the new tab from the end to the source's immediate right. */
    memmove(w->items+index+2,w->items+index+1,(w->count-index-2)*sizeof(*w->items));
    w->items[index+1]=copy;
    if(w->active>(int)index) ++w->active;
    wcscpy_s(copy->custom_title,81,original->custom_title);
    for(size_t i=0;i<w->count;++i) w->items[i]->tab_cells=-1;
    title_update(w,copy);
    activate(w,(int)index+1);
    return TRUE;
}
BOOL hb_win_workspace_slot_valid(HWND hwnd,const hb_win_slot *slot)
{
    if(!slot) return FALSE;
    workspace *w=state(hwnd);
    pane *p=slot_find(w,*slot);
    return p && (!p->content || (hb_win_new_tab_is(p->content) &&
        current(w)==tab_find(w,slot->tab) && IsWindowVisible(p->content)));
}
BOOL hb_win_workspace_slot_for(HWND hwnd,HWND content,hb_win_slot *slot)
{
    workspace *w=state(hwnd);
    workspace_tab *t=current(w);
    if(!w || w->destroying || !t || !slot || !IsWindowVisible(content)) return FALSE;
    pane *p=focused(t);
    if(!p || p->content!=content) return FALSE;
    *slot=p->slot; return TRUE;
}
/* Allocate both empty views and a complete model before replacing the page. */
BOOL hb_win_workspace_new_at(HWND hwnd,const hb_win_slot *slot)
{
    workspace *w=state(hwnd);
    pane *old=slot?slot_find(w,*slot):NULL;
    workspace_tab *t=slot?tab_find(w,slot->tab):NULL;
    if(!old || !hb_win_new_tab_is(old->content) || t!=current(w) ||
       !IsWindowVisible(old->content) || !IsWindowEnabled(w->app->hwnd)) return FALSE;
    pane *left=view_new(w,t->id,old->slot.pane,NULL);
    pane *right=left?view_new(w,t->id,++w->next_id,NULL):NULL;
    hb_win_layout layout;
    hb_win_layout_init(&layout,old->slot.pane,FALSE);
    if(!left || !right || !hb_win_layout_split(&layout,old->slot.pane,right->slot.pane,FALSE,FALSE)) {
        view_free(left); view_free(right); return FALSE;
    }
    HWND page=old->content;
    t->layout=layout; t->layout.focused=0;
    t->panes[0]=left; t->panes[1]=right;
    view_free(old);
    DestroyWindow(page);
    title_update(w,t); arrange(w); pane_focus(left,TRUE);
    return TRUE;
}
BOOL hb_win_workspace_attach(HWND hwnd,HWND terminal,const hb_win_slot *slot)
{
    if(!slot) return hb_win_workspace_add(hwnd,terminal);
    workspace *w=state(hwnd);
    pane *p=slot_find(w,*slot);
    if(!p || !hb_win_workspace_slot_valid(hwnd,slot)) return FALSE;
    workspace_tab *t=tab_find(w,slot->tab);
    HWND previous=p->content;
    if(!previous && !hb_win_layout_replace(&t->layout,slot->pane)) return FALSE;
    broadcast_stop(w,t,L"Broadcast stopped: panes changed");
    if(w->gesture.identity==p) gesture_cancel(w);
    p->content=terminal;
    if(previous) DestroyWindow(previous);
    DestroyWindow(p->picker); p->picker=NULL; p->local=NULL; p->hosts=NULL; p->connect=NULL;
    hb_obj_list_free(p->choices,p->choice_count); p->choices=NULL; p->choice_count=0;
    title_update(w,t); arrange(w);
    return TRUE;
}
void hb_win_workspace_remove(HWND hwnd,HWND terminal)
{
    workspace *w=state(hwnd); if(!w || w->destroying) return;
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        for(int j=0;j<t->layout.count;++j) if(t->panes[j]->content==terminal) {
            remove_view(w,t,j,FALSE); return;
        }
    }
}
void hb_win_workspace_title(HWND hwnd,HWND terminal,const wchar_t *title)
{
    workspace *w=state(hwnd); if(!w || w->destroying) return;
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        for(int j=0;j<t->layout.count;++j) if(t->panes[j]->content==terminal) {
            SetWindowTextW(t->panes[j]->header,title);
            InvalidateRect(t->panes[j]->header,NULL,FALSE);
            title_update(w,t);
            pane *p=focused(current(w));
            EnableWindow(w->reconnect,p && hb_win_terminal_can_reconnect(p->content));
            return;
        }
    }
}
void hb_win_workspace_focus(HWND hwnd,HWND terminal)
{
    workspace *w=state(hwnd);
    workspace_tab *t=current(w);
    if(!w || w->destroying || !t) return;
    for(int j=0;j<t->layout.count;++j) if(t->panes[j]->content==terminal) {pane_focus(t->panes[j],FALSE); return;}
}
HWND hb_win_workspace_active(HWND hwnd)
{
    workspace *w=state(hwnd);
    pane *p=w && !w->destroying?focused(current(w)):NULL;
    return p?p->content:NULL;
}
BOOL hb_win_workspace_select(HWND hwnd,HWND terminal)
{
    workspace *w=state(hwnd);
    if(!w || w->destroying) return FALSE;
    for(size_t i=0;i<w->count;++i) {
        workspace_tab *t=w->items[i];
        for(int j=0;j<t->layout.count;++j) if(t->panes[j]->content==terminal) {
            t->layout.focused=j; activate(w,(int)i); return TRUE;
        }
    }
    return FALSE;
}
void hb_win_workspace_close_host(HWND hwnd,const char *id)
{
    workspace *w=state(hwnd);
    if(!w || w->destroying) return;
    /* Snapshot stable slots: callbacks may synchronously remove entire tabs. */
    size_t count=0;
    hb_win_slot *slots=calloc(w->count*HB_WIN_PANES,sizeof(*slots));
    if(!slots) return;
    for(size_t i=0;i<w->count;++i) for(int j=0;j<w->items[i]->layout.count;++j)
        slots[count++]=w->items[i]->panes[j]->slot;
    for(size_t i=0;i<count;++i) {
        pane *p=slot_find(w,slots[i]); if(!p || !p->content) continue;
        hb_win_sftp_close_host(p->content,id);
        p=slot_find(w,slots[i]);
        if(p && hb_win_terminal_matches_host(p->content,id)) SendMessageW(p->content,WM_CLOSE,0,0);
    }
    free(slots);
}
void hb_win_workspace_apply_terminal_theme(HWND hwnd,const char *id)
{
    workspace *w=state(hwnd);
    if(!w || w->destroying) return;
    for(size_t i=0;i<w->count;++i) for(int j=0;j<w->items[i]->layout.count;++j)
        hb_win_terminal_apply_theme(w->items[i]->panes[j]->content,id);
}
BOOL hb_win_workspace_key(hb_win_app *app,MSG *msg)
{
    workspace *w=state(app->workspace);
    if(!w || w->destroying) return FALSE;
    /* Activating a tab transfers focus to its body. Consume that physical
     * key's repeats and release before the newly focused terminal sees them.
     * A new press recovers if another native modal loop consumed the release. */
    unsigned activation=msg->wParam==VK_RETURN?1u:msg->wParam==VK_SPACE?2u:0;
    if(activation && (w->tab_activation_keys&activation) &&
       (msg->message==WM_KEYDOWN || msg->message==WM_KEYUP)) {
        BOOL owner=GetAncestor(msg->hwnd,GA_ROOT)==app->hwnd;
        if(msg->message==WM_KEYUP) {
            w->tab_activation_keys&=~activation;
            if(owner) return TRUE;
        } else if(msg->lParam&(1L<<30)) {
            if(owner) return TRUE;
        } else w->tab_activation_keys&=~activation;
    }
    if((msg->message!=WM_KEYDOWN && msg->message!=WM_SYSKEYDOWN) ||
       !app->workspace || !IsWindowVisible(app->workspace) ||
       !IsWindowEnabled(app->hwnd) ||
       (msg->hwnd!=app->workspace && !IsChild(app->workspace,msg->hwnd))) return FALSE;
    if(msg->hwnd==w->rename_edit && w->rename_tab) {
        if(w->rename_composing || msg->wParam==VK_PROCESSKEY) return FALSE;
        if(GetKeyState(VK_CONTROL)>=0 && GetKeyState(VK_MENU)>=0 &&
           (msg->wParam==VK_RETURN || msg->wParam==VK_ESCAPE || msg->wParam==VK_TAB)) {
            app->command_release_key=(UINT)msg->wParam;
            rename_finish(w,msg->wParam!=VK_ESCAPE,TRUE);
            if(msg->wParam==VK_TAB) SetFocus(w->tabs);
            return TRUE;
        }
    }
    if(msg->wParam==VK_PROCESSKEY) {
        UINT key=ImmGetVirtualKey(msg->hwnd);
        if(key && key!=VK_PROCESSKEY) msg->wParam=key;
    }
    workspace_tab *t=current(w);
    if(!w || !t) return FALSE;
    if(msg->wParam==VK_ESCAPE && (w->drag_serial || w->gesture.origin)) {cancel_drag(w); return TRUE;}
    BOOL control=GetKeyState(VK_CONTROL)<0,shift=GetKeyState(VK_SHIFT)<0,alt=GetKeyState(VK_MENU)<0;
    if(msg->hwnd==w->tabs && msg->wParam==VK_F2 && !control && !shift && !alt) {
        if(!(msg->lParam&(1L<<30))) rename_begin(w,t);
        return TRUE;
    }
    if(msg->hwnd==w->tabs && !control && !shift && !alt) {
        int index=TabCtrl_GetCurFocus(w->tabs);
        if(index<0 || (size_t)index>=w->count) return FALSE;
        if(activation) {
            if(!(msg->lParam&(1L<<30))) {
                w->tab_activation_keys|=activation;
                activate(w,index);
            }
            return TRUE;
        }
        /* Native arrow navigation selects immediately. Retain strip focus so
         * further arrows stay navigation; Enter/Space enters the chosen body. */
        if(msg->wParam==VK_LEFT || msg->wParam==VK_RIGHT ||
           msg->wParam==VK_HOME || msg->wParam==VK_END) {
            if(msg->wParam==VK_LEFT && index>0) --index;
            if(msg->wParam==VK_RIGHT && (size_t)(index+1)<w->count) ++index;
            if(msg->wParam==VK_HOME) index=0;
            if(msg->wParam==VK_END) index=(int)w->count-1;
            activate(w,index); SetFocus(w->tabs);
            return TRUE;
        }
    }
    if(control && !alt) {
        if(shift && msg->wParam=='B' && t->layout.workspace) {
            if(!(msg->lParam & (1L<<30))) SendMessageW(w->hwnd,WM_COMMAND,593,0);
            return TRUE;
        }
        if(msg->wParam=='W') {
            if(!(msg->lParam & (1L<<30))) {
                if(shift) close_pane(w,focused(t)->slot,FALSE);
                else close_tab(w,t->id);
            }
            return TRUE;
        }
        if(msg->wParam=='D' && splittable(t)) {
            if(!(msg->lParam & (1L<<30))) split(w,t,shift);
            return TRUE;
        }
        if(msg->wParam==VK_TAB) {
            int next=(w->active+(shift?(int)w->count-1:1))%(int)w->count;
            activate(w,next); return TRUE;
        }
    }
    if(alt && !control && msg->wParam>=VK_LEFT && msg->wParam<=VK_DOWN && t->layout.workspace) {
        int step=(msg->wParam==VK_LEFT || msg->wParam==VK_UP)?-1:1;
        pane_focus(t->panes[(t->layout.focused+t->layout.count+step)%t->layout.count],TRUE);
        return TRUE;
    }
    /* Terminal Tab stays terminal input. Headers, picker and toolbar use native
     * controls, with an explicit traversal rather than IsDialogMessage eating
     * the terminal's Return/Tab/Escape. */
    pane *p=focused(t);
    for(int i=0;i<t->layout.count;++i) {
        pane *candidate=t->panes[i];
        if(msg->hwnd==candidate->header || IsChild(candidate->header,msg->hwnd) ||
           (candidate->picker && (msg->hwnd==candidate->picker || IsChild(candidate->picker,msg->hwnd)))) {
            p=candidate; pane_focus(p,FALSE); break;
        }
    }
    if(!control && !alt && msg->wParam==VK_F6) {
        if(p && t->layout.workspace) SetFocus(msg->hwnd==p->header?focus_target(p):p->header);
        else SetFocus(w->tabs);
        return TRUE;
    }
    if(!control && !alt && msg->wParam==VK_RETURN) {
        if(p && msg->hwnd==p->hosts) {picker_open(p,FALSE); return TRUE;}
        wchar_t cls[32]; GetClassNameW(msg->hwnd,cls,32);
        if(!_wcsicmp(cls,L"BUTTON")) {SendMessageW(msg->hwnd,BM_CLICK,0,0); return TRUE;}
        if(p && msg->hwnd==p->header) {pane_focus(p,TRUE); return TRUE;}
    }
    if(!control && !alt && msg->wParam==VK_TAB) {
        HWND controls[6+HB_WIN_PANES*6]; int count=0,found=-1;
        controls[count++]=w->tabs; controls[count++]=w->layout_button; controls[count++]=w->reconnect;
        controls[count++]=w->add; controls[count++]=w->close; controls[count++]=w->broadcast;
        for(int i=0;i<t->layout.count;++i) {
            pane *v=t->panes[i];
            if(t->layout.workspace) {controls[count++]=v->header; controls[count++]=v->broadcast; controls[count++]=v->close;}
            if(!v->content) {controls[count++]=v->local; controls[count++]=v->hosts; controls[count++]=v->connect;}
        }
        for(int i=0;i<count;++i) if(controls[i]==msg->hwnd) {found=i; break;}
        if(found>=0) {
            for(int step=1;step<=count;++step) {
                HWND next=controls[(found+count+(shift?-step:step))%count];
                if(IsWindowVisible(next) && IsWindowEnabled(next)) {SetFocus(next); break;}
            }
            return TRUE;
        }
    }
    return FALSE;
}
