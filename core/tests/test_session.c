#include "test.h"

#include "harbor/session.h"
#include "harbor/watch.h"
#include "../src/session_priv.h"

#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <ctype.h>
#include <string.h>
#include <unistd.h>

/* 等到至少一类事件发生；返回 drain 出的事件数，evs 存 copy */
static int drain_events(hb_session *s, hb_sess_event *evs, int max,
                        int timeout_ms)
{
    int n = 0;
    int waited = 0;
    for (;;) {
        struct pollfd pf = { .fd = hb_session_event_fd(s),
                             .events = POLLIN, .revents = 0 };
        int r = poll(&pf, 1, 100), i;
        if (r > 0 && (pf.revents & POLLIN)) {
            while (n < max && hb_session_next_event(s, &evs[n]))
                n++;
        }
        /* 子进程 exit 可能在 OUTPUT 之后才到达：见到 EXIT 再收尾 */
        for (i = 0; i < n; i++)
            if (evs[i].type == HB_SESS_EV_EXIT) {
                while (n < max && hb_session_next_event(s, &evs[n]))
                    n++;
                return n;
            }
        waited += 100;
        if (waited > timeout_ms)
            return n;
    }
}

/* 持续 drain 直到出现某类型事件或超时 */
static int wait_for(hb_session *s, hb_sess_ev_type type, hb_sess_event *found,
                    hb_sess_event *scratch, int timeout_ms)
{
    int waited = 0;
    while (waited <= timeout_ms) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            if (ev.type == type) {
                if (found)
                    *found = ev;
                else
                    hb_sess_event_clear(&ev);
                if (scratch)
                    hb_sess_event_clear(scratch);
                return 1;
            }
            if (scratch)
                *scratch = ev;
            else
                hb_sess_event_clear(&ev);
            scratch = NULL;
        }
        usleep(20000);
        waited += 20;
    }
    return 0;
}

static int screen_has(hb_session *s, const char *text)
{
    hb_vt *vt = hb_session_vt(s);
    int rows, cols, r, found = 0;
    hb_vt_size(vt, &rows, &cols);
    hb_vt_lock(vt);
    for (r = 0; r < rows && !found; r++) {
        char *t = hb_vt_get_text(vt, r, 0, r, cols, false);
        if (t && strstr(t, text))
            found = 1;
        free(t);
    }
    hb_vt_unlock(vt);
    return found;
}

static void test_local_exit(void)
{
    hb_pty_opts o = { .shell = "/bin/sh", .command = "printf 'abc\\n'; exit 7",
                      .rows = 10, .cols = 40 };
    hb_session *s = hb_session_new_local(&o, 100);
    hb_sess_event evs[64];
    hb_sess_event *exit_ev = NULL;
    int n, i;
    int saw_output = 0;
    char *line;

    CHECK(s != NULL);
    n = drain_events(s, evs, 64, 3000);
    for (i = 0; i < n; i++) {
        if (evs[i].type == HB_SESS_EV_OUTPUT)
            saw_output = 1;
        if (evs[i].type == HB_SESS_EV_EXIT)
            exit_ev = &evs[i];
    }
    CHECK(saw_output);
    CHECK(exit_ev != NULL);
    if (exit_ev)
        CHECK_EQ_INT(exit_ev->code, 7);

    line = hb_vt_get_text(hb_session_vt(s), 0, 0, 0, 40, false);
    CHECK(line && strncmp(line, "abc", 3) == 0);
    free(line);
    CHECK(!hb_session_alive(s));
    for (i = 0; i < n; i++)
        hb_sess_event_clear(&evs[i]);
    hb_session_free(s);
}

static void test_local_interactive(void)
{
    hb_pty_opts o = { .shell = "/bin/sh", .command = "cat",
                      .rows = 10, .cols = 40 };
    hb_session *s = hb_session_new_local(&o, 100);
    hb_sess_event ev;
    int i, ok = 0;

    CHECK(s != NULL);
    hb_session_write(s, "ping\n", 5);
    /* 等回显出现在屏幕上（OUTPUT 事件驱动） */
    for (i = 0; i < 100 && !ok; i++) {
        while (hb_session_next_event(s, &ev))
            hb_sess_event_clear(&ev);
        if (screen_has(s, "ping")) {
            ok = 1;
            break;
        }
        usleep(20000);
    }
    CHECK(ok);

    /* Ctrl+C → cat 收到 SIGINT */
    hb_session_unichar(s, 'c', HB_MOD_CTRL);
    memset(&ev, 0, sizeof ev);
    ok = wait_for(s, HB_SESS_EV_EXIT, &ev, NULL, 3000);
    CHECK(ok);
    if (ok)
        CHECK_EQ_INT(ev.code, 130);   /* 128 + SIGINT(2) */
    hb_sess_event_clear(&ev);
    hb_session_free(s);
}

