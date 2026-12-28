#include "hb_win_pty.h"
#include <stdio.h>
#include <string.h>

static int contains(const char *bytes, size_t length, const char *needle)
{
    size_t n = strlen(needle);
    for (size_t i = 0; i + n <= length; ++i)
        if (!memcmp(bytes + i, needle, n)) return 1;
    return 0;
}

/* Standalone Win10 smoke test: no shared-core or remote-server dependency. */
int main(int argc, char **argv)
{
    FreeConsole(); /* Match the GUI client before opening report handles. */
    if (argc > 1) {
        freopen(argv[1], "w", stdout);
        freopen(argv[1], "a", stderr);
    }
    hb_win_pty *pty = NULL;
    hb_win_pty_opts opts = { L"cmd.exe /Q", NULL, 80, 24 };
    char output[32768] = {0};
    size_t used = 0;
    DWORD written = 0, code = 0;
    /* The expected result never appears literally in the echoed command. */
    const char command[] = "set HB_SMOKE=CONPTY_OK\recho HARBOR_%HB_SMOKE%\r";
    HRESULT hr = hb_win_pty_spawn(&opts, &pty);
    if (FAILED(hr)) { fprintf(stderr, "spawn: 0x%08lx\n", (unsigned long)hr); return 1; }
    hr = hb_win_pty_resize(pty, 100, 30);
    if (FAILED(hr)) { hb_win_pty_close(pty, 1000, NULL); return 2; }
    hr = hb_win_pty_write(pty, command, sizeof(command)-1, &written);
    if (FAILED(hr) || written != sizeof(command)-1) {
        hb_win_pty_close(pty, 1000, NULL); return 3;
    }
    ULONGLONG deadline = GetTickCount64() + 10000;
    while (GetTickCount64() < deadline && used < sizeof(output)-1) {
        DWORD available = 0, got = 0;
        HANDLE pipe = hb_win_pty_output(pty);
        if (!PeekNamedPipe(pipe, NULL, 0, NULL, &available, NULL)) break;
        if (!available) { Sleep(10); continue; }
        DWORD capacity = (DWORD)(sizeof(output)-used-1);
        if (!ReadFile(pipe, output+used, available < capacity ? available : capacity, &got, NULL)) break;
        used += got; output[used] = 0;
        if (contains(output, used, "HARBOR_CONPTY_OK")) break;
    }
    hb_win_pty_write(pty, "exit\r", 5, NULL);
    hr = hb_win_pty_close(pty, 1000, &code);
    if (FAILED(hr) || code != 0 || !contains(output, used, "HARBOR_CONPTY_OK")) {
        fprintf(stdout, "exit=%lu close=0x%08lx output=%s\n",
                (unsigned long)code, (unsigned long)hr, output);
        for (size_t i = 0; i < used; ++i) fprintf(stdout, "%02x ", (unsigned char)output[i]);
        return 4;
    }
    puts("ConPTY spawn, resize, input, output and exit: OK");
    return 0;
}
