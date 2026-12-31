/* SSH 集成测试：起一个用户态 sshd（127.0.0.1:随机端口），覆盖
 * TOFU/known_hosts/MITM、内存/文件/加密密钥、密码提示、ProxyJump、
 * 交互 shell、取消、keepalive，以及 hb_ssh_parse_target 单元测试。
 * 缺 /usr/sbin/sshd 或 ssh-keygen → exit(77)（meson 记为 SKIP）。 */

#include "test.h"

#include "ssh_priv.h"          /* hb__ssh_kbi_is_pw_prompt 直接单测 */

#include "harbor/ssh.h"
#include "harbor/keys.h"
#include "harbor/vt.h"
#include "harbor/vault.h"
#include "harbor/knownhosts.h"
#include "harbor/offline_input.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <arpa/inet.h>

#define FIX_USER_MAX 64

/* ------------------------------ 工具 ------------------------------ */

static int64_t now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* popen 读 stdout 到静态缓冲（截断到 cap-1） */
static char *run_out(const char *fmt, ...)
{
    static char buf[16384];
    char cmd[4600];
    va_list ap;
    FILE *f;
    size_t n = 0;
    va_start(ap, fmt);
    vsnprintf(cmd, sizeof cmd, fmt, ap);
    va_end(ap);
    f = popen(cmd, "r");
    if (!f)
        return NULL;
    n = fread(buf, 1, sizeof buf - 1, f);
    buf[n] = 0;
    pclose(f);
    return buf;
}

static char *slurp(const char *path)
{
    static char buf[16384];
    FILE *f = fopen(path, "rb");
    size_t n;
    if (!f)
        return NULL;
    n = fread(buf, 1, sizeof buf - 1, f);
    buf[n] = 0;
    fclose(f);
    return buf;
}

static int free_port(void)
{
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a;
    socklen_t al = sizeof a;
    int port;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (bind(fd, (void *)&a, sizeof a) || getsockname(fd, (void *)&a, &al)) {
        close(fd);
        return 0;
    }
    port = ntohs(a.sin_port);
    close(fd);
    return port;
}

/* ------------------------------ sshd fixture ------------------------------ */

static char fix_dir[4096];
static int fix_port;
static pid_t fix_sshd = -1;
static char fix_user[FIX_USER_MAX];
static char fix_khline[1024];        /* "[127.0.0.1]:port ssh-ed25519 b64" */
static char fix_khline_bad[1024];
static char fix_fp[128];             /* "SHA256:..." */
static char fix_art[4096];           /* ssh-keygen -lv 的 randomart 框 */
static char fix_key[16384];
static char fix_key_enc[16384];
static char fix_key_bad[16384];
static char fix_pem_key[16384];          /* ssh-keygen -m PEM -N pw RSA */
static char fix_user_cert[16384];
static char fix_user_cert_expired[16384];
static hb_key_info fix_k_ed, fix_k_p256, fix_k_rsa;   /* hb_key_generate */

static void field_dup(const char *line, int field, char *out, size_t cap)
{
    /* 取第 field（1 起）个空白分隔字段 */
    const char *p = line;
    int i;
    size_t n;
    for (i = 1; i < field; i++) {
        while (*p && *p != ' ' && *p != '\t' && *p != '\n')
            p++;
        while (*p == ' ' || *p == '\t')
            p++;
    }
    n = 0;
    while (p[n] && p[n] != ' ' && p[n] != '\t' && p[n] != '\n' &&
           n + 1 < cap)
        n++;
    memcpy(out, p, n);
    out[n] = 0;
}

