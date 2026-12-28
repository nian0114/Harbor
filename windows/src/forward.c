#include "net.h"
#include "hb_win.h"
#include "hb_win_form.h"
#include "hb_win_bundle_file.h"
#include <commdlg.h>
#include <commctrl.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

enum { F_LIST=920, F_NEW, F_EDIT, F_START, F_STOP, F_DELETE, F_SEARCH, F_DETAIL };
enum { F_MENU=928, F_UNDO_BAR, F_START_ALL, F_STOP_ALL, F_EXPORT, F_UNDO };
enum { R_TOGGLE=970, R_EDIT, R_DELETE };
typedef struct forward_page forward_page;
enum { E_KIND=940, E_VIA, E_BIND, E_PORT, E_DEST, E_DPORT, E_AUTO, E_ERROR };
typedef struct forward_run {
    struct forward_run *next;
    char id[37], via[37];
    forward_page *page;
    HWND actions;
    int row;
    char *displayed, *pressed[3];
    hb_session *session;
    hb_obj *source;
    BOOL pending, stopping, failed, retrying;
    unsigned backoff;
    ULONGLONG retry_at;
    int port;
    uint64_t up, down;
    uint32_t active;
    wchar_t status[64], message[1024], action_titles[3][1200];
} forward_run;
struct forward_page {
    hb_win_app *app;
    HWND hwnd, list, search, detail, undo_bar;
    hb_obj *deleted;
    ULONGLONG undo_until;
    forward_run *runs;
    BOOL busy, destroying, refreshing, placing, *attached;
    HIMAGELIST row_height;
    HWND tips;
    ULONGLONG refresh_at;
};
typedef struct {
    forward_page *page;
    hb_obj *original;
    hb_obj **hosts;
    size_t nhosts;
    HWND hwnd;
    BOOL *attached;
} forward_form;

static const char *kinds[] = {"local", "remote", "dynamic"};
static void refresh(forward_page *p);
static void form_open(forward_page *p, forward_run *run);
static void undo_update(forward_page *p);
static BOOL same_config(const hb_obj *a, const hb_obj *b);
static void rows_layout(forward_page *p);
static LRESULT CALLBACK rows_proc(HWND,UINT,WPARAM,LPARAM,UINT_PTR,DWORD_PTR);

