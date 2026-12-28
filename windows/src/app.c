#include "hb_win.h"
#include <wctype.h>
#include "hb_win_form.h"
#include "hb_win_term_palette.h"
#include "hb_win_host_store.h"
#include <commctrl.h>
#include <commdlg.h>
#include <d2d1.h>
#include <harbor/hostio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *copy_string(const char *s);

#define ID_HOST_LIST 300
#define ID_HOST_NEW 301
#define ID_HOST_EDIT 302
#define ID_HOST_DELETE 303
#define ID_HOST_CONNECT 304
#define ID_HOST_CONFIG 309
#define ID_HOST_IMPORT 305
#define ID_HOST_EXPORT 306
#define ID_HOST_UNDO 307
#define TIMER_HOST_UNDO 92
#define ID_SETTINGS_THEME 510
#define ID_SETTINGS_TERM_THEME 511
#define ID_SETTINGS_FONT 512
#define ID_SETTINGS_SCROLLBACK 513
#define ID_SETTINGS_SAVE 514
#define ID_SETTINGS_TAB_MODE 515
#define ID_LOCAL_TERMINAL 530
#define ID_SFTP_NEW 531
#define ID_COMMAND_PALETTE 532
#define ID_KEY_LIST 540
#define ID_KEY_NEW 541
#define ID_KEY_DELETE 542
#define ID_KEY_COPY 543
#define ID_KEY_IMPORT 544
#define ID_SNIPPET_LIST 550
#define ID_SNIPPET_NEW 551
#define ID_SNIPPET_EDIT 552
#define ID_SNIPPET_DELETE 553
#define ID_SNIPPET_SEND 554
#define ID_KNOWN_LIST 560
#define ID_KNOWN_IMPORT 561
#define ID_KNOWN_EXPORT 562
#define ID_KNOWN_DELETE 563
#define ID_LOGS_EXPORT 570
#define ID_LOGS_CLEAR 571

static void keys_refresh(hb_win_app *a);
static void host_open_object_mode(hb_win_app *, hb_obj *, HWND, hb_session **, const hb_pf_rule *, char **, const hb_win_slot *, const hb_win_tab_source *);
static void host_open_object_at(hb_win_app *a, hb_obj *host, HWND terminal);
static void host_open_object(hb_win_app *a, hb_obj *host) { host_open_object_at(a, host, NULL); }
static void snippets_refresh(hb_win_app *a);
static void known_refresh(hb_win_app *a);

typedef struct { HWND hwnd, title, body, run, error; hb_win_app *app; char id[37]; } snippet_form;

static LRESULT CALLBACK snippet_form_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    snippet_form *f = (snippet_form *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        f = ((CREATESTRUCTW *)lp)->lpCreateParams; f->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)f);
    }
    switch (msg) {
    case WM_CREATE: {
        HINSTANCE i = GetModuleHandleW(NULL);
        CreateWindowExW(0, L"STATIC", L"Title", WS_CHILD | WS_VISIBLE, 20, 20, 80, 24, hwnd, NULL, i, NULL);
        f->title = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL,
            104, 16, 450, 30, hwnd, (HMENU)(INT_PTR)700, i, NULL);
        CreateWindowExW(0, L"STATIC", L"Command", WS_CHILD | WS_VISIBLE, 20, 64, 80, 24, hwnd, NULL, i, NULL);
        f->body = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP
            | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN | WS_VSCROLL,
            104, 60, 450, 190, hwnd, (HMENU)(INT_PTR)701, i, NULL);
        f->run = CreateWindowExW(0, L"BUTTON", L"Append Enter after pasting",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_AUTOCHECKBOX,
            104, 258, 450, 26, hwnd, (HMENU)702, i, NULL);
        SendMessageW(f->run, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        f->error = CreateWindowExW(0, L"STATIC", L"", WS_CHILD, 20, 286, 530, 24, hwnd, NULL, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Cancel", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            382, 310, 78, 32, hwnd, (HMENU)(INT_PTR)710, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Save", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON,
            466, 310, 88, 32, hwnd, (HMENU)(INT_PTR)711, i, NULL);
        SendMessageW(f->title, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        SendMessageW(f->body, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        if (f->id[0]) {
            hb_obj *o = NULL;
            if (hb_vault_get(f->app->store.vault, f->id, &o) == HB_OK && !hb_obj_tombstone(o)) {
                wchar_t value[8192]; const char *s = hb_obj_get_str(o, "title");
                if (s && MultiByteToWideChar(CP_UTF8, 0, s, -1, value, 8192)) SetWindowTextW(f->title, value);
                SendMessageW(f->run, BM_SETCHECK, hb_obj_get_bool(o, "run", false) ? BST_CHECKED : BST_UNCHECKED, 0);
                s = hb_obj_get_str(o, "body");
                if (s && MultiByteToWideChar(CP_UTF8, 0, s, -1, value, 8192)) SetWindowTextW(f->body, value);
            }
            hb_obj_free(o);
        }
        return 0;
    }
    case DM_GETDEFID: return MAKELONG(711, DC_HASDEFID);
    case WM_COMMAND:
        if (LOWORD(wp) == 710 || LOWORD(wp) == IDCANCEL) { DestroyWindow(hwnd); return 0; }
        if (LOWORD(wp) == 711) {
            wchar_t title_w[512], body_w[8192]; char title[2048], body[32768];
            GetWindowTextW(f->title, title_w, 512); GetWindowTextW(f->body, body_w, 8192);
            if (!title_w[0] || WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, title_w, -1, title, sizeof(title), NULL, NULL) <= 0
                || WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, body_w, -1, body, sizeof(body), NULL, NULL) <= 0) {
                SetWindowTextW(f->error, L"Enter a valid title and command."); ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj *o = NULL;
            if (f->id[0]) hb_vault_get(f->app->store.vault, f->id, &o);
            else o = hb_obj_new("snippet");
            if (!o || hb_obj_tombstone(o)) {
                hb_obj_free(o); SetWindowTextW(f->error, L"This snippet no longer exists."); ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj_set_str(o, "title", title); hb_obj_set_str(o, "body", body);
            hb_obj_set_bool(o, "run", SendMessageW(f->run, BM_GETCHECK, 0, 0) == BST_CHECKED);
            if (!hb_obj_has(o, "scope")) hb_obj_set_str(o, "scope", "global");
            hb_err err = hb_vault_put(f->app->store.vault, o);
            hb_obj_free(o);
            if (err != HB_OK) { SetWindowTextW(f->error, L"Could not save this snippet."); ShowWindow(f->error, SW_SHOW); return 0; }
            snippets_refresh(f->app); DestroyWindow(hwnd); return 0;
        }
        break;
    case WM_CLOSE: DestroyWindow(hwnd); return 0;
    case WM_DESTROY: hb_win_form_end(hwnd); free(f); return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static void snippet_form_open(hb_win_app *a, const char *id)
{
    static BOOL registered; WNDCLASSW wc = {0}; snippet_form *f = calloc(1, sizeof(*f));
    if (!f) return;
    f->app = a;
    if (id) strncpy_s(f->id, sizeof(f->id), id, _TRUNCATE);
    if (!registered) {
        wc.lpfnWndProc = snippet_form_proc; wc.hInstance = GetModuleHandleW(NULL);
        wc.hCursor = LoadCursorW(NULL, IDC_ARROW); wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
        wc.lpszClassName = L"HarborSnippetForm";
        registered = RegisterClassW(&wc) != 0 || GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
    }
    HWND hwnd;
    if (!registered || !(hwnd = CreateWindowExW(WS_EX_DLGMODALFRAME, L"HarborSnippetForm",
        id ? L"Edit snippet" : L"New snippet", WS_CAPTION | WS_SYSMENU | WS_POPUP,
        CW_USEDEFAULT, CW_USEDEFAULT, 600, 400, a->hwnd, NULL, GetModuleHandleW(NULL), f))) { free(f); return; }
    hb_win_form_begin(hwnd); ShowWindow(hwnd, SW_SHOW); SetForegroundWindow(hwnd);
    SetFocus(f->title);
}

typedef struct {
    HWND hwnd, name, address, user, port, error, auth, identity, browse, key;
    HWND jump_list, jump_pick;
    hb_obj **jump_hosts; size_t njump_hosts;
    char *jump_ids[32]; size_t njump_ids;
    BOOL jump_invalid, has_slot;
    hb_win_slot slot;
    hb_obj **keys; size_t nkeys;
    hb_obj *draft;
    hb_win_app *app;
    char id[37];
} host_form;

typedef struct { HWND hwnd, name, comment; hb_win_app *app; } key_form;

static LRESULT CALLBACK key_form_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    key_form *f = (key_form *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        f = ((CREATESTRUCTW *)lp)->lpCreateParams;
        f->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)f);
    }
    switch (msg) {
    case WM_CREATE: {
        HINSTANCE i = GetModuleHandleW(NULL);
        CreateWindowExW(0, L"STATIC", L"Key name", WS_CHILD | WS_VISIBLE, 18, 24, 92, 24, hwnd, NULL, i, NULL);
        f->name = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL, 112, 20, 286, 30,
            hwnd, (HMENU)(INT_PTR)600, i, NULL);
        CreateWindowExW(0, L"STATIC", L"Comment", WS_CHILD | WS_VISIBLE, 18, 70, 92, 24, hwnd, NULL, i, NULL);
        f->comment = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL, 112, 66, 286, 30,
            hwnd, (HMENU)(INT_PTR)601, i, NULL);
        SendMessageW(f->name, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        SendMessageW(f->comment, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        CreateWindowExW(0, L"STATIC", L"Ed25519 · OpenSSH private key; encrypted in the Vault", WS_CHILD | WS_VISIBLE,
            18, 112, 390, 26, hwnd, NULL, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Cancel", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            220, 158, 82, 32, hwnd, (HMENU)(INT_PTR)610, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Generate and save", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON,
            306, 158, 112, 32, hwnd, (HMENU)(INT_PTR)611, i, NULL);
        return 0;
    }
    case DM_GETDEFID: return MAKELONG(611, DC_HASDEFID);
    case WM_COMMAND:
        if (LOWORD(wp) == 610 || LOWORD(wp) == IDCANCEL) { DestroyWindow(hwnd); return 0; }
        if (LOWORD(wp) == 611) {
            wchar_t name_w[256], comment_w[256];
            char name[1024], comment[1024];
            GetWindowTextW(f->name, name_w, 256); GetWindowTextW(f->comment, comment_w, 256);
            if (!name_w[0] || WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, name_w, -1, name, sizeof(name), NULL, NULL) <= 0
                || WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, comment_w, -1, comment, sizeof(comment), NULL, NULL) <= 0) {
                MessageBoxW(hwnd, L"Enter a valid key name.", L"Harbor", MB_OK | MB_ICONWARNING); return 0;
            }
            hb_key_info info = {0};
            hb_err err = hb_key_generate(HB_KEY_ED25519, 0, comment[0] ? comment : NULL, &info);
            if (err == HB_OK) {
                hb_obj *o = hb_obj_new("key");
                if (o) {
                    hb_obj_set_str(o, "name", name);
                    hb_obj_set_str(o, "kind", info.kind);
                    hb_obj_set_int(o, "bits", info.bits);
                    hb_obj_set_str(o, "public", info.public_line);
                    hb_obj_set_str(o, "fingerprint", info.fingerprint);
                    hb_obj_set_str(o, "comment", info.comment);
                    hb_obj_set_str(o, "format", "openssh");
                    hb_obj_set_int(o, "created", hb_now_ms());
                    err = hb_vault_create_key(f->app->store.vault, o, info.private_text, NULL);
                    hb_obj_free(o);
                } else err = HB_ERR_NOMEM;
            }
            hb_key_info_clear(&info);
            if (err != HB_OK) { MessageBoxW(hwnd, L"Could not generate or store the key.", L"Harbor", MB_OK | MB_ICONERROR); return 0; }
            keys_refresh(f->app);
            DestroyWindow(hwnd); return 0;
        }
        break;
    case WM_CLOSE: DestroyWindow(hwnd); return 0;
    case WM_DESTROY: hb_win_form_end(hwnd); free(f); return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static void key_form_open(hb_win_app *a)
{
    static BOOL registered;
    key_form *f = calloc(1, sizeof(*f));
    if (!f) return;
    f->app = a;
    if (!registered) {
        WNDCLASSW wc = {0}; wc.lpfnWndProc = key_form_proc; wc.hInstance = GetModuleHandleW(NULL);
        wc.hCursor = LoadCursorW(NULL, IDC_ARROW); wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
        wc.lpszClassName = L"HarborKeyForm";
        registered = RegisterClassW(&wc) != 0 || GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
    }
    HWND hwnd;
    if (!registered || !(hwnd = CreateWindowExW(WS_EX_DLGMODALFRAME, L"HarborKeyForm",
        L"Generate SSH key", WS_CAPTION | WS_SYSMENU | WS_POPUP,
        CW_USEDEFAULT, CW_USEDEFAULT, 445, 245, a->hwnd, NULL, GetModuleHandleW(NULL), f))) {
        free(f); return;
    }
    hb_win_form_begin(hwnd); ShowWindow(hwnd, SW_SHOW); SetForegroundWindow(hwnd);
    SetFocus(f->name);
}

static void key_import_file(hb_win_app *a)
{
    OPENFILENAMEW ofn = {0};
    wchar_t path[32768] = L"";
    ofn.lStructSize = sizeof(ofn); ofn.hwndOwner = a->hwnd;
    ofn.lpstrFilter = L"SSH private keys\0All files\0\0";
    ofn.lpstrFile = path; ofn.nMaxFile = (DWORD)(sizeof(path) / sizeof(path[0]));
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetOpenFileNameW(&ofn)) return;
    int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
    char *utf8 = bytes > 0 ? malloc((size_t)bytes) : NULL;
    if (!utf8 || !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, utf8, bytes, NULL, NULL)) {
        free(utf8); MessageBoxW(a->hwnd, L"Could not convert the selected path.", L"Harbor", MB_OK | MB_ICONERROR); return;
    }
    hb_key_info info = {0};
    hb_err err = hb_key_inspect_file(utf8, NULL, &info);
    free(utf8);
    if (err == HB_OK) {
        const wchar_t *base = wcsrchr(path, L'\\');
        if (!base) base = wcsrchr(path, L'/');
        base = base ? base + 1 : path;
        char name[512];
        int name_bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, base, -1, name, sizeof(name), NULL, NULL);
        hb_obj *o = name_bytes > 0 ? hb_obj_new("key") : NULL;
        if (o) {
            hb_obj_set_str(o, "name", name);
            hb_obj_set_str(o, "kind", info.kind);
            hb_obj_set_int(o, "bits", info.bits);
            hb_obj_set_str(o, "public", info.public_line);
            hb_obj_set_str(o, "fingerprint", info.fingerprint);
            hb_obj_set_str(o, "comment", info.comment);
            hb_obj_set_str(o, "format", "openssh");
            hb_obj_set_int(o, "created", hb_now_ms());
            err = hb_vault_create_key(a->store.vault, o, info.private_text, NULL);
            hb_obj_free(o);
        } else err = HB_ERR_NOMEM;
    }
    hb_key_info_clear(&info);
    if (err != HB_OK) {
        MessageBoxW(a->hwnd, err == HB_ERR_PASSPHRASE
            ? L"This key requires a passphrase or uses an unsupported encrypted format."
            : L"Could not read or import this SSH private key.",
            L"Import key", MB_OK | MB_ICONERROR);
        return;
    }
    keys_refresh(a);
}

static BOOL path_to_utf8(const wchar_t *path, char **out)
{
    int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
    char *s = n > 0 ? malloc((size_t)n) : NULL;
    if (!s || !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, s, n, NULL, NULL)) {
        free(s); *out = NULL; return FALSE;
    }
    *out = s; return TRUE;
}

static void known_import_file(hb_win_app *a)
{
    OPENFILENAMEW ofn = {0}; wchar_t path[32768] = L""; char *utf8 = NULL;
    ofn.lStructSize = sizeof(ofn); ofn.hwndOwner = a->hwnd;
    ofn.lpstrFilter = L"OpenSSH known_hosts\0All files\0\0";
    ofn.lpstrFile = path; ofn.nMaxFile = (DWORD)(sizeof(path) / sizeof(path[0]));
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetOpenFileNameW(&ofn)) return;
    if (!path_to_utf8(path, &utf8)) return;
    hb_import_result result = {0};
    hb_err err = hb_known_import_file(a->store.vault, utf8, &result);
    free(utf8);
    wchar_t message[512];
    if (err == HB_OK)
        swprintf_s(message, 512, L"Imported %zu entries; skipped %zu duplicates or unsupported entries.",
                   result.created, result.skipped);
    else
        swprintf_s(message, 512, L"Could not import known_hosts (error %d).", (int)err);
    MessageBoxW(a->hwnd, message, L"Import known hosts", MB_OK | (err == HB_OK ? MB_ICONINFORMATION : MB_ICONERROR));
    hb_import_result_free(&result);
    if (err == HB_OK) known_refresh(a);
}

static void known_export_file(hb_win_app *a)
{
    OPENFILENAMEW ofn = {0}; wchar_t path[32768] = L"known_hosts"; char *utf8 = NULL;
    ofn.lStructSize = sizeof(ofn); ofn.hwndOwner = a->hwnd;
    ofn.lpstrFilter = L"OpenSSH known_hosts\0*.*\0\0"; ofn.lpstrFile = path;
    ofn.nMaxFile = (DWORD)(sizeof(path) / sizeof(path[0]));
    ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    ofn.lpstrDefExt = L"txt";
    if (!GetSaveFileNameW(&ofn) || !path_to_utf8(path, &utf8)) return;
    char *text = NULL; hb_err err = hb_known_export_text(a->store.vault, &text);
    if (err == HB_OK && text) {
        FILE *f = fopen(utf8, "wb");
        if (!f) err = HB_ERR_IO;
        else {
            size_t length = strlen(text);
            BOOL written = fwrite(text, 1, length, f) == length;
            BOOL closed = fclose(f) == 0;
            if (!written || !closed) err = HB_ERR_IO;
        }
    }
    free(text); free(utf8);
    MessageBoxW(a->hwnd, err == HB_OK ? L"Known hosts exported." : L"Could not export known hosts.",
        L"Export known hosts", MB_OK | (err == HB_OK ? MB_ICONINFORMATION : MB_ICONERROR));
}

