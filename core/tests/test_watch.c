/* test_watch — FR-13：watch_scenarios.txt 场景回放 + 引擎单元 +
 * 规则测试器 + shell 集成脚本校验。
 * watch_scenarios.txt 位于源码树（构建时经 -DWATCH_SCEN_FILE 注入路径）。 */

#include "harbor/harbor_core.h"
#include "test.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef WATCH_SCEN_FILE
#define WATCH_SCEN_FILE "data/watch_scenarios.txt"
#endif

static char *dupstrn(const char *s, size_t n)
{
    char *p = malloc(n + 1);
    memcpy(p, s, n);
    p[n] = 0;
    return p;
}

/* ---------------------------------------------------------- unescape */

static void unescape(const char *s, char *out)
{
    char *o = out;
    while (*s) {
        if (*s != '\\') { *o++ = *s++; continue; }
        s++;
        switch (*s) {
        case 'e':  *o++ = 0x1b; s++; break;
        case 'a':  *o++ = 0x07; s++; break;
        case 'r':  *o++ = '\r'; s++; break;
        case 'n':  *o++ = '\n'; s++; break;
        case 't':  *o++ = '\t'; s++; break;
        case '\\': *o++ = '\\'; s++; break;
        case 'x': {
            int v = 0, k;
            s++;
            for (k = 0; k < 2 && *s; k++) {
                char c = *s;
                int d = (c >= '0' && c <= '9') ? c - '0'
                      : (c >= 'a' && c <= 'f') ? c - 'a' + 10
                      : (c >= 'A' && c <= 'F') ? c - 'A' + 10 : -1;
                if (d < 0) break;
                v = v * 16 + d;
                s++;
            }
            *o++ = (char)v;
            break;
        }
        default: *o++ = *s ? *s++ : 0; break;
        }
    }
    *o = 0;
}

/* ---------------------------------------------------------- scenario model */

enum { EV_OUT, EV_IN, EV_133, EV_BELL, EV_OSC9, EV_OSC777, EV_EOF };

typedef struct {
    int64_t t;
    int     type;
    int     code;          /* 133 code / eof code */
    char    mark;
    char   *s1, *s2;       /* out bytes / osc9 body / osc777 title|body */
} wev;

typedef struct {
    char    name[64];
    int     expect;        /* 0 none, 1 ok, 2 err */
    char    signal[16];
    char    neg[16];
    wev    *evs;
    size_t  nev, cev;
    int64_t end_ms;
} wscen;

static void scen_ev(wscen *s, const wev *e)
{
    if (s->nev == s->cev) {
        s->cev = s->cev ? s->cev * 2 : 16;
        s->evs = realloc(s->evs, s->cev * sizeof *s->evs);
    }
    s->evs[s->nev++] = *e;
}

static void scen_free(wscen *s, size_t n)
{
    size_t i, j;
    for (i = 0; i < n; i++) {
        for (j = 0; j < s[i].nev; j++) {
            free(s[i].evs[j].s1);
            free(s[i].evs[j].s2);
        }
        free(s[i].evs);
    }
    free(s);
}

static int64_t parse_ms(const char *s, const char **end)
{
    char *e;
    long v = strtol(s, &e, 10);
    *end = e;
    return v;
}

static wscen *parse_scenarios(const char *path, size_t *out_n)
{
    FILE *f = fopen(path, "r");
    wscen *list = NULL, *cur = NULL;
    size_t n = 0, cap = 0;
    char  buf[8192];

    if (!f) {
        fprintf(stderr, "cannot open %s: %s\n", path, strerror(errno));
        return NULL;
    }
    while (fgets(buf, sizeof buf, f)) {
        char *p = buf;
        while (*p == ' ' || *p == '\t') p++;
        if (!*p || *p == '#' || *p == '\n') continue;
        if (!strncmp(p, "scenario ", 9)) {
            char *q = p + 9, *tok;
            if (n == cap) {
                cap = cap ? cap * 2 : 32;
                list = realloc(list, cap * sizeof *list);
            }
            cur = &list[n++];
            memset(cur, 0, sizeof *cur);
            tok = strtok(q, " \t\n");
            snprintf(cur->name, sizeof cur->name, "%s", tok ? tok : "?");
            tok = strtok(NULL, " \t\n");
            cur->expect = tok && !strcmp(tok, "ok") ? 1
                        : tok && !strcmp(tok, "err") ? 2 : 0;
            while ((tok = strtok(NULL, " \t\n"))) {
                if (!strncmp(tok, "neg:", 4))
                    snprintf(cur->neg, sizeof cur->neg, "%s", tok + 4);
                else
                    snprintf(cur->signal, sizeof cur->signal, "%s", tok);
            }
            continue;
        }
        if (*p != '@' || !cur) continue;
        {
            const char *q = p + 1;
            wev e;
            int64_t a, b, step = 0;
            memset(&e, 0, sizeof e);
            a = parse_ms(q, &q);
            if (*q == '-') {
                b = parse_ms(q + 1, &q);
                if (*q == '/') step = parse_ms(q + 1, &q);
            } else b = a;
            while (*q == ' ') q++;

            if (!strncmp(q, "out ", 4)) {
                char raw[8192], *tmp;
                const char *str = q + 4;
                size_t rl = strlen(str);
                int64_t tt;
                while (rl && (str[rl - 1] == '\n' || str[rl - 1] == '\r')) rl--;
                tmp = dupstrn(str, rl);
                unescape(tmp, raw);
                free(tmp);
                e.type = EV_OUT;
                if (!step) {
                    e.t = a;
                    e.s1 = strdup(raw);
                    scen_ev(cur, &e);
                } else {
                    for (tt = a; tt <= b; tt += step) {
                        e.t = tt;
                        e.s1 = strdup(raw);
                        scen_ev(cur, &e);
                    }
                }
                continue;
            }

            e.t = a;
            if (!strncmp(q, "in", 2))            { e.type = EV_IN;   scen_ev(cur, &e); }
            else if (!strncmp(q, "bell", 4))     { e.type = EV_BELL; scen_ev(cur, &e); }
            else if (!strncmp(q, "eof", 3)) {
                e.type = EV_EOF;
                e.code = (int)strtol(q + 3, NULL, 10);
                scen_ev(cur, &e);
            } else if (!strncmp(q, "end", 3)) {
                cur->end_ms = a;
            } else if (!strncmp(q, "133", 3)) {
                e.type = EV_133;
                e.mark = q[4];
                if (e.mark == 'D')
                    e.code = (int)strtol(q + 5, NULL, 10);
                scen_ev(cur, &e);
            } else if (!strncmp(q, "osc777", 6)) {
                char *rest = (char *)q + 7, *bar;
                e.type = EV_OSC777;
                rest[strcspn(rest, "\n")] = 0;
                bar = strchr(rest, '|');
                if (bar) *bar++ = 0;
                e.s1 = strdup(rest);
                e.s2 = strdup(bar ? bar : "");
                scen_ev(cur, &e);
            } else if (!strncmp(q, "osc9", 4)) {
                char *rest = (char *)q + 5;
                e.type = EV_OSC9;
                rest[strcspn(rest, "\n")] = 0;
                e.s1 = strdup(rest);
                scen_ev(cur, &e);
            }
        }
    }
    fclose(f);
    *out_n = n;
    return list;
}

/* ---------------------------------------------------------- runner */

