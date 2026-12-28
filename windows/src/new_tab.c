#include "hb_win.h"
#include "hb_win_pty.h"
#include <commctrl.h>
#include <windowsx.h>
#include <imm.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

enum { NT_QUERY=940, NT_LOCAL, NT_WORKSPACE, NT_HOST, NT_HEADING, NT_EMPTY, NT_CLEAR, NT_ROW=960 };
#define NT_REFRESH (WM_APP+71)
typedef struct {
    hb_obj *host;
    wchar_t title[256], detail[768], keywords[1536];
    int64_t recent;
    int score;
    BOOL available;
} choice;
typedef struct {
    HWND hwnd, query, local, workspace, host, heading, empty, clear, space, hover;
    hb_win_app *app;
    HFONT heading_font;
    BOOL *attached;
    BOOL native_cue;
    wchar_t shell_name[256];
    choice *choices;
    size_t count;
    HWND *rows;
    size_t *indices, row_count;
    int scroll, height;
    BOOL layout, composing, refresh_pending, opening, raw;
} new_tab;
static new_tab *state(HWND h) {return (new_tab *)GetWindowLongPtrW(h,GWLP_USERDATA);}
static void layout(new_tab *p);
static void filter(new_tab *p);
static void refresh(new_tab *p);
static void dispatch(new_tab *p,HWND control);
static LRESULT CALLBACK control_proc(HWND,UINT,WPARAM,LPARAM,UINT_PTR,DWORD_PTR);

