#ifndef HB_SSH_OS_H
#define HB_SSH_OS_H
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

/* 解析一行 "K=V"（去引号/CR）到 out；无该行返回 false */
static bool osr_field(const char *txt, const char *key, char *out, size_t cap)
{
    const char *p = txt;
    size_t kl = strlen(key);
    while (*p) {
        const char *nl = strchr(p, '\n');
        size_t ll = nl ? (size_t)(nl - p) : strlen(p);
        if (ll > kl && !memcmp(p, key, kl) && p[kl] == '=') {
            const char *v = p + kl + 1;
            size_t vl = ll - kl - 1;
            if (vl && v[vl - 1] == '\r')
                vl--;
            if (vl >= 2 && (*v == '"' || *v == '\'') &&
                v[vl - 1] == *v) {
                v++;
                vl -= 2;
            }
            if (vl >= cap)
                vl = cap - 1;
            memcpy(out, v, vl);
            out[vl] = 0;
            return true;
        }
        if (!nl)
            break;
        p = nl + 1;
    }
    return false;
}

/* The output is data only: never source/evaluate remote os-release contents. */
static bool hb__ssh_os_parse(const char *text, char *id, size_t id_cap,
                             char *pretty, size_t pretty_cap)
{
    id[0] = pretty[0] = 0;
    if (osr_field(text, "ID", id, id_cap) && id[0]) {
        if (!osr_field(text, "PRETTY_NAME", pretty, pretty_cap) || !pretty[0]) {
            char name[128] = "", version[64] = "";
            osr_field(text, "NAME", name, sizeof name);
            osr_field(text, "VERSION_ID", version, sizeof version);
            snprintf(pretty, pretty_cap, "%s%s%s", name[0] ? name : id,
                     version[0] ? " " : "", version);
        }
        return true;
    }
    if (strstr(text, "Microsoft Windows") || strstr(text, "Microsoft Corporation")) {
        snprintf(id, id_cap, "windows");
        snprintf(pretty, pretty_cap, "Windows");
        return true;
    }
    return false;
}
#endif
