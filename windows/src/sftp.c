#include "hb_win.h"
#include "hb_win_file.h"
#include "sftp_fs.h"
#include <commctrl.h>
#include <shlobj.h>
#include <shellapi.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { S_RESET=800, S_LEFT, S_RIGHT, S_QUEUE, S_CANCEL, S_RETRY, S_CONFLICT, S_CONCURRENCY, S_CLEAR,
       P_TITLE=810, P_FILTER, P_PICK, P_CONNECT, P_PATH, P_GO, P_BACK, P_FORWARD, P_UP,
       P_REFRESH, P_CLOSE, P_RETRY, P_LOGTOGGLE, P_LOG, P_STATUS, P_FILES, P_COPY, P_ACTIONS, P_HIDDEN, P_FILTER_TOGGLE };
enum { E_FILES=830, E_STATUS, E_UPLOAD, E_FOLDER, E_OPEN };
enum { A_MKDIR=1, A_RENAME, A_REMOVE, A_CHMOD, A_OPEN, A_OPEN_WITH };
typedef enum { PICK, CONNECTING, READY, FAILED } pane_state;
typedef struct sftp_tab sftp_tab;
typedef struct retiring_session {
    struct retiring_session *next;
    hb_session *session;
    ULONGLONG deadline;
} retiring_session;
typedef struct {
    sftp_tab *tab;
    HWND hwnd;
    int side;
    pane_state state;
    BOOL local, filter_open, show_logs, hidden;
    char id[37];
    char *directory, *pending;
    char **history;
    size_t nhistory;
    int at, navigation;
    hb_session *session;
    uint64_t generation;
    char *drag_path;
    uint64_t drag_generation;
    hb_win_file_job *listing, *mutation;
    uint32_t path_req, list_req, op_req;
    hb_sftp_result *files;
    int sort_column, sort_direction;
} sftp_pane;
typedef struct edit_copy {
    struct edit_copy *next;
    sftp_pane *pane;
    uint64_t generation;
    char *remote, *directory, *file;
    hb_win_file_stamp saved;
    BOOL ready, busy, changed, missing, launch, choose_app;
} edit_copy;
typedef enum { COPY_FILES, OPEN_FILE, SAVE_BACK } transfer_kind;
typedef struct transfer {
    struct transfer *next;
    sftp_pane *source, *destination, *engine;
    char source_id[37], destination_id[37];
    char *from, *to, *stage, *stage_file;
    hb_win_file_job *local, *cleanup;
    hb_session *transport; /* Owns req, even after its pane selects a new host. */
    uint32_t req;
    int phase; /* 0 queued, 1 active, 2 staged upload, 3 terminal */
    BOOL cancelled, failed, skipped, hidden, external_source;
    uint64_t done, total, started;
    wchar_t status[256];
    hb_sftp_conflict conflict;
    transfer_kind kind;
    edit_copy *edit;
    HANDLE snapshot_lock;
    hb_win_file_stamp snapshot;
    BOOL checking_remote;
} transfer;
struct sftp_tab {
    hb_win_app *app;
    HWND hwnd;
    sftp_pane panes[2];
    transfer *queue;
    edit_copy *edits;
    ULONGLONG edit_poll_at;
    retiring_session *retiring;
    BOOL polling, modal, destroying;
    int concurrency;
};

static void layout_pane(sftp_pane *p);
static void pane_refresh(sftp_pane *p);
static void pane_navigate(sftp_pane *p, const char *path, int history_index);
static void pane_close(sftp_pane *p);
static void transfers_update(sftp_tab *t);
static void transfer_cancel(transfer *q);
static void transfer_start(transfer *q);
static void transfer_finish(transfer *q, const hb_sftp_result *r);
static void queue_paint(sftp_tab *t);
static void transfer_selected(sftp_pane *p);
static void retire_session(sftp_tab *t, hb_session *session);
static void retire_poll(sftp_tab *t);
static void tab_layout(sftp_tab *t);
static void edit_open(sftp_pane *p, BOOL choose_app);
static void edits_update(sftp_tab *t);
static void edit_upload(sftp_tab *t);
static edit_copy *selected_edit(sftp_tab *t);
static BOOL edit_connected(edit_copy *e);
static BOOL launch_file(sftp_tab *t, const char *path, BOOL choose_app);
static void drag_clear(sftp_pane *p);

