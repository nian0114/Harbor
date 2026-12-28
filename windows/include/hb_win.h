#ifndef HB_WIN_H
#define HB_WIN_H

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <harbor/harbor_core.h>
#include "hb_win_theme.h"
#include "hb_win_host_store.h"
#include "hb_win_layout.h"

typedef struct {
    hb_vault *vault;
    wchar_t data_dir[MAX_PATH];
    uint8_t dek[32];
} hb_win_store;

typedef enum {
    HB_WIN_HOSTS,
    HB_WIN_SESSIONS,
    HB_WIN_KEYS,
    HB_WIN_FORWARD,
    HB_WIN_SNIPPETS,
    HB_WIN_KNOWN,
    HB_WIN_LOGS,
    HB_WIN_SHARED,
    HB_WIN_SETTINGS,
    HB_WIN_PAGE_COUNT
} hb_win_page;

typedef struct hb_win_app {
    hb_win_theme theme;
    HWND hwnd;
    HWND sidebar;
    HWND navigation, navigation_space;
    int navigation_scroll;
    BOOL navigation_layout;
    HWND workspace;
    HWND forward;
    HWND quick_connect;
    HWND command_palette;
    UINT command_release_key;
    HWND page_title;
    HWND page_body;
    HWND host_list;
    HWND key_list;
    HWND snippet_list;
    HWND known_list;
    HWND host_new;
    HWND host_edit;
    HWND host_delete;
    HWND key_new;
    HWND key_import;
    HWND key_delete;
    HWND key_copy;
    HWND snippet_new;
    HWND snippet_edit;
    HWND snippet_delete;
    HWND snippet_send;
    HWND known_import;
    HWND known_export;
    HWND known_delete;
    HWND logs_export;
    HWND logs_clear;
    HWND settings_ui_theme;
    HWND settings_term_theme;
    HWND settings_font_size;
    HWND settings_scrollback;
    HWND settings_save, settings_tab_mode;
    HWND settings_labels[5];
    HWND status;
    HWND host_undo_notice, host_undo_button;
    hb_win_host_undo host_undo;
    hb_win_store store;
    hb_win_page page, vault_page;
    HFONT ui_font;
    HFONT title_font;
} hb_win_app;

HWND hb_win_forward_create(hb_win_app *app);
BOOL hb_win_forward_key(hb_win_app *app, MSG *message);
void hb_win_forward_autostart(HWND owner, const char *host_id);
hb_session *hb_win_host_forward(hb_win_app *app, const char *id, const hb_pf_rule *rule, char **error);
hb_session *hb_win_host_sftp(hb_win_app *app, const char *id);
void hb_win_sftp_open(hb_win_app *app);
void hb_win_sftp_close_host(HWND tab, const char *id);
BOOL hb_win_sftp_pending(HWND tab);
BOOL hb_win_sftp_key(MSG *msg);
BOOL hb_win_command_key(hb_win_app *app, MSG *msg);
BOOL hb_win_navigation_key(hb_win_app *app, MSG *msg);
typedef struct { uint64_t tab, pane; } hb_win_slot;
/* A duplicate opens a fresh session; its source may be an inactive tab.
 * Revalidate after modal credential preparation, before creating any session. */
typedef struct {
    HWND workspace, terminal;
    hb_win_slot slot;
    uint64_t generation;
} hb_win_tab_source;
BOOL hb_win_terminal_can_duplicate(HWND terminal);
void hb_win_terminal_duplicate(const hb_win_tab_source *source);
BOOL hb_win_workspace_copy_valid(const hb_win_tab_source *source);
BOOL hb_win_workspace_copy_attach(const hb_win_tab_source *source, HWND terminal);
void hb_win_host_duplicate(hb_win_app *app, hb_obj *host, const hb_win_tab_source *source);
void hb_win_ssh_copy(hb_win_app *app, const hb_ssh_opts *opts, const hb_obj *host,
                    const hb_win_tab_source *source);

typedef enum {
    HB_WIN_WORKSPACE_SPLIT_RIGHT, HB_WIN_WORKSPACE_SPLIT_DOWN,
    HB_WIN_WORKSPACE_GRID, HB_WIN_WORKSPACE_DETACH,
    HB_WIN_WORKSPACE_BROADCAST_START, HB_WIN_WORKSPACE_BROADCAST_STOP
} hb_win_workspace_action;
/* Palette commands retain the original scope, including empty picker slots.
 * Availability can be read while the palette disables its owner; execution
 * requires an enabled owner and revalidates the complete snapshot. */