/* steal_vt + new_local_vt：A 会话写的内容在 B 会话接管 vt 后仍可读 */
static void test_vt_reuse(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
                      .command = "printf 'KEEPTHIS\\n'",
                      .rows = 10, .cols = 40 };
    hb_session *sa = hb_session_new_local(&o, 100);
    hb_session *sb;
    hb_vt *vt;
    hb_sess_event ev;
    char *line;
    int ok;

    CHECK(sa != NULL);
    if (!sa)
        return;
    ok = wait_for(sa, HB_SESS_EV_EXIT, &ev, NULL, 3000);
    CHECK(ok);
    hb_sess_event_clear(&ev);

    vt = hb_session_steal_vt(sa);
    CHECK(vt != NULL);
    CHECK(hb_session_vt(sa) == NULL);

    {
        hb_pty_opts o2 = { .shell = "/bin/sh",
                           .command = "printf 'SECOND\\n'",
                           .rows = 10, .cols = 40 };
        sb = hb_session_new_local_vt(&o2, vt, 100);
    }
    CHECK(sb != NULL);
    if (!sb) {
        hb_vt_free(vt);
        hb_session_free(sa);
        return;
    }
    CHECK(hb_session_vt(sb) == vt);
    ok = wait_for(sb, HB_SESS_EV_EXIT, &ev, NULL, 3000);
    CHECK(ok);
    hb_sess_event_clear(&ev);

    /* A 的 "KEEPTHIS" 与 B 的 "SECOND" 都在同一个 vt 里 */
    line = hb_vt_get_text(hb_session_vt(sb), 0, 0, 0, 39, false);
    CHECK(line && strncmp(line, "KEEPTHIS", 8) == 0);
    free(line);
    line = hb_vt_get_text(hb_session_vt(sb), 1, 0, 1, 39, false);
    CHECK(line && strncmp(line, "SECOND", 6) == 0);
    free(line);

    hb_session_free(sb);
    hb_session_free(sa);
}

static void test_vt_reuse_resets_modes(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
                      .command = "printf 'BEFORE\\n\\033[?1049h\\033[?1003h\\033[?1006h\\033[?1h\\033=\\033[?2004hTUI'",
                      .rows = 10, .cols = 40 };
    hb_session *sa = hb_session_new_local(&o, 100);
    hb_session *sb;
    hb_vt *vt;
    hb_sess_event ev;
    char *line;
    int ok;

    CHECK(sa != NULL);
    if (!sa)
        return;
    ok = wait_for(sa, HB_SESS_EV_EXIT, &ev, NULL, 3000);
    CHECK(ok);
    hb_sess_event_clear(&ev);

    vt = hb_session_steal_vt(sa);
    CHECK(vt != NULL);
    if (!vt) {
        hb_session_free(sa);
        return;
    }
    CHECK(hb_vt_altscreen(vt));
    CHECK_EQ_INT(hb_vt_mouse_mode(vt), 3);
    CHECK(hb_vt_bracketed_paste(vt));
    CHECK(hb_vt_app_cursor(vt));
    CHECK(hb_vt_app_keypad(vt));

    {
        hb_pty_opts o2 = { .shell = "/bin/sh",
                           .command = "printf 'SECOND\\n'",
                           .rows = 10, .cols = 40 };
        sb = hb_session_new_local_vt(&o2, vt, 100);
    }
    CHECK(sb != NULL);
    if (!sb) {
        hb_vt_free(vt);
        hb_session_free(sa);
        return;
    }
    CHECK(!hb_vt_altscreen(vt));
    CHECK_EQ_INT(hb_vt_mouse_mode(vt), 0);
    CHECK(!hb_vt_bracketed_paste(vt));
    CHECK(!hb_vt_app_cursor(vt));
    CHECK(!hb_vt_app_keypad(vt));

    ok = wait_for(sb, HB_SESS_EV_EXIT, &ev, NULL, 3000);
    CHECK(ok);
    hb_sess_event_clear(&ev);
    line = hb_vt_get_text(vt, 0, 0, 0, 39, false);
    CHECK(line && strncmp(line, "BEFORE", 6) == 0);
    free(line);
    line = hb_vt_get_text(vt, 1, 0, 1, 39, false);
    CHECK(line && strncmp(line, "SECOND", 6) == 0);
    free(line);

    hb_session_free(sb);
    hb_session_free(sa);
}

/* FR-13：watch 引擎接入 session。
 * 用 sh 脚本在一条命令里输出 aider 完成行、响铃并 exit 3 ——
 * 期望：rule hit → （可选 BEL）→ EOF hit(exit_code 3, ok=false) → EXIT，
 * EOF hit 必须排在 EXIT 之前。cfg 用 min_duration=0 以压缩时间线。 */