static wchar_t *wide(const char *text)
{
    if (!text) text = "";
    int n = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    wchar_t *out = n ? malloc((size_t)n * sizeof(*out)) : NULL;
    if (out) MultiByteToWideChar(CP_UTF8, 0, text, -1, out, n);
    return out;
}
static char *control_text(HWND h)
{
    int n = GetWindowTextLengthW(h);
    wchar_t *w = malloc(((size_t)n + 1) * sizeof(*w));
    if (!w) return NULL;
    GetWindowTextW(h, w, n + 1);
    int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, NULL, 0, NULL, NULL);
    char *s = bytes ? malloc((size_t)bytes) : NULL;
    if (s) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, s, bytes, NULL, NULL);
    free(w); return s;
}
static void set_text(HWND h, const char *text)
{
    wchar_t *w = wide(text);
    SetWindowTextW(h, w ? w : L""); free(w);
}
static HWND control(sftp_tab *t, HWND parent, const wchar_t *cls, const wchar_t *text, DWORD style, int id)
{
    DWORD tabstop = _wcsicmp(cls, L"STATIC") ? WS_TABSTOP : 0;
    HWND h = CreateWindowExW(0, cls, text, WS_CHILD | WS_VISIBLE | tabstop | style,
        0, 0, 1, 1, parent, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
    SendMessageW(h, WM_SETFONT, (WPARAM)t->app->ui_font, TRUE);
    return h;
}
static void error_text(sftp_pane *p, const char *text)
{
    set_text(GetDlgItem(p->hwnd, P_STATUS), text ? text : "Operation failed.");
}
static void log_text(sftp_pane *p, const char *text)
{
    HWND log = GetDlgItem(p->hwnd, P_LOG);
    if (GetWindowTextLengthW(log) > 32000) SetWindowTextW(log, L"");
    wchar_t *w = wide(text);
    SendMessageW(log, EM_SETSEL, (WPARAM)-1, (LPARAM)-1);
    SendMessageW(log, EM_REPLACESEL, FALSE, (LPARAM)(w ? w : L""));
    SendMessageW(log, EM_REPLACESEL, FALSE, (LPARAM)L"\r\n");
    free(w); error_text(p, text);
}
static void modal_begin(sftp_tab *t)
{
    t->modal = TRUE;
    EnableWindow(t->app->hwnd, FALSE);
}
static void modal_end(sftp_tab *t)
{
    EnableWindow(t->app->hwnd, TRUE);
    t->modal = FALSE;
}
static BOOL match(const char *text, const wchar_t *query)
{
    if (!*query) return TRUE;
    wchar_t *w = wide(text);
    BOOL ok = w && FindNLSStringEx(LOCALE_NAME_USER_DEFAULT, FIND_FROMSTART | NORM_IGNORECASE,
        w, -1, query, -1, NULL, NULL, NULL, 0) >= 0;
    free(w); return ok;
}
static void clear_picker(sftp_pane *p)
{
    HWND list = GetDlgItem(p->hwnd, P_PICK);
    int n = (int)SendMessageW(list, LB_GETCOUNT, 0, 0);
    for (int i = 0; i < n; ++i) {
        void *id = (void *)SendMessageW(list, LB_GETITEMDATA, i, 0);
        if (id && id != (void *)LB_ERR) free(id);
    }
    SendMessageW(list, LB_RESETCONTENT, 0, 0);
}
static void picker_add(sftp_pane *p, const wchar_t *name, const char *id)
{
    char *copy = _strdup(id);
    if (!copy) return;
    HWND list = GetDlgItem(p->hwnd, P_PICK);
    LRESULT n = SendMessageW(list, LB_ADDSTRING, 0, (LPARAM)name);
    if (n < 0) free(copy); else SendMessageW(list, LB_SETITEMDATA, n, (LPARAM)copy);
}
static void picker_refresh(sftp_pane *p)
{
    clear_picker(p);
    wchar_t query[512]; GetDlgItemTextW(p->hwnd, P_FILTER, query, 512);
    if (match("Local Windows files", query)) picker_add(p, L"Local  -  This computer", "local");
    hb_obj **hosts = NULL; size_t n = 0;
    if (hb_vault_list(p->tab->app->store.vault, "host", &hosts, &n) != HB_OK) {
        error_text(p, "Could not read hosts."); return;
    }
    for (size_t i = 0; i < n; ++i) {
        const char *proto = hb_obj_get_str(hosts[i], "proto");
        if (proto && strcmp(proto, "ssh")) continue;
        const char *name = hb_obj_get_str(hosts[i], "name"), *address = hb_obj_get_str(hosts[i], "address");
        const char *user = hb_obj_get_str(hosts[i], "user"), *group = hb_obj_get_str(hosts[i], "group");
        if (!match(name, query) && !match(address, query) && !match(user, query) && !match(group, query)) continue;
        wchar_t *wn = wide(name), *wa = wide(address), *wu = wide(user && *user ? user : "ask at connection");
        wchar_t line[1024];
        swprintf_s(line, 1024, L"%ls  -  %ls @ %ls", wn ? wn : L"", wu ? wu : L"", wa ? wa : L"");
        picker_add(p, line, hb_obj_id(hosts[i]));
        free(wn); free(wa); free(wu);
    }
    hb_obj_list_free(hosts, n);
    error_text(p, "Select both sides, then copy a file or folder to the other side.");
}
static int CALLBACK sort_files(LPARAM a, LPARAM b, LPARAM context)
{
    sftp_pane *p = (sftp_pane *)context;
    hb_sftp_entry *x = &p->files->entries[a], *y = &p->files->entries[b];
    if (x->is_dir != y->is_dir) return x->is_dir ? -1 : 1;
    int result;
    if (p->sort_column == 1) result = (x->mtime > y->mtime) - (x->mtime < y->mtime);
    else if (p->sort_column == 2) result = (x->size > y->size) - (x->size < y->size);
    else if (p->sort_column == 3) result = (x->is_link > y->is_link) - (x->is_link < y->is_link);
    else {
        wchar_t *wx = wide(x->name), *wy = wide(y->name);
        result = wx && wy ? CompareStringOrdinal(wx, -1, wy, -1, TRUE) - CSTR_EQUAL : strcmp(x->name, y->name);
        free(wx); free(wy);
    }
    return result * p->sort_direction;
}
static hb_sftp_entry *selected_file(sftp_pane *p)
{
    HWND list = GetDlgItem(p->hwnd, P_FILES);
    int row = ListView_GetNextItem(list, -1, LVNI_SELECTED);
    if (row < 0 || !p->files) return NULL;
    LVITEMW item = {.mask=LVIF_PARAM, .iItem=row};
    return ListView_GetItem(list, &item) && (size_t)item.lParam < p->files->n ? &p->files->entries[item.lParam] : NULL;
}
static void files_render_selected(sftp_pane *p, const char *keep)
{
    HWND list = GetDlgItem(p->hwnd, P_FILES);
    SendMessageW(list, WM_SETREDRAW, FALSE, 0);
    ListView_DeleteAllItems(list);
    wchar_t query[512]; GetDlgItemTextW(p->hwnd, P_FILTER, query, 512);
    size_t visible = 0;
    for (size_t i = 0; p->files && i < p->files->n; ++i) {
        hb_sftp_entry *e = &p->files->entries[i];
        if ((!p->hidden && (e->name[0] == '.' || (p->local && (e->mode & 0x80000000u)))) || !match(e->name, query)) continue;
        wchar_t *name = wide(e->name), size[64], date[64] = L"";
        LVITEMW row = {.mask=LVIF_TEXT|LVIF_PARAM, .iItem=(int)visible++, .pszText=name ? name : L"?", .lParam=(LPARAM)i};
        int index = ListView_InsertItem(list, &row);
        if (keep && !strcmp(keep, e->name)) ListView_SetItemState(list, index, LVIS_SELECTED, LVIS_SELECTED);
        swprintf_s(size, 64, e->is_dir ? L"" : L"%llu", (unsigned long long)e->size);
        time_t stamp = (time_t)e->mtime; struct tm local;
        if (localtime_s(&local, &stamp) == 0) wcsftime(date, 64, L"%Y-%m-%d %H:%M", &local);
        ListView_SetItemText(list, index, 1, date);
        ListView_SetItemText(list, index, 2, size);
        ListView_SetItemText(list, index, 3, e->is_link ? L"Link" : e->is_dir ? L"Folder" : L"File");
        free(name);
    }
    ListView_SortItems(list, sort_files, (LPARAM)p);
    SendMessageW(list, WM_SETREDRAW, TRUE, 0);
    InvalidateRect(list, NULL, TRUE);
    wchar_t status[128];
    swprintf_s(status, 128, visible ? L"%llu items" : L"Empty directory / no matching files", (unsigned long long)visible);
    SetDlgItemTextW(p->hwnd, P_STATUS, status);
}
static void files_render(sftp_pane *p)
{
    hb_sftp_entry *selected = selected_file(p);
    char *keep = selected ? _strdup(selected->name) : NULL;
    files_render_selected(p, keep);
    free(keep);
}
static void history_clear(sftp_pane *p)
{
    for (size_t i = 0; i < p->nhistory; ++i) free(p->history[i]);
    free(p->history); p->history = NULL; p->nhistory = 0; p->at = -1;
}
static void list_received(sftp_pane *p, hb_sftp_result *r)
{
    if (r->status != HB_SFTP_OK) { error_text(p, r->message); return; }
    if (p->pending) {
        if (p->navigation >= 0) p->at = p->navigation;
        else if (!p->directory || strcmp(p->directory, p->pending)) {
            char **history = realloc(p->history, (p->nhistory + 1) * sizeof(*history));
            char *path = _strdup(p->pending);
            if (!history || !path) {
                if (history) p->history = history;
                free(path); error_text(p, "Could not retain directory history."); return;
            }
            p->history = history;
            while (p->nhistory > (size_t)(p->at + 1)) free(p->history[--p->nhistory]);
            p->history[p->nhistory++] = path; p->at = (int)p->nhistory - 1;
        }
        free(p->directory); p->directory = p->pending; p->pending = NULL;
    }
    hb_sftp_entry *selected = selected_file(p);
    char *keep = selected && p->navigation >= 0 ? _strdup(selected->name) : NULL;
    set_text(GetDlgItem(p->hwnd, P_PATH), p->directory);
    ListView_DeleteAllItems(GetDlgItem(p->hwnd, P_FILES));
    hb_sftp_result_free(p->files); p->files = calloc(1, sizeof(*p->files));
    if (!p->files) { free(keep); error_text(p, "Could not display this directory."); return; }
    p->files->entries = r->entries; p->files->n = r->n;
    r->entries = NULL; r->n = 0;
    p->state = READY;
    layout_pane(p); files_render_selected(p, keep); free(keep);
}
static void pane_navigate(sftp_pane *p, const char *path, int history_index)
{
    if (!path || !*path || p->state != READY) return;
    char *next = p->local ? hb_sf_local_path(path) : _strdup(path);
    if (!next) { error_text(p, "The directory path is invalid."); return; }
    if (p->list_req) hb_sftp_cancel(p->session, p->list_req);
    if (p->listing) { hb_win_file_cancel(p->listing); hb_win_file_free(p->listing); p->listing = NULL; }
    free(p->pending); p->pending = next; p->navigation = history_index;
    if (p->local) p->listing = hb_win_file_start(HB_FILE_LIST, next, NULL, HB_SFTP_SKIP);
    else p->list_req = hb_sftp_list(p->session, next);
    error_text(p, p->listing || p->list_req ? "Loading directory..." : "Could not request this directory.");
}
static void pane_refresh(sftp_pane *p)
{
    if (p->directory) pane_navigate(p, p->directory, p->at);
}
static void pane_connect(sftp_pane *p, const char *id)
{
    char selected[37]; strncpy_s(selected, sizeof(selected), id, _TRUNCATE);
    pane_close(p);
    strcpy_s(p->id, sizeof(p->id), selected);
    p->local = !strcmp(selected, "local");
    p->state = CONNECTING;
    SetDlgItemTextW(p->hwnd, P_LOG, L"");
    SetDlgItemTextW(p->hwnd, P_FILTER, L"");
    if (p->local) {
        SetDlgItemTextW(p->hwnd, P_TITLE, L"Local");
        wchar_t root[32768];
        DWORD n = GetEnvironmentVariableW(L"USERPROFILE", root, 32768);
        if (!n || n >= 32768) wcscpy_s(root, 32768, L"C:/");
        int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, root, -1, NULL, 0, NULL, NULL);
        char *path = bytes ? malloc((size_t)bytes) : NULL;
        if (path) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, root, -1, path, bytes, NULL, NULL);
        p->state = READY;
        pane_navigate(p, path ? path : "C:/", -1); free(path);
    } else {
        hb_obj *host = NULL;
        if (hb_vault_get(p->tab->app->store.vault, p->id, &host) == HB_OK) {
            set_text(GetDlgItem(p->hwnd, P_TITLE), hb_obj_get_str(host, "name"));
            hb_obj_free(host);
        }
        log_text(p, "Connecting to SSH...");
        layout_pane(p);
        modal_begin(p->tab);
        p->session = hb_win_host_sftp(p->tab->app, p->id);
        modal_end(p->tab);
        if (!p->session) { p->state = FAILED; log_text(p, "Connection was not started."); }
        else hb_sftp_set_concurrency(p->session, p->tab->concurrency);
    }
    layout_pane(p);
}
static void picker_connect(sftp_pane *p)
{
    HWND list = GetDlgItem(p->hwnd, P_PICK);
    LRESULT row = SendMessageW(list, LB_GETCURSEL, 0, 0);
    const char *id = row < 0 ? NULL : (const char *)SendMessageW(list, LB_GETITEMDATA, row, 0);
    if (id && id != (const char *)LB_ERR) pane_connect(p, id);
}
static void pane_close(sftp_pane *p)
{
    /* Cancellation can finish transfers synchronously. Suppress refreshes of
     * this pane before tearing down its transport and directory state. */
    p->state = PICK;
    ++p->generation;
    drag_clear(p);
    for (transfer *q = p->tab->queue; q; q = q->next)
        if (q->phase != 3 && (q->source == p || q->destination == p)) transfer_cancel(q);
    if (p->session) {
        if (p->path_req) hb_sftp_cancel(p->session, p->path_req);
        if (p->list_req) hb_sftp_cancel(p->session, p->list_req);
        if (p->op_req) hb_sftp_cancel(p->session, p->op_req);
        hb_session *session = p->session; p->session = NULL;
        retire_session(p->tab, session);
    }
    hb_win_file_cancel(p->listing); hb_win_file_cancel(p->mutation);
    hb_win_file_free(p->listing); p->listing = NULL;
    hb_win_file_free(p->mutation); p->mutation = NULL;
    p->path_req = p->list_req = p->op_req = 0;
    free(p->directory); p->directory = NULL; free(p->pending); p->pending = NULL;
    hb_sftp_result_free(p->files); p->files = NULL; history_clear(p);
    p->id[0] = 0; p->state = PICK; p->hidden = FALSE; p->filter_open = TRUE;
    if (p->hwnd && !p->tab->destroying) {
        ListView_DeleteAllItems(GetDlgItem(p->hwnd, P_FILES));
        SetDlgItemTextW(p->hwnd, P_PATH, L"");
        SetDlgItemTextW(p->hwnd, P_FILTER, L"");
        SetDlgItemTextW(p->hwnd, P_LOG, L"");
        SetDlgItemTextW(p->hwnd, P_TITLE, p->side ? L"Choose target - Right" : L"Choose target - Left");
        CheckDlgButton(p->hwnd, P_HIDDEN, BST_UNCHECKED);
        picker_refresh(p); layout_pane(p);
    }
}