static void fixture_setup(void)
{
    char path[16384];
    char *out;

    if (access("/usr/sbin/sshd", X_OK) != 0 ||
        access("/usr/bin/ssh-keygen", X_OK) != 0) {
        fprintf(stderr, "SKIP: sshd/ssh-keygen missing\n");
        exit(77);
    }
    if (!getpwuid(getuid()) || !getpwuid(getuid())->pw_name) {
        fprintf(stderr, "SKIP: no username\n");
        exit(77);
    }
    snprintf(fix_user, sizeof fix_user, "%s", getpwuid(getuid())->pw_name);

    snprintf(fix_dir, sizeof fix_dir, "/tmp/hb-ssh-test-XXXXXX");
    if (!mkdtemp(fix_dir)) {
        perror("mkdtemp");
        exit(1);
    }
    fix_port = free_port();
    if (!fix_port)
        exit(1);

#define KGEN(...)                                                         \
    do {                                                                  \
        snprintf(path, sizeof path, __VA_ARGS__);                         \
        if (system(path) != 0)                                            \
            exit(1);                                                      \
    } while (0)

    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/hostkey -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/client -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N 'pw123' -f %s/client_enc -q",
         fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/badkey -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/hostkey2 -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/user_ca -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -s %s/user_ca -I harbor-test -n %s -q -V -1m:+1h %s/client.pub", fix_dir, fix_user, fix_dir);
    KGEN("cp %s/client-cert.pub %s/user-cert-valid.pub", fix_dir, fix_dir);
    KGEN("/usr/bin/ssh-keygen -s %s/user_ca -I harbor-expired -n %s -q -V -2h:-1h -z 2 %s/client.pub", fix_dir, fix_user, fix_dir);
    KGEN("cp %s/client-cert.pub %s/user-cert-expired.pub", fix_dir, fix_dir);
    KGEN("/usr/bin/ssh-keygen -s %s/user_ca -I harbor-wrong-principal -n harbor-denied-principal -q -V -1m:+1h %s/client.pub", fix_dir, fix_dir);
    KGEN("cp %s/client-cert.pub %s/user-cert-principal.pub", fix_dir, fix_dir);
    KGEN("/usr/bin/ssh-keygen -t ed25519 -N '' -f %s/untrusted_ca -q", fix_dir);
    KGEN("/usr/bin/ssh-keygen -s %s/untrusted_ca -I harbor-untrusted -n %s -q -V -1m:+1h %s/client.pub", fix_dir, fix_user, fix_dir);
    KGEN("cp %s/client-cert.pub %s/user-cert-untrusted.pub", fix_dir, fix_dir);
    /* 加密 PEM RSA（privkey + passphrase 认证测试用） */
    KGEN("/usr/bin/ssh-keygen -t rsa -b 2048 -m PEM -N 'pwpem12' "
         "-f %s/pem_rsa -q", fix_dir);
#undef KGEN

    /* 内存生成的 key（都在 authorized_keys 里） */
    if (hb_key_generate(HB_KEY_ED25519, 0, NULL, &fix_k_ed) != HB_OK ||
        hb_key_generate(HB_KEY_ECDSA_P256, 0, NULL, &fix_k_p256) != HB_OK ||
        hb_key_generate(HB_KEY_RSA, 3072, NULL, &fix_k_rsa) != HB_OK) {
        fprintf(stderr, "hb_key_generate failed\n");
        exit(1);
    }

    /* authorized_keys = client.pub + client_enc.pub + 新 key
     *（badkey 不在列） */
    {
        FILE *f;
        snprintf(path, sizeof path, "%s/authorized_keys", fix_dir);
        f = fopen(path, "w");
        snprintf(path, sizeof path, "%s/client.pub", fix_dir);
        fputs(slurp(path), f);
        snprintf(path, sizeof path, "%s/client_enc.pub", fix_dir);
        fputs(slurp(path), f);
        fprintf(f, "%s\n%s\n%s\n",
                fix_k_ed.public_line, fix_k_p256.public_line,
                fix_k_rsa.public_line);
        snprintf(path, sizeof path, "%s/pem_rsa.pub", fix_dir);
        fputs(slurp(path), f);
        fclose(f);
        snprintf(path, sizeof path, "%s/authorized_keys", fix_dir);
    }

    /* sshd_config */
    {
        FILE *f;
        snprintf(path, sizeof path, "%s/sshd_config", fix_dir);
        f = fopen(path, "w");
        fprintf(f,
                "Port %d\n"
                "ListenAddress 127.0.0.1\n"
                "HostKey %s/hostkey\n"
                "PidFile %s/sshd.pid\n"
                "AuthorizedKeysFile %s/authorized_keys\n"
                "TrustedUserCAKeys %s/user_ca.pub\n"
                "UsePAM no\n"
                "StrictModes no\n"
                "PasswordAuthentication no\n"
                "KbdInteractiveAuthentication no\n"
                "AllowTcpForwarding yes\n"
                "PermitTTY yes\n"
                "Subsystem sftp internal-sftp\n"
                "LogLevel ERROR\n",
                fix_port, fix_dir, fix_dir, fix_dir, fix_dir);
        fclose(f);
    }

    /* 预期指纹 / randomart / known_hosts 行 */
    snprintf(path, sizeof path, "%s/hostkey.pub", fix_dir);
    out = run_out("/usr/bin/ssh-keygen -lf %s -E sha256", path);
    if (!out)
        exit(1);
    field_dup(out, 2, fix_fp, sizeof fix_fp);          /* "SHA256:..." */

    out = run_out("/usr/bin/ssh-keygen -lv -f %s", path);
    if (!out)
        exit(1);
    {
        /* 第 2 行起是 randomart 框（11 行） */
        const char *nl = strchr(out, '\n');
        if (nl)
            snprintf(fix_art, sizeof fix_art, "%s", nl + 1);
    }
    {
        char b64[600];
        field_dup(slurp(path), 2, b64, sizeof b64);   /* hostkey.pub 第 2 字段 */
        snprintf(fix_khline, sizeof fix_khline,
                 "[127.0.0.1]:%d ssh-ed25519 %s", fix_port, b64);
    }
    {
        char b64[600];
        snprintf(path, sizeof path, "%s/hostkey2.pub", fix_dir);
        field_dup(slurp(path), 2, b64, sizeof b64);
        snprintf(fix_khline_bad, sizeof fix_khline_bad,
                 "[127.0.0.1]:%d ssh-ed25519 %s", fix_port, b64);
    }

    snprintf(path, sizeof path, "%s/client", fix_dir);
    snprintf(fix_key, sizeof fix_key, "%s", slurp(path));
    snprintf(path, sizeof path, "%s/client_enc", fix_dir);
    snprintf(fix_key_enc, sizeof fix_key_enc, "%s", slurp(path));
    snprintf(path, sizeof path, "%s/badkey", fix_dir);
    snprintf(fix_key_bad, sizeof fix_key_bad, "%s", slurp(path));
    snprintf(path, sizeof path, "%s/pem_rsa", fix_dir);
    snprintf(fix_pem_key, sizeof fix_pem_key, "%s", slurp(path));
    snprintf(path, sizeof path, "%s/user-cert-valid.pub", fix_dir);
    snprintf(fix_user_cert, sizeof fix_user_cert, "%s", slurp(path));
    snprintf(path, sizeof path, "%s/user-cert-expired.pub", fix_dir);
    snprintf(fix_user_cert_expired, sizeof fix_user_cert_expired, "%s", slurp(path));

    /* 启动 sshd */
    fix_sshd = fork();
    if (fix_sshd == 0) {
        int errfd;
        char cfg[4200], logp[4200];
        snprintf(cfg, sizeof cfg, "%s/sshd_config", fix_dir);
        snprintf(logp, sizeof logp, "%s/sshd.err", fix_dir);
        errfd = open(logp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (errfd >= 0)
            dup2(errfd, STDERR_FILENO);
        execl("/usr/sbin/sshd", "/usr/sbin/sshd", "-D", "-e", "-f", cfg,
              NULL);
        _exit(127);
    }
    /* 等端口可连 */
    {
        int i, ok = 0;
        for (i = 0; i < 100 && !ok; i++) {
            int fd = socket(AF_INET, SOCK_STREAM, 0);
            struct sockaddr_in a;
            memset(&a, 0, sizeof a);
            a.sin_family = AF_INET;
            a.sin_port = htons((uint16_t)fix_port);
            a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
            if (connect(fd, (void *)&a, sizeof a) == 0)
                ok = 1;
            close(fd);
            if (!ok)
                usleep(50000);
        }
        if (!ok) {
            fprintf(stderr, "sshd did not start\n");
            exit(1);
        }
    }
}

static void fixture_teardown(void)
{
    char cmd[4400];
    if (fix_sshd > 0) {
        kill(fix_sshd, SIGTERM);
        waitpid(fix_sshd, NULL, 0);
    }
    snprintf(cmd, sizeof cmd, "rm -rf %s", fix_dir);
    (void)!system(cmd);
    hb_key_info_clear(&fix_k_ed);
    hb_key_info_clear(&fix_k_p256);
    hb_key_info_clear(&fix_k_rsa);
}

/* ------------------------------ 事件驱动 ------------------------------ */

typedef struct {
    int         hk_reply;              /* -1 不应答，0 拒，1 收 */
    const char *prompt_replies[8];     /* 脚本报文（NULL 元素 = 取消回复） */
    int         n_prompts_set;
    /* collected */
    int  stages_j, stages_t;
    int  connected;
    int  hk_n, hk_code_last;
    char hk_text[300], hk_text2[300];
    char hk_extra[8192];
    int  prompt_n, prompt_codes[8];
    char prompt_metadata[8][40];
    int  err_code;
    char err_text[300], err_text2[400];
    int  exit_code;
    bool exited;
    int  osinfo_n;
    char os_id[64], os_pretty[256];
} drv;

static void drv_init(drv *d)
{
    memset(d, 0, sizeof *d);
    d->hk_reply = -1;
    d->exit_code = -999;
}

static void drv_take(drv *d, hb_session *s, hb_sess_event *ev)
{
    switch (ev->type) {
    case HB_SESS_EV_STAGE:
        if (ev->mark == 'J')
            d->stages_j++;
        else if (ev->mark == 'T')
            d->stages_t++;
        break;
    case HB_SESS_EV_CONNECTED:
        d->connected++;
        break;
    case HB_SESS_EV_HOSTKEY:
        d->hk_n++;
        d->hk_code_last = ev->code;
        snprintf(d->hk_text, sizeof d->hk_text, "%s", ev->text ? ev->text : "");
        snprintf(d->hk_text2, sizeof d->hk_text2, "%s",
                 ev->text2 ? ev->text2 : "");
        snprintf(d->hk_extra, sizeof d->hk_extra, "%s",
                 ev->extra ? ev->extra : "");
        if (d->hk_reply >= 0)
            hb_session_hostkey_reply(s, d->hk_reply == 1);
        break;
    case HB_SESS_EV_PROMPT:
        if (d->prompt_n < 8) {
            const char *r = NULL;
            d->prompt_codes[d->prompt_n] = ev->code;
            snprintf(d->prompt_metadata[d->prompt_n],40,"%s",ev->extra ? ev->extra : "");
            if (d->prompt_n < d->n_prompts_set)
                r = d->prompt_replies[d->prompt_n];
            d->prompt_n++;
            hb_session_prompt_reply(s, r);
        }
        break;
    case HB_SESS_EV_ERROR:
        d->err_code = ev->code;
        snprintf(d->err_text, sizeof d->err_text, "%s",
                 ev->text ? ev->text : "");
        snprintf(d->err_text2, sizeof d->err_text2, "%s",
                 ev->text2 ? ev->text2 : "");
        break;
    case HB_SESS_EV_EXIT:
        d->exited = true;
        d->exit_code = ev->code;
        break;
    case HB_SESS_EV_OSINFO:
        d->osinfo_n++;
        snprintf(d->os_id, sizeof d->os_id, "%s", ev->text ? ev->text : "");
        snprintf(d->os_pretty, sizeof d->os_pretty, "%s",
                 ev->text2 ? ev->text2 : "");
        break;
    default:
        break;
    }
    hb_sess_event_clear(ev);
}

/* 排空事件直到 EXIT 或超时；返回是否见到 EXIT */
static bool drv_run(hb_session *s, drv *d, int timeout_ms)
{
    int64_t dl = now_ms() + timeout_ms;
    while (!d->exited && now_ms() < dl) {
        struct pollfd pf = { .fd = hb_session_event_fd(s),
                             .events = POLLIN, .revents = 0 };
        hb_sess_event ev;
        int r = poll(&pf, 1, 50);
        if (r > 0 && (pf.revents & POLLIN))
            while (hb_session_next_event(s, &ev))
                drv_take(d, s, &ev);
    }
    /* EXIT 后再排空一次 */
    {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev))
            drv_take(d, s, &ev);
    }
    if (!d->exited)
        fprintf(stderr, "SSH EXIT timeout (%dms): connected=%d stages=%d/%d "
                "hostkeys=%d prompts=%d osinfo=%d error=%d (%s; %s)\n",
                timeout_ms, d->connected, d->stages_j, d->stages_t,
                d->hk_n, d->prompt_n, d->osinfo_n, d->err_code,
                d->err_text, d->err_text2);
    return d->exited;
}

/* 排空事件直到屏幕上出现 needle 或超时（事件仍记录进 drv） */
static bool wait_screen(hb_session *s, drv *d, const char *needle,
                        int timeout_ms)
{
    int64_t dl = now_ms() + timeout_ms;
    while (now_ms() < dl) {
        struct pollfd pf = { .fd = hb_session_event_fd(s),
                             .events = POLLIN, .revents = 0 };
        hb_sess_event ev;
        hb_vt_match *m = NULL;
        size_t n;
        int r = poll(&pf, 1, 50);
        if (r > 0 && (pf.revents & POLLIN))
            while (hb_session_next_event(s, &ev))
                drv_take(d, s, &ev);
        hb_vt_lock(hb_session_vt(s));
        n = hb_vt_search(hb_session_vt(s), needle, false, &m);
        free(m);
        hb_vt_unlock(hb_session_vt(s));
        if (n)
            return true;
        if (d->exited)
            return false;
    }
    return false;
}

static hb_ssh_opts base_opts(void)
{
    hb_ssh_opts o;
    memset(&o, 0, sizeof o);
    o.target.host = "127.0.0.1";
    o.target.port = fix_port;
    o.target.user = fix_user;
    o.target.auth = HB_SSH_AUTH_KEY;
    o.target.privkey = fix_key;
    o.connect_timeout_s = 5;
    o.term = "xterm-256color";
    return o;
}