static void wide(const char *text, wchar_t *out, size_t cap)
{
    out[0] = 0;
    if (text) MultiByteToWideChar(CP_UTF8, 0, text, -1, out, (int)cap);
}
static char *field(HWND parent, int id)
{
    wchar_t value[1024];
    GetDlgItemTextW(parent, id, value, 1024);
    int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value, -1, NULL, 0, NULL, NULL);
    char *text = size ? malloc((size_t)size) : NULL;
    if (text) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value, -1, text, size, NULL, NULL);
    return text;
}
static HWND control(HWND parent, HFONT font, const wchar_t *cls, const wchar_t *label,
                    DWORD style, int id, int x, int y, int w, int h)
{
    HWND c = CreateWindowExW(0, cls, label, WS_CHILD | WS_VISIBLE | style,
        x,y,w,h,parent,(HMENU)(INT_PTR)id,GetModuleHandleW(NULL),NULL);
    SendMessageW(c, WM_SETFONT, (WPARAM)font, TRUE);
    return c;
}
static forward_run *find_run(forward_page *p, const char *id, BOOL create)
{
    if (!id || strlen(id) != 36) return NULL;
    for (forward_run *r=p->runs; r; r=r->next) if (!strcmp(r->id,id)) return r;
    if (!create) return NULL;
    forward_run *r=calloc(1,sizeof(*r));
    if (r) {r->page=p; r->row=-1; strcpy_s(r->id,sizeof(r->id),id); wcscpy_s(r->status,64,L"Stopped"); r->next=p->runs; p->runs=r;}
    return r;
}
static forward_run *selected(forward_page *p)
{
    int row=ListView_GetNextItem(p->list,-1,LVNI_SELECTED);
    LVITEMW item={0}; item.mask=LVIF_PARAM; item.iItem=row;
    return row>=0 && ListView_GetItem(p->list,&item) ? (forward_run *)item.lParam : NULL;
}
static hb_obj *load_rule(forward_page *p, const char *id)
{
    hb_obj *o=NULL;
    if (hb_vault_get(p->app->store.vault,id,&o)!=HB_OK || !o ||
        hb_obj_tombstone(o) || strcmp(hb_obj_type(o),"forward")) {hb_obj_free(o); return NULL;}
    return o;
}
static BOOL enabled(forward_page *p, forward_run *r, BOOL on)
{
    hb_obj *o=load_rule(p,r->id);
    if (!o) return !on; /* deleted rules can always stop */
    hb_obj_set_bool(o,"enabled",on);
    hb_err err=hb_vault_put(p->app->store.vault,o); hb_obj_free(o);
    if (err!=HB_OK) {
        wcscpy_s(r->message,1024,L"Could not save the rule's enabled state. Check the Vault and retry.");
        return FALSE;
    }
    return TRUE;
}
static BOOL parse_rule(const hb_obj *o, hb_pf_rule *rule)
{
    const char *kind=hb_obj_get_str(o,"kind");
    int k; for(k=0;k<3;++k) if(kind && !strcmp(kind,kinds[k])) break;
    int64_t bp=hb_obj_get_int(o,"bind_port",-1), dp=hb_obj_get_int(o,"dest_port",0);
    const char *bind=hb_obj_get_str(o,"bind_addr"), *dest=hb_obj_get_str(o,"dest_addr"), *via=hb_obj_get_str(o,"via");
    unsigned char numeric[16];
    if (k==3 || bp<0 || bp>65535 || dp<0 || dp>65535 || !via || strlen(via)!=36) return FALSE;
    if (!bind || !*bind) bind="127.0.0.1";
    if (strcmp(bind,"localhost") && inet_pton(AF_INET,bind,numeric)!=1 && inet_pton(AF_INET6,bind,numeric)!=1) return FALSE;
    if (k!=HB_PF_DYNAMIC && (!dest || !*dest || !dp || strpbrk(dest," \t\r\n"))) return FALSE;
    *rule=(hb_pf_rule){(hb_pf_kind)k,bind,(int)bp,dest,(int)dp}; return TRUE;
}
static void stop_run(forward_run *r)
{
    r->pending=r->retrying=FALSE; r->retry_at=0; r->backoff=0;
    if (r->session) {r->stopping=TRUE; wcscpy_s(r->status,64,L"Stopping"); hb_session_close(r->session);}
    else {
        wcscpy_s(r->status,64,L"Stopped");
        hb_obj_free(r->source);r->source=NULL;r->port=0;r->active=0;
    }
}
static void fail_run(forward_page *p, forward_run *r, const char *message)
{
    r->failed=TRUE; r->pending=r->retrying=FALSE; r->retry_at=0;
    wcscpy_s(r->status,64,L"Failed");
    wide(message,r->message,1024);
    if (!enabled(p,r,FALSE)) wcscpy_s(r->status,64,L"Save failed");
}
static BOOL retryable(int code)
{
    switch(code) {
    case HB_SSH_ERR_RESOLVE: case HB_SSH_ERR_REFUSED:
    case HB_SSH_ERR_UNREACHABLE: case HB_SSH_ERR_TIMEOUT:
    case HB_SSH_ERR_HANDSHAKE: case HB_SSH_ERR_CHANNEL:
    case HB_SSH_ERR_DISCONNECTED:
        return TRUE;
    default: return FALSE;
    }
}
static void retry_run(forward_run *r, const char *message)
{
    /* ERROR and EXIT describe the same failed attempt. Advance only once. */
    if(r->retrying)return;
    static const unsigned delays[]={1,2,5,10,30};
    unsigned index=r->backoff<5?r->backoff++:4;
    r->retry_at=GetTickCount64()+delays[index]*1000;
    r->retrying=TRUE;r->pending=FALSE;r->port=0;r->active=0;
    wcscpy_s(r->status,64,L"Reconnecting");
    wide(message?message:"The SSH connection ended.",r->message,1024);
}
static void start_run(forward_page *p, forward_run *r)
{
    if (r->session) return;
    r->pending=FALSE;
    BOOL retry=r->retrying;
    hb_obj *o=load_rule(p,r->id); hb_pf_rule rule;
    if (!o || !parse_rule(o,&rule)) {
        hb_obj_free(o); fail_run(p,r,"The rule is missing or invalid. Edit it before starting."); return;
    }
    /* A delayed retry must never revive a stopped rule or pick up a changed
     * forwarding endpoint. Credentials are fetched fresh by the host adapter. */
    if(retry && (!hb_obj_get_bool(o,"enabled",false) || !same_config(o,r->source))) {
        hb_obj_free(o);stop_run(r);
        wcscpy_s(r->message,1024,L"The rule changed while disconnected. Review it before restarting.");
        return;
    }
    if (!retry && !enabled(p,r,TRUE)) {hb_obj_free(o); wcscpy_s(r->status,64,L"Save failed"); return;}
    hb_obj *snapshot=hb_obj_copy(o);
    if(!snapshot) {hb_obj_free(o);fail_run(p,r,"Could not retain the forwarding configuration.");return;}
    r->retrying=FALSE;r->retry_at=0;
    if(!retry)r->backoff=0;
    r->failed=r->stopping=FALSE; r->up=r->down=r->active=0; r->port=0; r->message[0]=0;
    strcpy_s(r->via,sizeof(r->via),hb_obj_get_str(o,"via"));
    wcscpy_s(r->status,64,L"Connecting");
    char *error=NULL;
    r->session=hb_win_host_forward(p->app,r->via,&rule,&error);
    hb_obj_free(r->source); r->source=snapshot;
    hb_obj_free(o);
    if (!r->session) fail_run(p,r,error ? error : "Connection was cancelled or could not be created.");
    free(error);
}
static void poll_run(forward_page *p, forward_run *r)
{
    hb_sess_event ev; int budget=128;
    while (r->session && budget-- && hb_session_next_event(r->session,&ev)) {
        if (ev.type==HB_SESS_EV_STAGE && !r->stopping) wide(ev.text,r->message,1024);
        if (ev.type==HB_SESS_EV_HOSTKEY) {
            BOOL accept=FALSE;
            if (!r->stopping) {
                wchar_t host[512],fp[512],question[2048]; wide(ev.text,host,512); wide(ev.text2,fp,512);
                swprintf_s(question,2048,ev.code
                    ? L"The saved host key changed. Verify it and update Known Hosts before reconnecting.\n\n%ls\n%ls"
                    : L"Verify this fingerprint through a trusted channel.\n\n%ls\n%ls\n\nYes: save and continue. No: continue once. Cancel: reject.",host,fp);
                int answer=MessageBoxW(p->app->hwnd,question,L"Forwarding host identity",
                    MB_ICONWARNING | (ev.code ? MB_OK : MB_YESNOCANCEL | MB_DEFBUTTON3));
                accept=!ev.code && (answer==IDYES || answer==IDNO);
                if (accept && answer==IDYES && hb_win_trust_save(p->app->store.vault,ev.extra)!=HB_OK) {
                    accept=FALSE;
                    MessageBoxW(p->app->hwnd,L"Could not save the host key. Connection rejected.",L"Port forwarding",MB_OK|MB_ICONERROR);
                }
            }
            hb_session_hostkey_reply(r->session,accept);
        }
        if (ev.type==HB_SESS_EV_PROMPT) {
            char *secret=NULL;
            if (!r->stopping) {
                wchar_t label[1024]; wide(ev.text,label,1024);
                secret=hb_win_prompt(p->app->hwnd,L"Forwarding authentication",label,TRUE);
            }
            hb_session_prompt_reply(r->session,secret); hb_secret_free(secret);
        }
        if (ev.type==HB_SESS_EV_FORWARD && ev.pf && !r->stopping) {
            if (ev.pf->kind==HB_PF_EV_LISTENING) {
                r->backoff=0; r->port=ev.pf->bound_port; wcscpy_s(r->status,64,L"Listening"); r->message[0]=0;
            }
            if (ev.pf->message) wide(ev.pf->message,r->message,1024);
            r->up=ev.pf->bytes_up; r->down=ev.pf->bytes_down; r->active=ev.pf->active;
        }
        if (ev.type==HB_SESS_EV_ERROR && !r->stopping && !r->failed) {
            if(retryable(ev.code))retry_run(r,ev.text);
            else fail_run(p,r,ev.text ? ev.text : "The SSH connection failed.");
        }
        BOOL exited=ev.type==HB_SESS_EV_EXIT;
        hb_sess_event_clear(&ev);
        if (exited) {
            if (!r->stopping && !r->failed) retry_run(r,"The forwarding connection ended.");
            if (r->stopping) wcscpy_s(r->status,64,L"Stopped");
            hb_session_free(r->session); r->session=NULL;
            if(!r->retrying){hb_obj_free(r->source);r->source=NULL;}
            r->stopping=FALSE; r->active=0;
        }
    }
}
static void details(forward_page *p)
{
    forward_run *r=selected(p); wchar_t text[1300]=L"Select a rule to edit, start or stop it.";
    if (r) {
        wchar_t retry[80]=L"";
        ULONGLONG now=GetTickCount64();
        if(r->retrying)swprintf_s(retry,80,L"  |  Retry in %llu s",
            (unsigned long long)(r->retry_at>now?(r->retry_at-now+999)/1000:0));
        swprintf_s(text,1300,L"%ls%ls  |  Sent %llu bytes, received %llu bytes, %u active connections\r\n%ls",
            r->status,retry,(unsigned long long)r->up,(unsigned long long)r->down,r->active,r->message);
    }
    SetWindowTextW(p->detail,text);
    EnableWindow(GetDlgItem(p->hwnd,F_EDIT),r && !r->session && !r->pending && !r->retrying);
    EnableWindow(GetDlgItem(p->hwnd,F_START),r && !r->session && !r->pending && !r->retrying);
    EnableWindow(GetDlgItem(p->hwnd,F_STOP),r && (r->session || r->pending || r->retrying));
    EnableWindow(GetDlgItem(p->hwnd,F_DELETE),r!=NULL);
}
static void endpoint(wchar_t *out, size_t cap, const char *addr, int port)
{
    wchar_t host[512]; wide(addr ? addr : "127.0.0.1",host,512);
    swprintf_s(out,cap,strchr(addr ? addr : "",':') ? L"[%ls]:%d" : L"%ls:%d",host,port);
}
static void refresh(forward_page *p)
{
    forward_run *keep=selected(p);
    wchar_t query[512]; GetWindowTextW(p->search,query,512); CharLowerBuffW(query,(DWORD)wcslen(query));
    hb_obj **rules=NULL; size_t count=0;
    if (hb_vault_list(p->app->store.vault,"forward",&rules,&count)!=HB_OK) {
        SetWindowTextW(p->detail,L"Could not read forwarding rules from the Vault."); return;
    }
    p->refreshing=TRUE;
    SendMessageW(p->list,WM_SETREDRAW,FALSE,0);
    for(forward_run *r=p->runs;r;r=r->next)r->row=-1;
    int row=0;
    for (size_t i=0;i<count;++i) {
        hb_obj *o=rules[i]; if(hb_obj_tombstone(o)) continue;
        forward_run *r=find_run(p,hb_obj_id(o),TRUE); if(!r) continue;
        wchar_t cells[6][1024]={{0}}, all[4096]; hb_obj *host=NULL;
        wide(hb_obj_get_str(o,"kind"),cells[0],1024);
        endpoint(cells[1],1024,hb_obj_get_str(o,"bind_addr"),r->port && r->session ? r->port : (int)hb_obj_get_int(o,"bind_port",0));
        if (!wcscmp(cells[0],L"dynamic")) wcscpy_s(cells[2],1024,L"SOCKS5");
        else endpoint(cells[2],1024,hb_obj_get_str(o,"dest_addr"),(int)hb_obj_get_int(o,"dest_port",0));
        const char *via=hb_obj_get_str(o,"via");
        if (via && hb_vault_get(p->app->store.vault,via,&host)==HB_OK && host && !hb_obj_tombstone(host))
            wide(hb_obj_get_str(host,"name"),cells[3],1024);
        else wcscpy_s(cells[3],1024,L"[Missing SSH host]");
        hb_obj_free(host);
        swprintf_s(cells[4],1024,L"%llu / %llu KB",(unsigned long long)(r->up/1024),(unsigned long long)(r->down/1024));
        wcscpy_s(cells[5],1024,r->pending ? L"Queued" : r->status);
        swprintf_s(all,4096,L"%ls %ls %ls %ls",cells[0],cells[1],cells[2],cells[3]);
        CharLowerBuffW(all,(DWORD)wcslen(all));
        if (*query && !wcsstr(all,query)) continue;
        /* Update in place. Rebuilding every second loses native focus,
         * hover/press state and scroll position while traffic changes. */
        LVITEMW item={0};item.mask=LVIF_PARAM;item.iItem=row;
        BOOL same=ListView_GetItem(p->list,&item) && (forward_run *)item.lParam==r;
        if(!same) {
            LVFINDINFOW find={0};find.flags=LVFI_PARAM;find.lParam=(LPARAM)r;
            int old=ListView_FindItem(p->list,-1,&find);
            if(old>=0)ListView_DeleteItem(p->list,old);
            item.mask=LVIF_TEXT|LVIF_PARAM;item.pszText=cells[0];item.lParam=(LPARAM)r;
            if(ListView_InsertItem(p->list,&item)<0)continue;
        }
        for(int col=0;col<6;++col) {
            wchar_t old[1024];ListView_GetItemText(p->list,row,col,old,1024);
            if(wcscmp(old,cells[col]))ListView_SetItemText(p->list,row,col,cells[col]);
        }
        if(r==keep)ListView_SetItemState(p->list,row,LVIS_SELECTED|LVIS_FOCUSED,LVIS_SELECTED|LVIS_FOCUSED);
        r->row=row++;
        free(r->displayed);r->displayed=hb_obj_to_json(o);
    }
    hb_obj_list_free(rules,count);
    while(ListView_GetItemCount(p->list)>row)ListView_DeleteItem(p->list,row);
    SendMessageW(p->list,WM_SETREDRAW,TRUE,0);
    p->refreshing=FALSE;rows_layout(p);
    InvalidateRect(p->list,NULL,TRUE);details(p);
}
static BOOL same_config(const hb_obj *a, const hb_obj *b)
{
    if (!a || !b) return FALSE;
    const char *names[]={"kind","via","bind_addr","dest_addr"};
    for (size_t i=0;i<4;++i) {
        const char *x=hb_obj_get_str(a,names[i]), *y=hb_obj_get_str(b,names[i]);
        if (strcmp(x?x:"",y?y:"")) return FALSE;
    }
    return hb_obj_get_int(a,"bind_port",-1)==hb_obj_get_int(b,"bind_port",-1) &&
           hb_obj_get_int(a,"dest_port",0)==hb_obj_get_int(b,"dest_port",0);
}
static void reconcile(forward_page *p)
{
    for (forward_run *r=p->runs;r;r=r->next) {
        if ((!r->session && !r->retrying) || r->stopping) continue;
        hb_obj *o=load_rule(p,r->id), *host=NULL;
        BOOL valid=o && same_config(o,r->source) && hb_obj_get_bool(o,"enabled",false) &&
            hb_vault_get(p->app->store.vault,r->via,&host)==HB_OK && host && !hb_obj_tombstone(host);
        hb_obj_free(o); hb_obj_free(host);
        if (!valid) {
            enabled(p,r,FALSE); stop_run(r);
            wcscpy_s(r->message,1024,L"The rule or SSH host changed or was removed. Review it before restarting.");
        }
    }
}