typedef struct {
    HWND workspace;
    hb_win_slot slot;
    hb_win_layout layout;
    HWND contents[HB_WIN_PANES];
    uint64_t generations[HB_WIN_PANES], broadcast_revision;
} hb_win_workspace_target;
BOOL hb_win_workspace_capture(HWND workspace, hb_win_workspace_target *target);
BOOL hb_win_workspace_action_available(const hb_win_workspace_target *target, hb_win_workspace_action action);
BOOL hb_win_workspace_execute(const hb_win_workspace_target *target, hb_win_workspace_action action);
HWND hb_win_workspace_create(hb_win_app *app);
void hb_win_workspace_reload_tab_mode(HWND workspace);
BOOL hb_win_workspace_slot_valid(HWND workspace, const hb_win_slot *slot);
BOOL hb_win_workspace_slot_for(HWND workspace, HWND content, hb_win_slot *slot);
BOOL hb_win_workspace_new_at(HWND workspace, const hb_win_slot *slot);
void hb_win_new_tab_open(hb_win_app *app);
BOOL hb_win_new_tab_is(HWND page);
BOOL hb_win_new_tab_key(hb_win_app *app, MSG *msg);
void hb_win_new_tabs_refresh(hb_win_app *app);
int hb_win_search_score(const wchar_t *query, const wchar_t *title, const wchar_t *keywords);
hb_obj *hb_win_quick_target(const wchar_t *input);
void hb_win_host_form_at(hb_win_app *app, hb_obj *draft, const hb_win_slot *slot);
BOOL hb_win_workspace_attach(HWND workspace, HWND terminal, const hb_win_slot *slot);
void hb_win_workspace_focus(HWND workspace, HWND terminal);
BOOL hb_win_terminal_is_terminal(HWND terminal);
BOOL hb_win_terminal_live(HWND terminal);
uint64_t hb_win_terminal_generation(HWND terminal);
BOOL hb_win_workspace_confirm_close(HWND workspace);
BOOL hb_win_workspace_input(HWND workspace, HWND source, const hb_input_event *event);
void hb_win_local_open_at(hb_win_app *app, const hb_win_slot *slot);
void hb_win_ssh_open_at(hb_win_app *app, const hb_ssh_opts *opts, const hb_obj *source, const hb_win_slot *slot);
void hb_win_host_open_at(hb_win_app *app, const char *id, const hb_win_slot *slot);
BOOL hb_win_workspace_add(HWND workspace, HWND terminal);
void hb_win_workspace_remove(HWND workspace, HWND terminal);
void hb_win_workspace_title(HWND workspace, HWND terminal, const wchar_t *title);
void hb_win_workspace_close_host(HWND workspace, const char *id);
BOOL hb_win_terminal_matches_host(HWND terminal, const char *id);
void hb_win_workspace_apply_terminal_theme(HWND workspace, const char *id);
void hb_win_terminal_apply_theme(HWND terminal, const char *id);
BOOL hb_win_workspace_key(hb_win_app *app, MSG *msg);
hb_err hb_win_trust_save(hb_vault *vault, const char *extra);
BOOL hb_win_store_open(hb_win_store *store);
void hb_win_store_close(hb_win_store *store);
void hb_win_render_page(hb_win_app *app);
void hb_win_hosts_refresh(hb_win_app *app);
void hb_win_hosts_sshconfig(hb_win_app *app);
void hb_win_hosts_bundle(hb_win_app *app, BOOL exporting);
void hb_win_local_open(HWND owner, HFONT font, hb_vault *vault);
void hb_win_ssh_open(HWND owner, HFONT font, hb_vault *vault, const hb_ssh_opts *opts, const hb_obj *source);
BOOL hb_win_terminal_can_reconnect(HWND terminal);
BOOL hb_win_ssh_restart(HWND terminal, const hb_ssh_opts *opts, const hb_obj *source);
void hb_win_host_reconnect(HWND owner, HWND terminal, hb_obj *source);
char *hb_win_prompt(HWND owner, const wchar_t *title, const wchar_t *label, BOOL secret);
char *hb_win_prompt_value(HWND owner, const wchar_t *title, const wchar_t *label, const char *initial);
BOOL hb_win_permissions(HWND owner, const wchar_t *filename, unsigned *mode);
typedef struct {
    HWND terminal;
    uint64_t generation;
    hb_input_snapshot input;
} hb_win_input_target;
HWND hb_win_workspace_active(HWND workspace);
BOOL hb_win_workspace_select(HWND workspace, HWND terminal);
BOOL hb_win_terminal_in_scope(HWND terminal, const char *scope);
BOOL hb_win_terminal_capture(HWND terminal, hb_win_input_target *target);
BOOL hb_win_terminal_broadcast_capture(HWND terminal, hb_win_input_target *target);
BOOL hb_win_terminal_broadcast_write(hb_win_input_target *target, const hb_input_event *event);
typedef struct { const wchar_t *label; BOOL allowed, checked; } hb_win_broadcast_choice;
BOOL hb_win_broadcast_choose(HWND owner, const hb_win_broadcast_choice *choices,
                             int count, unsigned *selected);
BOOL hb_win_terminal_deliver(const hb_win_input_target *target, const char *body, BOOL run);
void hb_win_snippet_send(hb_win_app *app, const char *id);
LRESULT CALLBACK hb_win_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

#endif