static void test_watch_session(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
        .command = "sleep 0.3; "
                   "printf 'Tokens: 1k sent, 1k received.\\n'; "
                   "sleep 0.1; exit 3",
        .rows = 10, .cols = 60 };
    hb_session *s;
    hb_watch_cfg c;
    hb_sess_event evs[64];
    hb_sess_event *watch1 = NULL, *eof_hit = NULL, *exit_ev = NULL;
    int n, i, saw_rule = 0;

    hb_watch_cfg_defaults(&c);
    c.min_duration_ms = 0;
    c.confirm_quiet_ms = 50;
    s = hb_session_new_local(&o, 100);
    CHECK(s != NULL);
    hb_session_set_watch(s, &c);
    hb_session_write(s, "x\n", 2);   /* 用户输入 → armed */

    n = drain_events(s, evs, 64, 4000);
    for (i = 0; i < n; i++) {
        if (evs[i].type == HB_SESS_EV_WATCH && !watch1)
            watch1 = &evs[i];
        if (evs[i].type == HB_SESS_EV_EXIT)
            exit_ev = &evs[i];
    }
    /* rule hit（aider）应在 EOF hit 前出现且是第一个 WATCH */
    CHECK(watch1 != NULL);
    if (watch1) {
        saw_rule = watch1->watch &&
                   watch1->watch->signal == HB_WATCH_SIG_RULES;
        CHECK(saw_rule);
        if (watch1->watch && watch1->watch->rule)
            CHECK_EQ_STR(watch1->watch->rule, "aider");
    }
    /* 队列里最后一个 WATCH 必须是 EOF（exit 3 → ok=false），且在 EXIT 前 */
    for (i = 0; i < n; i++)
        if (evs[i].type == HB_SESS_EV_WATCH &&
            evs[i].watch && evs[i].watch->signal == HB_WATCH_SIG_EOF)
            eof_hit = &evs[i];
    CHECK(eof_hit != NULL);
    if (eof_hit) {
        CHECK(eof_hit->watch->exit_code == 3);
        CHECK(!eof_hit->watch->ok);
        CHECK(exit_ev != NULL && eof_hit < exit_ev);
    }
    for (i = 0; i < n; i++)
        hb_sess_event_clear(&evs[i]);
    hb_session_free(s);
}

/* set_watch(NULL) 中途关闭：之后不再有 WATCH 事件 */
static void test_watch_off(void)
{
    hb_pty_opts o = { .shell = "/bin/sh", .command = "cat",
                      .rows = 10, .cols = 60 };
    hb_session *s;
    hb_watch_cfg c;
    hb_sess_event ev;
    int i, saw = 0;

    hb_watch_cfg_defaults(&c);
    c.min_duration_ms = 0;
    c.confirm_quiet_ms = 50;
    s = hb_session_new_local(&o, 100);
    CHECK(s != NULL);
    hb_session_set_watch(s, &c);
    hb_session_write(s, "Tokens: 2k sent, 1k received.\n", 30);
    usleep(600000);
    while (hb_session_next_event(s, &ev)) {   /* 先排干第一只 hit */
        if (ev.type == HB_SESS_EV_WATCH)
            saw = 1;
        hb_sess_event_clear(&ev);
    }
    CHECK(saw);                               /* 开着确实打得出 */

    hb_session_set_watch(s, NULL);            /* 关掉 */
    hb_session_write(s, "Tokens: 3k sent, 1k received.\n", 30);
    hb_session_close(s);
    saw = 0;
    for (i = 0; i < 150; i++) {               /* ~3s 内不应再有 WATCH */
        while (hb_session_next_event(s, &ev)) {
            if (ev.type == HB_SESS_EV_WATCH &&
                ev.watch && ev.watch->signal == HB_WATCH_SIG_RULES)
                saw = 1;
            hb_sess_event_clear(&ev);
        }
        if (!hb_session_alive(s)) {
            /* 排干残余再判 */
            while (hb_session_next_event(s, &ev)) {
                if (ev.type == HB_SESS_EV_WATCH &&
                    ev.watch && ev.watch->signal == HB_WATCH_SIG_RULES)
                    saw = 1;
                hb_sess_event_clear(&ev);
            }
            break;
        }
        usleep(20000);
    }
    CHECK(!saw);
    hb_session_free(s);
}

/* A TUI (including Codex's away-only notifications) waits for DECSET 1004
 * focus-out before emitting OSC 9. Exercise the real PTY, VT response queue
 * and watch event, without depending on a model service or user config. */
static void test_tui_input_request(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
        .command = "stty raw -echo; sleep 0.1; "
            "printf '\\033[?1049h\\033[4;1HWould you like to run the following command?"
            "\\033[5;1H$ make\\033[6;1H1. Yes, proceed"
            "\\033[7;1HPress enter to confirm or esc to cancel'; "
            "dd bs=1 count=1 >/dev/null 2>&1; "
            "printf '\\033[8;1H• Working (1s • esc to interrupt)'; "
            "sleep 0.1; printf '\\033]9;Agent turn complete\\007'; sleep 2",
        .rows = 12, .cols = 80 };
    hb_watch_cfg cfg;
    hb_sess_event ev;
    hb_session *s = hb_session_new_local(&o, 100);
    CHECK(s != NULL);
    if (!s) return;
    hb_watch_cfg_defaults(&cfg);
    cfg.signals = HB_WATCH_SIG_INPUT | HB_WATCH_SIG_TERMNOTIFY;
    hb_session_set_watch(s, &cfg);
    memset(&ev, 0, sizeof ev);
    CHECK(wait_for(s, HB_SESS_EV_WATCH, &ev, NULL, 3000));
    CHECK(hb_session_alive(s)); /* A request is visible while the process is blocked. */
    CHECK(ev.watch != NULL);
    if (ev.watch) {
        CHECK(ev.watch->signal == HB_WATCH_SIG_INPUT);
        CHECK(!ev.watch->ok && ev.watch->exit_code == -1);
        CHECK_EQ_STR(ev.watch->rule, "Codex approval");
    }
    hb_sess_event_clear(&ev);
    hb_session_write(s, "y", 1);
    CHECK(wait_for(s, HB_SESS_EV_WATCH, &ev, NULL, 2000));
    CHECK(ev.watch != NULL);
    if (ev.watch) {
        CHECK(ev.watch->signal == HB_WATCH_SIG_TERMNOTIFY);
        CHECK_EQ_STR(ev.watch->line, "Agent turn complete");
    }
    hb_sess_event_clear(&ev);
    hb_session_free(s);
}