static void undo_update(forward_page *p)
{
    BOOL available=p->deleted && GetTickCount64()<p->undo_until;
    if (!available && p->deleted) {
        hb_obj_free(p->deleted); p->deleted=NULL;
    }
    if (!available && IsChild(p->undo_bar,GetFocus())) SetFocus(p->app->quick_connect);
    ShowWindow(p->undo_bar,available?SW_SHOW:SW_HIDE);
}
static void undo_delete(forward_page *p)
{
    undo_update(p);
    if (!p->deleted) return;
    const char *id=hb_obj_id(p->deleted);
    hb_obj *live=NULL;
    hb_err err=hb_vault_get(p->app->store.vault,id,&live);
    BOOL restore=err==HB_OK && live && !strcmp(hb_obj_type(live),"forward") && hb_obj_tombstone(live);
    /* Never overwrite a concurrent restore/edit, nor restart a different
     * endpoint after another client modifies the deleted rule. */
    if (restore && !same_config(live,p->deleted)) err=HB_ERR_INVALID;
    if (err==HB_OK && restore) err=hb_vault_undelete(p->app->store.vault,id);
    if (err!=HB_OK) {
        hb_obj_free(live);
        MessageBoxW(p->app->hwnd,L"Could not restore the rule, or its configuration changed. Retry while Undo remains available.",
            L"Undo forwarding deletion",MB_OK|MB_ICONERROR);
        return;
    }
    if (restore && hb_obj_get_bool(live,"enabled",false)) {
        forward_run *r=find_run(p,id,TRUE);
        if (r) r->pending=TRUE;
    }
    hb_obj_free(live); hb_obj_free(p->deleted); p->deleted=NULL;
    undo_update(p); refresh(p);
}
static LRESULT CALLBACK undo_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    forward_page *p=(forward_page *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if (msg==WM_NCCREATE) {
        p=((CREATESTRUCTW *)lp)->lpCreateParams;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)p);
    }
    if (!p) return DefWindowProcW(hwnd,msg,wp,lp);
    LRESULT themed;
    if(hb_win_theme_message(p->app,hwnd,msg,wp,lp,&themed))return themed;
    if(msg==WM_COMMAND && LOWORD(wp)==F_UNDO) {
        SendMessageW(p->hwnd,WM_COMMAND,F_UNDO,0);return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static void delete_rule(forward_page *p, forward_run *r)
{
    if (!r) return;
    HWND focus=GetFocus();
    p->busy=TRUE;
    hb_obj *deleted=load_rule(p,r->id);
    if (deleted && MessageBoxW(p->app->hwnd,
        L"Delete this rule and stop its tunnel? You can undo within 9 seconds.",
        L"Delete forwarding rule",MB_YESNO|MB_ICONWARNING|MB_DEFBUTTON2)==IDYES) {
        /* Check again after the modal confirmation. */
        hb_obj *live=load_rule(p,r->id);
        char *before=hb_obj_to_json(deleted), *after=live?hb_obj_to_json(live):NULL;
        BOOL unchanged=before && after && !strcmp(before,after);
        free(before);free(after);hb_obj_free(live);
        if (unchanged && hb_vault_delete(p->app->store.vault,r->id)==HB_OK) {
            stop_run(r);
            hb_obj_free(p->deleted);p->deleted=deleted;deleted=NULL;
            p->undo_until=GetTickCount64()+9000;undo_update(p);
        } else MessageBoxW(p->app->hwnd,L"Could not delete the rule, or it changed during confirmation. Its tunnel was retained.",
            L"Port forwarding",MB_OK|MB_ICONERROR);
    }
    hb_obj_free(deleted);p->busy=FALSE;refresh(p);
    if(IsWindowEnabled(p->app->hwnd) && IsWindowVisible(p->hwnd))
        SetFocus(IsWindow(focus) && IsWindowVisible(focus) && IsWindowEnabled(focus)?focus:p->list);
}
static void all_rules(forward_page *p, BOOL start)
{
    hb_obj **rules=NULL;size_t count=0;int failures=0;
    if(hb_vault_list(p->app->store.vault,"forward",&rules,&count)!=HB_OK) {
        MessageBoxW(p->app->hwnd,L"Could not read forwarding rules.",L"Port forwarding",MB_OK|MB_ICONERROR);return;
    }
    for(size_t i=0;i<count;++i) {
        if(hb_obj_tombstone(rules[i]))continue;
        forward_run *r=find_run(p,hb_obj_id(rules[i]),TRUE);
        if(!r) {++failures;continue;}
        if(start) {if(!r->session || r->stopping)r->pending=TRUE;}
        else if(enabled(p,r,FALSE))stop_run(r);
        else ++failures;
    }
    hb_obj_list_free(rules,count);refresh(p);
    if(failures)MessageBoxW(p->app->hwnd,L"Some rules could not be updated. Their current state was retained; check the Vault and retry.",
        L"Port forwarding",MB_OK|MB_ICONERROR);
}
static void export_rules(forward_page *p)
{
    wchar_t path[32768]=L"harbor-forwards.json";
    OPENFILENAMEW dialog={0};dialog.lStructSize=sizeof(dialog);dialog.hwndOwner=p->app->hwnd;
    dialog.lpstrFilter=L"JSON files\0*.json\0\0";dialog.lpstrFile=path;dialog.nMaxFile=32768;
    dialog.lpstrDefExt=L"json";dialog.Flags=OFN_OVERWRITEPROMPT|OFN_PATHMUSTEXIST|OFN_NOCHANGEDIR;
    p->busy=TRUE;
    if(GetSaveFileNameW(&dialog)) {
        char *json=NULL;
        hb_err err=hb_vault_export_json(p->app->store.vault,"forward",&json);
        if(err==HB_OK && json) err=hb_win_bundle_write(path,json);
        else if(err==HB_OK) err=HB_ERR_IO;
        free(json);
        MessageBoxW(p->app->hwnd,err==HB_OK?L"Forwarding rules exported.":L"Could not export the rules. Existing files were preserved.",
            L"Export forwarding rules",MB_OK|(err==HB_OK?MB_ICONINFORMATION:MB_ICONERROR));
    }
    p->busy=FALSE;
}
static void actions_menu(forward_page *p)
{
    HMENU menu=CreatePopupMenu();if(!menu)return;
    AppendMenuW(menu,MF_STRING,F_START_ALL,L"&Start all");
    AppendMenuW(menu,MF_STRING,F_STOP_ALL,L"S&top all");
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,MF_STRING,F_EXPORT,L"&Export JSON...");
    RECT r;GetWindowRect(GetDlgItem(p->hwnd,F_MENU),&r);
    p->busy=TRUE;
    UINT action=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,r.left,r.bottom,0,p->hwnd,NULL);
    p->busy=FALSE;DestroyMenu(menu);
    if(action)SendMessageW(p->hwnd,WM_COMMAND,action,0);
}

