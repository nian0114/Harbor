#include "hb_win.h"
#include <harbor/hostio.h>
#include <commdlg.h>
#include "hb_win_bundle_file.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

static BOOL append_line(wchar_t *message, size_t capacity, const char *line)
{
    size_t used = wcslen(message);
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, line, -1, NULL, 0);
    if (n <= 0 || used + (size_t)n + 64 >= capacity) return FALSE;
    wcscat_s(message, capacity, L"\r\n");
    return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, line, -1,
        message + used + 2, (int)(capacity - used - 2)) != 0;
}

void hb_win_hosts_sshconfig(hb_win_app *app)
{
    wchar_t path[32768] = L"";
    OPENFILENAMEW dialog = {0};
    dialog.lStructSize = sizeof(dialog); dialog.hwndOwner = app->hwnd;
    dialog.lpstrFilter = L"OpenSSH config files\0config;*.conf\0All files\0*.*\0\0";
    dialog.lpstrFile = path; dialog.nMaxFile = 32768;
    dialog.lpstrTitle = L"Import OpenSSH configuration";
    dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetOpenFileNameW(&dialog)) return;
    int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
    char *file = bytes ? malloc((size_t)bytes) : NULL;
    if (file) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, file, bytes, NULL, NULL);
    hb_sshcfg config = {0};
    hb_err err = file ? hb_sshcfg_parse_file(file, &config) : HB_ERR_NOMEM;
    free(file);
    if (err != HB_OK) {
        MessageBoxW(app->hwnd, L"Could not parse the configuration. Select a UTF-8 file up to 1 MiB and check its Include paths.",
            L"Import OpenSSH configuration", MB_OK | MB_ICONERROR);
        hb_sshcfg_free(&config); return;
    }
    wchar_t message[8192];
    swprintf_s(message, 8192,
        L"Found %zu host aliases and %zu parser warnings.\r\nExisting hosts with the same alias are kept. IdentityFile paths and ProxyJump routes are imported; private keys and passwords are not copied.\r\n\r\nHosts:",
        config.n, config.nwarn);
    for (size_t i = 0; i < config.n; ++i) {
        if (i == 20 || !append_line(message, 8192, config.hosts[i].alias)) {
            wcscat_s(message, 8192, L"\r\nAdditional hosts omitted from preview."); break;
        }
    }
    if (config.nwarn) wcscat_s(message, 8192, L"\r\n\r\nParser warnings:");
    for (size_t i = 0; i < config.nwarn; ++i) {
        if (!append_line(message, 8192, config.warnings[i])) {
            wcscat_s(message, 8192, L"\r\nAdditional warnings omitted."); break;
        }
    }
    if (!config.n) {
        MessageBoxW(app->hwnd, message, L"No hosts to import", MB_OK | MB_ICONINFORMATION);
        hb_sshcfg_free(&config); return;
    }
    if (MessageBoxW(app->hwnd, message, L"Import these OpenSSH hosts?",
        MB_OKCANCEL | MB_DEFBUTTON2 | (config.nwarn ? MB_ICONWARNING : MB_ICONQUESTION)) != IDOK) {
        hb_sshcfg_free(&config); return;
    }
    hb_import_result result = {0};
    err = hb_hosts_import_sshcfg(app->store.vault, &config, &result);
    hb_sshcfg_free(&config);
    hb_win_hosts_refresh(app);
    swprintf_s(message, 8192, L"%ls\r\nCreated hosts: %zu\r\nCreated jump hosts: %zu\r\nSkipped aliases: %zu\r\nImport warnings: %zu",
        err == HB_OK ? L"Import finished." : L"Import did not finish. Some records may have been saved. Review the hosts before retrying.",
        result.created, result.jumps_created, result.skipped, result.nwarn);
    for (size_t i = 0; i < result.nwarn; ++i) {
        if (!append_line(message, 8192, result.warnings[i])) {
            wcscat_s(message, 8192, L"\r\nAdditional warnings omitted."); break;
        }
    }
    MessageBoxW(app->hwnd, message, L"Import OpenSSH configuration", MB_OK |
        (err != HB_OK ? MB_ICONERROR : result.nwarn ? MB_ICONWARNING : MB_ICONINFORMATION));
    hb_import_result_free(&result);
}