static void test_tui_focus_notification(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
        .command = "stty raw -echo; printf '\\033[?1049h\\033[?1004hREADY'; "
                   "reply=$(dd bs=1 count=3 2>/dev/null); "
                   "if [ \"$reply\" = \"$(printf '\\033[O')\" ]; then "
                   "printf '\\033]9;Codex turn complete\\007'; fi; sleep 2",
        .rows = 10, .cols = 60 };
    hb_watch_cfg cfg;
    hb_sess_event ev;
    hb_session *s = hb_session_new_local(&o, 100);
    CHECK(s != NULL);
    if (!s) return;
    hb_watch_cfg_defaults(&cfg);
    cfg.signals = HB_WATCH_SIG_TERMNOTIFY;
    hb_session_set_watch(s, &cfg);
    for (int i = 0; i < 150 && !screen_has(s, "READY"); i++) usleep(20000);
    CHECK(screen_has(s, "READY"));
    hb_vt_focus(hb_session_vt(s), false);
    memset(&ev, 0, sizeof ev);
    CHECK(wait_for(s, HB_SESS_EV_WATCH, &ev, NULL, 2000));
    CHECK(ev.watch != NULL);
    if (ev.watch) {
        CHECK(ev.watch->signal == HB_WATCH_SIG_TERMNOTIFY);
        CHECK_EQ_STR(ev.watch->rule, "OSC 9");
        CHECK_EQ_STR(ev.watch->line, "Codex turn complete");
        CHECK_EQ_INT(ev.watch->duration_ms, -1); /* Focus is not task input. */
    }
    hb_sess_event_clear(&ev);
    hb_session_close(s);
    hb_session_free(s);
}

/* An atomic pipe write deterministically reaches the same session read batch.
 * Wait for OUTPUT between writes to exercise every possible transport split,
 * including inside OSC, ST and SGR, without shell scheduling guesses. */
typedef struct {
    int pipe[2];
    int taps;
    size_t bytes;
} ordered_output;

static int ordered_fd(void *ctx) { return ((ordered_output *)ctx)->pipe[0]; }
static ssize_t ordered_read(void *ctx, char *buf, size_t len)
{ return read(ordered_fd(ctx), buf, len); }
static ssize_t ordered_write(void *ctx, const char *buf, size_t len)
{ (void)ctx; (void)buf; return (ssize_t)len; }
static void ordered_tap(hb_session *s, const char *buf, size_t len, void *ctx)
{
    ordered_output *o = ctx;
    (void)s; (void)buf;
    o->taps++;
    o->bytes += len;
}

typedef struct {
    int commands, watches, marks, notifications, bells;
} ordered_events;

static void ordered_collect(hb_sess_event *ev, ordered_events *got)
{
    static const char *commands[] = { "printf 'one\\two'", "echo caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80 e\xcc\x81" };
    static const char marks[] = "ABCDABCDAB";
    if (ev->type == HB_SESS_EV_COMMAND) {
        CHECK(got->commands < 2);
        if (got->commands < 2) CHECK_EQ_STR(ev->text, commands[got->commands]);
        got->commands++;
    } else if (ev->type == HB_SESS_EV_OSC133) {
        CHECK(got->marks < (int)strlen(marks));
        if (got->marks < (int)strlen(marks)) CHECK(ev->mark == marks[got->marks]);
        unsigned long long pushed = 0;
        int row = -1, col = -1;
        CHECK(ev->text && sscanf(ev->text, "%llu:%d:%d", &pushed, &row, &col) == 3);
        CHECK(row >= 0 && col >= 0);
        got->marks++;
    } else if (ev->type == HB_SESS_EV_WATCH) {
        CHECK(ev->watch != NULL);
        if (ev->watch) {
            if (got->watches < 2) {
                CHECK(ev->watch->signal == HB_WATCH_SIG_OSC133);
                CHECK_EQ_STR(ev->watch->command, commands[got->watches]);
                CHECK_EQ_INT(ev->watch->exit_code, got->watches ? 7 : 0);
                CHECK(ev->watch->ok == (got->watches == 0));
            } else if (got->watches == 2) {
                CHECK(ev->watch->signal == HB_WATCH_SIG_TERMNOTIFY);
                CHECK_EQ_STR(ev->watch->title, "title");
                CHECK_EQ_STR(ev->watch->line, "body");
            } else CHECK(false);
        }
        got->watches++;
    } else if (ev->type == HB_SESS_EV_NOTIFY) {
        CHECK_EQ_STR(ev->text, "title");
        CHECK_EQ_STR(ev->text2, "body");
        got->notifications++;
    } else if (ev->type == HB_SESS_EV_BELL) got->bells++;
}

static bool ordered_wait(hb_session *s, hb_sess_ev_type type, ordered_events *got)
{
    int64_t end = hb_now_ms() + 3000;
    while (hb_now_ms() < end) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            bool found = ev.type == type;
            ordered_collect(&ev, got);
            hb_sess_event_clear(&ev);
            if (found) return true;
        }
        struct pollfd p = { .fd = hb_session_event_fd(s), .events = POLLIN };
        poll(&p, 1, 20);
    }
    return false;
}