/* ------------------------------ 测试 ------------------------------ */

/* 1. TOFU：未知主机 → HOSTKEY code 0 + 指纹/randomart → 接受 → exec → exit 5 */
static void test_tofu(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    char want2[300], want_extra[9000];

    o.command = "echo hi; exit 5";
    drv_init(&d);
    d.hk_reply = 1;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));

    CHECK_EQ_INT(d.hk_n, 1);
    CHECK_EQ_INT(d.hk_code_last, 0);
    {
        char hp[64];
        snprintf(hp, sizeof hp, "127.0.0.1:%d", fix_port);
        CHECK_EQ_STR(d.hk_text, hp);
    }
    snprintf(want2, sizeof want2, "ssh-ed25519 %s", fix_fp);
    CHECK_EQ_STR(d.hk_text2, want2);
    /* extra = known_hosts 行 + randomart */
    snprintf(want_extra, sizeof want_extra, "%s\n%s", fix_khline, fix_art);
    CHECK_EQ_STR(d.hk_extra, want_extra);
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 5);
    CHECK(d.stages_t >= 4);
    {
        /* 屏幕内容已随 EXIT 排入 vt；直接搜 */
        hb_vt_match *m = NULL;
        size_t n;
        hb_vt_lock(hb_session_vt(s));
        n = hb_vt_search(hb_session_vt(s), "hi", false, &m);
        free(m);
        hb_vt_unlock(hb_session_vt(s));
        CHECK(n > 0);
    }
    hb_session_free(s);
}

/* 2. 已知主机匹配 → 无 HOSTKEY 事件，直连 */
static void test_known_match(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.command = "echo ok; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.hk_n, 0);
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);
    hb_session_free(s);
}

static void test_noninteractive_restore_boundaries(void)
{
    for(int kind=0;kind<6;kind++){
        hb_ssh_opts options=base_opts();options.noninteractive=true;options.command="printf restored; exit 0";
        const char *known[]={kind==2?fix_khline_bad:fix_khline};
        if(kind!=1){options.known_lines=known;options.nknown=1;}
        if(kind==3||kind==5){options.target.privkey=fix_key_enc;options.target.passphrase=kind==5?"pw123":NULL;}
        if(kind==4){options.target.auth=HB_SSH_AUTH_PASSWORD;options.target.privkey=NULL;options.target.prompt_identity=true;}
        drv state;drv_init(&state);
        hb_session *session=hb_session_new_ssh(&options,24,80,100);CHECK(session!=NULL);if(!session)continue;
        CHECK(drv_run(session,&state,10000));CHECK_EQ_INT(state.hk_n,0);CHECK_EQ_INT(state.prompt_n,0);
        CHECK_EQ_INT(state.connected,kind==0||kind==5?1:0);
        if(kind==1)CHECK_EQ_INT(state.err_code,HB_SSH_ERR_HOSTKEY_REJECTED);
        if(kind==2)CHECK_EQ_INT(state.err_code,HB_SSH_ERR_HOSTKEY_CHANGED);
        hb_session_free(session);
    }
}

/* 2b. FR-09 acc3：经 vault 导入的 ssh-keygen -H 哈希行 → 真实连接无 HOSTKEY */
static void test_known_hashed(void)
{
    char path[4400], cmd[4600], hline[1024];
    FILE *f;
    hb_vault *v = NULL;
    hb_import_result r;
    hb_obj **objs = NULL;
    size_t n = 0, nk = 0, i;
    const char *kl[8];
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    static const uint8_t DEK[32] = {9};

    snprintf(path, sizeof path, "%s/kh_hash", fix_dir);
    f = fopen(path, "w");
    CHECK(f != NULL);
    if (!f)
        return;
    fprintf(f, "%s\n", fix_khline);
    fclose(f);
    snprintf(cmd, sizeof cmd, "ssh-keygen -H -f '%s' >/dev/null 2>&1",
             path);
    CHECK(system(cmd) == 0);
    hline[0] = 0;
    f = fopen(path, "r");
    if (f) {
        char *e;
        if (fgets(hline, sizeof hline, f)) {
            e = strchr(hline, '\n');
            if (e) *e = 0;
        }
        fclose(f);
    }
    CHECK(hline[0] == '|');
    if (!hline[0])
        return;

    /* 走 vault 导入 → 收集对象的 line 字段当 known_lines */
    snprintf(path, sizeof path, "%s/vhash.db", fix_dir);
    CHECK_EQ_INT(hb_vault_open(path, DEK, &v), HB_OK);
    memset(&r, 0, sizeof r);
    CHECK_EQ_INT(hb_known_import_text(v, hline, &r), HB_OK);
    CHECK_EQ_INT(r.created, 1);
    hb_import_result_free(&r);
    CHECK_EQ_INT(hb_vault_list(v, "known", &objs, &n), HB_OK);
    for (i = 0; i < n && nk < 8; i++) {
        const char *ln = hb_obj_get_str(objs[i], "line");
        if (ln && *ln)
            kl[nk++] = ln;
    }
    CHECK(nk >= 1);

    o = base_opts();
    o.known_lines = kl;
    o.nknown = nk;
    o.command = "echo ok; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.hk_n, 0);            /* 哈希行匹配 → 无 HOSTKEY */
        CHECK_EQ_INT(d.connected, 1);
        CHECK_EQ_INT(d.exit_code, 0);
        hb_session_free(s);
    }
    hb_obj_list_free(objs, n);
    hb_vault_close(v);
}

/* 3. 密钥变更 → HOSTKEY code 1；拒绝 → HOSTKEY_CHANGED */
static void test_mismatch_reject(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline_bad };

    o.known_lines = kl;
    o.nknown = 1;
    o.command = "echo x; exit 0";
    drv_init(&d);
    d.hk_reply = 0;          /* 拒绝 */
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.hk_n, 1);
    CHECK_EQ_INT(d.hk_code_last, 1);
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_HOSTKEY_CHANGED);
    CHECK_EQ_INT(d.connected, 0);
    CHECK(strstr(d.err_text, "中间人") != NULL || d.err_text[0]);
    hb_session_free(s);
}

/* 4. 未知主机拒绝 → HOSTKEY_REJECTED，无 CONNECTED */
static void test_unknown_reject(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;

    o.command = "echo x; exit 0";
    drv_init(&d);
    d.hk_reply = 0;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.hk_n, 1);
    CHECK_EQ_INT(d.hk_code_last, 0);
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_HOSTKEY_REJECTED);
    CHECK_EQ_INT(d.connected, 0);
    CHECK(d.exited);
    hb_session_free(s);
}

/* 5a. 加密内存密钥：无口令 → PROMPT code 1 → 回复 pw123 → 连上 */
static void test_key_prompt_ok(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = fix_key_enc;
    o.target.passphrase = NULL;
    o.command = "echo enc; exit 0";
    drv_init(&d);
    d.prompt_replies[0] = "pw123";
    d.n_prompts_set = 1;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK(d.prompt_n >= 1);
    if (d.prompt_n >= 1)
        CHECK_EQ_INT(d.prompt_codes[0], 1);
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);
    hb_session_free(s);
}

/* 5b. 加密内存密钥：错误口令 → 再提示 → NULL 回复 → CANCELLED */
static void test_key_prompt_cancel(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = fix_key_enc;
    o.command = "echo enc; exit 0";
    drv_init(&d);
    d.prompt_replies[0] = "wrong";
    d.prompt_replies[1] = NULL;   /* 第二次取消 */
    d.n_prompts_set = 2;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK(d.prompt_n >= 2);
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_CANCELLED);
    CHECK_EQ_INT(d.connected, 0);
    hb_session_free(s);
}

/* 5c. 内存密钥认证：hb_key_generate 的 ed25519 / ecdsa p256 / rsa3072 */
static void genkey_auth(const char *privkey_text, const char *tag, bool empty_certificate_file)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };
    char want[64];

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = privkey_text;
    o.target.certificate_file = empty_certificate_file ? "" : NULL;
    snprintf(want, sizeof want, "echo %s; exit 0", tag);
    o.command = want;
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);
    CHECK_EQ_INT(d.prompt_n, 0);
    {
        hb_vt_match *m = NULL;
        size_t n;
        hb_vt_lock(hb_session_vt(s));
        n = hb_vt_search(hb_session_vt(s), tag, false, &m);
        free(m);
        hb_vt_unlock(hb_session_vt(s));
        CHECK(n > 0);
    }
    hb_session_free(s);
}
static void test_genkey_auths(void)
{
    genkey_auth(fix_k_ed.private_text, "ged25519", false);
    genkey_auth(fix_k_p256.private_text, "gecp256", false);
    genkey_auth(fix_k_rsa.private_text, "grsa3072", false);
    /* Host records serialize an absent optional CertificateFile as "". It
     * must not change ordinary public-key authentication into certificate auth. */
    genkey_auth(fix_k_ed.private_text, "emptycerted", true);
    genkey_auth(fix_k_p256.private_text, "emptycertec", true);
    genkey_auth(fix_k_rsa.private_text, "emptycertrsa", true);
}

