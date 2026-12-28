#include "test.h"
#include "../src/fsutil.h"
#include "harbor/harbor_core.h"
#include "harbor/fido.h"
#include "harbor/share.h"
#include <stdlib.h>
#include <unistd.h>

/* Frozen legacy declarations, independent of native pointer alignment. */
typedef struct {
    const char *shell, *command, *cwd;
    const char *const *env_extra;
    int rows, cols;
    const char *const *argv, *const *environment;
} old_pty;
typedef struct {
    int type; char mark; int code;
    char *text, *text2, *extra;
    hb_watch_hit *watch;
    struct hb_sftp_result *sftp;
    struct hb_pf_status *pf;
    int64_t ts_ms;
} old_event;
#define OFFSET(a,b,m) _Static_assert(offsetof(a,m)==offsetof(b,m), #m)
_Static_assert(sizeof(old_pty)==sizeof(hb_pty_opts),"pty");
_Static_assert(sizeof(old_event)==sizeof(hb_sess_event),"event");
OFFSET(old_pty,hb_pty_opts,rows);
OFFSET(old_pty,hb_pty_opts,argv);
OFFSET(old_pty,hb_pty_opts,environment);
OFFSET(old_event,hb_sess_event,extra);
OFFSET(old_event,hb_sess_event,ts_ms);
_Static_assert(HB_OK==0 && HB_ERR_PASSPHRASE==8 && sizeof(hb_err)==sizeof(int),"error ABI");
_Static_assert(HB_SESS_EV_EXIT==10 && HB_SESS_EV_PROMPT==13 && HB_SESS_EV_ENDPOINT==22,"session ABI");
_Static_assert(HB_RD_EV_EXIT==9 && HB_RD_EV_HELPER_CATALOG==15 && HB_SH_EV_ERROR==12,"events");

typedef struct { int calls, closed; int64_t now; } mock;
static int64_t clock_ms(void *ctx) { return ((mock *)ctx)->now; }
static void destroy(void *ctx) { ((mock *)ctx)->closed++; CHECK(!hb_platform_registered()); }
static hb_err get(void *ctx,const char *service,const char *account,char **out)
{
    CHECK_EQ_STR(service,"vault"); CHECK_EQ_STR(account,"test");
    *out = hb_secret_strdup("fixture");
    int attempt = ++((mock *)ctx)->calls;
    return attempt==1 ? HB_ERR_IO : attempt==2 ? HB_ERR_CANCELLED : HB_OK;
}
static hb_err set(void *ctx,const char *s,const char *a,const char *v)
{ (void)ctx; (void)s; (void)a; (void)v; return HB_ERR_IO; }
static hb_err pair(void *ctx,const char *s,const char *a)
{ (void)ctx; (void)s; (void)a; return HB_OK; }
static hb_err toggle(void *ctx,bool value) { (void)ctx; return value ? HB_OK : HB_ERR_CANCELLED; }
static hb_err attach(void *ctx,void *window) { return window==ctx ? HB_OK : HB_ERR_INVALID; }

static void test_paths(void)
{
    const char *valid[] = {"C:\\", "z:/data", "C:\\Users\\test", "\\\\server\\share", "\\\\server\\share\\data"};
    const char *invalid[] = {"", "C", "C:", "C:relative", "1:/data", "\\data", "\\\\", "\\\\server", "\\\\server\\", "\\\\\\share"};
    hb_platform_v1 h = {.abi_version=HB_PLATFORM_ABI_V1, .struct_size=sizeof h};
    for (size_t i=0; i<sizeof valid/sizeof *valid; ++i) {
        CHECK(hb__win_root_len(valid[i]) > 0);
        h.data_dir = valid[i];
#ifdef _WIN32
        CHECK_EQ_INT(hb_platform_register_v1(&h), HB_OK);
        hb_platform_unregister_v1();
#else
        CHECK_EQ_INT(hb_platform_register_v1(&h), HB_ERR_INVALID);
#endif
    }
    for (size_t i=0; i<sizeof invalid/sizeof *invalid; ++i) {
        CHECK(!hb__win_root_len(invalid[i]));
        h.data_dir = invalid[i];
        CHECK_EQ_INT(hb_platform_register_v1(&h), HB_ERR_INVALID);
    }
    CHECK(!hb__win_root_len("/root/data"));
}

#ifdef _WIN32
#define ROOT "C:"
#else
#define ROOT ""
#endif