static void logs_export_file(hb_win_app *a)
{
    OPENFILENAMEW ofn = {0}; wchar_t path[32768] = L"harbor-logs.csv"; char *utf8 = NULL;
    ofn.lStructSize = sizeof(ofn); ofn.hwndOwner = a->hwnd;
    ofn.lpstrFilter = L"CSV files\0*.csv\0\0"; ofn.lpstrFile = path;
    ofn.nMaxFile = (DWORD)(sizeof(path) / sizeof(path[0])); ofn.lpstrDefExt = L"csv";
    ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetSaveFileNameW(&ofn) || !path_to_utf8(path, &utf8)) return;
    char *csv = NULL; hb_err err = hb_vault_log_export_csv(a->store.vault, &csv);
    if (err == HB_OK && csv) {
        FILE *file = fopen(utf8, "wb");
        if (!file) err = HB_ERR_IO;
        else {
            size_t length = strlen(csv);
            BOOL written = fwrite(csv, 1, length, file) == length;
            BOOL closed = fclose(file) == 0;
            if (!written || !closed) err = HB_ERR_IO;
        }
    }
    free(csv); free(utf8);
    MessageBoxW(a->hwnd, err == HB_OK ? L"Connection logs exported." : L"Could not export connection logs.",
        L"Export logs", MB_OK | (err == HB_OK ? MB_ICONINFORMATION : MB_ICONERROR));
}

static void host_jumps_refresh(host_form *f, int selected)
{
    SendMessageW(f->jump_list, LB_RESETCONTENT, 0, 0);
    for (size_t i = 0; i < f->njump_ids; ++i) {
        const char *name = f->jump_ids[i];
        BOOL missing = TRUE;
        for (size_t j = 0; j < f->njump_hosts; ++j)
            if (!strcmp(hb_obj_id(f->jump_hosts[j]), f->jump_ids[i])) {
                const char *label = hb_obj_get_str(f->jump_hosts[j], "name");
                if (label && *label) name = label;
                missing = FALSE; break;
            }
        wchar_t label[256] = L"", row[320];
        MultiByteToWideChar(CP_UTF8, 0, name, -1, label, 256);
        swprintf_s(row, 320, L"%zu. %ls%ls", i + 1, missing ? L"[Unavailable] " : L"", label);
        SendMessageW(f->jump_list, LB_ADDSTRING, 0, (LPARAM)row);
    }
    if (selected >= 0) SendMessageW(f->jump_list, LB_SETCURSEL, selected, 0);
}

static void host_auth_controls(host_form *f)
{
    LRESULT mode = SendMessageW(f->auth, CB_GETCURSEL, 0, 0);
    EnableWindow(f->identity, mode == 2);
    EnableWindow(f->browse, mode == 2);
    EnableWindow(f->key, mode == 3);
}