static void test_missing_required_certificate_rejects(void)
{
    hb_ssh_opts o = base_opts(); drv d;
    const char *known[] = { fix_khline };
    o.known_lines = known; o.nknown = 1;
    o.target.privkey = fix_k_rsa.private_text;
    o.target.certificate = ""; o.target.certificate_file = "";
    o.command = "echo must-not-authenticate; exit 0";
    drv_init(&d);
    hb_session *s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s) return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.connected, 0);
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
    hb_session_free(s);
}

/* OpenSSH CA-signed user certificates are accepted only when valid; an
 * expired certificate is rejected by Harbor before attempting auth. */
static void test_user_certificate_auth(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = fix_key;
    o.target.certificate = fix_user_cert;
    o.command = "echo cert-ok; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.connected, 1);
        CHECK_EQ_INT(d.exit_code, 0);
        hb_session_free(s);
    }

    o.target.certificate = fix_user_cert_expired;
    o.command = "echo must-not-run";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.connected, 0);
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
        CHECK(strstr(d.err_text, "certificate") != NULL || d.err_text[0]);
        hb_session_free(s);
    }

    o.target.privkey = fix_key_bad;
    o.target.certificate = fix_user_cert;
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.connected, 0);
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
        hb_session_free(s);
    }
}

/* Exercise CertificateFile with a raw private key that sshd also authorizes.
 * Rejected certificates must not silently retry that raw key. */
static void test_user_certificate_files(void)
{
    const struct { const char *file; int accepted; } cases[] = {
        { "user-cert-valid.pub", 1 },
        { "user-cert-expired.pub", 0 },
        { "user-cert-principal.pub", 0 },
        { "user-cert-untrusted.pub", 0 },
        { "missing-cert.pub", 0 }
    };
    char identity[4600], certificate[4600];
    snprintf(identity, sizeof identity, "%s/client", fix_dir);
    const char *known[] = { fix_khline };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        hb_ssh_opts o = base_opts();
        o.known_lines = known; o.nknown = 1;
        o.target.privkey = NULL;
        o.target.identity_file = identity;
        snprintf(certificate, sizeof certificate, "%s/%s", fix_dir, cases[i].file);
        o.target.certificate_file = certificate;
        o.command = "echo certificate-file; exit 0";
        drv d; drv_init(&d);
        hb_session *session = hb_session_new_ssh(&o, 24, 80, 200);
        CHECK(session != NULL);
        if (!session) continue;
        CHECK(drv_run(session, &d, 10000));
        CHECK_EQ_INT(d.connected, cases[i].accepted);
        CHECK_EQ_INT(d.prompt_n, 0);
        if (cases[i].accepted) CHECK_EQ_INT(d.exit_code, 0);
        else CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
        hb_session_free(session);
    }
}

/* 5d. 加密 PEM 私钥文本 + passphrase 直给 → 连上（无 PROMPT） */
static void test_pem_enc_auth(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = fix_pem_key;
    o.target.passphrase = "pwpem12";
    o.command = "echo pemok; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);
    CHECK_EQ_INT(d.prompt_n, 0);
    hb_session_free(s);
}

/* 6. 未授权密钥 → AUTH 错误，text 为中文人类可读 */
static void test_auth_failed(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.target.privkey = fix_key_bad;
    o.command = "echo x; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
    CHECK(strstr(d.err_text, "认证失败") != NULL);
    CHECK(strstr(d.err_text, "libssh2") == NULL);
    CHECK_EQ_INT(d.connected, 0);
    hb_session_free(s);
}


/* 再起一个允许密码认证的 sshd（fix_port+1）。无 root 时 UsePAM no
 * 密码永远校验失败 —— 正好用来测重试/耗尽/取消路径。 */
static pid_t fixture_spawn_pw(void)
{
    char path[4600];
    pid_t pid;
    int i, ok = 0;
    FILE *f;
    snprintf(path, sizeof path, "%s/sshd_pw_config", fix_dir);
    f = fopen(path, "w");
    fprintf(f,
            "Port %d\n"
            "ListenAddress 127.0.0.1\n"
            "HostKey %s/hostkey\n"
            "PidFile %s/sshd_pw.pid\n"
            "AuthorizedKeysFile %s/authorized_keys\n"
            "UsePAM no\n"
            "StrictModes no\n"
            "PasswordAuthentication yes\n"
            "KbdInteractiveAuthentication yes\n"
            "PermitTTY yes\n"
            "LogLevel ERROR\n",
            fix_port + 1, fix_dir, fix_dir, fix_dir);
    fclose(f);
    pid = fork();
    if (pid == 0) {
        int errfd;
        char logp[4400];
        snprintf(logp, sizeof logp, "%s/sshd_pw.err", fix_dir);
        errfd = open(logp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (errfd >= 0)
            dup2(errfd, STDERR_FILENO);
        execl("/usr/sbin/sshd", "/usr/sbin/sshd", "-D", "-e", "-f",
              path, NULL);
        _exit(127);
    }
    for (i = 0; i < 100 && !ok; i++) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in a;
        memset(&a, 0, sizeof a);
        a.sin_family = AF_INET;
        a.sin_port = htons((uint16_t)(fix_port + 1));
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (connect(fd, (void *)&a, sizeof a) == 0)
            ok = 1;
        close(fd);
        if (!ok)
            usleep(50000);
    }
    if (!ok) {
        kill(pid, SIGTERM);
        waitpid(pid, NULL, 0);
        fprintf(stderr, "pw sshd did not start — skip\n");
        return -1;
    }
    return pid;
}

static hb_ssh_opts pw_opts(void)
{
    hb_ssh_opts o = base_opts();
    o.target.port = fix_port + 1;
    o.target.auth = HB_SSH_AUTH_PASSWORD;
    o.target.privkey = NULL;
    o.command = "echo hi; exit 0";
    return o;
}

/* 密码重试：脚本连答三次错密码 → 应看到 ≥2 次 PROMPT（"密码错误，请重试"），
 * 尝试耗尽后以 HB_SSH_ERR_AUTH 收尾而不是超时。 */
static void test_password_retry(void)
{
    pid_t pw = fixture_spawn_pw();
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    if (pw < 0)
        return;
    o = pw_opts();
    drv_init(&d);
    d.hk_reply = 1;
    d.prompt_replies[0] = "bad1";
    d.prompt_replies[1] = "bad2";
    d.prompt_replies[2] = "bad3";
    d.n_prompts_set = 3;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 30000));
        /* 第一问 "…的密码"，其后重试 "密码错误，请重试" */
        CHECK(d.prompt_n >= 2);
        if (d.prompt_n >= 1)
            CHECK_EQ_INT(d.prompt_codes[0], 0);
        CHECK_EQ_INT(d.prompt_n, 3);
        for (int i = 0; i < d.prompt_n && i < 3; i++) {
            char expected[40];
            snprintf(expected,sizeof expected,"password:%d",i + 1);
            CHECK(strcmp(d.prompt_metadata[i],expected) == 0);
        }
        /* 耗尽 → AUTH（不是 TIMEOUT/CONNECT 类） */
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
        CHECK_EQ_INT(d.connected, 0);
        hb_session_free(s);
    }
    kill(pw, SIGTERM);
    waitpid(pw, NULL, 0);
}

/* `auth=ask` maps to AUTO with no loaded password: real sshd must request an
 * interactive password, and cancellation must terminate without auth retry. */
static void test_ask_auth_prompts_without_saved_secret(void)
{
    pid_t pw = fixture_spawn_pw();
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    const char *old_home = getenv("HOME");
    char *saved_home = old_home ? strdup(old_home) : NULL;
    char *isolated_home = NULL;
    if (pw < 0) return;
    isolated_home = strdup("/tmp/harbor-ask-home-XXXXXX");
    if (isolated_home && !mkdtemp(isolated_home)) {
        free(isolated_home);
        isolated_home = NULL;
    }
    CHECK(isolated_home != NULL);
    if (!isolated_home || (old_home && !saved_home) || setenv("HOME", isolated_home, 1)) {
        CHECK(0);
        goto done;
    }
    o = pw_opts();
    o.target.auth = HB_SSH_AUTH_AUTO;
    o.target.password = NULL;
    o.target.passphrase = NULL;
    drv_init(&d);
    d.hk_reply = 1;
    d.prompt_replies[0] = NULL;
    d.n_prompts_set = 1;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 30000));
        CHECK_EQ_INT(d.prompt_n, 1);
        CHECK_EQ_INT(d.prompt_codes[0], 0);
        CHECK_EQ_INT(d.connected, 0);
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_CANCELLED);
        hb_session_free(s);
    }
    if (saved_home) setenv("HOME", saved_home, 1);
    else unsetenv("HOME");
done:
    free(saved_home);
    if (isolated_home) {
        rmdir(isolated_home);
        free(isolated_home);
    }
    kill(pw, SIGTERM);
    waitpid(pw, NULL, 0);
}

