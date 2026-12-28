#include "hb_win_pty.h"
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

typedef HRESULT (WINAPI *create_pseudo_console_fn)(COORD, HANDLE, HANDLE,
                                                    DWORD, HPCON *);
typedef HRESULT (WINAPI *resize_pseudo_console_fn)(HPCON, COORD);
typedef void (WINAPI *close_pseudo_console_fn)(HPCON);

struct hb_win_pty {
    HPCON console;
    HANDLE input;
    HANDLE output;
    HANDLE process;
    DWORD process_id;
    resize_pseudo_console_fn resize;
    close_pseudo_console_fn close_console;
};

static BOOL load_conpty_api(create_pseudo_console_fn *create,
                            resize_pseudo_console_fn *resize,
                            close_pseudo_console_fn *close_console)
{
    HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
    if (!kernel) return FALSE;
    *create = (create_pseudo_console_fn)(void *)GetProcAddress(kernel, "CreatePseudoConsole");
    *resize = (resize_pseudo_console_fn)(void *)GetProcAddress(kernel, "ResizePseudoConsole");
    *close_console = (close_pseudo_console_fn)(void *)GetProcAddress(kernel, "ClosePseudoConsole");
    return *create && *resize && *close_console;
}

BOOL hb_win_pty_shell(wchar_t *path, DWORD capacity)
{
    DWORD n = GetEnvironmentVariableW(L"HARBOR_SHELL", path, capacity);
    if (!n) n = GetEnvironmentVariableW(L"POWERSHELL_EXE", path, capacity);
    if (!n) {
        n = SearchPathW(NULL, L"pwsh.exe", NULL, capacity, path, NULL);
        if (!n || n >= capacity) n = SearchPathW(NULL, L"powershell.exe", NULL, capacity, path, NULL);
    }
    if (!n || n >= capacity) n = GetEnvironmentVariableW(L"COMSPEC", path, capacity);
    return n && n < capacity;
}

HRESULT hb_win_pty_spawn(const hb_win_pty_opts *opts, hb_win_pty **out)
{
    create_pseudo_console_fn create_console = NULL;
    resize_pseudo_console_fn resize_console = NULL;
    close_pseudo_console_fn close_console = NULL;
    SECURITY_ATTRIBUTES sa = { sizeof(sa), NULL, TRUE };
    HANDLE input_read = NULL, input_write = NULL;
    HANDLE output_read = NULL, output_write = NULL;
    HPCON console = NULL;
    STARTUPINFOEXW startup = {0};
    PROCESS_INFORMATION process = {0};
    SIZE_T attr_size = 0;
    BOOL attr_initialized = FALSE;
    wchar_t *command = NULL;
    hb_win_pty *pty = NULL;
    HRESULT hr;
    COORD size;

    if (!out) return E_POINTER;
    *out = NULL;
    if (!load_conpty_api(&create_console, &resize_console, &close_console))
        return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
    size.X = opts && opts->columns > 0 ? opts->columns : 80;
    size.Y = opts && opts->rows > 0 ? opts->rows : 24;
    if (!CreatePipe(&input_read, &input_write, &sa, 0)
        || !CreatePipe(&output_read, &output_write, &sa, 0)) {
        hr = HRESULT_FROM_WIN32(GetLastError()); goto cleanup;
    }
    SetHandleInformation(input_write, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(output_read, HANDLE_FLAG_INHERIT, 0);
    hr = create_console(size, input_read, output_write, 0, &console);
    if (FAILED(hr)) goto cleanup;
    CloseHandle(input_read); input_read = NULL;
    CloseHandle(output_write); output_write = NULL;

    InitializeProcThreadAttributeList(NULL, 1, 0, &attr_size);
    startup.lpAttributeList = HeapAlloc(GetProcessHeap(), 0, attr_size);
    if (!startup.lpAttributeList) { hr = E_OUTOFMEMORY; goto cleanup; }
    if (!InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &attr_size)) {
        hr = HRESULT_FROM_WIN32(GetLastError()); goto cleanup;
    }
    attr_initialized = TRUE;
    if (!UpdateProcThreadAttribute(startup.lpAttributeList, 0,
        PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, console, sizeof(console), NULL, NULL)) {
        hr = HRESULT_FROM_WIN32(GetLastError()); goto cleanup;
    }
    startup.StartupInfo.cb = sizeof(startup);
    /* On Windows 10 1809 the child can otherwise inherit the caller's CRT
     * standard handles and send output outside the pseudoconsole. Explicit
     * null handles let the console subsystem supply its own handles. */
    startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    command = _wcsdup(opts && opts->command_line ? opts->command_line
                                                 : L"%COMSPEC% /Q");
    if (!command) { hr = E_OUTOFMEMORY; goto cleanup; }
    if (!opts || !opts->command_line) {
        wchar_t shell[32768];
        if (!hb_win_pty_shell(shell, 32768)) { hr = HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND); goto cleanup; }
        free(command);
        size_t len = wcslen(shell) + 16;
        command = malloc(len * sizeof(wchar_t));
        if (!command) { hr = E_OUTOFMEMORY; goto cleanup; }
        const wchar_t *base = wcsrchr(shell, L'\\');
        base = base ? base + 1 : shell;
        BOOL is_cmd = _wcsicmp(base, L"cmd.exe") == 0;
        swprintf_s(command, len, is_cmd ? L"\"%s\" /Q" : L"\"%s\" -NoLogo", shell);
    }
    if (!CreateProcessW(NULL, command, NULL, NULL, FALSE,
        EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
        NULL, opts ? opts->working_directory : NULL,
        &startup.StartupInfo, &process)) {
        hr = HRESULT_FROM_WIN32(GetLastError()); goto cleanup;
    }
    pty = calloc(1, sizeof(*pty));
    if (!pty) { TerminateProcess(process.hProcess, ERROR_OUTOFMEMORY); hr = E_OUTOFMEMORY; goto cleanup; }
    pty->console = console; console = NULL;
    pty->input = input_write; input_write = NULL;
    pty->output = output_read; output_read = NULL;
    pty->process = process.hProcess; process.hProcess = NULL;
    pty->process_id = process.dwProcessId;
    pty->resize = resize_console; pty->close_console = close_console;
    *out = pty;
    hr = S_OK;