static LRESULT CALLBACK host_form_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    host_form *f = (host_form *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        f = ((CREATESTRUCTW *)lp)->lpCreateParams;
        f->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)f);
    }
    switch (msg) {
    case WM_CREATE: {
        HINSTANCE i = GetModuleHandleW(NULL);
        int y = 20;
        const wchar_t *labels[] = { L"Name", L"Address", L"Username", L"Port" };
        HWND *edits[] = { &f->name, &f->address, &f->user, &f->port };
        int n;
        for (n = 0; n < 4; ++n) {
            CreateWindowExW(0, L"STATIC", labels[n], WS_CHILD | WS_VISIBLE,
                20, y + 5, 90, 24, hwnd, NULL, i, NULL);
            *edits[n] = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
                WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL,
                112, y, 300, 30, hwnd, (HMENU)(INT_PTR)(400 + n), i, NULL);
            SendMessageW(*edits[n], WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
            y += 46;
        }
        CreateWindowExW(0, L"STATIC", L"Authentication", WS_CHILD | WS_VISIBLE,
            20, 208, 90, 24, hwnd, NULL, i, NULL);
        f->auth = CreateWindowExW(0, L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
            112, 204, 300, 160, hwnd, (HMENU)404, i, NULL);
        const wchar_t *modes[] = {L"Keep existing configuration", L"Ask for password", L"Private key file", L"Vault key"};
        for (int m = 0; m < 4; ++m) SendMessageW(f->auth, CB_ADDSTRING, 0, (LPARAM)modes[m]);
        SendMessageW(f->auth, CB_SETCURSEL, f->id[0] ? 0 : 1, 0);
        CreateWindowExW(0, L"STATIC", L"Key file", WS_CHILD | WS_VISIBLE,
            20, 254, 90, 24, hwnd, NULL, i, NULL);
        f->identity = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL,
            112, 250, 222, 30, hwnd, (HMENU)405, i, NULL);
        f->browse = CreateWindowExW(0, L"BUTTON", L"Browse", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            340, 250, 72, 30, hwnd, (HMENU)406, i, NULL);
        CreateWindowExW(0, L"STATIC", L"Vault key", WS_CHILD | WS_VISIBLE,
            20, 300, 90, 24, hwnd, NULL, i, NULL);
        f->key = CreateWindowExW(0, L"COMBOBOX", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
            112, 296, 300, 160, hwnd, (HMENU)407, i, NULL);
        if (hb_vault_list(f->app->store.vault, "key", &f->keys, &f->nkeys) == HB_OK) {
            for (size_t k = 0; k < f->nkeys; ++k) {
                wchar_t text[512] = L"Key";
                const char *name = hb_obj_get_str(f->keys[k], "name");
                if (name) MultiByteToWideChar(CP_UTF8, 0, name, -1, text, 512);
                LRESULT index = SendMessageW(f->key, CB_ADDSTRING, 0, (LPARAM)text);
                if (index >= 0) SendMessageW(f->key, CB_SETITEMDATA, index, (LPARAM)k);
            }
        }
        HWND formatted[] = {f->auth, f->identity, f->browse, f->key};
        for (size_t c = 0; c < sizeof(formatted)/sizeof(formatted[0]); ++c)
            SendMessageW(formatted[c], WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        CreateWindowExW(0, L"STATIC", L"Jump hosts (outer to inner)", WS_CHILD | WS_VISIBLE,
            20, 338, 392, 24, hwnd, NULL, i, NULL);
        f->jump_list = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | LBS_NOTIFY,
            20, 366, 300, 90, hwnd, (HMENU)420, i, NULL);
        f->jump_pick = CreateWindowExW(0, L"COMBOBOX", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
            20, 466, 300, 160, hwnd, (HMENU)421, i, NULL);
        if (hb_vault_list(f->app->store.vault, "host", &f->jump_hosts, &f->njump_hosts) == HB_OK) {
            for (size_t j = 0; j < f->njump_hosts; ++j) {
                const char *proto = hb_obj_get_str(f->jump_hosts[j], "proto");
                if ((proto && strcmp(proto, "ssh")) || !strcmp(f->id, hb_obj_id(f->jump_hosts[j])))
                    continue;
                wchar_t label[512] = L"SSH host";
                const char *name = hb_obj_get_str(f->jump_hosts[j], "name");
                if (name) MultiByteToWideChar(CP_UTF8, 0, name, -1, label, 512);
                LRESULT index = SendMessageW(f->jump_pick, CB_ADDSTRING, 0, (LPARAM)label);
                if (index >= 0) SendMessageW(f->jump_pick, CB_SETITEMDATA, index, (LPARAM)j);
            }
        }
        const wchar_t *jump_actions[] = {L"Add", L"Remove", L"Up", L"Down"};
        const int jump_y[] = {466, 366, 396, 426};
        for (int j = 0; j < 4; ++j) {
            HWND button = CreateWindowExW(0, L"BUTTON", jump_actions[j],
                WS_CHILD | WS_VISIBLE | WS_TABSTOP, 330, jump_y[j], 82, 28,
                hwnd, (HMENU)(INT_PTR)(422 + j), i, NULL);
            SendMessageW(button, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        }
        SendMessageW(f->jump_list, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        SendMessageW(f->jump_pick, WM_SETFONT, (WPARAM)f->app->ui_font, TRUE);
        f->error = CreateWindowExW(0, L"STATIC", L"", WS_CHILD,
            20, 504, 392, 40, hwnd, NULL, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Cancel", WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            20, 556, 82, 32, hwnd, (HMENU)(INT_PTR)410, i, NULL);
        CreateWindowExW(0, L"BUTTON", L"Save host", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON,
            326, 556, 90, 32, hwnd, (HMENU)(INT_PTR)411, i, NULL);
        if (f->draft) CreateWindowExW(0, L"BUTTON", L"Connect once",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP, 190, 556, 126, 32, hwnd, (HMENU)412, i, NULL);
        if (f->id[0] || f->draft) {
            hb_obj *o = f->draft ? hb_obj_copy(f->draft) : NULL;
            if ((o || hb_vault_get(f->app->store.vault, f->id, &o) == HB_OK) && !hb_obj_tombstone(o)) {
                const char **jump_ids = NULL; size_t nj = 0;
                if (hb_obj_get_strv_checked(o, "jump", 32, &jump_ids, &nj) != HB_OK) {
                    f->jump_invalid = TRUE;
                    SetWindowTextW(f->error, L"Existing jump configuration is invalid. Repair it before editing this host.");
                    ShowWindow(f->error, SW_SHOW);
                } else {
                    for (size_t j = 0; j < nj; ++j) {
                        f->jump_ids[j] = copy_string(jump_ids[j]);
                        if (!f->jump_ids[j]) { f->jump_invalid = TRUE; break; }
                        ++f->njump_ids;
                    }
                }
                free(jump_ids);
                host_jumps_refresh(f, -1);
                const char *v;
                wchar_t text[512];
                v = hb_obj_get_str(o, "name"); if (v) { MultiByteToWideChar(CP_UTF8, 0, v, -1, text, 512); SetWindowTextW(f->name, text); }
                v = hb_obj_get_str(o, "address"); if (v) { MultiByteToWideChar(CP_UTF8, 0, v, -1, text, 512); SetWindowTextW(f->address, text); }
                v = hb_obj_get_str(o, "user"); if (v) { MultiByteToWideChar(CP_UTF8, 0, v, -1, text, 512); SetWindowTextW(f->user, text); }
                swprintf_s(text, 512, L"%lld", (long long)hb_obj_get_int(o, "port", 22));
                SetWindowTextW(f->port, text);
                v = hb_obj_get_str(o, "identity_file");
                if (v && MultiByteToWideChar(CP_UTF8, 0, v, -1, text, 512))
                    SetWindowTextW(f->identity, text);
                v = hb_obj_get_str(o, "key_id");
                for (size_t k = 0; v && k < f->nkeys; ++k)
                    if (!strcmp(v, hb_obj_id(f->keys[k]))) SendMessageW(f->key, CB_SETCURSEL, k, 0);
            }
            hb_obj_free(o);
        } else SetWindowTextW(f->port, L"22");
        host_auth_controls(f);
        return 0;
    }
    case DM_GETDEFID: return MAKELONG(411, DC_HASDEFID);
    case WM_COMMAND:
        if (LOWORD(wp) >= 422 && LOWORD(wp) <= 425 && HIWORD(wp) == BN_CLICKED) {
            int action = LOWORD(wp);
            int selected = (int)SendMessageW(f->jump_list, LB_GETCURSEL, 0, 0);
            if (action == 422) {
                LRESULT pick = SendMessageW(f->jump_pick, CB_GETCURSEL, 0, 0);
                LRESULT index = pick == CB_ERR ? CB_ERR : SendMessageW(f->jump_pick, CB_GETITEMDATA, pick, 0);
                if (index < 0 || (size_t)index >= f->njump_hosts || f->njump_ids >= 32) return 0;
                const char *id = hb_obj_id(f->jump_hosts[index]);
                for (size_t j = 0; j < f->njump_ids; ++j)
                    if (!strcmp(f->jump_ids[j], id)) return 0;
                char *copy = copy_string(id);
                if (!copy) return 0;
                selected = (int)f->njump_ids;
                f->jump_ids[f->njump_ids++] = copy;
            } else if (selected >= 0 && (size_t)selected < f->njump_ids) {
                if (action == 423) {
                    free(f->jump_ids[selected]);
                    for (size_t j = (size_t)selected + 1; j < f->njump_ids; ++j)
                        f->jump_ids[j - 1] = f->jump_ids[j];
                    --f->njump_ids;
                    if ((size_t)selected >= f->njump_ids) --selected;
                } else {
                    int next = selected + (action == 424 ? -1 : 1);
                    if (next < 0 || (size_t)next >= f->njump_ids) return 0;
                    char *temp = f->jump_ids[selected];
                    f->jump_ids[selected] = f->jump_ids[next]; f->jump_ids[next] = temp;
                    selected = next;
                }
            }
            host_jumps_refresh(f, selected); return 0;
        }
        if (LOWORD(wp) == 404 && HIWORD(wp) == CBN_SELCHANGE) {
            host_auth_controls(f); return 0;
        }
        if (LOWORD(wp) == 406) {
            wchar_t path[32768] = L"";
            OPENFILENAMEW file = {0}; file.lStructSize = sizeof(file);
            file.hwndOwner = hwnd; file.lpstrFile = path; file.nMaxFile = 32768;
            file.lpstrTitle = L"Select a private key file";
            file.lpstrFilter = L"All files\0*.*\0";
            file.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
            if (GetOpenFileNameW(&file)) SetWindowTextW(f->identity, path);
            return 0;
        }
        if (LOWORD(wp) == 410 || LOWORD(wp) == IDCANCEL) { DestroyWindow(hwnd); return 0; }
        if (LOWORD(wp) == 411 || (LOWORD(wp) == 412 && f->draft)) {
            wchar_t fields[4][512];
            char utf8[4][1024];
            int n, port;
            HWND edits[4] = { f->name, f->address, f->user, f->port };
            for (n = 0; n < 4; ++n) GetWindowTextW(edits[n], fields[n], 512);
            for (n = 0; n < 4; ++n) {
                if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, fields[n], -1, utf8[n], 1024, NULL, NULL) <= 0) {
                    SetWindowTextW(f->error, L"Text could not be converted to UTF-8."); ShowWindow(f->error, SW_SHOW); return 0;
                }
            }
            port = _wtoi(fields[3]);
            if (!utf8[0][0] || !utf8[1][0] || port < 1 || port > 65535) {
                SetWindowTextW(f->error, L"Name, address and a valid port are required."); ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj *o = f->id[0] ? NULL : f->draft ? hb_obj_copy(f->draft) : hb_obj_new("host");
            if (f->id[0]) hb_vault_get(f->app->store.vault, f->id, &o);
            if (!o || hb_obj_tombstone(o)) {
                hb_obj_free(o); SetWindowTextW(f->error, L"This host no longer exists."); ShowWindow(f->error, SW_SHOW); return 0;
            }
            LRESULT mode = SendMessageW(f->auth, CB_GETCURSEL, 0, 0);
            wchar_t identity[32768];
            char path[131072];
            if (mode == 2) {
                GetWindowTextW(f->identity, identity, 32768);
                if (!identity[0] || !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                    identity, -1, path, sizeof(path), NULL, NULL) ||
                    GetFileAttributesW(identity) == INVALID_FILE_ATTRIBUTES ||
                    (GetFileAttributesW(identity) & FILE_ATTRIBUTE_DIRECTORY)) {
                    hb_obj_free(o); SetWindowTextW(f->error, L"Select an existing private key file.");
                    ShowWindow(f->error, SW_SHOW); return 0;
                }
            }
            LRESULT selected_key = SendMessageW(f->key, CB_GETCURSEL, 0, 0);
            LRESULT key_index = selected_key == CB_ERR ? CB_ERR :
                SendMessageW(f->key, CB_GETITEMDATA, selected_key, 0);
            if (mode == 3 && (key_index < 0 || (size_t)key_index >= f->nkeys)) {
                hb_obj_free(o); SetWindowTextW(f->error, L"Select a key from the Vault.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            if (mode == 3) {
                hb_obj *current_key = NULL;
                if (hb_win_host_key(f->app->store.vault, hb_obj_id(f->keys[key_index]),
                                    &current_key) != HB_OK) {
                    hb_obj_free(o);
                    SetWindowTextW(f->error, L"The selected Vault key no longer exists. Select another key.");
                    ShowWindow(f->error, SW_SHOW); return 0;
                }
                hb_obj_free(current_key);
            }
            if (mode > 0) {
                hb_obj_set_str(o, "auth", mode == 1 ? "ask" : "key");
                hb_obj_set_str(o, "cred_id", NULL);
                hb_obj_set_str(o, "identity_file", mode == 2 ? path : NULL);
                hb_obj_set_str(o, "key_id", mode == 3 ? hb_obj_id(f->keys[key_index]) : NULL);
                hb_obj_set_str(o, "certificate_file", NULL);
            }
            hb_obj_set_str(o, "name", utf8[0]); hb_obj_set_str(o, "address", utf8[1]);
            hb_obj_set_str(o, "user", utf8[2]); hb_obj_set_int(o, "port", port);
            if (!f->id[0]) {
                hb_obj_set_str(o, "proto", "ssh"); hb_obj_set_str(o, "os", "auto");
                if (mode == 0) hb_obj_set_str(o, "auth", "ask");
            }
            if (f->jump_invalid) {
                hb_obj_free(o);
                SetWindowTextW(f->error, L"The existing jump configuration could not be loaded. It has not been overwritten.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj_set_strv(o, "jump", (const char *const *)f->jump_ids, f->njump_ids);
            /* Setters cannot report allocation failure. Check the complete
             * order before persisting, so a failed allocation cannot drop hops. */
            const char **saved_jumps = NULL; size_t saved_count = 0;
            BOOL exact = hb_obj_get_strv_checked(o, "jump", 32, &saved_jumps, &saved_count) == HB_OK &&
                saved_count == f->njump_ids;
            for (size_t j = 0; exact && j < saved_count; ++j)
                exact = !strcmp(saved_jumps[j], f->jump_ids[j]);
            free(saved_jumps);
            if (!exact) {
                hb_obj_free(o);
                SetWindowTextW(f->error, L"Could not retain the complete jump route. Retry saving.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj **route = NULL; size_t route_count = 0;
            if (hb_win_host_route(f->app->store.vault, o, &route, &route_count) != HB_OK) {
                hb_obj_free(o);
                SetWindowTextW(f->error, L"Invalid jump route. Remove unavailable hosts and check addresses and ports.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj_list_free(route, route_count);
            if (LOWORD(wp) == 412) {
                hb_win_app *app = f->app;
                BOOL has_slot=f->has_slot; hb_win_slot slot=f->slot;
                DestroyWindow(hwnd); /* restore owner before authentication UI */
                host_open_object_mode(app, o, NULL, NULL, NULL, NULL, has_slot ? &slot : NULL, NULL);
                return 0;
            }
            hb_win_host_save_result saved = hb_win_host_save(f->app->store.vault, o, mode == 1);
            if (saved == HB_WIN_HOST_SAVE_FAILED) {
                hb_obj_free(o); SetWindowTextW(f->error, L"Could not save this host. Check the vault and retry.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            /* Metadata may commit even if credential cleanup fails. */
            strncpy_s(f->id, sizeof(f->id), hb_obj_id(o), _TRUNCATE);
            if (saved == HB_WIN_HOST_PASSWORD_CLEAR_FAILED) {
                hb_obj_free(o);
                hb_win_hosts_refresh(f->app);
                SetWindowTextW(f->error, L"Host saved, but the old password could not be cleared. Retry Save host.");
                ShowWindow(f->error, SW_SHOW); return 0;
            }
            hb_obj_free(o);
            hb_win_hosts_refresh(f->app);
            DestroyWindow(hwnd);
            return 0;
        }
        break;
    case WM_CLOSE: DestroyWindow(hwnd); return 0;
    case WM_DESTROY:
        hb_win_form_end(hwnd);
        hb_obj_free(f->draft);
        hb_obj_list_free(f->keys, f->nkeys);
        hb_obj_list_free(f->jump_hosts, f->njump_hosts);
        for (size_t j = 0; j < f->njump_ids; ++j) free(f->jump_ids[j]);
        free(f);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static void host_form_open_slot(hb_win_app *a, const char *id, hb_obj *draft, const hb_win_slot *slot)
{
    static BOOL registered;
    host_form *f = calloc(1, sizeof(*f));
    if (!f) { hb_obj_free(draft); return; }
    f->app = a; f->draft = draft;
    if(slot) {f->slot=*slot;f->has_slot=TRUE;}
    if (id) strncpy_s(f->id, sizeof(f->id), id, _TRUNCATE);
    if (!registered) {
        WNDCLASSW wc = {0}; wc.lpfnWndProc = host_form_proc;
        wc.hInstance = GetModuleHandleW(NULL); wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
        wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1); wc.lpszClassName = L"HarborHostForm";
        registered = RegisterClassW(&wc) != 0;
    }
    HWND hwnd;
    if (!registered || !(hwnd = CreateWindowExW(WS_EX_DLGMODALFRAME, L"HarborHostForm",
        id ? L"Edit host" : draft ? L"Quick SSH connection" : L"New host", WS_CAPTION | WS_SYSMENU | WS_POPUP,
        CW_USEDEFAULT, CW_USEDEFAULT, 450, 640, a->hwnd, NULL,
        GetModuleHandleW(NULL), f))) { hb_obj_free(draft); free(f); return; }
    hb_win_form_begin(hwnd);
    ShowWindow(hwnd, SW_SHOW);
    SetWindowPos(hwnd, HWND_TOP, 0, 0, 450, 640, SWP_NOMOVE | SWP_SHOWWINDOW);
    SetFocus(f->name);
}

static void host_form_open(hb_win_app *a,const char *id,hb_obj *draft)
{
    host_form_open_slot(a,id,draft,NULL);
}
void hb_win_host_form_at(hb_win_app *a,hb_obj *draft,const hb_win_slot *slot)
{
    if(!hb_win_workspace_slot_valid(a->workspace,slot)) {hb_obj_free(draft);return;}
    host_form_open_slot(a,NULL,draft,slot);
}
/* Parse a target, never a shell command or local-account fallback. */
hb_obj *hb_win_quick_target(const wchar_t *wide)
{
    wchar_t clean[512];
    while(iswspace(*wide)) ++wide;
    wcsncpy_s(clean,512,wide,_TRUNCATE);
    size_t n=wcslen(clean);
    while(n && iswspace(clean[n-1])) clean[--n]=0;
    wchar_t *start=clean;
    if(!_wcsnicmp(start,L"ssh",3) && iswspace(start[3])) {
        start+=3; while(iswspace(*start)) ++start;
    }
    if(!*start) return NULL;
    int ats=0;
    for(const wchar_t *c=start;*c;++c)
        if(iswspace(*c) || iswcntrl(*c) || (*c==L'@' && ++ats>1)) return NULL;
    char input[2048],*user=NULL,*address=NULL; int port=0;
    if(!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,start,-1,input,sizeof(input),NULL,NULL) ||
       hb_ssh_parse_target(input,&user,&address,&port)!=HB_OK) {free(user);free(address);return NULL;}
    const char *part=strrchr(input,'@'); part=part?part+1:input;
    BOOL explicit_port=*part=='['?strstr(part,"]:")!=NULL:
        strchr(part,':') && strchr(part,':')==strrchr(part,':');
    wchar_t host[512];
    BOOL valid=address && *address && (!explicit_port || port>0) &&
        MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,address,-1,host,512);
    for(const wchar_t *c=host;valid && *c;++c)
        if(!iswalnum(*c) && !wcschr(L".-_:%",*c)) valid=FALSE;
    hb_obj *draft=valid?hb_obj_new("host"):NULL;
    if(draft) {
        hb_obj_set_str(draft,"name",address); hb_obj_set_str(draft,"address",address);
        hb_obj_set_str(draft,"user",user?user:""); hb_obj_set_int(draft,"port",port?port:22);
        hb_obj_set_str(draft,"proto","ssh"); hb_obj_set_str(draft,"auth","ask");
    }
    free(user); free(address); return draft;
}
static void quick_connect(hb_win_app *a)
{
    wchar_t wide[512]; GetWindowTextW(a->quick_connect,wide,512);
    if(!*wide) return;
    hb_obj *draft=hb_win_quick_target(wide);
    if(draft) host_form_open(a,NULL,draft);
    else MessageBoxW(a->hwnd,L"Enter [ssh ][user@]hostname[:port] or user@[IPv6]:port.",
        L"Invalid SSH address",MB_OK|MB_ICONWARNING);
}

static LRESULT CALLBACK quick_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                                   UINT_PTR id, DWORD_PTR data)
{
    hb_win_app *a = (hb_win_app *)data;
    if (msg == WM_KEYDOWN && wp == VK_RETURN) { quick_connect(a); return 0; }
    if (msg == WM_CHAR && wp == VK_RETURN) return 0;
    if (msg == WM_KEYDOWN && wp == VK_ESCAPE) {
        SetWindowTextW(hwnd, L"");
        hb_win_hosts_refresh(a);
        return 0;
    }
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(hwnd, quick_proc, id);
    return DefSubclassProc(hwnd, msg, wp, lp);
}

static const wchar_t *page_names[HB_WIN_PAGE_COUNT] = {
    L"Hosts", L"Sessions", L"Keychain", L"Port Forwarding", L"Snippets",
    L"Known Hosts", L"Logs", L"Shared Sessions", L"Appearance & Settings"
};
static const wchar_t *page_subtitles[HB_WIN_PAGE_COUNT] = {
    L"Manage your connections and open a secure session.",
    L"Your active local and remote sessions.", L"Encrypted SSH identities and credentials.",
    L"Manage local, remote and dynamic tunnels.", L"Reusable commands for your sessions.",
    L"Trusted server identities.", L"Connection and transfer activity.",
    L"Sessions shared with your devices and collaborators.",
    L"Choose your Harbor theme and terminal preferences."
};

static const char *page_object_type[HB_WIN_PAGE_COUNT] = {
    "host", NULL, "key", "forward", "snippet", "known", NULL, NULL, "settings"
};

static const char *object_primary_field[HB_WIN_PAGE_COUNT] = {
    "name", NULL, "name", "kind", "title", "host", NULL, NULL, NULL
};

static const char *object_secondary_field[HB_WIN_PAGE_COUNT] = {
    "address", NULL, "fingerprint", "via", "body", "fingerprint", NULL, NULL, NULL
};

static char *copy_string(const char *s)
{
    size_t n;
    char *p;
    if (!s) return NULL;
    n = strlen(s) + 1;
    p = malloc(n);
    if (p) memcpy(p, s, n);
    return p;
}

typedef struct { wchar_t *text; size_t cap, used, count; } log_text;

static bool append_log_line(const hb_log *log, void *ud)
{
    log_text *dst = ud;
    wchar_t host[256] = L"", proto[48] = L"", result[64] = L"";
    if (log->host) MultiByteToWideChar(CP_UTF8, 0, log->host, -1, host, 256);
    if (log->proto) MultiByteToWideChar(CP_UTF8, 0, log->proto, -1, proto, 48);
    if (log->result) MultiByteToWideChar(CP_UTF8, 0, log->result, -1, result, 64);
    if (dst->used + 256 >= dst->cap) return false;
    int n = swprintf_s(dst->text + dst->used, dst->cap - dst->used,
        L"  %s  ·  %s  ·  %s  ·  %lld s\r\n", host, proto, result,
        (long long)log->duration_s);
    if (n < 0) return false;
    dst->used += (size_t)n;
    dst->count++;
    return true;
}

static BOOL append_vault_rows(hb_win_app *a, wchar_t *out, size_t cap)
{
    const char *type = page_object_type[a->page];
    const char *primary = object_primary_field[a->page];
    const char *secondary = object_secondary_field[a->page];
    hb_obj **items = NULL;
    size_t count = 0, i, used = 0;
    if (!type || !primary) return FALSE;
    if (hb_vault_list(a->store.vault, type, &items, &count) != HB_OK) return TRUE;
    for (i = 0; i < count && used + 4 < cap; ++i) {
        const char *p = hb_obj_get_str(items[i], primary);
        const char *s = secondary ? hb_obj_get_str(items[i], secondary) : NULL;
        wchar_t wp[256] = L"", ws[512] = L"", row[800];
        if (p) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, p, -1, wp, 256);
        if (s) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, ws, 512);
        if (ws[0]) swprintf_s(row, 800, L"  %s    %s", wp, ws);
        else swprintf_s(row, 800, L"  %s", wp);
        int n = swprintf_s(out + used, cap - used, L"%s\r\n", row);
        if (n < 0) break;
        used += (size_t)n;
    }
    hb_obj_list_free(items, count);
    if (!count && used + 30 < cap)
        swprintf_s(out + used, cap - used, L"  No items yet.");
    return TRUE;
}

static void render_logs(hb_win_app *a, wchar_t *body, size_t cap)
{
    log_text dst = { body, cap, 0, 0 };
    int header = swprintf_s(body, cap, L"%s\r\n\r\n", page_subtitles[a->page]);
    if (header < 0) return;
    dst.used = (size_t)header;
    if (hb_vault_log_foreach(a->store.vault, NULL, true, append_log_line, &dst) != HB_OK)
        swprintf_s(body, cap, L"%s\r\n\r\nUnable to read connection logs.", page_subtitles[a->page]);
    else if (!dst.count)
        swprintf_s(body + dst.used, cap - dst.used, L"  No connection logs yet.");
}

static void render_settings(hb_win_app *a, wchar_t *body, size_t cap)
{
    hb_obj *settings = NULL;
    const char *theme = "harbor", *ui_theme = "system", *font = "Monospace";
    int64_t font_size = 13, scrollback = 10000;
    if (hb_vault_settings(a->store.vault, &settings) == HB_OK && settings) {
        const char *v = hb_obj_get_str(settings, "theme"); if (v) theme = v;
        v = hb_obj_get_str(settings, "ui_theme"); if (v) ui_theme = v;
        v = hb_obj_get_str(settings, "font_family"); if (v) font = v;
        font_size = hb_obj_get_int(settings, "font_size", font_size);
        scrollback = hb_obj_get_int(settings, "scrollback", scrollback);
    }
    wchar_t wtheme[128] = L"harbor", wui[128] = L"system", wfont[128] = L"Monospace";
    MultiByteToWideChar(CP_UTF8, 0, theme, -1, wtheme, 128);
    MultiByteToWideChar(CP_UTF8, 0, ui_theme, -1, wui, 128);
    MultiByteToWideChar(CP_UTF8, 0, font, -1, wfont, 128);
    swprintf_s(body, cap,
        L"%s\r\n\r\n  UI theme: %s\r\n  Terminal theme: %s\r\n"
        L"  Font: %s, %lld pt\r\n  Scrollback: %lld lines\r\n\r\n"
        L"Appearance editing and terminal rendering preferences will be available in the Win32 settings form.",
        page_subtitles[a->page], wui, wtheme, wfont,
        (long long)font_size, (long long)scrollback);
    hb_obj_free(settings);
}

static HWND make_control(HWND parent, const wchar_t *klass, const wchar_t *text,
                         DWORD style, int x, int y, int w, int h, int id)
{
    if (!_wcsicmp(klass, L"BUTTON")) style = (style & ~BS_TYPEMASK) | BS_OWNERDRAW | WS_TABSTOP;
    HWND c = CreateWindowExW(0, klass, text,
        WS_CHILD | WS_VISIBLE | style, x, y, w, h, parent,
        (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
    return c;
}

static void navigation_cancel(hb_win_app *a)
{
    HWND button=a->navigation_space;
    a->navigation_space=NULL;
    if(IsWindow(button)) SendMessageW(button,BM_SETSTATE,FALSE,0);
}
static void navigation_layout(hb_win_app *a)
{
    if(!a->navigation || a->navigation_layout) return;
    a->navigation_layout=TRUE;
    RECT r; GetClientRect(a->navigation,&r);
    SCROLLINFO scroll={sizeof(scroll),SIF_RANGE|SIF_PAGE|SIF_POS,0,
        HB_WIN_PAGE_COUNT*44-7,(UINT)(r.bottom>0?r.bottom:1),a->navigation_scroll,0};
    SetScrollInfo(a->navigation,SB_VERT,&scroll,TRUE);
    scroll.fMask=SIF_POS; GetScrollInfo(a->navigation,SB_VERT,&scroll);
    a->navigation_scroll=scroll.nPos;
    GetClientRect(a->navigation,&r); /* a scrollbar can change the client width */
    for(int i=0;i<HB_WIN_PAGE_COUNT;++i)
        MoveWindow(GetDlgItem(a->navigation,100+i),12,i*44-scroll.nPos,
            r.right>24?r.right-24:1,38,TRUE);
    a->navigation_layout=FALSE;
}
static void navigation_reveal(hb_win_app *a,HWND button)
{
    int index=GetDlgCtrlID(button)-100;
    if(index<0 || index>=HB_WIN_PAGE_COUNT) return;
    RECT r; GetClientRect(a->navigation,&r);
    int top=index*44,bottom=top+38;
    if(top<a->navigation_scroll) a->navigation_scroll=top;
    else if(bottom>a->navigation_scroll+r.bottom) a->navigation_scroll=bottom-r.bottom;
    navigation_layout(a);
}
static BOOL navigation_ready(hb_win_app *a,HWND button)
{
    int id=GetDlgCtrlID(button);
    return id>=100 && id<100+HB_WIN_PAGE_COUNT && GetDlgItem(a->navigation,id)==button &&
        IsWindowEnabled(a->hwnd) && IsWindowEnabled(a->sidebar) && IsWindowEnabled(a->navigation) &&
        IsWindowVisible(button) && IsWindowEnabled(button);
}
static LRESULT CALLBACK navigation_button_proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,
                                               UINT_PTR id,DWORD_PTR data)
{
    hb_win_app *a=(hb_win_app *)data;
    if(msg==WM_LBUTTONDOWN) navigation_cancel(a);
    if(msg==WM_SETFOCUS) navigation_reveal(a,hwnd);
    if(msg==WM_KILLFOCUS || msg==WM_CANCELMODE || msg==WM_NCDESTROY ||
       (msg==WM_ENABLE && !wp) || (msg==WM_SHOWWINDOW && !wp)) {
        if(a->navigation_space==hwnd) navigation_cancel(a);
    }
    if(msg==BM_CLICK && !navigation_ready(a,hwnd)) return 0;
    if(msg==WM_KEYDOWN && (wp==VK_RETURN || wp==VK_SPACE)) {
        if(GetKeyState(VK_CONTROL)<0 || GetKeyState(VK_MENU)<0 || GetKeyState(VK_SHIFT)<0 ||
           GetFocus()!=hwnd || !navigation_ready(a,hwnd)) return 0;
        if(!(lp&(1L<<30))) {
            if(wp==VK_RETURN) SendMessageW(hwnd,BM_CLICK,0,0);
            else {navigation_cancel(a);a->navigation_space=hwnd;SendMessageW(hwnd,BM_SETSTATE,TRUE,0);}
        }
        return 0;
    }
    if(msg==WM_KEYUP && wp==VK_SPACE) {
        BOOL activate=a->navigation_space==hwnd && GetFocus()==hwnd && navigation_ready(a,hwnd) &&
            GetKeyState(VK_CONTROL)>=0 && GetKeyState(VK_MENU)>=0 && GetKeyState(VK_SHIFT)>=0;
        navigation_cancel(a);
        if(activate) SendMessageW(hwnd,BM_CLICK,0,0);
        return 0;
    }
    if(msg==WM_CHAR && (wp==VK_RETURN || wp==VK_SPACE)) return 0;
    if(msg==WM_NCDESTROY) RemoveWindowSubclass(hwnd,navigation_button_proc,id);
    return DefSubclassProc(hwnd,msg,wp,lp);
}
/* Use native Tab ordering for the shell and its sidebar. Dedicated session,
 * file and forwarding controls keep their own traversal and input semantics. */
BOOL hb_win_navigation_key(hb_win_app *a,MSG *msg)
{
    if(msg->message!=WM_KEYDOWN || GetAncestor(msg->hwnd,GA_ROOT)!=a->hwnd ||
       !IsWindowEnabled(a->hwnd) || GetKeyState(VK_CONTROL)<0 || GetKeyState(VK_MENU)<0) return FALSE;
    BOOL nav=GetParent(msg->hwnd)==a->navigation;
    BOOL main=GetParent(msg->hwnd)==a->hwnd || msg->hwnd==a->hwnd;
    if(!nav && !main) return FALSE;
    BOOL shift=GetKeyState(VK_SHIFT)<0;
    if(msg->wParam==VK_TAB) {
        if(!nav && a->page==HB_WIN_FORWARD &&
           !(msg->hwnd==a->quick_connect && shift)) return FALSE;
        HWND next=GetNextDlgTabItem(a->hwnd,msg->hwnd==a->hwnd?NULL:msg->hwnd,shift);
        if(next) {
            SendMessageW(a->hwnd,WM_CHANGEUISTATE,MAKEWPARAM(UIS_CLEAR,UISF_HIDEFOCUS),0);
            SetFocus(next);
        }
        return TRUE;
    }
    if(!nav && !shift && msg->wParam==VK_RETURN) {
        wchar_t cls[32]; GetClassNameW(msg->hwnd,cls,32);
        if(!_wcsicmp(cls,L"BUTTON") && IsWindowVisible(msg->hwnd) && IsWindowEnabled(msg->hwnd)) {
            if(!(msg->lParam&(1L<<30))) {
                a->command_release_key=VK_RETURN;
                SendMessageW(msg->hwnd,BM_CLICK,0,0);
            }
            return TRUE;
        }
    }
    return FALSE;
}
static LRESULT CALLBACK sidebar_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                                     UINT_PTR id, DWORD_PTR data)
{
    (void)id;
    hb_win_app *a = (hb_win_app *)data;
    if((msg==WM_SHOWWINDOW || msg==WM_ENABLE) && !wp) navigation_cancel(a);
    if(hwnd==a->navigation) {
        if(msg==WM_SIZE) {navigation_layout(a);return 0;}
        if(msg==WM_VSCROLL || msg==WM_MOUSEWHEEL) {
            RECT r; GetClientRect(hwnd,&r);
            int page=r.bottom>44?r.bottom-44:44;
            if(msg==WM_MOUSEWHEEL) a->navigation_scroll-=GET_WHEEL_DELTA_WPARAM(wp)/WHEEL_DELTA*44*3;
            else switch(LOWORD(wp)) {
            case SB_LINEUP: a->navigation_scroll-=44; break;
            case SB_LINEDOWN: a->navigation_scroll+=44; break;
            case SB_PAGEUP: a->navigation_scroll-=page; break;
            case SB_PAGEDOWN: a->navigation_scroll+=page; break;
            case SB_TOP: a->navigation_scroll=0; break;
            case SB_BOTTOM: a->navigation_scroll=HB_WIN_PAGE_COUNT*44; break;
            case SB_THUMBPOSITION: case SB_THUMBTRACK: {
                SCROLLINFO scroll={sizeof(scroll),SIF_TRACKPOS,0,0,0,0,0};
                GetScrollInfo(hwnd,SB_VERT,&scroll); a->navigation_scroll=scroll.nTrackPos; break;
            }
            }
            navigation_layout(a); return 0;
        }
    }
    LRESULT result;
    if (hb_win_theme_message(a, hwnd, msg, wp, lp, &result)) return result;
    if (msg == WM_COMMAND) return SendMessageW(GetParent(hwnd), msg, wp, lp);
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(hwnd, sidebar_proc, 1);
    return DefSubclassProc(hwnd, msg, wp, lp);
}

static void host_list_clear(hb_win_app *a)
{
    LRESULT n = SendMessageW(a->host_list, LB_GETCOUNT, 0, 0);
    while (n-- > 0) {
        LRESULT data = SendMessageW(a->host_list, LB_GETITEMDATA, n, 0);
        if (data != LB_ERR) free((void *)(INT_PTR)data);
    }
    SendMessageW(a->host_list, LB_RESETCONTENT, 0, 0);
}

static BOOL host_matches(const hb_obj *host, const wchar_t *filter)
{
    const char *fields[] = { "name", "address", "user", "group", NULL };
    size_t i;
    if (!filter || !filter[0]) return TRUE;
    for (i = 0; fields[i]; ++i) {
        const char *s = hb_obj_get_str(host, fields[i]);
        wchar_t value[512];
        if (!s) continue;
        if (MultiByteToWideChar(CP_UTF8, 0, s, -1, value, 512) <= 0) continue;
        if (FindNLSStringEx(LOCALE_NAME_INVARIANT, FIND_FROMSTART | NORM_IGNORECASE,
                            value, -1, filter, -1, NULL, NULL, NULL, 0) >= 0) return TRUE;
    }
    return FALSE;
}

static void object_list_clear(HWND list)
{
    LRESULT n = SendMessageW(list, LB_GETCOUNT, 0, 0);
    while (n-- > 0) {
        LRESULT data = SendMessageW(list, LB_GETITEMDATA, n, 0);
        if (data != LB_ERR) free((void *)(INT_PTR)data);
    }
    SendMessageW(list, LB_RESETCONTENT, 0, 0);
}

void hb_win_hosts_refresh(hb_win_app *a)
{
    hb_win_new_tabs_refresh(a);
    hb_obj **hosts = NULL;
    size_t count = 0, i;
    wchar_t filter[512] = L"";
    GetWindowTextW(a->quick_connect, filter, 512);
    host_list_clear(a);
    if (hb_vault_list(a->store.vault, "host", &hosts, &count) != HB_OK) return;
    for (i = 0; i < count; ++i) {
        if (!host_matches(hosts[i], filter)) continue;
        const char *name = hb_obj_get_str(hosts[i], "name");
        const char *address = hb_obj_get_str(hosts[i], "address");
        wchar_t wname[256] = L"Host", waddress[512] = L"", line[800];
        int index;
        if (name) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, wname, 256);
        if (address) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, address, -1, waddress, 512);
        swprintf_s(line, 800, L"%s    %s", wname, waddress);
        index = (int)SendMessageW(a->host_list, LB_ADDSTRING, 0, (LPARAM)line);
        if (index != LB_ERR && index != LB_ERRSPACE) {
            const char *id = hb_obj_id(hosts[i]);
            char *copy = copy_string(id);
            if (copy) SendMessageW(a->host_list, LB_SETITEMDATA, index, (LPARAM)copy);
        }
    }
    hb_obj_list_free(hosts, count);
}

static void host_connect(hb_win_app *a)
{
    LRESULT selected = SendMessageW(a->host_list, LB_GETCURSEL, 0, 0);
    if (selected == LB_ERR) return;
    const char *id = (const char *)SendMessageW(a->host_list, LB_GETITEMDATA, selected, 0);
    hb_obj *host = NULL;
    if (!id || hb_vault_get(a->store.vault, id, &host) != HB_OK) return;
    host_open_object(a, host);
}

typedef struct {
    hb_obj *key;
    char *entered_user, *private_key, *passphrase, *password;
} host_hop_context;

static void host_hop_clear(host_hop_context *c)
{
    hb_obj_free(c->key);
    hb_secret_free(c->entered_user); hb_secret_free(c->private_key);
    hb_secret_free(c->passphrase); hb_secret_free(c->password);
}

static BOOL host_prepare_hop(hb_win_app *a, hb_obj *host, hb_ssh_hop *hop,
                              host_hop_context *c)
{
    wchar_t question[768], label[256] = L"SSH host";
    const char *name = hb_obj_get_str(host, "name");
    if (name) MultiByteToWideChar(CP_UTF8, 0, name, -1, label, 256);
    swprintf_s(question, 768, L"Username for %ls", label);
    const char *user = hb_obj_get_str(host, "user");
    if (!user || !user[0]) {
        c->entered_user = hb_win_prompt(a->hwnd, L"SSH username", question, FALSE);
        user = c->entered_user;
    }
    if (!user || !user[0]) { return FALSE; }
    hop->host = hb_obj_get_str(host, "address");
    hop->port = (int)hb_obj_get_int(host, "port", 22);
    hop->user = user;
    hop->label = hb_obj_get_str(host, "name");
    const char *id = hb_obj_id(host);
    const char *auth = hb_obj_get_str(host, "auth");

    hop->auth = HB_SSH_AUTH_PASSWORD;
    if (auth && (!strcmp(auth, "key") || !strcmp(auth, "cert"))) {
        const char *key_id = hb_obj_get_str(host, "key_id");
        if (key_id && *key_id) {
            if (hb_win_host_key(a->store.vault, key_id, &c->key) != HB_OK) {
                MessageBoxW(a->hwnd, L"The selected Vault key is unavailable. Edit the host to choose a valid key.",
                    L"SSH key", MB_OK | MB_ICONERROR);
                return FALSE;
            }
            /* A normal Yes/No dialog is not a biometric gate. Never read the
             * private key while Windows system verification is unavailable. */
            if (hb_obj_get_bool(c->key, "confirm", false)) {
                MessageBoxW(a->hwnd,
                    L"This key requires system verification, which is not supported by this Windows client yet.",
                    L"SSH key verification", MB_OK | MB_ICONWARNING);
                return FALSE;
            }
            c->private_key = hb_vault_get_secret(a->store.vault, key_id, "private");
            if (!c->private_key || !*c->private_key) {
                MessageBoxW(a->hwnd, L"The selected Vault key has no readable private key.",
                    L"SSH key", MB_OK | MB_ICONERROR);

                return FALSE;
            }
            c->passphrase = hb_vault_get_secret(a->store.vault, key_id, "passphrase");
            hop->certificate = hb_obj_get_str(c->key, "certificate");
        }
        hop->auth = HB_SSH_AUTH_KEY;
        hop->privkey = c->private_key;
        hop->passphrase = c->passphrase;
        hop->identity_file = c->key ? NULL : hb_obj_get_str(host, "identity_file");
        hop->certificate_file = hb_obj_get_str(host, "certificate_file");
        if (!c->private_key && (!hop->identity_file || !*hop->identity_file)) {
            MessageBoxW(a->hwnd, L"The selected key is unavailable.", L"Harbor", MB_OK | MB_ICONERROR);

            return FALSE;
        }
    } else if (auth && !strcmp(auth, "none")) hop->auth = HB_SSH_AUTH_NONE;
    else if (auth && !strcmp(auth, "agent")) {
        MessageBoxW(a->hwnd, L"SSH agent authentication is not configured in this interface yet.", L"Harbor", MB_OK);
        return FALSE;
    } else if (!auth || strcmp(auth, "ask")) {
        if (!auth || !strcmp(auth, "auto")) {
            hop->auth = HB_SSH_AUTH_AUTO;
            hop->identity_file = hb_obj_get_str(host, "identity_file");
            hop->certificate_file = hb_obj_get_str(host, "certificate_file");
        }
        c->password = hb_vault_get_host_password(a->store.vault, id);
        hop->password = c->password;
    }
    return TRUE;
}

/* Saved hosts, SFTP and temporary drafts share routing and credentials. */
static void host_open_object_mode(hb_win_app *a, hb_obj *host, HWND terminal, hb_session **session, const hb_pf_rule *rule, char **error, const hb_win_slot *slot, const hb_win_tab_source *copy)
{
    if(copy && !hb_win_workspace_copy_valid(copy)) {hb_obj_free(host);return;}
    if(slot && !hb_win_workspace_slot_valid(a->workspace,slot)) {hb_obj_free(host);return;}
    hb_obj **route = NULL;
    size_t count = 0;
    if (hb_win_host_route(a->store.vault, host, &route, &count) != HB_OK) {
        MessageBoxW(a->hwnd, L"The SSH route is invalid. Check the target and jump hosts for missing, deleted or duplicate entries.",
            L"SSH route", MB_OK | MB_ICONERROR);
        hb_obj_free(host); return;
    }
    hb_ssh_hop *hops = calloc(count, sizeof(*hops));
    host_hop_context *contexts = calloc(count, sizeof(*contexts));
    char *known = NULL;
    const char **lines = NULL;
    if (!hops || !contexts) {
        MessageBoxW(a->hwnd, L"Could not allocate the SSH route.", L"SSH", MB_OK | MB_ICONERROR);
        goto cleanup;
    }
    for (size_t i = 0; i < count; ++i)
        if (!host_prepare_hop(a, route[i], &hops[i], &contexts[i])) goto cleanup;
    if(slot && !hb_win_workspace_slot_valid(a->workspace,slot)) goto cleanup;
    if(copy && !hb_win_workspace_copy_valid(copy)) goto cleanup;
    hb_ssh_opts options = {0};
    options.target = hops[count - 1];
    options.jumps = hops;
    options.njumps = count - 1;
    options.keepalive_s = (int)hb_obj_get_int(host, "keepalive", 30);
    if (hb_known_export_text(a->store.vault, &known) != HB_OK) {
        MessageBoxW(a->hwnd, L"Could not read trusted host keys.", L"Harbor", MB_OK | MB_ICONERROR);
    } else {
        size_t line_count = 0;
        for (char *c = known; c && *c; ++c) if (*c == '\n') ++line_count;
        lines = calloc(line_count + 1, sizeof(*lines));
        if (lines) {
            char *state = NULL;
            char *line = strtok_s(known, "\n", &state);
            while (line) {
                lines[options.nknown++] = line;
                line = strtok_s(NULL, "\n", &state);
            }
            options.known_lines = lines;
            /* Retain only the nonsecret host configuration. Passwords and
             * private-key text are fetched afresh on each explicit reconnect. */
            if (contexts[count - 1].entered_user)
                hb_obj_set_str(host, "user", contexts[count - 1].entered_user);
            if (session) *session = rule ? hb_session_new_forward(&options,rule,NULL,error) : hb_session_new_sftp(&options);
            else if (copy) hb_win_ssh_copy(a, &options, host, copy);
            else if (terminal) hb_win_ssh_restart(terminal, &options, host);
            else if (slot) hb_win_ssh_open_at(a, &options, host, slot);
            else hb_win_ssh_open(a->hwnd, a->ui_font, a->store.vault, &options, host);
        } else {
            MessageBoxW(a->hwnd, L"Could not prepare trusted host keys. Retry the connection.",
                L"SSH", MB_OK | MB_ICONERROR);
        }
    }
cleanup:
    free(lines); free(known);
    if (contexts) for (size_t i = 0; i < count; ++i) host_hop_clear(&contexts[i]);
    free(contexts); free(hops);
    hb_obj_list_free(route, count);
    hb_obj_free(host);
}

static void host_open_object_at(hb_win_app *a, hb_obj *host, HWND terminal)
{
    host_open_object_mode(a, host, terminal, NULL, NULL, NULL, NULL, NULL);
}

void hb_win_host_open_at(hb_win_app *app, const char *id, const hb_win_slot *slot)
{
    hb_obj *host = NULL;
    if (!hb_win_workspace_slot_valid(app->workspace, slot)) return;
    if (!id || hb_vault_get(app->store.vault, id, &host) != HB_OK || !host || hb_obj_tombstone(host)) {
        hb_obj_free(host);
        MessageBoxW(app->hwnd, L"This host is unavailable. Choose another host.",
            L"Workspace", MB_OK | MB_ICONERROR);
        return;
    }
    const char *proto = hb_obj_get_str(host, "proto");
    if (proto && !strcmp(proto, "local")) {
        hb_obj_free(host); hb_win_local_open_at(app, slot); return;
    }
    if (proto && *proto && strcmp(proto, "ssh")) { hb_obj_free(host); return; }
    host_open_object_mode(app, host, NULL, NULL, NULL, NULL, slot, NULL);
}

hb_session *hb_win_host_sftp(hb_win_app *app, const char *id)
{
    hb_obj *host = NULL;
    if (hb_vault_get(app->store.vault, id, &host) != HB_OK || !host || hb_obj_tombstone(host)) {
        hb_obj_free(host);
        MessageBoxW(app->hwnd, L"This host is unavailable. Choose another host.", L"SFTP", MB_OK | MB_ICONERROR);
        return NULL;
    }
    hb_session *session = NULL;
    host_open_object_mode(app, host, NULL, &session, NULL, NULL, NULL, NULL);
    return session;
}

hb_session *hb_win_host_forward(hb_win_app *app, const char *id, const hb_pf_rule *rule, char **error)
{
    if (error) *error=NULL;
    hb_obj *host=NULL;
    if (!id || hb_vault_get(app->store.vault,id,&host)!=HB_OK || !host || hb_obj_tombstone(host)) {
        hb_obj_free(host); return NULL;
    }
    hb_session *session=NULL;
    host_open_object_mode(app,host,NULL,&session,rule,error,NULL, NULL);
    return session;
}

void hb_win_host_duplicate(hb_win_app *app,hb_obj *host,const hb_win_tab_source *source)
{
    hb_obj *latest=NULL;
    hb_err err=hb_vault_get(app->store.vault,hb_obj_id(host),&latest);
    if(err==HB_OK) {
        hb_obj_free(host);host=latest;
        if(hb_obj_tombstone(host)) {
            hb_obj_free(host);
            MessageBoxW(app->hwnd,L"This host was deleted. Select another host to connect.",
                L"Duplicate tab",MB_OK|MB_ICONINFORMATION);
            return;
        }
    } else if(err!=HB_ERR_NOT_FOUND) {
        hb_obj_free(host);
        MessageBoxW(app->hwnd,L"Could not read the host configuration.",
            L"Duplicate tab",MB_OK|MB_ICONERROR);
        return;
    }
    const char *proto=hb_obj_get_str(host,"proto");
    if(proto && *proto && strcmp(proto,"ssh")) {
        hb_obj_free(host);
        MessageBoxW(app->hwnd,L"This host is no longer an SSH host.",
            L"Duplicate tab",MB_OK|MB_ICONINFORMATION);
        return;
    }
    host_open_object_mode(app,host,NULL,NULL,NULL,NULL,NULL,source);
}

void hb_win_host_reconnect(HWND owner, HWND terminal, hb_obj *source)
{
    hb_win_app *app = (hb_win_app *)GetWindowLongPtrW(owner, GWLP_USERDATA);
    if (!app || !source) { hb_obj_free(source); return; }
    hb_obj *latest = NULL;
    hb_err err = hb_vault_get(app->store.vault, hb_obj_id(source), &latest);
    if (err == HB_OK) {
        hb_obj_free(source); source = latest;
        if (hb_obj_tombstone(source)) {
            hb_obj_free(source);
            MessageBoxW(owner, L"This host was deleted. Select another host to connect.",
                L"Reconnect", MB_OK | MB_ICONINFORMATION);
            return;
        }
    } else if (err != HB_ERR_NOT_FOUND) {
        hb_obj_free(source);
        MessageBoxW(owner, L"Could not read the host configuration.", L"Reconnect", MB_OK | MB_ICONERROR);
        return;
    }
    host_open_object_at(app, source, terminal);
}

static void keys_refresh(hb_win_app *a)
{
    hb_obj **items = NULL;
    size_t count = 0, i;
    object_list_clear(a->key_list);
    if (hb_vault_list(a->store.vault, "key", &items, &count) != HB_OK) return;
    for (i = 0; i < count; ++i) {
        const char *name = hb_obj_get_str(items[i], "name");
        const char *kind = hb_obj_get_str(items[i], "kind");
        const char *fp = hb_obj_get_str(items[i], "fingerprint");
        wchar_t wn[256] = L"Key", wk[64] = L"", wf[256] = L"", row[600];
        if (name) MultiByteToWideChar(CP_UTF8, 0, name, -1, wn, 256);
        if (kind) MultiByteToWideChar(CP_UTF8, 0, kind, -1, wk, 64);
        if (fp) MultiByteToWideChar(CP_UTF8, 0, fp, -1, wf, 256);
        swprintf_s(row, 600, L"%s    %s    %s", wn, wk, wf);
        LRESULT index = SendMessageW(a->key_list, LB_ADDSTRING, 0, (LPARAM)row);
        if (index != LB_ERR && index != LB_ERRSPACE) {
            char *id = copy_string(hb_obj_id(items[i]));
            if (id) SendMessageW(a->key_list, LB_SETITEMDATA, index, (LPARAM)id);
        }
    }
    hb_obj_list_free(items, count);
}

static void snippets_refresh(hb_win_app *a)
{
    hb_obj **items = NULL; size_t count = 0, i;
    object_list_clear(a->snippet_list);
    if (hb_vault_list(a->store.vault, "snippet", &items, &count) != HB_OK) return;
    for (i = 0; i < count; ++i) {
        const char *title = hb_obj_get_str(items[i], "title");
        const char *scope = hb_obj_get_str(items[i], "scope");
        wchar_t wt[256] = L"Snippet", ws[128] = L"", row[400];
        if (title) MultiByteToWideChar(CP_UTF8, 0, title, -1, wt, 256);
        if (scope) MultiByteToWideChar(CP_UTF8, 0, scope, -1, ws, 128);
        swprintf_s(row, 400, L"%s    %s", wt, ws);
        LRESULT index = SendMessageW(a->snippet_list, LB_ADDSTRING, 0, (LPARAM)row);
        if (index != LB_ERR && index != LB_ERRSPACE) {
            char *id = copy_string(hb_obj_id(items[i]));
            if (id) SendMessageW(a->snippet_list, LB_SETITEMDATA, index, (LPARAM)id);
        }
    }
    hb_obj_list_free(items, count);
}

static void known_refresh(hb_win_app *a)
{
    hb_obj **items = NULL; size_t count = 0, i;
    object_list_clear(a->known_list);
    if (hb_vault_list(a->store.vault, "known", &items, &count) != HB_OK) return;
    for (i = 0; i < count; ++i) {
        const char *host = hb_obj_get_str(items[i], "host");
        const char *type = hb_obj_get_str(items[i], "keytype");
        const char *fp = hb_obj_get_str(items[i], "fingerprint");
        wchar_t wh[256] = L"", wt[80] = L"", wf[256] = L"", row[640];
        if (host) MultiByteToWideChar(CP_UTF8, 0, host, -1, wh, 256);
        if (type) MultiByteToWideChar(CP_UTF8, 0, type, -1, wt, 80);
        if (fp) MultiByteToWideChar(CP_UTF8, 0, fp, -1, wf, 256);
        swprintf_s(row, 640, L"%s:%lld    %s    %s", wh,
            (long long)hb_obj_get_int(items[i], "port", 22), wt, wf);
        LRESULT index = SendMessageW(a->known_list, LB_ADDSTRING, 0, (LPARAM)row);
        if (index != LB_ERR && index != LB_ERRSPACE) {
            char *id = copy_string(hb_obj_id(items[i]));
            if (id) SendMessageW(a->known_list, LB_SETITEMDATA, index, (LPARAM)id);
        }
    }
    hb_obj_list_free(items, count);
}

/* Native command palette. Results own stable identities; mouse press/release
 * is bound to the current filter generation, never an old row index. */
enum { PAL_QUERY=900, PAL_RESULTS, PAL_EMPTY };
enum { PAL_HOST, PAL_PAGE, PAL_SNIPPET, PAL_COMMAND, PAL_WORKSPACE };
typedef struct {
    int kind, command, score;
    wchar_t *title, *subtitle;
    char id[37], *snapshot;
} palette_item;
typedef struct {
    hb_win_app *app;
    HWND hwnd, query, results, empty, previous;
    DWORD selection_start, selection_end;
    BOOL previous_edit, composing, *attached;
    palette_item *items[9], *pressed;
    int count;
    uint64_t generation, pressed_generation;
    hb_win_input_target target;
    hb_win_workspace_target workspace_target;
} command_palette;
static void palette_toggle(hb_win_app *a);
static void palette_dispatch(command_palette *p);

static wchar_t *pal_wide(const char *s)
{
    if (!s) s = "";
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
    wchar_t *w = n ? malloc((size_t)n * sizeof(*w)) : NULL;
    if (w) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, n);
    return w;
}
static wchar_t *pal_fold(const wchar_t *s)
{
    if (!*s) return _wcsdup(L"");
    int n = LCMapStringEx(LOCALE_NAME_INVARIANT, LCMAP_LOWERCASE, s, -1, NULL, 0, NULL, NULL, 0);
    wchar_t *w = n ? malloc((size_t)n * sizeof(*w)) : NULL;
    if (w) LCMapStringEx(LOCALE_NAME_INVARIANT, LCMAP_LOWERCASE, s, -1, w, n, NULL, NULL, 0);
    return w;
}
static unsigned pal_scalar(const wchar_t **s)
{
    unsigned ch = (unsigned)*(*s)++;
    if (ch >= 0xd800 && ch <= 0xdbff && **s >= 0xdc00 && **s <= 0xdfff)
        ch = 0x10000 + ((ch - 0xd800) << 10) + (unsigned)*(*s)++ - 0xdc00;
    return ch;
}
static int pal_score(const wchar_t *query, const wchar_t *title, const wchar_t *keywords)
{
    if (!*query) return 0;
    wchar_t *t = pal_fold(title), *k = pal_fold(keywords);
    int score = -1;
    if (t && k) {
        const wchar_t *match = wcsstr(t, query);
        if (match) score = match == t ? 0 : 1;
        else if (wcsstr(k, query)) score = 2;
        else {
            const wchar_t *q = query;
            const wchar_t *parts[] = {t, k};
            for (size_t i = 0; i < 2 && *q; ++i) {
                const wchar_t *s = parts[i];
                while (*s && *q) {
                    const wchar_t *next = q;
                    unsigned want = pal_scalar(&next);
                    if (pal_scalar(&s) == want) q = next;
                }
            }
            if (!*q) score = 3;
        }
    }
    free(t); free(k); return score;
}
int hb_win_search_score(const wchar_t *query,const wchar_t *title,const wchar_t *keywords)
{
    wchar_t *folded=pal_fold(query);
    int score=folded?pal_score(folded,title,keywords):-1;
    free(folded); return score;
}
static void pal_snapshot_free(char *snapshot)
{
    /* hb_obj_to_json / strdup use malloc, not the secure-string allocator. */
    if (snapshot) { SecureZeroMemory(snapshot, strlen(snapshot)); free(snapshot); }
}
static void pal_item_free(palette_item *item)
{
    if (!item) return;
    free(item->title); free(item->subtitle); pal_snapshot_free(item->snapshot); free(item);
}
static void pal_offer(command_palette *p, const wchar_t *query, int kind, int command,
                      const wchar_t *title, const wchar_t *subtitle, const wchar_t *keywords, hb_obj *object)
{
    if (!title || !subtitle || !keywords) return;
    int score = pal_score(query, title, keywords), at = 0;
    if (score < 0) return;
    while (at < p->count && p->items[at]->score <= score) ++at;
    if (at == 9) return;
    palette_item *item = calloc(1, sizeof(*item));
    if (!item) return;
    item->kind = kind; item->command = command; item->score = score;
    item->title = _wcsdup(title); item->subtitle = _wcsdup(subtitle);
    if (object) {
        strcpy_s(item->id, sizeof(item->id), hb_obj_id(object));
        item->snapshot = hb_obj_to_json(object);
    }
    if (!item->title || !item->subtitle || (object && !item->snapshot)) { pal_item_free(item); return; }
    if (p->count == 9) pal_item_free(p->items[8]); else ++p->count;
    for (int i = p->count - 1; i > at; --i) p->items[i] = p->items[i-1];
    p->items[at] = item;
}
static int pal_px(command_palette *p, int value) { return MulDiv(value, (int)GetDpiForWindow(p->app->hwnd), 96); }
static void palette_layout(command_palette *p)
{
    RECT parent; GetClientRect(p->app->hwnd, &parent);
    POINT origin = {0}; ClientToScreen(p->app->hwnd, &origin);
    int width = pal_px(p, 560), top = pal_px(p, 90), border = pal_px(p, 1), input = pal_px(p, 47);
    if (width > parent.right - pal_px(p, 24)) width = parent.right - pal_px(p, 24);
    int room = parent.bottom - top - pal_px(p, 40) - input - border*2;
    int content = p->count ? pal_px(p, p->count*44 + 12) : pal_px(p, 69);
    if (content > pal_px(p, 340)) content = pal_px(p, 340);
    if (content > room) content = room;
    if (content < pal_px(p, 44)) content = pal_px(p, 44);
    int height = input + content + border*2;
    SetWindowPos(p->hwnd, NULL, origin.x + (parent.right-width)/2, origin.y+top,
        width, height, SWP_NOZORDER | SWP_NOACTIVATE);
    RECT r; GetClientRect(p->hwnd, &r);
    MoveWindow(p->query, pal_px(p, 12), pal_px(p, 10), r.right-pal_px(p, 24), pal_px(p, 28), TRUE);
    MoveWindow(p->results, pal_px(p, 6), input+pal_px(p, 6), r.right-pal_px(p, 12), content-pal_px(p, 12), TRUE);
    MoveWindow(p->empty, pal_px(p, 26), input+pal_px(p, 24), r.right-pal_px(p, 52), pal_px(p, 26), TRUE);
    ShowWindow(p->results, p->count ? SW_SHOW : SW_HIDE);
    ShowWindow(p->empty, p->count ? SW_HIDE : SW_SHOW);
    SendMessageW(p->results, LB_SETITEMHEIGHT, 0, pal_px(p, 44));
}
static void palette_filter(command_palette *p)
{
    if (!p->query || !p->results || !p->empty) return;
    wchar_t input[512] = L""; GetWindowTextW(p->query, input, 512);
    size_t n = wcslen(input);
    while (n && (input[n-1] == L' ' || input[n-1] == L'\t')) input[--n] = 0;
    wchar_t *start = input;
    while (*start == L' ' || *start == L'\t') ++start;
    wchar_t *query = pal_fold(start);
    if (!query) return;
    ++p->generation; p->pressed = NULL;
    if (GetCapture() == p->results) ReleaseCapture();
    SendMessageW(p->results, WM_SETREDRAW, FALSE, 0);
    SendMessageW(p->results, LB_RESETCONTENT, 0, 0);
    for (int i = 0; i < p->count; ++i) pal_item_free(p->items[i]);
    p->count = 0;
    hb_obj **objects = NULL; size_t count = 0;
    if (hb_vault_list(p->app->store.vault, "host", &objects, &count) == HB_OK) {
        for (size_t i = 0; i < count; ++i) {
            hb_obj *o = objects[i];
            const char *proto = hb_obj_get_str(o, "proto");
            if (hb_obj_tombstone(o) || (proto && *proto && strcmp(proto, "ssh") && strcmp(proto, "local"))) continue;
            const char *name = hb_obj_get_str(o, "name"), *address = hb_obj_get_str(o, "address");
            wchar_t *title = pal_wide(name && *name ? name : address);
            const char *fields[] = {address, hb_obj_get_str(o, "user"), hb_obj_get_str(o, "group"), hb_obj_get_str(o, "tags")};
            wchar_t keywords[4096] = L"", subtitle[512] = L"Connect host";
            for (size_t k = 0; k < 4; ++k) {
                wchar_t *w = pal_wide(fields[k]);
                if (w) { wcsncat_s(keywords, 4096, w, _TRUNCATE); wcsncat_s(keywords, 4096, L" ", _TRUNCATE); }
                if (k == 0 && w && *w) swprintf_s(subtitle, 512, L"Connect: %.450ls", w);
                free(w);
            }
            pal_offer(p, query, PAL_HOST, 0, title, subtitle, keywords, o); free(title);
        }
        hb_obj_list_free(objects, count);
    }
    for (int page = 0; page < HB_WIN_PAGE_COUNT; ++page)
        pal_offer(p, query, PAL_PAGE, 100+page, page_names[page], L"Page", page_subtitles[page], NULL);
    hb_win_input_target current;
    BOOL usable = hb_win_terminal_capture(p->target.terminal, &current) && current.generation == p->target.generation &&
        hb_win_workspace_active(p->app->workspace) == p->target.terminal;
    objects = NULL; count = 0;
    if (usable && hb_vault_list(p->app->store.vault, "snippet", &objects, &count) == HB_OK) {
        for (size_t i = 0; i < count; ++i) {
            hb_obj *o = objects[i];
            if (hb_obj_tombstone(o) || !hb_win_terminal_in_scope(p->target.terminal, hb_obj_get_str(o, "scope"))) continue;
            wchar_t *title = pal_wide(hb_obj_get_str(o, "title")), *body = pal_wide(hb_obj_get_str(o, "body"));
            pal_offer(p, query, PAL_SNIPPET, 0, title, L"Send snippet", body, o);
            free(title); if (body) { SecureZeroMemory(body, wcslen(body)*sizeof(*body)); free(body); }
        }
        hb_obj_list_free(objects, count);
    }
    static const struct { const wchar_t *title, *words; int command; } commands[] = {
        {L"New tab", L"new tab search quick start Ctrl+T", 583},
        {L"Local terminal", L"local shell powershell console", ID_LOCAL_TERMINAL},
        {L"Export connection logs CSV", L"export logs csv", ID_LOGS_EXPORT},
        {L"Appearance", L"settings theme font", 108},
        {L"Workspace", L"sessions tabs workspace", 101},
        {L"Open SFTP", L"files upload download sftp", ID_SFTP_NEW},
    };
    for (size_t i = 0; i < sizeof(commands)/sizeof(commands[0]); ++i)
        pal_offer(p, query, PAL_COMMAND, commands[i].command, commands[i].title, L"Command", commands[i].words, NULL);
    static const struct { const wchar_t *title, *words; hb_win_workspace_action action; } workspace_commands[] = {
        {L"Split right", L"workspace pane horizontal Ctrl+D", HB_WIN_WORKSPACE_SPLIT_RIGHT},
        {L"Split down", L"workspace pane vertical Ctrl+Shift+D", HB_WIN_WORKSPACE_SPLIT_DOWN},
        {L"2 x 2 grid", L"workspace panes layout grid", HB_WIN_WORKSPACE_GRID},
        {L"Move pane to new tab", L"workspace detach pane", HB_WIN_WORKSPACE_DETACH},
        {L"Start keyboard broadcast", L"workspace broadcast input Ctrl+Shift+B", HB_WIN_WORKSPACE_BROADCAST_START},
        {L"Stop keyboard broadcast", L"workspace broadcast input Ctrl+Shift+B", HB_WIN_WORKSPACE_BROADCAST_STOP},
    };
    for (size_t i = 0; i < sizeof(workspace_commands)/sizeof(workspace_commands[0]); ++i)
        if (hb_win_workspace_action_available(&p->workspace_target, workspace_commands[i].action))
            pal_offer(p, query, PAL_WORKSPACE, workspace_commands[i].action, workspace_commands[i].title,
                L"Current workspace", workspace_commands[i].words, NULL);
    free(query);
    for (int i = 0; i < p->count; ++i) {
        palette_item *it = p->items[i];
        size_t len = wcslen(it->title)+wcslen(it->subtitle)+4;
        wchar_t *label = calloc(len, sizeof(*label));
        if (label) swprintf_s(label, len, L"%ls - %ls", it->title, it->subtitle);
        LRESULT row = SendMessageW(p->results, LB_ADDSTRING, 0, (LPARAM)(label ? label : it->title));
        if (row >= 0) SendMessageW(p->results, LB_SETITEMDATA, row, (LPARAM)it);
        free(label);
    }
    SendMessageW(p->results, LB_SETCURSEL, p->count ? 0 : (WPARAM)-1, 0);
    palette_layout(p);
    SendMessageW(p->results, WM_SETREDRAW, TRUE, 0);
    RedrawWindow(p->hwnd, NULL, NULL, RDW_INVALIDATE | RDW_ALLCHILDREN);
}
static palette_item *palette_selected(command_palette *p)
{
    if (!IsWindowVisible(p->results) || !IsWindowEnabled(p->hwnd)) return NULL;
    LRESULT row = SendMessageW(p->results, LB_GETCURSEL, 0, 0);
    if (row < 0 || row >= p->count) return NULL;
    palette_item *it = (palette_item *)SendMessageW(p->results, LB_GETITEMDATA, row, 0);
    return it == p->items[row] ? it : NULL;
}
static void palette_dispatch(command_palette *p)
{
    palette_item *it = palette_selected(p);
    if (!it) return;
    hb_win_app *a = p->app;
    int kind = it->kind, command = it->command;
    char id[37]; strcpy_s(id, sizeof(id), it->id);
    char *snapshot = it->snapshot ? _strdup(it->snapshot) : NULL;
    if (it->snapshot && !snapshot) return;
    hb_win_input_target target = p->target;
    hb_win_workspace_target workspace_target = p->workspace_target;
    DestroyWindow(p->hwnd);
    if (kind == PAL_WORKSPACE) {
        if (!hb_win_workspace_execute(&workspace_target, (hb_win_workspace_action)command))
            MessageBoxW(a->hwnd, L"The original workspace changed or this action is no longer available. Open the command palette and search again.",
                L"Command palette", MB_OK | MB_ICONWARNING);
        return;
    }
    if (kind == PAL_PAGE || kind == PAL_COMMAND) {
        SendMessageW(a->hwnd, WM_COMMAND, MAKEWPARAM(command, BN_CLICKED), 0); return;
    }
    hb_obj *live = NULL;
    char *json = NULL;
    BOOL same = hb_vault_get(a->store.vault, id, &live) == HB_OK && live && !hb_obj_tombstone(live) &&
        !strcmp(hb_obj_type(live), kind == PAL_HOST ? "host" : "snippet") &&
        (json = hb_obj_to_json(live)) && snapshot && !strcmp(json, snapshot);
    pal_snapshot_free(json); pal_snapshot_free(snapshot);
    if (!same) {
        hb_obj_free(live);
        MessageBoxW(a->hwnd, L"This result changed or was deleted. Open the command palette and search again.",
            L"Command palette", MB_OK | MB_ICONWARNING); return;
    }
    if (kind == PAL_HOST) {
        const char *proto = hb_obj_get_str(live, "proto");
        if (proto && !strcmp(proto, "local")) { hb_obj_free(live); hb_win_local_open(a->hwnd, a->ui_font, a->store.vault); }
        else host_open_object(a, live);
    } else {
        hb_win_input_target now;
        BOOL allowed = hb_win_workspace_active(a->workspace) == target.terminal &&
            hb_win_terminal_capture(target.terminal, &now) && now.generation == target.generation &&
            hb_win_terminal_in_scope(target.terminal, hb_obj_get_str(live, "scope"));
        hb_obj_free(live);
        if (allowed) hb_win_snippet_send(a, id);
        else MessageBoxW(a->hwnd, L"The original terminal is no longer available for this snippet.",
            L"Command palette", MB_OK | MB_ICONWARNING);
    }
}
static LRESULT CALLBACK palette_list_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data)
{
    command_palette *p = (command_palette *)data;
    (void)id;
    if (msg == WM_MOUSEMOVE || msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP) {
        LRESULT hit = SendMessageW(hwnd, LB_ITEMFROMPOINT, 0, lp);
        int row = HIWORD(hit) ? -1 : LOWORD(hit);
        if (row >= p->count) row = -1;
        if (msg == WM_MOUSEMOVE && !p->pressed && row >= 0) SendMessageW(hwnd, LB_SETCURSEL, row, 0);
        if (msg == WM_LBUTTONDOWN) {
            p->pressed = row >= 0 ? p->items[row] : NULL;
            p->pressed_generation = p->generation;
            if (p->pressed) { SendMessageW(hwnd, LB_SETCURSEL, row, 0); SetCapture(hwnd); }
        } else if (msg == WM_LBUTTONUP) {
            BOOL run = row >= 0 && p->pressed && p->pressed == p->items[row] && p->pressed_generation == p->generation;
            p->pressed = NULL; if (GetCapture() == hwnd) ReleaseCapture();
            if (run) { SendMessageW(hwnd, LB_SETCURSEL, row, 0); palette_dispatch(p); }
        }
        return 0;
    }
    if (msg == WM_CAPTURECHANGED || msg == WM_CANCELMODE) p->pressed = NULL;
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(hwnd, palette_list_proc, 1);
    return DefSubclassProc(hwnd, msg, wp, lp);
}
static LRESULT CALLBACK palette_query_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data)
{
    command_palette *p = (command_palette *)data;
    (void)id;
    if (msg == WM_IME_STARTCOMPOSITION) p->composing = TRUE;
    if (msg == WM_IME_ENDCOMPOSITION) p->composing = FALSE;
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(hwnd, palette_query_proc, 1);
    return DefSubclassProc(hwnd, msg, wp, lp);
}
static LRESULT CALLBACK palette_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    command_palette *p = (command_palette *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        p = ((CREATESTRUCTW *)lp)->lpCreateParams; p->hwnd = hwnd;
        *p->attached = TRUE;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)p);
    }
    if (!p) return DefWindowProcW(hwnd, msg, wp, lp);
    if (msg == WM_MEASUREITEM) { ((MEASUREITEMSTRUCT *)lp)->itemHeight = pal_px(p, 44); return TRUE; }
    if (msg == WM_DRAWITEM) {
        DRAWITEMSTRUCT *d = (DRAWITEMSTRUCT *)lp;
        if (d->CtlID != PAL_RESULTS || d->itemID == (UINT)-1 || d->itemID >= (UINT)p->count) return TRUE;
        palette_item *it = p->items[d->itemID];
        if ((palette_item *)d->itemData != it) return TRUE;
        const hb_win_palette *colors = p->app->theme.palette;
        HBRUSH bg = CreateSolidBrush(d->itemState & ODS_SELECTED ? colors->active : colors->card);
        FillRect(d->hDC, &d->rcItem, bg); DeleteObject(bg);
        HGDIOBJ old = SelectObject(d->hDC, p->app->ui_font); SetBkMode(d->hDC, TRANSPARENT);
        RECT title = d->rcItem, sub = d->rcItem;
        title.left += pal_px(p, 12); title.right -= pal_px(p, 160);
        sub.left = title.right+pal_px(p, 8); sub.right -= pal_px(p, 12);
        SetTextColor(d->hDC, colors->text);
        DrawTextW(d->hDC, it->title, -1, &title, DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
        SetTextColor(d->hDC, colors->secondary);
        DrawTextW(d->hDC, it->subtitle, -1, &sub, DT_SINGLELINE | DT_VCENTER | DT_RIGHT | DT_END_ELLIPSIS | DT_NOPREFIX);
        SelectObject(d->hDC, old); return TRUE;
    }
    LRESULT themed;
    if (hb_win_theme_message(p->app, hwnd, msg, wp, lp, &themed)) return themed;
    switch (msg) {
    case WM_CREATE:
        p->query = make_control(hwnd, L"EDIT", L"", ES_AUTOHSCROLL | WS_TABSTOP, 0,0,1,1, PAL_QUERY);
        p->results = make_control(hwnd, L"LISTBOX", L"", LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS |
            LBS_NOINTEGRALHEIGHT | WS_VSCROLL | WS_TABSTOP, 0,0,1,1, PAL_RESULTS);
        p->empty = make_control(hwnd, L"STATIC", L"No matching hosts, pages or commands", SS_CENTER, 0,0,1,1, PAL_EMPTY);
        SendMessageW(p->query, EM_SETLIMITTEXT, 511, 0);
        SendMessageW(p->query, EM_SETCUEBANNER, TRUE, (LPARAM)L"Search hosts, pages, snippets and commands");
        SendMessageW(p->query, WM_SETFONT, (WPARAM)p->app->ui_font, TRUE);
        SendMessageW(p->results, WM_SETFONT, (WPARAM)p->app->ui_font, TRUE);
        SendMessageW(p->empty, WM_SETFONT, (WPARAM)p->app->ui_font, TRUE);
        SetWindowSubclass(p->results, palette_list_proc, 1, (DWORD_PTR)p);
        SetWindowSubclass(p->query, palette_query_proc, 1, (DWORD_PTR)p);
        palette_filter(p); return 0;
    case WM_COMMAND:
        if (LOWORD(wp) == PAL_QUERY && HIWORD(wp) == EN_CHANGE) palette_filter(p);
        else if (LOWORD(wp) == IDOK || (LOWORD(wp) == PAL_RESULTS && HIWORD(wp) == LBN_DBLCLK)) palette_dispatch(p);
        else if (LOWORD(wp) == IDCANCEL) DestroyWindow(hwnd);
        return 0;
    case WM_DPICHANGED: palette_layout(p); return 0;
    case WM_SETFOCUS: SetFocus(p->query); return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps; BeginPaint(hwnd, &ps); RECT r; GetClientRect(hwnd, &r);
        FillRect(ps.hdc, &r, p->app->theme.card); EndPaint(hwnd, &ps); return 0;
    }
    case WM_CLOSE: DestroyWindow(hwnd); return 0;
    case WM_DESTROY:
        p->app->command_palette = NULL;
        hb_win_form_end(hwnd);
        if (p->previous_edit && IsWindow(p->previous) && IsWindowVisible(p->previous) && IsWindowEnabled(p->previous))
            SendMessageW(p->previous, EM_SETSEL, p->selection_start, p->selection_end);
        return 0;
    case WM_NCDESTROY:
        for (int i = 0; i < p->count; ++i) pal_item_free(p->items[i]);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0); free(p);
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
static void palette_toggle(hb_win_app *a)
{
    if (a->command_palette) { DestroyWindow(a->command_palette); return; }
    if (!IsWindowEnabled(a->hwnd)) return;
    WNDCLASSW wc = {.lpfnWndProc=palette_proc, .hInstance=GetModuleHandleW(NULL),
        .hCursor=LoadCursorW(NULL, IDC_ARROW), .lpszClassName=L"HarborCommandPalette"};
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
    command_palette *p = calloc(1, sizeof(*p));
    if (!p) return;
    BOOL attached = FALSE; p->attached = &attached; p->app = a; p->previous = GetFocus();
    wchar_t cls[32];
    p->previous_edit = GetClassNameW(p->previous, cls, 32) && !_wcsicmp(cls, L"Edit");
    if (p->previous_edit) SendMessageW(p->previous, EM_GETSEL, (WPARAM)&p->selection_start, (LPARAM)&p->selection_end);
    hb_win_terminal_capture(hb_win_workspace_active(a->workspace), &p->target);
    hb_win_workspace_capture(a->workspace, &p->workspace_target);
    HWND h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_CONTROLPARENT, wc.lpszClassName, L"Command palette",
        WS_POPUP | WS_BORDER | WS_CLIPCHILDREN, 0,0,560,400, a->hwnd, NULL, wc.hInstance, p);
    if (!h) { if (!attached) free(p); return; }
    p->attached = NULL; a->command_palette = h;
    hb_win_form_begin(h); ShowWindow(h, SW_SHOW); SetForegroundWindow(h); SetFocus(p->query);
}
BOOL hb_win_command_key(hb_win_app *a, MSG *msg)
{
    if ((msg->message == WM_KEYDOWN || msg->message == WM_KEYUP) &&
        a->command_release_key && msg->wParam == a->command_release_key) {
        if (msg->message == WM_KEYUP) { a->command_release_key = 0; return TRUE; }
        if (msg->lParam & (1L<<30)) return TRUE;
        /* A native modal command may have consumed the keyup itself. A new
         * physical press must work normally after that dialog closes. */
        a->command_release_key = 0;
    }
    if (msg->message != WM_KEYDOWN) return FALSE;
    HWND root = GetAncestor(msg->hwnd, GA_ROOT);
    BOOL control = GetKeyState(VK_CONTROL) < 0, alt = GetKeyState(VK_MENU) < 0;
    if (msg->wParam == 'K' && control && !alt && (root == a->hwnd || root == a->command_palette)) {
        if (root == a->hwnd && !IsWindowEnabled(a->hwnd)) return FALSE;
        if (!(msg->lParam & (1L<<30))) palette_toggle(a);
        return TRUE;
    }
    if (!a->command_palette || root != a->command_palette || control || alt) return FALSE;
    command_palette *p = (command_palette *)GetWindowLongPtrW(root, GWLP_USERDATA);
    if (!p || p->composing) return FALSE;
    if (msg->wParam == VK_ESCAPE) { a->command_release_key = VK_ESCAPE; DestroyWindow(root); return TRUE; }
    if (msg->wParam == VK_RETURN) {
        a->command_release_key = VK_RETURN;
        if (!(msg->lParam & (1L<<30))) palette_dispatch(p);
        return TRUE;
    }
    if (msg->wParam == VK_UP || msg->wParam == VK_DOWN) {
        int current = (int)SendMessageW(p->results, LB_GETCURSEL, 0, 0);
        if (p->count) SendMessageW(p->results, LB_SETCURSEL, (current + (msg->wParam == VK_UP ? p->count-1 : 1)) % p->count, 0);
        return TRUE;
    }
    if (msg->wParam == VK_TAB) {
        SetFocus(GetFocus() == p->query && p->count ? p->results : p->query); return TRUE;
    }
    return FALSE;
}

