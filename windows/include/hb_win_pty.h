#ifndef HB_WIN_PTY_H
#define HB_WIN_PTY_H

#include <windows.h>
#include <stddef.h>

typedef struct hb_win_pty hb_win_pty;

typedef struct {
    const wchar_t *command_line; /* NULL starts the user's default shell. */
    const wchar_t *working_directory;
    SHORT columns;
    SHORT rows;
} hb_win_pty_opts;

/* Starts a process attached to a Windows ConPTY. The returned pipes are
 * synchronous handles; use a worker thread for reads so the UI stays live. */
BOOL hb_win_pty_shell(wchar_t *path, DWORD capacity);
HRESULT hb_win_pty_spawn(const hb_win_pty_opts *opts, hb_win_pty **out);
HANDLE hb_win_pty_output(hb_win_pty *pty); /* borrowed; do not close */
HRESULT hb_win_pty_write(hb_win_pty *pty, const void *bytes, DWORD length,
                         DWORD *written);
HRESULT hb_win_pty_resize(hb_win_pty *pty, SHORT columns, SHORT rows);
BOOL hb_win_pty_exited(const hb_win_pty *pty);
DWORD hb_win_pty_process_id(const hb_win_pty *pty);
HRESULT hb_win_pty_close(hb_win_pty *pty, DWORD wait_ms, DWORD *exit_code);

#endif