cleanup:
    if (attr_initialized)
        DeleteProcThreadAttributeList(startup.lpAttributeList);
    if (startup.lpAttributeList)
        HeapFree(GetProcessHeap(), 0, startup.lpAttributeList);
    if (process.hThread) CloseHandle(process.hThread);
    if (process.hProcess) CloseHandle(process.hProcess);
    if (command) free(command);
    if (input_read) CloseHandle(input_read);
    if (input_write) CloseHandle(input_write);
    if (output_read) CloseHandle(output_read);
    if (output_write) CloseHandle(output_write);
    if (console) close_console(console);
    return hr;
}

HANDLE hb_win_pty_output(hb_win_pty *pty)
{
    return pty ? pty->output : INVALID_HANDLE_VALUE;
}

HRESULT hb_win_pty_write(hb_win_pty *pty, const void *bytes, DWORD length,
                         DWORD *written)
{
    DWORD discarded;
    if (written) *written = 0;
    if (!pty || (!bytes && length)) return E_INVALIDARG;
    if (!WriteFile(pty->input, bytes, length, written ? written : &discarded, NULL))
        return HRESULT_FROM_WIN32(GetLastError());
    return S_OK;
}

HRESULT hb_win_pty_resize(hb_win_pty *pty, SHORT columns, SHORT rows)
{
    COORD size;
    if (!pty || columns <= 0 || rows <= 0) return E_INVALIDARG;
    size.X = columns; size.Y = rows;
    return pty->resize(pty->console, size);
}

BOOL hb_win_pty_exited(const hb_win_pty *pty)
{
    return pty && WaitForSingleObject(pty->process, 0) == WAIT_OBJECT_0;
}

DWORD hb_win_pty_process_id(const hb_win_pty *pty)
{
    return pty ? pty->process_id : 0;
}

HRESULT hb_win_pty_close(hb_win_pty *pty, DWORD wait_ms, DWORD *exit_code)
{
    DWORD wait, code = 0;
    if (exit_code) *exit_code = 0;
    if (!pty) return S_OK;
    wait = WaitForSingleObject(pty->process, wait_ms);
    if (wait == WAIT_TIMEOUT) {
        TerminateProcess(pty->process, ERROR_CANCELLED);
        WaitForSingleObject(pty->process, INFINITE);
    } else if (wait == WAIT_FAILED) {
        HRESULT hr = HRESULT_FROM_WIN32(GetLastError());
        pty->close_console(pty->console);
        CloseHandle(pty->process); CloseHandle(pty->input); CloseHandle(pty->output);
        free(pty); return hr;
    }
    GetExitCodeProcess(pty->process, &code);
    pty->close_console(pty->console);
    if (exit_code) *exit_code = code;
    CloseHandle(pty->process); CloseHandle(pty->input); CloseHandle(pty->output);
    free(pty);
    return S_OK;
}
