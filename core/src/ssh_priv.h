#ifndef HB_SSH_PRIV_H
#define HB_SSH_PRIV_H

/* ssh.c 内部结构对 sftp.c（SFTP 引擎）开放的最小面。
 * 定义只搬不动：c_hop / pump_t / hop / hb_ssh 与等待码保持 ssh.c 语义。 */

#include "net.h"
#include "harbor/ssh.h"
#include "session_priv.h"

#include <libssh2.h>
#include <libssh2_sftp.h>

typedef LIBSSH2_RECV_FUNC(hb_ssh_recv_fn);
#ifndef _WIN32
#include <netdb.h>
#endif
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <unistd.h>

#define PUMP_BUF      (32 * 1024)

/* 等待码（远离 -hb_ssh_err 与"换源"的取值域）：取消/超时/socket 故障 */
#define W_CANCEL -100
#define W_TMOUT  -101
#define W_SOCK   -102
#define IS_WAIT(w) ((w) <= W_CANCEL)

typedef struct {
    char       *host;
    int         port;
    char       *user;
    hb_ssh_auth auth;
    char       *password;      /* sodium */
    bool        prompt_identity;
    char       *privkey;       /* sodium */
    char       *identity_file;
    char       *certificate,*certificate_file;
    char       *passphrase;    /* sodium */
    char       *label;
} c_hop;

/* ProxyJump 泵：上一跳 session 上的 direct-tcpip channel ↔ socketpair */
typedef struct {
    LIBSSH2_SESSION *sess;
    LIBSSH2_CHANNEL *ch;
    hb_socket        hop_fd;   /* 上一跳 session 的底层 socket */
    hb_socket        pair;     /* 泵持有的 socketpair 端 */
    pthread_t        th;
    bool             started;
    volatile bool    stop;
    bool             chan_eof;
    bool             pair_eof;
    bool             sent_eof;
    uint8_t          cbuf[PUMP_BUF];   /* pair → channel 暂存 */
    size_t           clen;
    uint8_t          pbuf[PUMP_BUF];   /* channel → pair 暂存 */
    size_t           plen;
    int              txop;             /* 在飞出包属主：PTX_*（libssh2≥1.11
                                        * 单出包槽，非属主调用会被错记） */
} pump_t;

typedef struct {
    c_hop            cfg;
    char             mark;     /* 'J' / 'T' */
    char             pfx[160]; /* "" 或 "[跳板 i/N label] " */
    LIBSSH2_SESSION *sess;
    hb_socket        sock;     /* 真 socket（首跳）或 socketpair 端 */
    LIBSSH2_CHANNEL *chan;     /* 目标：shell/exec；跳板：fwd channel */
    pump_t           pump;
    bool             pump_on;
} hop;

typedef struct {
    hb_session *s;
    hop        *hops;
    size_t      nhops;
    char      **known;
    size_t      nknown;
    int         timeout_ms;
    int         keepalive_s;
    char       *term;
    char      **env;
    char       *command;
    int         rows, cols;
    int64_t     ka_next;       /* 下次 keepalive 到期时刻 ms；0 = 关 */
    hb_ssh_recv_fn *shell_recv;
    int64_t     ka_last_in;    /* shell 实际收包时间，SFTP/转发记录可读时间 */
    int64_t     ka_last_out;   /* 最后一次发出 keepalive 的时刻 ms */
    int         ka_miss;       /* 连续无入站应答的 keepalive 次数 */
    bool        detect_os;
    bool        disconnected;
    bool        disconnect_emitted;
    char        errbuf[256];   /* 技术细节 → ERROR.text2 */
    hb_ssh_mode mode;          /* SHELL / SFTP / FORWARD */
    void       *sftp_eng;      /* SFTP 引擎（sftp.c 所有；SHELL 为 NULL） */
    void       *pf_eng;        /* 转发引擎（pf.c 所有；非 FORWARD 为 NULL） */
    bool        shell_initial_read;
    int         stx;           /* 目标会话挂起出站包属主（STX_*，见 ssh.c） */
    int         rsz_rows, rsz_cols;  /* 待补发的 pty 尺寸（>0 = 未送达） */
    bool        command_hints;
    bool        noninteractive;
    void       *persistent; /* ssh_persistent.c, owned */
} hb_ssh;