static hb_watch_sig sig_of(const char *name)
{
    if (!strcmp(name, "eof"))    return HB_WATCH_SIG_EOF;
    if (!strcmp(name, "osc133")) return HB_WATCH_SIG_OSC133;
    if (!strcmp(name, "rule"))   return HB_WATCH_SIG_RULES;
    if (!strcmp(name, "idle"))   return HB_WATCH_SIG_IDLE;
    return HB_WATCH_SIG_TERMNOTIFY;  /* bell|osc9|osc777 */
}

static const char *sig_name(hb_watch_sig s)
{
    switch (s) {
    case HB_WATCH_SIG_EOF:        return "eof";
    case HB_WATCH_SIG_OSC133:     return "osc133";
    case HB_WATCH_SIG_RULES:      return "rule";
    case HB_WATCH_SIG_IDLE:       return "idle";
    case HB_WATCH_SIG_TERMNOTIFY: return "termnotify";
    case HB_WATCH_SIG_INPUT:      return "input";
    }
    return "?";
}

static void apply_ev(hb_watch *w, const wev *e)
{
    switch (e->type) {
    case EV_OUT:    hb_watch_feed(w, e->s1, strlen(e->s1), e->t); break;
    case EV_IN:     hb_watch_input(w, e->t); break;
    case EV_133:    hb_watch_osc133(w, e->mark, e->code, e->t); break;
    case EV_BELL:   hb_watch_bell(w, e->t); break;
    case EV_OSC9:   hb_watch_notify(w, NULL, e->s1, e->t); break;
    case EV_OSC777: hb_watch_notify(w, e->s1, e->s2, e->t); break;
    case EV_EOF:    hb_watch_eof(w, e->code, e->t); break;
    }
}

/* 首 hit（grid 每 100ms 且每个指令后立即 poll）。返回 1 = 有 hit。 */
static int run_scenario(const wscen *s, hb_watch_hit *hit)
{
    hb_watch_cfg c;
    hb_watch *w;
    size_t ei = 0;
    int64_t g = 0;
    int got = 0;

    hb_watch_cfg_defaults(&c);
    w = hb_watch_new(&c);
    memset(hit, 0, sizeof *hit);

    while (!got && ei < s->nev) {
        int64_t et = s->evs[ei].t;
        while (!got && g < et && g <= s->end_ms) {
            got = hb_watch_poll(w, g, hit, NULL);
            g += 100;
        }
        if (got || et > s->end_ms) break;
        apply_ev(w, &s->evs[ei++]);
        got = hb_watch_poll(w, et, hit, NULL);
        g = (et / 100 + 1) * 100;
    }
    while (!got && g <= s->end_ms) {
        got = hb_watch_poll(w, g, hit, NULL);
        g += 100;
    }
    hb_watch_free(w);
    return got;
}

static void test_scenarios(void)
{
    size_t n = 0, i;
    wscen *sc = parse_scenarios(WATCH_SCEN_FILE, &n);
    int pass = 0, pos = 0, pos_pass = 0;
    int vim_n = 0, vim_fp = 0, top_n = 0, top_fp = 0, idle_n = 0, idle_fp = 0;
    double recall;

    CHECK(sc != NULL);
    if (!sc) return;
    CHECK_EQ_INT((int)n, 20);

    printf("%-24s %-12s %-30s %s\n", "scenario", "expect", "got", "result");
    for (i = 0; i < n; i++) {
        wscen *s = &sc[i];
        hb_watch_hit h;
        int got = run_scenario(s, &h);
        int good = 0;
        char gotbuf[160];

        if (!got) snprintf(gotbuf, sizeof gotbuf, "(no hit)");
        else snprintf(gotbuf, sizeof gotbuf, "%s/%s/%s dur=%lld",
                      sig_name(h.signal), h.ok ? "ok" : "err",
                      h.rule ? h.rule : "?", (long long)h.duration_ms);

        if (s->expect == 0)      good = !got;
        else if (s->expect == 1) good = got && h.ok;
        else                     good = got && !h.ok;
        if (good && s->signal[0] && got)
            good = (h.signal == sig_of(s->signal));

        printf("%-24s %-12s %-30s %s\n", s->name,
               s->expect == 0 ? "none" : s->expect == 1 ? "ok" : "err",
               gotbuf, good ? "PASS" : "FAIL");

        if (s->expect) { pos++; if (good) pos_pass++; }
        if (!strcmp(s->neg, "vim"))  { vim_n++;  if (got) vim_fp++; }
        if (!strcmp(s->neg, "top"))  { top_n++;  if (got) top_fp++; }
        if (!strcmp(s->neg, "idle")) { idle_n++; if (got) idle_fp++; }
        if (good) pass++;
        if (got) hb_watch_hit_clear(&h);
    }

    recall = pos ? (double)pos_pass / pos : 0;
    printf("pass %d/%zu  recall %.2f  FP vim %d/%d top %d/%d idle %d/%d\n",
           pass, n, recall, vim_fp, vim_n, top_fp, top_n, idle_fp, idle_n);
    CHECK_EQ_INT(pass, (int)n);
    CHECK(recall >= 0.95);
    CHECK(vim_n == 0 || (double)vim_fp / vim_n <= 0.05);
    CHECK(top_n == 0 || (double)top_fp / top_n <= 0.05);
    CHECK(idle_n == 0 || (double)idle_fp / idle_n <= 0.05);
    scen_free(sc, n);
}

/* ---------------------------------------------------------- unit helpers */

static bool wait_hit(hb_watch *w, int64_t *t, int64_t delta, hb_watch_hit *h)
{
    int64_t until = *t + delta;
    for (; *t <= until; *t += 50)
        if (hb_watch_poll(w, *t, h, NULL)) return true;
    return false;
}

static void feed_line(hb_watch *w, const char *s, int64_t t)
{
    hb_watch_feed(w, s, strlen(s), t);
    hb_watch_feed(w, "\r\n", 2, t);
}

/* ---------------------------------------------------------- unit checks */

