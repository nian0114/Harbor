#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <harbor/harbor_core.h>
#include "sshcfg_win.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)
static int write_config(const wchar_t *path, const char *text, size_t length)
{
    FILE *f = _wfopen(path, L"wb");
    if (!f) return 0;
    int ok = fwrite(text, 1, length, f) == length;
    return fclose(f) == 0 && ok;
}
#define WRITE(path, text) REQUIRE(write_config(path, text, sizeof(text)-1))

int main(void)
{
    wchar_t directory[32768];
    DWORD n = GetEnvironmentVariableW(L"HARBOR_DATA_DIR", directory, 32768);
    REQUIRE(n && n < 32768 && SetCurrentDirectoryW(directory));
    REQUIRE(CreateDirectoryW(L"\x914d\x7f6e", NULL));
    REQUIRE(SetCurrentDirectoryW(L"\x914d\x7f6e"));
    REQUIRE(CreateDirectoryW(L"parts", NULL));
    /* Deliberately create in reverse order; first matching option must win. */
    WRITE(L"parts/20.conf", "Host *\n User second\n");
    WRITE(L"parts/10.conf", "\xef\xbb\xbfHost * !excluded\n User first\n");
    WRITE(L"parts/.hidden.conf", "Host hidden\n");
    WRITE(L"config", "\xef\xbb\xbfInclude parts/[12]*.conf\n"
        "Host target\n HostName target.example\n Port 2202\n"
        " IdentityFile C:/Users/example/id_ed25519\n ProxyJump outer,inner\n"
        "Host excluded\n HostName excluded.example\n");
    hb_sshcfg config = {0};
    REQUIRE(hb_sshcfg_parse_file("config", &config) == HB_OK);
    REQUIRE(config.n == 2 && config.nwarn == 0);
    REQUIRE(!strcmp(config.hosts[0].user, "first"));
    REQUIRE(!strcmp(config.hosts[1].user, "second"));
    REQUIRE(config.hosts[0].port == 2202);
    REQUIRE(!strcmp(config.hosts[0].identity_file, "C:/Users/example/id_ed25519"));
    REQUIRE(config.hosts[0].proxy_jump && !strcmp(config.hosts[0].proxy_jump[0], "outer"));
    REQUIRE(!strcmp(config.hosts[0].proxy_jump[1], "inner"));
    hb_sshcfg_free(&config);
    /* Include resolves beside a Unicode config path, including backslashes. */
    REQUIRE(SetCurrentDirectoryW(L".."));
    REQUIRE(hb_sshcfg_parse_file("\xe9\x85\x8d\xe7\xbd\xae\\config", &config) == HB_OK);
    REQUIRE(config.n == 2 && !strcmp(config.hosts[0].user, "first"));
    hb_sshcfg_free(&config);
    REQUIRE(SetCurrentDirectoryW(L"\x914d\x7f6e"));
    char **paths = NULL; size_t count = 0;
    REQUIRE(hb_cfg_win_glob("parts/*.conf", &paths, &count) == HB_OK && count == 2);
    REQUIRE(!strcmp(paths[0], "parts/10.conf") && !strcmp(paths[1], "parts/20.conf"));
    hb_strfreev(paths, count);
    REQUIRE(hb_cfg_win_glob("missing/*.conf", &paths, &count) == HB_OK && count == 0);
    hb_strfreev(paths, count);
    REQUIRE(CreateDirectoryW(L"literal[dir]", NULL));
    WRITE(L"literal[dir]/one.conf", "Host literal\n");
    REQUIRE(hb_cfg_win_glob("literal*/one.conf", &paths, &count) == HB_OK && count == 1);
    REQUIRE(!strcmp(paths[0], "literal[dir]/one.conf"));
    hb_strfreev(paths, count);
    REQUIRE(hb_cfg_win_match("Web-?*", "web-a1"));
    REQUIRE(!hb_cfg_win_match("web-[!0-9]", "web-4"));
    WRITE(L"invalid", "Host valid\n\0Host hidden\n");
    REQUIRE(hb_sshcfg_parse_file("invalid", &config) == HB_ERR_INVALID && config.n == 0);
    hb_sshcfg_free(&config);
    REQUIRE(hb_sshcfg_parse_file("missing", &config) == HB_ERR_IO);
    puts("Windows Unicode config, Include ordering, patterns and invalid input: OK");
    return 0;
}