static void test_watch_chunk_order(void)
{
    static const char bytes[] =
        "\033]133;A\a$ \033]133;B\a\033[32mprintf 'one\\two'\033[0m\r\n"
        "\033]133;C\adone\r\n\033]133;D;0\a"
        "\033]133;A\033\\$ \033]133;B\033\\echo caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80 e\xcc\x81\r\n"
        "\033]133;C\033\\error\r\n\033]133;D;7\033\\"
        "\033]777;notify;title;body\033\\\a\033]133;A\a$ \033]133;B\a";
    size_t len = sizeof bytes - 1, split;
    /* split==0: one batch; 1..len-1: all two-way splits; len: bytewise. */
    for (split = 0; split <= len; split++) {
        ordered_output out = {0};
        ordered_events got = {0};
        hb_watch_cfg cfg;
        hb_session_transport tr = { .ctx = &out, .fd = ordered_fd,
            .read = ordered_read, .write = ordered_write };
        int result = pipe(out.pipe);
        CHECK_EQ_INT(result, 0);
        if (result) return;
        CHECK_EQ_INT(fcntl(out.pipe[0], F_SETFL, O_NONBLOCK), 0);
        hb_session *s = hb_session_new_transport(&tr, 24, 80, 100, NULL);
        CHECK(s != NULL);
        if (!s) { close(out.pipe[0]); close(out.pipe[1]); return; }
        hb_watch_cfg_defaults(&cfg);
        cfg.signals = HB_WATCH_SIG_OSC133 | HB_WATCH_SIG_TERMNOTIFY;
        cfg.presets = false;
        cfg.min_duration_ms = 0;
        hb_session_set_watch(s, &cfg);
        hb_session_set_history(s, true);
        hb_session_set_tap(s, ordered_tap, &out);
        size_t off = 0;
        int packets = 0;
        while (off < len) {
            size_t n = split == len ? 1 : off == 0 && split ? split : len - off;
            CHECK_EQ_INT(write(out.pipe[1], bytes + off, n), n);
            CHECK(ordered_wait(s, HB_SESS_EV_OUTPUT, &got));
            off += n;
            packets++;
        }
        close(out.pipe[1]);
        CHECK(ordered_wait(s, HB_SESS_EV_EXIT, &got));
        hb_session_free(s);  /* joins before inspecting the tap's counters */
        close(out.pipe[0]);
        CHECK_EQ_INT(out.taps, packets);
        CHECK_EQ_INT(out.bytes, len);
        CHECK_EQ_INT(got.commands, 2);
        CHECK_EQ_INT(got.watches, 3); /* OSC body absorbs its companion BEL. */
        CHECK_EQ_INT(got.marks, 10);
        CHECK_EQ_INT(got.notifications, 1);
        CHECK_EQ_INT(got.bells, 1);
    }
}

static void test_watch_same_batch_rules(void)
{
    static const char bytes[] = "\033]133;B\aecho task\r\n\033]133;C\a"
        "Tokens: 1k sent, 1k received.\r\n";
    ordered_output out = {0};
    hb_session_transport tr = { .ctx = &out, .fd = ordered_fd,
        .read = ordered_read, .write = ordered_write };
    hb_watch_cfg cfg;
    hb_sess_event evs[32];
    int hits = 0;
    int result = pipe(out.pipe);
    CHECK_EQ_INT(result, 0);
    if (result) return;
    CHECK_EQ_INT(fcntl(out.pipe[0], F_SETFL, O_NONBLOCK), 0);
    hb_session *s = hb_session_new_transport(&tr, 24, 80, 100, NULL);
    CHECK(s != NULL);
    if (!s) { close(out.pipe[0]); close(out.pipe[1]); return; }
    hb_watch_cfg_defaults(&cfg);
    cfg.signals = HB_WATCH_SIG_RULES;
    cfg.min_duration_ms = 0;
    cfg.confirm_quiet_ms = 0;
    hb_session_set_watch(s, &cfg);
    CHECK_EQ_INT(write(out.pipe[1], bytes, sizeof bytes - 1), sizeof bytes - 1);
    close(out.pipe[1]);
    int n = drain_events(s, evs, 32, 3000);
    for (int i = 0; i < n; i++) {
        if (evs[i].type == HB_SESS_EV_WATCH && evs[i].watch) {
            CHECK(evs[i].watch->signal == HB_WATCH_SIG_RULES);
            CHECK_EQ_STR(evs[i].watch->rule, "aider");
            hits++;
        }
        hb_sess_event_clear(&evs[i]);
    }
    CHECK_EQ_INT(hits, 1);
    hb_session_free(s);
    close(out.pipe[0]);
}

/* ------------------------------ Shell History（FR-08） ------------------------------ */

/* 逐字符走 hb_session_unichar + ENTER（同终端真实输入路径） */
static void hist_type(hb_session *s, const char *str)
{
    const char *p;
    for (p = str; *p; p++)
        /* GTK 对需 Shift 的字符（大写、"、:、| …）带 Shift 修饰位，照样模拟 */
        hb_session_unichar(s, (uint32_t)(unsigned char)*p,
                           (isupper((unsigned char)*p) ||
                            strchr("~!@#$%^&*()_+{}|:\"<>?", *p))
                               ? HB_MOD_SHIFT : 0);
}