BOOL hb_win_new_tab_is(HWND h)
{
    wchar_t cls[32];
    return h && GetClassNameW(h,cls,32) && !wcscmp(cls,L"HarborNewTab");
}
static BOOL ready(new_tab *p)
{
    return !p->opening && IsWindowEnabled(p->app->hwnd) && IsWindowVisible(p->hwnd) &&
        hb_win_workspace_active(p->app->workspace)==p->hwnd;
}
static void cancel(new_tab *p)
{
    HWND pressed=p->space; p->space=NULL;
    if(pressed && IsWindow(pressed)) SendMessageW(pressed,BM_SETSTATE,FALSE,0);
}
static void wide(const char *text,wchar_t *out,int capacity)
{
    out[0]=0;
    if(text) MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text,-1,out,capacity);
}
static void query(new_tab *p,wchar_t out[512])
{
    wchar_t raw[512]; GetWindowTextW(p->query,raw,512);
    wchar_t *start=raw;
    while(iswspace(*start)) ++start;
    wcscpy_s(out,512,start);
    size_t n=wcslen(out);
    while(n && iswspace(out[n-1])) out[--n]=0;
}
static HWND control(new_tab *p,const wchar_t *cls,const wchar_t *text,DWORD style,int id)
{
    HWND h=CreateWindowExW(0,cls,text,WS_CHILD|WS_VISIBLE|style,
        0,0,1,1,p->hwnd,(HMENU)(INT_PTR)id,GetModuleHandleW(NULL),NULL);
    if(h) {
        SendMessageW(h,WM_SETFONT,(WPARAM)p->app->ui_font,TRUE);
        SetWindowSubclass(h,control_proc,1,(DWORD_PTR)p);
    }
    return h;
}
static HWND button(new_tab *p,const wchar_t *text,int id)
{
    return control(p,L"BUTTON",text,WS_TABSTOP|BS_OWNERDRAW,id);
}
static void rows_free(new_tab *p)
{
    cancel(p);
    HWND focused=GetFocus();
    for(size_t i=0;i<p->row_count;++i) {
        if(focused==p->rows[i]) SetFocus(p->query);
        if(p->hover==p->rows[i]) p->hover=NULL;
        DestroyWindow(p->rows[i]);
    }
    free(p->rows); free(p->indices);
    p->rows=NULL; p->indices=NULL; p->row_count=0;
}
static void choices_free(new_tab *p)
{
    for(size_t i=0;i<p->count;++i) hb_obj_free(p->choices[i].host);
    free(p->choices); p->choices=NULL; p->count=0;
}
static bool log_recent(const hb_log *log,void *data)
{
    new_tab *p=data;
    if(log->host_id && *log->host_id)
        for(size_t i=0;i<p->count;++i)
            if(!strcmp(hb_obj_id(p->choices[i].host),log->host_id) && log->ts>p->choices[i].recent)
                p->choices[i].recent=log->ts;
    return true;
}
static int recent_order(const void *a,const void *b)
{
    const choice *x=a,*y=b;
    if(x->recent!=y->recent) return x->recent>y->recent?-1:1;
    int name=_wcsicmp(x->title,y->title);
    return name?name:strcmp(hb_obj_id(x->host),hb_obj_id(y->host));
}
static void refresh(new_tab *p)
{
    if(p->opening || p->composing) {p->refresh_pending=TRUE;return;}
    p->refresh_pending=FALSE;
    hb_obj **hosts=NULL; size_t count=0;
    if(hb_vault_list(p->app->store.vault,"host",&hosts,&count)!=HB_OK) return;
    choice *items=count?calloc(count,sizeof(*items)):NULL;
    if(count && !items) {hb_obj_list_free(hosts,count);return;}
    rows_free(p); choices_free(p);
    p->choices=items;
    for(size_t i=0;i<count;++i) {
        hb_obj *host=hosts[i];
        if(hb_obj_tombstone(host)) continue;
        choice *c=&p->choices[p->count++];
        c->host=host; hosts[i]=NULL;
        const char *proto=hb_obj_get_str(host,"proto"),*name=hb_obj_get_str(host,"name");
        const char *address=hb_obj_get_str(host,"address"),*group=hb_obj_get_str(host,"group");
        wchar_t addr[512],user[256],type[32],group_name[256],group_id[128];
        wide(name && *name?name:address,c->title,256);
        wide(address,addr,512); wide(hb_obj_get_str(host,"user"),user,256);
        wide(proto && *proto?proto:"ssh",type,32); wide(group,group_id,128);
        group_name[0]=0;
        hb_obj *g=NULL;
        if(group && hb_vault_get(p->app->store.vault,group,&g)==HB_OK && g && !hb_obj_tombstone(g))
            wide(hb_obj_get_str(g,"name"),group_name,256);
        hb_obj_free(g);
        const char **jumps=NULL; size_t njumps=0;
        hb_obj_get_strv_checked(host,"jump",32,&jumps,&njumps); free(jumps);
        swprintf_s(c->detail,768,L"%ls  %ls%ls%ls:%lld%ls",type,user,*user?L"@":L"",addr,
            (long long)hb_obj_get_int(host,"port",22),njumps?L"  · SSH tunnel":L"");
        swprintf_s(c->keywords,1536,L"%ls %ls %ls %ls %ls",addr,user,type,group_name,group_id);
        const char **tags=NULL; size_t ntags=0;
        if(hb_obj_get_strv_checked(host,"tags",256,&tags,&ntags)==HB_OK) {
            for(size_t tag=0;tag<ntags;++tag) {
                wchar_t label[256]; wide(tags[tag],label,256);
                wcsncat_s(c->keywords,1536,L" ",_TRUNCATE);
                wcsncat_s(c->keywords,1536,label,_TRUNCATE);
            }
        }
        free(tags);
        c->recent=hb_obj_get_int(host,"last_connected",0);
        c->available=proto && !strcmp(proto,"local");
        if(c->available) swprintf_s(c->detail,768,L"Local terminal · %ls",p->shell_name);
        if(!proto || !*proto || !strcmp(proto,"ssh")) {
            hb_obj **route=NULL; size_t nr=0;
            c->available=hb_win_host_route(p->app->store.vault,host,&route,&nr)==HB_OK;
            hb_obj_list_free(route,nr);
        }
    }
    hb_obj_list_free(hosts,count);
    hb_vault_log_foreach(p->app->store.vault,NULL,true,log_recent,p);
    if(p->count>1) qsort(p->choices,p->count,sizeof(*p->choices),recent_order);
    filter(p);
}
static void filter(new_tab *p)
{
    rows_free(p);
    wchar_t text[512]; query(p,text);
    p->raw=FALSE; p->scroll=0;
    size_t capacity=p->count+1;
    p->rows=calloc(capacity,sizeof(*p->rows)); p->indices=calloc(capacity,sizeof(*p->indices));
    if(!p->rows || !p->indices) {layout(p);return;}
    for(size_t i=0;i<p->count;++i) {
        choice *c=&p->choices[i];
        c->score=c->available?hb_win_search_score(text,c->title,c->keywords):-1;
        if(c->score<0) continue;
        size_t at=p->row_count;
        while(at && p->choices[p->indices[at-1]].score>c->score) {
            p->indices[at]=p->indices[at-1]; --at;
        }
        p->indices[at]=i; ++p->row_count;
    }
    /* An unsupported saved name must not silently turn into a raw SSH target. */
    BOOL exact=FALSE;
    for(size_t i=0;i<p->count;++i) if(!_wcsicmp(text,p->choices[i].title)) exact=TRUE;
    hb_obj *draft=*text && !p->row_count && !exact?hb_win_quick_target(text):NULL;
    if(draft) {p->raw=TRUE;p->row_count=1;hb_obj_free(draft);}
    for(size_t i=0;i<p->row_count;++i) {
        wchar_t label[1040];
        if(p->raw) swprintf_s(label,1040,L"Connect to %ls\nUnsaved SSH · review account and authentication",text);
        else {
            choice *c=&p->choices[p->indices[i]];
            swprintf_s(label,1040,L"%ls\n%ls",c->title,c->detail);
        }
        p->rows[i]=button(p,label,NT_ROW);
    }
    wchar_t title[100];
    if(!*text) wcscpy_s(title,100,L"Recent connections");
    else if(p->raw) wcscpy_s(title,100,L"Connect to an unsaved host");
    else swprintf_s(title,100,L"Search results · %zu",p->row_count);
    SetWindowTextW(p->heading,title);
    ShowWindow(p->empty,p->row_count?SW_HIDE:SW_SHOW);
    ShowWindow(p->clear,!p->row_count && *text?SW_SHOW:SW_HIDE);
    layout(p);
}
static void place(new_tab *p,HWND h,int x,int y,int w,int height)
{
    MoveWindow(h,x,y-p->scroll,w>1?w:1,height,TRUE);
}
static void layout(new_tab *p)
{
    if(p->layout || !p->query) return;
    p->layout=TRUE;
    RECT r; GetClientRect(p->hwnd,&r);
    int top=40;
    p->height=top+245+(p->row_count?(int)p->row_count*63:188)+40;
    int max=p->height-r.bottom;
    if(p->scroll>max) p->scroll=max;
    if(p->scroll<0) p->scroll=0;
    SCROLLINFO info={sizeof(info),SIF_RANGE|SIF_PAGE|SIF_POS,0,p->height-1,(UINT)r.bottom,p->scroll,0};
    SetScrollInfo(p->hwnd,SB_VERT,&info,TRUE);
    GetClientRect(p->hwnd,&r);
    int width=r.right-64;
    if(width>720) width=720;
    int x=(r.right-width)/2,card=(width-24)/3;
    place(p,p->query,x+42,top+12,width-100,26);
    place(p,p->local,x,top+113,card,69);
    place(p,p->workspace,x+card+12,top+113,card,69);
    place(p,p->host,x+2*(card+12),top+113,width-2*(card+12),69);
    place(p,p->heading,x,top+216,width,17);
    for(size_t i=0;i<p->row_count;++i) place(p,p->rows[i],x,top+245+(int)i*63,width,62);
    place(p,p->empty,x+16,top+279,width-32,56);
    place(p,p->clear,x+width/2-70,top+351,140,28);
    InvalidateRect(p->hwnd,NULL,TRUE);
    p->layout=FALSE;
}
static void reveal(new_tab *p,HWND control)
{
    RECT r,client; GetWindowRect(control,&r);
    MapWindowPoints(NULL,p->hwnd,(POINT *)&r,2); GetClientRect(p->hwnd,&client);
    if(r.top<12) p->scroll+=r.top-12;
    else if(r.bottom>client.bottom-12) p->scroll+=r.bottom-client.bottom+12;
    layout(p);
}
static void restore(HWND page)
{
    if(hb_win_new_tab_is(page)) {
        new_tab *p=state(page);
        if(p) {
            p->opening=FALSE;
            if(p->refresh_pending) PostMessageW(page,NT_REFRESH,0,0);
            if(IsWindowVisible(page)) SetFocus(p->query);
        }
    }
}
/* Re-read the displayed object, refusing changed identities before prompting. */
static void open_choice(new_tab *p,choice *c,const hb_win_slot *slot)
{
    hb_obj *live=NULL;
    hb_vault_get(p->app->store.vault,hb_obj_id(c->host),&live);
    char *before=hb_obj_to_json(c->host),*after=live?hb_obj_to_json(live):NULL;
    BOOL same=live && !hb_obj_tombstone(live) && before && after && !strcmp(before,after);
    if(before) {SecureZeroMemory(before,strlen(before));free(before);}
    if(after) {SecureZeroMemory(after,strlen(after));free(after);}
    hb_obj_free(live);
    if(!same) {
        HWND page=p->hwnd;
        MessageBoxW(p->app->hwnd,L"This host changed or was removed. Review the refreshed results.",
            L"New tab",MB_OK|MB_ICONINFORMATION);
        if(hb_win_new_tab_is(page) && state(page)==p) {p->opening=FALSE;refresh(p);}
        return;
    }
    /* This call can synchronously destroy the page. Do not access p afterwards. */
    hb_win_host_open_at(p->app,hb_obj_id(c->host),slot);
}
static void dispatch(new_tab *p,HWND control)
{
    hb_win_slot slot;
    if(!ready(p) || !hb_win_workspace_slot_for(p->app->workspace,p->hwnd,&slot)) return;
    HWND page=p->hwnd;
    if(control==p->clear) {SetWindowTextW(p->query,L"");SetFocus(p->query);return;}
    if(control==p->local) {hb_win_local_open_at(p->app,&slot);return;}
    if(control==p->workspace) {hb_win_workspace_new_at(p->app->workspace,&slot);return;}
    if(control==p->host) {hb_win_host_form_at(p->app,NULL,&slot);return;}
    if(control==p->query) {
        wchar_t text[512]; query(p,text);
        /* Empty Enter uses the first currently legal recent, including Local.
         * Re-read dependencies before choosing, so a deleted first row cannot
         * block the next legal host or become a fabricated raw target. */
        if(!*text) {
            refresh(p);
            if(!p->row_count) return;
            p->opening=TRUE;
            open_choice(p,&p->choices[p->indices[0]],&slot);restore(page);
            return;
        }
        const wchar_t *target=text;
        BOOL prefix=!_wcsnicmp(target,L"ssh",3) && iswspace(target[3]);
        if(prefix) {
            hb_obj *valid=hb_win_quick_target(text);
            if(!valid) return;
            hb_obj_free(valid);
            target+=3;while(iswspace(*target)) ++target;
        }
        for(size_t i=0;i<p->count;++i) if(*target && !_wcsicmp(target,p->choices[i].title)) {
            if(p->choices[i].available) {p->opening=TRUE;open_choice(p,&p->choices[i],&slot);restore(page);}
            return;
        }
        if(*text && (prefix || wcschr(text,L'@') || wcschr(text,L':') || !p->row_count)) {
            hb_obj *draft=hb_win_quick_target(text);
            if(draft) hb_win_host_form_at(p->app,draft,&slot);
            return;
        }
        if(p->row_count) control=p->rows[0];
    }
    for(size_t i=0;i<p->row_count;++i) if(p->rows[i]==control) {
        if(p->raw) {
            wchar_t text[512]; query(p,text);
            hb_obj *draft=hb_win_quick_target(text);
            if(draft) hb_win_host_form_at(p->app,draft,&slot);
        } else {
            p->opening=TRUE;
            open_choice(p,&p->choices[p->indices[i]],&slot); restore(page);
        }
        return;
    }
}
static LRESULT CALLBACK control_proc(HWND h,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR data)
{
    new_tab *p=(new_tab *)data;
    if(msg==WM_IME_STARTCOMPOSITION && h==p->query) p->composing=TRUE;
    if(msg==WM_IME_ENDCOMPOSITION && h==p->query) {
        p->composing=FALSE;
        InvalidateRect(h,NULL,FALSE);
        if(p->refresh_pending) PostMessageW(p->hwnd,NT_REFRESH,0,0);
    }
    if(msg==WM_SETFOCUS) {reveal(p,h);InvalidateRect(h,NULL,FALSE);}
    if(msg==WM_KILLFOCUS && h==p->query) InvalidateRect(p->hwnd,NULL,FALSE);
    if(msg==WM_KILLFOCUS || msg==WM_CANCELMODE || msg==WM_NCDESTROY ||
       (msg==WM_SHOWWINDOW && !wp) || (msg==WM_ENABLE && !wp)) {
        if(p->space==h) cancel(p);
    }
    if(h!=p->query) {
        if(msg==WM_MOUSEMOVE) {
            if(p->hover!=h) {HWND old=p->hover;p->hover=h;if(old) InvalidateRect(old,NULL,FALSE);InvalidateRect(h,NULL,FALSE);}
            TRACKMOUSEEVENT track={sizeof(track),TME_LEAVE,h,0}; TrackMouseEvent(&track);
        }
        if(msg==WM_MOUSELEAVE && p->hover==h) {p->hover=NULL;InvalidateRect(h,NULL,FALSE);}
        if(msg==WM_LBUTTONDOWN) cancel(p);
        if(msg==BM_CLICK && (!ready(p) || !IsWindowVisible(h) || !IsWindowEnabled(h))) return 0;
        if(msg==WM_KEYDOWN && wp==VK_SPACE) {
            if(!(lp&(1L<<30)) && ready(p) && GetFocus()==h &&
               GetKeyState(VK_CONTROL)>=0 && GetKeyState(VK_MENU)>=0 && GetKeyState(VK_SHIFT)>=0) {
                cancel(p);p->space=h;SendMessageW(h,BM_SETSTATE,TRUE,0);
            }
            return 0;
        }
        if(msg==WM_KEYUP && wp==VK_SPACE) {
            BOOL run=p->space==h && ready(p) && GetFocus()==h && GetActiveWindow()==p->app->hwnd &&
                GetKeyState(VK_CONTROL)>=0 && GetKeyState(VK_MENU)>=0 && GetKeyState(VK_SHIFT)>=0;
            cancel(p);
            if(run) dispatch(p,h);
            return 0;
        }
        if(msg==WM_CHAR && (wp==VK_SPACE || wp==VK_RETURN)) return 0;
    }
    if(h==p->query && !p->native_cue && (msg==WM_PAINT || msg==WM_PRINTCLIENT)) {
        LRESULT result=DefSubclassProc(h,msg,wp,lp);
        if(!p->composing && !GetWindowTextLengthW(h)) {
            /* Classic Windows edits do not implement EM_SETCUEBANNER. Paint
             * only an empty-state hint; native text, caret, selection and IME
             * remain owned by the original edit procedure. */
            HDC dc=msg==WM_PRINTCLIENT?(HDC)wp:GetDC(h);
            int saved=SaveDC(dc);
            RECT r;GetClientRect(h,&r);
            r.left=LOWORD(SendMessageW(h,EM_GETMARGINS,0,0));r.top+=1;
            SelectObject(dc,p->app->ui_font);SetBkMode(dc,TRANSPARENT);
            SetTextColor(dc,p->app->theme.palette->muted);
            DrawTextW(dc,L"Find a host or enter ssh user@host",-1,&r,DT_SINGLELINE|DT_NOPREFIX|DT_END_ELLIPSIS);
            RestoreDC(dc,saved);
            if(msg!=WM_PRINTCLIENT) ReleaseDC(h,dc);
        }
        return result;
    }
    if(msg==WM_NCDESTROY) RemoveWindowSubclass(h,control_proc,id);
    return DefSubclassProc(h,msg,wp,lp);
}
static void draw_icon(HDC dc,int x,int y,int size,int kind,COLORREF color)
{
    HPEN pen=CreatePen(PS_SOLID,1,color);
    HGDIOBJ oldpen=SelectObject(dc,pen),oldbrush=SelectObject(dc,GetStockObject(NULL_BRUSH));
    if(kind==NT_HOST) {
        MoveToEx(dc,x+size/2,y+3,NULL);LineTo(dc,x+size/2,y+size-3);
        MoveToEx(dc,x+3,y+size/2,NULL);LineTo(dc,x+size-3,y+size/2);
    } else if(kind==NT_QUERY) {
        Ellipse(dc,x+2,y+2,x+size-6,y+size-6);
        MoveToEx(dc,x+size-8,y+size-8,NULL);LineTo(dc,x+size-2,y+size-2);
    } else {
        RoundRect(dc,x,y,x+size,y+size,3,3);
        if(kind==NT_WORKSPACE) {
            MoveToEx(dc,x+size/2,y,NULL);LineTo(dc,x+size/2,y+size);
        } else {
            MoveToEx(dc,x+4,y+5,NULL);LineTo(dc,x+8,y+9);LineTo(dc,x+4,y+13);
            MoveToEx(dc,x+11,y+13,NULL);LineTo(dc,x+size-3,y+13);
        }
    }
    SelectObject(dc,oldpen);SelectObject(dc,oldbrush);DeleteObject(pen);
}
static void draw_button(new_tab *p,const DRAWITEMSTRUCT *d)
{
    const hb_win_palette *theme=p->app->theme.palette;
    BOOL selected=(d->itemState&ODS_SELECTED)!=0;
    HBRUSH brush=CreateSolidBrush(selected || p->hover==d->hwndItem?theme->active:theme->card);
    HPEN pen=CreatePen(PS_SOLID,1,GetFocus()==d->hwndItem?theme->accent:theme->line);
    int saved=SaveDC(d->hDC);
    SelectObject(d->hDC,brush); SelectObject(d->hDC,pen);
    RoundRect(d->hDC,0,0,d->rcItem.right,d->rcItem.bottom,12,12);
    wchar_t text[1100]; GetWindowTextW(d->hwndItem,text,1100);
    wchar_t *detail=wcschr(text,L'\n'); if(detail) *detail++=0;
    RECT r=d->rcItem; r.left+=16;r.right-=16;
    if(detail) {
        int side=d->CtlID==NT_ROW?38:36,top=(d->rcItem.bottom-side)/2;
        HBRUSH icon=CreateSolidBrush(theme->content);
        HGDIOBJ old=SelectObject(d->hDC,icon);
        RoundRect(d->hDC,15,top,15+side,top+side,8,8);
        SelectObject(d->hDC,old);DeleteObject(icon);
        draw_icon(d->hDC,15+(side-20)/2,top+(side-20)/2,20,d->CtlID,theme->accent);
        r.left+=side+12;
        if(d->CtlID==NT_ROW) {
            int x=d->rcItem.right-22,y=d->rcItem.bottom/2;
            MoveToEx(d->hDC,x-3,y-4,NULL);LineTo(d->hDC,x+1,y);LineTo(d->hDC,x-3,y+4);
            r.right-=16;
        }
    }
    SetBkMode(d->hDC,TRANSPARENT);SelectObject(d->hDC,p->heading_font?p->heading_font:p->app->ui_font);
    SetTextColor(d->hDC,theme->text);
    if(detail) {r.top+=12;r.bottom=r.top+20;}
    DrawTextW(d->hDC,text,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
    if(detail) {
        r.top+=22;r.bottom=r.top+18;SetTextColor(d->hDC,theme->secondary);
        SelectObject(d->hDC,p->app->ui_font);
        DrawTextW(d->hDC,detail,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
    }
    if((d->itemState&ODS_FOCUS) && !(d->itemState&ODS_NOFOCUSRECT)) {
        r=d->rcItem;InflateRect(&r,-4,-4);DrawFocusRect(d->hDC,&r);
    }
    RestoreDC(d->hDC,saved);DeleteObject(pen);DeleteObject(brush);
}
static LRESULT CALLBACK page_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    new_tab *p=state(hwnd);
    if(msg==WM_NCCREATE) {
        p=((CREATESTRUCTW *)lp)->lpCreateParams;p->hwnd=hwnd;
        if(p->attached) *p->attached=TRUE;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)p);
    }
    if(!p) return DefWindowProcW(hwnd,msg,wp,lp);
    if(msg==WM_DRAWITEM) {draw_button(p,(const DRAWITEMSTRUCT *)lp);return TRUE;}
    LRESULT result;
    if(hb_win_theme_message(p->app,hwnd,msg,wp,lp,&result)) return result;
    switch(msg) {
    case WM_CREATE: {
        LOGFONTW font;
        if(GetObjectW(p->app->ui_font,sizeof(font),&font)) {
            font.lfWeight=FW_SEMIBOLD;p->heading_font=CreateFontIndirectW(&font);
        }
        p->query=control(p,L"EDIT",L"",WS_TABSTOP|ES_AUTOHSCROLL,NT_QUERY);
        SendMessageW(p->query,EM_SETLIMITTEXT,511,0);
        p->native_cue=(BOOL)SendMessageW(p->query,EM_SETCUEBANNER,TRUE,(LPARAM)L"Find a host or enter ssh user@host");
        wcscpy_s(p->shell_name,256,L"default shell");
        wchar_t shell[32768],label[400]=L"Local terminal\nOpen the default shell";
        if(hb_win_pty_shell(shell,32768)) {
            const wchar_t *base=wcsrchr(shell,L'\\');base=base?base+1:shell;
            wcsncpy_s(p->shell_name,256,base,_TRUNCATE);
            swprintf_s(label,400,L"Local terminal\nOpen %ls",p->shell_name);
        }
        p->local=button(p,label,NT_LOCAL);
        p->workspace=button(p,L"Workspace\nConnect two hosts",NT_WORKSPACE);
        p->host=button(p,L"New host\nSave an SSH connection",NT_HOST);
        p->heading=control(p,L"STATIC",L"Recent connections",0,NT_HEADING);
        if(p->heading_font) SendMessageW(p->heading,WM_SETFONT,(WPARAM)p->heading_font,TRUE);
        p->empty=control(p,L"STATIC",L"No matching hosts\nTry an address, username or group",SS_CENTER,NT_EMPTY);
        p->clear=button(p,L"Clear search",NT_CLEAR);
        refresh(p);return 0;
    }
    case WM_SIZE: layout(p);return 0;
    case WM_SETFOCUS: refresh(p);SetFocus(p->query);return 0;
    case WM_SHOWWINDOW:
        if(!wp) cancel(p);
        else PostMessageW(hwnd,NT_REFRESH,0,0);
        break;
    case WM_CANCELMODE: cancel(p);return 0;
    case NT_REFRESH: refresh(p);return 0;
    case WM_COMMAND:
        if((HWND)lp==p->query && HIWORD(wp)==EN_CHANGE) filter(p);
        else if(HIWORD(wp)==BN_CLICKED) dispatch(p,(HWND)lp);
        return 0;
    case WM_VSCROLL: {
        RECT r;GetClientRect(hwnd,&r);
        switch(LOWORD(wp)) {
        case SB_LINEUP:p->scroll-=40;break;
        case SB_LINEDOWN:p->scroll+=40;break;
        case SB_PAGEUP:p->scroll-=r.bottom;break;
        case SB_PAGEDOWN:p->scroll+=r.bottom;break;
        case SB_TOP:p->scroll=0;break;
        case SB_BOTTOM:p->scroll=p->height;break;
        case SB_THUMBTRACK: {
            SCROLLINFO info={sizeof(info),SIF_TRACKPOS,0,0,0,0,0};GetScrollInfo(hwnd,SB_VERT,&info);
            p->scroll=info.nTrackPos;break;
        }
        }
        layout(p);return 0;
    }
    case WM_MOUSEWHEEL:p->scroll-=GET_WHEEL_DELTA_WPARAM(wp)*63/WHEEL_DELTA;layout(p);return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps;BeginPaint(hwnd,&ps);
        RECT r;GetClientRect(hwnd,&r);
        int width=r.right-64;if(width>720) width=720;
        int x=(r.right-width)/2,y=40-p->scroll;
        HPEN pen=CreatePen(PS_SOLID,GetFocus()==p->query?2:1,
            GetFocus()==p->query?p->app->theme.palette->accent:p->app->theme.palette->line);
        HGDIOBJ oldpen=SelectObject(ps.hdc,pen),oldbrush=SelectObject(ps.hdc,p->app->theme.card);
        RoundRect(ps.hdc,x,y,x+width,y+50,13,13);
        draw_icon(ps.hdc,x+14,y+15,20,NT_QUERY,p->app->theme.palette->muted);
        RECT esc={x+width-46,y+15,x+width-12,y+35};
        SelectObject(ps.hdc,p->app->ui_font);SetBkMode(ps.hdc,TRANSPARENT);
        SetTextColor(ps.hdc,p->app->theme.palette->secondary);
        DrawTextW(ps.hdc,L"Esc",-1,&esc,DT_SINGLELINE|DT_CENTER|DT_VCENTER);
        SelectObject(ps.hdc,oldpen);SelectObject(ps.hdc,oldbrush);DeleteObject(pen);
        if(!p->row_count) {
            pen=CreatePen(PS_DOT,1,p->app->theme.palette->line);
            oldpen=SelectObject(ps.hdc,pen);oldbrush=SelectObject(ps.hdc,GetStockObject(NULL_BRUSH));
            RoundRect(ps.hdc,x,y+245,x+width,y+433,13,13);
            SelectObject(ps.hdc,oldpen);SelectObject(ps.hdc,oldbrush);DeleteObject(pen);
        }
        RECT title={x,y+84,x+width,y+101};
        SelectObject(ps.hdc,p->heading_font?p->heading_font:p->app->ui_font);SetTextColor(ps.hdc,p->app->theme.palette->text);
        SetBkMode(ps.hdc,TRANSPARENT);DrawTextW(ps.hdc,L"Quick start",-1,&title,DT_SINGLELINE|DT_NOPREFIX);
        EndPaint(hwnd,&ps);return 0;
    }
    case WM_CLOSE:DestroyWindow(hwnd);return 0;
    case WM_DESTROY:hb_win_workspace_remove(p->app->workspace,hwnd);return 0;
    case WM_NCDESTROY:
        /* Children have already gone; their subclasses still needed p. */
        free(p->rows);free(p->indices);choices_free(p);
        if(p->heading_font) DeleteObject(p->heading_font);
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,0);free(p);return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
void hb_win_new_tab_open(hb_win_app *app)
{
    if(!IsWindowEnabled(app->hwnd)) return;
    WNDCLASSW wc={0};wc.lpfnWndProc=page_proc;wc.hInstance=GetModuleHandleW(NULL);
    wc.hCursor=LoadCursorW(NULL,IDC_ARROW);wc.lpszClassName=L"HarborNewTab";
    if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return;
    new_tab *p=calloc(1,sizeof(*p));if(!p) return;p->app=app;
    BOOL attached=FALSE;p->attached=&attached;
    HWND h=CreateWindowExW(WS_EX_CONTROLPARENT,wc.lpszClassName,L"New Tab",WS_CHILD|WS_CLIPCHILDREN,
        0,0,1,1,app->workspace,NULL,wc.hInstance,p);
    if(!h) {if(!attached) free(p);return;}
    p->attached=NULL;
    if(!hb_win_workspace_add(app->workspace,h)) {DestroyWindow(h);return;}
    SendMessageW(app->hwnd,WM_COMMAND,101,0);
    SetFocus(p->query);
}
static BOOL CALLBACK refresh_child(HWND h,LPARAM data)
{
    (void)data;
    if(hb_win_new_tab_is(h)) PostMessageW(h,NT_REFRESH,0,0);
    return TRUE;
}
void hb_win_new_tabs_refresh(hb_win_app *app)
{
    if(app->workspace) EnumChildWindows(app->workspace,refresh_child,0);
}
BOOL hb_win_new_tab_key(hb_win_app *app,MSG *msg)
{
    if(msg->message!=WM_KEYDOWN || GetAncestor(msg->hwnd,GA_ROOT)!=app->hwnd ||
       !IsWindowEnabled(app->hwnd)) return FALSE;
    BOOL ctrl=GetKeyState(VK_CONTROL)<0,alt=GetKeyState(VK_MENU)<0,shift=GetKeyState(VK_SHIFT)<0;
    if(ctrl && !alt && !shift && msg->wParam=='T') {
        if(!(msg->lParam&(1L<<30))) {app->command_release_key='T';hb_win_new_tab_open(app);}
        return TRUE;
    }
    HWND page=hb_win_workspace_active(app->workspace);
    if(!hb_win_new_tab_is(page) || !IsWindowVisible(page) || !IsChild(page,msg->hwnd)) return FALSE;
    new_tab *p=state(page);
    if(p->composing || msg->wParam==VK_PROCESSKEY || ctrl || alt) return FALSE;
    if(msg->wParam==VK_ESCAPE) {
        cancel(p);SetWindowTextW(p->query,L"");SetFocus(p->query);return TRUE;
    }
    if(msg->wParam==VK_RETURN && !shift) {
        app->command_release_key=VK_RETURN;
        if(!(msg->lParam&(1L<<30))) dispatch(p,msg->hwnd);
        return TRUE;
    }
    if(msg->wParam==VK_TAB) {
        HWND next=GetNextDlgTabItem(page,msg->hwnd,shift);
        if(next) SetFocus(next);
        return TRUE;
    }
    if(msg->wParam==VK_DOWN || msg->wParam==VK_UP) {
        if(msg->hwnd==p->query && p->row_count) {
            SetFocus(p->rows[msg->wParam==VK_DOWN?0:p->row_count-1]);return TRUE;
        }
        for(size_t i=0;i<p->row_count;++i) if(msg->hwnd==p->rows[i]) {
            size_t next=(i+p->row_count+(msg->wParam==VK_DOWN?1:p->row_count-1))%p->row_count;
            SetFocus(p->rows[next]);return TRUE;
        }
    }
    return FALSE;
}