/* Inline method choice must remain available on a key-only server, while
 * callers which did not opt in retain immediate unsupported-method failure. */
static void test_inline_identity_choice(void)
{
    for (int enabled = 0; enabled <= 1; enabled++) {
        hb_ssh_opts o = base_opts();
        drv d;
        drv_init(&d);
        d.hk_reply = 1;
        o.target.auth = HB_SSH_AUTH_PASSWORD;
        o.target.privkey = NULL;
        o.target.prompt_identity = enabled != 0;
        hb_session *s = hb_session_new_ssh(&o, 24, 80, 200);
        CHECK(s != NULL);
        if (!s) continue;
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.prompt_n, enabled);
        CHECK_EQ_INT(d.connected, 0);
        if (enabled) {
            CHECK(strcmp(d.prompt_metadata[0], "identity:1") == 0);
            CHECK_EQ_INT(d.err_code, HB_SSH_ERR_CANCELLED);
        } else { CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH); }
        hb_session_free(s);
    }
}

/* 密码提示取消 → CANCELLED（不是超时） */
static void test_password_cancel(void)
{
    pid_t pw = fixture_spawn_pw();
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    if (pw < 0)
        return;
    o = pw_opts();
    drv_init(&d);
    d.hk_reply = 1;
    d.prompt_replies[0] = NULL;   /* 第一问就取消 */
    d.n_prompts_set = 1;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 20000));
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_CANCELLED);
        CHECK_EQ_INT(d.prompt_n, 1);
        hb_session_free(s);
    }
    kill(pw, SIGTERM);
    waitpid(pw, NULL, 0);
}

/* kbi→password 回退：本 fixture sshd 在 method 列表里挂名
 * keyboard-interactive（实测方法串 = publickey,password,
 * keyboard-interactive），但 UsePAM no 且无其他 kbdint 设备，
 * kbi 尝试零 prompt 直接失败。此时密码从未送出，客户端应回退
 * password 方法正常发问（首问 "…的密码"，重试 "密码错误，请重试"），
 * 而不是把 kbi 挂名失败当作认证终结。 */
static void test_password_kbi_fallback(void)
{
    pid_t pw = fixture_spawn_pw();
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    if (pw < 0)
        return;
    o = pw_opts();
    drv_init(&d);
    d.hk_reply = 1;
    d.prompt_replies[0] = "bad1";
    d.prompt_replies[1] = "bad2";
    d.prompt_replies[2] = "bad3";
    d.n_prompts_set = 3;
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 30000));
        /* 回退成立：password 方法的 ≥2 次提示照常到达 */
        CHECK(d.prompt_n >= 2);
        if (d.prompt_n >= 1)
            CHECK_EQ_INT(d.prompt_codes[0], 0);
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_AUTH);
        CHECK_EQ_INT(d.connected, 0);
        hb_session_free(s);
    }
    kill(pw, SIGTERM);
    waitpid(pw, NULL, 0);
}

/* kbi prompt 分类器：密码类 prompt 命中（首轮可静默填已知密码），
 * OTP 等非密码类不命中（必须抛给用户，防把密码当 OTP 送出去）。 */
static void test_kbi_pw_prompt(void)
{
    static const char *const yes[] = {
        "Password:", "password:", "PASSWORD:",
        "nian@127.0.0.1's password: ",
        "Password", "Enter passphrase for key:",
        "Passwort:", "Mot de passe :", "Contraseña:",
        "Senha:", "Wachtwoord:", "Hasło:",
        "密码:", "пароль:", "パスワード:",
    };
    static const char *const no[] = {
        "Verification code:", "Passcode or option (1-3):",
        "OTP:", "Enter code:", "TOTP:", "PIN:",
        "", "Pass", "pass", "ypass", "assword",
        "Challenge:", "Response:",
    };
    size_t i;
    for (i = 0; i < sizeof yes / sizeof yes[0]; i++) {
        if (!hb__ssh_kbi_is_pw_prompt(yes[i], strlen(yes[i])))
            fprintf(stderr, "missed pw prompt: %s\n", yes[i]);
        CHECK(hb__ssh_kbi_is_pw_prompt(yes[i], strlen(yes[i])));
    }
    for (i = 0; i < sizeof no / sizeof no[0]; i++) {
        if (hb__ssh_kbi_is_pw_prompt(no[i], strlen(no[i])))
            fprintf(stderr, "non-pw prompt hit: %s\n", no[i]);
        CHECK(!hb__ssh_kbi_is_pw_prompt(no[i], strlen(no[i])));
    }
    CHECK(!hb__ssh_kbi_is_pw_prompt(NULL, 5));
    /* 非 NUL 结尾也安全（len 截断在词尾前） */
    CHECK(!hb__ssh_kbi_is_pw_prompt("Passwo", 6));
    CHECK(hb__ssh_kbi_is_pw_prompt("Passw ord? no. password yes", 24));
}

/* 7. 关闭端口 → REFUSED；不存在域名 → RESOLVE */
static void test_refused_resolve(void)
{
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    int dead = free_port();

    o = base_opts();
    o.target.port = dead;          /* 随机空闲端口 → 拒绝 */
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_REFUSED);
        CHECK(d.exited);
        hb_session_free(s);
    }

    o = base_opts();
    o.target.host = "nonexistent.invalid";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 15000));
        CHECK_EQ_INT(d.err_code, HB_SSH_ERR_RESOLVE);
        CHECK(d.exited);
        hb_session_free(s);
    }
}

/* 8. 两级 ProxyJump（同一 sshd）→ 连接并跑命令；'J' stage 事件 */
static void test_proxyjump(void)
{
    hb_ssh_opts o = base_opts();
    hb_ssh_hop jumps[2];
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    memset(jumps, 0, sizeof jumps);
    jumps[0] = o.target;
    jumps[0].label = "hop1";
    jumps[1] = o.target;
    jumps[1].label = "hop2";
    o.jumps = jumps;
    o.njumps = 2;
    o.known_lines = kl;
    o.nknown = 1;
    o.command = "echo jumped; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 20000));
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.err_code, 0);
    CHECK_EQ_INT(d.exit_code, 0);
    CHECK(d.stages_j >= 6);          /* 每个跳 ≥3 个 stage（tcp/handshake/auth） */
    {
        hb_vt_match *m = NULL;
        size_t n;
        hb_vt_lock(hb_session_vt(s));
        n = hb_vt_search(hb_session_vt(s), "jumped", false, &m);
        free(m);
        hb_vt_unlock(hb_session_vt(s));
        CHECK(n > 0);
    }
    hb_session_free(s);
}

/* 8b. ProxyJump 大流量回归：300KB base64 必须完整送达（pump 缓冲尾包） */
static void test_jump_bulk(void)
{
    hb_ssh_opts o = base_opts();
    hb_ssh_hop jumps[2];
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    memset(jumps, 0, sizeof jumps);
    jumps[0] = o.target;
    jumps[1] = o.target;
    o.jumps = jumps;
    o.njumps = 2;
    o.known_lines = kl;
    o.nknown = 1;
    /* /dev/zero → base64 全 'A'：300000B → 400000 字符 ≈ 5263 行(76/行) */
    o.command = "head -c 300000 /dev/zero | base64 -w 76; echo END";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 8000);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 30000));
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);

    /* END 出现在屏幕上，且 76-'A' 满行数量达标 → 流未被截断 */
    {
        hb_vt *vt = hb_session_vt(s);
        char *txt;
        int full = 0;

        hb_vt_lock(vt);
        txt = hb_vt_get_text(vt, -hb_vt_scrollback_count(vt), 0,
                             23, 79, false);
        hb_vt_unlock(vt);
        CHECK(txt != NULL);
        if (txt) {
            char *save = NULL;
            const char *ln;

            /* strstr 必须在 strtok_r 之前：后者会把 '\n' 改成 '\0' */
            CHECK(strstr(txt, "END") != NULL);
            ln = strtok_r(txt, "\n", &save);
            while (ln) {
                size_t l = strlen(ln), i;
                bool all_a = l >= 70;
                for (i = 0; all_a && i < l; i++)
                    if (ln[i] != 'A')
                        all_a = false;
                if (all_a)
                    full++;
                ln = strtok_r(NULL, "\n", &save);
            }
            CHECK(full >= 5000);
            free(txt);
        }
    }
    hb_session_free(s);
}