static void transfer_finish(transfer *q, const hb_sftp_result *r)
{
    q->req = 0; q->transport = NULL;
    if (q->snapshot_lock) { CloseHandle(q->snapshot_lock); q->snapshot_lock = NULL; }
    hb_sftp_result failure = {.status=HB_SFTP_ERR_OTHER};
    if (q->kind == SAVE_BACK && r->status == HB_SFTP_OK && !q->cancelled &&
        (q->phase == 1 || q->checking_remote)) {
        q->engine = q->destination;
        if (edit_connected(q->edit)) {
            if (q->phase == 1) {
                q->phase = 2; q->checking_remote = TRUE;
                q->req = hb_sftp_stat(q->engine->session, q->to);
            } else {
                q->checking_remote = FALSE;
                if (r->n == 1 && !r->entries[0].is_dir && !r->entries[0].is_link &&
                    (r->entries[0].mode & 0170000) == 0100000)
                    q->req = hb_sftp_upload(q->engine->session, q->stage_file, q->to, HB_SFTP_OVERWRITE);
            }
        }
        if (q->req) {
            q->transport = q->engine->session; q->done = q->total = 0;
            wcscpy_s(q->status, 256, q->checking_remote ? L"Checking original remote file..." : L"Uploading editing snapshot...");
            return;
        }
        failure.message = "Original connection or remote file unavailable. Local copy retained.";
        r = &failure;
    }
    q->checking_remote = FALSE;
    if (r->status == HB_SFTP_OK && !q->cancelled && q->stage && q->phase == 1 && q->kind == COPY_FILES) {
        q->engine = q->destination; q->phase = 2;
        if (q->engine->state == READY && q->engine->session &&
            !strcmp(q->destination_id, q->engine->id))
            q->req = hb_sftp_upload(q->engine->session, q->stage_file, q->to, q->conflict);
        if (q->req) {
            q->transport = q->engine->session;
            q->done = q->total = 0; wcscpy_s(q->status, 256, L"Uploading staged copy"); return;
        }
    } else {
        q->failed = r->status != HB_SFTP_OK && r->status != HB_SFTP_ERR_CANCELLED;
        q->cancelled |= r->status == HB_SFTP_ERR_CANCELLED;
        q->skipped = r->skipped;
        if (r->status == HB_SFTP_OK) {
            q->done = r->done ? r->done : q->done;
            q->total = q->done;
        }
        goto finished;
    }
    q->failed = TRUE;
finished:
    q->phase = 3;
    wchar_t *message = wide(r->message);
    swprintf_s(q->status, 256, q->cancelled ? L"Cancelled" : q->failed ? L"Failed: %ls" :
        q->skipped ? L"Completed (existing files skipped)" : L"Completed", message ? message : L"");
    free(message);
    if (q->edit) {
        q->edit->busy = FALSE;
        if (!q->failed && !q->cancelled) {
            if (q->kind == OPEN_FILE) {
                q->edit->ready = hb_win_file_inspect(q->edit->file, &q->edit->saved);
                q->edit->launch = q->edit->ready && edit_connected(q->edit);
                if (!q->edit->ready) {
                    q->failed = TRUE;
                    wcscpy_s(q->status, 256, L"Failed: downloaded file is not available for editing.");
                }
            } else q->edit->saved = q->snapshot;
        }
    }
    if (q->stage) {
        /* Remove staging only after both transports have stopped touching it. */
        q->cleanup = hb_win_file_start(HB_FILE_REMOVE, q->stage, NULL, HB_SFTP_SKIP);
        if (!q->cleanup) {
            q->failed = TRUE;
            wcscpy_s(q->status, 256, L"Copy ended; temporary cleanup failed. Retry cleanup.");
        }
    }
    if (q->kind != OPEN_FILE && !q->destination->tab->destroying && q->destination->state == READY &&
        !strcmp(q->destination_id, q->destination->id)) pane_refresh(q->destination);
}
static void transfer_cancel(transfer *q)
{
    if (q->phase == 3) return;
    q->cancelled = TRUE;
    if (q->local) hb_win_file_cancel(q->local);
    if (q->req && q->transport) hb_sftp_cancel(q->transport, q->req);
    if (q->phase == 0) {
        hb_sftp_result r = {.status=HB_SFTP_ERR_CANCELLED}; transfer_finish(q, &r);
    } else wcscpy_s(q->status, 256, L"Cancelling...");
}
static void transfer_start(transfer *q)
{
    sftp_pane *a = q->source, *b = q->destination;
    if (q->edit && !edit_connected(q->edit)) {
        hb_sftp_result r = {.status=HB_SFTP_ERR_CONN, .message="The original editing connection has ended. Local copy retained."};
        transfer_finish(q, &r); return;
    }
    if ((!q->external_source && (a->state != READY || strcmp(a->id, q->source_id))) ||
        b->state != READY || strcmp(b->id, q->destination_id)) {
        hb_sftp_result r = {.status=HB_SFTP_ERR_CONN, .message="Reconnect both original targets before retrying."};
        transfer_finish(q, &r); return;
    }
    q->phase = 1; q->started = GetTickCount64(); q->done = q->total = 0;
    wcscpy_s(q->status, 256, L"Transferring...");
    if (q->kind == OPEN_FILE) {
        q->edit->busy = TRUE;
        q->engine = a; q->req = hb_sftp_download(a->session, q->from, q->to, HB_SFTP_OVERWRITE);
    } else if (q->kind == SAVE_BACK) {
        q->edit->busy = TRUE;
        hb_win_file_stamp actual;
        q->snapshot_lock = hb_win_file_snapshot_lock(q->from, &actual);
        if (q->snapshot_lock == INVALID_HANDLE_VALUE) q->snapshot_lock = NULL;
        if (q->snapshot_lock && !hb_win_file_stamp_equal(&q->snapshot, &actual)) {
            hb_sftp_result r = {.status=HB_SFTP_ERR_LOCAL, .message="The local copy changed during confirmation. Select Upload back to review it again."};
            transfer_finish(q, &r); return;
        }
        q->stage = q->snapshot_lock ? hb_win_file_temp() : NULL;
        const char *name = strrchr(q->edit->file, '/');
        q->stage_file = q->stage ? hb_win_file_join(q->stage, name ? name + 1 : q->edit->file) : NULL;
        if (q->stage_file) q->local = hb_win_file_start(HB_FILE_COPY, q->from, q->stage_file, HB_SFTP_OVERWRITE);
        if (q->local) { wcscpy_s(q->status, 256, L"Preparing editing snapshot..."); return; }
        hb_sftp_result r = {.status=HB_SFTP_ERR_LOCAL, .message="Close the editor's save operation and retry. Could not snapshot the local copy."};
        transfer_finish(q, &r); return;
    } else if ((q->external_source || a->local) && b->local) {
        const char *base = strrchr(q->from, '/'); base = base ? base + 1 : q->from;
        char *to = hb_win_file_join(q->to, base);
        q->local = to ? hb_win_file_start(HB_FILE_COPY, q->from, to, q->conflict) : NULL;
        free(to);
        if (q->local) return;
    } else if (q->external_source || a->local) {
        q->engine = b; q->req = hb_sftp_upload(b->session, q->from, q->to, q->conflict);
    } else if (b->local) {
        q->engine = a; q->req = hb_sftp_download(a->session, q->from, q->to, q->conflict);
    } else {
        const char *base = strrchr(q->from, '/'); base = base ? base + 1 : q->from;
        q->stage = hb_win_file_temp();
        q->stage_file = q->stage ? hb_win_file_join(q->stage, base) : NULL;
        q->engine = a;
        if (q->stage_file) q->req = hb_sftp_download(a->session, q->from, q->stage, HB_SFTP_OVERWRITE);
        wcscpy_s(q->status, 256, L"Downloading staged copy");
    }
    if (!q->req) {
        hb_sftp_result r = {.status=HB_SFTP_ERR_OTHER, .message="Could not start this transfer."};
        transfer_finish(q, &r);
    } else q->transport = q->engine->session;
}

/* Keep cancelled transports alive until their DONE events prove that they no
 * longer own temporary files. A reset can immediately reuse either pane;
 * only queue results are consumed here, never the old directory/auth UI. */
