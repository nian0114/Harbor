/* Optional real-server acceptance. No credentials compiled into the binary.
 * Fixture must print HARBOR_REMOTE_OK then exit successfully. */
#include "hb_win.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int run(const char *host, int port, const char *user, const char *key,
               int reject, int cancel)
{
    hb_ssh_opts opts = {0};
    opts.target.host=host; opts.target.port=port; opts.target.user=user;
    opts.target.auth=HB_SSH_AUTH_KEY; opts.target.identity_file=key;
    opts.command="printf HARBOR_REMOTE_OK"; opts.connect_timeout_s=5;
    hb_session *s=hb_session_new_ssh(&opts,24,100,100);
    if(!s) return 1;
    int hostkey=0,connected=0,exited=0,code=-1,error=0;
    int64_t deadline=hb_now_ms()+15000;
    while(!exited && hb_now_ms()<deadline) {
        hb_sess_event ev;
        while(hb_session_next_event(s,&ev)) {
            if(ev.type==HB_SESS_EV_HOSTKEY) {
                hostkey++;
                if(cancel) hb_session_close(s);
                else hb_session_hostkey_reply(s,!reject);
            }
            if(ev.type==HB_SESS_EV_CONNECTED) connected=1;
            if(ev.type==HB_SESS_EV_ERROR) {
                error=ev.code;
                if(!reject && !cancel) fprintf(stderr,"SSH error %d: %s / %s\n",error,
                    ev.text?ev.text:"",ev.text2?ev.text2:"");
            }
            if(ev.type==HB_SESS_EV_EXIT) { exited=1; code=ev.code; }
            hb_sess_event_clear(&ev);
        }
        Sleep(5);
    }
    char *text=hb_vt_get_text(hb_session_vt(s),0,0,23,99,false);
    int ok=hostkey==1 && exited;
    if(reject || cancel) ok=ok && !connected &&
        (error==(cancel?HB_SSH_ERR_CANCELLED:HB_SSH_ERR_HOSTKEY_REJECTED));
    else ok=ok && connected && code==0 && text && strstr(text,"HARBOR_REMOTE_OK");
    if(!ok) fprintf(stderr,"hostkey=%d connected=%d exited=%d code=%d error=%d output=%s\n",
        hostkey,connected,exited,code,error,text?text:"");
    free(text); hb_session_free(s);
    return ok?0:2;
}
typedef struct { int count, invalid; const char *host_id; } log_check;
static bool check_log(const hb_log *row, void *ud)
{
    log_check *check = ud;
    ++check->count;
    if (!row->proto || strcmp(row->proto, "SSH") || !row->result ||
        strcmp(row->result, "ok") || row->duration_s < 0 || row->ts <= 0 ||
        !row->user || !row->host) ++check->invalid;
    if(check->host_id && (!row->host_id || strcmp(row->host_id,check->host_id))) ++check->invalid;
    return true;
}