void hb_win_hosts_bundle(hb_win_app *app, BOOL exporting)
{
    wchar_t path[32768] = L"";
    if (exporting) wcscpy_s(path, 32768, L"harbor-hosts.json");
    OPENFILENAMEW dialog = {0};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = app->hwnd;
    dialog.lpstrFilter = L"Harbor host bundles (*.json)\0*.json\0All files\0*.*\0\0";
    dialog.lpstrFile = path;
    dialog.nMaxFile = 32768;
    dialog.lpstrDefExt = L"json";
    dialog.lpstrTitle = exporting ? L"Export hosts (without credentials)" : L"Import hosts";
    dialog.Flags = OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR |
        (exporting ? OFN_OVERWRITEPROMPT : OFN_FILEMUSTEXIST);
    if (!(exporting ? GetSaveFileNameW(&dialog) : GetOpenFileNameW(&dialog))) return;
    char *text = NULL;
    hb_err err;
    if (exporting) {
        err = hb_hosts_export_json(app->store.vault, &text);
        if (err == HB_OK && text) err = hb_win_bundle_write(path, text);
        else if (err == HB_OK) err = HB_ERR_IO;
        free(text);
        MessageBoxW(app->hwnd, err == HB_OK ?
            L"Hosts and groups exported. Passwords and private keys are not included." :
            L"Could not export hosts. The destination file was not replaced.",
            L"Export hosts", MB_OK | (err == HB_OK ? MB_ICONINFORMATION : MB_ICONERROR));
        return;
    }
    err = hb_win_bundle_read(path, &text);
    if (err != HB_OK) {
        MessageBoxW(app->hwnd, L"Could not read the host bundle. Select a UTF-8 JSON file up to 8 MiB.",
            L"Import hosts", MB_OK | MB_ICONERROR);
        return;
    }
    if (MessageBoxW(app->hwnd,
        L"Import hosts and groups from this file? Existing matching hosts are kept. Passwords and private keys are not imported.",
        L"Import hosts", MB_OKCANCEL | MB_ICONQUESTION | MB_DEFBUTTON2) != IDOK) {
        free(text); return;
    }
    hb_import_result result = {0};
    err = hb_hosts_import_json(app->store.vault, text, &result);
    free(text);
    /* The core may have committed some objects before a write failure. */
    hb_win_hosts_refresh(app);
    wchar_t message[8192];
    swprintf_s(message, 8192, L"%ls\r\nCreated hosts: %zu\r\nSkipped hosts: %zu\r\nWarnings: %zu",
        err == HB_OK ? L"Import finished." : L"Import did not finish. Some records may have been saved; retry after resolving the error.",
        result.created, result.skipped, result.nwarn);
    for (size_t i = 0; i < result.nwarn; ++i) {
        size_t used = wcslen(message);
        int needed = MultiByteToWideChar(CP_UTF8, 0, result.warnings[i], -1, NULL, 0);
        if (needed <= 0) continue;
        if (used + needed + 64 >= 8192) {
            wcscat_s(message, 8192, L"\r\nAdditional warnings omitted.");
            break;
        }
        wcscat_s(message, 8192, L"\r\n");
        MultiByteToWideChar(CP_UTF8, 0, result.warnings[i], -1,
            message + used + 2, (int)(8192 - used - 2));
    }
    MessageBoxW(app->hwnd, message, L"Import hosts", MB_OK |
        (err != HB_OK ? MB_ICONERROR : result.nwarn ? MB_ICONWARNING : MB_ICONINFORMATION));
    hb_import_result_free(&result);
}