static void rule_action(forward_page *p, forward_run *r, UINT action)
{
    if(!r)return;
    if(action==F_EDIT)form_open(p,r);
    if(action==F_START && (!r->session || r->stopping)) {r->pending=TRUE;refresh(p);}
    if(action==F_STOP) {if(enabled(p,r,FALSE))stop_run(r);refresh(p);}
    if(action==F_DELETE)delete_rule(p,r);
}
static BOOL wants_run(forward_run *r)
{
    return r->pending || r->retrying || (r->session && !r->stopping && !r->failed);
}
static void paint_row_button(forward_run *r, NMCUSTOMDRAW *draw, int index);
static LRESULT CALLBACK row_button_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR index,DWORD_PTR data)
{
    forward_run *r=(forward_run *)data;
    /* Paint only the face; keep the native BUTTON procedure for checkbox
     * state, accessibility, capture and Space/Enter activation. This also
     * works with the system's older common-controls version. */
    if(msg==WM_ERASEBKGND)return 1;
    if(msg==WM_PAINT || msg==WM_PRINTCLIENT) {
        PAINTSTRUCT ps;NMCUSTOMDRAW draw={0};draw.hdr.hwndFrom=hwnd;
        draw.hdc=msg==WM_PAINT?BeginPaint(hwnd,&ps):(HDC)wp;
        GetClientRect(hwnd,&draw.rc);
        if(GetFocus()==hwnd)draw.uItemState|=CDIS_FOCUS;
        paint_row_button(r,&draw,(int)index);
        if(msg==WM_PAINT)EndPaint(hwnd,&ps);
        return 0;
    }
    if(msg==WM_LBUTTONDOWN || msg==WM_LBUTTONDBLCLK || msg==BM_CLICK ||
        (msg==WM_KEYDOWN && wp==VK_SPACE && !(lp&(1L<<30)))) {
        free(r->pressed[index]);r->pressed[index]=r->displayed?_strdup(r->displayed):NULL;
        if(r->row>=0)ListView_SetItemState(r->page->list,r->row,LVIS_SELECTED|LVIS_FOCUSED,LVIS_SELECTED|LVIS_FOCUSED);
    }
    if(msg==WM_SETFOCUS && r->row>=0)
        ListView_SetItemState(r->page->list,r->row,LVIS_SELECTED|LVIS_FOCUSED,LVIS_SELECTED|LVIS_FOCUSED);
    LRESULT result=DefSubclassProc(hwnd,msg,wp,lp);
    if(msg==BM_SETCHECK || msg==BM_SETSTATE || msg==WM_ENABLE || msg==WM_SETFOCUS || msg==WM_KILLFOCUS)
        InvalidateRect(hwnd,NULL,FALSE);
    if(msg==WM_LBUTTONUP || (msg==WM_KEYUP && wp==VK_SPACE)) {
        free(r->pressed[index]);r->pressed[index]=NULL;
    }
    return result;
}
static void paint_row_button(forward_run *r, NMCUSTOMDRAW *draw, int index)
{
    const hb_win_palette *colors=r->page->app->theme.palette;
    HDC dc=draw->hdc;int saved=SaveDC(dc);
    RECT box=draw->rc;BOOL enabled=IsWindowEnabled(draw->hdr.hwndFrom);
    SetDCBrushColor(dc,colors->card);FillRect(dc,&box,(HBRUSH)GetStockObject(DC_BRUSH));
    SelectObject(dc,GetStockObject(DC_BRUSH));SelectObject(dc,GetStockObject(DC_PEN));
    COLORREF ink=enabled?colors->text:colors->muted;
    SetDCPenColor(dc,ink);SetDCBrushColor(dc,colors->card);
    int x=(box.right+box.left)/2,y=(box.bottom+box.top)/2;
    if(index==0) {
        BOOL on=SendMessageW(draw->hdr.hwndFrom,BM_GETCHECK,0,0)==BST_CHECKED;
        COLORREF track=on?colors->accent:colors->line;
        SetDCBrushColor(dc,track);SetDCPenColor(dc,track);
        RoundRect(dc,x-17,y-9,x+17,y+9,18,18);
        SetDCBrushColor(dc,on?colors->tab_active_text:colors->text);
        SetDCPenColor(dc,on?colors->tab_active_text:colors->text);
        int knob=on?x+8:x-8;Ellipse(dc,knob-6,y-6,knob+6,y+6);
    } else if(index==1) {
        POINT pencil[]={{x-6,y+6},{x-5,y+1},{x+3,y-7},{x+7,y-3},{x-1,y+5}};
        Polygon(dc,pencil,5);MoveToEx(dc,x+1,y-5,NULL);LineTo(dc,x+5,y-1);
    } else {
        MoveToEx(dc,x-7,y-5,NULL);LineTo(dc,x+8,y-5);
        Rectangle(dc,x-3,y-8,x+4,y-5);Rectangle(dc,x-5,y-3,x+6,y+8);
        MoveToEx(dc,x-2,y-1,NULL);LineTo(dc,x-2,y+5);
        MoveToEx(dc,x+2,y-1,NULL);LineTo(dc,x+2,y+5);
    }
    if((draw->uItemState&CDIS_FOCUS) && !(SendMessageW(draw->hdr.hwndFrom,WM_QUERYUISTATE,0,0)&UISF_HIDEFOCUS)) {
        InflateRect(&box,-1,-1);DrawFocusRect(dc,&box);
    }
    RestoreDC(dc,saved);
}
static LRESULT CALLBACK row_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp)
{
    forward_run *r=(forward_run *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(msg==WM_NCCREATE) {
        r=((CREATESTRUCTW *)lp)->lpCreateParams;SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)r);
    }
    if(!r)return DefWindowProcW(hwnd,msg,wp,lp);
    forward_page *p=r->page;
    if(msg==WM_NOTIFY && ((NMHDR *)lp)->code==NM_CUSTOMDRAW) {
        NMCUSTOMDRAW *draw=(NMCUSTOMDRAW *)lp;
        int index=(int)draw->hdr.idFrom-R_TOGGLE;
        if(index>=0 && index<3 && draw->dwDrawStage==CDDS_PREPAINT) {
            paint_row_button(r,draw,index);return CDRF_SKIPDEFAULT;
        }
    }
    if(msg==WM_ERASEBKGND) {
        RECT rect;GetClientRect(hwnd,&rect);FillRect((HDC)wp,&rect,p->app->theme.card);return 1;
    }
    if(msg==WM_COMMAND && HIWORD(wp)==BN_CLICKED && !p->busy && !p->destroying && IsWindowEnabled(p->app->hwnd)) {
        int index=LOWORD(wp)-R_TOGGLE;
        if(index<0 || index>=3 || (HWND)lp!=GetDlgItem(hwnd,LOWORD(wp)) ||
            !IsWindowVisible(hwnd) || !IsWindowEnabled((HWND)lp))return 0;
        char *before=r->pressed[index];r->pressed[index]=NULL;
        hb_obj *live=load_rule(p,r->id);char *after=live?hb_obj_to_json(live):NULL;hb_obj_free(live);
        BOOL unchanged=before && after && !strcmp(before,after);free(before);free(after);
        if(unchanged)rule_action(p,r,index==0?(wants_run(r)?F_STOP:F_START):index==1?F_EDIT:F_DELETE);
        else {
            p->busy=TRUE;
            MessageBoxW(p->app->hwnd,L"This rule changed or was deleted. Review it before trying again.",
                L"Port forwarding",MB_OK|MB_ICONINFORMATION);
            p->busy=FALSE;
        }
        refresh(p);return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static void row_create(forward_page *p, forward_run *r)
{
    WNDCLASSW wc={0};wc.lpfnWndProc=row_proc;wc.hInstance=GetModuleHandleW(NULL);
    wc.hCursor=LoadCursorW(NULL,IDC_ARROW);wc.lpszClassName=L"HarborForwardRow";
    RegisterClassW(&wc);
    r->actions=CreateWindowExW(WS_EX_CONTROLPARENT,wc.lpszClassName,L"Forwarding actions",
        WS_CHILD|WS_CLIPCHILDREN,0,0,130,32,p->list,NULL,wc.hInstance,r);
    if(!r->actions)return;
    const wchar_t *labels[]={L"Enable forwarding rule",L"Edit forwarding rule",L"Delete forwarding rule"};
    const int xs[]={14,58,90},widths[]={38,26,26};
    for(int i=0;i<3;++i) {
        HWND button=control(r->actions,p->app->ui_font,L"BUTTON",labels[i],
            WS_TABSTOP|(i==0?BS_AUTOCHECKBOX:BS_PUSHBUTTON),R_TOGGLE+i,xs[i],3,widths[i],26);
        SetWindowSubclass(button,row_button_proc,(UINT_PTR)i,(DWORD_PTR)r);
        TOOLINFOW tip={0};tip.cbSize=TTTOOLINFOW_V2_SIZE;tip.uFlags=TTF_IDISHWND|TTF_SUBCLASS;
        wcscpy_s(r->action_titles[i],1200,labels[i]);
        tip.hwnd=p->hwnd;tip.uId=(UINT_PTR)button;tip.lpszText=r->action_titles[i];
        SendMessageW(p->tips,TTM_ADDTOOLW,0,(LPARAM)&tip);
    }
}
static void rows_layout(forward_page *p)
{
    if(p->destroying || p->refreshing || p->placing || !p->list)return;
    p->placing=TRUE;
    RECT client,header;GetClientRect(p->list,&client);GetWindowRect(ListView_GetHeader(p->list),&header);
    MapWindowPoints(NULL,p->list,(POINT *)&header,2);
    ListView_SetBkColor(p->list,p->app->theme.palette->card);
    ListView_SetTextBkColor(p->list,p->app->theme.palette->card);
    ListView_SetTextColor(p->list,p->app->theme.palette->text);
    for(forward_run *r=p->runs;r;r=r->next) {
        RECT rect={0};
        BOOL visible=r->row>=0 && ListView_GetSubItemRect(p->list,r->row,6,LVIR_BOUNDS,&rect) &&
            rect.top>=header.bottom && rect.bottom<=client.bottom && rect.left>=0 && rect.right<=client.right;
        if(visible && !r->actions)row_create(p,r);
        if(!r->actions)continue;
        if(!visible && IsChild(r->actions,GetFocus()))SetFocus(p->list);
        if(visible) {
            MoveWindow(r->actions,rect.left,rect.top,rect.right-rect.left,rect.bottom-rect.top,FALSE);
            HWND toggle=GetDlgItem(r->actions,R_TOGGLE),edit=GetDlgItem(r->actions,R_EDIT);
            SendMessageW(toggle,BM_SETCHECK,wants_run(r)?BST_CHECKED:BST_UNCHECKED,0);
            BOOL editable=!r->session && !r->pending && !r->retrying;
            if(!editable && GetFocus()==edit)SetFocus(toggle);
            EnableWindow(edit,editable);
            wchar_t kind[128],endpoint_text[1024],name[1200];
            ListView_GetItemText(p->list,r->row,0,kind,128);
            ListView_GetItemText(p->list,r->row,1,endpoint_text,1024);
            const wchar_t *actions[]={L"Enable",L"Edit",L"Delete"};
            for(int i=0;i<3;++i) {
                swprintf_s(name,1200,L"%ls %ls forwarding %ls",actions[i],kind,endpoint_text);
                HWND button=GetDlgItem(r->actions,R_TOGGLE+i);
                wchar_t previous[1200];GetWindowTextW(button,previous,1200);
                if(wcscmp(previous,name)) {
                    SetWindowTextW(button,name);
                    wcscpy_s(r->action_titles[i],1200,name);
                    TOOLINFOW tip={0};tip.cbSize=TTTOOLINFOW_V2_SIZE;
                    tip.hwnd=p->hwnd;tip.uId=(UINT_PTR)button;
                    tip.lpszText=r->action_titles[i];
                    SendMessageW(p->tips,TTM_UPDATETIPTEXTW,0,(LPARAM)&tip);
                }
            }
        }
        ShowWindow(r->actions,visible?SW_SHOWNOACTIVATE:SW_HIDE);
        if(visible)RedrawWindow(r->actions,NULL,NULL,RDW_INVALIDATE|RDW_ALLCHILDREN);
    }
    p->placing=FALSE;
}
static LRESULT CALLBACK rows_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR data)
{
    (void)id;
    forward_page *p=(forward_page *)data;
    LRESULT result=DefSubclassProc(hwnd,msg,wp,lp);
    if(msg==WM_SIZE || msg==WM_VSCROLL || msg==WM_HSCROLL || msg==WM_MOUSEWHEEL ||
        msg==LVM_SCROLL || msg==LVM_ENSUREVISIBLE ||
        (msg==WM_NOTIFY && ((NMHDR *)lp)->hwndFrom==ListView_GetHeader(hwnd)))rows_layout(p);
    return result;
}