static void hist_enter(hb_session *s)
{
    hb_session_key(s, HB_KEY_ENTER, 0);
}

static void hist_type_cmd(hb_session *s, const char *cmd)
{
    hist_type(s, cmd);
    usleep(200000);                    /* 等回显回环（真实键入必有此延迟） */
    hist_enter(s);
}

static void hist_stash(hb_session *s, char cmds[][256], int *n, int max)
{
    hb_sess_event ev;
    while (hb_session_next_event(s, &ev)) {
        if (ev.type == HB_SESS_EV_COMMAND && *n < max) {
            const char *t = ev.text ? ev.text : "";
            strncpy(cmds[*n], t, 255);
            cmds[*n][255] = 0;
            (*n)++;
        }
        hb_sess_event_clear(&ev);
    }
}

/* 等到下一个 OSC133 'B'（提示符画完），最长 timeout_ms；
 * 期间到达的 COMMAND 事件一并收集进 cmds，不丢弃。 */
static int wait_osc_b(hb_session *s, char cmds[][256], int *n, int max,
                      int timeout_ms)
{
    int waited = 0;
    while (waited < timeout_ms) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            int is_b = ev.type == HB_SESS_EV_OSC133 && ev.mark == 'B';
            if (ev.type == HB_SESS_EV_COMMAND && *n < max) {
                const char *t = ev.text ? ev.text : "";
                strncpy(cmds[*n], t, 255);
                cmds[*n][255] = 0;
                (*n)++;
            }
            hb_sess_event_clear(&ev);
            if (is_b)
                return 1;
        }
        usleep(20000);
        waited += 20;
    }
    return 0;
}

/* 收集 timeout_ms 内全部 COMMAND 文本（其余事件丢弃）。
 * *n 为起始下标（之前 wait_osc_b 可能已收集过）。 */
static int hist_collect(hb_session *s, char cmds[][256], int *n, int max,
                        int timeout_ms)
{
    int waited = 0;
    while (waited < timeout_ms) {
        hist_stash(s, cmds, n, max);
        usleep(20000);
        waited += 20;
    }
    return *n;
}

static int hist_has(char cmds[][256], int n, const char *want)
{
    int i;
    for (i = 0; i < n; i++)
        if (strcmp(cmds[i], want) == 0)
            return 1;
    return 0;
}

static int wait_prompt(hb_session *s, int timeout_ms)
{
    int waited = 0;
    hb_sess_event ev;
    while (waited < timeout_ms && !screen_has(s, "$")) {
        while (hb_session_next_event(s, &ev))
            hb_sess_event_clear(&ev);
        usleep(100000);
        waited += 100;
    }
    while (hb_session_next_event(s, &ev))
        hb_sess_event_clear(&ev);
    return 1;
}

static hb_session *spawn_bash(void)
{
    hb_pty_opts o = { .shell = "/bin/sh",
                      .command = "exec bash --norc -i",
                      .rows = 24, .cols = 80 };
    return hb_session_new_local(&o, 200);
}

/* 回退启发式：普通命令采集；read -s 密码不采；[sudo] password 提示不采；
 * 前导空格（ignorespace）不采。 */
static void test_history_heuristic(void)
{
    hb_session *s;
    char cmds[16][256];
    int n;

    s = spawn_bash();
    CHECK(s != NULL);
    if (!s)
        return;
    hb_session_set_history(s, true);
    wait_prompt(s, 4000);

    hist_type_cmd(s, "echo hist-a");
    usleep(500000);

    /* read -s：秘密无回显 → 不采（read 命令本身是会采集的） */
    hist_type_cmd(s, "read -s -p \"Password: \" x");
    usleep(600000);
    hist_type(s, "s3cret-hist");
    usleep(300000);                    /* 若会回显此刻必已到达 */
    hist_enter(s);
    usleep(600000);

    /* read -p（有回显）但提示是密码样式 → 不采 */
    hist_type_cmd(s, "read -p \"[sudo] password for x: \" y");
    usleep(600000);
    hist_type(s, "sudo-secret-99");
    usleep(300000);
    hist_enter(s);
    usleep(600000);

    hist_type_cmd(s, " echo spaced-out");    /* 前导空格 → 不采 */
    usleep(500000);
    hist_type_cmd(s, "echo hist-b");
    usleep(800000);

    n = 0;
    hist_collect(s, cmds, &n, 16, 1500);
    CHECK(hist_has(cmds, n, "echo hist-a"));
    CHECK(hist_has(cmds, n, "read -s -p \"Password: \" x"));
    CHECK(hist_has(cmds, n, "read -p \"[sudo] password for x: \" y"));
    CHECK(hist_has(cmds, n, "echo hist-b"));
    CHECK(!hist_has(cmds, n, "s3cret-hist"));
    CHECK(!hist_has(cmds, n, "sudo-secret-99"));
    CHECK(!hist_has(cmds, n, " echo spaced-out"));
    CHECK(!hist_has(cmds, n, "echo spaced-out"));   /* trim 后也不应出现 */
    hb_session_close(s);
    hb_session_free(s);
}

/* OSC 133：集成脚本下命令取自 B..C 回显；C 之后的输入（如 read 的应答）
 * 绝不入史。 */
