#include "net.h"
#include "harbor/platform.h"
#include "harbor/session.h"

#include "harbor/sftp.h"
#include "harbor/pf.h"
#include "harbor/ssh.h"
#include "session_priv.h"
#include "recording_priv.h"

#include <errno.h>
#include <stdio.h>
#include <fcntl.h>
#ifndef _WIN32
#include <poll.h>
#include <termios.h>
#endif
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <pthread/qos.h>
#include <sys/select.h>
#elif defined(__linux__)
#include <dirent.h>
#endif

#ifdef _WIN32
#define channel_read hb_net_recv
#define channel_write hb_net_send
#define channel_close hb_net_close
#define SESSION_READ HB_NET_READ
#define SESSION_WRITE HB_NET_WRITE
#define SESSION_HANGUP HB_NET_HANGUP
#define SESSION_ERROR HB_NET_ERROR
#else
#define channel_read read
#define channel_write write
#define channel_close close
#define SESSION_READ POLLIN
#define SESSION_WRITE POLLOUT
#define SESSION_HANGUP POLLHUP
#define SESSION_ERROR (POLLERR | POLLNVAL)
#endif

#define READ_CHUNK (64 * 1024)

typedef struct ev_node {
    hb_sess_event ev;
    struct ev_node *next;
} ev_node;

typedef struct run_node {
    hb_session_run_fn fn;
    void *ud;
    struct run_node *next;
} run_node;

struct hb_session {
    hb_session_transport tr;
    hb_vt   *vt;
    pthread_t th;
    bool     th_started;

    hb_socket cmd_r, cmd_w;   /* UI→线程（写队列/resize/close 唤醒） */
    hb_socket ev_r, ev_w;    /* 线程→UI（事件可读） */

    pthread_mutex_t mu;
    ev_node *ev_head, *ev_tail;
    bool out_pending;               /* 合并的 OUTPUT 事件 */

    /* 待写字节队列（UI 追加、线程冲刷） */
    uint8_t *wq;
    size_t   wq_len, wq_cap;

    /* coalesced resize：只保留最新 */
    int  pend_rows, pend_cols;

    bool want_close;
    bool exited;
    int  exit_code;

    /* 应答管道（HOSTKEY / PROMPT）：连接线程阻塞等待 UI 回复 */
    pthread_cond_t reply_cv;
    int  reply_kind;        /* 0=无等待, HB__REPLY_* */
    bool reply_done;
    int  reply_accept;      /* HOSTKEY：1 接受 0 拒绝 */
    char *reply_secret;     /* PROMPT：sodium_malloc 的回复，NULL=取消 */

    hb_record_writer *recording; /* worker only */
    char *record_start_path;uint64_t record_limit;
    bool record_requested,record_stop;

    hb_session_tap_fn tap;
    void *tap_ud;

    /* run_on_thread 队列：UI 追加、线程取干 */
    struct run_node *run_head, *run_tail;

    void *udata;            /* transport 私有数据（SFTP 引擎） */

    /* 完成监控引擎（FR-13）：仅 session 线程在 mu 下触碰；
     * set_watch 换引擎也在 mu 内完成。watch_next = poll 建议的下个检查时刻。 */
    hb_watch *watch;
    int64_t   watch_next;

    /* Shell History 命令采集（FR-08）。
     * hist_on 由 UI 线程在 mu 下设置；
     * osc_* 仅 session 线程触碰（vt 事件置标志，feed 后提取屏幕文本）；
     * hl_* 仅 UI 线程输入路径触碰，echo 判定标志例外地在 mu 下同步。 */
    bool replaying; /* worker-only: no historical side effects or VT replies */
    bool hist_on;
    bool input_connected, input_shell, input_osc_seen, input_prompt;
    bool input_anchor;
    int input_row, input_col;
    uint64_t input_pushed;
    uint64_t input_revision;
    uint64_t input_generation;
    hb_input_state input_last_state;
    pid_t input_last_foreground;
    bool osc133_seen;            /* 见过任一 'B' → OSC 133 路径接管 */
    bool osc_b_valid;
    int  osc_b_row, osc_b_col;
    uint64_t osc_b_pushed;
    bool osc_c_flag;
    int  osc_c_row, osc_c_col;
    uint64_t osc_c_pushed;
    /* C 到达时快照的 B 位置：同一 feed 块里下一个提示符的 B
     * 会覆盖 osc_b_*，待提取的区间必须有自己的副本。 */
    int  osc_pb_row, osc_pb_col;
    uint64_t osc_pb_pushed;

    char  *hl; size_t hl_len, hl_cap;  /* 启发式累积的输入行（utf8） */
    bool   hl_bad;                     /* 方向/历史/Tab/控制键 → 行不可信 */
    bool   hl_typed;                   /* 行内有可打印输入 */
    int    hl_srow, hl_scol;           /* 首次输入的屏幕位置（=提示行尾） */
    uint64_t hl_pushed;
};

/* ------------------------------ 事件队列 ------------------------------ */

void hb_sess_event_clear(hb_sess_event *ev)
{
    free(ev->text);
    free(ev->text2);
    free(ev->extra);
    if (ev->watch) {
        hb_watch_hit_clear(ev->watch);
        free(ev->watch);
    }
    if (ev->sftp) {
        hb_sftp_result_free(ev->sftp);
        ev->sftp = NULL;
    }
    if (ev->pf) {
        hb_pf_status_free(ev->pf);
        ev->pf = NULL;
    }
    ev->text = ev->text2 = ev->extra = NULL;
    ev->watch = NULL;
}

void hb__session_emit_ex(hb_session *s, hb_sess_ev_type type, char mark,
                         int code, const char *text, const char *text2,
                         const char *extra)
{
    ev_node *n;
    char w = 'e';
    if (!s)
        return;
    /* Bulk output often arrives before the UI consumes its previous event.
     * Keep the pending check and enqueue under one lock, without allocating
     * a node or fetching a timestamp for each coalesced read. */
    if (type == HB_SESS_EV_OUTPUT) {
        pthread_mutex_lock(&s->mu);
        if (s->out_pending) {
            pthread_mutex_unlock(&s->mu);
            return;
        }
    }
    n = calloc(1, sizeof *n);
    if (!n) {
        if (type == HB_SESS_EV_OUTPUT)
            pthread_mutex_unlock(&s->mu);
        return;
    }
    n->ev.type = type;
    n->ev.mark = mark;
    n->ev.code = code;
    n->ev.text = text ? strdup(text) : NULL;
    n->ev.text2 = text2 ? strdup(text2) : NULL;
    n->ev.extra = extra ? strdup(extra) : NULL;
    n->ev.ts_ms = hb_now_ms();

    if (type == HB_SESS_EV_OUTPUT)
        s->out_pending = true;
    else
        pthread_mutex_lock(&s->mu);
    if (s->ev_tail)
        s->ev_tail->next = n;
    else
        s->ev_head = n;
    s->ev_tail = n;
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->ev_w, &w, 1) < 0) { /* 忽略 EAGAIN */ }
}

void hb__session_emit(hb_session *s, hb_sess_ev_type type, char mark, int code,
                      const char *text, const char *text2)
{
    hb__session_emit_ex(s, type, mark, code, text, text2, NULL);
}

/* ------------------------------ Shell History（FR-08） ------------------------------
 * 两条采集路径：
 *  - OSC 133：见过 'B' 后，命令 = 屏幕上 B→C 之间的回显文本（取 vt 已有解析，
 *    不复制转义状态机）。位置按 total_pushed 换算回滚屏差。
 *  - 回退启发式：用户输入拼行；Enter 时在 密码提示/备用屏/不可信行/无前导空格/
 *    no-echo 等条件下才 emit。 */

static void hist_line_reset(hb_session *s)
{
    s->hl_len = 0;
    if (s->hl)
        s->hl[0] = 0;
    s->hl_bad = false;
    s->hl_typed = false;
    s->hl_srow = -1;
}

static void hist_sample_pos(hb_session *s)
{
    int r, c, shape;
    bool vis, bl;
    hb_vt_cursor(s->vt, &r, &c, &vis, &bl, &shape);
    s->hl_srow = r;
    s->hl_scol = c;
    s->hl_pushed = hb_vt_total_pushed(s->vt);
}

static void hist_put(hb_session *s, const char *utf8, size_t n)
{
    if (s->hl_len == 0)
        hist_sample_pos(s);
    if (s->hl_len + n + 1 > s->hl_cap) {
        size_t nc = s->hl_cap ? s->hl_cap * 2 : 256;
        char *nb;
        while (s->hl_len + n + 1 > nc)
            nc *= 2;
        nb = realloc(s->hl, nc);
        if (!nb)
            return;
        s->hl = nb;
        s->hl_cap = nc;
    }
    memcpy(s->hl + s->hl_len, utf8, n);
    s->hl_len += n;
    s->hl[s->hl_len] = 0;
    s->hl_typed = true;
}

/* 删最后一个 utf8 codepoint */
static void hist_bs(hb_session *s)
{
    if (!s->hl_len)
        return;
    do {
        s->hl_len--;
    } while (s->hl_len &&
         ((unsigned char)s->hl[s->hl_len] & 0xc0) == 0x80);
    s->hl[s->hl_len] = 0;
}

/* 密码/敏感提示检测：输入起点之前的屏幕行文本含关键词且以 :/： 结尾。
 * （read -p "[sudo] password for x:" 这类有回显的提示也覆盖） */
static int ci_has(const char *hay, const char *needle)
{
    size_t hl = strlen(hay), nl = strlen(needle), i, j;
    if (!nl || nl > hl)
        return 0;
    for (i = 0; i + nl <= hl; i++) {
        for (j = 0; j < nl; j++) {
            char a = hay[i + j], b = needle[j];
            if (a >= 'A' && a <= 'Z') a += 32;
            if (b >= 'A' && b <= 'Z') b += 32;
            if (a != b)
                break;
        }
        if (j == nl)
            return 1;
    }
    return 0;
}