int main(int argc,char **argv)
{
    if((argc==2 && !strcmp(argv[1],"--seed-tab-settings")) ||
       (argc==3 && !strcmp(argv[1],"--check-tab-settings"))) {
        wchar_t dir[MAX_PATH];
        if(!GetEnvironmentVariableW(L"HARBOR_DATA_DIR",dir,MAX_PATH) ||
           !wcsstr(dir,L"harbor-tab-mode-")) return 43;
        hb_win_store store={0};hb_obj *settings=NULL;
        if(hb_core_init() || !hb_win_store_open(&store) ||
           hb_vault_settings(store.vault,&settings)!=HB_OK || !settings) return 44;
        int result=0;
        if(argc==2) {
            hb_obj_set_str(settings,"tab_mode","future-unknown-mode");
            hb_obj_set_int(settings,"font_size",17);
            hb_obj_set_int(settings,"scrollback",23456);
            hb_obj_set_double(settings,"line_height",1.7);
            hb_obj_set_bool(settings,"autocomplete",true);
            if(hb_vault_put(store.vault,settings)!=HB_OK) result=45;
        } else {
            const char *mode=hb_obj_get_str(settings,"tab_mode");
            if(!mode || strcmp(mode,argv[2]) ||
               hb_obj_get_int(settings,"font_size",0)!=17 ||
               hb_obj_get_int(settings,"scrollback",0)!=23456 ||
               hb_obj_get_double(settings,"line_height",0)!=1.7 ||
               !hb_obj_get_bool(settings,"autocomplete",false)) result=46;
        }
        hb_obj_free(settings);hb_win_store_close(&store);return result;
    }
    if(argc==2 && !strcmp(argv[1],"--prepare-new-tab")) {
        wchar_t dir[MAX_PATH];
        if(!GetEnvironmentVariableW(L"HARBOR_DATA_DIR",dir,MAX_PATH) ||
           !wcsstr(dir,L"harbor-palette-new-tab-")) return 40;
        hb_win_store store={0};
        if(hb_core_init() || !hb_win_store_open(&store)) return 41;
        hb_obj *group=hb_obj_new("group");
        hb_obj_set_str(group,"name","New Tab team");
        hb_err result=hb_vault_put(store.vault,group);
        const char *names[]={"Recent by identity","Legacy same address","Unsupported saved",
            "\xe6\x9c\xac\xe5\x9c\xb0\xe5\xb7\xa5\xe4\xbd\x9c"};
        for(int i=0;i<4;++i) {
            hb_obj *host=hb_obj_new("host");
            hb_obj_set_str(host,"name",names[i]); hb_obj_set_str(host,"address","shared-address");
            hb_obj_set_str(host,"proto",i==2?"rdp":"local"); hb_obj_set_str(host,"group",hb_obj_id(group));
            hb_obj_set_int(host,"last_connected",i==1?200:100);
            if(i==3) {const char *tags[]={"engineering-tag"};hb_obj_set_strv(host,"tags",tags,1);}
            if(hb_vault_put(store.vault,host)!=HB_OK) result=HB_ERR_DB;
            if(i<2) {
                hb_log row={0};row.host="shared-address";row.host_id=i==0?hb_obj_id(host):NULL;
                row.ts=i==0?10000:100000;row.proto="ssh";row.result="ok";
                if(hb_vault_log_add(store.vault,&row,NULL)!=HB_OK) result=HB_ERR_DB;
            }
            hb_obj_free(host);
        }
        hb_obj_free(group);hb_win_store_close(&store);
        return result==HB_OK?0:42;
    }
    if (argc==2 && !strcmp(argv[1],"--retarget-forward-fixture")) {
        wchar_t directory[MAX_PATH];
        DWORD length=GetEnvironmentVariableW(L"HARBOR_DATA_DIR",directory,MAX_PATH);
        if(!length || length>=MAX_PATH || (!wcsstr(directory,L"harbor-forward-recovery-") && !wcsstr(directory,L"harbor-forward-keyboard-") && !wcsstr(directory,L"harbor-forward-row-")) ||
            GetFileAttributesW(directory)==INVALID_FILE_ATTRIBUTES) return 33;
        hb_win_store store={0};
        if(hb_core_init() || !hb_win_store_open(&store))return 34;
        hb_obj **rules=NULL;size_t count=0;hb_err err=HB_ERR_NOT_FOUND;
        if(hb_vault_list(store.vault,"forward",&rules,&count)==HB_OK) {
            for(size_t i=0;i<count;++i) {
                const char *kind=hb_obj_get_str(rules[i],"kind");
                if(!hb_obj_tombstone(rules[i]) && kind && !strcmp(kind,"local")) {
                    hb_obj_set_int(rules[i],"dest_port",1);
                    err=hb_vault_put(store.vault,rules[i]);
                }
            }
        }
        hb_obj_list_free(rules,count);hb_win_store_close(&store);
        return err==HB_OK?0:35;
    }
    if (argc == 3 && (!strcmp(argv[1], "--delete-palette-host") ||
                      !strcmp(argv[1], "--delete-new-tab-host"))) {
        wchar_t directory[MAX_PATH];
        DWORD length = GetEnvironmentVariableW(L"HARBOR_DATA_DIR", directory, MAX_PATH);
        if (!length || length >= MAX_PATH ||
            !wcsstr(directory, L"harbor-palette-")) return 30;
        if(!strcmp(argv[1],"--delete-palette-host")) {
            if(strncmp(argv[2],"Palette host ",13)) return 30;
        } else if(!wcsstr(directory,L"harbor-palette-new-tab-") ||
                  strcmp(argv[2],"Recent by identity")) return 30;
        hb_win_store store = {0};
        if (hb_core_init() || !hb_win_store_open(&store)) return 31;
        hb_obj **hosts = NULL; size_t count = 0;
        hb_err result = HB_ERR_NOT_FOUND;
        if (hb_vault_list(store.vault, "host", &hosts, &count) == HB_OK) {
            for (size_t i = 0; i < count; ++i) {
                const char *name = hb_obj_get_str(hosts[i], "name");
                if (name && !strcmp(name, argv[2])) result = hb_vault_delete(store.vault, hb_obj_id(hosts[i]));
            }
        }
        hb_obj_list_free(hosts, count); hb_win_store_close(&store);
        return result == HB_OK ? 0 : 32;
    }
    if(argc == 3 && (!strcmp(argv[1], "--check-logs") || !strcmp(argv[1], "--check-host-logs"))) {
        hb_win_store store = {0};
        if (hb_core_init() || !hb_win_store_open(&store)) return 20;
        log_check check = {0};
        hb_obj **hosts=NULL; size_t count=0;
        if(!strcmp(argv[1],"--check-host-logs")) {
            if(hb_vault_list(store.vault,"host",&hosts,&count)!=HB_OK || count!=1) {
                hb_obj_list_free(hosts,count); hb_win_store_close(&store); return 22;
            }
            check.host_id=hb_obj_id(hosts[0]);
        }
        hb_err err = hb_vault_log_foreach(store.vault, NULL, false, check_log, &check);
        hb_obj_list_free(hosts,count);
        hb_win_store_close(&store);
        if (err != HB_OK || check.invalid || check.count != atoi(argv[2])) {
            fprintf(stderr, "logs: count=%d invalid=%d expected=%s\n",
                check.count, check.invalid, argv[2]);
            return 21;
        }
        puts("Connection logs: real attempts, successful results, timestamps and final durations: OK");
        return 0;
    }
    if((argc==6 && !strcmp(argv[1],"--seed")) || (argc==7 && !strcmp(argv[1],"--seed-palette"))) {
        wchar_t dir[MAX_PATH];
        DWORD length=GetEnvironmentVariableW(L"HARBOR_DATA_DIR",dir,MAX_PATH);
        if(!length || length>=MAX_PATH-32 || GetFileAttributesW(dir)!=INVALID_FILE_ATTRIBUTES) return 10;
        hb_win_store store={0};
        if(hb_core_init() || !hb_win_store_open(&store)) return 11;
        hb_key_info info = {0};
        if (hb_key_inspect_file(argv[5], NULL, &info) != HB_OK) return 13;
        hb_obj *key = hb_obj_new("key");
        if (!key) { hb_key_info_clear(&info); return 14; }
        hb_obj_set_str(key, "name", "Disposable fixture identity");
        hb_obj_set_str(key, "kind", info.kind);
        hb_obj_set_str(key, "public", info.public_line);
        hb_obj_set_str(key, "fingerprint", info.fingerprint);
        hb_err key_result = hb_vault_create_key(store.vault, key, info.private_text, NULL);
        hb_obj_free(key); hb_key_info_clear(&info);
        if (key_result != HB_OK) return 15;
        hb_obj *host=hb_obj_new("host");
        hb_obj_set_str(host,"name","Windows SSH fixture");
        hb_obj_set_str(host,"address",argv[2]);
        hb_obj_set_int(host,"port",atoi(argv[3]));
        hb_obj_set_str(host,"user",argv[4]);
        hb_obj_set_str(host,"proto","ssh");
        hb_obj_set_str(host,"auth","key");
        hb_obj_set_str(host,"identity_file",argv[5]);
        if (argc == 7) hb_obj_set_str(host, "group", "palette-group");
        hb_err result=hb_vault_put(store.vault,host);
        if (argc == 7 && result == HB_OK) {
            for (int i = 0; i < 12; ++i) {
                hb_obj *extra = hb_obj_new("host");
                char name[64]; snprintf(name, sizeof(name), "Palette host %02d", i);
                hb_obj_set_str(extra, "name", name); hb_obj_set_str(extra, "proto", "local");
                hb_obj_set_str(extra, "address", "palette-keyword-fixture");
                if (hb_vault_put(store.vault, extra) != HB_OK) result = HB_ERR_DB;
                hb_obj_free(extra);
            }
            const char *names[] = {"Palette \xe4\xb8\xad\xe6\x96\x87 paste", "Palette scope-global", "Palette scope-host", "Palette scope-group", "Palette scope-other"};
            char scope[64]; snprintf(scope, sizeof(scope), "host:%s", hb_obj_id(host));
            const char *scopes[] = {"global", "global", scope, "group:palette-group", "host:00000000-0000-0000-0000-000000000001"};
            char body[4096]; snprintf(body, sizeof(body), "echo PALETTE>>\"%s\"", argv[6]);
            for (int i = 0; i < 5; ++i) {
                hb_obj *snippet = hb_obj_new("snippet");
                hb_obj_set_str(snippet, "title", names[i]); hb_obj_set_str(snippet, "scope", scopes[i]);
                hb_obj_set_str(snippet, "body", body); hb_obj_set_bool(snippet, "run", false);
                if (hb_vault_put(store.vault, snippet) != HB_OK) result = HB_ERR_DB;
                hb_obj_free(snippet);
            }
        }
        hb_obj_free(host); hb_win_store_close(&store);
        return result==HB_OK?0:12;
    }
    if(argc!=5) {fputs("Usage: test-ssh HOST PORT USER IDENTITY_FILE\n",stderr);return 2;}
    if(hb_core_init()) return 1;
    if(run(argv[1],atoi(argv[2]),argv[3],argv[4],1,0)) return 3;
    if(run(argv[1],atoi(argv[2]),argv[3],argv[4],0,1)) return 4;
    if(run(argv[1],atoi(argv[2]),argv[3],argv[4],0,0)) return 5;
    puts("Real SSH hostkey rejection/cancellation, key authentication, PTY, command output and exit: OK");
    return 0;
}