int main(void)
{
    test_paths();
    mock m = {.now=42};
    hb_platform_v1 h = {.abi_version=2,.struct_size=sizeof h,.context=&m,.destroy=destroy};
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_ERR_INVALID);
    h.abi_version=HB_PLATFORM_ABI_V1; h.struct_size--;
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_ERR_INVALID);
    h.struct_size++; h.data_dir="relative";
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_ERR_INVALID);
    h.data_dir=ROOT "/root/data/";
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_OK);
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_ERR_EXISTS);
    CHECK_EQ_INT(hb_platform_capabilities(),0);
    CHECK_EQ_INT(hb_platform_notify("hi","body"),HB_ERR_UNSUPPORTED);
    CHECK_EQ_INT(hb_platform_probe(3),HB_ERR_INVALID);
    CHECK(!hb_platform_path("home") && !hb_platform_path("ssh_auth_sock"));
    char *value=NULL;
    CHECK_EQ_INT(hb_platform_credential_get("vault","test",&value),HB_ERR_UNSUPPORTED);
    hb_pty *pty=NULL;
    hb_pty_opts opts={.command="exit 0"};
    CHECK_EQ_INT(hb_pty_spawn(&opts,&pty),HB_ERR_UNSUPPORTED);
    hb_sshcfg cfg={0};
    const char *config="Host sample\n IdentityFile ~/.ssh/test\n CertificateFile %d/cert\n";
    CHECK_EQ_INT(hb_sshcfg_parse_string(config,NULL,&cfg),HB_ERR_UNSUPPORTED);
    hb_fido_device *devices=NULL; size_t count=99;
    CHECK_EQ_INT(hb_fido_devices(&devices,&count),HB_ERR_UNSUPPORTED);
    CHECK(!devices && !count);
    hb_key_info key={0};
    CHECK_EQ_INT(hb_fido_generate("fixture",NULL,NULL,&key,NULL),HB_ERR_UNSUPPORTED);
    hb_platform_unregister_v1(); hb_platform_unregister_v1();
    CHECK_EQ_INT(m.closed,1);
    h.capabilities=UINT64_MAX; h.home_dir=ROOT "/tmp"; h.temp_dir=ROOT "/tmp/staging";
    h.shell=ROOT "/bin/sh"; h.ssh_auth_sock=ROOT "/tmp/agent"; h.monotonic_ms=clock_ms;
    h.credential_get=get; h.credential_set=set; h.credential_delete=pair;
    h.notify=pair; h.tray_set_visible=toggle; h.autostart_set_enabled=toggle; h.window_attach=attach;
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_OK);
    CHECK_EQ_INT(hb_platform_monotonic_ms(),42);
    CHECK_EQ_STR(hb_platform_path("temp"),h.temp_dir);
    CHECK_EQ_STR(hb_platform_path("ssh_auth_sock"),h.ssh_auth_sock);
    CHECK_EQ_INT(hb_vault_db_path(NULL,&value),HB_OK);
    CHECK_EQ_STR(value,ROOT "/root/data/vault.db"); free(value);
    CHECK_EQ_INT(hb_sshcfg_parse_string(config,NULL,&cfg),HB_OK);
    CHECK_EQ_INT(cfg.n,1);
    if (cfg.n) {
        CHECK_EQ_STR(cfg.hosts[0].identity_file,ROOT "/tmp/.ssh/test");
        CHECK_EQ_STR(cfg.hosts[0].certificate_file,ROOT "/tmp/cert");
    }
    hb_sshcfg_free(&cfg);
#ifdef _WIN32
    CHECK_EQ_INT(hb_pty_spawn(&opts,&pty),HB_ERR_UNSUPPORTED);
#else
    CHECK_EQ_INT(hb_pty_spawn(&opts,&pty),HB_OK);
#endif
    if (pty) hb_pty_free(pty);
    CHECK_EQ_INT(hb_platform_credential_get("vault","test",&value),HB_ERR_IO); CHECK(!value);
    CHECK_EQ_INT(hb_platform_credential_get("vault","test",&value),HB_ERR_CANCELLED); CHECK(!value);
    CHECK_EQ_INT(hb_platform_credential_get("vault","test",&value),HB_OK);
    CHECK_EQ_STR(value,"fixture"); hb_secret_free(value);
    h.home_dir=NULL;
    hb_platform_unregister_v1();
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_OK);
    opts.shell=ROOT "/bin/sh";
    CHECK_EQ_INT(hb_pty_spawn(&opts,&pty),HB_ERR_UNSUPPORTED);
    h.home_dir=ROOT "/tmp";
    hb_platform_unregister_v1();
    CHECK_EQ_INT(hb_platform_register_v1(&h),HB_OK);
    CHECK_EQ_INT(hb_platform_credential_set("vault","test","fixture"),HB_ERR_IO);
    CHECK_EQ_INT(hb_platform_credential_delete("vault","test"),HB_OK);
    CHECK_EQ_INT(hb_platform_notify("hi","body"),HB_OK);
    CHECK_EQ_INT(hb_platform_tray_set_visible(true),HB_OK);
    CHECK_EQ_INT(hb_platform_autostart_set_enabled(false),HB_ERR_CANCELLED);
    CHECK_EQ_INT(hb_platform_window_attach(&m),HB_OK);
    hb_platform_unregister_v1(); CHECK_EQ_INT(m.closed,4);
    CHECK_EQ_INT(hb_platform_window_attach(&m),HB_ERR_UNSUPPORTED);
    TEST_RETURN();
}