static void row_menu(forward_page *p, int row, BOOL pointer)
{
    if(p->busy || row<0)return;
    ListView_SetItemState(p->list,row,LVIS_SELECTED|LVIS_FOCUSED,LVIS_SELECTED|LVIS_FOCUSED);
    forward_run *r=selected(p);if(!r)return;
    hb_obj *original=load_rule(p,r->id);if(!original)return;
    char *before=hb_obj_to_json(original);hb_obj_free(original);
    if(!before)return;
    BOOL running=r->session || r->pending || r->retrying;
    HMENU menu=CreatePopupMenu();
    if(!menu){free(before);return;}
    AppendMenuW(menu,MF_STRING,running?F_STOP:F_START,running?L"S&top":L"&Start");
    AppendMenuW(menu,MF_STRING|(running?MF_GRAYED:0),F_EDIT,L"&Edit...");
    AppendMenuW(menu,MF_SEPARATOR,0,NULL);
    AppendMenuW(menu,MF_STRING,F_DELETE,L"&Delete...");
    POINT point;
    if(pointer)GetCursorPos(&point);
    else {
        RECT bounds;ListView_EnsureVisible(p->list,row,FALSE);
        ListView_GetItemRect(p->list,row,&bounds,LVIR_BOUNDS);
        point=(POINT){bounds.left+16,bounds.bottom};ClientToScreen(p->list,&point);
    }
    p->busy=TRUE;
    UINT action=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,point.x,point.y,0,p->hwnd,NULL);
    DestroyMenu(menu);
    hb_obj *live=load_rule(p,r->id);
    char *after=live?hb_obj_to_json(live):NULL;hb_obj_free(live);
    BOOL unchanged=after && !strcmp(before,after);free(before);free(after);
    if(action && !unchanged)MessageBoxW(p->app->hwnd,L"This rule changed or was deleted. Review it before trying again.",
        L"Port forwarding",MB_OK|MB_ICONINFORMATION);
    p->busy=FALSE;
    if(action && unchanged)rule_action(p,r,action);
    if(IsWindowEnabled(p->app->hwnd))SetFocus(p->list);
}