/* 8c. AUTO + ssh-agent：无配置密钥时经 agent 直通，无任何提示 */
static void test_agent(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };
    char cmd[9200];
    char *out;
    int agent_pid = 0;

    if (access("/usr/bin/ssh-agent", X_OK) != 0 ||
        access("/usr/bin/ssh-add", X_OK) != 0)
        return;   /* 无 agent 工具则跳过本项 */

    out = run_out("/usr/bin/ssh-agent -a %s/agent.sock", fix_dir);
    CHECK(out != NULL);
    if (out) {
        const char *p = strstr(out, "SSH_AGENT_PID=");
        if (p)
            agent_pid = atoi(p + 14);
    }
    snprintf(cmd, sizeof cmd,
             "SSH_AUTH_SOCK=%s/agent.sock /usr/bin/ssh-add %s/client "
             ">/dev/null 2>&1",
             fix_dir, fix_dir);
    CHECK(system(cmd) == 0);

    o.known_lines = kl;
    o.nknown = 1;
    o.target.auth = HB_SSH_AUTH_AUTO;
    o.target.privkey = NULL;
    o.command = "echo agent-ok; exit 0";
    snprintf(cmd, sizeof cmd, "%s/agent.sock", fix_dir);
    setenv("SSH_AUTH_SOCK", cmd, 1);
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (s) {
        CHECK(drv_run(s, &d, 10000));
        CHECK_EQ_INT(d.connected, 1);
        CHECK_EQ_INT(d.exit_code, 0);
        CHECK_EQ_INT(d.prompt_n, 0);   /* agent 直通：无密码/口令提示 */
        hb_session_free(s);
    }
    unsetenv("SSH_AUTH_SOCK");
    if (agent_pid > 0)
        kill((pid_t)agent_pid, SIGTERM);
}

/* 8d. detect_os → OSINFO 事件（ID=ubuntu、PRETTY_NAME 非空） */
static void test_osinfo(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.detect_os = true;
    o.command = "exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.connected, 1);
#ifdef __APPLE__
    /* 远端（macOS sshd）无 /etc/os-release → 探测不到，不发 OSINFO 事件 */
    CHECK_EQ_INT(d.osinfo_n, 0);
#else
    CHECK_EQ_INT(d.osinfo_n, 1);
    CHECK(strcmp(d.os_id, "ubuntu") == 0);
    CHECK(d.os_pretty[0] != 0);
#endif
    hb_session_free(s);
}

/* 9. 交互 shell：TERM / resize / exit */
static void test_interactive(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.command = NULL;
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    /* 等 CONNECTED 再输入 */
    {
        int64_t dl = now_ms() + 8000;
        while (!d.connected && now_ms() < dl && !d.exited) {
            struct pollfd pf = { .fd = hb_session_event_fd(s),
                                 .events = POLLIN, .revents = 0 };
            hb_sess_event ev;
            if (poll(&pf, 1, 50) > 0 && (pf.revents & POLLIN))
                while (hb_session_next_event(s, &ev))
                    drv_take(&d, s, &ev);
        }
    }
    CHECK_EQ_INT(d.connected, 1);

    hb_session_write(s, "echo $TERM\n", 11);
    CHECK(wait_screen(s, &d, "xterm-256color", 5000));

    hb_session_resize(s, 40, 120);
    usleep(300000);
    hb_session_write(s, "stty size\n", 10);
    CHECK(wait_screen(s, &d, "40 120", 5000));

    hb_session_write(s, "exit\n", 5);
    CHECK(drv_run(s, &d, 10000));
    CHECK_EQ_INT(d.exit_code, 0);
    hb_session_free(s);
}

/* A dedicated relay lets the test drop an authenticated connection without
 * stopping sshd, changing its key, or affecting any other fixture session. */
static pid_t recovery_relay(int listener)
{
    pid_t child = fork();
    if (child != 0) return child;
    int client = accept(listener, NULL, NULL);
    close(listener);
    int server = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = { .sin_family = AF_INET,
        .sin_port = htons((uint16_t)fix_port),
        .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    if (client < 0 || server < 0 || connect(server, (void *)&addr, sizeof addr))
        _exit(1);
    struct pollfd fds[] = {{.fd=client, .events=POLLIN}, {.fd=server, .events=POLLIN}};
    char buffer[16384];
    for (;;) {
        int ready = poll(fds, 2, -1);
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0) _exit(1);
        for (int i=0; i<2; i++) {
            if (!(fds[i].revents & (POLLIN | POLLHUP | POLLERR))) continue;
            ssize_t n = read(fds[i].fd, buffer, sizeof buffer);
            if (n <= 0) _exit(0);
            size_t sent = 0;
            while (sent < (size_t)n) {
                ssize_t out = write(fds[1-i].fd, buffer+sent, (size_t)n-sent);
                if (out < 0 && errno == EINTR) continue;
                if (out <= 0) _exit(1);
                sent += (size_t)out;
            }
        }
    }
}

static void recovery_drop(pid_t *relay)
{
    if (*relay <= 0) return;
    kill(*relay, SIGKILL);
    while (waitpid(*relay, NULL, 0) < 0 && errno == EINTR) {}
    *relay = -1;
}

/* Real sshd recovery: use a fresh remote PTY/shell and the retained VT. Remote
 * file effects and round-trip barriers distinguish delivery from screen echo. */
static void test_offline_reconnect(void)
{
    hb_session *session = NULL;
    hb_vt *retained = NULL;
    hb_offline_input *queue = NULL;
    char *identity = NULL, *next_identity = NULL;
    pid_t relay = -1;
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(listener >= 0);
    if (listener < 0) return;
    struct sockaddr_in addr = { .sin_family=AF_INET,
        .sin_addr.s_addr=htonl(INADDR_LOOPBACK) };
    socklen_t addrlen = sizeof addr;
    if (bind(listener, (void *)&addr, sizeof addr) ||
        listen(listener, 2) || getsockname(listener, (void *)&addr, &addrlen)) {
        CHECK(false); goto out;
    }
    hb_ssh_opts opts = base_opts();
    opts.target.port = ntohs(addr.sin_port);
    char known[1200], result[4200], command[4800];
    snprintf(known, sizeof known, "[127.0.0.1]:%d %s", opts.target.port,
             strchr(fix_khline, ' ')+1);
    const char *known_lines[] = {known};
    opts.known_lines = known_lines; opts.nknown = 1;
    snprintf(result, sizeof result, "%s/recovery-delivered", fix_dir);
    snprintf(command, sizeof command,
        "stty -echo; printf 'RECOVERY-OLD-READY\\n'; n=0; "
        "while IFS= read -r line; do printf '%%s\\n' \"$line\" >> '%s'; "
        "n=$((n+1)); printf 'RECOVERY-OLD-ACK-%%s\\n' \"$n\"; done", result);
    opts.command = command;
    identity = hb_ssh_input_identity(&opts);
    CHECK(identity != NULL);
    CHECK_EQ_INT(hb_core_init(), 0);
    queue = hb_offline_input_new();
    CHECK(queue != NULL);
    if (!queue || !identity) goto out;
    CHECK(hb_offline_input_bind(queue, identity));
    relay = recovery_relay(listener);
    CHECK(relay > 0); if (relay <= 0) goto out;
    drv events; drv_init(&events);
    session = hb_session_new_ssh(&opts, 24, 100, 200);
    CHECK(session != NULL); if (!session) goto out;
    bool ready = wait_screen(session, &events, "RECOVERY-OLD-READY", 8000);
    CHECK(ready); if (!ready) goto out;
    hb_session_write(session, "before-drop\n", 12);
    CHECK(wait_screen(session, &events, "RECOVERY-OLD-ACK-1", 5000));
    recovery_drop(&relay);
    bool exited = drv_run(session, &events, 5000);
    CHECK(exited); if (!exited) goto out;
    CHECK_EQ_INT(events.err_code, HB_SSH_ERR_DISCONNECTED);
    CHECK(!hb_session_alive(session));
    retained = hb_session_steal_vt(session);
    CHECK(retained != NULL);
    hb_session_free(session); session = NULL;

    hb_input_event input[] = {
        {.kind=HB_INPUT_EVENT_PASTE, .bytes="recovered-once", .len=14},
        {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_ENTER}
    };
    for (size_t i=0; i<sizeof input/sizeof *input; i++)
        CHECK(hb_offline_input_append_event(queue, &input[i]));
    uint64_t revision = hb_offline_input_revision(queue);
    snprintf(command, sizeof command,
        "stty -echo; printf 'RECOVERY-NEW-READY\\n'; n=0; "
        "while IFS= read -r line; do printf '%%s\\n' \"$line\" >> '%s'; "
        "n=$((n+1)); printf 'RECOVERY-NEW-ACK-%%s\\n' \"$n\"; done", result);
    opts.reuse_vt = retained;
    next_identity = hb_ssh_input_identity(&opts);
    CHECK_EQ_STR(identity, next_identity);
    CHECK(hb_offline_input_bind(queue, next_identity));
    CHECK_EQ_INT(hb_offline_input_revision(queue), revision);
    relay = recovery_relay(listener);
    CHECK(relay > 0); if (relay <= 0) goto out;
    drv_init(&events);
    session = hb_session_new_ssh(&opts, 24, 100, 200);
    CHECK(session != NULL); if (!session) goto out;
    CHECK(hb_session_vt(session) == retained);
    retained = NULL;
    ready = wait_screen(session, &events, "RECOVERY-NEW-READY", 8000);
    CHECK(ready); if (!ready) goto out;
    CHECK_EQ_INT(events.connected, 1);
    /* Wait for a remote round trip, not a timing-only absence assertion. */
    hb_session_write(session, "barrier\n", 8);
    CHECK(wait_screen(session, &events, "RECOVERY-NEW-ACK-1", 5000));
    CHECK_EQ_STR(slurp(result), "before-drop\nbarrier\n");
    CHECK_EQ_INT(hb_offline_input_revision(queue), revision);
    CHECK_EQ_INT(hb_offline_input_size(queue), 22);
    hb_input_snapshot confirmed = hb_session_input_state(session);
    CHECK(hb_offline_input_replay(queue, identity, revision, session, confirmed));
    CHECK(wait_screen(session, &events, "RECOVERY-NEW-ACK-2", 5000));
    CHECK_EQ_STR(slurp(result), "before-drop\nbarrier\nrecovered-once\n");
    CHECK_EQ_INT(hb_offline_input_size(queue), 0);
    CHECK(!hb_offline_input_replay(queue, identity, revision, session, confirmed));
    CHECK(hb_offline_input_append(queue, "discarded\n", 10));
    hb_offline_input_clear(queue);
    CHECK(!hb_offline_input_replay(queue, identity,
          hb_offline_input_revision(queue), session, hb_session_input_state(session)));
    hb_session_write(session, "final-barrier\n", 14);
    CHECK(wait_screen(session, &events, "RECOVERY-NEW-ACK-3", 5000));
    CHECK_EQ_STR(slurp(result), "before-drop\nbarrier\nrecovered-once\nfinal-barrier\n");
out:
    recovery_drop(&relay);
    if (session) hb_session_free(session);
    if (retained) hb_vt_free(retained);
    hb_offline_input_free(queue);
    free(identity); free(next_identity);
    close(listener);
}