static void test_units(void)
{
    hb_watch_cfg c;
    hb_watch *w;
    hb_watch_hit h;
    int64_t t;

    hb_watch_cfg_defaults(&c);

    /* CSI/OSC strip + \r 覆写：可见文本应为 "bbaZZ" */
    {
        hb_watch_rule ur = { "t", "^bbaZZ$", NULL };
        c.rules = &ur; c.nrules = 1;
        w = hb_watch_new(&c);
        c.rules = NULL; c.nrules = 0;
        const char *junk = "aaa\x1b[31mZZ\x1b]8;;http://x\x07\rbb";
        hb_watch_input(w, 0);
        t = 6000;
        hb_watch_feed(w, junk, strlen(junk), t);
        hb_watch_feed(w, "\r\n", 2, t);
        memset(&h, 0, sizeof h);
        CHECK(wait_hit(w, &t, 5000, &h));
        if (h.rule) {
            CHECK_EQ_STR(h.rule, "t");
            CHECK_EQ_STR(h.line, "bbaZZ");
            hb_watch_hit_clear(&h);
        }
        hb_watch_free(w);
    }

    /* alt screen 跨 feed 拆分的序列；alt 上规则抑制，退出后恢复 */
    w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    t = 6000;
    hb_watch_feed(w, "\e[?104", 6, t);
    hb_watch_feed(w, "9h", 2, t + 1);
    feed_line(w, "make: *** [x] Error 2", t + 10);
    memset(&h, 0, sizeof h);
    CHECK(!wait_hit(w, &t, 5000, &h));
    hb_watch_feed(w, "\e[?1049l", 8, t);
    feed_line(w, "make: *** [x] Error 2", t);
    CHECK(wait_hit(w, &t, 5000, &h));
    CHECK(!h.ok && h.signal == HB_WATCH_SIG_RULES);
    hb_watch_hit_clear(&h);
    hb_watch_free(w);

    /* 裸 D（无 C）忽略；短任务（< min_duration）忽略 */
    w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    hb_watch_osc133(w, 'D', 0, 100);
    hb_watch_osc133(w, 'B', -1, 200);
    hb_watch_osc133(w, 'C', -1, 300);
    hb_watch_osc133(w, 'D', 0, 400);
    t = 0; memset(&h, 0, sizeof h);
    CHECK(!wait_hit(w, &t, 9000, &h));
    hb_watch_free(w);

    /* err 先于 ok；一任务一命中；输入才重武装 */
    w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    t = 6000;
    feed_line(w, "===== 2 failed, 126 passed in 34.56s =====", t);
    memset(&h, 0, sizeof h);
    CHECK(wait_hit(w, &t, 5000, &h));
    CHECK(!h.ok && h.signal == HB_WATCH_SIG_RULES);
    CHECK_EQ_STR(h.rule, "pytest");
    hb_watch_hit_clear(&h);
    feed_line(w, "===== 1 failed in 1.0s =====", t);
    CHECK(!wait_hit(w, &t, 6000, &h));            /* 已解除武装 */
    hb_watch_input(w, t);                          /* 重武装 */
    t += 6000;                                     /* 需 ≥ min_duration */
    feed_line(w, "===== 3 failed in 2.0s =====", t);
    CHECK(wait_hit(w, &t, 5000, &h) && !h.ok);
    hb_watch_hit_clear(&h);
    hb_watch_free(w);

    /* 流式输出取消：匹配后 >3 条非匹配换行 */
    w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    t = 6000;
    feed_line(w, "Tokens: 1k sent, 1k received.", t);
    feed_line(w, "more output 1", t + 100);
    feed_line(w, "more output 2", t + 200);
    feed_line(w, "more output 3", t + 300);
    feed_line(w, "more output 4", t + 400);
    memset(&h, 0, sizeof h);
    CHECK(!wait_hit(w, &t, 6000, &h));
    hb_watch_free(w);

    /* BEL：输入后忽略 + 限速 */
    w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    hb_watch_bell(w, 500);
    hb_watch_bell(w, 3000);
    hb_watch_bell(w, 4000);
    t = 0; memset(&h, 0, sizeof h);
    CHECK(wait_hit(w, &t, 3500, &h)); /* standalone BEL's 500 ms pairing window */
    CHECK(h.ok && h.signal == HB_WATCH_SIG_TERMNOTIFY);
    CHECK_EQ_STR(h.rule, "BEL");
    hb_watch_hit_clear(&h);
    CHECK(!wait_hit(w, &t, 6000, &h));
    hb_watch_free(w);

    /* 133 B..C 命令回显捕获：提示符在 B 前已输出，捕获到的应只是命令 */
    w = hb_watch_new(&c);
    hb_watch_osc133(w, 'A', -1, 0);
    hb_watch_feed(w, "u@h:~$ ", 7, 0);
    hb_watch_osc133(w, 'B', -1, 10);
    hb_watch_input(w, 50);
    hb_watch_feed(w, "make -j8\r\n", 10, 60);
    hb_watch_osc133(w, 'C', -1, 100);
    hb_watch_osc133(w, 'D', 0, 7000);
    t = 7000; memset(&h, 0, sizeof h);
    CHECK(wait_hit(w, &t, 1000, &h));
    if (h.rule) {
        CHECK(h.signal == HB_WATCH_SIG_OSC133 && h.ok && h.exit_code == 0);
        CHECK_EQ_STR(h.command, "make -j8");
        hb_watch_hit_clear(&h);
    }
    hb_watch_free(w);

    /* zle repaints a highlighted paste after moving back, sometimes across a wrap. */
    const struct { const char *echo, *expected; } echoes[] = {
        { "\033[7mmake\033[27m\033[A\b\033[27mm\033[27ma\033[27mk\033[27me", "make" },
        { "\033[7mmake -j8\033[27m\033[8Dmake -j8", "make -j8" },
        { "echo \033[7mfoo\033[27m\b\b\bfoo", "echo foo" },
        { "echo foofoo", "echo foofoo" },
        { "make\033[27mmake", "makemake" },
    };
    for (size_t i = 0; i < sizeof echoes / sizeof echoes[0]; i++) {
        w = hb_watch_new(&c);
        hb_watch_osc133(w, 'B', -1, 10);
        hb_watch_input(w, 50);
        for (const char *p = echoes[i].echo; *p; p++)
            hb_watch_feed(w, p, 1, 60);
        hb_watch_feed(w, "\r\r\n", 3, 70);
        hb_watch_osc133(w, 'C', -1, 100);
        hb_watch_osc133(w, 'D', 2, 7000);
        t = 7000; memset(&h, 0, sizeof h);
        CHECK(wait_hit(w, &t, 1000, &h));
        CHECK(h.signal == HB_WATCH_SIG_OSC133 && !h.ok && h.exit_code == 2);
        CHECK_EQ_STR(h.command, echoes[i].expected);
        hb_watch_hit_clear(&h);
        hb_watch_free(w);
    }

    /* 用户规则生效；坏 regex → hb_watch_new NULL */
    {
        hb_watch_rule ur  = { "mine", "^DONE$", NULL };
        hb_watch_rule bad = { "bad", "([", NULL };
        c.rules = &ur; c.nrules = 1;
        w = hb_watch_new(&c);
        c.rules = NULL; c.nrules = 0;
        CHECK(w != NULL);
        hb_watch_input(w, 0);
        t = 6000;
        feed_line(w, "DONE", t);
        memset(&h, 0, sizeof h);
        CHECK(wait_hit(w, &t, 5000, &h) && h.ok);
        CHECK_EQ_STR(h.rule, "mine");
        hb_watch_hit_clear(&h);
        hb_watch_free(w);
        c.rules = &bad; c.nrules = 1;
        CHECK(hb_watch_new(&c) == NULL);
        c.rules = NULL; c.nrules = 0;
    }
}

/* ---------------------------------------------------------- rule tester */

/* Codex rust-v0.163.0 approval_overlay.rs and request_user_input UI labels.
 * These are blocked interaction dialogs, not completed turns. */
static const char *input_approval =
    "Would you like to run the following command?\r\n"
    "$ ninja -C build\r\n"
    "\033[36m› 1. Yes, proceed (y)\033[0m\r\n"
    "  2. No, and tell Codex what to do differently (esc)\r\n"
    "Press enter to confirm or esc to cancel";