static void host_undo_update(hb_win_app *a)
{
    BOOL available = hb_win_host_undo_available(&a->host_undo, GetTickCount64());
    if (!available && GetFocus() == a->host_undo_button)
        SetFocus(a->quick_connect);
    ShowWindow(a->host_undo_notice, available ? SW_SHOW : SW_HIDE);
    ShowWindow(a->host_undo_button, available ? SW_SHOW : SW_HIDE);
    if (!available) {
        a->host_undo.id[0] = 0;
        KillTimer(a->hwnd, TIMER_HOST_UNDO);
    }
}

static void layout(hb_win_app *a, int width, int height)
{
    MoveWindow(a->workspace, 270, 202, width > 320 ? width - 320 : 1, height > 258 ? height - 258 : 1, TRUE);
    ShowWindow(a->workspace, a->page == HB_WIN_SESSIONS ? SW_SHOW : SW_HIDE);
    MoveWindow(a->sidebar, 0, 0, 228, height, TRUE);
    MoveWindow(a->navigation,0,82,228,height>126?height-126:1,TRUE);
    if(GetParent(GetFocus())==a->navigation) navigation_reveal(a,GetFocus());
    MoveWindow(a->quick_connect, 270, 30, width - 484, 38, TRUE);
    MoveWindow(GetDlgItem(a->hwnd, ID_COMMAND_PALETTE), width - 204, 30, 164, 38, TRUE);
    if (a->command_palette) palette_layout((command_palette *)GetWindowLongPtrW(a->command_palette, GWLP_USERDATA));
    MoveWindow(a->page_title, 270, 108, width - 320, 42, TRUE);
    MoveWindow(a->host_new, 270, 154, 104, 34, TRUE);
    MoveWindow(a->host_edit, 382, 154, 80, 34, TRUE);
    MoveWindow(a->host_delete, 470, 154, 80, 34, TRUE);
    MoveWindow(a->host_list, 270, 202, width - 320, height - 258, TRUE);
    MoveWindow(a->key_new, 270, 154, 110, 34, TRUE);
    MoveWindow(a->key_import, 390, 154, 100, 34, TRUE);
    MoveWindow(a->key_copy, 500, 154, 110, 34, TRUE);
    MoveWindow(a->key_delete, 620, 154, 90, 34, TRUE);
    MoveWindow(a->key_list, 270, 202, width - 320, height - 258, TRUE);
    MoveWindow(a->snippet_new, 270, 154, 110, 34, TRUE);
    MoveWindow(a->snippet_edit, 390, 154, 80, 34, TRUE);
    MoveWindow(a->snippet_delete, 480, 154, 90, 34, TRUE);
    MoveWindow(a->snippet_send, 580, 154, 150, 34, TRUE);
    MoveWindow(a->snippet_list, 270, 202, width - 320, height - 258, TRUE);
    MoveWindow(a->known_import, 270, 154, 120, 34, TRUE);
    MoveWindow(a->known_export, 400, 154, 120, 34, TRUE);
    MoveWindow(a->known_delete, 530, 154, 100, 34, TRUE);
    MoveWindow(a->known_list, 270, 202, width - 320, height - 258, TRUE);
    MoveWindow(a->logs_export, 270, 154, 120, 34, TRUE);
    MoveWindow(a->logs_clear, 400, 154, 110, 34, TRUE);
    MoveWindow(a->page_body, 270, 154, width - 320, height - 210, TRUE);
    if (a->forward) {
        MoveWindow(a->forward,270,154,width-320,height-210,TRUE);
        ShowWindow(a->forward,a->page==HB_WIN_FORWARD?SW_SHOW:SW_HIDE);
    }
    hb_win_theme_layout(a, width);
    MoveWindow(a->settings_ui_theme, 400, 164, 280, 120, TRUE);
    MoveWindow(a->settings_term_theme, 400, 464, 280, 240, TRUE);
    MoveWindow(a->settings_font_size, 400, 512, 120, 30, TRUE);
    MoveWindow(a->settings_scrollback, 400, 560, 120, 30, TRUE);
    MoveWindow(a->settings_tab_mode, 400, 608, 280, 140, TRUE);
    MoveWindow(a->settings_save, 400, 656, 120, 34, TRUE);
    MoveWindow(a->status, 14, height - 30, 205, 20, TRUE);
    MoveWindow(a->host_undo_notice, width - 430, height - 43, 280, 30, TRUE);
    MoveWindow(a->host_undo_button, width - 140, height - 43, 110, 30, TRUE);
    host_undo_update(a);
    ShowWindow(a->host_new, a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->host_edit, a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->host_delete, a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(GetDlgItem(a->hwnd, ID_HOST_CONNECT), a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(GetDlgItem(a->hwnd, ID_HOST_CONFIG), a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(GetDlgItem(a->hwnd, ID_HOST_IMPORT), a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(GetDlgItem(a->hwnd, ID_HOST_EXPORT), a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->host_list, a->page == HB_WIN_HOSTS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->key_new, a->page == HB_WIN_KEYS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->key_import, a->page == HB_WIN_KEYS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->key_copy, a->page == HB_WIN_KEYS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->key_delete, a->page == HB_WIN_KEYS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->key_list, a->page == HB_WIN_KEYS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->snippet_new, a->page == HB_WIN_SNIPPETS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->snippet_edit, a->page == HB_WIN_SNIPPETS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->snippet_delete, a->page == HB_WIN_SNIPPETS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->snippet_send, a->page == HB_WIN_SNIPPETS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->snippet_list, a->page == HB_WIN_SNIPPETS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->known_import, a->page == HB_WIN_KNOWN ? SW_SHOW : SW_HIDE);
    ShowWindow(a->known_export, a->page == HB_WIN_KNOWN ? SW_SHOW : SW_HIDE);
    ShowWindow(a->known_delete, a->page == HB_WIN_KNOWN ? SW_SHOW : SW_HIDE);
    ShowWindow(a->known_list, a->page == HB_WIN_KNOWN ? SW_SHOW : SW_HIDE);
    ShowWindow(a->logs_export, a->page == HB_WIN_LOGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->logs_clear, a->page == HB_WIN_LOGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->page_body, (a->page == HB_WIN_HOSTS || a->page == HB_WIN_SETTINGS
        || a->page == HB_WIN_FORWARD || a->page == HB_WIN_SESSIONS || a->page == HB_WIN_KEYS || a->page == HB_WIN_SNIPPETS || a->page == HB_WIN_KNOWN) ? SW_HIDE : SW_SHOW);
    if (a->page == HB_WIN_LOGS) MoveWindow(a->page_body, 270, 202, width - 320, height - 258, TRUE);
    ShowWindow(a->settings_ui_theme, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->settings_term_theme, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->settings_font_size, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->settings_scrollback, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->settings_save, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    ShowWindow(a->settings_tab_mode, a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
    for (int i = 0; i < 5; ++i) {
        ShowWindow(a->settings_labels[i], a->page == HB_WIN_SETTINGS ? SW_SHOW : SW_HIDE);
        SendMessageW(a->settings_labels[i], WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    }
    ShowWindow(GetDlgItem(a->hwnd, ID_SFTP_NEW), a->page == HB_WIN_SESSIONS ? SW_SHOW : SW_HIDE);
    ShowWindow(GetDlgItem(a->hwnd, ID_LOCAL_TERMINAL), a->page == HB_WIN_SESSIONS ? SW_SHOW : SW_HIDE);
}

static void create_controls(hb_win_app *a)
{
    static const int nav_ids[HB_WIN_PAGE_COUNT] = {
        100,101,102,103,104,105,106,107,108
    };
    int i;
    a->sidebar = CreateWindowExW(WS_EX_CONTROLPARENT, L"STATIC", L"", WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN,
        0,0,228,700,a->hwnd,NULL,GetModuleHandleW(NULL),NULL);
    SetWindowSubclass(a->sidebar, sidebar_proc, 1, (DWORD_PTR)a);
    HWND brand = make_control(a->sidebar, L"STATIC", L"HARBOR", SS_LEFT, 24, 26, 180, 28, 1);
    SendMessageW(brand, WM_SETFONT, (WPARAM)a->title_font, TRUE);
    a->navigation=CreateWindowExW(WS_EX_CONTROLPARENT,L"STATIC",L"",
        WS_CHILD|WS_VISIBLE|WS_CLIPCHILDREN|WS_VSCROLL,0,82,228,550,a->sidebar,
        (HMENU)203,GetModuleHandleW(NULL),NULL);
    SetWindowSubclass(a->navigation,sidebar_proc,1,(DWORD_PTR)a);
    for (i = 0; i < HB_WIN_PAGE_COUNT; ++i) {
        HWND b = make_control(a->navigation, L"BUTTON", page_names[i],
            BS_PUSHBUTTON | BS_FLAT, 12, i * 44, 202, 38, nav_ids[i]);
        SendMessageW(b, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
        SetWindowSubclass(b,navigation_button_proc,1,(DWORD_PTR)a);
    }
    a->status = make_control(a->sidebar, L"STATIC", L"Vault is encrypted", SS_LEFT,
        14, 650, 200, 20, 2);
    a->quick_connect = make_control(a->hwnd, L"EDIT", L"",
        ES_AUTOHSCROLL | WS_TABSTOP | WS_BORDER, 270, 30, 760, 38, 200);
    SendMessageW(a->quick_connect, EM_SETLIMITTEXT, 511, 0);
    SetWindowSubclass(a->quick_connect, quick_proc, 1, (DWORD_PTR)a);
    SendMessageW(a->quick_connect, EM_SETCUEBANNER, TRUE, (LPARAM)L"Find a host or ssh user@hostname:port, then Enter");
    HWND commands = make_control(a->hwnd, L"BUTTON", L"Commands  Ctrl+K", BS_PUSHBUTTON | WS_TABSTOP, 1070, 30, 164, 38, ID_COMMAND_PALETTE);
    SendMessageW(commands, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    a->page_title = make_control(a->hwnd, L"STATIC", L"Hosts", SS_LEFT, 270, 108, 800, 42, 201);
    a->page_body = make_control(a->hwnd, L"STATIC", L"", SS_LEFT, 270, 154, 800, 600, 202);
    make_control(a->hwnd, L"BUTTON", L"Open local terminal", BS_PUSHBUTTON,
        270, 154, 160, 34, ID_LOCAL_TERMINAL);
    make_control(a->hwnd, L"BUTTON", L"Open SFTP", BS_PUSHBUTTON | WS_TABSTOP,
        442, 154, 120, 34, ID_SFTP_NEW);
    a->host_new = make_control(a->hwnd, L"BUTTON", L"New host", BS_PUSHBUTTON, 270, 154, 104, 34, ID_HOST_NEW);
    a->host_edit = make_control(a->hwnd, L"BUTTON", L"Edit", BS_PUSHBUTTON, 382, 154, 80, 34, ID_HOST_EDIT);
    a->host_delete = make_control(a->hwnd, L"BUTTON", L"Delete", BS_PUSHBUTTON, 470, 154, 80, 34, ID_HOST_DELETE);
    make_control(a->hwnd, L"BUTTON", L"Connect SSH", BS_PUSHBUTTON, 560, 154, 120, 34, ID_HOST_CONNECT);
    make_control(a->hwnd, L"BUTTON", L"Import JSON", BS_PUSHBUTTON | WS_TABSTOP, 690, 154, 120, 34, ID_HOST_IMPORT);
    make_control(a->hwnd, L"BUTTON", L"Export JSON", BS_PUSHBUTTON | WS_TABSTOP, 820, 154, 120, 34, ID_HOST_EXPORT);
    make_control(a->hwnd, L"BUTTON", L"Import SSH config", BS_PUSHBUTTON | WS_TABSTOP, 950, 154, 138, 34, ID_HOST_CONFIG);
    a->host_list = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS | WS_VSCROLL,
        270, 202, 800, 600, a->hwnd, (HMENU)(INT_PTR)ID_HOST_LIST,
        GetModuleHandleW(NULL), NULL);
    a->key_new = make_control(a->hwnd, L"BUTTON", L"Generate key", BS_PUSHBUTTON, 270, 154, 110, 34, ID_KEY_NEW);
    a->key_import = make_control(a->hwnd, L"BUTTON", L"Import key", BS_PUSHBUTTON, 390, 154, 100, 34, ID_KEY_IMPORT);
    a->key_copy = make_control(a->hwnd, L"BUTTON", L"Copy public key", BS_PUSHBUTTON, 500, 154, 110, 34, ID_KEY_COPY);
    a->key_delete = make_control(a->hwnd, L"BUTTON", L"Delete key", BS_PUSHBUTTON, 620, 154, 90, 34, ID_KEY_DELETE);
    a->key_list = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS | WS_VSCROLL,
        270, 202, 800, 600, a->hwnd, (HMENU)(INT_PTR)ID_KEY_LIST,
        GetModuleHandleW(NULL), NULL);
    a->snippet_new = make_control(a->hwnd, L"BUTTON", L"New snippet", BS_PUSHBUTTON, 270, 154, 110, 34, ID_SNIPPET_NEW);
    a->snippet_edit = make_control(a->hwnd, L"BUTTON", L"Edit", BS_PUSHBUTTON, 390, 154, 80, 34, ID_SNIPPET_EDIT);
    a->snippet_delete = make_control(a->hwnd, L"BUTTON", L"Delete", BS_PUSHBUTTON, 480, 154, 90, 34, ID_SNIPPET_DELETE);
    a->snippet_send = make_control(a->hwnd, L"BUTTON", L"Send to terminal", BS_PUSHBUTTON | WS_TABSTOP, 580, 154, 150, 34, ID_SNIPPET_SEND);
    a->snippet_list = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS | WS_VSCROLL,
        270, 202, 800, 600, a->hwnd, (HMENU)(INT_PTR)ID_SNIPPET_LIST,
        GetModuleHandleW(NULL), NULL);
    a->known_import = make_control(a->hwnd, L"BUTTON", L"Import file", BS_PUSHBUTTON, 270, 154, 120, 34, ID_KNOWN_IMPORT);
    a->known_export = make_control(a->hwnd, L"BUTTON", L"Export file", BS_PUSHBUTTON, 400, 154, 120, 34, ID_KNOWN_EXPORT);
    a->known_delete = make_control(a->hwnd, L"BUTTON", L"Remove entry", BS_PUSHBUTTON, 530, 154, 100, 34, ID_KNOWN_DELETE);
    a->known_list = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS | WS_VSCROLL,
        270, 202, 800, 600, a->hwnd, (HMENU)(INT_PTR)ID_KNOWN_LIST,
        GetModuleHandleW(NULL), NULL);
    a->logs_export = make_control(a->hwnd, L"BUTTON", L"Export CSV", BS_PUSHBUTTON, 270, 154, 120, 34, ID_LOGS_EXPORT);
    a->logs_clear = make_control(a->hwnd, L"BUTTON", L"Clear logs", BS_PUSHBUTTON, 400, 154, 110, 34, ID_LOGS_CLEAR);
    a->settings_ui_theme = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
        380, 190, 280, 120, a->hwnd, (HMENU)(INT_PTR)ID_SETTINGS_THEME,
        GetModuleHandleW(NULL), NULL);
    SendMessageW(a->settings_ui_theme, CB_ADDSTRING, 0, (LPARAM)L"System");
    SendMessageW(a->settings_ui_theme, CB_ADDSTRING, 0, (LPARAM)L"Light");
    SendMessageW(a->settings_ui_theme, CB_ADDSTRING, 0, (LPARAM)L"Dark");
    a->settings_term_theme = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
        380, 238, 280, 240, a->hwnd, (HMENU)(INT_PTR)ID_SETTINGS_TERM_THEME,
        GetModuleHandleW(NULL), NULL);
    for (size_t index = 0; hb_win_term_palette_at(index); ++index) {
        wchar_t label[64];
        MultiByteToWideChar(CP_UTF8, 0, hb_win_term_palette_at(index)->id, -1, label, 64);
        SendMessageW(a->settings_term_theme, CB_ADDSTRING, 0, (LPARAM)label);
    }
    SendMessageW(a->settings_term_theme, CB_SETCURSEL, 0, 0);
    a->settings_font_size = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"13",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_NUMBER,
        380, 286, 120, 30, a->hwnd, (HMENU)(INT_PTR)ID_SETTINGS_FONT,
        GetModuleHandleW(NULL), NULL);
    a->settings_scrollback = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"10000",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_NUMBER,
        380, 334, 120, 30, a->hwnd, (HMENU)(INT_PTR)ID_SETTINGS_SCROLLBACK,
        GetModuleHandleW(NULL), NULL);
    a->settings_tab_mode = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST,
        400, 608, 280, 140, a->hwnd, (HMENU)(INT_PTR)ID_SETTINGS_TAB_MODE,
        GetModuleHandleW(NULL), NULL);
    SendMessageW(a->settings_tab_mode,CB_ADDSTRING,0,(LPARAM)L"Compact when needed");
    SendMessageW(a->settings_tab_mode,CB_ADDSTRING,0,(LPARAM)L"Always compact");
    SendMessageW(a->settings_tab_mode,CB_ADDSTRING,0,(LPARAM)L"Keep expanded");
    SendMessageW(a->settings_tab_mode,CB_SETCURSEL,0,0);
    a->settings_save = make_control(a->hwnd, L"BUTTON", L"Save settings", BS_PUSHBUTTON,
        380, 390, 120, 34, ID_SETTINGS_SAVE);
    a->settings_labels[0] = make_control(a->hwnd, L"STATIC", L"Appearance mode", SS_LEFT, 270, 168, 122, 24, 520);
    a->settings_labels[1] = make_control(a->hwnd, L"STATIC", L"Terminal theme", SS_LEFT, 270, 468, 122, 24, 521);
    a->settings_labels[2] = make_control(a->hwnd, L"STATIC", L"Font size", SS_LEFT, 270, 516, 122, 24, 522);
    a->settings_labels[3] = make_control(a->hwnd, L"STATIC", L"Scrollback lines", SS_LEFT, 270, 564, 122, 24, 523);
    a->settings_labels[4] = make_control(a->hwnd, L"STATIC", L"Tab display", SS_LEFT, 270, 612, 122, 24, 524);
    SendMessageW(a->quick_connect, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->page_title, WM_SETFONT, (WPARAM)a->title_font, TRUE);
    SendMessageW(a->page_body, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(GetDlgItem(a->hwnd, ID_LOCAL_TERMINAL), WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->host_list, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->key_list, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->snippet_list, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->snippet_new, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->snippet_edit, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->snippet_delete, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->snippet_send, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->known_list, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->known_import, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->known_export, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->known_delete, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->logs_export, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->logs_clear, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->key_new, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->key_import, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->key_copy, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->key_delete, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->host_new, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(GetDlgItem(a->hwnd, ID_HOST_CONFIG), WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(GetDlgItem(a->hwnd, ID_HOST_IMPORT), WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(GetDlgItem(a->hwnd, ID_HOST_EXPORT), WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->host_edit, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->host_delete, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_ui_theme, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_term_theme, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_font_size, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_scrollback, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_save, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->settings_tab_mode, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    a->host_undo_notice = make_control(a->hwnd, L"STATIC", L"Host deleted. Undo within 9 seconds.",
        SS_CENTERIMAGE, 0, 0, 280, 30, 308);
    a->host_undo_button = make_control(a->hwnd, L"BUTTON", L"Undo delete",
        WS_TABSTOP | BS_PUSHBUTTON, 0, 0, 110, 30, ID_HOST_UNDO);
    SendMessageW(a->host_undo_notice, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    SendMessageW(a->host_undo_button, WM_SETFONT, (WPARAM)a->ui_font, TRUE);
    hb_win_theme_create_cards(a);
    layout(a, 1360, 860);
}

void hb_win_render_page(hb_win_app *a)
{
    wchar_t body[8192] = L"";
    SetWindowTextW(a->page_title, page_names[a->page]);
    if (a->page == HB_WIN_HOSTS) {
        hb_win_hosts_refresh(a);
    } else if (a->page == HB_WIN_KEYS) {
        keys_refresh(a);
    } else if (a->page == HB_WIN_SNIPPETS) {
        snippets_refresh(a);
    } else if (a->page == HB_WIN_KNOWN) {
        known_refresh(a);
    } else if (a->page == HB_WIN_LOGS) {
        render_logs(a, body, 8192);
    } else if (a->page == HB_WIN_SETTINGS) {
        render_settings(a, body, 8192);
        hb_obj *settings = NULL;
        if (hb_vault_settings(a->store.vault, &settings) == HB_OK && settings) {
            const char *mode=hb_obj_get_str(settings,"tab_mode");
            SendMessageW(a->settings_tab_mode,CB_SETCURSEL,
                mode && !strcmp(mode,"always")?1:mode && !strcmp(mode,"never")?2:0,0);
            const char *ui = hb_obj_get_str(settings, "ui_theme");
            const char *term = hb_obj_get_str(settings, "theme");
            wchar_t wterm[128] = L"harbor";
            LRESULT selected = !ui || strcmp(ui, "system") == 0 ? 0
                : strcmp(ui, "light") == 0 ? 1 : 2;
            SendMessageW(a->settings_ui_theme, CB_SETCURSEL, selected, 0);
            MultiByteToWideChar(CP_UTF8, 0, hb_win_term_palette_find(term)->id, -1, wterm, 128);
            LRESULT term_index = SendMessageW(a->settings_term_theme, CB_FINDSTRINGEXACT, (WPARAM)-1, (LPARAM)wterm);
            SendMessageW(a->settings_term_theme, CB_SETCURSEL, term_index, 0);
            wchar_t number[32];
            swprintf_s(number, 32, L"%lld", (long long)hb_obj_get_int(settings, "font_size", 13));
            SetWindowTextW(a->settings_font_size, number);
            swprintf_s(number, 32, L"%lld", (long long)hb_obj_get_int(settings, "scrollback", 10000));
            SetWindowTextW(a->settings_scrollback, number);
        }
        hb_obj_free(settings);
    } else if (a->page == HB_WIN_FORWARD) {
        /* The native forwarding page owns its live rows. */
    } else if (!append_vault_rows(a, body, 8192)) {
        swprintf_s(body, 8192,
            L"%s\r\n\r\nThis section requires a Windows service adapter that is not connected yet.",
            page_subtitles[a->page]);
    }
    SetWindowTextW(a->page_body, body);
    RedrawWindow(a->sidebar, NULL, NULL, RDW_INVALIDATE | RDW_ALLCHILDREN);
    InvalidateRect(a->hwnd, NULL, TRUE);
}

LRESULT CALLBACK hb_win_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    hb_win_app *a = (hb_win_app *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        CREATESTRUCTW *cs = (CREATESTRUCTW *)lp;
        a = (hb_win_app *)cs->lpCreateParams;
        a->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)a);
    }
    LRESULT theme_result;
    if (hb_win_theme_message(a, hwnd, msg, wp, lp, &theme_result)) return theme_result;
    switch (msg) {
    case WM_CREATE:
        hb_win_theme_load(a);
        create_controls(a);
        a->workspace = hb_win_workspace_create(a);
        a->forward = hb_win_forward_create(a);
        hb_win_render_page(a);
        return 0;
    case WM_SIZE:
        if (wp == SIZE_MINIMIZED && a) navigation_cancel(a);
        if (wp == SIZE_MINIMIZED && a && a->workspace) SendMessageW(a->workspace, WM_CANCELMODE, 0, 0);
        if (a && a->sidebar) layout(a, LOWORD(lp), HIWORD(lp));
        return 0;
    case WM_CLOSE:
        if(IsWindowEnabled(hwnd) && hb_win_workspace_confirm_close(a->workspace)) DestroyWindow(hwnd);
        return 0;
    case WM_ENABLE:
        if (!wp && a) navigation_cancel(a);
        if (!wp && a && a->workspace) SendMessageW(a->workspace, WM_CANCELMODE, 0, 0);
        break;
    case WM_ACTIVATEAPP:
        if (!wp && a) navigation_cancel(a);
        if (!wp && a && a->workspace) SendMessageW(a->workspace, WM_CANCELMODE, 0, 0);
        break;
    case WM_SHOWWINDOW:
        if (!wp && a) navigation_cancel(a);
        break;
    case WM_SETTINGCHANGE:
        hb_win_theme_load(a);
        return 0;
    case WM_TIMER:
        if (wp == TIMER_HOST_UNDO) { host_undo_update(a); return 0; }
        break;
    case WM_GETMINMAXINFO: {
        MINMAXINFO *info = (MINMAXINFO *)lp;
        info->ptMinTrackSize.x = 1120;
        info->ptMinTrackSize.y = 780;
        return 0;
    }
    case WM_COMMAND:
        if (LOWORD(wp) == 583) { hb_win_new_tab_open(a); return 0; }
        if (LOWORD(wp) == ID_COMMAND_PALETTE) { palette_toggle(a); return 0; }
        if (LOWORD(wp) == ID_SFTP_NEW) { hb_win_sftp_open(a); return 0; }
        if (LOWORD(wp) >= 630 && LOWORD(wp) < 636 && HIWORD(wp) == BN_CLICKED) {
            if (!hb_win_theme_select(a, LOWORD(wp)-630))
                MessageBoxW(hwnd, L"Could not save application appearance.", L"Harbor", MB_OK | MB_ICONERROR);
            return 0;
        }
        if ((LOWORD(wp) == ID_HOST_CONNECT && HIWORD(wp) == BN_CLICKED) ||
            (LOWORD(wp) == ID_HOST_LIST && HIWORD(wp) == LBN_DBLCLK)) {
            host_connect(a); return 0;
        }
        if (LOWORD(wp) == ID_KEY_NEW && HIWORD(wp) == BN_CLICKED) {
            key_form_open(a); return 0;
        }
        if (LOWORD(wp) == ID_KEY_IMPORT && HIWORD(wp) == BN_CLICKED) {
            key_import_file(a); return 0;
        }
        if (LOWORD(wp) == ID_SNIPPET_SEND && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->snippet_list, LB_GETCURSEL, 0, 0);
            if (sel != LB_ERR) {
                const char *id = (const char *)SendMessageW(a->snippet_list, LB_GETITEMDATA, sel, 0);
                if (id && id != (const char *)LB_ERR) hb_win_snippet_send(a, id);
            }
            return 0;
        }
        if (LOWORD(wp) == ID_SNIPPET_NEW && HIWORD(wp) == BN_CLICKED) {
            snippet_form_open(a, NULL); return 0;
        }
        if (LOWORD(wp) == ID_KNOWN_IMPORT && HIWORD(wp) == BN_CLICKED) {
            known_import_file(a); return 0;
        }
        if (LOWORD(wp) == ID_LOGS_EXPORT && HIWORD(wp) == BN_CLICKED) {
            logs_export_file(a); return 0;
        }
        if (LOWORD(wp) == ID_LOGS_CLEAR && HIWORD(wp) == BN_CLICKED) {
            if (MessageBoxW(hwnd, L"Clear all local connection logs? This cannot be undone.",
                L"Clear logs", MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                hb_err err = hb_vault_log_clear(a->store.vault);
                if (err != HB_OK) MessageBoxW(hwnd, L"Could not clear connection logs.", L"Harbor", MB_OK | MB_ICONERROR);
                hb_win_render_page(a);
            }
            return 0;
        }
        if (LOWORD(wp) == ID_KNOWN_EXPORT && HIWORD(wp) == BN_CLICKED) {
            known_export_file(a); return 0;
        }
        if (LOWORD(wp) == ID_KNOWN_DELETE && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->known_list, LB_GETCURSEL, 0, 0);
            if (sel != LB_ERR) {
                char *id = (char *)SendMessageW(a->known_list, LB_GETITEMDATA, sel, 0);
                if (id && id != (char *)LB_ERR && MessageBoxW(hwnd,
                    L"Remove this trusted host key? The next SSH connection will ask you to verify it again.",
                    L"Remove known host", MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                    hb_err err = hb_vault_delete(a->store.vault, id);
                    if (err != HB_OK) MessageBoxW(hwnd, L"Could not remove this known host.", L"Harbor", MB_OK | MB_ICONERROR);
                    known_refresh(a);
                }
            }
            return 0;
        }
        if ((LOWORD(wp) == ID_SNIPPET_EDIT || LOWORD(wp) == ID_SNIPPET_DELETE)
            && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->snippet_list, LB_GETCURSEL, 0, 0);
            if (sel == LB_ERR) return 0;
            char *id = (char *)SendMessageW(a->snippet_list, LB_GETITEMDATA, sel, 0);
            if (!id || id == (char *)LB_ERR) return 0;
            if (LOWORD(wp) == ID_SNIPPET_EDIT) snippet_form_open(a, id);
            else if (MessageBoxW(hwnd, L"Delete this snippet?", L"Delete snippet",
                MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                hb_err err = hb_vault_delete(a->store.vault, id);
                if (err != HB_OK) MessageBoxW(hwnd, L"Could not delete this snippet.", L"Harbor", MB_OK | MB_ICONERROR);
                snippets_refresh(a);
            }
            return 0;
        }
        if ((LOWORD(wp) == ID_KEY_COPY || LOWORD(wp) == ID_KEY_DELETE)
            && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->key_list, LB_GETCURSEL, 0, 0);
            if (sel == LB_ERR) return 0;
            char *id = (char *)SendMessageW(a->key_list, LB_GETITEMDATA, sel, 0);
            if (!id || id == (char *)LB_ERR) return 0;
            if (LOWORD(wp) == ID_KEY_COPY) {
                hb_obj *o = NULL;
                if (hb_vault_get(a->store.vault, id, &o) == HB_OK && o) {
                    const char *pub = hb_obj_get_str(o, "public");
                    int count = pub ? MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, pub, -1, NULL, 0) : 0;
                    HGLOBAL memory = count ? GlobalAlloc(GMEM_MOVEABLE, (SIZE_T)count * sizeof(wchar_t)) : NULL;
                    if (memory) {
                        wchar_t *text = GlobalLock(memory);
                        BOOL converted = text && MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, pub, -1, text, count) > 0;
                        if (text) GlobalUnlock(memory);
                        if (converted && OpenClipboard(hwnd)) {
                            if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, memory)) memory = NULL;
                            CloseClipboard();
                        }
                        if (memory) GlobalFree(memory);
                    }
                }
                hb_obj_free(o);
            } else if (MessageBoxW(hwnd,
                L"Delete this key? Hosts that reference it will use automatic authentication.",
                L"Delete key", MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                hb_key_ref *refs = NULL; size_t count = 0;
                hb_err err = hb_vault_delete_key_cascade(a->store.vault, id, &refs, &count);
                hb_key_refs_free(refs, count);
                if (err != HB_OK) MessageBoxW(hwnd, L"Could not delete this key.", L"Harbor", MB_OK | MB_ICONERROR);
                keys_refresh(a); hb_win_hosts_refresh(a);
            }
            return 0;
        }
        if (LOWORD(wp) == ID_LOCAL_TERMINAL && HIWORD(wp) == BN_CLICKED) {
            hb_win_local_open(hwnd, a->ui_font, a->store.vault);
            return 0;
        }
        if (LOWORD(wp) == ID_SETTINGS_SAVE && HIWORD(wp) == BN_CLICKED) {
            wchar_t term_w[128], font_w[32], scroll_w[32];
            char term[512];
            GetWindowTextW(a->settings_term_theme, term_w, 128);
            GetWindowTextW(a->settings_font_size, font_w, 32);
            GetWindowTextW(a->settings_scrollback, scroll_w, 32);
            int ui_index = (int)SendMessageW(a->settings_ui_theme, CB_GETCURSEL, 0, 0);
            int mode_index=(int)SendMessageW(a->settings_tab_mode,CB_GETCURSEL,0,0);
            int font_size = _wtoi(font_w), scrollback = _wtoi(scroll_w);
            if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, term_w, -1,
                                    term, sizeof(term), NULL, NULL) <= 0
                || strcmp(hb_win_term_palette_find(term)->id, term)
                || ui_index < 0 || mode_index < 0 || mode_index > 2 || font_size < 6 || font_size > 48
                || scrollback < 0 || scrollback > 1000000) {
                MessageBoxW(hwnd, L"Choose a theme, font size from 6 to 48, and scrollback from 0 to 1,000,000.",
                            L"Invalid settings", MB_OK | MB_ICONWARNING);
                return 0;
            }
            hb_obj *settings = NULL;
            if (hb_vault_settings(a->store.vault, &settings) != HB_OK || !settings) {
                MessageBoxW(hwnd, L"Could not load settings from the Vault.", L"Harbor",
                            MB_OK | MB_ICONERROR);
                hb_obj_free(settings); return 0;
            }
            const char *ui_theme = ui_index == 0 ? "system" : ui_index == 1 ? "light" : "dark";
            hb_obj_set_str(settings,"tab_mode",mode_index==1?"always":mode_index==2?"never":"auto");
            hb_obj_set_str(settings, "ui_theme", ui_theme);
            hb_obj_set_str(settings, "theme", term);
            hb_obj_set_int(settings, "font_size", font_size);
            hb_obj_set_int(settings, "scrollback", scrollback);
            hb_err result = hb_vault_put(a->store.vault, settings);
            hb_obj_free(settings);
            if (result == HB_OK) {
                hb_win_theme_load(a);
                hb_win_workspace_reload_tab_mode(a->workspace);
                hb_win_workspace_apply_terminal_theme(a->workspace, term);
            }
            MessageBoxW(hwnd, result == HB_OK ? L"Settings saved." : L"Could not save settings.",
                        L"Harbor", MB_OK | (result == HB_OK ? MB_ICONINFORMATION : MB_ICONERROR));
            hb_win_render_page(a);
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_CONFIG && HIWORD(wp) == BN_CLICKED) {
            hb_win_hosts_sshconfig(a); return 0;
        }
        if ((LOWORD(wp) == ID_HOST_IMPORT || LOWORD(wp) == ID_HOST_EXPORT) &&
            HIWORD(wp) == BN_CLICKED) {
            hb_win_hosts_bundle(a, LOWORD(wp) == ID_HOST_EXPORT);
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_UNDO && HIWORD(wp) == BN_CLICKED) {
            hb_err err = hb_win_host_restore(a->store.vault, &a->host_undo, GetTickCount64());
            if (err == HB_OK) hb_win_hosts_refresh(a);
            else MessageBoxW(hwnd, err == HB_ERR_NOT_FOUND ? L"The undo period has expired or the host is no longer available."
                : L"Could not restore this host. Retry before the undo period expires.",
                L"Undo delete", MB_OK | MB_ICONERROR);
            host_undo_update(a);
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_NEW && HIWORD(wp) == BN_CLICKED) {
            host_form_open(a, NULL, NULL);
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_EDIT && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->host_list, LB_GETCURSEL, 0, 0);
            if (sel != LB_ERR) {
                char *id = (char *)SendMessageW(a->host_list, LB_GETITEMDATA, sel, 0);
                if (id && id != (char *)LB_ERR) host_form_open(a, id, NULL);
            }
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_DELETE && HIWORD(wp) == BN_CLICKED) {
            LRESULT sel = SendMessageW(a->host_list, LB_GETCURSEL, 0, 0);
            if (sel != LB_ERR) {
                char *id = (char *)SendMessageW(a->host_list, LB_GETITEMDATA, sel, 0);
                if (id && id != (char *)LB_ERR && MessageBoxW(hwnd,
                    L"Delete this host from your Vault?", L"Delete host",
                    MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                    if (hb_win_host_delete(a->store.vault, id, &a->host_undo, GetTickCount64()) != HB_OK) {
                        MessageBoxW(hwnd, L"Could not delete this host. Retry after checking the Vault.",
                            L"Delete host", MB_OK | MB_ICONERROR);
                        return 0;
                    }
                    hb_win_workspace_close_host(a->workspace, a->host_undo.id);
                    /* Start the visible undo interval after session cleanup. */
                    a->host_undo.started_ms = GetTickCount64();
                    hb_win_hosts_refresh(a);
                    SetTimer(hwnd, TIMER_HOST_UNDO, 200, NULL);
                    host_undo_update(a);
                }
            }
            return 0;
        }
        if (LOWORD(wp) == ID_HOST_LIST && HIWORD(wp) == LBN_DBLCLK) {
            LRESULT sel = SendMessageW(a->host_list, LB_GETCURSEL, 0, 0);
            if (sel != LB_ERR) {
                char *id = (char *)SendMessageW(a->host_list, LB_GETITEMDATA, sel, 0);
                hb_obj *o = NULL;
                if (id && id != (char *)LB_ERR && hb_vault_get(a->store.vault, id, &o) == HB_OK) {
                    const char *address = hb_obj_get_str(o, "address");
                    wchar_t waddress[256] = L"";
                    if (address) MultiByteToWideChar(CP_UTF8, 0, address, -1, waddress, 256);
                    wchar_t message[512];
                    swprintf_s(message, 512, L"Saved SSH target: %s\r\nSSH transport starts after the Windows core adapter is available.", waddress);
                    MessageBoxW(hwnd, message, L"Harbor", MB_OK | MB_ICONINFORMATION);
                }
                hb_obj_free(o);
            }
            return 0;
        }
        if (HIWORD(wp) == BN_CLICKED && LOWORD(wp) >= 100 && LOWORD(wp) < 100 + HB_WIN_PAGE_COUNT) {
            if(lp && !navigation_ready(a,(HWND)lp)) return 0;
            a->page = (hb_win_page)(LOWORD(wp) - 100);
            if(a->page!=HB_WIN_SESSIONS) a->vault_page=a->page;
            RECT r; GetClientRect(hwnd, &r); layout(a, r.right, r.bottom);
            hb_win_render_page(a);
            return 0;
        }
        if (LOWORD(wp) == 200 && HIWORD(wp) == EN_CHANGE) {
            hb_win_hosts_refresh(a);
            return 0;
        }
        if (LOWORD(wp) == 200 && HIWORD(wp) == EN_MAXTEXT) return 0;
        break;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        RECT r; GetClientRect(hwnd, &r);
        FillRect(dc, &r, a->theme.content);
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_NCDESTROY:
        hb_win_theme_free(&a->theme);
        return DefWindowProcW(hwnd, msg, wp, lp);
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