/* 10a. 不可达目标 + 200ms 内 close → 迅速结束（CANCELLED 或 UNREACHABLE） */
static void test_cancel_connect(void)
{
    hb_ssh_opts o;
    hb_session *s;
    drv d;
    int64_t t0;

    memset(&o, 0, sizeof o);
    o.target.host = "10.255.255.1";
    o.target.port = 22;
    o.target.user = fix_user;
    o.target.auth = HB_SSH_AUTH_KEY;
    o.target.privkey = fix_key;
    o.connect_timeout_s = 30;
    drv_init(&d);
    t0 = now_ms();
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    usleep(150000);
    hb_session_close(s);
    CHECK(drv_run(s, &d, 5000));
    CHECK(now_ms() - t0 < 3000);                 /* free 也要快 */
    {
        int64_t tf = now_ms();
        hb_session_free(s);
        CHECK(now_ms() - tf < 1000);
    }
}

/* 10b. HOSTKEY 悬起时 close → CANCELLED */
static void test_cancel_during_hostkey(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    int64_t t0;

    o.command = "echo x; exit 0";
    drv_init(&d);          /* hk_reply = -1：不回应 */
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    /* 等 HOSTKEY 事件到达再 close */
    {
        int64_t dl = now_ms() + 8000;
        while (!d.hk_n && now_ms() < dl) {
            struct pollfd pf = { .fd = hb_session_event_fd(s),
                                 .events = POLLIN, .revents = 0 };
            hb_sess_event ev;
            if (poll(&pf, 1, 50) > 0 && (pf.revents & POLLIN))
                while (hb_session_next_event(s, &ev))
                    drv_take(&d, s, &ev);
        }
    }
    CHECK_EQ_INT(d.hk_n, 1);
    t0 = now_ms();
    hb_session_close(s);
    CHECK(drv_run(s, &d, 5000));
    CHECK_EQ_INT(d.err_code, HB_SSH_ERR_CANCELLED);
    {
        int64_t tf = now_ms();
        hb_session_free(s);
        CHECK(now_ms() - tf < 1000);
    }
    CHECK(now_ms() - t0 < 2000);
}

/* 11. keepalive=1s：~6s 空闲（远超 3 个间隔）后仍正常，不得误判断线 */
static void test_keepalive(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };

    o.known_lines = kl;
    o.nknown = 1;
    o.keepalive_s = 1;
    o.command = "sleep 6; echo alive; exit 0";
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        return;
    CHECK(drv_run(s, &d, 15000));
    CHECK_EQ_INT(d.connected, 1);
    CHECK_EQ_INT(d.exit_code, 0);
    CHECK_EQ_INT(d.err_code, 0);
    hb_session_free(s);
}

/* 粘贴期间不停 resize 的线程：keepalive=0 时 tick 仍是挂起包排空与
 * resize 补发的唯一驱动 —— 没有它任何 RSZ/CLX/无主挂起都会把
 * read/write 永远门死（会话冻结）。 */
typedef struct {
    hb_session  *s;
    volatile int stop;
} rsz_arg;

static void *rsz_thread(void *arg)
{
    rsz_arg *ra = arg;
    int i = 0;
    while (!ra->stop) {
        hb_session_resize(ra->s, 24 + (i % 3) * 8, 80 + (i % 5) * 10);
        i++;
        usleep(40000);
    }
    return NULL;
}

/* 出站挂起包错记回归：libssh2 会话级只有一个挂起出站 packet 槽，
 * channel_write 的半成品若被 channel_read 的内部 window-adjust /
 * keepalive 续发错记，write 重试会把同一负载再发一遍（输入重复）。
 * 场景 = 大粘贴 + 远端并发大输出：yes 洪水让 read/adjust 不停产包，
 * head -c N 恰好收 N 字节落盘，与期望文件逐字节 cmp。 */
static void test_paste_dup(void)
{
    hb_ssh_opts o = base_opts();
    hb_session *s;
    drv d;
    const char *kl[] = { fix_khline };
    uint8_t *data;
    const size_t len = 16u << 20;
    size_t i;
    char cmd[1024], exp_path[64], in_path[64], res_path[64], ready_path[4600];
    FILE *fp;
    int64_t dl;

    snprintf(exp_path, sizeof exp_path, "/tmp/hb-paste-exp-%d", getpid());
    snprintf(in_path, sizeof in_path, "/tmp/hb-paste-in-%d", getpid());
    snprintf(res_path, sizeof res_path, "/tmp/hb-paste-res-%d", getpid());
    snprintf(ready_path, sizeof ready_path, "%s/paste-ready", fix_dir);
    data = malloc(len);
    CHECK(data != NULL);
    if (!data)
        return;
    for (i = 0; i < len; i++)
        data[i] = (uint8_t)(i * 2654435761u >> 24);
    fp = fopen(exp_path, "wb");
    CHECK(fp != NULL);
    if (fp) {
        CHECK(fwrite(data, 1, len, fp) == len);
        fclose(fp);
    }

    /* yes 洪水只为了让 channel_read 在写期间不停产 adjust 包；
     * 收满 N 字节后 cmp —— 结果写文件，不走屏幕（洪水瞬间把任何
     * 输出行顶出 scrollback）。exec 带 PTY：stty raw 关行律，
     * 否则负载里的 ^C/^Z/^D 会杀停 head。
     * 关键在"远端慢慢读"：直读时远端瞬间排空、TX 从不拥塞，半成
     * 品根本不出现；死等又让远端窗口归零、write 在窗口检查处就
     * EAGAIN（不建包）。限速消费让窗口保持 >0 的同时 TX 持续堵
     * —— 半成品 + adjust 交错，正是错记→重复的场景。 */
    snprintf(cmd, sizeof cmd,
             "stty raw -echo || exit 1; : > %s; yes & YP=$!; head -c %zu | "
             "python3 -c 'import sys,time;r=sys.stdin.buffer;"
             "o=open(\"%s\",\"wb\");"
             "[(o.write(x),time.sleep(0.003)) "
             "for x in iter(lambda: r.read(65536),b\"\")]' ; "
             "kill $YP 2>/dev/null; cmp -s %s %s; echo $? > %s",
             ready_path, len, in_path, in_path, exp_path, res_path);
    o.known_lines = kl;
    o.nknown = 1;
    o.keepalive_s = 0;          /* 关 keepalive：RSZ/ORPHAN 挂起的排空
                               * 只能全靠 tick 驱动（回归用例） */
    /* 经一跳 ProxyJump：内层会话走 socketpair（内核缓冲小），给
     * 挂起包更多出现机会；直通 TCP 上远端读太快反而难得挂起。 */
    {
        static hb_ssh_hop j;
        j = o.target;
        j.label = "jmp";
        o.jumps = &j;
        o.njumps = 1;
    }
    o.command = cmd;
    drv_init(&d);
    s = hb_session_new_ssh(&o, 24, 80, 200);
    CHECK(s != NULL);
    if (!s)
        goto out;

    dl = now_ms() + 10000;
    while (!d.connected && now_ms() < dl && !d.exited) {
        struct pollfd pf = { .fd = hb_session_event_fd(s),
                             .events = POLLIN, .revents = 0 };
        hb_sess_event ev;
        if (poll(&pf, 1, 50) > 0 && (pf.revents & POLLIN))
            while (hb_session_next_event(s, &ev))
                drv_take(&d, s, &ev);
    }
    CHECK_EQ_INT(d.connected, 1);

    /* Exec acceptance precedes the remote shell's stty. Binary input sent at
     * CONNECTED can reach a canonical/echoing PTY and trigger ^C/^Z before the
     * receiver starts. This loopback fixture shares its private directory with
     * the remote command, so wait for its raw-mode acknowledgement first. */
    dl = now_ms() + 10000;
    while (access(ready_path, F_OK) != 0 && now_ms() < dl && !d.exited) {
        struct pollfd pf = { .fd = hb_session_event_fd(s), .events = POLLIN };
        hb_sess_event ev;
        if (poll(&pf, 1, 50) > 0 && (pf.revents & POLLIN))
            while (hb_session_next_event(s, &ev))
                drv_take(&d, s, &ev);
    }
    CHECK(access(ready_path, F_OK) == 0);
    if (access(ready_path, F_OK) != 0)
        goto out;

    /* 粘贴期间持续 resize：被门控时尺寸存入 hb_ssh 由 tick 补发；
     * keepalive=0 下 tick 若缺席，挂起属主会永久门死 read/write。 */
    rsz_arg ra = { .s = s, .stop = 0 };
    pthread_t rth;
    int rth_on = (pthread_create(&rth, NULL, rsz_thread, &ra) == 0);

    hb_session_write(s, (const char *)data, len);

    /* 结果写进 res 文件：0=逐字节一致；1=cmp 失败（有重复/错位）；
     * 文件迟迟不出 = head 没等到 N 字节（数据丢失/流坏）也算失败。 */
    {
        int res = -1;
        dl = now_ms() + 30000;
        while (res < 0 && now_ms() < dl) {
            char rb[8] = {0};
            FILE *rf = fopen(res_path, "r");
            if (rf) {
                if (fgets(rb, sizeof rb, rf))
                    res = atoi(rb);
                fclose(rf);
                if (res >= 0)
                    break;
            }
            {
                struct pollfd pf = { .fd = hb_session_event_fd(s),
                                     .events = POLLIN, .revents = 0 };
                hb_sess_event ev;
                if (poll(&pf, 1, 50) > 0 && (pf.revents & POLLIN))
                    while (hb_session_next_event(s, &ev))
                        drv_take(&d, s, &ev);
            }
            if (d.exited && res < 0)
                break;   /* 会话结束了还没 res 文件 → 直接判失败 */
        }
        CHECK_EQ_INT(res, 0);
    }
    if (rth_on) {
        ra.stop = 1;
        pthread_join(rth, NULL);
    }
    hb_session_close(s);
    hb_session_free(s);
    s = NULL;
out:
    if (s)
        hb_session_free(s);
    free(data);
    unlink(exp_path);
    unlink(in_path);
    unlink(res_path);
    unlink(ready_path);
}