static bool text_secret_prompt(const char *t)
{
    static const char *KWS[] = {
        "pass", "password", "passphrase", "密码", "口令", "pin",
        "token", "otp", "verification code"
    };
    bool sec = false;
    size_t n, i;
    if (!t)
        return false;
    n = strlen(t);
    while (n && (t[n - 1] == ' ' || t[n - 1] == '\t'))
        n--;
    /* 必须以 ':' 或 '：'(EF BC 9A) 结尾 */
    if ((n >= 1 && t[n - 1] == ':') ||
        (n >= 3 && !memcmp(t + n - 3, "\xef\xbc\x9a", 3))) {
        for (i = 0; i < sizeof KWS / sizeof KWS[0] && !sec; i++)
            sec = ci_has(t, KWS[i]);
    }
    return sec;
}

static bool hist_secret_prompt(hb_session *s)
{
    char *text;
    bool secret;
    long row;
    if (s->hl_srow < 0) return false;
    row = s->hl_srow - (long)(hb_vt_total_pushed(s->vt) - s->hl_pushed);
    text = hb_vt_get_text(s->vt, (int)row, 0, (int)row, s->hl_scol, true);
    secret = text_secret_prompt(text);
    free(text);
    return secret;
}

/* no-echo 判定（密码/隐藏输入）：键入期间光标没动 = 输入未被回显。
 * read -s / stty -echo 之类；比"等输出字节"更直接（Enter 自身换行不算）。 */
static bool hist_noecho(hb_session *s)
{
    int r, c, shape;
    bool vis, bl;
    if (!s->hl_typed || s->hl_srow < 0)
        return false;
    hb_vt_cursor(s->vt, &r, &c, &vis, &bl, &shape);
    return (hb_vt_total_pushed(s->vt) + (uint64_t)r) ==
               (s->hl_pushed + (uint64_t)s->hl_srow) &&
           c == s->hl_scol;
}

/* Enter：按回退启发式决定是否上报命令（OSC 133 见过 'B' 后交给 OSC 路径）。 */
static void hist_finish_line(hb_session *s)
{
    bool emit_it;

    if (!s->hist_on)
        return;
    emit_it = !s->osc133_seen && !s->hl_bad && s->hl_len &&
              s->hl[0] != ' ' && !hist_noecho(s) &&
              !hb_vt_altscreen(s->vt) && !hist_secret_prompt(s);
    if (emit_it)
        hb__session_emit(s, HB_SESS_EV_COMMAND, 0, 0, s->hl, NULL);
    hist_line_reset(s);
}

/* write/paste 路径的原始字节流（IME commit / 粘贴文本） */
static void hist_bytes(hb_session *s, const char *data, size_t len)
{
    size_t i;
    for (i = 0; i < len; i++) {
        unsigned char c = (unsigned char)data[i];
        if (c == '\r' || c == '\n')
            hist_finish_line(s);
        else if (c == 0x08 || c == 0x7f)
            hist_bs(s);
        else if (c == 0x03 || c == 0x15)        /* ^C ^U */
            hist_line_reset(s);
        else if (c == 0x09)                    /* Tab 补全 → 行不可信 */
            s->hl_bad = true;
        else if (c < 0x20 || c == 0x1b)
            s->hl_bad = true;
        else
            hist_put(s, data + i, 1);
    }
}

/* session 线程：feed 之后处理 OSC 133 C 提取 */
static void hist_after_feed(hb_session *s)
{
    bool c;
    int cr, cc;
    uint64_t cp;

    int br, bc;
    uint64_t bp;

    pthread_mutex_lock(&s->mu);
    c = s->hist_on && s->osc_c_flag;
    s->osc_c_flag = false;
    cr = s->osc_c_row;
    cc = s->osc_c_col;
    cp = s->osc_c_pushed;
    br = s->osc_pb_row;
    bc = s->osc_pb_col;
    bp = s->osc_pb_pushed;
    pthread_mutex_unlock(&s->mu);
    if (!c)
        return;
    {
        uint64_t pn = hb_vt_total_pushed(s->vt);
        long r0 = br - (long)(pn - bp);
        long r1 = cr - (long)(pn - cp);
        char *txt = hb_vt_get_text(s->vt, (int)r0, bc,
                                   (int)r1, cc, false);
        if (txt) {
            char *b = txt, *e;
            while (*b == ' ' || *b == '\t' || *b == '\r' || *b == '\n')
                b++;
            e = b + strlen(b);
            while (e > b && (e[-1] == ' ' || e[-1] == '\t' ||
                             e[-1] == '\r' || e[-1] == '\n'))
                *--e = 0;
            if (*b && !hb_vt_altscreen(s->vt))
                hb__session_emit(s, HB_SESS_EV_COMMAND, 0, 0, b, NULL);
            free(txt);
        }
    }
}

/* WATCH 事件：hit 需要深拷贝（emit_ex 的 text 槽位不够） */
static void emit_watch_hit(hb_session *s, const hb_watch_hit *hit)
{
    ev_node *n;
    char w = 'e';
    hb_watch_hit *cp;
    if (!s || !hit)
        return;
    n = calloc(1, sizeof *n);
    cp = calloc(1, sizeof *cp);
    if (!n || !cp) { free(n); free(cp); return; }
    *cp = *hit;
    cp->rule    = hit->rule    ? strdup(hit->rule)    : NULL;
    cp->line    = hit->line    ? strdup(hit->line)    : NULL;
    cp->command = hit->command ? strdup(hit->command) : NULL;
    cp->title   = hit->title   ? strdup(hit->title)   : NULL;
    n->ev.type = HB_SESS_EV_WATCH;
    n->ev.watch = cp;
    n->ev.ts_ms = hb_now_ms();

    pthread_mutex_lock(&s->mu);
    if (s->ev_tail)
        s->ev_tail->next = n;
    else
        s->ev_head = n;
    s->ev_tail = n;
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->ev_w, &w, 1) < 0) {}
}

/* SFTP 结果事件：r 的所有权移交事件队列 */
void hb__session_emit_sftp(hb_session *s, struct hb_sftp_result *r)
{
    ev_node *n;
    char w = 'e';
    if (!s || !r)
        return;
    n = calloc(1, sizeof *n);
    if (!n) {
        hb_sftp_result_free(r);
        return;
    }
    n->ev.type = HB_SESS_EV_SFTP;
    n->ev.sftp = r;
    n->ev.ts_ms = hb_now_ms();
    pthread_mutex_lock(&s->mu);
    if (s->ev_tail)
        s->ev_tail->next = n;
    else
        s->ev_head = n;
    s->ev_tail = n;
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->ev_w, &w, 1) < 0) {}
}

/* 转发状态事件：st 的所有权移交事件队列 */
void hb__session_emit_pf(hb_session *s, struct hb_pf_status *st)
{
    ev_node *n;
    char w = 'e';
    if (!s || !st)
        return;
    n = calloc(1, sizeof *n);
    if (!n) {
        hb_pf_status_free(st);
        return;
    }
    n->ev.type = HB_SESS_EV_FORWARD;
    n->ev.pf = st;
    n->ev.ts_ms = hb_now_ms();
    pthread_mutex_lock(&s->mu);
    if (s->ev_tail)
        s->ev_tail->next = n;
    else
        s->ev_head = n;
    s->ev_tail = n;
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->ev_w, &w, 1) < 0) {}
}

void hb__session_set_udata(hb_session *s, void *p)
{
    if (!s)
        return;
    pthread_mutex_lock(&s->mu);
    s->udata = p;
    pthread_mutex_unlock(&s->mu);
}

void *hb__session_udata(hb_session *s)
{
    void *p;
    if (!s)
        return NULL;
    pthread_mutex_lock(&s->mu);
    p = s->udata;
    pthread_mutex_unlock(&s->mu);
    return p;
}