static BOOL retiring_pending(sftp_tab *t, hb_session *session)
{
    for (transfer *q = t->queue; q; q = q->next)
        if (q->phase != 3 && q->req && q->transport == session) return TRUE;
    return FALSE;
}
static BOOL retiring_events(sftp_tab *t, hb_session *session)
{
    hb_sess_event event;
    unsigned budget = 512;
    BOOL disconnected = FALSE;
    while (budget-- && hb_session_next_event(session, &event)) {
        if (event.type == HB_SESS_EV_SFTP && event.sftp && event.sftp->kind == HB_SFTP_R_DONE) {
            for (transfer *q = t->queue; q; q = q->next) {
                if (q->phase != 3 && q->transport == session && q->req == event.sftp->req) {
                    transfer_finish(q, event.sftp);
                    if (event.sftp->status == HB_SFTP_ERR_CONN) {
                        q->failed = TRUE; q->hidden = FALSE;
                        wcscpy_s(q->status, 256, L"Disconnected; remote temporary cleanup could not be verified.");
                    }
                    break;
                }
            }
        } else if (event.type == HB_SESS_EV_EXIT) disconnected = TRUE;
        else if (event.type == HB_SESS_EV_HOSTKEY) hb_session_hostkey_reply(session, false);
        else if (event.type == HB_SESS_EV_PROMPT) hb_session_prompt_reply(session, NULL);
        hb_sess_event_clear(&event);
    }
    return disconnected;
}
static void retiring_finish(sftp_tab *t, hb_session *session)
{
    /* Stop/join first: local staging must not be removed while the old engine
     * can still write it, including when cancellation times out. */
    hb_session_free(session);
    for (transfer *q = t->queue; q; q = q->next) {
        if (q->phase != 3 && q->transport == session) {
            hb_sftp_result r = {.status=HB_SFTP_ERR_CANCELLED};
            transfer_finish(q, &r);
            q->failed = TRUE; q->hidden = FALSE;
            wcscpy_s(q->status, 256, L"Cancelled; remote temporary cleanup could not be verified.");
        }
    }
}
static void retire_session(sftp_tab *t, hb_session *session)
{
    if (!retiring_pending(t, session)) { hb_session_free(session); return; }
    retiring_session *r = calloc(1, sizeof(*r));
    ULONGLONG deadline = GetTickCount64() + 10000;
    if (!r) {
        while (retiring_pending(t, session) && GetTickCount64() < deadline) {
            if (retiring_events(t, session)) break;
            Sleep(1);
        }
        retiring_finish(t, session); return;
    }
    r->session = session; r->deadline = deadline;
    r->next = t->retiring; t->retiring = r;
}
static void retire_poll(sftp_tab *t)
{
    retiring_session **link = &t->retiring;
    while (*link) {
        retiring_session *r = *link;
        BOOL disconnected = retiring_events(t, r->session);
        if (disconnected || !retiring_pending(t, r->session) || GetTickCount64() >= r->deadline) {
            retiring_finish(t, r->session);
            *link = r->next; free(r);
        } else link = &r->next;
    }
}
static hb_sftp_conflict transfer_policy(sftp_tab *t)
{
    LRESULT policy = SendDlgItemMessageW(t->hwnd, S_CONFLICT, CB_GETCURSEL, 0, 0);
    return policy == 0 ? HB_SFTP_RENAME : policy == 1 ? HB_SFTP_SKIP : HB_SFTP_OVERWRITE;
}
static BOOL transfer_confirm(sftp_tab *t, hb_sftp_conflict policy)
{
    if (policy != HB_SFTP_OVERWRITE) return TRUE;
    modal_begin(t);
    int choice = MessageBoxW(t->hwnd, L"Replace files with matching names at the destination?",
        L"Overwrite files", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
    modal_end(t);
    return choice == IDYES;
}
static BOOL transfer_enqueue(sftp_pane *p, sftp_pane *dest, const char *path,
                             BOOL external, hb_sftp_conflict policy)
{
    size_t count = 0;
    for (transfer *q = p->tab->queue; q; q = q->next) ++count;
    if (count >= 1000) { error_text(p, "Clear completed transfers before adding more."); return FALSE; }
    transfer *q = calloc(1, sizeof(*q));
    if (!q) return FALSE;
    q->from = _strdup(path); q->to = _strdup(dest->directory);
    if (!q->from || !q->to) { free(q->from); free(q->to); free(q); return FALSE; }
    q->source = p; q->destination = dest; q->external_source = external;
    strcpy_s(q->source_id, 37, external ? "local" : p->id);
    strcpy_s(q->destination_id, 37, dest->id);
    q->conflict = policy;
    wcscpy_s(q->status, 256, L"Queued");
    transfer **tail = &p->tab->queue;
    while (*tail) tail = &(*tail)->next;
    *tail = q;
    return TRUE;
}
static void transfer_selected(sftp_pane *p)
{
    sftp_pane *dest = &p->tab->panes[1 - p->side];
    hb_sftp_entry *entry = selected_file(p);
    if (!entry || p->state != READY || dest->state != READY || !p->directory || !dest->directory) {
        error_text(p, "Select a file and connect both sides before copying."); return;
    }
    if (entry->is_link) { error_text(p, "Link transfers are not supported."); return; }
    char *path = hb_win_file_join(p->directory, entry->name);
    hb_sftp_conflict policy = transfer_policy(p->tab);
    if (path && transfer_confirm(p->tab, policy)) transfer_enqueue(p, dest, path, FALSE, policy);
    free(path); queue_paint(p->tab);
}
static void drag_clear(sftp_pane *p)
{
    char *path = p->drag_path; p->drag_path = NULL;
    if (GetCapture() == p->hwnd) ReleaseCapture();
    if (path && p->state == READY && !p->tab->destroying) error_text(p, "Drag cancelled.");
    free(path);
}
static sftp_pane *drag_target(sftp_pane *p)
{
    sftp_pane *dest = &p->tab->panes[1 - p->side];
    if (!p->drag_path || p->generation != p->drag_generation || p->state != READY ||
        dest->state != READY || !dest->directory || dest->pending) return NULL;
    POINT point; GetCursorPos(&point);
    HWND files = GetDlgItem(dest->hwnd, P_FILES), under = WindowFromPoint(point);
    RECT r; GetWindowRect(files, &r);
    return IsWindowVisible(files) && PtInRect(&r, point) &&
        (under == files || IsChild(files, under)) ? dest : NULL;
}
static void drag_begin(sftp_pane *p)
{
    hb_sftp_entry *entry = selected_file(p);
    if (!entry || p->state != READY || !p->directory || p->pending || p->tab->modal) return;
    if (entry->is_link) { error_text(p, "Link transfers are not supported."); return; }
    drag_clear(p);
    p->drag_path = hb_win_file_join(p->directory, entry->name);
    if (!p->drag_path) return;
    p->drag_generation = p->generation;
    SetCapture(p->hwnd);
    SetCursor(LoadCursorW(NULL, IDC_NO));
    error_text(p, "Drag to the other file list to copy. Escape cancels.");
}
static void drag_finish(sftp_pane *p)
{
    sftp_pane *dest = drag_target(p);
    char *path = p->drag_path; p->drag_path = NULL;
    ReleaseCapture();
    hb_sftp_conflict policy = transfer_policy(p->tab);
    if (dest && path && transfer_confirm(p->tab, policy)) {
        if (transfer_enqueue(p, dest, path, FALSE, policy)) error_text(p, "Drag copy queued.");
        queue_paint(p->tab);
    } else error_text(p, "Drag cancelled.");
    free(path);
}
static void drop_files(sftp_pane *p, HDROP drop)
{
    UINT count = DragQueryFileW(drop, 0xffffffffu, NULL, 0);
    BOOL accept = !p->tab->modal && !p->tab->destroying && p->state == READY && !p->pending &&
        p->directory && IsWindowVisible(p->hwnd) && IsWindowEnabled(p->tab->app->hwnd);
    size_t queued = 0;
    for (transfer *q = p->tab->queue; q; q = q->next) ++queued;
    if (!accept || !count || count > 1000 || count + queued > 1000) {
        DragFinish(drop); error_text(p, "Connect this pane and finish navigation before dropping files (queue limit 1000)."); return;
    }
    char **paths = calloc(count, sizeof(*paths));
    if (!paths) { DragFinish(drop); return; }
    for (UINT i = 0; i < count; ++i) {
        UINT length = DragQueryFileW(drop, i, NULL, 0);
        wchar_t *w = length && length < 32768 ? calloc((size_t)length + 1, sizeof(*w)) : NULL;
        if (!w || DragQueryFileW(drop, i, w, length + 1) != length) { free(w); accept = FALSE; break; }
        int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, NULL, 0, NULL, NULL);
        char *utf8 = bytes ? malloc((size_t)bytes) : NULL;
        if (utf8) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, utf8, bytes, NULL, NULL);
        paths[i] = utf8 ? hb_sf_local_path(utf8) : NULL;
        free(w); free(utf8);
        if (!paths[i]) { accept = FALSE; break; }
    }
    DragFinish(drop);
    hb_sftp_conflict policy = transfer_policy(p->tab);
    if (accept && transfer_confirm(p->tab, policy)) {
        for (UINT i = 0; i < count; ++i)
            if (!transfer_enqueue(p, p, paths[i], TRUE, policy)) { accept = FALSE; break; }
        error_text(p, accept ? "Dropped files queued." : "Could not queue every dropped file. Inspect the queue.");
    } else error_text(p, accept ? "Drop cancelled." : "The dropped paths are not supported.");
    for (UINT i = 0; i < count; ++i) free(paths[i]);
    free(paths); queue_paint(p->tab);
}
static transfer *selected_transfer(sftp_tab *t)
{
    HWND list = GetDlgItem(t->hwnd, S_QUEUE);
    int row = ListView_GetNextItem(list, -1, LVNI_SELECTED);
    LVITEMW item = {.mask=LVIF_PARAM, .iItem=row};
    return row >= 0 && ListView_GetItem(list, &item) ? (transfer *)item.lParam : NULL;
}
static void queue_paint(sftp_tab *t)
{
    HWND list = GetDlgItem(t->hwnd, S_QUEUE);
    transfer *selected = selected_transfer(t);
    SendMessageW(list, WM_SETREDRAW, FALSE, 0);
    ListView_DeleteAllItems(list);
    int n = 0;
    for (transfer *q = t->queue; q; q = q->next) {
        if (q->hidden) continue;
        wchar_t *from = wide(q->from), *to = wide(q->to), progress[512];
        LVITEMW row = {.mask=LVIF_TEXT|LVIF_PARAM, .iItem=n, .pszText=from ? from : L"?", .lParam=(LPARAM)q};
        ListView_InsertItem(list, &row);
        ListView_SetItemText(list, n, 1, to ? to : L"?");
        if (q->phase == 1 || q->phase == 2) {
            uint64_t elapsed = GetTickCount64() - q->started;
            double speed = elapsed ? (double)q->done / 1024.0 * 1000.0 / (double)elapsed : 0;
            if (q->total) swprintf_s(progress, 512, L"%ls  %.1f%%  %.0f KiB/s", q->status, 100.0*(double)q->done/(double)q->total, speed);
            else swprintf_s(progress, 512, L"%ls  %llu bytes  %.0f KiB/s", q->status, (unsigned long long)q->done, speed);
        } else wcscpy_s(progress, 512, q->status);
        ListView_SetItemText(list, n, 2, progress);
        if (q == selected) ListView_SetItemState(list, n, LVIS_SELECTED, LVIS_SELECTED);
        free(from); free(to); ++n;
    }
    SendMessageW(list, WM_SETREDRAW, TRUE, 0);
    InvalidateRect(list, NULL, FALSE);
}
static void transfer_free(transfer *q)
{
    hb_win_file_free(q->local); hb_win_file_free(q->cleanup);
    if (q->snapshot_lock) CloseHandle(q->snapshot_lock);
    free(q->from); free(q->to); free(q->stage); free(q->stage_file); free(q);
}
static void transfers_update(sftp_tab *t)
{
    int active = 0;
    for (transfer *q = t->queue; q; q = q->next) {
        if (q->local) {
            hb_sftp_result *r;
            if (hb_win_file_poll(q->local, &r, &q->done)) {
                transfer_finish(q, r);
                hb_win_file_free(q->local); q->local = NULL;
            }
        }
        if (q->cleanup) {
            hb_sftp_result *r;
            if (hb_win_file_poll(q->cleanup, &r, NULL)) {
                if (r->status != HB_SFTP_OK) {
                    q->failed = TRUE; wcscpy_s(q->status, 256, L"Temporary cleanup failed. Retry cleanup.");
                } else { free(q->stage); q->stage = NULL; free(q->stage_file); q->stage_file = NULL; }
                hb_win_file_free(q->cleanup); q->cleanup = NULL;
            }
        }
        if (q->phase == 1 || q->phase == 2) ++active;
    }
    for (transfer *q = t->queue; q && active < t->concurrency; q = q->next) {
        if (q->phase != 0) continue;
        BOOL occupied = FALSE;
        for (transfer *other = t->queue; other; other = other->next) {
            /* Serialize destination directories, including cancelled work
             * whose temporary-file cleanup has not completed yet. */
            if (other != q && (other->phase == 1 || other->phase == 2) &&
                !strcmp(other->destination_id, q->destination_id) && !strcmp(other->to, q->to)) occupied = TRUE;
        }
        if (!occupied) { transfer_start(q); if (q->phase != 3) ++active; }
    }
    transfer **q = &t->queue;
    while (*q) {
        transfer *item = *q;
        if (item->hidden && item->phase == 3 && !item->cleanup && !item->local && !item->stage) {
            *q = item->next; transfer_free(item);
        } else q = &item->next;
    }
    queue_paint(t);
}
static BOOL edit_connected(edit_copy *e)
{
    return e->pane->state == READY && e->pane->session && e->generation == e->pane->generation;
}
static edit_copy *selected_edit(sftp_tab *t)
{
    LRESULT row = SendDlgItemMessageW(t->hwnd, E_FILES, CB_GETCURSEL, 0, 0);
    LRESULT item = row < 0 ? CB_ERR : SendDlgItemMessageW(t->hwnd, E_FILES, CB_GETITEMDATA, row, 0);
    return item == CB_ERR ? NULL : (edit_copy *)item;
}
static BOOL launch_file(sftp_tab *t, const char *path, BOOL choose_app)
{
    wchar_t *w = wide(path);
    if (!w) return FALSE;
    for (wchar_t *c = w; *c; ++c) if (*c == L'/') *c = L'\\';
    modal_begin(t);
    BOOL ok;
    if (choose_app) {
        OPENASINFO info = {.pcszFile=w, .oaifInFlags=OAIF_EXEC};
        HRESULT result = SHOpenWithDialog(GetAncestor(t->hwnd, GA_ROOT), &info);
        ok = SUCCEEDED(result);
        if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED)) { modal_end(t); free(w); return FALSE; }
    } else {
        SHELLEXECUTEINFOW info = {.cbSize=sizeof(info), .fMask=SEE_MASK_FLAG_NO_UI,
            .hwnd=GetAncestor(t->hwnd, GA_ROOT), .lpVerb=L"open", .lpFile=w, .nShow=SW_SHOWNORMAL};
        ok = ShellExecuteExW(&info);
    }
    if (!ok) MessageBoxW(t->hwnd, L"Windows could not open this file. Use Open with to choose an application. The local copy is retained.",
        L"Open file", MB_OK | MB_ICONERROR);
    modal_end(t); free(w); return ok;
}
static void edit_free(edit_copy *e)
{
    /* Editors can outlive Harbor or save after the tab closes. Retain every
     * completed editing copy; never discard a user's external-editor work. */
    if (!e->ready && e->directory) {
        hb_win_file_job *cleanup = hb_win_file_start(HB_FILE_REMOVE, e->directory, NULL, HB_SFTP_SKIP);
        hb_win_file_free(cleanup);
    }
    free(e->remote); free(e->directory); free(e->file); free(e);
}
static void edit_queue(sftp_tab *t, transfer *q)
{
    q->source = q->destination = q->edit->pane;
    strcpy_s(q->source_id, 37, q->source->id);
    strcpy_s(q->destination_id, 37, q->destination->id);
    q->conflict = HB_SFTP_OVERWRITE;
    q->edit->busy = TRUE;
    wcscpy_s(q->status, 256, L"Queued");
    transfer **tail = &t->queue;
    while (*tail) tail = &(*tail)->next;
    *tail = q;
    queue_paint(t);
}
static void edit_open(sftp_pane *p, BOOL choose_app)
{
    hb_sftp_entry *entry = selected_file(p);
    if (!entry || p->state != READY || !p->directory || entry->is_link) {
        error_text(p, "Select a regular file to open."); return;
    }
    char *path = hb_win_file_join(p->directory, entry->name);
    if (!path) return;
    if (entry->is_dir) { pane_navigate(p, path, -1); free(path); return; }
    if (p->local) { launch_file(p->tab, path, choose_app); free(path); return; }
    if (!hb_sf_local_name(entry->name)) { free(path); error_text(p, "This filename cannot be opened on Windows."); return; }
    size_t count = 0;
    for (edit_copy *e = p->tab->edits; e; e = e->next) {
        ++count;
        if (e->pane == p && e->generation == p->generation && !strcmp(e->remote, path)) {
            free(path);
            if (e->ready && !e->busy) launch_file(p->tab, e->file, choose_app);
            else if (!e->busy) {
                transfer *q = calloc(1, sizeof(*q));
                if (!q) return;
                q->from = _strdup(e->remote); q->to = _strdup(e->directory);
                if (!q->from || !q->to) { transfer_free(q); return; }
                q->kind = OPEN_FILE; q->edit = e; e->choose_app = choose_app;
                edit_queue(p->tab, q);
            }
            else error_text(p, "This editing copy is still transferring. Retry a failed download from the queue.");
            return;
        }
    }
    if (count >= 32) { free(path); error_text(p, "Close this SFTP tab before opening more editing copies (maximum 32)."); return; }
    edit_copy *e = calloc(1, sizeof(*e));
    transfer *q = calloc(1, sizeof(*q));
    if (!e || !q) { free(path); free(e); free(q); return; }
    e->remote = path; e->pane = p; e->generation = p->generation; e->choose_app = choose_app;
    e->directory = hb_win_file_temp();
    e->file = e->directory ? hb_win_file_join(e->directory, entry->name) : NULL;
    q->from = _strdup(path); q->to = e->directory ? _strdup(e->directory) : NULL;
    if (!e->file || !q->from || !q->to) { edit_free(e); transfer_free(q); error_text(p, "Could not create the editing copy."); return; }
    q->kind = OPEN_FILE; q->edit = e;
    edit_copy **tail = &p->tab->edits;
    while (*tail) tail = &(*tail)->next;
    *tail = e;
    HWND list = GetDlgItem(p->tab->hwnd, E_FILES);
    wchar_t host[256]; GetDlgItemTextW(p->hwnd, P_TITLE, host, 256);
    wchar_t *remote = wide(path);
    size_t len = wcslen(host) + (remote ? wcslen(remote) : 0) + 8;
    wchar_t *label = calloc(len, sizeof(*label));
    if (label) swprintf_s(label, len, L"%ls: %ls", host, remote ? remote : L"?");
    LRESULT row = SendMessageW(list, CB_ADDSTRING, 0, (LPARAM)(label ? label : L"Editing copy"));
    free(label); free(remote);
    if (row >= 0) { SendMessageW(list, CB_SETITEMDATA, row, (LPARAM)e); SendMessageW(list, CB_SETCURSEL, row, 0); }
    edit_queue(p->tab, q);
    tab_layout(p->tab);
}
static void edit_upload(sftp_tab *t)
{
    edit_copy *e = selected_edit(t);
    hb_win_file_stamp stamp;
    if (!e || !e->ready || e->busy) return;
    if (!edit_connected(e)) {
        MessageBoxW(t->hwnd, L"The original connection has ended. Use Open folder to recover the local copy. Reopening the same host does not retarget this edit.",
            L"Upload back", MB_OK | MB_ICONWARNING); return;
    }
    if (!hb_win_file_inspect(e->file, &stamp) || hb_win_file_stamp_equal(&stamp, &e->saved)) return;
    wchar_t *remote = wide(e->remote), *file = wide(e->file);
    size_t n = (remote ? wcslen(remote) : 0) + (file ? wcslen(file) : 0) + 512;
    wchar_t *message = calloc(n, sizeof(*message));
    if (!message) { free(remote); free(file); return; }
    swprintf_s(message, n, L"Upload this saved local copy to its original connection?\n\nLocal: %ls\nRemote: %ls\n\nThis replaces the remote file, including changes made there since it was opened. Unsaved editor changes are not included.",
        file ? file : L"?", remote ? remote : L"?");
    modal_begin(t);
    int choice = MessageBoxW(t->hwnd, message, L"Upload back", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
    modal_end(t); free(remote); free(file); free(message);
    if (choice != IDYES || !edit_connected(e)) return;
    transfer *q = calloc(1, sizeof(*q));
    if (!q) return;
    q->from = _strdup(e->file); q->to = _strdup(e->remote);
    q->kind = SAVE_BACK; q->edit = e; q->snapshot = stamp;
    if (!q->from || !q->to) { transfer_free(q); return; }
    edit_queue(t, q);
}
static void edits_update(sftp_tab *t)
{
    ULONGLONG now = GetTickCount64();
    if (now < t->edit_poll_at) return;
    t->edit_poll_at = now + 500;
    unsigned changes = 0;
    for (edit_copy *e = t->edits; e; e = e->next) {
        if (!e->ready) continue;
        hb_win_file_stamp current;
        e->missing = !hb_win_file_inspect(e->file, &current);
        e->changed = e->missing || !hb_win_file_stamp_equal(&current, &e->saved);
        if (e->changed) ++changes;
        if (e->launch) {
            e->launch = FALSE;
            if (edit_connected(e)) launch_file(t, e->file, e->choose_app);
        }
    }
    edit_copy *e = selected_edit(t);
    wchar_t status[512];
    swprintf_s(status, 512, L"%u changed editing copies. %ls", changes,
        !e ? L"" : e->busy ? L"Transferring..." : !e->ready ? L"Download incomplete; inspect the transfer queue." :
        !edit_connected(e) ? L"Original connection ended. Local copy retained; use Open folder." :
        e->missing ? L"Local copy unavailable. Save the file again before uploading." :
        e->changed ? L"Local changes detected. Select Upload back to review and send." :
        L"No local changes. Copies are retained when this tab closes.");
    SetDlgItemTextW(t->hwnd, E_STATUS, status);
    EnableWindow(GetDlgItem(t->hwnd, E_UPLOAD), e && e->ready && !e->busy && !e->missing && e->changed && edit_connected(e));
    EnableWindow(GetDlgItem(t->hwnd, E_FOLDER), e && e->ready);
    EnableWindow(GetDlgItem(t->hwnd, E_OPEN), e && e->ready && !e->busy);
}
static void pane_operation(sftp_pane *p, int action)
{
    if (p->state != READY || p->op_req || p->mutation || !p->directory) return;
    if (action == A_OPEN || action == A_OPEN_WITH) { edit_open(p, action == A_OPEN_WITH); return; }
    hb_sftp_entry *entry = selected_file(p);
    if (action != A_MKDIR && (!entry || entry->is_link)) { error_text(p, "Select a regular file or folder."); return; }
    char *path = action == A_MKDIR ? NULL : hb_win_file_join(p->directory, entry->name);
    char *answer = NULL, *destination = NULL; unsigned mode = entry ? entry->mode & 07777 : 0755;
    modal_begin(p->tab);
    if (action == A_REMOVE) {
        wchar_t *w = wide(path), text[2048];
        swprintf_s(text, 2048, L"Delete %ls? Folders and their contents will be removed.", w ? w : L"this item");
        free(w);
        if (MessageBoxW(p->hwnd, text, L"Delete files", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING) != IDYES) action = 0;
    } else if (action == A_CHMOD) {
        wchar_t *name = wide(path);
        if (!name || !hb_win_permissions(p->hwnd, name, &mode)) action = 0;
        free(name);
    } else {
        answer = hb_win_prompt_value(p->hwnd, action == A_MKDIR ? L"New folder" : L"Rename",
            L"Name", action == A_RENAME ? entry->name : "");
        if (answer && *answer && strcmp(answer, ".") && strcmp(answer, "..") && !strchr(answer, '/') &&
            (!p->local || hb_sf_local_name(answer))) destination = hb_win_file_join(p->directory, answer);
        if (!destination) action = 0;
    }
    modal_end(p->tab); hb_secret_free(answer);
    if (action && p->local) {
        hb_win_file_op op = action == A_MKDIR ? HB_FILE_MKDIR : action == A_RENAME ? HB_FILE_RENAME : HB_FILE_REMOVE;
        p->mutation = hb_win_file_start(op, action == A_MKDIR ? destination : path,
            action == A_RENAME ? destination : NULL, HB_SFTP_SKIP);
    } else if (action) {
        switch (action) {
        case A_MKDIR: p->op_req = hb_sftp_mkdir(p->session, destination, 0755); break;
        case A_RENAME: p->op_req = hb_sftp_rename(p->session, path, destination, false); break;
        case A_REMOVE: p->op_req = hb_sftp_remove(p->session, path, true); break;
        case A_CHMOD: p->op_req = hb_sftp_chmod(p->session, path, mode); break;
        }
    }
    if (action) error_text(p, p->mutation || p->op_req ? "Working..." : "Could not start the operation.");
    free(path); free(destination);
}
static void file_activate(sftp_pane *p)
{
    hb_sftp_entry *entry = selected_file(p);
    if (!entry || p->state != READY) return;
    if (entry->is_link) { error_text(p, "Link traversal is not supported."); return; }
    if (entry->is_dir) {
        char *path = hb_win_file_join(p->directory, entry->name);
        pane_navigate(p, path, -1); free(path);
    } else transfer_selected(p);
}
static void pane_poll(sftp_pane *p)
{
    if (p->listing) {
        hb_sftp_result *r;
        if (hb_win_file_poll(p->listing, &r, NULL)) {
            list_received(p, r);
            hb_win_file_free(p->listing); p->listing = NULL;
        }
    }
    if (p->mutation) {
        hb_sftp_result *r;
        if (hb_win_file_poll(p->mutation, &r, NULL)) {
            if (r->status == HB_SFTP_OK) pane_refresh(p); else error_text(p, r->message);
            hb_win_file_free(p->mutation); p->mutation = NULL;
        }
    }
    hb_sess_event event;
    unsigned budget = 256;
    while (p->session && budget-- && hb_session_next_event(p->session, &event)) {
        switch (event.type) {
        case HB_SESS_EV_STAGE: log_text(p, event.text); break;
        case HB_SESS_EV_HOSTKEY: {
            modal_begin(p->tab);
            wchar_t *host = wide(event.text), *fp = wide(event.text2), text[4096];
            swprintf_s(text, 4096, event.code
                ? L"The saved host key has changed. Verify it through a trusted channel and update Known Hosts before reconnecting.\n\n%ls\n%ls"
                : L"Verify this fingerprint through a trusted channel.\n\n%ls\n%ls\n\nYes: save and continue.\nNo: continue once.\nCancel: reject.",
                host ? host : L"", fp ? fp : L"");
            int choice = MessageBoxW(p->hwnd, text, L"SFTP host identity", MB_ICONWARNING |
                (event.code ? MB_OK : MB_YESNOCANCEL | MB_DEFBUTTON3));
            BOOL accept = !event.code && (choice == IDYES || choice == IDNO);
            if (accept && choice == IDYES && hb_win_trust_save(p->tab->app->store.vault, event.extra) != HB_OK) {
                accept = FALSE;
                MessageBoxW(p->hwnd, L"Could not save the host key. Connection rejected.", L"SFTP", MB_OK | MB_ICONERROR);
            }
            free(host); free(fp); hb_session_hostkey_reply(p->session, accept); modal_end(p->tab);
            break;
        }
        case HB_SESS_EV_PROMPT: {
            modal_begin(p->tab);
            wchar_t *label = wide(event.text);
            char *secret = hb_win_prompt(p->hwnd, L"SFTP authentication", label ? label : L"Password", TRUE);
            hb_session_prompt_reply(p->session, secret);
            hb_secret_free(secret); free(label); modal_end(p->tab);
            break;
        }
        case HB_SESS_EV_CONNECTED:
            hb_win_forward_autostart(p->tab->app->hwnd,p->id);
            p->state = READY;
            p->path_req = hb_sftp_realpath(p->session, ".");
            log_text(p, "SFTP connected. Loading home directory...");
            layout_pane(p); break;
        case HB_SESS_EV_ERROR:
            p->state = FAILED; log_text(p, event.text); layout_pane(p); break;
        case HB_SESS_EV_EXIT:
            p->state = FAILED;
            if (event.text) log_text(p, event.text);
            layout_pane(p);
            for (transfer *q = p->tab->queue; q; q = q->next) {
                if (q->phase != 3 && q->transport == p->session) {
                    hb_sftp_result r = {.status=HB_SFTP_ERR_CONN, .message="Connection ended."}; transfer_finish(q, &r);
                }
            }
            break;
        case HB_SESS_EV_SFTP: {
            hb_sftp_result *r = event.sftp;
            if (!r) break;
            if (r->req == p->path_req && r->kind == HB_SFTP_R_DONE) {
                p->path_req = 0;
                if (r->status == HB_SFTP_OK) pane_navigate(p, r->path, -1);
                else { p->state = FAILED; error_text(p, r->message); layout_pane(p); }
            } else if (r->req == p->list_req && r->kind == HB_SFTP_R_DONE) {
                p->list_req = 0; list_received(p, r);
            } else if (r->req == p->op_req && r->kind == HB_SFTP_R_DONE) {
                p->op_req = 0;
                if (r->status == HB_SFTP_OK) pane_refresh(p); else error_text(p, r->message);
            } else {
                for (transfer *q = p->tab->queue; q; q = q->next) {
                    if (q->phase != 3 && q->transport == p->session && q->req == r->req) {
                        q->done = r->done; q->total = r->total;
                        if (r->kind == HB_SFTP_R_DONE) transfer_finish(q, r);
                        break;
                    }
                }
            }
            break;
        }
        default: break;
        }
        hb_sess_event_clear(&event);
    }
}

static void place(HWND parent, int id, int x, int y, int width, int height, BOOL visible)
{
    HWND h = GetDlgItem(parent, id);
    MoveWindow(h, x, y, width > 1 ? width : 1, height > 1 ? height : 1, TRUE);
    if (!visible && GetFocus() == h) SetFocus(GetDlgItem(parent, P_FILTER_TOGGLE));
    ShowWindow(h, visible ? SW_SHOW : SW_HIDE);
}
static void layout_pane(sftp_pane *p)
{
    RECT r; GetClientRect(p->hwnd, &r);
    int w = r.right, h = r.bottom;
    BOOL ready = p->state == READY, pick = p->state == PICK;
    BOOL connecting = !ready && !pick;
    place(p->hwnd, P_TITLE, 8, 6, w - 170, 26, TRUE);
    place(p->hwnd, P_CLOSE, w - 70, 2, 64, 30, !pick);
    place(p->hwnd, P_FILTER_TOGGLE, w - 142, 2, 68, 30, ready);
    place(p->hwnd, P_LOGTOGGLE, w - 152, 2, 78, 30, connecting);
    place(p->hwnd, P_FILTER, 8, 38, w - 16, 30, pick || (ready && p->filter_open));
    place(p->hwnd, P_PICK, 8, 76, w - 16, h - 150, pick);
    place(p->hwnd, P_CONNECT, 8, h - 66, 100, 30, pick);
    place(p->hwnd, P_RETRY, 8, 40, 100, 30, connecting);
    EnableWindow(GetDlgItem(p->hwnd, P_RETRY), p->state == FAILED);
    place(p->hwnd, P_LOG, 8, 80, w - 16, h - 116, connecting && p->show_logs);
    int y = p->filter_open ? 76 : 38;
    place(p->hwnd, P_BACK, 8, y, 26, 28, ready);
    place(p->hwnd, P_FORWARD, 38, y, 26, 28, ready);
    place(p->hwnd, P_UP, 68, y, 32, 28, ready);
    place(p->hwnd, P_PATH, 104, y, w - 184, 28, ready);
    place(p->hwnd, P_GO, w - 76, y, 32, 28, ready);
    place(p->hwnd, P_REFRESH, w - 40, y, 32, 28, ready);
    EnableWindow(GetDlgItem(p->hwnd, P_BACK), p->at > 0);
    EnableWindow(GetDlgItem(p->hwnd, P_FORWARD), p->at >= 0 && (size_t)(p->at + 1) < p->nhistory);
    y += 34;
    place(p->hwnd, P_COPY, 8, y, 122, 30, ready);
    place(p->hwnd, P_ACTIONS, 136, y, 82, 30, ready);
    place(p->hwnd, P_HIDDEN, 224, y, w - 232, 30, ready);
    y += 38;
    place(p->hwnd, P_FILES, 8, y, w - 16, h - y - 34, ready);
    place(p->hwnd, P_STATUS, 8, h - 28, w - 16, 24, TRUE);
    ListView_SetColumnWidth(GetDlgItem(p->hwnd, P_FILES), 0, w > 550 ? w - 330 : 160);
}
static void list_columns(HWND list, const wchar_t **names, const int *widths, int n)
{
    ListView_SetExtendedListViewStyle(list, LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER | LVS_EX_LABELTIP);
    for (int i = 0; i < n; ++i) {
        LVCOLUMNW col = {.mask=LVCF_TEXT | LVCF_WIDTH, .pszText=(wchar_t *)names[i], .cx=widths[i]};
        ListView_InsertColumn(list, i, &col);
    }
}
static void pane_create(sftp_pane *p)
{
    sftp_tab *t = p->tab; HWND h = p->hwnd;
    control(t, h, L"STATIC", p->side ? L"Choose target - Right" : L"Choose target - Left", 0, P_TITLE);
    HWND filter = control(t, h, L"EDIT", L"", ES_AUTOHSCROLL | WS_BORDER, P_FILTER);
    SendMessageW(filter, EM_SETLIMITTEXT, 511, 0);
    SendMessageW(filter, EM_SETCUEBANNER, TRUE, (LPARAM)L"Search hosts / filter filenames");
    control(t, h, L"LISTBOX", L"", WS_BORDER | LBS_NOTIFY | WS_VSCROLL, P_PICK);
    control(t, h, L"BUTTON", L"Connect", BS_OWNERDRAW, P_CONNECT);
    HWND path = control(t, h, L"EDIT", L"", WS_BORDER | ES_AUTOHSCROLL, P_PATH);
    SendMessageW(path, EM_SETLIMITTEXT, 32760, 0);
    control(t, h, L"BUTTON", L"Go", BS_OWNERDRAW, P_GO);
    control(t, h, L"BUTTON", L"<", BS_OWNERDRAW, P_BACK);
    control(t, h, L"BUTTON", L">", BS_OWNERDRAW, P_FORWARD);
    control(t, h, L"BUTTON", L"Up", BS_OWNERDRAW, P_UP);
    control(t, h, L"BUTTON", L"R", BS_OWNERDRAW, P_REFRESH);
    control(t, h, L"BUTTON", L"Close", BS_OWNERDRAW, P_CLOSE);
    control(t, h, L"BUTTON", L"Start over", BS_OWNERDRAW, P_RETRY);
    control(t, h, L"BUTTON", L"Hide logs", BS_OWNERDRAW, P_LOGTOGGLE);
    control(t, h, L"EDIT", L"", ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL | WS_VSCROLL, P_LOG);
    control(t, h, L"STATIC", L"", SS_LEFT, P_STATUS);
    HWND files = control(t, h, WC_LISTVIEWW, L"", WS_BORDER | LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS, P_FILES);
    const wchar_t *columns[] = {L"Name", L"Modified", L"Size (bytes)", L"Kind"};
    const int widths[] = {170, 130, 90, 70};
    list_columns(files, columns, widths, 4);
    control(t, h, L"BUTTON", p->side ? L"< Copy to left" : L"Copy to right >", BS_OWNERDRAW, P_COPY);
    control(t, h, L"BUTTON", L"Actions", BS_OWNERDRAW, P_ACTIONS);
    control(t, h, L"BUTTON", L"Hidden files", BS_AUTOCHECKBOX, P_HIDDEN);
    control(t, h, L"BUTTON", L"Filter", BS_OWNERDRAW, P_FILTER_TOGGLE);
    p->filter_open = p->show_logs = TRUE; p->at = -1; p->sort_direction = 1;
    picker_refresh(p); layout_pane(p);
    DragAcceptFiles(p->hwnd, TRUE);
}
static void list_theme(HWND list, const hb_win_palette *palette)
{
    ListView_SetBkColor(list, palette->card);
    ListView_SetTextBkColor(list, palette->card);
    ListView_SetTextColor(list, palette->text);
}
static LRESULT CALLBACK pane_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    sftp_pane *p = (sftp_pane *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        p = ((CREATESTRUCTW *)lp)->lpCreateParams; p->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)p);
    }
    if (!p) return DefWindowProcW(hwnd, msg, wp, lp);
    LRESULT themed;
    if (hb_win_theme_message(p->tab->app, hwnd, msg, wp, lp, &themed)) return themed;
    switch (msg) {
    case WM_CREATE: pane_create(p); return 0;
    case WM_SIZE: layout_pane(p); return 0;
    case WM_SETFOCUS: SetFocus(GetDlgItem(hwnd, p->state == PICK ? P_FILTER : P_FILES)); return 0;
    case WM_DROPFILES: drop_files(p, (HDROP)wp); return 0;
    case WM_MOUSEMOVE:
    case WM_SETCURSOR:
        if (p->drag_path) { SetCursor(LoadCursorW(NULL, drag_target(p) ? IDC_CROSS : IDC_NO)); return TRUE; }
        break;
    case WM_LBUTTONUP:
        if (p->drag_path) { drag_finish(p); return 0; }
        break;
    case WM_CAPTURECHANGED:
    case WM_CANCELMODE:
        drag_clear(p); return 0;
    case WM_COMMAND: {
        if (p->tab->modal) return 0;
        int id = LOWORD(wp);
        switch (id) {
        case P_FILTER:
            if (HIWORD(wp) == EN_CHANGE) { if (p->state == PICK) picker_refresh(p); else if (p->state == READY) files_render(p); }
            break;
        case P_PICK: if (HIWORD(wp) == LBN_DBLCLK) picker_connect(p); break;
        case P_CONNECT: picker_connect(p); break;
        case P_CLOSE: pane_close(p); break;
        case P_RETRY: if (p->state == FAILED) pane_connect(p, p->id); break;
        case P_COPY: transfer_selected(p); break;
        case P_FILTER_TOGGLE:
            p->filter_open = !p->filter_open; layout_pane(p);
            if (p->filter_open) SetFocus(GetDlgItem(hwnd, P_FILTER));
            break;
        case P_HIDDEN:
            p->hidden = IsDlgButtonChecked(hwnd, P_HIDDEN) == BST_CHECKED; files_render(p); break;
        case P_LOGTOGGLE:
            p->show_logs = !p->show_logs;
            SetDlgItemTextW(hwnd, P_LOGTOGGLE, p->show_logs ? L"Hide logs" : L"Show logs"); layout_pane(p); break;
        case P_GO: {
            char *path = control_text(GetDlgItem(hwnd, P_PATH));
            pane_navigate(p, path, -1); free(path); break;
        }
        case P_REFRESH: pane_refresh(p); break;
        case P_BACK: if (p->at > 0) pane_navigate(p, p->history[p->at - 1], p->at - 1); break;
        case P_FORWARD:
            if (p->at >= 0 && (size_t)(p->at + 1) < p->nhistory) pane_navigate(p, p->history[p->at + 1], p->at + 1);
            break;
        case P_UP: {
            char *path = p->directory ? _strdup(p->directory) : NULL;
            if (path) {
                size_t n = strlen(path); while (n > 1 && path[n-1] == '/') path[--n] = 0;
                char *end = strrchr(path, '/');
                if (end) { if (end == path || (p->local && end == path + 2 && path[1] == ':')) end[1] = 0; else *end = 0; }
                pane_navigate(p, path, -1); free(path);
            }
            break;
        }
        case P_ACTIONS: {
            HMENU menu = CreatePopupMenu();
            AppendMenuW(menu, MF_STRING, A_OPEN, L"&Open");
            AppendMenuW(menu, MF_STRING, A_OPEN_WITH, L"Open &with...");
            AppendMenuW(menu, MF_SEPARATOR, 0, NULL);
            AppendMenuW(menu, MF_STRING, A_MKDIR, L"&New folder...");
            AppendMenuW(menu, MF_STRING, A_RENAME, L"&Rename...");
            AppendMenuW(menu, MF_STRING, A_REMOVE, L"&Delete...");
            if (!p->local) AppendMenuW(menu, MF_STRING, A_CHMOD, L"&Permissions...");
            RECT r; GetWindowRect(GetDlgItem(hwnd, P_ACTIONS), &r);
            int action = TrackPopupMenu(menu, TPM_RETURNCMD, r.left, r.bottom, 0, hwnd, NULL);
            DestroyMenu(menu); if (action) pane_operation(p, action);
            break;
        }
        }
        return 0;
    }
    case WM_NOTIFY: {
        NMHDR *hdr = (NMHDR *)lp;
        if (hdr->idFrom == P_FILES && hdr->code == LVN_BEGINDRAG) { drag_begin(p); return 0; }
        if (hdr->idFrom == P_FILES && hdr->code == NM_DBLCLK) { file_activate(p); return 0; }
        if (hdr->idFrom == P_FILES && hdr->code == LVN_COLUMNCLICK) {
            int column = ((NMLISTVIEW *)lp)->iSubItem;
            p->sort_direction = p->sort_column == column ? -p->sort_direction : 1;
            p->sort_column = column;
            ListView_SortItems(GetDlgItem(hwnd, P_FILES), sort_files, (LPARAM)p); return 0;
        }
        break;
    }
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd, &ps);
        RECT r; GetClientRect(hwnd, &r);
        FillRect(ps.hdc, &r, p->tab->app->theme.card);
        list_theme(GetDlgItem(hwnd, P_FILES), p->tab->app->theme.palette);
        EndPaint(hwnd, &ps); return 0;
    }
    case WM_DESTROY: DragAcceptFiles(hwnd, FALSE); drag_clear(p); clear_picker(p); return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