static void test_codex_input(void)
{
    static const char *const dialogs[] = {
        "Would you like to run the following command?\n$ ninja -C build\n› 1. Yes, proceed (y)\nPress enter to confirm or esc to cancel\n",
        "Would you like to make the following edits?\n+fixture\n1. Yes, proceed\nPress enter to confirm or esc to cancel\n",
        "Would you like to grant these permissions?\n1. Yes, grant these permissions for this turn\nPress enter to confirm or esc to cancel\n",
        "Do you want to approve network access to \"example.test\"?\n› 1. Yes, just this once\nPress enter to confirm or esc to cancel\n",
        "Would you like to send input to terminal 123?\n› 1. Yes, proceed\nPress enter to confirm or esc to cancel\n",
        "fixture-server needs your approval.\n1. Yes, provide the requested info\nPress enter to confirm or esc to cancel\n",
        "Question 1/1 (1 unanswered)\nWhich path should I use?\n› 1. Recommended\nenter to submit answer • tab to add notes • esc to interrupt\n",
        "Question 2/2\nPlease enter the value\nctrl+enter to submit all • esc to interrupt\n",
        "Question 1/1 (1 unanswered) · auto-resolves in 2m 30s\nWhich path should I use?\nenter to submit answer\n",
    };
    hb_watch_cfg cfg;hb_watch_hit h;int64_t next;
    hb_watch_cfg_defaults(&cfg);
    CHECK(cfg.signals & HB_WATCH_SIG_INPUT);
    for (size_t i = 0; i < sizeof dialogs/sizeof dialogs[0]; i++) {
        for (int alt = 0; alt < 2; alt++) for (int chunked = 0; chunked < 2; chunked++) {
            hb_watch *w = hb_watch_new(&cfg);
            hb_watch_input(w, 0);
            if (alt) hb_watch_feed(w, "\033[?1049h", 8, 10);
            if (chunked) {
                for (size_t j = 0; dialogs[i][j]; j++) hb_watch_feed(w, dialogs[i]+j, 1, 100);
            } else hb_watch_feed(w, dialogs[i], strlen(dialogs[i]), 100);
            memset(&h, 0, sizeof h);
            CHECK(!hb_watch_poll(w, 399, &h, &next));
            CHECK(next == 400); /* independent of the five-second task minimum */
            CHECK(hb_watch_poll(w, 400, &h, NULL));
            CHECK(h.signal == HB_WATCH_SIG_INPUT && !h.ok && h.exit_code == -1);
            CHECK_EQ_STR(h.rule, i < 6 ? "Codex approval" : "Codex question");
            CHECK(h.command == NULL);
            hb_watch_hit_clear(&h);
            hb_watch_input(w, 450); /* arrow/typing while the same dialog remains */
            for (int redraw = 0; redraw < 5; redraw++) {
                hb_watch_feed(w, dialogs[i], strlen(dialogs[i]), 500+redraw*100);
                CHECK(!hb_watch_poll(w, 550+redraw*100, &h, NULL));
            }
            CHECK(!hb_watch_poll(w, 3000, &h, NULL));
            const char *history = "─ Worked for 8s ─────\nPrevious answer\n";
            hb_watch_feed(w, history, strlen(history), 10000);
            hb_watch_feed(w, dialogs[i], strlen(dialogs[i]), 10000);
            CHECK(!hb_watch_poll(w, 12000, &h, NULL)); /* resize repaint includes historical completion */
            hb_watch_free(w);
        }
    }
    /* Partial footer and no input since attachment. */
    hb_watch *w = hb_watch_new(&cfg);
    hb_watch_feed(w, input_approval, strlen(input_approval), 100);
    CHECK(!hb_watch_poll(w, 400, &h, &next));CHECK(next == 700);
    CHECK(hb_watch_poll(w, 700, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_INPUT);
    hb_watch_hit_clear(&h);hb_watch_free(w);
    /* Cursor-addressed repaint uses the same path. */
    w = hb_watch_new(&cfg);
    const char *addressed = "\033[4;1HWould you like to run the following command?"
        "\033[5;1H$ make\033[6;1H› 1. Yes, proceed\033[7;1HPress enter to confirm or esc to cancel";
    hb_watch_feed(w, addressed, strlen(addressed), 100);
    CHECK(!hb_watch_poll(w, 400, &h, &next));CHECK(next == 700);
    hb_watch_feed(w, "\033[?25h", 6, 650); /* idle TUI control repaint is not more work */
    CHECK(hb_watch_poll(w, 700, &h, NULL));
    CHECK(h.signal == HB_WATCH_SIG_INPUT && h.duration_ms == -1);
    hb_watch_hit_clear(&h);hb_watch_free(w);

    static const char *const negatives[] = {
        "Would you like me to continue?\n",
        "Would you like to run the following command?\nJust an explanation\n",
        "Would you like to run the following command?\nPress enter to confirm or esc to cancel\n",
        "1. Yes, proceed\nPress enter to confirm or esc to cancel\n",
        "Question 1/1 (1 unanswered)\nStill streaming the explanation\n",
        "Question 0/1\nenter to submit answer\n",
        "Question 2/1\nenter to submit answer\n",
        "I described Question 1/1 in the guide\nenter to submit answer\n",
        "\033[?1049hvim file\ntop - processes\n› \n",
    };
    for (size_t i = 0; i < sizeof negatives/sizeof negatives[0]; i++) {
        w = hb_watch_new(&cfg);hb_watch_input(w, 0);
        hb_watch_feed(w, negatives[i], strlen(negatives[i]), 6000);
        CHECK(!hb_watch_poll(w, 9000, &h, NULL));hb_watch_free(w);
    }
    /* An old heading cannot lend context to an unrelated later footer. */
    w = hb_watch_new(&cfg);
    const char *heading = "Would you like to run the following command?\n";
    hb_watch_feed(w, heading, strlen(heading), 100);
    for (int i = 0; i < 60; i++) hb_watch_feed(w, "unrelated output\n", 17, 200);
    const char *footer = "1. Yes, proceed\nPress enter to confirm or esc to cancel\n";
    hb_watch_feed(w, footer, strlen(footer), 300);
    CHECK(!hb_watch_poll(w, 1000, &h, NULL));hb_watch_free(w);

    /* Reply before delivery cancels the stale reminder; work/next dialog can
     * notify again, and the eventual task result remains a separate event. */
    w = hb_watch_new(&cfg);hb_watch_input(w, 0);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 100);
    hb_watch_input(w, 200);CHECK(!hb_watch_poll(w, 1000, &h, NULL));
    const char *working = "• Working (1s • esc to interrupt)\n";
    hb_watch_feed(w, working, strlen(working), 1100);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 1200);
    CHECK(hb_watch_poll(w, 1500, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_INPUT);hb_watch_hit_clear(&h);
    hb_watch_input(w, 1600);
    hb_watch_feed(w, working, strlen(working), 1700);
    hb_watch_feed(w, dialogs[6], strlen(dialogs[6]), 1800);
    CHECK(hb_watch_poll(w, 2100, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_INPUT);hb_watch_hit_clear(&h);
    hb_watch_input(w, 2200);
    hb_watch_feed(w, working, strlen(working), 2300);
    const char *completed = "─ Worked for 8s ─────\nFinal answer\n";
    hb_watch_feed(w, completed, strlen(completed), 9000);
    CHECK(hb_watch_poll(w, 11000, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_RULES);hb_watch_hit_clear(&h);
    hb_watch_free(w);

    /* Quoted UI in an already completed AI answer is not a new dialog. */
    w = hb_watch_new(&cfg);hb_watch_input(w, 0);
    hb_watch_feed(w, completed, strlen(completed), 6000);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 6100);
    CHECK(hb_watch_poll(w, 9000, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_RULES);hb_watch_hit_clear(&h);
    CHECK(!hb_watch_poll(w, 10000, &h, NULL));hb_watch_free(w);

    cfg.signals &= ~HB_WATCH_SIG_INPUT;
    w = hb_watch_new(&cfg);hb_watch_input(w, 0);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 6000);
    CHECK(!hb_watch_poll(w, 9000, &h, NULL));hb_watch_free(w);
    hb_watch_cfg_defaults(&cfg);
    for (int order = 0; order < 2; order++) {
        w = hb_watch_new(&cfg);
        if (order == 0) hb_watch_bell(w, 5900);
        hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 6000);
        hb_watch_notify(w, NULL, "Approval needed in fixture", 6100);
        if (order == 1) hb_watch_bell(w, 6200);
        CHECK(hb_watch_poll(w, 7000, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_INPUT);hb_watch_hit_clear(&h);
        CHECK(!hb_watch_poll(w, 8000, &h, NULL));hb_watch_free(w);
    }
    /* Actual native notification payloads from chatwidget/notifications.rs,
     * before or after the UI bytes, including when only INPUT is selected. */
    static const char *const notices[] = {
        "Approval requested: ninja -C build", "Codex wants to edit fixture.txt",
        "Approval requested by fixture-server", "Question: Preferred path",
        "Plan mode prompt: Implement this plan?"
    };
    for (size_t i = 0; i < sizeof notices/sizeof notices[0]; i++) for (int before = 0; before < 2; before++) {
        cfg.signals = HB_WATCH_SIG_INPUT;
        w = hb_watch_new(&cfg);
        const char *dialog = dialogs[i < 3 ? 0 : 6];
        if (before) hb_watch_notify(w, NULL, notices[i], 100);
        hb_watch_feed(w, dialog, strlen(dialog), 200);
        if (!before) hb_watch_notify(w, NULL, notices[i], 300);
        CHECK(hb_watch_poll(w, 1000, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_INPUT);
        CHECK_EQ_STR(h.rule, i < 3 ? "Codex approval" : "Codex question");
        hb_watch_hit_clear(&h);CHECK(!hb_watch_poll(w, 2000, &h, NULL));
        hb_watch_input(w, 2100);
        hb_watch_feed(w, working, strlen(working), 2200);
        hb_watch_feed(w, dialog, strlen(dialog), 2300);
        CHECK(!hb_watch_poll(w, 3000, &h, NULL)); /* native + UI is still the same request */
        hb_watch_free(w);
    }
    hb_watch_cfg_defaults(&cfg);
    w = hb_watch_new(&cfg);
    char long_notice[1024];
    memset(long_notice, 'x', sizeof long_notice);long_notice[sizeof long_notice-1] = 0;
    memcpy(long_notice, "Approval requested: ", 20);
    hb_watch_notify(w, NULL, long_notice, 100);
    CHECK(hb_watch_poll(w, 200, &h, NULL));CHECK(strlen(h.line) <= 200);
    hb_watch_hit_clear(&h);hb_watch_free(w);
    /* Waiting must not leave an already expired idle timer spinning. */
    cfg.signals |= HB_WATCH_SIG_IDLE;cfg.idle_active_ms = 100;cfg.idle_quiet_ms = 100;
    w = hb_watch_new(&cfg);hb_watch_input(w, 0);
    hb_watch_feed(w, "busy\n", 5, 10);hb_watch_feed(w, "busy\n", 5, 200);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 300);
    CHECK(hb_watch_poll(w, 600, &h, &next));CHECK(h.signal == HB_WATCH_SIG_INPUT);CHECK(next == -1);
    hb_watch_hit_clear(&h);CHECK(!hb_watch_poll(w, 3000, &h, &next));CHECK(next == -1);hb_watch_free(w);
    hb_watch_cfg_defaults(&cfg);
    w = hb_watch_new(&cfg);
    hb_watch_feed(w, dialogs[0], strlen(dialogs[0]), 100);
    hb_watch_eof(w, 1, 200);
    CHECK(hb_watch_poll(w, 1000, &h, NULL));CHECK(h.signal == HB_WATCH_SIG_EOF);hb_watch_hit_clear(&h);
    CHECK(!hb_watch_poll(w, 2000, &h, NULL));hb_watch_free(w);
}

static void test_agy_turn(void)
{
    const char *start = "> question\r\n\033[2m▸ Thought for 9s, 721 tokens\033[0m\r\n";
    const char *end = "answer\r\n────────────────────────\r\n> ";
    hb_watch_cfg c;
    hb_watch_cfg_defaults(&c);
    const char *frames[] = {
        "▸ Thought for 9.2s, 721 tokens\r\nanswer\r\n────────────────\r\n> ",
        "▸ Thought for 9s\r\nanswer\r\n────────────────\r\n> \r\n────────────────\r\n? for shortcuts",
        "▸ Thought for 9s\r\nanswer\r\n────────────────\r\n> \r\n────────────────\r\nstill writing",
    };
    for (size_t i = 0; i < sizeof frames / sizeof frames[0]; i++) {
        hb_watch *w = hb_watch_new(&c);
        hb_watch_hit h = {0};
        hb_watch_input(w, 0);
        hb_watch_feed(w, frames[i], strlen(frames[i]), 9000);
        bool got = hb_watch_poll(w, 11000, &h, NULL);
        CHECK(got == (i < 2));
        if (got) {
            CHECK_EQ_STR(h.rule, "Antigravity CLI");
            hb_watch_hit_clear(&h);
        }
        hb_watch_free(w);
    }
    for (int alt = 0; alt <= 1; alt++) {
        hb_watch *w = hb_watch_new(&c);
        hb_watch_hit h = {0};
        if (alt) hb_watch_feed(w, "\033[?1049h", 8, 0);
        hb_watch_input(w, 0);
        hb_watch_feed(w, start, strlen(start), 2000);
        CHECK(!hb_watch_poll(w, 7000, &h, NULL));
        const char *tail = alt ? "\033[5;1Hanswer\033[8;1H────────────────\033[9;1H> " : end;
        for (size_t i = 0; tail[i]; i++) hb_watch_feed(w, tail+i, 1, 8000);
        CHECK(!hb_watch_poll(w, 8300, &h, NULL));
        bool got = hb_watch_poll(w, 9600, &h, NULL);
        CHECK(got);
        if (got) {
            CHECK(h.signal == HB_WATCH_SIG_RULES && h.ok);
            CHECK_EQ_STR(h.rule, "Antigravity CLI");
            CHECK_EQ_STR(h.line, "Antigravity CLI is ready for input");
            hb_watch_hit_clear(&h);
        }
        hb_watch_notify(w, NULL, "Antigravity CLI is ready for input", 9800);
        CHECK(!hb_watch_poll(w, 9900, &h, NULL));
        hb_watch_feed(w, end, strlen(end), 10000);
        CHECK(!hb_watch_poll(w, 13000, &h, NULL));
        hb_watch_input(w, 14000);
        hb_watch_feed(w, end, strlen(end), 20000);
        CHECK(!hb_watch_poll(w, 23000, &h, NULL));
        hb_watch_input(w, 24000);
        hb_watch_feed(w, start, strlen(start), 30000);
        hb_watch_feed(w, end, strlen(end), 31000);
        CHECK(!hb_watch_poll(w, 31300, &h, NULL));
        hb_watch_notify(w, NULL, "Antigravity CLI is ready for input", 31400);
        CHECK(hb_watch_poll(w, 31500, &h, NULL));
        CHECK(h.signal == HB_WATCH_SIG_TERMNOTIFY);
        hb_watch_hit_clear(&h);
        CHECK(!hb_watch_poll(w, 34000, &h, NULL));
        hb_watch_free(w);
    }
    for (int mode = 0; mode < 3; mode++) {
        hb_watch_cfg_defaults(&c);
        if (mode == 1) c.presets = false;
        if (mode == 2) c.signals &= ~HB_WATCH_SIG_RULES;
        hb_watch *w = hb_watch_new(&c);
        hb_watch_hit h = {0};
        hb_watch_input(w, 0);
        hb_watch_feed(w, start, strlen(start), 6000);
        hb_watch_feed(w, end, strlen(end), 7000);
        CHECK(!hb_watch_poll(w, 7400, &h, NULL));
        if (mode == 0) hb_watch_feed(w, "still writing", 13, 7500);
        CHECK(!hb_watch_poll(w, 10000, &h, NULL));
        hb_watch_free(w);
    }
}

static void test_codex_tui(void)
{
    static const char *const streams[] = {
        "\033[2K\r\033[2m─ Worked for 2m 12s ───────────────────\033[0m\r\n"
        "First paragraph\r\nerror: could not compile fixture\r\nThird paragraph\r\n"
        "Fourth paragraph\r\nFifth paragraph\r\n› ",
        "\033[?1049h\033[H\033[2J\033[2m• Working (12s • esc to interrupt)\033[0m"
        "\033[4;1H\033[2K\033[2m─ Worked for 2m 12s ───────────────────\033[0m"
        "\033[5;1HFirst paragraph\033[6;1HSecond paragraph\033[7;1HThird paragraph"
        "\033[8;1HFourth paragraph\033[9;1HFifth paragraph\033[20;1H› ",
        "\033[?1049h\033[1G\033[2K─ Worked for 2m 12s ───────────────────"
    };
    hb_watch_cfg c;
    hb_watch_hit h;
    hb_watch_cfg_defaults(&c);
    for (size_t i = 0; i < sizeof streams / sizeof streams[0]; i++) {
        for (int chunked = 0; chunked < 2; chunked++) {
            hb_watch *w = hb_watch_new(&c);
            hb_watch_input(w, 0);
            if (chunked) {
                for (size_t j = 0; streams[i][j]; j++) hb_watch_feed(w, streams[i] + j, 1, 6000);
            } else hb_watch_feed(w, streams[i], strlen(streams[i]), 6000);
            memset(&h, 0, sizeof h);
            CHECK(!hb_watch_poll(w, 6300, &h, NULL));
            /* Footer/cursor repaint delays confirmation, including in alt. */
            hb_watch_feed(w, "\033[?25h", 6, 7000);
            CHECK(!hb_watch_poll(w, 7499, &h, NULL));
            CHECK(hb_watch_poll(w, 8500, &h, NULL));
            CHECK(h.signal == HB_WATCH_SIG_RULES && h.ok);
            CHECK_EQ_STR(h.rule, "Codex");
            hb_watch_hit_clear(&h);
            hb_watch_feed(w, streams[i], strlen(streams[i]), 9000);
            CHECK(!hb_watch_poll(w, 12000, &h, NULL)); /* no duplicate on repaint */
            hb_watch_free(w);
        }
    }

    /* A custom rule named Codex does not gain permission to match editor or
     * top output in the alternate screen; arbitrary AI prose stays negative. */
    hb_watch_rule custom = { "Codex", "^DONE$", NULL };
    c.rules = &custom; c.nrules = 1;
    hb_watch *w = hb_watch_new(&c);
    hb_watch_input(w, 0);
    const char *negative = "\033[?1049h\033[HDONE\r\n"
        "✓ build completed\r\nTokens: 2k sent, 1k received\r\n"
        "• Working (12s • esc to interrupt)\r\n"
        "I worked for 2m 12s on the previous task\r\n";
    hb_watch_feed(w, negative, strlen(negative), 6000);
    memset(&h, 0, sizeof h);
    CHECK(!hb_watch_poll(w, 12000, &h, NULL));
    hb_watch_free(w);
    c.rules = NULL; c.nrules = 0;

    /* Explicit terminal notifications take precedence over the AI fallback,
     * whether they arrive before the summary or during quiet confirmation. */
    for (int before = 0; before < 2; before++) {
        w = hb_watch_new(&c);
        hb_watch_input(w, 0);
        if (before) hb_watch_notify(w, NULL, "Codex turn complete", 6000);
        hb_watch_feed(w, streams[0], strlen(streams[0]), 6000);
        if (!before) hb_watch_notify(w, NULL, "Codex turn complete", 6100);
        CHECK(hb_watch_poll(w, 6200, &h, NULL));
        CHECK(h.signal == HB_WATCH_SIG_TERMNOTIFY);
        hb_watch_hit_clear(&h);
        CHECK(!hb_watch_poll(w, 12000, &h, NULL));
        hb_watch_input(w, 13000); /* the next turn can use the fallback again */
        hb_watch_feed(w, streams[0], strlen(streams[0]), 19000);
        CHECK(hb_watch_poll(w, 21000, &h, NULL));
        CHECK(h.signal == HB_WATCH_SIG_RULES);
        hb_watch_hit_clear(&h);
        hb_watch_free(w);
    }

    /* Short tasks and disabled rules retain their existing semantics. */
    for (int disabled = 0; disabled < 2; disabled++) {
        if (disabled) c.signals &= ~HB_WATCH_SIG_RULES;
        w = hb_watch_new(&c);
        hb_watch_input(w, 0);
        hb_watch_feed(w, streams[0], strlen(streams[0]), disabled ? 6000 : 1000);
        CHECK(!hb_watch_poll(w, 12000, &h, NULL));
        hb_watch_free(w);
    }
}

static void test_rule_tester(void)
{
    static const struct { const char *rule, *sample; bool ok; } cases[] = {
        { "Claude Code", "✻ Worked for 1m 23s", true },
        { "Codex", "─ Worked for 2m 12s ───────────────────", true },
        { "Codex", "Token usage: total=1,234 input=1,000 output=234", true },
        { "aider",   "Tokens: 12k sent, 1.2k received. Cost: $0.05 message, $0.41 session.", true },
        { "pytest",  "================== 128 passed in 34.56s ==================", true },
        { "pytest",  "===== 2 failed, 126 passed in 34.56s =====", false },
        { "cargo",   "    Finished `release` profile [optimized] target(s) in 41.20s", true },
        { "cargo",   "error: could not compile `foo` due to previous error", false },
        { "make",    "make: *** [Makefile:12: all] Error 2", false },
        { "vite",    "\xe2\x9c\x93 built in 12.34s", true },
        { "webpack", "webpack 5.90.1 compiled successfully in 1234 ms", true },
        { "webpack", "compiled with 2 errors", false },
        { "npm",     "npm ERR! code E404", false },
        { "go-test", "ok  \tgithub.com/x/y\t0.012s", true },
        { "go-test", "FAIL\tgithub.com/x/y", false },
        { "wget",    "\xe2\x80\x98ubuntu.iso\xe2\x80\x99 saved [4932407296/4932407296]", true },
        { "git",     "Resolving deltas: 100% (1234/1234), done.", true },
        { "generic-done", "\xe2\x9c\x93 deploy completed", true },
    };
    size_t i;
    hb_watch_hit h;

    for (i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        memset(&h, 0, sizeof h);
        CHECK(hb_watch_test_text(NULL, cases[i].sample, &h));
        if (h.rule) {
            CHECK_EQ_STR(h.rule, cases[i].rule);
            CHECK(h.ok == cases[i].ok);
            hb_watch_hit_clear(&h);
        }
    }
    /* AI 流式文本整块喂入不得误中 */
    memset(&h, 0, sizeof h);
    CHECK(!hb_watch_test_text(NULL,
        "the previous task completed successfully, now running tests and "
        "checking the build output", &h));
    CHECK(!hb_watch_test_text(NULL,"✻ Working… (12s · esc to interrupt)", &h));
    CHECK(!hb_watch_test_text(NULL,"I worked for 2m 12s on the previous task", &h));
    CHECK(!hb_watch_test_text(NULL,"codex is processing tokens; input=100 output=200", &h));
    /* 坏规则配置 → false 而非崩溃 */
    {
        hb_watch_cfg cc; hb_watch_rule bad = { "b", "(", NULL };
        hb_watch_cfg_defaults(&cc);
        cc.rules = &bad; cc.nrules = 1;
        CHECK(!hb_watch_test_text(&cc, "x", &h));
    }
}

/* ---------------------------------------------------------- shell scripts */

static char *write_tmp(const char *txt)
{
    char path[] = "/tmp/hb_si_XXXXXX";
    int fd = mkstemp(path);
    if (fd < 0) return NULL;
    if (write(fd, txt, strlen(txt)) < 0) { close(fd); return NULL; }
    close(fd);
    return strdup(path);
}

static bool have(const char *tool)
{
    char cmd[128];
    snprintf(cmd, sizeof cmd, "command -v %s >/dev/null 2>&1", tool);
    return system(cmd) == 0;
}

/* bash 集成脚本的 133;C 标记依赖 PS0（bash ≥4.4）；
 * macOS 自带 bash 3.2 → e2e 无从谈起，跳过但声明原因。 */
static bool bash_ge44(void)
{
    return system("bash -c 'exit $((BASH_VERSINFO[0] > 4 || "
                  "(BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4)"
                  " ? 0 : 1))' </dev/null >/dev/null 2>&1") == 0;
}

static void test_shell_scripts(void)
{
    static const char *const sh[] = { "bash", "zsh", "fish" };
    size_t i;

    for (i = 0; i < 3; i++) {
        const char *script = hb_shell_integration_script(sh[i]);
        char *path, cmd[600];
        int rc;
        CHECK(script != NULL);
        if (!script) continue;
        if (!have(sh[i])) {
            printf("  %s not installed, -n check skipped\n", sh[i]);
            continue;
        }
        path = write_tmp(script);
        CHECK(path != NULL);
        snprintf(cmd, sizeof cmd, "%s -n %s", sh[i], path);
        rc = system(cmd);
        CHECK(rc != -1 && WEXITSTATUS(rc) == 0);
        unlink(path);
        free(path);
    }
    CHECK(hb_shell_integration_script("tcsh") == NULL);
    CHECK(hb_shell_integration_script(NULL) == NULL);

}

/* 单个 shell 的 pty 端到端：spawn 一个交互 shell，(可选 prelude) → source
 * 集成脚本 → true/false/sleep，断言输出含
 *   133;A … 133;B … 133;C … 133;D;0 … 133;C … 133;D;1
 * spawn    = hb_pty_opts.command（经 sh -c 执行）
 * waitpat  = 出现即可开始输入的提示符片段
 * prelude  = source 前要先执行的命令（zsh 要补 sysroot fpath），可 NULL */
static void shell_e2e(const char *name, const char *spawn,
                      const char *waitpat, const char *prelude)
{
    char *path = write_tmp(hb_shell_integration_script(name));
    hb_pty_opts o = { "/bin/sh", spawn, NULL, NULL, 24, 80 };
    hb_pty *p = NULL;
    char *buf = malloc(1 << 20);
    size_t bl = 0;
    int fd = -1, i;
    const char *cmds[] = { "true\n", "false\n", "sleep 0.1\n", "exit\n" };
    struct pollfd pfd;
    int64_t deadline;

    CHECK(path != NULL);
    if (!path) { free(buf); return; }
    CHECK(hb_pty_spawn(&o, &p) == HB_OK && p);
    if (!p) { unlink(path); free(path); free(buf); return; }
    fd = hb_pty_fd(p);
    pfd.fd = fd; pfd.events = POLLIN;

    /* 等初始提示符出现再输入 */
    deadline = hb_now_ms() + 4000;
    while (hb_now_ms() < deadline &&
           !memmem(buf, bl, waitpat, strlen(waitpat))) {
        char tmp[4096]; ssize_t r;
        if (poll(&pfd, 1, 200) <= 0) continue;
        r = read(fd, tmp, sizeof tmp);
        if (r > 0) { memcpy(buf + bl, tmp, (size_t)r); bl += (size_t)r; }
    }
    if (prelude) {
        if (write(fd, prelude, strlen(prelude)) < 0) perror("write");
        usleep(300000);
    }
    {
        char src[600];
        snprintf(src, sizeof src, "source %s\n", path);
        if (write(fd, src, strlen(src)) < 0) perror("write");
    }
    usleep(500000);
    for (i = 0; i < 4; i++) {
        if (write(fd, cmds[i], strlen(cmds[i])) < 0) perror("write");
        usleep(300000);
    }
    deadline = hb_now_ms() + 5000;
    while (hb_now_ms() < deadline) {
        char tmp[4096]; ssize_t r;
        if (poll(&pfd, 1, 300) <= 0) continue;
        r = read(fd, tmp, sizeof tmp);
        if (r <= 0) break;
        memcpy(buf + bl, tmp, (size_t)r); bl += (size_t)r;
    }
    buf[bl] = 0;
    hb_pty_free(p);

    {
        size_t rem;
        char *a, *b, *cc, *d0, *c2, *d1;
        a = memmem(buf, bl, "133;A", 5);
        rem = a ? bl - (size_t)(a - buf) : 0;
        b = a ? memmem(a, rem, "133;B", 5) : NULL;
        rem = b ? rem - (size_t)(b - a) : 0;
        cc = b ? memmem(b, rem, "133;C", 5) : NULL;
        rem = cc ? rem - (size_t)(cc - b) : 0;
        d0 = cc ? memmem(cc, rem, "133;D;0", 7) : NULL;
        rem = d0 ? rem - (size_t)(d0 - cc) : 0;
        c2 = d0 ? memmem(d0, rem, "133;C", 5) : NULL;
        rem = c2 ? rem - (size_t)(c2 - d0) : 0;
        d1 = c2 ? memmem(c2, rem, "133;D;1", 7) : NULL;
        fprintf(stderr, "  %s e2e: A=%d B=%d C=%d D;0=%d C2=%d D;1=%d\n",
                name, !!a, !!b, !!cc, !!d0, !!c2, !!d1);
        CHECK(a && b && cc && d0);
        CHECK(c2 && d1);
        if (!(a && b && cc && d0 && c2 && d1)) {
            char dbg[128];
            FILE *df;
            snprintf(dbg, sizeof dbg, "/tmp/hb_si_%s_debug.bin", name);
            df = fopen(dbg, "w");
            if (df) { fwrite(buf, 1, bl, df); fclose(df); }
            fprintf(stderr, "si capture dumped to %s\n", dbg);
        }
    }
    unlink(path);
    free(path);
    free(buf);
}

static void test_shell_e2e(void)
{
    static const char *zsh_fpath =
        "fpath=(/home/x/.local/harbor-sysroot/usr/share/zsh/functions/*"
        "(N/) $fpath)\n";
    if (have("bash") && bash_ge44())
        shell_e2e("bash", "exec bash --norc -i", "$ ", NULL);
    else
        printf("  bash missing or <4.4 (no PS0), e2e skipped\n");
    if (have("zsh"))
        /* add-zsh-hook 在 zsh-common 的 functions 目录；本机 zsh 的
         * 编译内 fpath 指向 /usr/share/zsh（不存在于 sysroot 环境），
         * 先把它补进 fpath 再 source。 */
        shell_e2e("zsh", "exec zsh -f -i", "% ", zsh_fpath);
    else
        printf("  zsh not installed, e2e skipped\n");
    if (have("fish"))
        shell_e2e("fish",
                  "exec env XDG_CONFIG_HOME=/tmp/hb-si-xdg fish -i",
                  "> ", NULL);
    else
        printf("  fish not installed, e2e skipped\n");
}

static void test_terminal_notification_coalescing(void)
{
    const char *body = "Antigravity CLI is ready for input";
    hb_watch_cfg cfg;
    hb_watch_cfg_defaults(&cfg);
    for (int osc777 = 0; osc777 < 2; osc777++) {
        for (int bell_first = 0; bell_first < 2; bell_first++) {
            hb_watch *w = hb_watch_new(&cfg);
            hb_watch_hit hit = {0};
            int64_t next = -1;
            hb_watch_input(w, 0);
            if (bell_first) {
                hb_watch_bell(w, 6000);
                /* A transport read/poll may separate BEL from OSC. */
                bool got = hb_watch_poll(w, 6100, &hit, &next);
                CHECK(!got);
                if (got) hb_watch_hit_clear(&hit);
                CHECK_EQ_INT(next, 6500);
            }
            hb_watch_notify(w, osc777 ? "Antigravity" : NULL, body, 6200);
            CHECK(hb_watch_poll(w, 6200, &hit, NULL));
            CHECK_EQ_STR(hit.rule, osc777 ? "OSC 777" : "OSC 9");
            CHECK_EQ_STR(hit.line, body);
            hb_watch_hit_clear(&hit);
            if (!bell_first) hb_watch_bell(w, 6400);
            CHECK(!hb_watch_poll(w, 7000, &hit, &next));
            CHECK_EQ_INT(next, -1);
            /* Distinct later notifications in the same session still work. */
            hb_watch_bell(w, 12000);
            CHECK(hb_watch_poll(w, 12500, &hit, NULL));
            CHECK_EQ_STR(hit.rule, "BEL");
            hb_watch_hit_clear(&hit);
            hb_watch_notify(w, NULL, "A separate notification", 13000);
            CHECK(hb_watch_poll(w, 13000, &hit, NULL));
            CHECK_EQ_STR(hit.line, "A separate notification");
            hb_watch_hit_clear(&hit);
            hb_watch_free(w);
        }
    }

    hb_watch *w = hb_watch_new(&cfg);
    hb_watch_hit hit = {0};
    int64_t next = -1;
    hb_watch_input(w, 0);
    hb_watch_bell(w, 6000);
    CHECK(!hb_watch_poll(w, 6499, &hit, &next));
    CHECK_EQ_INT(next, 6500);
    CHECK(hb_watch_poll(w, 6500, &hit, &next));
    CHECK_EQ_STR(hit.rule, "BEL");
    CHECK_EQ_INT(hit.duration_ms, 6000); /* detection time, not delivery time */
    CHECK_EQ_INT(next, -1);
    hb_watch_hit_clear(&hit);
    hb_watch_free(w);

    /* An expired pairing window must not swallow a bell if no poll ran. */
    w = hb_watch_new(&cfg);
    hb_watch_bell(w, 6000);
    hb_watch_notify(w, NULL, body, 6600);
    CHECK(hb_watch_poll(w, 6600, &hit, &next));
    CHECK_EQ_STR(hit.rule, "BEL");
    CHECK_EQ_INT(next, 6600); /* the independent OSC is already queued */
    hb_watch_hit_clear(&hit);
    CHECK(hb_watch_poll(w, 6600, &hit, NULL));
    CHECK_EQ_STR(hit.line, body);
    hb_watch_hit_clear(&hit);
    hb_watch_free(w);

    /* EOF must flush standalone bells even when EOF reminders are disabled. */
    for (int eof_enabled = 0; eof_enabled < 2; eof_enabled++) {
        cfg.signals = HB_WATCH_SIG_TERMNOTIFY | (eof_enabled ? HB_WATCH_SIG_EOF : 0);
        w = hb_watch_new(&cfg);
        hb_watch_bell(w, 6000);
        hb_watch_eof(w, 3, 6100);
        CHECK(hb_watch_poll(w, 6100, &hit, NULL));
        CHECK_EQ_STR(hit.rule, "BEL");
        hb_watch_hit_clear(&hit);
        bool got = hb_watch_poll(w, 6100, &hit, NULL);
        CHECK(got == !!eof_enabled);
        if (got) {
            CHECK(hit.signal == HB_WATCH_SIG_EOF && hit.exit_code == 3);
            hb_watch_hit_clear(&hit);
        }
        hb_watch_free(w);
    }
}

static void test_remote_completion(void)
{
    hb_watch_cfg cfg;hb_watch_cfg_defaults(&cfg);cfg.min_duration_ms=5000;
    hb_watch *w=hb_watch_new(&cfg);hb_watch_hit hit;
    // No local C marker: the remote task began before this client attached.
    hb_watch_remote_completion(w,3,6500,false);
    CHECK(hb_watch_poll(w,100,&hit,NULL));CHECK_EQ_INT(hit.exit_code,3);CHECK_EQ_INT(hit.duration_ms,6500);CHECK(!hit.command);hb_watch_hit_clear(&hit);
    hb_watch_remote_completion(w,0,4999,true);CHECK(!hb_watch_poll(w,200,&hit,NULL));
    hb_watch_remote_completion(w,0,8000,true);CHECK(hb_watch_poll(w,300,&hit,NULL));CHECK(strstr(hit.rule,"offline"));hb_watch_hit_clear(&hit);hb_watch_free(w);
    cfg.signals=HB_WATCH_SIG_RULES;w=hb_watch_new(&cfg);hb_watch_remote_completion(w,0,8000,true);
    CHECK(!hb_watch_poll(w,400,&hit,NULL));hb_watch_free(w);
}

static void test_task_correlation_identity(void)
{
    hb_watch_cfg cfg; hb_watch_cfg_defaults(&cfg); cfg.min_duration_ms = 0;
    hb_watch *w = hb_watch_new(&cfg), *other = hb_watch_new(&cfg);
    hb_watch_hit hit = {0};
    hb_watch_osc133(w, 'C', 0, 0);
    hb_watch_notify(w, NULL, "Devin finished", 6000);
    CHECK(hb_watch_poll(w, 6000, &hit, NULL));
    uint64_t task = hit.task_id; CHECK(task != 0); hb_watch_hit_clear(&hit);
    hb_watch_notify(w, "Devin", "Devin finished", 6010);
    CHECK(hb_watch_poll(w, 6010, &hit, NULL)); CHECK(hit.task_id == task); hb_watch_hit_clear(&hit);
    hb_watch_osc133(w, 'D', 0, 6020);
    CHECK(hb_watch_poll(w, 6020, &hit, NULL)); CHECK(hit.task_id == task); hb_watch_hit_clear(&hit);
    hb_watch_input(w, 6030); hb_watch_notify(w, NULL, "Devin finished", 7000);
    CHECK(hb_watch_poll(w, 7000, &hit, NULL)); CHECK(hit.task_id != task); hb_watch_hit_clear(&hit);
    hb_watch_notify(other, NULL, "Devin finished", 7000);
    CHECK(hb_watch_poll(other, 7000, &hit, NULL)); CHECK(hit.task_id != task); hb_watch_hit_clear(&hit);
    hb_watch_free(w); hb_watch_free(other);
}

int main(void)
{
    test_task_correlation_identity();
    test_terminal_notification_coalescing();
    test_remote_completion();
    test_scenarios();
    test_units();
    test_codex_tui();
    test_agy_turn();
    test_codex_input();
    test_rule_tester();
    test_shell_scripts();
    test_shell_e2e();
    printf("test_watch: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