void hb__session_wake(hb_session *s)
{
    char w = 'w';
    if (!s)
        return;
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

hb_socket hb__session_cmd_fd(hb_session *s)
{
    return s ? s->cmd_r : HB_SOCKET_INVALID;
}

/* 引擎全部调用都收拢在 mu 内，替换/销毁才与线程安全。 */
static void watch_feed(hb_session *s, const char *bytes, size_t len)
{
    pthread_mutex_lock(&s->mu);
    if (s->watch)
        hb_watch_feed(s->watch, bytes, len, hb_now_ms());
    pthread_mutex_unlock(&s->mu);
}

/* Keep raw output and synchronous VT events in byte order. Feeding the whole
 * batch to watch first loses B..C echoes (and can feed task output before C
 * arms its rules). OSC events end at BEL or ST: flush through each possible
 * terminator before feeding any following text. A leading '\\' may complete
 * an ESC from the previous read. We leave OSC parsing to VT and keep ordinary
 * text/SGR batched, rather than feeding VT one byte at a time. */
static void sess_feed_output(hb_session *s, const char *bytes, size_t len)
{
    size_t off = 0, i;
    /* The common text/SGR batch has no candidate terminator. Use libc's
     * vectorized search instead of adding a bytewise pass to that path. */
    if (!memchr(bytes, '\a', len) && !memchr(bytes, '\\', len)) {
        watch_feed(s, bytes, len);
        hb_vt_feed(s->vt, bytes, len);
        hist_after_feed(s);
        return;
    }
    for (i = 0; i < len; i++) {
        bool terminator = bytes[i] == '\a' ||
            (bytes[i] == '\\' && (i == 0 || bytes[i - 1] == '\033'));
        if (terminator || i + 1 == len) {
            size_t n = i + 1 - off;
            watch_feed(s, bytes + off, n);
            hb_vt_feed(s->vt, bytes + off, n);
            /* Extract each C interval before a later command or screen clear
             * in this same batch can overwrite its positions/content. */
            hist_after_feed(s);
            off = i + 1;
        }
    }
}

static void watch_input(hb_session *s)
{
    pthread_mutex_lock(&s->mu);
    s->input_generation++;
    if (s->watch)
        hb_watch_input(s->watch, hb_now_ms());
    pthread_mutex_unlock(&s->mu);
}

uint64_t hb_session_input_generation(hb_session *s)
{
    if (!s) return 0;
    pthread_mutex_lock(&s->mu);
    uint64_t generation = s->input_generation;
    pthread_mutex_unlock(&s->mu);
    return generation;
}

/* 排空命中队列并更新建议轮询时刻；session 线程每轮循环后调用。 */
static void watch_drain(hb_session *s)
{
    for (;;) {
        hb_watch_hit hit;
        int64_t nx = -1;
        bool got = false;
        memset(&hit, 0, sizeof hit);
        pthread_mutex_lock(&s->mu);
        if (s->watch) {
            got = hb_watch_poll(s->watch, hb_now_ms(), &hit, &nx);
            if (!got)
                s->watch_next = nx;
        } else {
            s->watch_next = -1;
        }
        pthread_mutex_unlock(&s->mu);
        if (!got)
            break;
        emit_watch_hit(s, &hit);
        hb_watch_hit_clear(&hit);
    }
}

/* 会话终结：EOF hit 必须先于 EXIT 进队列。 */
static void watch_finish(hb_session *s, int code)
{
    pthread_mutex_lock(&s->mu);
    if (s->watch)
        hb_watch_eof(s->watch, code, hb_now_ms());
    pthread_mutex_unlock(&s->mu);
    watch_drain(s);
}

/* ------------------------------ 应答管道 ------------------------------ */

void hb__session_reply_reset(hb_session *s, int kind)
{
    pthread_mutex_lock(&s->mu);
    s->reply_kind = kind;
    s->reply_done = false;
    s->reply_accept = 0;
    if (s->reply_secret) {
        hb_secret_free(s->reply_secret);
        s->reply_secret = NULL;
    }
    pthread_mutex_unlock(&s->mu);
}

int hb__session_reply_wait(hb_session *s, int *accept_out, char **sec_out)
{
    int kind, r = 0;
    pthread_mutex_lock(&s->mu);
    kind = s->reply_kind;
    while (!s->reply_done && !s->want_close)
        pthread_cond_wait(&s->reply_cv, &s->mu);
    if (s->reply_done && !s->want_close) {
        r = 1;
        if (kind == HB__REPLY_HOSTKEY && accept_out)
            *accept_out = s->reply_accept;
        if (kind == HB__REPLY_PROMPT && sec_out) {
            *sec_out = s->reply_secret;
            s->reply_secret = NULL;      /* 移交所有权 */
        }
    }
    if (s->reply_secret) {
        hb_secret_free(s->reply_secret); /* 取消路径：清掉未取走的回复 */
        s->reply_secret = NULL;
    }
    s->reply_kind = 0;
    s->reply_done = false;
    pthread_mutex_unlock(&s->mu);
    return r;
}

void hb_session_hostkey_reply(hb_session *s, bool accept)
{
    if (!s)
        return;
    pthread_mutex_lock(&s->mu);
    if (s->reply_kind == HB__REPLY_HOSTKEY && !s->reply_done) {
        s->reply_accept = accept ? 1 : 0;
        s->reply_done = true;
        pthread_cond_broadcast(&s->reply_cv);
    }
    pthread_mutex_unlock(&s->mu);
}

void hb_session_prompt_reply(hb_session *s, const char *secret)
{
    char *cp = NULL;
    if (!s)
        return;
    if (secret)
        cp = hb_secret_strdup(secret);
    pthread_mutex_lock(&s->mu);
    if (s->reply_kind == HB__REPLY_PROMPT && !s->reply_done) {
        if (s->reply_secret)
            hb_secret_free(s->reply_secret);
        s->reply_secret = cp;   /* NULL = 用户取消 */
        s->reply_done = true;
        pthread_cond_broadcast(&s->reply_cv);
        cp = NULL;
    }
    pthread_mutex_unlock(&s->mu);
    if (cp)
        hb_secret_free(cp);
}

bool hb__session_cancelled(hb_session *s)
{
    bool c;
    pthread_mutex_lock(&s->mu);
    c = s->want_close;
    pthread_mutex_unlock(&s->mu);
    return c;
}

hb_session_handle hb_session_event_fd(hb_session *s)
{
    return s ? (hb_session_handle)s->ev_r : (hb_session_handle)-1;
}

bool hb_session_next_event(hb_session *s, hb_sess_event *out)
{
    ev_node *n;
    char buf[64];
    bool empty;

    pthread_mutex_lock(&s->mu);
    n = s->ev_head;
    if (n) {
        s->ev_head = n->next;
        if (!s->ev_head)
            s->ev_tail = NULL;
        if (n->ev.type == HB_SESS_EV_OUTPUT)
            s->out_pending = false;
    }
    empty = (s->ev_head == NULL);
    if (empty) {
        /* 队列空：持锁排干唤醒字节。生产者是入队(锁内) → 写字节(锁外)，
         * 我们排干期间它拿不到锁，所以它写进管道的任何字节必然对应
         * 我们解锁之后入队的事件 —— 不会丢唤醒。 */
        while (channel_read(s->ev_r, buf, sizeof buf) > 0) {}
    }
    pthread_mutex_unlock(&s->mu);

    if (!n)
        return false;
    *out = n->ev;
    free(n);
    return true;
}

#ifdef _WIN32
/* The disk writer uses POSIX-only open flags and fsync. Report its absence
 * before accepting a request on the Windows transport-only build. */
hb_err hb_session_record_start(hb_session *s, const char *path, uint64_t limit)
{
    (void)s; (void)path; (void)limit;
    return HB_ERR_UNSUPPORTED;
}
void hb_session_record_stop(hb_session *s) { (void)s; }
bool hb_session_recording(hb_session *s) { (void)s; return false; }
static void record_finish(hb_session *s, int code) { (void)s; (void)code; }
static void record_control(hb_session *s) { (void)s; }
void hb__session_record_resize(hb_session *s, int rows, int cols)
{
    (void)s; (void)rows; (void)cols;
}
static void record_output(hb_session *s, const char *bytes, size_t length)
{
    (void)s; (void)bytes; (void)length;
}
#else
/* Recording owns an independent output consumer; the FR-12 sharing tap is
 * never replaced. Snapshot/start, output and resize boundaries are serialized
 * on the terminal worker; disk I/O/compression runs on its own bounded thread. */
static void record_wake(void *context){hb__session_wake(context);}
static void record_finish(hb_session *s,int exit_code)
{
    pthread_mutex_lock(&s->mu);
    char *pending=s->record_start_path;s->record_start_path=NULL;
    s->record_requested=false;s->record_stop=false;
    pthread_mutex_unlock(&s->mu);
    if(s->recording){
        char *path=strdup(hb__record_path(s->recording));
        int code=hb__record_finish(s->recording,exit_code);s->recording=NULL;
        hb__session_emit(s,HB_SESS_EV_RECORDING,0,code?-1:0,path,code?strerror(code):NULL);free(path);
    }else if(pending)hb__session_emit(s,HB_SESS_EV_RECORDING,0,-1,pending,"session ended before recording started");
    free(pending);
}
static void record_control(hb_session *s)
{
    pthread_mutex_lock(&s->mu);
    char *path=s->record_start_path;s->record_start_path=NULL;
    bool stop=s->record_stop;uint64_t limit=s->record_limit;
    pthread_mutex_unlock(&s->mu);
    if(path&&stop){
        pthread_mutex_lock(&s->mu);s->record_requested=false;s->record_stop=false;pthread_mutex_unlock(&s->mu);
        hb__session_emit(s,HB_SESS_EV_RECORDING,0,2,path,NULL);free(path);return;
    }
    if(path){
        if(!stop){
            char *snapshot=NULL;size_t length=0;int rows,cols;
            hb_vt_lock(s->vt);hb_vt_size(s->vt,&rows,&cols);hb_vt_snapshot_ansi(s->vt,1000,&snapshot,&length);hb_vt_unlock(s->vt);
            if(snapshot)s->recording=hb__record_open(path,limit,rows,cols,snapshot,length,record_wake,s);
            else errno=ENOMEM;
            free(snapshot);
            if(s->recording)hb__session_emit(s,HB_SESS_EV_RECORDING,0,1,path,NULL);
            else {
                hb__session_emit(s,HB_SESS_EV_RECORDING,0,-1,path,strerror(errno));
                pthread_mutex_lock(&s->mu);s->record_requested=false;pthread_mutex_unlock(&s->mu);
            }
        }
        free(path);
    }
    if(stop||(s->recording&&hb__record_error(s->recording)))record_finish(s,-1);
}
void hb__session_record_resize(hb_session *s,int rows,int cols)
{
    if(s->recording)hb__record_resize(s->recording,rows,cols);
}
hb_err hb_session_record_start(hb_session *s,const char *path,uint64_t limit)
{
    if(!s||!path||!*path||strlen(path)>4095||(s->tr.run&&!s->tr.metadata_completions)||
        (limit&&(limit<1024*1024||limit>4ULL*1024*1024*1024)))return HB_ERR_INVALID;
    char *copy=strdup(path);if(!copy)return HB_ERR_NOMEM;
    pthread_mutex_lock(&s->mu);
    if(s->exited||s->want_close||s->record_requested){pthread_mutex_unlock(&s->mu);free(copy);return HB_ERR_EXISTS;}
    s->record_start_path=copy;s->record_limit=limit?limit:1024ULL*1024*1024;s->record_requested=true;s->record_stop=false;
    pthread_mutex_unlock(&s->mu);hb__session_wake(s);return HB_OK;
}
void hb_session_record_stop(hb_session *s)
{
    if(!s)return;pthread_mutex_lock(&s->mu);s->record_stop=true;pthread_mutex_unlock(&s->mu);hb__session_wake(s);
}
bool hb_session_recording(hb_session *s)
{
    if(!s)return false;pthread_mutex_lock(&s->mu);bool active=s->record_requested;pthread_mutex_unlock(&s->mu);return active;
}

static void record_output(hb_session *s, const char *bytes, size_t length)
{
    if (s->recording) hb__record_output(s->recording, bytes, length);
}
#endif

/* ------------------------------ vt → session 桥 ------------------------------ */

static void sess_vt_out(const char *bytes, size_t len, void *ud)
{
    hb_session *s = ud;
    char w = 'w';
    if (s->replaying) return;
    pthread_mutex_lock(&s->mu);
    s->input_revision++;
    if (s->wq_len + len > s->wq_cap) {
        size_t ncap = (s->wq_len + len) * 2 + 256;
        uint8_t *nb = realloc(s->wq, ncap);
        if (nb) {
            s->wq = nb;
            s->wq_cap = ncap;
        }
    }
    if (s->wq_len + len <= s->wq_cap) {
        memcpy(s->wq + s->wq_len, bytes, len);
        s->wq_len += len;
    }
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

static void sess_vt_event(const hb_vt_event *ev, void *ud)
{
    hb_session *s = ud;
    if (s->replaying && ev->type != HB_VT_EV_TITLE && ev->type != HB_VT_EV_ALTSCREEN && ev->type != HB_VT_EV_CWD) return;
    switch (ev->type) {
    case HB_VT_EV_BELL:
        pthread_mutex_lock(&s->mu);
        if (s->watch) hb_watch_bell(s->watch, hb_now_ms());
        pthread_mutex_unlock(&s->mu);
        hb__session_emit(s, HB_SESS_EV_BELL, 0, 0, NULL, NULL);
        break;
    case HB_VT_EV_TITLE:
        hb__session_emit(s, HB_SESS_EV_TITLE, 0, 0, ev->text, NULL);
        break;
    case HB_VT_EV_OSC133:
        pthread_mutex_lock(&s->mu);
        s->input_osc_seen = true;
        s->input_prompt = ev->mark == 'A' || ev->mark == 'B';
        s->input_anchor = ev->mark == 'B';
        if (s->input_anchor) { s->input_row=ev->row;s->input_col=ev->col;s->input_pushed=ev->pushed; }
        s->input_revision++;
        if (s->watch && !(s->tr.metadata_completions && ev->mark == 'D')) hb_watch_osc133(s->watch, ev->mark, ev->code, hb_now_ms());
        if (s->hist_on) {
            if (ev->mark == 'B') {
                s->osc133_seen = true;
                s->osc_b_valid = true;
                s->osc_b_row = ev->row;
                s->osc_b_col = ev->col;
                s->osc_b_pushed = ev->pushed;
            } else if (ev->mark == 'C' && s->osc_b_valid) {
                s->osc_c_flag = true;
                s->osc_c_row = ev->row;
                s->osc_c_col = ev->col;
                s->osc_c_pushed = ev->pushed;
                s->osc_pb_row = s->osc_b_row;
                s->osc_pb_col = s->osc_b_col;
                s->osc_pb_pushed = s->osc_b_pushed;
                s->osc_b_valid = false;
            }
        }
        pthread_mutex_unlock(&s->mu);
        /* Preserve the marker position before later bytes in this same read
         * move the cursor. Readers can extract a bounded command region from
         * the existing VT without intercepting or rewriting stdout. */
        char position[96];
        snprintf(position, sizeof position, "%llu:%d:%d",
                 (unsigned long long)ev->pushed, ev->row, ev->col);
        hb__session_emit(s, HB_SESS_EV_OSC133, ev->mark, ev->code, position, NULL);
        break;
    case HB_VT_EV_NOTIFY:
        pthread_mutex_lock(&s->mu);
        if (s->watch)
            hb_watch_notify(s->watch, ev->text, ev->text2, hb_now_ms());
        pthread_mutex_unlock(&s->mu);
        hb__session_emit(s, HB_SESS_EV_NOTIFY, 0, 0, ev->text, ev->text2);
        break;
    case HB_VT_EV_CLIPBOARD:
        hb__session_emit(s, HB_SESS_EV_CLIPBOARD, 0, 0, ev->text, NULL);
        break;
    case HB_VT_EV_ALTSCREEN:
        hb__session_emit(s, HB_SESS_EV_ALTSCREEN, 0, ev->code, NULL, NULL);
        break;
    case HB_VT_EV_CWD:
        hb__session_emit(s, HB_SESS_EV_CWD, 0, 0, ev->text, NULL);
        break;
    }
}

/* ------------------------------ 线程 ------------------------------ */

static void sess_flush_write(hb_session *s)
{
    uint8_t *chunk = NULL;
    size_t len = 0;
    ssize_t n;

    /* 取出整个队列（写可能短写 → 未写部分塞回队首） */
    pthread_mutex_lock(&s->mu);
    if (s->wq_len) {
        len = s->wq_len;
        chunk = malloc(len);
        if (chunk) {
            memcpy(chunk, s->wq, len);
            s->wq_len = 0;
        } else {
            len = 0;
        }
    }
    pthread_mutex_unlock(&s->mu);

    if (!chunk || len == 0) {
        free(chunk);
        return;
    }
    n = s->tr.write(s->tr.ctx, (const char *)chunk, len);
    if (n < 0)
        n = 0;
    if ((size_t)n < len) {           /* 没写完，塞回队首 */
        pthread_mutex_lock(&s->mu);
        if (len - (size_t)n + s->wq_len > s->wq_cap) {
            size_t ncap = (len - (size_t)n + s->wq_len) * 2;
            uint8_t *nb = realloc(s->wq, ncap);
            if (nb) {
                s->wq = nb;
                s->wq_cap = ncap;
            }
        }
        if (len - (size_t)n + s->wq_len <= s->wq_cap) {
            memmove(s->wq + (len - (size_t)n), s->wq, s->wq_len);
            memcpy(s->wq, chunk + n, len - (size_t)n);
            s->wq_len += len - (size_t)n;
        }
        pthread_mutex_unlock(&s->mu);
    }
    free(chunk);
}

static bool sess_pending_write(hb_session *s)
{
    bool p;
    pthread_mutex_lock(&s->mu);
    p = s->wq_len > 0;
    pthread_mutex_unlock(&s->mu);
    return p;
}

/* session 线程：取干并执行 run 队列（read→tap→feed 间隙调用） */
static void sess_run_queued(hb_session *s)
{
    for (;;) {
        run_node *n;
        pthread_mutex_lock(&s->mu);
        n = s->run_head;
        if (n) {
            s->run_head = n->next;
            if (!s->run_head)
                s->run_tail = NULL;
        }
        pthread_mutex_unlock(&s->mu);
        if (!n)
            break;
        n->fn(s, n->ud);
        free(n);
    }
}

/* Framed transports use these worker-only hooks while retaining the same
 * UI queues, VT, output taps, history and watch engine as ordinary terminals. */
static void shell_history_worker(hb_session *s, void *ud)
{
    /* The generic queue can run inline after shutdown. Never use the SSH
     * transport from that fallback or after the user asked to close it. */
    pthread_mutex_lock(&s->mu);
    bool connected = s->th_started && s->input_connected && !s->want_close && !s->exited;
    pthread_mutex_unlock(&s->mu);
    if (connected) s->tr.shell_history(s->tr.ctx, (int)(intptr_t)ud);
}

bool hb_session_request_shell_history(hb_session *s, int request)
{
    if (!s || !s->tr.shell_history || request <= 0 || !hb_session_alive(s)) return false;
    hb_session_run_on_thread(s, shell_history_worker, (void *)(intptr_t)request);
    return true;
}

static void stop_persistent_worker(hb_session *s,void *ud)
{
    (void)ud;if(s->tr.stop_persistent)s->tr.stop_persistent(s->tr.ctx);
}
bool hb_session_persistent_stop(hb_session *s)
{
    if(!s||!s->tr.stop_persistent||!hb_session_alive(s))return false;
    hb_session_run_on_thread(s,stop_persistent_worker,NULL);return true;
}
void hb__session_ready(hb_session *s)
{
    pthread_mutex_lock(&s->mu);s->input_connected=true;pthread_mutex_unlock(&s->mu);
}
void hb__session_output(hb_session *s,const char *bytes,size_t length,bool replay)
{
    s->replaying=replay;
    if(replay)hb_vt_feed(s->vt,bytes,length);
    else {
        record_output(s, bytes, length);
        hb_session_tap_fn tap;void *ud;
        pthread_mutex_lock(&s->mu);tap=s->tap;ud=s->tap_ud;pthread_mutex_unlock(&s->mu);
        if(tap)tap(s,bytes,length,ud);
        sess_feed_output(s,bytes,length);
    }
    s->replaying=false;
    hb__session_emit(s,HB_SESS_EV_OUTPUT,0,0,NULL,NULL);
}
bool hb__session_process(hb_session *s)
{
    char commands[64];while(channel_read(s->cmd_r,commands,sizeof commands)>0){}
    pthread_mutex_lock(&s->mu);
    bool closing=s->want_close;int rows=s->pend_rows,cols=s->pend_cols;s->pend_rows=0;
    pthread_mutex_unlock(&s->mu);
    if(closing)return false;
    record_control(s);
    if(rows>0){hb__session_record_resize(s,rows,cols);hb_vt_resize(s->vt,rows,cols);if(s->tr.resize)s->tr.resize(s->tr.ctx,rows,cols);}
    sess_run_queued(s);sess_flush_write(s);watch_drain(s);return true;
}
void hb__session_persistent_completion(hb_session *s,int code,int64_t elapsed,bool offline)
{
    pthread_mutex_lock(&s->mu);
    if(s->watch)hb_watch_remote_completion(s->watch,code,elapsed,offline);
    pthread_mutex_unlock(&s->mu);
    watch_drain(s);
}

#ifdef __APPLE__
static int pty_fd_op(void *ctx);

/* Darwin's poll has appreciable setup cost on each short PTY read.
 * Only use select for the read-only pair. EOF is reported as readable
 * and handled by the existing nonblocking read loop. */
static int pty_wait(struct pollfd pf[2], int timeout_ms)
{
    int cmd = pf[0].fd, pty = pf[1].fd;
    if (pf[1].events != POLLIN || cmd < 0 || pty < 0 ||
        cmd >= FD_SETSIZE || pty >= FD_SETSIZE)
        return poll(pf, 2, timeout_ms);

    fd_set reads;
    FD_ZERO(&reads);
    FD_SET(cmd, &reads);
    FD_SET(pty, &reads);
    struct timeval tv = { timeout_ms / 1000, (timeout_ms % 1000) * 1000 };
    int n = select((cmd > pty ? cmd : pty) + 1, &reads, NULL, NULL,
                   timeout_ms < 0 ? NULL : &tv);
    if (n > 0) {
        if (FD_ISSET(cmd, &reads))
            pf[0].revents = POLLIN;
        if (FD_ISSET(pty, &reads))
            pf[1].revents = POLLIN;
    }
    return n;
}
#endif

static void *sess_thread(void *arg)
{
    hb_session *s = arg;
#ifdef __APPLE__
    /* Local PTY reads and VT feeds are on the interactive input path. */
    if (s->tr.fd == pty_fd_op)
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    char *buf = malloc(READ_CHUNK);
    bool eof = false;
    bool out_dirty = false;
    int code = -1;

    if (s->tr.connect) {
        int rc = s->tr.connect(s->tr.ctx, s);
        if (rc != 0) {
            /* transport 已经在 connect 里 emit 过具体 ERROR */
            pthread_mutex_lock(&s->mu);
            s->exited = true;
            s->exit_code = -1;
            pthread_mutex_unlock(&s->mu);
            record_finish(s,-1);
            watch_finish(s, -1);
            hb__session_emit(s, HB_SESS_EV_EXIT, 0, -1, "connect failed", NULL);
            free(buf);
            return NULL;
        }
    }

    pthread_mutex_lock(&s->mu);
    s->input_connected = !s->tr.deferred_connected;
    pthread_mutex_unlock(&s->mu);

    /* 自定义 run 循环（SFTP）：接管线程直到关闭/断线，返回值即 EXIT code */
    if (s->tr.run) {
        int rc = s->tr.run(s->tr.ctx, s);
        pthread_mutex_lock(&s->mu);
        s->exited = true;
        s->exit_code = rc;
        pthread_mutex_unlock(&s->mu);
        record_finish(s,rc);
        watch_finish(s, rc);
        hb__session_emit(s, HB_SESS_EV_EXIT, 0, rc,
                         s->tr.exit_text ? s->tr.exit_text(s->tr.ctx)
                                         : "session ended",
                         NULL);
        free(buf);
        return NULL;
    }

    for (;;) {
#ifdef _WIN32
        hb_net_watch pf[2];
#else
        struct pollfd pf[2];
#endif
        int nfd, tmo;
        char cmds[64];
        ssize_t nr;

#ifdef _WIN32
        pf[0] = (hb_net_watch){s->cmd_r, HB_NET_READ, 0};
        pf[1] = (hb_net_watch){s->tr.fd(s->tr.ctx), HB_NET_READ |
                              (sess_pending_write(s) ? HB_NET_WRITE : 0), 0};
#else
        pf[0].fd = s->cmd_r;
        pf[0].events = POLLIN;
        pf[0].revents = 0;
        pf[1].fd = s->tr.fd(s->tr.ctx);
        pf[1].events = POLLIN | (sess_pending_write(s) ? POLLOUT : 0);
        pf[1].revents = 0;
#endif
        /* poll 超时 = min(传输层 tick, watch 建议的下个检查时刻) */
        tmo = s->tr.tick ? s->tr.tick(s->tr.ctx) : -1;
        bool buffered = s->tr.buffered && s->tr.buffered(s->tr.ctx);
        if (buffered) tmo = 0;
        pthread_mutex_lock(&s->mu);
        if (s->watch && s->watch_next >= 0) {
            int64_t wms = s->watch_next - hb_now_ms();
            int wt = wms <= 0 ? 0 : (wms > 60000 ? 60000 : (int)wms);
            tmo = (tmo < 0) ? wt : (wt < tmo ? wt : tmo);
        }
        pthread_mutex_unlock(&s->mu);
#ifdef _WIN32
        nfd = hb_net_wait(pf, 2, tmo < 0 ? 60000 : tmo);
#else
#ifdef __APPLE__
        if (s->tr.fd == pty_fd_op)
            nfd = pty_wait(pf, tmo);
        else
#endif
            nfd = poll(pf, 2, tmo);
#endif
        if (nfd < 0) {
            if (hb_net_interrupted(hb_net_error()))
                continue;
            break;
        }

#ifdef _WIN32
        if (pf[0].ready & HB_NET_READ) {
#else
        if (pf[0].revents & POLLIN) {
#endif
            while ((nr = channel_read(s->cmd_r, cmds, sizeof cmds)) > 0) {}
        }

#ifdef _WIN32
        unsigned transport_ready = pf[1].ready;
#else
        unsigned transport_ready = pf[1].revents;
#endif
        if (buffered) transport_ready |= SESSION_READ;
        /* 处理控制命令 */
        pthread_mutex_lock(&s->mu);
        if (s->want_close) {
            pthread_mutex_unlock(&s->mu);
            break;
        }
        if (s->pend_rows > 0) {
            int r = s->pend_rows, c = s->pend_cols;
            s->pend_rows = 0;
            pthread_mutex_unlock(&s->mu);
            hb__session_record_resize(s,r,c);
            hb_vt_resize(s->vt, r, c);
            if (s->tr.resize)
                s->tr.resize(s->tr.ctx, r, c);
        } else {
            pthread_mutex_unlock(&s->mu);
        }

        record_control(s);

        /* run_on_thread 队列：此刻处于两次 read→tap→feed 之间，
         * 回调取到的 vt 状态与下一个 tap 的 dseq 严格同点。 */
        sess_run_queued(s);

        /* 写冲刷 */
        if (transport_ready & (SESSION_WRITE | SESSION_READ) || sess_pending_write(s))
            sess_flush_write(s);

        /* 读：pty 一次只吐几十字节，聚满一块再喂 vt，否则每次喂都是固定开销 */
        if (transport_ready & SESSION_READ) {
            size_t len = 0;
            for (;;) {
                ssize_t n = s->tr.read(s->tr.ctx, buf + len, READ_CHUNK - len);
                if (n > 0) {
                    len += (size_t)n;
                    if (len < READ_CHUNK)
                        continue;
                } else if (n == 0) {
                    eof = true;
                } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
                    eof = true;     /* EIO 等 → 视为结束 */
                }
                break;
            }
            if (len) {
                record_output(s, buf, len);
                hb_session_tap_fn tf;
                void *td;
                pthread_mutex_lock(&s->mu);
                tf = s->tap;
                td = s->tap_ud;
                pthread_mutex_unlock(&s->mu);
                if (tf)
                    tf(s, buf, len, td);
                sess_feed_output(s, buf, len);
                out_dirty = true;
            }
        }
        if (transport_ready & (SESSION_ERROR | SESSION_HANGUP))
            eof = true;

        if (s->tr.poll_exit && s->tr.poll_exit(s->tr.ctx, &code)) {
            /* 进程已死：可能还有残留输出，下一轮 POLLIN 读干后再退 */
            if (!eof && (transport_ready & SESSION_READ) == 0)
                eof = true;
        }
        /* 每轮 poll 通知一次；out_pending 事件侧再合并 */
        if (out_dirty) {
            hb__session_emit(s, HB_SESS_EV_OUTPUT, 0, 0, NULL, NULL);
            out_dirty = false;
        }
        watch_drain(s);
        if (eof)
            break;
    }

    /* 主动关闭 → 传输层挂断（SIGHUP 等价物） */
    {
        bool wc;
        pthread_mutex_lock(&s->mu);
        wc = s->want_close;
        pthread_mutex_unlock(&s->mu);
        if (wc && s->tr.close)
            s->tr.close(s->tr.ctx);
    }

    /* 收尾：EOF 前最后一批输出也通知 */
    if (out_dirty)
        hb__session_emit(s, HB_SESS_EV_OUTPUT, 0, 0, NULL, NULL);

    /* 取退出码 */
    if (code < 0 && s->tr.poll_exit) {
        int c = -1, i;
        for (i = 0; i < 100 && !s->tr.poll_exit(s->tr.ctx, &c); i++)
#ifdef _WIN32
            Sleep(1);
#else
            usleep(1000);
#endif
        if (i < 100)
            code = c;
    }

    pthread_mutex_lock(&s->mu);
    s->exited = true;
    s->exit_code = code;
    pthread_mutex_unlock(&s->mu);
    record_finish(s,code);
    watch_finish(s, code);            /* EOF hit 先于 EXIT */
    hb__session_emit(s, HB_SESS_EV_EXIT, 0, code,
                     s->tr.exit_text ? s->tr.exit_text(s->tr.ctx)
                                     : "process exited",
                     NULL);
    free(buf);
    return NULL;
}

/* ------------------------------ 构造/接口 ------------------------------ */

#ifndef _WIN32
static int pty_fd_op(void *ctx) { return hb_pty_fd(ctx); }
static ssize_t pty_read_op(void *ctx, char *b, size_t n) { return read(hb_pty_fd(ctx), b, n); }
static ssize_t pty_write_op(void *ctx, const char *b, size_t n) { return write(hb_pty_fd(ctx), b, n); }
static int pty_resize_op(void *ctx, int r, int c) { return hb_pty_resize(ctx, r, c) == HB_OK ? 0 : -1; }
static bool pty_poll_exit_op(void *ctx, int *code) { return hb_pty_reap(ctx, code); }
static void pty_close_op(void *ctx) { hb_pty_hangup(ctx); }
static void pty_destroy_op(void *ctx) { hb_pty_free(ctx); }

#endif

hb_session *hb_session_new_transport(hb_session_transport *tr,
                                   int rows, int cols, int scrollback_lines,
                                   hb_vt *reuse_vt)
{
    hb_session *s = calloc(1, sizeof *s);
    if (!s)
        return NULL;
    s->tr = *tr;
    s->input_connected = tr->connect == NULL;
    if (reuse_vt) {
        s->vt = reuse_vt;
        hb_vt_reset_for_reuse(s->vt);
        hb_vt_resize(s->vt, rows, cols);
    } else {
        s->vt = hb_vt_new(rows, cols, scrollback_lines);
    }
    if (!s->vt) {
        free(s);
        return NULL;
    }
    hb_vt_set_output_fn(s->vt, sess_vt_out, s);
    hb_vt_set_event_fn(s->vt, sess_vt_event, s);

    pthread_mutex_init(&s->mu, NULL);
    pthread_cond_init(&s->reply_cv, NULL);
    s->pend_rows = 0;
    s->exit_code = -1;
    s->watch_next = -1;

#ifdef _WIN32
    hb_socket pair[2];
    if (hb_net_pair(pair) != 0) goto fail;
    s->cmd_r = pair[0]; s->cmd_w = pair[1];
    if (hb_net_pair(pair) != 0) {
        channel_close(s->cmd_r); channel_close(s->cmd_w);
        goto fail;
    }
    s->ev_r = pair[0]; s->ev_w = pair[1];
#else
    {
        int p[2];
        if (pipe(p) != 0)
            goto fail;
        s->cmd_r = p[0];
        s->cmd_w = p[1];
    }
    {
        int p[2];
        if (pipe(p) != 0) {
            channel_close(s->cmd_r);
            channel_close(s->cmd_w);
            goto fail;
        }
        s->ev_r = p[0];
        s->ev_w = p[1];
    }
    {
        int flags;
        flags = fcntl(s->cmd_r, F_GETFL);
        fcntl(s->cmd_r, F_SETFL, flags | O_NONBLOCK);
        flags = fcntl(s->cmd_w, F_GETFL);
        fcntl(s->cmd_w, F_SETFL, flags | O_NONBLOCK);
        flags = fcntl(s->ev_r, F_GETFL);
        fcntl(s->ev_r, F_SETFL, flags | O_NONBLOCK);
        flags = fcntl(s->ev_w, F_GETFL);
        fcntl(s->ev_w, F_SETFL, flags | O_NONBLOCK);
    }

#endif

    if (pthread_create(&s->th, NULL, sess_thread, s) != 0) {
        channel_close(s->cmd_r); channel_close(s->cmd_w);
        channel_close(s->ev_r);  channel_close(s->ev_w);
        goto fail;
    }
    s->th_started = true;
    return s;

fail:
    pthread_cond_destroy(&s->reply_cv);
    pthread_mutex_destroy(&s->mu);
    /* 复用的 vt 不在失败时释放：所有权仍归调用方（摘掉指向本 s 的回调） */
    if (s->vt == reuse_vt) {
        hb_vt_set_output_fn(s->vt, NULL, NULL);
        hb_vt_set_event_fn(s->vt, NULL, NULL);
    } else {
        hb_vt_free(s->vt);
    }
    free(s);
    return NULL;
}

#ifndef _WIN32
hb_session *hb_session_new_local_vt(const hb_pty_opts *opts, hb_vt *reuse,
                                    int scrollback_lines)
{
    hb_pty *p = NULL;
    hb_session_transport tr;
    int rows = 24, cols = 80;

    if (hb_pty_spawn(opts, &p) != HB_OK || !p)
        return NULL;
    if (opts) {
        if (opts->rows > 0) rows = opts->rows;
        if (opts->cols > 0) cols = opts->cols;
    }
    memset(&tr, 0, sizeof tr);
    tr.ctx = p;
    tr.fd = pty_fd_op;
    tr.read = pty_read_op;
    tr.write = pty_write_op;
    tr.resize = pty_resize_op;
    tr.poll_exit = pty_poll_exit_op;
    tr.close = pty_close_op;
    tr.destroy = pty_destroy_op;
    tr.connect = NULL;

    {
        hb_session *s = hb_session_new_transport(&tr, rows, cols,
                                                 scrollback_lines, reuse);
        if (!s) {
            hb_pty_free(p);
            return NULL;
        }
        {
            const char *shell = opts && opts->shell ? opts->shell : hb_platform_path("shell");
            const char *base = shell ? strrchr(shell, '/') : NULL;
            base = base ? base + 1 : shell;
            pthread_mutex_lock(&s->mu);
            s->input_shell = (!opts || (!opts->command&&!opts->argv)) && base &&
                (!strcmp(base, "sh") || !strcmp(base, "bash") || !strcmp(base, "zsh") ||
                 !strcmp(base, "fish") || !strcmp(base, "dash") || !strcmp(base, "ksh") ||
                 !strcmp(base, "csh") || !strcmp(base, "tcsh"));
            pthread_mutex_unlock(&s->mu);
        }
        return s;
    }
}

hb_session *hb_session_new_local(const hb_pty_opts *opts, int scrollback_lines)
{
    return hb_session_new_local_vt(opts, NULL, scrollback_lines);
}

#endif

hb_vt *hb_session_vt(hb_session *s) { return s ? s->vt : NULL; }

hb_vt *hb_session_steal_vt(hb_session *s)
{
    hb_vt *v;
    if (!s)
        return NULL;
    /* 仅 EXIT 之后允许：线程设置 exited 之后不再触碰 vt。
     * alive()==false 但 want_close 时线程可能仍在喂 vt —— 必须看 exited。 */
    pthread_mutex_lock(&s->mu);
    if (!s->exited) {
        pthread_mutex_unlock(&s->mu);
        return NULL;
    }
    v = s->vt;
    s->vt = NULL;
    pthread_mutex_unlock(&s->mu);
    /* 摘掉指向本 session 的回调，复用方会在 new_transport 里重新挂上。 */
    if (v) {
        hb_vt_set_output_fn(v, NULL, NULL);
        hb_vt_set_event_fn(v, NULL, NULL);
    }
    return v;
}

void hb_session_set_watch(hb_session *s, const hb_watch_cfg *cfg)
{
    hb_watch *nw, *old;
    char w = 'w';
    if (!s)
        return;
    /* 引擎构造（regex 编译）可在锁外做；替换在锁内是原子的。 */
    nw = cfg ? hb_watch_new(cfg) : NULL;
    pthread_mutex_lock(&s->mu);
    old = s->watch;
    s->watch = nw;
    s->watch_next = -1;
    pthread_mutex_unlock(&s->mu);
    if (old)
        hb_watch_free(old);
    /* 唤醒 session 线程重算 poll 超时 */
    if (nw && channel_write(s->cmd_w, &w, 1) < 0) {}
}

void hb_session_set_history(hb_session *s, bool on)
{
    if (!s)
        return;
    if (s->tr.raw_device) on = false;
    pthread_mutex_lock(&s->mu);
    s->hist_on = on;
    if (!on) {
        s->osc_c_flag = false;
        s->osc_b_valid = false;
        s->osc133_seen = false;
    }
    pthread_mutex_unlock(&s->mu);
    if (!on) {
        s->hl_len = 0;
        if (s->hl) s->hl[0] = 0;
        s->hl_bad = s->hl_typed = false;
        s->hl_srow = -1;
    }
}

bool hb_session_queue_notice(hb_session *s, uint64_t generation, const char *data, size_t len)
{
    if (!s || !data || !len || len > 4096)
        return false;
    pthread_mutex_lock(&s->mu);
    bool ready = !s->exited && !s->want_close && !s->wq_len && s->input_generation == generation;
    if (ready && s->wq_cap < len) {
        uint8_t *next = realloc(s->wq, len);
        if (next) {
            s->wq = next;
            s->wq_cap = len;
        } else {
            ready = false;
        }
    }
    if (ready) {
        memcpy(s->wq, data, len);
        s->wq_len = len;
        s->input_generation++;
        s->input_revision++;
        if (s->watch)
            hb_watch_input(s->watch, hb_now_ms());
    }
    pthread_mutex_unlock(&s->mu);
    if (ready) {
        char w = 'w';
        while (channel_write(s->cmd_w, &w, 1) < 0 && hb_net_interrupted(hb_net_error())) {}
    }
    return ready;
}

void hb_session_write(hb_session *s, const char *data, size_t len)
{
    char w = 'w';
    if (!s || !data)
        return;
    watch_input(s);
    if (s->hist_on)
        hist_bytes(s, data, len);
    pthread_mutex_lock(&s->mu);
    s->input_revision++;
    if (s->wq_len + len > s->wq_cap) {
        size_t ncap = (s->wq_len + len) * 2 + 256;
        uint8_t *nb = realloc(s->wq, ncap);
        if (nb) {
            s->wq = nb;
            s->wq_cap = ncap;
        }
    }
    if (s->wq_len + len <= s->wq_cap) {
        memcpy(s->wq + s->wq_len, data, len);
        s->wq_len += len;
    }
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

void hb_session_key(hb_session *s, hb_key key, int mods)
{
    if (!s || !s->vt)
        return;
    watch_input(s);
    if (s->hist_on) {
        if (mods)
            s->hl_bad = true;
        else if (key == HB_KEY_ENTER)
            hist_finish_line(s);
        else if (key == HB_KEY_BACKSPACE)
            hist_bs(s);
        else
            s->hl_bad = true;
    }
    hb_vt_key(s->vt, key, mods);
}

void hb_session_unichar(hb_session *s, uint32_t c, int mods)
{
    char u8[4];
    if (!s || !s->vt)
        return;
    watch_input(s);
    if (s->hist_on) {
        if ((mods & ~HB_MOD_SHIFT) == 0 && c >= 0x20 && c != 0x7f) {
            u8[0] = 0;
            {
                /* utf8 编码（与 vt.c 同款） */
                size_t n;
                if (c < 0x80) {
                    u8[0] = (char)c;
                    n = 1;
                } else if (c < 0x800) {
                    u8[0] = (char)(0xc0 | (c >> 6));
                    u8[1] = (char)(0x80 | (c & 0x3f));
                    n = 2;
                } else if (c < 0x10000) {
                    u8[0] = (char)(0xe0 | (c >> 12));
                    u8[1] = (char)(0x80 | ((c >> 6) & 0x3f));
                    u8[2] = (char)(0x80 | (c & 0x3f));
                    n = 3;
                } else {
                    u8[0] = (char)(0xf0 | (c >> 18));
                    u8[1] = (char)(0x80 | ((c >> 12) & 0x3f));
                    u8[2] = (char)(0x80 | ((c >> 6) & 0x3f));
                    u8[3] = (char)(0x80 | (c & 0x3f));
                    n = 4;
                }
                hist_put(s, u8, n);
            }
        } else if ((c & 0x7f) == 0x03 || (c & 0x7f) == 0x15 ||
                   ((mods & HB_MOD_CTRL) &&
                    ((c & ~0x20u) == 'C' || (c & ~0x20u) == 'U')))
            /* ^C/^U：控制字节或 Ctrl+字母两种入径都要清行重录 */
            hist_line_reset(s);
        else
            s->hl_bad = true;                  /* Ctrl/Meta 编辑/搜索等 */
    }
    hb_vt_unichar(s->vt, c, mods);
}

void hb_session_paste(hb_session *s, const char *utf8)
{
    if (!s || !s->vt)
        return;
    watch_input(s);
    if (s->hist_on && utf8)
        hist_bytes(s, utf8, strlen(utf8));
    hb_vt_paste(s->vt, utf8);
}

void hb_session_resize(hb_session *s, int rows, int cols)
{
    char w = 'r';
    pthread_mutex_lock(&s->mu);
    s->pend_rows = rows;
    s->pend_cols = cols;
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

bool hb_session_alive(hb_session *s)
{
    bool a;
    if (!s)
        return false;
    pthread_mutex_lock(&s->mu);
    a = !s->exited && !s->want_close;
    pthread_mutex_unlock(&s->mu);
    return a;
}

#ifndef _WIN32
static pid_t session_local_foreground(hb_session *s,int *fd_out)
{
    if(!s)return -1;
    pthread_mutex_lock(&s->mu);
    bool local=s->tr.fd==pty_fd_op&&!s->exited&&!s->want_close&&s->input_connected;
    int fd=local?hb_pty_fd(s->tr.ctx):-1;
    pthread_mutex_unlock(&s->mu);
    if(fd_out)*fd_out=fd;
    return fd>=0?tcgetpgrp(fd):-1;
}

static bool local_process_info(pid_t pid,hb_session_process_info *out)
{
    hb_session_process_info info={0};info.pid=pid;
#ifdef __APPLE__
    struct proc_bsdinfo process={0};
    if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&process,sizeof process)!=(int)sizeof process)return false;
    char executable[PROC_PIDPATHINFO_MAXSIZE];
    int path_length=proc_pidpath(pid,executable,sizeof executable);if(path_length<=0)return false;
    executable[sizeof executable-1]=0;const char *name=strrchr(executable,'/');name=name?name+1:executable;
    snprintf(info.name,sizeof info.name,"%s",name);
    info.birth=(uint64_t)process.pbi_start_tvsec*1000000ULL+process.pbi_start_tvusec;
#elif defined(__linux__)
    char path[64],bytes[4096];snprintf(path,sizeof path,"/proc/%ld/stat",(long)pid);
    int proc=open(path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);if(proc<0)return false;
    ssize_t n=read(proc,bytes,sizeof bytes-1);close(proc);if(n<=0)return false;bytes[n]=0;
    char *start=strchr(bytes,'('),*end=strrchr(bytes,')');
    if(!start||!end||end<=start||end[1]!=' ')return false;
    char *field=end+2;
    for(int index=3;index<=22;index++){
        while(*field==' ')field++;if(!*field)return false;
        if(index==22){char *tail=NULL;errno=0;info.birth=strtoull(field,&tail,10);if(errno||tail==field)return false;break;}
        while(*field&&*field!=' ')field++;
    }
    snprintf(path,sizeof path,"/proc/%ld/exe",(long)pid);char executable[4096];
    ssize_t path_length=readlink(path,executable,sizeof executable-1);if(path_length<=0)return false;executable[path_length]=0;
    static const char deleted[]=" (deleted)";
    if((size_t)path_length>sizeof deleted-1&&!strcmp(executable+path_length-(sizeof deleted-1),deleted))executable[path_length-(sizeof deleted-1)]=0;
    const char *name=strrchr(executable,'/');name=name?name+1:executable;snprintf(info.name,sizeof info.name,"%s",name);
#else
    return false;
#endif
    if(!info.name[0]||!info.birth)return false;
    const char *base=info.name[0]=='-'?info.name+1:info.name;
    const char *shells[]={"sh","bash","zsh","fish","dash","ksh","csh","tcsh","pwsh","powershell"};
    for(size_t i=0;i<sizeof shells/sizeof *shells;i++)if(!strcmp(base,shells[i])){info.is_shell=true;break;}
    *out=info;return true;
}

bool hb_session_foreground_process(hb_session *s,hb_session_process_info *out)
{
    if(!out)return false;memset(out,0,sizeof *out);
    pid_t pid=session_local_foreground(s,NULL);
    return pid>0&&local_process_info(pid,out);
}

bool hb_session_foreground_processes(hb_session *s,hb_session_process_info *out,size_t capacity,size_t *count)
{
    if(count)*count=0;
    if(!out||!count||!capacity||capacity>64)return false;
    int fd=-1;pid_t group=session_local_foreground(s,&fd);
    hb_session_process_info leader={0},values[64];size_t used=0;
    if(group<=0||!local_process_info(group,&leader))return false;
    values[used++]=leader;
#ifdef __APPLE__
    pid_t pids[65]={0};int listed=proc_listpgrppids(group,pids,sizeof pids);
    /* libproc's convenience wrapper returns a PID count, not byte length. */
    if(listed<=0||listed>=65)return false;
    for(size_t i=0;i<(size_t)listed;i++){
        pid_t pid=pids[i];if(pid<=0||pid==group||getpgid(pid)!=group)continue;
        hb_session_process_info info={0};if(!local_process_info(pid,&info)||getpgid(pid)!=group)continue;
        if(used>=capacity)return false;values[used++]=info;
    }
#elif defined(__linux__)
    DIR *directory=opendir("/proc");if(!directory)return false;
    struct dirent *entry;bool overflow=false;
    while((entry=readdir(directory))){
        char *end=NULL;errno=0;long number=strtol(entry->d_name,&end,10);
        if(errno||!end||*end||number<=0||number>INT32_MAX)continue;
        pid_t pid=(pid_t)number;if(pid==group||getpgid(pid)!=group)continue;
        hb_session_process_info info={0};if(!local_process_info(pid,&info)||getpgid(pid)!=group)continue;
        if(used>=capacity){overflow=true;break;}values[used++]=info;
    }
    closedir(directory);if(overflow)return false;
#else
    return false;
#endif
    /* Do not combine a snapshot from different PTY foreground instances. */
    hb_session_process_info current={0};
    if(session_local_foreground(s,NULL)!=group||tcgetpgrp(fd)!=group||!local_process_info(group,&current)||current.birth!=leader.birth||strcmp(current.name,leader.name))return false;
    memcpy(out,values,used*sizeof *out);*count=used;return true;
}

bool hb_session_raw_editor(hb_session *s,int64_t pid)
{
    if (!s || !s->vt || pid <= 0) return false;
    hb_vt_lock(s->vt);
    pthread_mutex_lock(&s->mu);
    bool ok = false;
    if (s->tr.fd == pty_fd_op && !s->exited && !s->want_close && s->input_connected &&
        s->reply_kind != HB__REPLY_PROMPT) {
        int fd = hb_pty_fd(s->tr.ctx);
        struct termios settings;
        if (tcgetpgrp(fd) == pid && tcgetattr(fd, &settings) == 0 &&
            !(settings.c_lflag & (ECHO | ICANON))) {
            int row, col;
            hb_vt_cursor(s->vt, &row, &col, NULL, NULL, NULL);
            char *text = hb_vt_get_text(s->vt, row, 0, row, col, true);
            ok = text && !text_secret_prompt(text);
            free(text);
        }
    }
    pthread_mutex_unlock(&s->mu);
    hb_vt_unlock(s->vt);
    return ok;
}

#else
bool hb_session_foreground_process(hb_session *s, hb_session_process_info *out)
{
    (void)s;
    if (out) memset(out, 0, sizeof *out);
    return false;
}

bool hb_session_foreground_processes(hb_session *s, hb_session_process_info *out,
                                     size_t capacity, size_t *count)
{
    (void)s; (void)out; (void)capacity;
    if (count) *count = 0;
    return false;
}

bool hb_session_raw_editor(hb_session *s, int64_t pid)
{
    (void)s; (void)pid;
    return false;
}
#endif

/* Caller holds VT (if present), then mu; also used for guarded enqueue. */
static hb_input_snapshot input_state_locked(hb_session *s)
{
    hb_input_snapshot snapshot = { .state = HB_INPUT_ENDED };
    bool connected, ended, osc_seen, prompt, shell, local, run;
    int reply_kind;
    pid_t foreground = -1, shell_group = -1;
    hb_input_state state;
    if (!s) return snapshot;
    ended = s->exited || s->want_close;
    connected = s->input_connected;
    osc_seen = s->input_osc_seen;
    prompt = s->input_prompt;
    shell = s->input_shell;
    reply_kind = s->reply_kind;
#ifdef _WIN32
    local = false;
#else
    local = s->tr.fd == pty_fd_op;
#endif
    run = s->tr.run != NULL && !s->tr.metadata_completions;
    state = ended ? HB_INPUT_ENDED : !connected || run ? HB_INPUT_CONNECTING : HB_INPUT_UNKNOWN;
    if (!ended && connected && !run) {
        bool secret = reply_kind == HB__REPLY_PROMPT, alternate = false;
#ifndef _WIN32
        if (local) {
            struct termios settings;
            int fd = hb_pty_fd(s->tr.ctx);
            foreground = tcgetpgrp(fd);
            shell_group = getpgid(hb_pty_pid(s->tr.ctx));
            /* Interactive shell line editors also disable ECHO while rendering
             * keys themselves. Canonical hidden reads and hidden foreground
             * applications are sensitive; noncanonical shell editing still
             * needs OSC/prompt evidence to be classified as idle. */
            if (tcgetattr(fd, &settings) == 0 && !(settings.c_lflag & ECHO) &&
                ((settings.c_lflag & ICANON) || !shell ||
                 (foreground > 0 && foreground != shell_group))) secret = true;
        }
#endif
        if (s->vt) {
            int row, col;
            char *text;
            hb_vt_cursor(s->vt, &row, &col, NULL, NULL, NULL);
            text = hb_vt_get_text(s->vt, row, 0, row, col, true);
            /* A failed prompt snapshot cannot authorize recovery input. */
            secret = secret || !text || text_secret_prompt(text);
            free(text);
            alternate = hb_vt_altscreen(s->vt);
        }
        if (secret) state = HB_INPUT_SENSITIVE;
        else if (alternate || (local && (!shell || (foreground > 0 && foreground != shell_group)))) state = HB_INPUT_BUSY;
        else if (osc_seen) state = prompt ? HB_INPUT_IDLE : HB_INPUT_BUSY;
    }
    if (state != s->input_last_state || foreground != s->input_last_foreground) {
        s->input_last_state = state;
        s->input_last_foreground = foreground;
        s->input_revision++;
    }
    snapshot.state = state;
    snapshot.revision = s->input_revision;
    return snapshot;
}

hb_input_snapshot hb_session_input_state(hb_session *s)
{
    if (!s) return (hb_input_snapshot){ .state = HB_INPUT_ENDED };
    /* Match VT callbacks: never acquire VT after mu. */
    if (s->vt) hb_vt_lock(s->vt);
    pthread_mutex_lock(&s->mu);
    hb_input_snapshot snapshot = input_state_locked(s);
    pthread_mutex_unlock(&s->mu);
    if (s->vt) hb_vt_unlock(s->vt);
    return snapshot;
}

bool hb_session_write_guarded(hb_session *s, hb_input_snapshot expected,
                               const char *bytes, size_t len)
{
    hb_input_event event = { .kind = HB_INPUT_EVENT_RAW, .bytes = bytes, .len = len };
    return hb_session_write_events_guarded(s, expected, &event, 1);
}

static bool write_events_guarded(hb_session *s, hb_input_snapshot expected,
                                  const hb_input_event *events, size_t count,
                                  bool user_paste)
{
    if (!s || !s->vt || !events || !count) return false;
    bool accepted = false;
    char *bytes = NULL;
    size_t len = 0;
    if (s->vt) hb_vt_lock(s->vt);
    pthread_mutex_lock(&s->mu);
    hb_input_snapshot current = input_state_locked(s);
    if (current.state != expected.state || current.revision != expected.revision ||
        (current.state != HB_INPUT_IDLE && current.state != HB_INPUT_BUSY &&
         current.state != HB_INPUT_UNKNOWN)) goto out;
    if (!hb_vt_encode_input(s->vt, events, count, &bytes, &len) ||
        len > SIZE_MAX - s->wq_len) goto out;
    size_t needed = s->wq_len + len;
    if (needed > s->wq_cap) {
        uint8_t *grown = realloc(s->wq, needed);
        if (!grown) goto out;
        s->wq = grown;
        s->wq_cap = needed;
    }
    memcpy(s->wq + s->wq_len, bytes, len);
    s->wq_len = needed;
    /* Invalidate pending notices as well as other approvals. */
    s->input_generation++;
    s->input_revision++;
    if (s->watch) hb_watch_input(s->watch, hb_now_ms());
    accepted = true;
out:
    pthread_mutex_unlock(&s->mu);
    /* User-initiated snippets keep the ordinary paste/Return history rules.
     * Only accepted input may update the UI-owned heuristic line. Hold VT until
     * this is done so an echo cannot move its anchor between validation and
     * tracking; hist_finish_line may enqueue an event and must not hold mu.
     * Recovery/installer callers continue bypassing heuristic capture. */
    if (accepted && user_paste && s->hist_on) {
        hist_bytes(s, events[0].bytes, events[0].len);
        if (count == 2) hist_finish_line(s);
    }
    if (s->vt) hb_vt_unlock(s->vt);
    hb_secret_free(bytes);
    if (accepted) hb__session_wake(s);
    return accepted;
}

bool hb_session_write_events_guarded(hb_session *s, hb_input_snapshot expected,
                                      const hb_input_event *events, size_t count)
{
    return write_events_guarded(s, expected, events, count, false);
}

bool hb_session_paste_guarded(hb_session *s, hb_input_snapshot expected,
                               const char *utf8, bool run)
{
    if (!utf8) return false;
    hb_input_event events[] = {
        {.kind=HB_INPUT_EVENT_PASTE, .bytes=utf8, .len=strlen(utf8)},
        {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_ENTER}
    };
    return write_events_guarded(s, expected, events, run ? 2 : 1, true);
}

void hb_session_close(hb_session *s)
{
    char w = 'x';
    if (!s)
        return;
    pthread_mutex_lock(&s->mu);
    s->want_close = true;
    pthread_cond_broadcast(&s->reply_cv);   /* 唤醒阻塞在应答等待的连接线程 */
    pthread_mutex_unlock(&s->mu);
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

void hb_session_set_tap(hb_session *s, hb_session_tap_fn fn, void *ud)
{
    pthread_mutex_lock(&s->mu);
    s->tap = fn;
    s->tap_ud = ud;
    pthread_mutex_unlock(&s->mu);
}

char *hb_session_input_prefix(hb_session *s)
{
    if (!s || !s->vt) return NULL;
    char *result=NULL;
    hb_vt_lock(s->vt);
    hb_input_snapshot state=hb_session_input_state(s);
    if (state.state != HB_INPUT_IDLE && state.state != HB_INPUT_UNKNOWN) goto out;
    int row,col;
    hb_vt_cursor(s->vt,&row,&col,NULL,NULL,NULL);
    if (col <= 0) goto out;
    pthread_mutex_lock(&s->mu);
    bool anchor=s->input_anchor;
    int start_col=s->input_col;
    int64_t start_row=(int64_t)s->input_pushed+s->input_row-(int64_t)hb_vt_total_pushed(s->vt);
    pthread_mutex_unlock(&s->mu);
    if (anchor) {
        if (start_row > row || start_row < -hb_vt_scrollback_count(s->vt)) goto out;
        if (start_row == row && start_col >= col) result=strdup("");
        else result=hb_vt_get_text(s->vt,(int)start_row,start_col,row,col,false);
    } else {
        /* Conservative fallback for ordinary shell prompts without OSC 133.
         * The UI also requires this exact prefix to match its own typed input. */
        char *line=hb_vt_get_text(s->vt,row,0,row,col,false);
        const char *begin=NULL;
        if (line) {
            for (const char *p=line;*p;p++)
                if ((*p=='$' || *p=='#' || *p=='%') && p[1]==' ') begin=p+2;
            if (begin) result=strdup(begin);
            else {
                /* get_text trims trailing blanks, including the separator in
                 * an empty "$ "/"# "/"% " prompt. Confirm those actual cells
                 * instead of treating a bare marker as an editable prompt. */
                size_t length=strlen(line);
                if (length && strchr("$#%",line[length-1])) {
                    int probe=col-1; hb_cell cell;
                    while (probe>=0 && hb_vt_get_cell(s->vt,row,probe,&cell) &&
                           cell.width==1 && !cell.chars[1] &&
                           (!cell.chars[0] || cell.chars[0]==' ')) probe--;
                    if (probe>=0 && probe<col-1 && hb_vt_get_cell(s->vt,row,probe,&cell) &&
                        cell.width==1 && !cell.chars[1] && cell.chars[0]==(uint32_t)(unsigned char)line[length-1])
                        result=strdup("");
                }
            }
        }
        free(line);
    }
out:
    hb_vt_unlock(s->vt);
    return result;
}

bool hb_session_input_empty(hb_session *s)
{
    if (!s || !s->vt) return false;
    hb_vt_lock(s->vt);
    char *prefix = hb_session_input_prefix(s);
    bool empty = prefix && !*prefix;
    free(prefix);
    if (empty) {
        int row, col, cols;
        hb_vt_cursor(s->vt, &row, &col, NULL, NULL, NULL);
        hb_vt_size(s->vt, NULL, &cols);
        /* At the right margin a pending wrap and a cursor over the last
         * character share a position. Do not infer an empty edit there. */
        empty = col < cols - 1 && !hb_vt_line_wrapped(s->vt, row);
        for (int i = col; empty && i < cols; i++) {
            hb_cell cell;
            empty = hb_vt_get_cell(s->vt, row, i, &cell) && cell.width == 1 &&
                    !cell.chars[1] && (!cell.chars[0] || cell.chars[0] == ' ');
        }
    }
    hb_vt_unlock(s->vt);
    return empty;
}

void hb_session_run_on_thread(hb_session *s, hb_session_run_fn fn, void *ud)
{
    run_node *n;
    char w = 'r';
    bool run_now = false;
    if (!s || !fn)
        return;
    pthread_mutex_lock(&s->mu);
    run_now = !s->th_started || s->exited;
    if (!run_now) {
        n = calloc(1, sizeof *n);
        if (n) {
            n->fn = fn;
            n->ud = ud;
            if (s->run_tail)
                s->run_tail->next = n;
            else
                s->run_head = n;
            s->run_tail = n;
        }
    }
    pthread_mutex_unlock(&s->mu);
    if (run_now) {
        /* 线程已退出：vt 不再被喂，调用方线程持锁运行即可（语义同点）。 */
        if (s->vt)
            hb_vt_lock(s->vt);
        fn(s, ud);
        if (s->vt)
            hb_vt_unlock(s->vt);
        return;
    }
    if (channel_write(s->cmd_w, &w, 1) < 0) {}
}

void hb_session_free(hb_session *s)
{
    ev_node *n;
    if (!s)
        return;
    if (s->th_started) {
        hb_session_close(s);
        pthread_join(s->th, NULL);
    }
    if (s->tr.destroy)
        s->tr.destroy(s->tr.ctx);
    /* 排空事件队列 */
    while (s->ev_head) {
        n = s->ev_head;
        s->ev_head = n->next;
        hb_sess_event_clear(&n->ev);
        free(n);
    }
    channel_close(s->cmd_r); channel_close(s->cmd_w);
    channel_close(s->ev_r);  channel_close(s->ev_w);
    while (s->run_head) {
        run_node *n = s->run_head;
        s->run_head = n->next;
        free(n);
    }
    free(s->wq);
    if (s->reply_secret)
        hb_secret_free(s->reply_secret);
    if (s->watch)
        hb_watch_free(s->watch);
    free(s->hl);
    hb_vt_free(s->vt);
    pthread_cond_destroy(&s->reply_cv);
    pthread_mutex_destroy(&s->mu);
    free(s);
}