static void test_history_osc133(void)
{
    char tmp[] = "/tmp/hb-si-XXXXXX";
    hb_session *s;
    char cmds[16][256];
    int n = 0, fd;
    const char *script = hb_shell_integration_script("bash");
    char src[700];

    if (!script) {
        fprintf(stderr, "  bash integration script missing, skipped\n");
        return;
    }
    /* 脚本的 133;C 标记靠 PS0（bash ≥4.4）；macOS 自带 bash 3.2 → 跳过 */
    if (system("bash -c 'exit $((BASH_VERSINFO[0] > 4 || "
               "(BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4)"
               " ? 0 : 1))' </dev/null >/dev/null 2>&1") != 0) {
        fprintf(stderr, "  bash <4.4 (no PS0), osc133 history skipped\n");
        return;
    }
    fd = mkstemp(tmp);
    CHECK(fd >= 0);
    if (fd < 0)
        return;
    if (write(fd, script, strlen(script)) < 0) perror("write");
    close(fd);

    s = spawn_bash();
    CHECK(s != NULL);
    if (!s) { unlink(tmp); return; }
    hb_session_set_history(s, true);
    wait_prompt(s, 4000);

    snprintf(src, sizeof src, "source %s\n", tmp);
    hb_session_write(s, src, strlen(src));
    CHECK(wait_osc_b(s, cmds, &n, 16, 4000));  /* source 完成 + 带 B 的提示符 */

    hist_type_cmd(s, "echo osc-abc");
    CHECK(wait_osc_b(s, cmds, &n, 16, 4000));

    /* read 的应答在 C 之后输入 → 不采集 */
    hist_type_cmd(s, "read -p \"answer: \" v");
    usleep(600000);
    hist_type(s, "post-c-secret");
    usleep(300000);
    hist_enter(s);
    CHECK(wait_osc_b(s, cmds, &n, 16, 4000));

    hist_type_cmd(s, "echo osc-tail");
    usleep(800000);

    hist_collect(s, cmds, &n, 16, 1500);
    CHECK(hist_has(cmds, n, "echo osc-abc"));
    CHECK(hist_has(cmds, n, "read -p \"answer: \" v"));
    CHECK(hist_has(cmds, n, "echo osc-tail"));
    CHECK(!hist_has(cmds, n, "post-c-secret"));
    hb_session_close(s);
    hb_session_free(s);
    unlink(tmp);
}

/* Input safety is independent of history/watch settings. Real PTYs exercise
 * foreground job and hidden input; OSC also invalidates same-state snapshots. */
static bool wait_input(hb_session *s, hb_input_state state)
{
    for (int i = 0; i < 200; ++i) {
        if (hb_session_input_state(s).state == state) return true;
        usleep(20000);
    }
    return false;
}

static void test_input_context(void)
{
    hb_pty_opts opts = { .shell = "/bin/bash", .rows = 24, .cols = 80 };
    hb_session *s = hb_session_new_local(&opts, 100);
    CHECK(s != NULL);
    if (!s) return;
    wait_prompt(s, 4000);
    CHECK(hb_session_input_state(s).state == HB_INPUT_UNKNOWN);
    hb_vt *vt = hb_session_vt(s);
    const char *empty_prompt="\r\033[2Kfixture$ ";
    hb_vt_feed(vt,empty_prompt,strlen(empty_prompt));
    char *empty=hb_session_input_prefix(s);
    CHECK(empty && !strcmp(empty,""));free(empty);
    CHECK(hb_session_input_empty(s));
    const char *edit = "echo keep\033[9D";
    hb_vt_feed(vt,edit,strlen(edit));
    CHECK(!hb_session_input_empty(s));
    hb_vt_feed(vt,empty_prompt,strlen(empty_prompt));
    const char *margin = "\033[78G$ x";
    hb_vt_feed(vt,margin,strlen(margin));
    CHECK(!hb_session_input_empty(s));
    const char *bare_marker="\r\033[2Kfixture$";
    hb_vt_feed(vt,bare_marker,strlen(bare_marker));
    CHECK(hb_session_input_prefix(s)==NULL);
    const char *secret_prompt="\r\033[2KPassword: ";
    hb_vt_feed(vt,secret_prompt,strlen(secret_prompt));
    CHECK(hb_session_input_prefix(s)==NULL);
    hb_vt_feed(vt,empty_prompt,strlen(empty_prompt));
    const char *idle = "\033]133;A\007\033]133;B\007";
    const char *busy = "\033]133;C\007";
    hb_vt_feed(vt, idle, strlen(idle));
    hb_input_snapshot first = hb_session_input_state(s);
    CHECK(first.state == HB_INPUT_IDLE);
    CHECK(hb_session_input_empty(s));
    CHECK(hb_session_input_state(s).revision == first.revision);
    hb_vt_feed(vt,"git st",6);
    char *prefix=hb_session_input_prefix(s);
    CHECK(prefix && !strcmp(prefix,"git st"));free(prefix);

    hb_vt_feed(vt, busy, strlen(busy));
    CHECK(hb_session_input_state(s).state == HB_INPUT_BUSY);
    CHECK(hb_session_input_prefix(s) == NULL);
    hb_vt_feed(vt, idle, strlen(idle));
    CHECK(hb_session_input_state(s).state == HB_INPUT_IDLE);
    CHECK(hb_session_input_state(s).revision > first.revision);
    uint64_t before_write = hb_session_input_generation(s);
    hb_session_write(s, "sleep 1\n", 8);
    CHECK(hb_session_input_generation(s) > before_write);
    CHECK(!hb_session_queue_notice(s, before_write, "stale", 5));
    CHECK(wait_input(s, HB_INPUT_BUSY));
    CHECK(wait_input(s, HB_INPUT_IDLE));
    const char *secret = "read -s -p 'Password: ' value\n";
    hb_session_write(s, secret, strlen(secret));
    CHECK(wait_input(s, HB_INPUT_SENSITIVE));
    hb_session_process_info reader = {0};
    CHECK(hb_session_foreground_process(s, &reader));
    CHECK(!hb_session_raw_editor(s, reader.pid));
    CHECK(hb_session_input_prefix(s) == NULL);
    hb_session_write(s, "secret-value\n", 13);
    CHECK(wait_input(s, HB_INPUT_IDLE));
    hb_session_close(s);
    CHECK(hb_session_input_state(s).state == HB_INPUT_ENDED);
    CHECK(!hb_session_queue_notice(s, hb_session_input_generation(s), "closed", 6));
    hb_session_free(s);

    opts.shell = "/bin/cat";
    s = hb_session_new_local(&opts, 100);
    CHECK(s != NULL);
    if (!s) return;
    CHECK(wait_input(s, HB_INPUT_BUSY));
    hb_session_close(s);
    hb_session_free(s);
}