static void form_kind(forward_form *f)
{
    BOOL dynamic=SendDlgItemMessageW(f->hwnd,E_KIND,CB_GETCURSEL,0,0)==HB_PF_DYNAMIC;
    ShowWindow(GetDlgItem(f->hwnd,E_DEST),dynamic?SW_HIDE:SW_SHOW);
    ShowWindow(GetDlgItem(f->hwnd,E_DPORT),dynamic?SW_HIDE:SW_SHOW);
    ShowWindow(GetDlgItem(f->hwnd,960),dynamic?SW_HIDE:SW_SHOW);
    ShowWindow(GetDlgItem(f->hwnd,961),dynamic?SW_HIDE:SW_SHOW);
}
static BOOL port_field(HWND hwnd, int id, BOOL zero, int *port)
{
    wchar_t text[16]; GetDlgItemTextW(hwnd,id,text,16);
    if (!*text) return FALSE;
    unsigned value=0;
    for (wchar_t *c=text;*c;++c) {
        if (*c<L'0' || *c>L'9') return FALSE;
        value=value*10+(unsigned)(*c-L'0'); if(value>65535) return FALSE;
    }
    if (!zero && !value) return FALSE;
    *port=(int)value; return TRUE;
}
static void form_save(forward_form *f)
{
    HWND h=f->hwnd; forward_page *p=f->page;
    int kind=(int)SendDlgItemMessageW(h,E_KIND,CB_GETCURSEL,0,0), bp,dp=0;
    LRESULT row=SendDlgItemMessageW(h,E_VIA,CB_GETCURSEL,0,0);
    LRESULT index=row>=0 ? SendDlgItemMessageW(h,E_VIA,CB_GETITEMDATA,row,0) : -1;
    if (kind<0 || kind>2 || index<0 || (size_t)index>=f->nhosts ||
        !port_field(h,E_PORT,TRUE,&bp) || (kind!=HB_PF_DYNAMIC && !port_field(h,E_DPORT,FALSE,&dp))) {
        SetDlgItemTextW(h,E_ERROR,L"Choose an SSH host. Listen port: 0-65535 (0 = automatic); target port: 1-65535."); return;
    }
    char *bind=field(h,E_BIND), *dest=field(h,E_DEST);
    hb_obj *o=f->original ? hb_obj_copy(f->original) : hb_obj_new("forward");
    if (!bind || !dest || !o) {free(bind);free(dest);hb_obj_free(o);return;}
    hb_obj_set_str(o,"kind",kinds[kind]); hb_obj_set_str(o,"via",hb_obj_id(f->hosts[index]));
    hb_obj_set_str(o,"bind_addr",*bind?bind:"127.0.0.1"); hb_obj_set_int(o,"bind_port",bp);
    hb_obj_set_str(o,"dest_addr",dest); hb_obj_set_int(o,"dest_port",dp);
    hb_obj_set_bool(o,"autostart",IsDlgButtonChecked(h,E_AUTO)==BST_CHECKED);
    hb_obj_set_bool(o,"enabled",false);
    if (!f->original) hb_obj_set_int(o,"order",hb_now_ms()/1000);
    hb_pf_rule rule; const wchar_t *error=NULL;
    hb_obj *host=NULL;
    if (!parse_rule(o,&rule)) error=L"Use a numeric listen address or localhost, and a valid target address and port.";
    else if (hb_vault_get(p->app->store.vault,hb_obj_id(f->hosts[index]),&host)!=HB_OK || !host || hb_obj_tombstone(host))
        error=L"The selected SSH host was deleted. Cancel and reopen this form to choose another host.";
    else {
        const char *proto=hb_obj_get_str(host,"proto");
        if (proto && strcmp(proto,"ssh")) error=L"The selected host no longer uses SSH.";
    }
    hb_obj_free(host);
    char *reason=NULL; wchar_t message[1024];
    if (!error && kind!=HB_PF_REMOTE && hb_pf_probe_bind(rule.bind_addr,rule.bind_port,&reason)!=HB_OK) {
        wide(reason,message,1024); error=message;
    }
    free(reason);
    if (!error && f->original) {
        hb_obj *live=load_rule(p,hb_obj_id(f->original));
        char *a=hb_obj_to_json(f->original), *b=live?hb_obj_to_json(live):NULL;
        if (!a || !b || strcmp(a,b)) error=L"This rule changed or was deleted. Cancel and reopen it before saving.";
        free(a);free(b);hb_obj_free(live);
    }
    if (!error && hb_vault_put(p->app->store.vault,o)!=HB_OK) error=L"Could not save this rule. Your draft is retained; retry after checking the Vault.";
    free(bind);free(dest);hb_obj_free(o);
    if (error) {SetDlgItemTextW(h,E_ERROR,error);return;}
    refresh(p);DestroyWindow(h);
}
static LRESULT CALLBACK form_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    forward_form *f=(forward_form *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(msg==WM_NCCREATE) {f=((CREATESTRUCTW *)lp)->lpCreateParams; f->hwnd=hwnd; *f->attached=TRUE; SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)f);}
    if(!f) return DefWindowProcW(hwnd,msg,wp,lp);
    LRESULT themed; if(hb_win_theme_message(f->page->app,hwnd,msg,wp,lp,&themed)) return themed;
    if(msg==WM_CREATE) {
        HFONT font=f->page->app->ui_font;
        control(hwnd,font,L"STATIC",L"Type",0,0,22,20,180,20);
        HWND kind=control(hwnd,font,L"COMBOBOX",L"",CBS_DROPDOWNLIST|WS_TABSTOP,E_KIND,22,45,180,150);
        const wchar_t *labels[]={L"Local (-L)",L"Remote (-R)",L"Dynamic SOCKS5 (-D)"};
        for(int i=0;i<3;++i) SendMessageW(kind,CB_ADDSTRING,0,(LPARAM)labels[i]);
        control(hwnd,font,L"STATIC",L"Via SSH host",0,0,220,20,320,20);
        HWND via=control(hwnd,font,L"COMBOBOX",L"",CBS_DROPDOWNLIST|WS_TABSTOP,E_VIA,220,45,320,220);
        const char *saved=f->original?hb_obj_get_str(f->original,"via"):NULL; int choice=-1;
        hb_vault_list(f->page->app->store.vault,"host",&f->hosts,&f->nhosts);
        for(size_t i=0;i<f->nhosts;++i) {
            hb_obj *o=f->hosts[i];const char *proto=hb_obj_get_str(o,"proto");
            if(hb_obj_tombstone(o) || (proto && strcmp(proto,"ssh"))) continue;
            wchar_t name[256],user[128],label[512];wide(hb_obj_get_str(o,"name"),name,256);wide(hb_obj_get_str(o,"user"),user,128);
            swprintf_s(label,512,L"%ls (%ls)",name,*user?user:L"username at connection");
            LRESULT row=SendMessageW(via,CB_ADDSTRING,0,(LPARAM)label);
            if(row>=0) {SendMessageW(via,CB_SETITEMDATA,row,(LPARAM)i);if(saved && !strcmp(saved,hb_obj_id(o)))choice=(int)row;}
        }
        /* Never silently replace a missing saved host. New rules start empty. */
        SendMessageW(via,CB_SETCURSEL,choice,0);
        const wchar_t *fields[]={L"Listen address",L"Listen port (0 = automatic)",L"Target address",L"Target port"};
        const int ids[]={E_BIND,E_PORT,E_DEST,E_DPORT};
        const wchar_t *defaults[]={L"127.0.0.1",L"0",L"127.0.0.1",L"80"};
        for(int i=0;i<4;++i) {
            int x=i%2?350:22,y=100+(i/2)*84,w=i%2?190:310;
            control(hwnd,font,L"STATIC",fields[i],0,i<2?0:958+i,x,y,w,20);
            HWND e=control(hwnd,font,L"EDIT",defaults[i],WS_BORDER|WS_TABSTOP|ES_AUTOHSCROLL,ids[i],x,y+25,w,30);
            SendMessageW(e,EM_SETLIMITTEXT,i%2?5:255,0);
        }
        control(hwnd,font,L"BUTTON",L"Start when this SSH / SFTP host connects",BS_AUTOCHECKBOX|WS_TABSTOP,E_AUTO,22,274,518,28);
        control(hwnd,font,L"STATIC",L"Remote listeners depend on server AllowTcpForwarding / GatewayPorts policy.",SS_LEFT,0,22,314,518,40);
        control(hwnd,font,L"STATIC",L"",SS_LEFT,E_ERROR,22,364,518,60);
        control(hwnd,font,L"BUTTON",L"Cancel",WS_TABSTOP,IDCANCEL,342,444,90,32);
        control(hwnd,font,L"BUTTON",L"Save rule",WS_TABSTOP|BS_DEFPUSHBUTTON,IDOK,442,444,98,32);
        int k=0;
        if(f->original) {
            const char *v=hb_obj_get_str(f->original,"kind");
            for(int i=0;i<3;++i) if(v&&!strcmp(v,kinds[i]))k=i;
            wchar_t text[1024];
            wide(hb_obj_get_str(f->original,"bind_addr"),text,1024);SetDlgItemTextW(hwnd,E_BIND,text);
            wide(hb_obj_get_str(f->original,"dest_addr"),text,1024);SetDlgItemTextW(hwnd,E_DEST,text);
            swprintf_s(text,1024,L"%lld",(long long)hb_obj_get_int(f->original,"bind_port",0));SetDlgItemTextW(hwnd,E_PORT,text);
            swprintf_s(text,1024,L"%lld",(long long)hb_obj_get_int(f->original,"dest_port",0));SetDlgItemTextW(hwnd,E_DPORT,text);
            CheckDlgButton(hwnd,E_AUTO,hb_obj_get_bool(f->original,"autostart",false)?BST_CHECKED:BST_UNCHECKED);
        }
        SendMessageW(kind,CB_SETCURSEL,k,0);form_kind(f);return 0;
    }
    if(msg==WM_COMMAND) {
        if(LOWORD(wp)==IDCANCEL) {DestroyWindow(hwnd);return 0;}
        if(LOWORD(wp)==IDOK) {form_save(f);return 0;}
        if(LOWORD(wp)==E_KIND && HIWORD(wp)==CBN_SELCHANGE) {form_kind(f);return 0;}
    }
    if(msg==WM_CLOSE) {DestroyWindow(hwnd);return 0;}
    if(msg==WM_NCDESTROY) {
        hb_win_form_end(hwnd);hb_obj_free(f->original);hb_obj_list_free(f->hosts,f->nhosts);
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,0);free(f);
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
static void form_open(forward_page *p, forward_run *r)
{
    if(r && (r->session || r->pending || r->retrying)) return;
    forward_form *f=calloc(1,sizeof(*f));if(!f)return;f->page=p;
    if(r && !(f->original=load_rule(p,r->id))) {free(f);refresh(p);return;}
    WNDCLASSW wc={0};wc.lpfnWndProc=form_proc;wc.hInstance=GetModuleHandleW(NULL);
    wc.hCursor=LoadCursorW(NULL,IDC_ARROW);wc.lpszClassName=L"HarborForwardForm";
    RegisterClassW(&wc);
    /* NCCREATE/NCDESTROY owns f once attached. */
    BOOL attached=FALSE;f->attached=&attached;
    HWND h=CreateWindowExW(WS_EX_DLGMODALFRAME,wc.lpszClassName,r?L"Edit forwarding rule":L"New forwarding rule",
        WS_POPUP|WS_CAPTION|WS_SYSMENU, CW_USEDEFAULT,CW_USEDEFAULT,580,530,p->app->hwnd,NULL,wc.hInstance,f);
    if(!h) {if(!attached){hb_obj_free(f->original);free(f);}return;}
    hb_win_form_begin(h);ShowWindow(h,SW_SHOW);SetFocus(GetDlgItem(h,E_KIND));
}
static void page_layout(forward_page *p)
{
    RECT r;GetClientRect(p->hwnd,&r);int w=r.right,h=r.bottom;
    RECT owner;GetClientRect(p->app->hwnd,&owner);
    MoveWindow(p->undo_bar,owner.right-550,owner.bottom-84,510,36,TRUE);
    MoveWindow(p->search,w-240,0,240,32,TRUE);
    MoveWindow(p->list,0,46,w,h-126>0?h-126:1,TRUE);
    MoveWindow(p->detail,0,h-68,w,64,TRUE);
    int widths[]={82,w*20/100,w*22/100,0,88,94,130};
    widths[3]=w-widths[0]-widths[1]-widths[2]-widths[4]-widths[5]-widths[6]-20;
    if(widths[3]<32) {
        int available=w-82-88-94-130-20;
        if(available<96)available=96;
        widths[1]=available/3;widths[2]=available/3;widths[3]=available-widths[1]-widths[2];
    }
    for(int i=0;i<7;++i)ListView_SetColumnWidth(p->list,i,widths[i]);
    rows_layout(p);
}
static LRESULT CALLBACK page_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    forward_page *p=(forward_page *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(msg==WM_NCCREATE) {p=((CREATESTRUCTW *)lp)->lpCreateParams;p->hwnd=hwnd;*p->attached=TRUE;SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)p);}
    if(!p)return DefWindowProcW(hwnd,msg,wp,lp);
    LRESULT themed;if(hb_win_theme_message(p->app,hwnd,msg,wp,lp,&themed))return themed;
    if(msg==WM_CREATE) {
        HFONT font=p->app->ui_font;
        const wchar_t *actions[]={L"New rule",L"Edit",L"Start",L"Stop",L"Delete"};
        for(int i=0;i<5;++i)control(hwnd,font,L"BUTTON",actions[i],WS_TABSTOP,F_NEW+i,i*90,0,82,32);
        control(hwnd,font,L"BUTTON",L"Actions",WS_TABSTOP,F_MENU,450,0,82,32);
        p->search=control(hwnd,font,L"EDIT",L"",WS_TABSTOP|WS_BORDER|ES_AUTOHSCROLL,F_SEARCH,460,0,240,32);
        SendMessageW(p->search,EM_SETLIMITTEXT,511,0);
        SendMessageW(p->search,EM_SETCUEBANNER,TRUE,(LPARAM)L"Search listen / target / host");
        p->list=control(hwnd,font,WC_LISTVIEWW,L"",WS_TABSTOP|WS_CLIPCHILDREN|LVS_REPORT|LVS_SINGLESEL|LVS_SHOWSELALWAYS,F_LIST,0,46,700,350);
        ListView_SetExtendedListViewStyle(p->list,LVS_EX_FULLROWSELECT|LVS_EX_DOUBLEBUFFER);
        SetWindowSubclass(p->list,rows_proc,1,(DWORD_PTR)p);
        /* Report rows add a one-pixel separator to the small-image height. */
        p->row_height=ImageList_Create(1,31,ILC_COLOR32,0,1);
        if(p->row_height)ListView_SetImageList(p->list,p->row_height,LVSIL_SMALL);
        p->tips=CreateWindowExW(WS_EX_TOPMOST,TOOLTIPS_CLASSW,NULL,WS_POPUP|TTS_ALWAYSTIP,
            0,0,0,0,hwnd,NULL,GetModuleHandleW(NULL),NULL);
        const wchar_t *headers[]={L"Type",L"Listen",L"Target",L"SSH host",L"Traffic",L"Status",L"Actions"};
        for(int i=0;i<7;++i) {LVCOLUMNW c={0};c.mask=LVCF_TEXT|LVCF_WIDTH;c.pszText=(wchar_t *)headers[i];c.cx=120;ListView_InsertColumn(p->list,i,&c);}
        p->detail=control(hwnd,font,L"STATIC",L"",SS_LEFT,F_DETAIL,0,400,700,64);
        WNDCLASSW undo_class={0};undo_class.lpfnWndProc=undo_proc;undo_class.hInstance=GetModuleHandleW(NULL);
        undo_class.hCursor=LoadCursorW(NULL,IDC_ARROW);undo_class.lpszClassName=L"HarborForwardUndo";
        RegisterClassW(&undo_class);
        p->undo_bar=CreateWindowExW(0,undo_class.lpszClassName,L"",WS_CHILD|WS_CLIPCHILDREN,
            0,0,510,36,p->app->hwnd,(HMENU)F_UNDO_BAR,undo_class.hInstance,p);
        control(p->undo_bar,font,L"STATIC",L"Forwarding rule deleted. Undo within 9 seconds.",SS_CENTERIMAGE,0,0,0,376,36);
        control(p->undo_bar,font,L"BUTTON",L"Undo delete",WS_TABSTOP,F_UNDO,386,2,124,32);
        refresh(p);
        hb_obj **rules=NULL;size_t count=0;
        if(hb_vault_list(p->app->store.vault,"forward",&rules,&count)==HB_OK) {
            for(size_t i=0;i<count;++i)if(!hb_obj_tombstone(rules[i])&&hb_obj_get_bool(rules[i],"enabled",false)) {
                forward_run *r=find_run(p,hb_obj_id(rules[i]),TRUE);if(r)r->pending=TRUE;
            }
            hb_obj_list_free(rules,count);
        }
        SetTimer(hwnd,1,100,NULL);return 0;
    }
    if((msg==WM_SHOWWINDOW || msg==WM_ENABLE) && !wp)
        SendMessageW(p->tips,TTM_POP,0,0);
    if(msg==WM_SIZE) {page_layout(p);return 0;}
    if(msg==WM_TIMER)undo_update(p);
    if(msg==WM_TIMER && !p->busy && IsWindowEnabled(p->app->hwnd)) {
        p->busy=TRUE;
        for(forward_run *r=p->runs;r;r=r->next) {if(r->pending || (r->retrying && GetTickCount64()>=r->retry_at))start_run(p,r);poll_run(p,r);}
        if(GetTickCount64()>=p->refresh_at) {reconcile(p);refresh(p);p->refresh_at=GetTickCount64()+1000;}
        p->busy=FALSE;return 0;
    }
    if(msg==WM_NOTIFY) {
        if(p->destroying)return 0;
        NMHDR *n=(NMHDR *)lp;
        if(n->idFrom==F_LIST && n->code==LVN_ITEMCHANGED) {details(p);rows_layout(p);}
        if(n->idFrom==F_LIST && n->code==NM_DBLCLK && !p->busy)form_open(p,selected(p));
        if(n->idFrom==F_LIST && n->code==NM_RCLICK)row_menu(p,((NMITEMACTIVATE *)lp)->iItem,TRUE);
    }
    if(msg==WM_COMMAND && !p->busy) {
        if(LOWORD(wp)==F_SEARCH && HIWORD(wp)==EN_CHANGE) {refresh(p);return 0;}
        forward_run *r=selected(p);
        if(LOWORD(wp)==F_NEW)form_open(p,NULL);
        rule_action(p,r,LOWORD(wp));
        if(LOWORD(wp)==F_MENU)actions_menu(p);
        if(LOWORD(wp)==F_START_ALL)all_rules(p,TRUE);
        if(LOWORD(wp)==F_STOP_ALL)all_rules(p,FALSE);
        if(LOWORD(wp)==F_EXPORT)export_rules(p);
        if(LOWORD(wp)==F_UNDO) {
            p->busy=TRUE;undo_delete(p);p->busy=FALSE;
        }
        return 0;
    }
    if(msg==WM_PAINT) {PAINTSTRUCT ps;HDC dc=BeginPaint(hwnd,&ps);RECT r;GetClientRect(hwnd,&r);FillRect(dc,&r,p->app->theme.content);EndPaint(hwnd,&ps);return 0;}
    if(msg==WM_DESTROY) {
        p->destroying=TRUE;KillTimer(hwnd,1);
        DestroyWindow(p->tips);
        if(p->row_height) {ListView_SetImageList(p->list,NULL,LVSIL_SMALL);ImageList_Destroy(p->row_height);}
        DestroyWindow(p->undo_bar);hb_obj_free(p->deleted);p->deleted=NULL;
        /* Preserve enabled intent on application exit; stop every worker before
         * the Vault is closed by main. Request all cancellations before joins. */
        for(forward_run *r=p->runs;r;r=r->next)if(r->session)hb_session_close(r->session);
        for(forward_run *r=p->runs;r;) {forward_run *next=r->next;if(r->session)hb_session_free(r->session);hb_obj_free(r->source);DestroyWindow(r->actions);
            free(r->displayed);for(int i=0;i<3;++i)free(r->pressed[i]);free(r);r=next;}
        p->runs=NULL;return 0;
    }
    if(msg==WM_NCDESTROY) {SetWindowLongPtrW(hwnd,GWLP_USERDATA,0);free(p);}
    return DefWindowProcW(hwnd,msg,wp,lp);
}
HWND hb_win_forward_create(hb_win_app *app)
{
    WNDCLASSW wc={0};wc.lpfnWndProc=page_proc;wc.hInstance=GetModuleHandleW(NULL);wc.hCursor=LoadCursorW(NULL,IDC_ARROW);wc.lpszClassName=L"HarborForwardPage";
    RegisterClassW(&wc);
    forward_page *p=calloc(1,sizeof(*p));if(!p)return NULL;p->app=app;
    BOOL attached=FALSE;p->attached=&attached;
    HWND hwnd=CreateWindowExW(0,wc.lpszClassName,L"",WS_CHILD|WS_CLIPCHILDREN,270,154,800,500,app->hwnd,(HMENU)919,wc.hInstance,p);
    if(!hwnd&&!attached)free(p);
    return hwnd;
}
BOOL hb_win_forward_key(hb_win_app *app, MSG *msg)
{
    BOOL context_key=msg->wParam==VK_F10 && GetKeyState(VK_SHIFT)<0;
    if((msg->message!=WM_KEYDOWN && !(msg->message==WM_SYSKEYDOWN && context_key)) ||
        !app->forward || !IsWindowEnabled(app->hwnd) ||
        GetAncestor(msg->hwnd,GA_ROOT)!=app->hwnd || GetKeyState(VK_MENU)<0)return FALSE;
    forward_page *p=(forward_page *)GetWindowLongPtrW(app->forward,GWLP_USERDATA);
    if(!p || p->busy)return FALSE;
    BOOL undo=IsChild(p->undo_bar,msg->hwnd) && IsWindowVisible(p->undo_bar);
    if(app->page!=HB_WIN_FORWARD && !undo)return FALSE;
    if(GetKeyState(VK_CONTROL)<0) {
        if(msg->hwnd==p->search && msg->wParam=='A' && GetKeyState(VK_SHIFT)>=0) {
            SendMessageW(p->search,EM_SETSEL,0,-1);return TRUE;
        }
        if(app->page==HB_WIN_FORWARD && msg->wParam=='F' && GetKeyState(VK_SHIFT)>=0) {
            SetFocus(p->search);SendMessageW(p->search,EM_SETSEL,0,-1);return TRUE;
        }
        return FALSE;
    }
    if(msg->wParam==VK_TAB) {
        if(app->page!=HB_WIN_FORWARD){SetFocus(app->quick_connect);return TRUE;}
        forward_run *r=selected(p);
        HWND row=r?r->actions:NULL;
        HWND controls[]={app->quick_connect,GetDlgItem(app->hwnd,532),
            GetDlgItem(p->hwnd,F_NEW),GetDlgItem(p->hwnd,F_EDIT),GetDlgItem(p->hwnd,F_START),
            GetDlgItem(p->hwnd,F_STOP),GetDlgItem(p->hwnd,F_DELETE),GetDlgItem(p->hwnd,F_MENU),
            p->search,p->list,GetDlgItem(row,R_TOGGLE),GetDlgItem(row,R_EDIT),GetDlgItem(row,R_DELETE),
            GetDlgItem(p->undo_bar,F_UNDO)};
        int count=(int)(sizeof controls/sizeof controls[0]),at=-1;
        for(int i=0;i<count;++i)if(controls[i]==msg->hwnd)at=i;
        if(at<0 && msg->hwnd!=p->hwnd)return FALSE;
        int step=GetKeyState(VK_SHIFT)<0?-1:1;
        for(int i=0;i<count;++i) {
            at=(at+step+count)%count;
            if(IsWindowVisible(controls[at]) && IsWindowEnabled(controls[at])) {SetFocus(controls[at]);break;}
        }
        return TRUE;
    }
    if(msg->hwnd==p->list) {
        UINT action=0;
        forward_run *r=selected(p);
        if(msg->wParam==VK_SPACE)action=r && (r->session || r->pending || r->retrying)?F_STOP:F_START;
        if(msg->wParam==VK_RETURN || msg->wParam==VK_F2)action=F_EDIT;
        if(msg->wParam==VK_DELETE)action=F_DELETE;
        if(action) {if(!(msg->lParam&(1L<<30)))SendMessageW(p->hwnd,WM_COMMAND,action,0);return TRUE;}
        if(msg->wParam==VK_APPS || (msg->wParam==VK_F10 && GetKeyState(VK_SHIFT)<0)) {
            if(!(msg->lParam&(1L<<30)))row_menu(p,ListView_GetNextItem(p->list,-1,LVNI_SELECTED),FALSE);
            return TRUE;
        }
    }
    if(msg->wParam==VK_RETURN && (IsChild(p->hwnd,msg->hwnd) || undo || msg->hwnd==GetDlgItem(app->hwnd,532))) {
        wchar_t cls[32];GetClassNameW(msg->hwnd,cls,32);
        if(!_wcsicmp(cls,L"Button")) {
            if(!(msg->lParam&(1L<<30)))SendMessageW(msg->hwnd,BM_CLICK,0,0);
            return TRUE;
        }
    }
    return FALSE;
}
void hb_win_forward_autostart(HWND owner, const char *host_id)
{
    hb_win_app *a=(hb_win_app *)GetWindowLongPtrW(owner,GWLP_USERDATA);
    forward_page *p=a && a->forward ? (forward_page *)GetWindowLongPtrW(a->forward,GWLP_USERDATA) : NULL;
    if(!p || p->destroying || !host_id)return;
    hb_obj **rules=NULL;size_t count=0;
    if(hb_vault_list(a->store.vault,"forward",&rules,&count)!=HB_OK)return;
    for(size_t i=0;i<count;++i) {
        const char *via=hb_obj_get_str(rules[i],"via");
        if(!hb_obj_tombstone(rules[i]) && via && !strcmp(via,host_id) && hb_obj_get_bool(rules[i],"autostart",false)) {
            forward_run *r=find_run(p,hb_obj_id(rules[i]),TRUE);if(r&&!r->session)r->pending=TRUE;
        }
    }
    hb_obj_list_free(rules,count);
}