static void tab_layout(sftp_tab *t)
{
    RECT r; GetClientRect(t->hwnd, &r);
    int w = r.right, h = r.bottom, bottom = h > 440 ? h - 170 : h - 120;
    if (t->edits) bottom -= 64;
    MoveWindow(t->panes[0].hwnd, 0, 0, (w - 10)/2, bottom - 8, TRUE);
    MoveWindow(t->panes[1].hwnd, (w + 10)/2, 0, (w - 10)/2, bottom - 8, TRUE);
    BOOL editing = t->edits != NULL;
    place(t->hwnd, E_FILES, 0, bottom, w - 352, 250, editing);
    place(t->hwnd, E_UPLOAD, w - 344, bottom, 108, 30, editing);
    place(t->hwnd, E_FOLDER, w - 228, bottom, 108, 30, editing);
    place(t->hwnd, E_OPEN, w - 112, bottom, 108, 30, editing);
    place(t->hwnd, E_STATUS, 0, bottom + 34, w, 26, editing);
    if (editing) bottom += 64;
    place(t->hwnd, S_RESET, 0, bottom, 88, 30, TRUE);
    place(t->hwnd, S_CONFLICT, 96, bottom, 170, 180, TRUE);
    place(t->hwnd, S_CONCURRENCY, 274, bottom, 108, 200, TRUE);
    place(t->hwnd, S_CANCEL, 390, bottom, 76, 30, TRUE);
    place(t->hwnd, S_RETRY, 474, bottom, 76, 30, TRUE);
    place(t->hwnd, S_CLEAR, 558, bottom, 126, 30, TRUE);
    place(t->hwnd, S_QUEUE, 0, bottom + 38, w, h - bottom - 38, TRUE);
    ListView_SetColumnWidth(GetDlgItem(t->hwnd, S_QUEUE), 0, w * 3 / 10);
    ListView_SetColumnWidth(GetDlgItem(t->hwnd, S_QUEUE), 1, w * 3 / 10);
    ListView_SetColumnWidth(GetDlgItem(t->hwnd, S_QUEUE), 2, w * 4 / 10 - 24);
}
static void reset(sftp_tab *t)
{
    for (transfer *q = t->queue; q; q = q->next) { transfer_cancel(q); q->hidden = TRUE; }
    pane_close(&t->panes[0]); pane_close(&t->panes[1]);
    transfers_update(t);
}
static LRESULT CALLBACK tab_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    sftp_tab *t = (sftp_tab *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        t = ((CREATESTRUCTW *)lp)->lpCreateParams; t->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)t);
    }
    if (!t) return DefWindowProcW(hwnd, msg, wp, lp);
    LRESULT themed;
    if (hb_win_theme_message(t->app, hwnd, msg, wp, lp, &themed)) return themed;
    switch (msg) {
    case WM_CREATE: {
        for (int i = 0; i < 2; ++i) {
            sftp_pane *p = &t->panes[i]; p->tab = t; p->side = i;
            CreateWindowExW(WS_EX_CONTROLPARENT, L"HarborSftpPane", L"",
                WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN, 0, 0, 1, 1, hwnd, (HMENU)(INT_PTR)(S_LEFT+i),
                GetModuleHandleW(NULL), p);
        }
        control(t, hwnd, L"BUTTON", L"Reset SFTP", BS_OWNERDRAW, S_RESET);
        HWND conflicts = control(t, hwnd, L"COMBOBOX", L"", CBS_DROPDOWNLIST, S_CONFLICT);
        const wchar_t *choices[] = {L"Conflict: Rename", L"Conflict: Skip", L"Conflict: Overwrite"};
        for (int i = 0; i < 3; ++i) SendMessageW(conflicts, CB_ADDSTRING, 0, (LPARAM)choices[i]);
        SendMessageW(conflicts, CB_SETCURSEL, 0, 0);
        HWND count = control(t, hwnd, L"COMBOBOX", L"", CBS_DROPDOWNLIST, S_CONCURRENCY);
        for (int i = 1; i <= 8; ++i) {
            wchar_t text[32]; swprintf_s(text, 32, L"%d transfers", i);
            SendMessageW(count, CB_ADDSTRING, 0, (LPARAM)text);
        }
        SendMessageW(count, CB_SETCURSEL, 2, 0); t->concurrency = 3;
        control(t, hwnd, L"BUTTON", L"Cancel", BS_OWNERDRAW, S_CANCEL);
        control(t, hwnd, L"BUTTON", L"Retry", BS_OWNERDRAW, S_RETRY);
        control(t, hwnd, L"BUTTON", L"Clear completed", BS_OWNERDRAW, S_CLEAR);
        HWND queue = control(t, hwnd, WC_LISTVIEWW, L"", LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS | WS_BORDER, S_QUEUE);
        const wchar_t *columns[] = {L"Source", L"Destination", L"Progress / result"};
        const int widths[] = {250, 250, 300}; list_columns(queue, columns, widths, 3);
        control(t, hwnd, L"COMBOBOX", L"", CBS_DROPDOWNLIST, E_FILES);
        control(t, hwnd, L"STATIC", L"", SS_LEFT, E_STATUS);
        control(t, hwnd, L"BUTTON", L"Upload back", BS_OWNERDRAW, E_UPLOAD);
        control(t, hwnd, L"BUTTON", L"Open folder", BS_OWNERDRAW, E_FOLDER);
        control(t, hwnd, L"BUTTON", L"Open with...", BS_OWNERDRAW, E_OPEN);
        tab_layout(t); SetTimer(hwnd, 1, 50, NULL); return 0;
    }
    case WM_SIZE: tab_layout(t); return 0;
    case WM_SETFOCUS: SetFocus(t->panes[0].hwnd); return 0;
    case WM_TIMER:
        if (t->polling || t->modal || t->destroying) return 0;
        t->polling = TRUE;
        retire_poll(t);
        pane_poll(&t->panes[0]); pane_poll(&t->panes[1]); transfers_update(t); edits_update(t);
        t->polling = FALSE;
        return 0;
    case WM_COMMAND:
        if (t->modal) return 0;
        if (LOWORD(wp) == E_UPLOAD) edit_upload(t);
        else if (LOWORD(wp) == E_FILES) t->edit_poll_at = 0;
        else if (LOWORD(wp) == E_FOLDER || LOWORD(wp) == E_OPEN) {
            edit_copy *e = selected_edit(t);
            if (e && e->ready && (LOWORD(wp) == E_FOLDER || !e->busy))
                launch_file(t, LOWORD(wp) == E_FOLDER ? e->directory : e->file, LOWORD(wp) == E_OPEN);
        } else if (LOWORD(wp) == S_RESET) {
            if (IsWindowVisible(hwnd) && hb_win_workspace_active(GetParent(hwnd)) == hwnd) reset(t);
        } else if (LOWORD(wp) == S_CANCEL) {
            transfer *q = selected_transfer(t); if (q) transfer_cancel(q);
        } else if (LOWORD(wp) == S_RETRY) {
            transfer *q = selected_transfer(t);
            if (q && q->phase == 3 && !q->cleanup && !q->local) {
                if (q->stage) q->cleanup = hb_win_file_start(HB_FILE_REMOVE, q->stage, NULL, HB_SFTP_SKIP);
                else if (q->kind == SAVE_BACK) {
                    HWND list = GetDlgItem(hwnd, E_FILES);
                    LRESULT count = SendMessageW(list, CB_GETCOUNT, 0, 0);
                    for (LRESULT i = 0; i < count; ++i)
                        if ((edit_copy *)SendMessageW(list, CB_GETITEMDATA, i, 0) == q->edit)
                            SendMessageW(list, CB_SETCURSEL, i, 0);
                    edit_upload(t);
                }
                else if (q->edit && (q->edit->busy || q->edit->ready)) return 0;
                else if (q->failed || q->cancelled) {
                    q->phase = 0; q->failed = q->cancelled = q->skipped = FALSE;
                    if (q->edit) q->edit->busy = TRUE;
                    wcscpy_s(q->status, 256, L"Queued");
                }
            }
        } else if (LOWORD(wp) == S_CLEAR) {
            for (transfer *q = t->queue; q; q = q->next)
                if (q->phase == 3 && !q->stage && !q->cleanup) q->hidden = TRUE;
            transfers_update(t);
        } else if (LOWORD(wp) == S_CONCURRENCY && HIWORD(wp) == CBN_SELCHANGE) {
            int count = (int)SendDlgItemMessageW(hwnd, S_CONCURRENCY, CB_GETCURSEL, 0, 0) + 1;
            t->concurrency = count < 1 ? 1 : count > 8 ? 8 : count;
            for (int i = 0; i < 2; ++i) if (t->panes[i].session) hb_sftp_set_concurrency(t->panes[i].session, count);
        }
        return 0;
    case WM_CLOSE:
        if (t->modal) return 0;
        for (transfer *q = t->queue; q; q = q->next) if (q->phase != 3) {
            modal_begin(t);
            int choice = MessageBoxW(hwnd, L"Cancel pending transfers and close this SFTP tab?",
                L"Close SFTP", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
            modal_end(t);
            if (choice != IDYES) return 0;
            break;
        }
        if (t->edits) {
            modal_begin(t);
            int choice = MessageBoxW(hwnd, L"Close this SFTP tab and stop watching editing copies?\n\nLocal copies will be retained in the folders shown by Open folder. Pending changes will not be uploaded. Choose No to return to the editing copies.",
                L"Close editing copies", MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING);
            modal_end(t);
            if (choice != IDYES) return 0;
        }
        DestroyWindow(hwnd); return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd, &ps); RECT r; GetClientRect(hwnd, &r);
        FillRect(ps.hdc, &r, t->app->theme.content);
        list_theme(GetDlgItem(hwnd, S_QUEUE), t->app->theme.palette);
        EndPaint(hwnd, &ps); return 0;
    }
    case WM_DESTROY: {
        t->destroying = TRUE; KillTimer(hwnd, 1);
        pane_close(&t->panes[0]); pane_close(&t->panes[1]);
        while (t->retiring) { retire_poll(t); if (t->retiring) Sleep(1); }
        while (t->queue) {
            transfer *q = t->queue; t->queue = q->next;
            hb_win_file_free(q->local); q->local = NULL;
            if (q->stage && !q->cleanup) q->cleanup = hb_win_file_start(HB_FILE_REMOVE, q->stage, NULL, HB_SFTP_SKIP);
            transfer_free(q);
        }
        while (t->edits) { edit_copy *e = t->edits; t->edits = e->next; edit_free(e); }
        hb_win_workspace_remove(GetParent(hwnd), hwnd); return 0;
    }
    case WM_NCDESTROY: SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0); free(t); return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