static void test_foreground_process(void)
{
    hb_session_process_info info={0};CHECK(!hb_session_foreground_process(NULL,&info));CHECK_EQ_INT(info.pid,0);
    hb_pty_opts options={.shell="/bin/sh",.command="exec /bin/cat",.rows=24,.cols=80};
    hb_session *session=hb_session_new_local(&options,100);CHECK(session!=NULL);if(!session)return;
    int64_t deadline=hb_now_ms()+3000;bool found=false;
    while(hb_now_ms()<deadline){
        if(hb_session_foreground_process(session,&info)&&!strcmp(info.name,"cat")){found=true;break;}
        struct pollfd fd={.fd=hb_session_event_fd(session),.events=POLLIN};poll(&fd,1,10);
        hb_sess_event event;while(hb_session_next_event(session,&event))hb_sess_event_clear(&event);
    }
    CHECK(found);CHECK(info.pid>0);CHECK(info.birth>0);CHECK(!info.is_shell);
    hb_session_process_info again={0};CHECK(hb_session_foreground_process(session,&again));
    CHECK_EQ_INT(again.pid,info.pid);CHECK(again.birth==info.birth);CHECK_EQ_STR(again.name,"cat");
    // Terminal titles/output are not process provenance.
    hb_vt_feed(hb_session_vt(session),"\033]0;codex\007claude ready",22);
    CHECK(hb_session_foreground_process(session,&again));CHECK_EQ_STR(again.name,"cat");
    hb_session_close(session);CHECK(!hb_session_foreground_process(session,&again));CHECK_EQ_INT(again.pid,0);
    hb_session_free(session);
}

static void test_foreground_process_group(void)
{
    hb_session_process_info values[64];size_t count=99;
    CHECK(!hb_session_foreground_processes(NULL,values,64,&count));CHECK_EQ_INT(count,0);
    const char *args[]={"/bin/sh","-c","/bin/sleep 30 & /bin/sleep 30 & wait",NULL};
    hb_pty_opts options={.argv=args,.rows=24,.cols=80};
    hb_session *session=hb_session_new_local(&options,100);CHECK(session!=NULL);if(!session)return;
    bool found=false;int64_t deadline=hb_now_ms()+3000;
    while(hb_now_ms()<deadline){
        if(hb_session_foreground_processes(session,values,64,&count)&&count==3){
            int sleeping=0;for(size_t i=0;i<count;i++)if(!strcmp(values[i].name,"sleep"))sleeping++;
            if(sleeping==2){found=true;break;}
        }
        usleep(10000);
    }
    CHECK(found);CHECK_EQ_INT(count,3);
    if(found){
        CHECK(values[0].is_shell);int sleeping=0;
        for(size_t i=0;i<count;i++){CHECK(values[i].pid>0);CHECK(values[i].birth>0);CHECK(getpgid((pid_t)values[i].pid)==(pid_t)values[0].pid);if(!strcmp(values[i].name,"sleep"))sleeping++;}
        CHECK_EQ_INT(sleeping,2);
    }
    /* A truncated snapshot cannot be mistaken for one unambiguous Agent. */
    CHECK(!hb_session_foreground_processes(session,values,1,&count));CHECK_EQ_INT(count,0);
    CHECK(!hb_session_foreground_processes(session,values,65,&count));CHECK_EQ_INT(count,0);
    hb_session_close(session);CHECK(!hb_session_foreground_processes(session,values,64,&count));CHECK_EQ_INT(count,0);
    hb_session_free(session);
}

int main(void)
{
    test_local_exit();
    test_local_interactive();
    test_vt_reuse();
    test_vt_reuse_resets_modes();
    test_watch_session();
    test_watch_off();
    test_tui_focus_notification();
    test_tui_input_request();
    test_watch_chunk_order();
    test_watch_same_batch_rules();
    test_history_heuristic();
    test_history_osc133();
    test_input_context();
    test_foreground_process();
    test_foreground_process_group();
    fprintf(stderr, "test_session: %d checks, %d failures\n",
            hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