void hb__persist_stop(void *context);
void *hb__persist_new(const hb_persist_opts *opts);
void hb__persist_free(void *context);
int hb__persist_prepare(hb_ssh *h);
int hb__persist_verify_endpoint(hb_ssh *h,const char *endpoint);
int hb__persist_run(void *context,hb_session *session);
ssize_t hb__persist_write(void *context,const char *bytes,size_t length);
int hb__persist_resize(void *context,int rows,int cols);
ssize_t hb__ssh_stream_read(void *context,char *bytes,size_t length);
ssize_t hb__ssh_stream_write(void *context,const char *bytes,size_t length);
int hb__ssh_stream_tick(void *context);
int hb__ssh_probe(hb_ssh *h,hop *hp,const char *command,char *buffer,size_t capacity,int64_t deadline);

/* ---- sftp.c / pf.c 需要的 ssh.c 导出（均仅 session 线程上下文调用） ---- */
hop *hb__ssh_target(hb_ssh *h);
int  hb__ssh_wait_dir(hb_ssh *h, hop *hp, int64_t deadline_ms);
void hb__ssh_set_err(hb_ssh *h, const char *fmt, ...);
void hb__ssh_set_lib_err(hb_ssh *h, LIBSSH2_SESSION *sess);
void hb__ssh_emit_error(hb_ssh *h, int code, const char *text);
/* keepalive/半开检测节拍，同 ssh_tick_op。may_send=0 时只跑判死逻辑不发
 * keepalive（转发引擎在出站包挂起期间用，避免替别人续发被错记）。 */
int  hb__ssh_ka_tick(hb_ssh *h, int may_send);
void hb__ssh_track_inbound(hb_ssh *h, LIBSSH2_SESSION *sess);
/* 线程化 getaddrinfo（socktype=STREAM）：0 成功；W_* 负码。 */
int  hb__ssh_resolve(hb_ssh *h, const char *host, int port,
                     int timeout_ms, struct addrinfo **res_out);
/* FORWARD 模式构造：eng 由 pf.c 预创建（local/dynamic 监听器已绑定），
 * 本函数无条件接管所有权（含失败路径）。mode 由调用方设进 opts。 */
hb_session *hb__ssh_new_forward(const hb_ssh_opts *opts, void *pf_eng);
/* Bounded, nonblocking regular-file CertificateFile reader; malloc result. */
char *hb__ssh_certificate_file(const char *path);

/* kbi prompt 是否像密码询问（test_ssh.c 单测）。 */
int  hb__ssh_kbi_is_pw_prompt(const char *s, size_t len);

/* ---- ssh.c 需要的 sftp.c 导出 ---- */
void *hb__sftp_eng_new(void);
void  hb__sftp_eng_free(void *eng);
int   hb__sftp_eng_bind(void *eng, hb_session *s, LIBSSH2_SFTP *sf);
int   hb__sftp_run(void *ctx, hb_session *s);   /* tr.run 钩子 */

/* ---- ssh.c 需要的 pf.c 导出 ---- */
void  hb__pf_eng_free(void *eng);
/* connect 阶段收尾（remote 规则向服务器要监听；local/dynamic 只收尾）。
 * 0 成功 → tr.run 接管；<0 失败（ERROR 已发）。 */
int   hb__pf_connect(void *eng, hb_ssh *h, hop *hp, int64_t deadline_ms);
int   hb__pf_run(void *ctx, hb_session *s);     /* tr.run 钩子 */

#endif /* HB_SSH_PRIV_H */