void hb_win_sftp_open(hb_win_app *app)
{
    WNDCLASSW wc = {0};
    wc.hInstance = GetModuleHandleW(NULL); wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    wc.lpfnWndProc = pane_proc; wc.lpszClassName = L"HarborSftpPane";
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
    wc.lpfnWndProc = tab_proc; wc.lpszClassName = L"HarborSftpTab";
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
    sftp_tab *t = calloc(1, sizeof(*t));
    if (!t) return;
    t->app = app;
    HWND h = CreateWindowExW(WS_EX_CONTROLPARENT, wc.lpszClassName, L"SFTP",
        WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 42, 900, 550, app->workspace, NULL, wc.hInstance, t);
    if (!h) return;
    if (!hb_win_workspace_add(app->workspace, h)) { DestroyWindow(h); return; }
    SendMessageW(app->hwnd, WM_COMMAND, 101, 0);
}
void hb_win_sftp_close_host(HWND hwnd, const char *id)
{
    wchar_t cls[64];
    if (!GetClassNameW(hwnd, cls, 64) || wcscmp(cls, L"HarborSftpTab")) return;
    sftp_tab *t = (sftp_tab *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (!t || t->destroying) return;
    for (int i = 0; i < 2; ++i) if (!strcmp(t->panes[i].id, id)) pane_close(&t->panes[i]);
}
BOOL hb_win_sftp_pending(HWND hwnd)
{
    wchar_t cls[64];
    if(!GetClassNameW(hwnd,cls,64) || wcscmp(cls,L"HarborSftpTab")) return FALSE;
    sftp_tab *t=(sftp_tab *)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
    if(!t || t->destroying) return FALSE;
    if(t->edits) return TRUE;
    for(transfer *q=t->queue;q;q=q->next) if(q->phase!=3) return TRUE;
    return FALSE;
}
BOOL hb_win_sftp_key(MSG *msg)
{
    if (msg->message != WM_KEYDOWN || GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0) return FALSE;
    HWND parent = msg->hwnd, pane = NULL, tab = NULL;
    while (parent) {
        wchar_t cls[64]; GetClassNameW(parent, cls, 64);
        if (!wcscmp(cls, L"HarborSftpPane")) pane = parent;
        if (!wcscmp(cls, L"HarborSftpTab")) { tab = parent; break; }
        parent = GetParent(parent);
    }
    if (!tab) return FALSE;
    sftp_tab *t = (sftp_tab *)GetWindowLongPtrW(tab, GWLP_USERDATA);
    if (t->modal) return FALSE;
    if (msg->wParam == VK_ESCAPE && (t->panes[0].drag_path || t->panes[1].drag_path)) {
        drag_clear(&t->panes[0]); drag_clear(&t->panes[1]); return TRUE;
    }
    if (msg->wParam == VK_TAB) {
        HWND next = GetNextDlgTabItem(tab, GetFocus(), GetKeyState(VK_SHIFT) < 0);
        if (next) SetFocus(next);
        return TRUE;
    }
    if (msg->wParam == VK_RETURN) {
        int id = GetDlgCtrlID(msg->hwnd);
        if (pane) {
            sftp_pane *p = (sftp_pane *)GetWindowLongPtrW(pane, GWLP_USERDATA);
            if (id == P_PATH) { SendMessageW(pane, WM_COMMAND, P_GO, 0); return TRUE; }
            if (id == P_FILES) { file_activate(p); return TRUE; }
            if (id == P_PICK || (id == P_FILTER && p->state == PICK)) {
                if (SendDlgItemMessageW(pane, P_PICK, LB_GETCURSEL, 0, 0) < 0)
                    SendDlgItemMessageW(pane, P_PICK, LB_SETCURSEL, 0, 0);
                picker_connect(p); return TRUE;
            }
        }
        wchar_t cls[64]; GetClassNameW(msg->hwnd, cls, 64);
        if (!_wcsicmp(cls, L"Button")) {
            if (!(msg->lParam & (1L << 30))) SendMessageW(msg->hwnd, BM_CLICK, 0, 0);
            return TRUE;
        }
    }
    return FALSE;
}