/* ------------------------------ parse_target 单元 ------------------------------ */

static void test_parse_target(void)
{
    char *u = NULL, *h = NULL;
    int p = 0;

    CHECK_EQ_INT(hb_ssh_parse_target("root@10.0.0.5:2222", &u, &h, &p), HB_OK);
    CHECK_EQ_STR(u, "root");
    CHECK_EQ_STR(h, "10.0.0.5");
    CHECK_EQ_INT(p, 2222);
    free(u); free(h); u = h = NULL; p = 0;

    CHECK_EQ_INT(hb_ssh_parse_target("example.com", &u, &h, &p), HB_OK);
    CHECK(u == NULL);
    CHECK_EQ_STR(h, "example.com");
    CHECK_EQ_INT(p, 0);
    free(h); h = NULL;

    CHECK_EQ_INT(hb_ssh_parse_target("user@[::1]:2200", &u, &h, &p), HB_OK);
    CHECK_EQ_STR(u, "user");
    CHECK_EQ_STR(h, "::1");
    CHECK_EQ_INT(p, 2200);
    free(u); free(h); u = h = NULL; p = 0;

    CHECK_EQ_INT(hb_ssh_parse_target("[fe80::1]", &u, &h, &p), HB_OK);
    CHECK_EQ_STR(h, "fe80::1");
    CHECK_EQ_INT(p, 0);
    free(h); h = NULL;

    CHECK_EQ_INT(hb_ssh_parse_target("host:22", &u, &h, &p), HB_OK);
    CHECK_EQ_STR(h, "host");
    CHECK_EQ_INT(p, 22);
    free(h); h = NULL;

    /* 裸 IPv6 无括号 → 当 host，无端口 */
    CHECK_EQ_INT(hb_ssh_parse_target("fe80::dead:beef", &u, &h, &p), HB_OK);
    CHECK_EQ_STR(h, "fe80::dead:beef");
    CHECK_EQ_INT(p, 0);
    free(h); h = NULL;

    CHECK(hb_ssh_parse_target("", &u, &h, &p) != HB_OK);
    CHECK(hb_ssh_parse_target("@host", &u, &h, &p) != HB_OK);
    CHECK(hb_ssh_parse_target("user@", &u, &h, &p) != HB_OK);
    CHECK(hb_ssh_parse_target("host:abc", &u, &h, &p) != HB_OK);
    CHECK(hb_ssh_parse_target("host:99999", &u, &h, &p) != HB_OK);
    CHECK(hb_ssh_parse_target("[v6", &u, &h, &p) != HB_OK);

    /* err_name */
    CHECK_EQ_STR(hb_ssh_err_name(HB_SSH_ERR_AUTH), "auth_failed");
    CHECK_EQ_STR(hb_ssh_err_name(HB_SSH_ERR_HOSTKEY_CHANGED),
                 "hostkey_changed");
    CHECK_EQ_STR(hb_ssh_err_name(HB_SSH_ERR_CANCELLED), "cancelled");
    CHECK_EQ_STR(hb_ssh_err_name(HB_SSH_ERR_TIMEOUT), "timeout");
}

/* ------------------------------ main ------------------------------ */

/* Partial banner bytes are consumed inside libssh2 without a channel read. */
static void test_liveness(void)
{
    hb_ssh h = {0};
    int fd[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fd) != 0) {
        CHECK(0);
        return;
    }
    CHECK_EQ_INT(fcntl(fd[0], F_SETFL, O_NONBLOCK), 0);
    CHECK_EQ_INT(libssh2_init(0), 0);
    LIBSSH2_SESSION *sess = libssh2_session_init();
    libssh2_session_set_blocking(sess, 0);
    hb__ssh_track_inbound(&h, sess);
    CHECK_EQ_INT(write(fd[1], "SSH-", 4), 4);
    CHECK_EQ_INT(libssh2_session_handshake(sess, fd[0]), LIBSSH2_ERROR_EAGAIN);
    CHECK(h.ka_last_in > 0);
    h.keepalive_s = 30;
    h.ka_miss = 2;
    h.ka_next = h.ka_last_out = 1;
    CHECK(hb__ssh_ka_tick(&h, 0) > 0);
    CHECK_EQ_INT(h.ka_miss, 0);
    h.ka_last_in = 0;
    CHECK_EQ_INT(libssh2_session_handshake(sess, fd[0]), LIBSSH2_ERROR_EAGAIN);
    CHECK(h.ka_last_in == 0);
    for (int i = 1; i <= 3; ++i) {
        h.ka_next = 1;
        hb__ssh_ka_tick(&h, 0);
        CHECK_EQ_INT(h.disconnected, i == 3);
    }
    libssh2_session_free(sess);
    libssh2_exit();
    close(fd[0]);
    close(fd[1]);
}

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--liveness")) {
        test_liveness();
        TEST_RETURN();
    }
    bool osinfo_only = argc == 2 && !strcmp(argv[1], "--osinfo");
    if (argc != 1 && !osinfo_only) {
        fprintf(stderr, "usage: %s [--osinfo|--liveness]\n", argv[0]);
        return 2;
    }
    fixture_setup();
    if (osinfo_only) {
        test_osinfo();
        fixture_teardown();
        fprintf(stderr, "test_ssh (osinfo): %d checks, %d failures\n",
                hb_t_checks, hb_t_failures);
        TEST_RETURN();
    }
    test_parse_target();        /* 不依赖 sshd 的先跑 */
    test_tofu();
    test_known_match();
    test_noninteractive_restore_boundaries();
    test_known_hashed();
    test_mismatch_reject();
    test_unknown_reject();
    test_key_prompt_ok();
    test_key_prompt_cancel();
    test_genkey_auths();
    test_missing_required_certificate_rejects();
    test_user_certificate_auth();
    test_user_certificate_files();
    test_pem_enc_auth();
    test_auth_failed();
    test_password_retry();
    test_ask_auth_prompts_without_saved_secret();
    test_inline_identity_choice();
    test_password_cancel();
    test_password_kbi_fallback();
    test_kbi_pw_prompt();
    test_refused_resolve();
    test_proxyjump();
    test_jump_bulk();
    test_agent();
    test_osinfo();
    test_interactive();
    test_paste_dup();
    test_offline_reconnect();
    test_cancel_connect();
    test_cancel_during_hostkey();
    test_keepalive();
    fixture_teardown();
    fprintf(stderr, "test_ssh: %d checks, %d failures\n",
            hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
