#include "strutil.h"
#include "harbor/vt.h"

#include <pthread.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sodium.h>

#include <vterm.h>

/* ------------------------------------------------------------------ */
/* 屏幕数据模型：不用 libvterm 的 VTermScreen（其整屏 memmove 是性能      */
/* 瓶颈）。改用 VTermState 回调 + 自建行指针屏：滚动只是指针旋转，          */
/* 顶部滚出行直接把行缓冲移入 scrollback ring（零 cell 拷贝）。            */
/* ------------------------------------------------------------------ */

typedef struct {
    hb_cell *cells;
    int      cap;     /* cells 容量（≥ cols） */
    int      used;    /* cells[0,used) 有效；[used,..) 视作 fill 空白 */
    hb_color fill_fg, fill_bg; /* 清空/滚动入空行的背景（BCE） */
    bool     wrapped; /* 本行是上一行的软续行（lineinfo.continuation） */
    /* Physical prefix whose cells are single glyphs under one style. Logical
     * blanking keeps it reusable; arbitrary cell edits invalidate it. */
    int ascii_prefix;
    hb_cell ascii_style;
} row_t;

/* scrollback 描述符：内容在 sb_arena 里（追加式字节环，写点始终热） */
typedef struct {
    size_t   off;        /* arena 内 cell 偏移 */
    int      n;          /* 有效 cell 数（= 行的 used） */
    hb_color fg, bg;     /* [n,cols) 空白区颜色（入环时的 fill） */
    bool     wraps_next; /* 本行内容软续到其后一行（入环时记录） */
} sb_line;

typedef struct {
    uint16_t attrs;
    hb_color fg, bg;
} pen_t;

typedef enum { SCAN_TEXT, SCAN_ESC, SCAN_CSI, SCAN_PRIV } scan_state;
typedef enum { FAINT_TEXT, FAINT_ESC, FAINT_CSI, FAINT_STRING,
               FAINT_ST, FAINT_INTERMED } faint_scan;

struct hb_vt {
    VTerm      *vt;
    VTermState *state;
    int rows, cols;

    row_t **prim;      /* 主屏 rows 个行指针 */
    row_t **alt;       /* alt 屏 */
    row_t **buf;       /* 当前活动屏 = prim 或 alt */
    row_t **tmp;       /* 滚动指针旋转暂存，容量 ≥ rows */
    int     tmp_cap;

    pen_t pen;         /* 当前 erase/putglyph 用笔（BCE） */
    int   pg_row;      /* 最近一次 putglyph 的行（wrapped 惰性同步） */

    /* scrollback 环形缓冲：sb[sb_start] 最旧；内容在 arena */
    sb_line *sb;
    int      sb_cap, sb_len, sb_start;
    hb_cell *sb_arena;   /* 追加式 cell 环；写点总在尾部（热） */
    size_t   sb_acap, sb_atail;
    uint64_t total_pushed; /* 见 hb_vt_total_pushed */

    pthread_mutex_t lock; /* 递归 */

    hb_vt_output_fn out_fn;  void *out_ud;
    hb_vt_event_fn  ev_fn;   void *ev_ud;

    uint64_t gen;
    char    *title;
    bool     osc52_allowed;
    bool     alt_active;
    VTermPos primary_cursor;
    bool primary_saved, primary_resized;
    int      mouse_mode;
    int      cursor_shape;
    bool     cursor_visible, cursor_blink;
    bool     bracketed_paste;
    bool     app_cursor;   /* DECCKM ?1h */
    bool     app_keypad;   /* DECPAM ESC= */

    scan_state scan;   /* ?2004 / ?1 侦测状态机 */
    long       scan_num;
    bool       scan_have;
    unsigned   scan_pend;  /* 已见参数位掩码：bit0=?1, bit1=?2004 */

    /* A valid UTF-8 suffix awaiting the next feed (never a whole codepoint). */
    unsigned char utf8_tail[3];
    size_t utf8_tail_len;

    /* libvterm 0.3 has no faint pen attribute. Track its missing bit without
     * changing the library's ownership of rendering or other SGR attributes. */
    faint_scan faint_scan;
    bool origin, vt52, vt52_graphics, designate;
    int margin_top, vt52_step, vt52_row;
#ifdef __APPLE__
    unsigned char vt52_symbol;
#endif
    char faint_csi[256];
    size_t faint_len;
    bool faint_bad, faint_saved;

    /* OSC 分片累积 */
    int    osc_cmd;
    char  *osc_buf;
    size_t osc_len, osc_cap;
    char **links;
    size_t nlinks, links_cap, links_bytes;
    uint32_t current_link;

    /* OSC52 selection 分片累积 */
    char  *sel_buf;
    size_t sel_len, sel_cap;
    char  *sel_vbuf;         /* libvterm 侧 selection 暂存区 */

    /* TITLE termprop 分片累积 */
    char  *tbuf;
    size_t tlen, tcap;
};

static void lock(hb_vt *v)   { pthread_mutex_lock(&v->lock); }
static void unlock(hb_vt *v) { pthread_mutex_unlock(&v->lock); }

void hb_vt_lock(hb_vt *v)   { lock(v); }
void hb_vt_unlock(hb_vt *v) { unlock(v); }

static void emit(hb_vt *v, hb_vt_ev_type type, char mark, int code,
                 const char *t1, const char *t2)
{
    hb_vt_event ev = { .type = type, .mark = mark, .code = code,
                       .text = t1, .text2 = t2 };
    if (type == HB_VT_EV_OSC133) {
        VTermPos pos;
        vterm_state_get_cursorpos(v->state, &pos);
        ev.row = pos.row;
        ev.col = pos.col;
        ev.pushed = v->total_pushed;
    }
    if (v->ev_fn)
        v->ev_fn(&ev, v->ev_ud);
}

/* ------------------------- 颜色/空白格 ------------------------- */

static hb_color conv_color(const VTermColor *c, bool is_fg)
{
    hb_color out = {0, 0, 0, 0, 0};
    if (is_fg && VTERM_COLOR_IS_DEFAULT_FG(c)) {
        out.type = HB_COLOR_DEFAULT_FG;
        return out;
    }
    if (!is_fg && VTERM_COLOR_IS_DEFAULT_BG(c)) {
        out.type = HB_COLOR_DEFAULT_BG;
        return out;
    }
    if (VTERM_COLOR_IS_INDEXED(c)) {
        out.type = HB_COLOR_INDEXED;
        out.idx = c->indexed.idx;
        return out;
    }
    out.type = HB_COLOR_RGB;
    out.r = c->rgb.red;
    out.g = c->rgb.green;
    out.b = c->rgb.blue;
    return out;
}

/* 空白格：BCE —— 用当前 pen 的前/背景，attrs 清零 */
static hb_cell blank_cell(const hb_vt *v)
{
    hb_cell c;
    memset(&c, 0, sizeof c);
    c.width = 1;
    c.fg = v->pen.fg;
    c.bg = v->pen.bg;
    return c;
}

static row_t *row_new(int cols)
{
    row_t *r = calloc(1, sizeof *r);
    int cap = cols > 16 ? cols : 16;
    if (!r)
        return NULL;
    r->cells = calloc((size_t)cap, sizeof *r->cells);
    if (!r->cells) {
        free(r);
        return NULL;
    }
    r->cap = cap;
    r->fill_fg.type = HB_COLOR_DEFAULT_FG;
    r->fill_bg.type = HB_COLOR_DEFAULT_BG;
    return r;
}

static void row_free(row_t *r)
{
    if (!r)
        return;
    free(r->cells);
    free(r);
}

/* 保证容量 ≥ need；[cap,ncap) 无需初始化（used 之外不读） */
static void row_ensure(row_t *r, int need)
{
    int ncap;
    if (need <= r->cap)
        return;
    ncap = r->cap;
    while (ncap < need)
        ncap *= 2;
    {
        hb_cell *nc = realloc(r->cells, (size_t)ncap * sizeof *nc);
        if (!nc)
            return;
        r->cells = nc;
        r->cap = ncap;
    }
}

/* 逻辑清空：不写字格。used=0 且记录 fill 颜色（BCE）。
 * 之后 [0,used) 不变式保证读取安全：写入跨过 used 时先补 fill。 */
static void row_blank(hb_vt *v, row_t *r)
{
    r->used = 0;
    r->wrapped = false;
    r->fill_fg = v->pen.fg;
    r->fill_bg = v->pen.bg;
}

/* 写入到 col 之前若超过 used，先把 [used,col) 补成 fill 空白 */
static void row_gap(hb_vt *v, row_t *r, int upto)
{
    hb_cell e;
    int i;
    (void)v;
    if (upto <= r->used)
        return;
    if (upto > r->cap)
        upto = r->cap;
    r->ascii_prefix = 0;
    memset(&e, 0, sizeof e);
    e.width = 1;
    e.fg = r->fill_fg;
    e.bg = r->fill_bg;
    for (i = r->used; i < upto; i++)
        r->cells[i] = e;
    r->used = upto;
}

static void fill_range(hb_vt *v, row_t *r, int c0, int c1)
{
    r->ascii_prefix = 0;
    hb_cell e = blank_cell(v);
    int i;
    if (c0 < 0)
        c0 = 0;
    if (c1 > r->cap)
        c1 = r->cap;
    if (c0 > r->used)
        row_gap(v, r, c0);          /* [used,c0) 补成 fill 空白，保持前缀有效 */
    for (i = c0; i < c1; i++)
        r->cells[i] = e;
    if (c1 > r->used)
        r->used = c1;
}

/* ------------------------- scrollback ring ------------------------- */

/* 保证 arena 里有 ≥ n 个连续 cell；不够时回卷或逐出最旧描述符 */
static int sb_reserve(hb_vt *v, int n)
{
    size_t free;
    if (!v->sb_arena)
        return 0;
    if ((size_t)n > v->sb_acap)
        return 0;
    for (;;) {
        if (v->sb_len == 0) {
            free = v->sb_acap - v->sb_atail;
            if (n <= (int)free)
                return 1;
            v->sb_atail = 0;
            return 1;                  /* 全空：尾部死区后从头写 */
        }
        {
            size_t head = v->sb[v->sb_start].off;
            if (head > v->sb_atail)
                free = head - v->sb_atail;
            else
                free = v->sb_acap - v->sb_atail;
            if (n <= (int)free)
                return 1;
            if (head <= v->sb_atail) {   /* 尾部不够 → 回卷到 0 */
                v->sb_atail = 0;
                continue;
            }
            /* head > tail 仍不够 → 逐出最旧 */
            v->sb_start = (v->sb_start + 1) % v->sb_cap;
            v->sb_len--;
        }
    }
}

/* 把行内容 memcpy 进 arena 尾部（顺序写，热）。返回 ring 槽位或 NULL。 */
static void sb_push_row(hb_vt *v, const row_t *row, bool wraps_next)
{
    int idx;
    int n = row->used;

    if (v->sb_len == v->sb_cap) {
        v->sb_start = (v->sb_start + 1) % v->sb_cap;
        v->sb_len--;
    }
    if (!sb_reserve(v, n))
        n = 0;
    idx = (v->sb_start + v->sb_len) % v->sb_cap;
    v->sb[idx].off = v->sb_atail;
    v->sb[idx].n = n;
    v->sb[idx].fg = row->fill_fg;
    v->sb[idx].bg = row->fill_bg;
    v->sb[idx].wraps_next = wraps_next;
    if (n)
        memcpy(v->sb_arena + v->sb_atail, row->cells,
               (size_t)n * sizeof *row->cells);
    v->sb_atail += (size_t)n;
    v->sb_len++;
    v->total_pushed++;
}

/* 弹出最新一行到 *row（memcpy 回来）；total_pushed 递减。 */
static int sb_pop_row(hb_vt *v, row_t *row)
{
    int idx, n;
    sb_line *l;
    if (v->sb_len == 0)
        return 0;
    idx = (v->sb_start + v->sb_len - 1) % v->sb_cap;
    l = &v->sb[idx];
    n = l->n;
    row_ensure(row, n);
    if (n > row->cap)
        n = row->cap;
    if (n)
        memcpy(row->cells, v->sb_arena + l->off, (size_t)n * sizeof *row->cells);
    row->ascii_prefix = 0;
    row->used = n;
    row->fill_fg = l->fg;
    row->fill_bg = l->bg;
    row->wrapped = false;
    v->sb_len--;
    v->total_pushed--;
    return 1;
}

static void sb_clear(hb_vt *v)
{
    v->sb_len = 0;
    v->sb_start = 0;
    v->sb_atail = 0;
}

static const sb_line *sb_desc_at(const hb_vt *v, int row) /* row < 0, -1 最新 */
{
    int idx = (v->sb_start + v->sb_len + row) % v->sb_cap;
    return &v->sb[idx];
}

/* ------------------------- OSC 处理 ------------------------- */

static void osc_reset(hb_vt *v)
{
    v->osc_len = 0;
    v->osc_cmd = -1;
}

static void links_clear(hb_vt *v)
{
    for (size_t i = 0; i < v->nlinks; i++) free(v->links[i]);
    free(v->links); v->links = NULL;
    v->nlinks = v->links_cap = v->links_bytes = 0; v->current_link = 0;
}

static const char *link_uri(hb_vt *v, uint32_t id)
{
    return id && id <= v->nlinks ? v->links[id - 1] : NULL;
}

static void osc_link(hb_vt *v, const char *s, size_t len)
{
    v->current_link = 0;
    const char *separator = memchr(s, ';', len);
    if (!separator) return;
    const char *uri = separator + 1;
    size_t n = len - (size_t)(uri - s);
    if (!n || n > 8192) return;
    for (size_t i = 0; i < n; i++)
        if ((unsigned char)uri[i] <= 0x20 || (unsigned char)uri[i] == 0x7f) return;
    for (size_t i = 0; i < v->nlinks; i++)
        if (strlen(v->links[i]) == n && !memcmp(v->links[i], uri, n)) {
            v->current_link = (uint32_t)i + 1; return;
        }
    if (v->nlinks >= 4096 || v->links_bytes + n > 4 * 1024 * 1024) return;
    if (v->nlinks == v->links_cap) {
        size_t capacity = v->links_cap ? v->links_cap * 2 : 16;
        char **entries = realloc(v->links, capacity * sizeof *entries);
        if (!entries) return;
        v->links = entries; v->links_cap = capacity;
    }
    char *copy = hb__strndup(uri, n);
    if (!copy) return;
    v->links[v->nlinks++] = copy; v->links_bytes += n;
    v->current_link = (uint32_t)v->nlinks;
}

static void osc_dispatch(hb_vt *v, int cmd, const char *s, size_t len)
{
    char *str;
    switch (cmd) {
    case 8:
        osc_link(v, s, len);
        return;
    case 133: {
        char mark = len ? s[0] : 0;
        int code = -1;
        if (mark == 'D') {
            /* D[;exit][;k=v ...] */
            const char *semi = memchr(s, ';', len);
            if (semi) {
                code = (int)strtol(semi + 1, NULL, 10);
            }
        }
        emit(v, HB_VT_EV_OSC133, mark, code, NULL, NULL);
        return;
    }
    case 9: {
        /* "9;text" → NOTIFY(text=NULL,text2=text)；忽略 ConEmu "9;4;..." 进度 */
        if (len > 2 && s[0] == '4' && s[1] == ';')
            return;
        str = hb__strndup(s, len);
        if (str) {
            emit(v, HB_VT_EV_NOTIFY, 0, 0, NULL, str);
            free(str);
        }
        return;
    }
    case 777: {
        /* "777;notify;title;body" */
        str = hb__strndup(s, len);
        if (str) {
            if (strncmp(str, "notify;", 7) == 0) {
                char *body = strchr(str + 7, ';');
                if (body) {
                    *body++ = 0;
                    emit(v, HB_VT_EV_NOTIFY, 0, 0, str + 7, body);
                } else {
                    emit(v, HB_VT_EV_NOTIFY, 0, 0, str + 7, NULL);
                }
            }
            free(str);
        }
        return;
    }
    case 7: {
        str = hb__strndup(s, len);
        if (str) {
            emit(v, HB_VT_EV_CWD, 0, 0, str, NULL);
            free(str);
        }
        return;
    }
    default:
        return;
    }
}

static int fb_osc(int command, VTermStringFragment frag, void *user)
{
    hb_vt *v = user;
    if (frag.initial) {
        v->osc_cmd = command;
        v->osc_len = 0;
    }
    if (v->osc_len + frag.len + 1 > v->osc_cap) {
        size_t ncap = (v->osc_len + frag.len + 1) * 2 + 256;
        char *nb = realloc(v->osc_buf, ncap);
        if (!nb)
            return 0;
        v->osc_buf = nb;
        v->osc_cap = ncap;
    }
    if (frag.str && frag.len)
        memcpy(v->osc_buf + v->osc_len, frag.str, frag.len);
    v->osc_len += frag.len;
    v->osc_buf[v->osc_len] = 0;
    if (frag.final) {
        osc_dispatch(v, v->osc_cmd, v->osc_buf, v->osc_len);
        osc_reset(v);
    }
    return 1;
}

static const VTermStateFallbacks FB = {
    .osc = fb_osc,
};

/* OSC 52 在 libvterm 0.3.3 里走 selection 回调而非 OSC fallback：
 * "52;c;<b64>" → set(mask=CLIPBOARD, frag=已解码内容)，"52;c;?" → query()。 */
static int sel_set(VTermSelectionMask mask, VTermStringFragment frag, void *user)
{
    hb_vt *v = user;
    if (!(mask & VTERM_SELECTION_CLIPBOARD))
        return 1;
    if (frag.initial)
        v->sel_len = 0;
    if (v->sel_len + frag.len + 1 > v->sel_cap) {
        size_t ncap = (v->sel_len + frag.len + 1) * 2 + 256;
        char *nb = realloc(v->sel_buf, ncap);
        if (!nb)
            return 0;
        v->sel_buf = nb;
        v->sel_cap = ncap;
    }
    if (frag.str && frag.len)
        memcpy(v->sel_buf + v->sel_len, frag.str, frag.len);
    v->sel_len += frag.len;
    v->sel_buf[v->sel_len] = 0;
    if (frag.final) {
        if (v->osc52_allowed && v->sel_len)
            emit(v, HB_VT_EV_CLIPBOARD, 0, 0, v->sel_buf, NULL);
        v->sel_len = 0;
    }
    return 1;
}

static int sel_query(VTermSelectionMask mask, void *user)
{
    (void)mask;
    (void)user;
    return 1;   /* 不回显 query */
}

static const VTermSelectionCallbacks SEL = {
    .set = sel_set,
    .query = sel_query,
};

/* ------------------------- VTermState 回调 ------------------------- */

static bool row_style_matches(const row_t *r, const hb_vt *v)
{
    return r->ascii_prefix && r->ascii_style.attrs == v->pen.attrs &&
        r->ascii_style.hyperlink == v->current_link &&
        !memcmp(&r->ascii_style.fg, &v->pen.fg, sizeof v->pen.fg) &&
        !memcmp(&r->ascii_style.bg, &v->pen.bg, sizeof v->pen.bg);
}

static int cb_putglyph(VTermGlyphInfo *info, VTermPos pos, void *user)
{
    hb_vt *v = user;
    row_t *r;
    hb_cell *c;
    int col = pos.col, i, n;

    if (pos.row < 0 || pos.row >= v->rows || col < 0 || col >= v->cols)
        return 1;
    r = v->buf[pos.row];
    if (!r)
        return 1;
    if (col + (info->width > 1 ? info->width : 1) > r->cap) {
        row_ensure(r, col + (info->width > 1 ? info->width : 1));
        if (col >= r->cap)
            return 1;
    }

    /* 写入跨过 used → 先补 fill 空白保持 [0,used) 有效 */
    if (col > r->used)
        row_gap(v, r, col);
    bool simple = info->width == 1 && info->chars[0] && !info->chars[1];
#ifdef __APPLE__
    if (v->vt52_symbol) simple = false;
#endif
    bool same = simple && row_style_matches(r, v) && col <= r->ascii_prefix;
    if (same && col < r->ascii_prefix) {
        r->cells[col].chars[0] = info->chars[0];
        goto written;
    }
    int prefix = same ? r->ascii_prefix : 0;
    r->ascii_prefix = 0;

    /* 覆盖宽字符任一半 → 另一格变孤儿，清成空白 */
    if (col > 0 && col - 1 < r->used && r->cells[col - 1].width == 2)
        r->cells[col - 1] = blank_cell(v);
    if (col < r->used && r->cells[col].width == 2 && col + 1 < r->cap)
        r->cells[col + 1] = blank_cell(v);

    c = &r->cells[col];
    memset(c, 0, sizeof *c);
    n = 0;
    for (i = 0; info->chars[i] && n < HB_VT_MAX_CHARS; i++, n++)
        c->chars[n] = info->chars[i];
#ifdef __APPLE__
    /* The Mac legacy glyph variants use the U+F87F transcoding hint.
     * Keep the entire sequence in one VT cell, including the fraction slash. */
    unsigned char symbol = v->vt52_symbol;
    if (symbol >= 'c' && symbol <= 'e') {
        c->chars[0] = '3' + 2 * (symbol - 'c');
        c->chars[1] = 0x2044;
        c->chars[2] = 0xf87f;
    } else if (symbol == 'm' || symbol == 'o' || symbol == 'q' || symbol == 's') {
        c->chars[1] = 0xf87f;
    }
#endif
    c->width = (uint8_t)(info->width > 0 ? info->width : 1);
    c->attrs = v->pen.attrs;
    c->fg = v->pen.fg;
    c->bg = v->pen.bg;
    c->hyperlink = v->current_link;
    if (simple && (same || col == 0)) {
        r->ascii_prefix = prefix > col ? prefix : col + 1;
        r->ascii_style = *c;
    }

    if (info->width == 2 && col + 1 < v->cols && col + 1 < r->cap) {
        /* 尾随格自身可能曾是宽字符头 → 其尾随格成孤儿 */
        if (col + 2 < r->cap && r->cells[col + 1].width == 2)
            r->cells[col + 2] = blank_cell(v);
        memset(&r->cells[col + 1], 0, sizeof r->cells[col + 1]);
        r->cells[col + 1].width = 0;
        r->cells[col + 1].fg = v->pen.fg;
        r->cells[col + 1].bg = v->pen.bg;
        r->cells[col + 1].hyperlink = v->current_link;
    }

written:
    if (col + info->width > r->used)
        r->used = col + info->width;
    if (r->used > v->cols)
        r->used = v->cols;

    /* state 在 autowrap 时直接写 lineinfo.continuation（不经回调）。
     * 只有换行（wrap/linefeed 后写行变化）才可能动它，按行变化时同步一次。 */
    if (pos.row != v->pg_row) {
        const VTermLineInfo *li = vterm_state_get_lineinfo(v->state, pos.row);
        r->wrapped = li ? li->continuation != 0 : false;
        v->pg_row = pos.row;
    }
    return 1;
}

#ifdef VTERM_HARBOR_ASCII_RUN
/* The parser owns decoding, wrapping and cursor state. A span contains only
 * adjacent single-cell glyphs under one pen; repair wide-cell boundaries once. */
static int cb_ascii(const uint32_t *chars, size_t count, VTermPos pos, void *user)
{
    hb_vt *v = user;
    if (pos.row < 0 || pos.row >= v->rows || pos.col < 0 || pos.col >= v->cols ||
        count > (size_t)(v->cols - pos.col)) return 0;
    row_t *r = v->buf[pos.row];
    if (!r) return 0;
    int end = pos.col + (int)count;
    row_ensure(r, end);
    if (end > r->cap) return 0;
    if (pos.col > r->used) row_gap(v, r, pos.col);
    if (pos.col > 0 && pos.col - 1 < r->used && r->cells[pos.col - 1].width == 2)
        r->cells[pos.col - 1] = blank_cell(v);
    if (end <= r->used && r->cells[end - 1].width == 2 && end < r->cap)
        r->cells[end] = blank_cell(v);
    hb_cell cell = {0};
    cell.width = 1; cell.attrs = v->pen.attrs;
    cell.fg = v->pen.fg; cell.bg = v->pen.bg; cell.hyperlink = v->current_link;
    bool same = row_style_matches(r, v) && pos.col <= r->ascii_prefix;
    int prefix = same ? r->ascii_prefix : 0;
    size_t cached = same ? (size_t)(prefix - pos.col) : 0;
    if (cached > count) cached = count;
    for (size_t i = 0; i < cached; i++) r->cells[pos.col + i].chars[0] = chars[i];
    for (size_t i = cached; i < count; i++) {
        cell.chars[0] = chars[i]; r->cells[pos.col + i] = cell;
    }
    r->ascii_prefix = same || pos.col == 0 ? (prefix > end ? prefix : end) : 0;
    r->ascii_style = cell;
    if (end > r->used) r->used = end;
    if (r->used > v->cols) r->used = v->cols;
    if (pos.row != v->pg_row) {
        const VTermLineInfo *li = vterm_state_get_lineinfo(v->state, pos.row);
        r->wrapped = li ? li->continuation != 0 : false;
        v->pg_row = pos.row;
    }
    return 1;
}
#endif

static int cb_movecursor(VTermPos pos, VTermPos oldpos, int visible, void *user)
{
    (void)user;
    (void)pos; (void)oldpos; (void)visible;
    return 1;
}

/* 全宽竖滚：行指针旋转；主屏 start_row==0 时顶行移入 scrollback。 */
static void scroll_full(hb_vt *v, VTermRect rect, int downward)
{
    int s = rect.start_row, e = rect.end_row;
    int h, k, i;
    bool push;

    if (e > v->rows)
        e = v->rows;
    h = e - s;
    if (h <= 0)
        return;

    if (v->tmp_cap < v->rows) {
        row_t **nt = realloc(v->tmp, (size_t)v->rows * sizeof *nt);
        if (nt) {
            v->tmp = nt;
            v->tmp_cap = v->rows;
        }
    }

    if (downward > 0) {
        k = downward < h ? downward : h;
        push = (s == 0 && v->buf == v->prim);
        for (i = 0; i < k; i++)
            v->tmp[i] = v->buf[s + i];
        memmove(&v->buf[s], &v->buf[s + k], (size_t)(h - k) * sizeof *v->buf);
        for (i = 0; i < k; i++) {
            row_t *leaving = v->tmp[i];
            if (leaving) {
                if (push) {
                    /* 被推行是否软续到下一行 = 后继行的 continuation 标记 */
                    bool wn = (i + 1 < k)
                        ? (v->tmp[i + 1] && v->tmp[i + 1]->wrapped)
                        : (k < h && v->buf[s] && v->buf[s]->wrapped);
                    sb_push_row(v, leaving, wn);
                }
                /* 直接复用离开行作新空行：cells 还是热的 */
                row_blank(v, leaving);
            }
            v->buf[e - k + i] = leaving;
        }
    } else {
        k = -downward < h ? -downward : h;
        /* 向下滚：底行丢弃并复用为新空行 */
        for (i = 0; i < k; i++)
            v->tmp[i] = v->buf[e - 1 - i];
        memmove(&v->buf[s + k], &v->buf[s], (size_t)(h - k) * sizeof *v->buf);
        for (i = 0; i < k; i++) {
            row_t *b = v->tmp[i];
            if (b) {
                if (b->cap < v->cols)
                    row_ensure(b, v->cols);
                row_blank(v, b);
            }
            v->buf[s + i] = b;
        }
    }
}

/* 部分宽竖滚 / 横滚 / moverect 的按行 cell 拷贝。 */
static void cells_move(hb_vt *v, int dst_row, int dst_c0,
                       int src_row, int src_c0, int n)
{
    row_t *dr = v->buf[dst_row];
    row_t *sr = v->buf[src_row];
    if (n <= 0 || !dr || !sr)
        return;
    row_ensure(dr, dst_c0 + n);
    row_ensure(sr, src_c0 + n);
    if (dst_c0 + n > dr->cap)
        n = dr->cap - dst_c0;
    if (src_c0 + n > sr->cap)
        n = sr->cap - src_c0;
    if (n <= 0)
        return;
    /* src 超 used 的尾部是 fill 空白，先物化再拷贝（fill 即语义值） */
    if (src_c0 + n > sr->used)
        row_gap(v, sr, src_c0 + n);
    if (dst_c0 > dr->used)
        row_gap(v, dr, dst_c0);
    memmove(&dr->cells[dst_c0], &sr->cells[src_c0],
            (size_t)n * sizeof *dr->cells);
    dr->ascii_prefix = 0;
    if (dst_c0 + n > dr->used)
        dr->used = dst_c0 + n;
}

static int cb_scrollrect(VTermRect rect, int downward, int rightward,
                         void *user)
{
    hb_vt *v = user;
    int r;

    if (rect.start_row < 0)
        rect.start_row = 0;
    if (rect.end_row > v->rows)
        rect.end_row = v->rows;
    if (rect.start_col < 0)
        rect.start_col = 0;
    if (rect.end_col > v->cols)
        rect.end_col = v->cols;

    if (rightward == 0 &&
        rect.start_col == 0 && rect.end_col >= v->cols) {
        scroll_full(v, rect, downward);
        return 1;
    }

    if (rightward != 0) {
        /* 水平：每行内 [c0,c1) 平移，空出端填空白 */
        int c0 = rect.start_col, c1 = rect.end_col;
        int w = c1 - c0;
        int k = rightward < 0 ? -rightward : rightward;
        if (k > w)
            k = w;
        for (r = rect.start_row; r < rect.end_row; r++) {
            row_t *row = v->buf[r];
            if (!row)
                continue;
            row_ensure(row, c1);
            if (c1 > row->used)
                row_gap(v, row, c1);   /* 先物化 fill 空白，再整体平移 */
            if (rightward < 0) {   /* libvterm: 负 = 内容右移（ICH） */
                memmove(&row->cells[c0 + k], &row->cells[c0],
                        (size_t)(w - k) * sizeof *row->cells);
                fill_range(v, row, c0, c0 + k);
            } else {               /* 正 = 内容左移（DCH） */
                memmove(&row->cells[c0], &row->cells[c0 + k],
                        (size_t)(w - k) * sizeof *row->cells);
                fill_range(v, row, c1 - k, c1);
            }
            /* used 上估保持正确（区域内容仍在行内） */
            if (row->used > c0 && row->used < c1)
                row->used = c1;
        }
        return 1;
    }

    /* 部分宽度竖滚：逐行拷贝 [c0,c1)，空出区填空白 */
    {
        int c0 = rect.start_col, c1 = rect.end_col;
        int n = c1 - c0;
        int s = rect.start_row, e = rect.end_row;
        int h = e - s;
        int k = downward < 0 ? -downward : downward;
        if (k > h)
            k = h;
        if (downward > 0) {
            for (r = s; r < e - k; r++)
                cells_move(v, r, c0, r + k, c0, n);
            for (r = e - k; r < e; r++) {
                if (v->buf[r]) {
                    row_ensure(v->buf[r], c1);
                    fill_range(v, v->buf[r], c0, c1);
                }
            }
        } else {
            for (r = e - 1; r >= s + k; r--)
                cells_move(v, r, c0, r - k, c0, n);
            for (r = s; r < s + k; r++) {
                if (v->buf[r]) {
                    row_ensure(v->buf[r], c1);
                    fill_range(v, v->buf[r], c0, c1);
                }
            }
        }
    }
    return 1;
}

static int cb_moverect(VTermRect dest, VTermRect src, void *user)
{
    hb_vt *v = user;
    int n = src.end_col - src.start_col;
    int h = src.end_row - src.start_row;
    int dr = dest.start_row - src.start_row;
    int dc = dest.start_col - src.start_col;
    int i;

    if (dr > 0) {
        for (i = h - 1; i >= 0; i--)
            cells_move(v, src.start_row + i + dr, src.start_col + dc,
                       src.start_row + i, src.start_col, n);
    } else {
        for (i = 0; i < h; i++)
            cells_move(v, src.start_row + i + dr, src.start_col + dc,
                       src.start_row + i, src.start_col, n);
    }
    return 1;
}

static int cb_erase(VTermRect rect, int selective, void *user)
{
    hb_vt *v = user;
    int r;
    (void)selective; /* 不跟踪 protected，全部擦除 */

    if (rect.start_row < 0)
        rect.start_row = 0;
    if (rect.end_row > v->rows)
        rect.end_row = v->rows;

    for (r = rect.start_row; r < rect.end_row; r++) {
        row_t *row = v->buf[r];
        if (!row)
            continue;
        row_ensure(row, rect.end_col);
        fill_range(v, row, rect.start_col, rect.end_col);
    }
    /* state 在 end_col==cols 时直接清后续行的 continuation，镜像之 */
    if (rect.end_col == v->cols)
        for (r = rect.start_row + 1; r < rect.end_row + 1 && r < v->rows; r++)
            if (v->buf[r])
                v->buf[r]->wrapped = false;
    return 1;
}

static int cb_initpen(void *user)
{
    hb_vt *v = user;
    v->pen.attrs = 0;
    v->pen.fg.type = HB_COLOR_DEFAULT_FG;
    v->pen.fg.idx = v->pen.fg.r = v->pen.fg.g = v->pen.fg.b = 0;
    v->pen.bg.type = HB_COLOR_DEFAULT_BG;
    v->pen.bg.idx = v->pen.bg.r = v->pen.bg.g = v->pen.bg.b = 0;
    return 1;
}

static int cb_setpenattr(VTermAttr attr, VTermValue *val, void *user)
{
    hb_vt *v = user;
    switch (attr) {
    case VTERM_ATTR_BOLD:
        if (val->boolean) v->pen.attrs |= HB_ATTR_BOLD;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_BOLD;
        return 1;
    case VTERM_ATTR_UNDERLINE:
        v->pen.attrs &= (uint16_t)~(HB_ATTR_UNDERLINE | HB_ATTR_DUNDERLINE |
                                    HB_ATTR_CURLY);
        if (val->number == 1)      v->pen.attrs |= HB_ATTR_UNDERLINE;
        else if (val->number == 2) v->pen.attrs |= HB_ATTR_DUNDERLINE;
        else if (val->number >= 3) v->pen.attrs |= HB_ATTR_CURLY;
        return 1;
    case VTERM_ATTR_ITALIC:
        if (val->boolean) v->pen.attrs |= HB_ATTR_ITALIC;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_ITALIC;
        return 1;
    case VTERM_ATTR_BLINK:
        if (val->boolean) v->pen.attrs |= HB_ATTR_BLINK;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_BLINK;
        return 1;
    case VTERM_ATTR_REVERSE:
        if (val->boolean) v->pen.attrs |= HB_ATTR_REVERSE;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_REVERSE;
        return 1;
    case VTERM_ATTR_CONCEAL:
        if (val->boolean) v->pen.attrs |= HB_ATTR_CONCEAL;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_CONCEAL;
        return 1;
    case VTERM_ATTR_STRIKE:
        if (val->boolean) v->pen.attrs |= HB_ATTR_STRIKE;
        else              v->pen.attrs &= (uint16_t)~HB_ATTR_STRIKE;
        return 1;
    case VTERM_ATTR_FOREGROUND:
        v->pen.fg = conv_color(&val->color, true);
        return 1;
    case VTERM_ATTR_BACKGROUND:
        v->pen.bg = conv_color(&val->color, false);
        return 1;
    default:
        /* FONT/SMALL/BASELINE 忽略 */
        return 1;
    }
}

static int cb_settermprop(VTermProp prop, VTermValue *val, void *user)
{
    hb_vt *v = user;
    switch (prop) {
    case VTERM_PROP_TITLE:
        if (val->string.initial)
            v->tlen = 0;
        if (v->tlen + val->string.len + 1 > v->tcap) {
            size_t ncap = (v->tlen + val->string.len + 1) * 2 + 64;
            char *nb = realloc(v->tbuf, ncap);
            if (!nb)
                return 0;
            v->tbuf = nb;
            v->tcap = ncap;
        }
        if (val->string.str && val->string.len)
            memcpy(v->tbuf + v->tlen, val->string.str, val->string.len);
        v->tlen += val->string.len;
        v->tbuf[v->tlen] = 0;
        if (val->string.final) {
            free(v->title);
            v->title = hb__strndup(v->tbuf, v->tlen);
            emit(v, HB_VT_EV_TITLE, 0, 0, v->title, NULL);
        }
        return 1;
    case VTERM_PROP_ALTSCREEN:
        v->alt_active = val->boolean != 0;
        v->buf = v->alt_active ? v->alt : v->prim;
        /* state 会在返回后对新 alt 屏发整屏 erase（清屏语义自带） */
        emit(v, HB_VT_EV_ALTSCREEN, 0, v->alt_active, NULL, NULL);
        return 1;
    case VTERM_PROP_MOUSE:
        v->mouse_mode = val->number;
        return 1;
    case VTERM_PROP_CURSORVISIBLE:
        v->cursor_visible = val->boolean != 0;
        v->gen++;
        return 1;
    case VTERM_PROP_CURSORBLINK:
        v->cursor_blink = val->boolean != 0;
        return 1;
    case VTERM_PROP_CURSORSHAPE:
        v->cursor_shape = val->number;
        return 1;
    default:
        return 1;
    }
}

static int cb_bell(void *user)
{
    emit(user, HB_VT_EV_BELL, 0, 0, NULL, NULL);
    return 1;
}

static int cb_setlineinfo(int row, const VTermLineInfo *newinfo,
                          const VTermLineInfo *oldinfo, void *user)
{
    hb_vt *v = user;
    (void)oldinfo;
    if (row >= 0 && row < v->rows && v->buf[row])
        v->buf[row]->wrapped = newinfo->continuation != 0;
    return 1;
}

static int cb_sb_clear(void *user)
{
    hb_vt *v = user;
    sb_clear(v);
    v->gen++;
    return 1;
}

static bool row_is_blank(const row_t *row)
{
    if (!row)
        return true;
    for (int c = 0; c < row->used; c++)
        if (row->cells[c].chars[0])
            return false;
    return true;
}

/* Keep libvterm's wrap/line-mode metadata with the rows that actually moved. */
static void resize_lineinfo(VTermLineInfo **pinfo, int orows, int nrows, int shift)
{
    VTermLineInfo *info = *pinfo, *nl;
    if (!info || nrows == orows)
        return;
    if (shift < 0)
        memmove(info, info - shift, (size_t)nrows * sizeof *info);
    nl = realloc(info, (size_t)nrows * sizeof *nl);
    if (!nl)
        return;
    if (nrows > orows) {
        memmove(nl + shift, nl, (size_t)orows * sizeof *nl);
        memset(nl, 0, (size_t)shift * sizeof *nl);
        memset(nl + shift + orows, 0, (size_t)(nrows - orows - shift) * sizeof *nl);
    }
    *pinfo = nl;
}

/* 单缓冲行数变化（无 reflow，xterm 语义）。先裁掉光标下方的尾部空行，
 * 剩余需滚出的顶行才入主屏历史；增行时拉回历史。pos 也可指向后台主屏保存的光标。 */
static void resize_rows(hb_vt *v, row_t ***pbuf, int orows, int nrows,
                        bool can_sb, VTermPos *pos, VTermLineInfo **lineinfo)
{
    row_t **b = *pbuf;
    int i;

    if (nrows == orows)
        return;

    if (nrows < orows) {
        int drop = orows - nrows;
        int end = orows;
        while (drop > 0 && (!pos || end - 1 > pos->row) && row_is_blank(b[end - 1])) {
            row_free(b[--end]);
            drop--;
        }
        for (i = 0; i < drop; i++) {
            row_t *leaving = b[i];
            bool wn = (i + 1 < orows && b[i + 1]) ? b[i + 1]->wrapped : false;
            if (leaving) {
                if (can_sb)
                    sb_push_row(v, leaving, wn);
                row_free(leaving);
            }
        }
        memmove(&b[0], &b[drop], (size_t)nrows * sizeof *b);
        resize_lineinfo(lineinfo, orows, nrows, -drop);
        {
            row_t **nb = realloc(b, (size_t)nrows * sizeof *b);
            if (nb)
                b = nb;
        }
        if (pos) {
            pos->row -= drop;
            if (pos->row < 0)
                pos->row = 0;
        }
    } else {
        int added = nrows - orows;
        int pulled = 0;
        row_t **nb;
        /* libvterm 语义：拉回 min(added, sb_len) 行填充顶部（不按光标限） */
        if (can_sb)
            while (pulled < added && v->sb_len > pulled)
                pulled++;
        nb = realloc(b, (size_t)nrows * sizeof *b);
        if (nb)
            b = nb;
        memmove(&b[pulled], &b[0], (size_t)orows * sizeof *b);
        resize_lineinfo(lineinfo, orows, nrows, pulled);
        for (i = pulled - 1; i >= 0; i--) {
            b[i] = row_new(v->cols);
            if (b[i])
                sb_pop_row(v, b[i]);   /* 最新行放最底 */
        }
        if (pos)
            pos->row += pulled;
        for (i = pulled + orows; i < nrows; i++)
            b[i] = row_new(v->cols);
    }
    *pbuf = b;
}

static int cb_resize(int rows, int cols, VTermStateFields *fields, void *user)
{
    hb_vt *v = user;
    int orows = v->rows;

    if (cols > v->cols && v->sb_arena) {
        /* arena 保持 sb_cap × cols 的最坏容量 */
        size_t need = (size_t)v->sb_cap * (size_t)cols;
        if (need > v->sb_acap) {
            hb_cell *na = realloc(v->sb_arena, need * sizeof *na);
            if (na) {
                v->sb_arena = na;
                v->sb_acap = need;
            }
        }
    }
    v->cols = cols;

    VTermPos *primary = &fields->pos;
    if (v->alt_active) {
        primary = v->primary_saved ? &v->primary_cursor : NULL;
        if (primary && rows != orows)
            v->primary_resized = true;
    }
    resize_rows(v, &v->prim, orows, rows, true, primary, &fields->lineinfos[0]);
    resize_rows(v, &v->alt, orows, rows, false,
                v->alt_active ? &fields->pos : NULL, &fields->lineinfos[1]);

    v->rows = rows;
    v->buf = v->alt_active ? v->alt : v->prim;
    v->pg_row = -1;
    v->gen++;
    return 1;
}

static const VTermStateCallbacks ST = {
    .putglyph    = cb_putglyph,
    .movecursor  = cb_movecursor,
    .scrollrect  = cb_scrollrect,
    .moverect    = cb_moverect,
    .erase       = cb_erase,
    .initpen     = cb_initpen,
    .setpenattr  = cb_setpenattr,
    .settermprop = cb_settermprop,
    .bell        = cb_bell,
    .resize      = cb_resize,
    .setlineinfo = cb_setlineinfo,
    .sb_clear    = cb_sb_clear,
};

static void out_cb(const char *s, size_t len, void *user)
{
    hb_vt *v = user;
    if (v->out_fn)
        v->out_fn(s, len, v->out_ud);
}

/* ------------------------- ?2004 扫描 ------------------------- */

/* 简单流式 CSI 扫描：识别 ESC[? 数字(;数字)* [hl]，只关心 2004。 */
static void scan_byte(hb_vt *v, unsigned char ch)
{
    switch (v->scan) {
    case SCAN_TEXT:
        if (ch == 0x1b)
            v->scan = SCAN_ESC;
        else if (ch == 0x9b)
            v->scan = SCAN_CSI;
        return;
    case SCAN_ESC:
        if (ch == '[')
            v->scan = SCAN_CSI;
        else if (ch == '=') {          /* DECPAM：application keypad */
            v->app_keypad = true;
            v->scan = SCAN_TEXT;
        } else if (ch == '>') {        /* DECPNM */
            v->app_keypad = false;
            v->scan = SCAN_TEXT;
        } else
            v->scan = SCAN_TEXT;
        return;
    case SCAN_CSI:
        if (ch == '?') {
            v->scan = SCAN_PRIV;
            v->scan_num = 0;
            v->scan_have = false;
            v->scan_pend = 0;
        } else {
            v->scan = SCAN_TEXT;
        }
        return;
    case SCAN_PRIV:
        if (ch >= '0' && ch <= '9') {
            v->scan_num = v->scan_num * 10 + (ch - '0');
            v->scan_have = true;
            if (v->scan_num > 1000000)
                v->scan = SCAN_TEXT;
            return;
        }
        if (ch == ';') {
            if (v->scan_have) {
                if (v->scan_num == 1)      v->scan_pend |= 1;
                if (v->scan_num == 2004)   v->scan_pend |= 2;
            }
            v->scan_num = 0;
            v->scan_have = false;
            return;
        }
        if (ch == 'h' || ch == 'l') {
            if (v->scan_have) {
                if (v->scan_num == 1)      v->scan_pend |= 1;
                if (v->scan_num == 2004)   v->scan_pend |= 2;
            }
            if (v->scan_pend & 1) v->app_cursor = (ch == 'h');
            if (v->scan_pend & 2) v->bracketed_paste = (ch == 'h');
            v->scan = SCAN_TEXT;
            return;
        }
        v->scan = SCAN_TEXT;
        return;
    }
}

/* ------------------------- 构造/析构 ------------------------- */

hb_vt *hb_vt_new(int rows, int cols, int scrollback_lines)
{
    hb_vt *v = calloc(1, sizeof *v);
    int i;
    if (!v)
        return NULL;
    if (hb_core_init() != 0) {
        free(v);
        return NULL;
    }

    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&v->lock, &attr);
    pthread_mutexattr_destroy(&attr);

    v->rows = rows;
    v->cols = cols;
    v->sb_cap = scrollback_lines > 0 ? scrollback_lines : 1;
    v->sb = calloc((size_t)v->sb_cap, sizeof *v->sb);
    v->osc_cmd = -1;
    v->mouse_mode = 0;
    v->cursor_shape = VTERM_PROP_CURSORSHAPE_BLOCK;
    v->cursor_visible = true;
    v->pg_row = -1;

    v->prim = calloc((size_t)rows, sizeof *v->prim);
    v->alt = calloc((size_t)rows, sizeof *v->alt);
    if (!v->prim || !v->alt || !v->sb)
        goto fail;
    for (i = 0; i < rows; i++) {
        v->prim[i] = row_new(cols);
        v->alt[i] = row_new(cols);
        if (!v->prim[i] || !v->alt[i])
            goto fail;
    }
    v->buf = v->prim;

    /* scrollback 内容 arena：最坏 sb_cap × cols cells（追加式，热写）。
     * 分配失败仅降级为不存内容，不致命。 */
    v->sb_acap = (size_t)v->sb_cap * (size_t)(cols > 0 ? cols : 1);
    v->sb_arena = malloc(v->sb_acap * sizeof *v->sb_arena);
    if (!v->sb_arena)
        v->sb_acap = 0;

    v->vt = vterm_new(rows, cols);
    if (!v->vt)
        goto fail;
    vterm_set_utf8(v->vt, 1);
    vterm_output_set_callback(v->vt, out_cb, v);

    /* 只用 parser + state 层；绝不取 VTermScreen。 */
    v->state = vterm_obtain_state(v->vt);
    vterm_state_set_callbacks(v->state, &ST, v);
#ifdef VTERM_HARBOR_ASCII_RUN
    vterm_state_set_ascii_callback(v->state, cb_ascii, v);
#endif
    vterm_state_set_unrecognised_fallbacks(v->state, &FB, v);
    v->sel_vbuf = malloc(16 * 1024);
    vterm_state_set_selection_callbacks(v->state, &SEL, v,
                                        v->sel_vbuf,
                                        v->sel_vbuf ? 16 * 1024 : 0);
    vterm_state_reset(v->state, 1);
    return v;

fail:
    if (v->prim)
        for (i = 0; i < rows; i++)
            row_free(v->prim[i]);
    if (v->alt)
        for (i = 0; i < rows; i++)
            row_free(v->alt[i]);
    free(v->prim);
    free(v->alt);
    free(v->sb);
    if (v->vt)
        vterm_free(v->vt);
    pthread_mutex_destroy(&v->lock);
    free(v);
    return NULL;
}

void hb_vt_free(hb_vt *v)
{
    int i;
    if (!v)
        return;
    sb_clear(v);
    free(v->sb);
    free(v->sb_arena);
    if (v->prim)
        for (i = 0; i < v->rows; i++)
            row_free(v->prim[i]);
    if (v->alt)
        for (i = 0; i < v->rows; i++)
            row_free(v->alt[i]);
    free(v->prim);
    free(v->alt);
    free(v->tmp);
    free(v->osc_buf);
    free(v->sel_buf);
    free(v->sel_vbuf);
    free(v->tbuf);
    free(v->title);
    links_clear(v);
    if (v->vt)
        vterm_free(v->vt);
    pthread_mutex_destroy(&v->lock);
    free(v);
}

void hb_vt_set_output_fn(hb_vt *v, hb_vt_output_fn fn, void *ud)
{
    lock(v);
    v->out_fn = fn;
    v->out_ud = ud;
    unlock(v);
}

void hb_vt_set_event_fn(hb_vt *v, hb_vt_event_fn fn, void *ud)
{
    lock(v);
    v->ev_fn = fn;
    v->ev_ud = ud;
    unlock(v);
}

void hb_vt_set_osc52_allowed(hb_vt *v, bool allowed)
{
    lock(v);
    v->osc52_allowed = allowed;
    unlock(v);
}

/* ------------------------- feed/resize ------------------------- */

/* libvterm 0.3 chooses separate GL/UTF-8 decoders from the first text byte.
 * If an ASCII-led fragment ends inside a codepoint, its continuation can enter
 * the other decoder on the next write. Keep only valid incomplete suffixes so
 * neither decoder receives half a UTF-8 codepoint across our write boundary.
 * This is independent of OSC parsing and requires no allocation or full scan. */
static size_t utf8_partial_tail(const unsigned char *bytes, size_t len)
{
    size_t start, have;
    unsigned char lead;
    unsigned need;
    if (!len || bytes[len - 1] < 0x80)
        return 0;
    start = len - 1;
    while (start && (bytes[start] & 0xc0) == 0x80 && len - start < 4)
        start--;
    lead = bytes[start];
    need = lead >= 0xc2 && lead <= 0xdf ? 2 :
           lead >= 0xe0 && lead <= 0xef ? 3 :
           lead >= 0xf0 && lead <= 0xf4 ? 4 : 0;
    have = len - start;
    if (!need || have >= need)
        return 0;
    if (have > 1 && ((lead == 0xe0 && bytes[start + 1] < 0xa0) ||
                     (lead == 0xed && bytes[start + 1] > 0x9f) ||
                     (lead == 0xf0 && bytes[start + 1] < 0x90) ||
                     (lead == 0xf4 && bytes[start + 1] > 0x8f)))
        return 0;
    return have;
}

static void vt_write_complete(hb_vt *v, const char *bytes, size_t len)
{
    size_t tail = utf8_partial_tail((const unsigned char *)bytes, len);
    if (tail)
        memcpy(v->utf8_tail, bytes + len - tail, tail);
    v->utf8_tail_len = tail;
    if (len > tail)
        vterm_input_write(v->vt, bytes, len - tail);
}

static void vt_write_stream(hb_vt *v, const char *bytes, size_t len)
{
    while (v->utf8_tail_len && len) {
        char prefix[4];
        size_t saved = v->utf8_tail_len;
        unsigned char lead = v->utf8_tail[0];
        size_t need = lead < 0xe0 ? 2 : lead < 0xf0 ? 3 : 4;
        size_t take = need - saved;
        if (take > len)
            take = len;
        memcpy(prefix, v->utf8_tail, saved);
        memcpy(prefix + saved, bytes, take);
        vt_write_complete(v, prefix, saved + take);
        bytes += take;
        len -= take;
    }
    if (len)
        vt_write_complete(v, bytes, len);
}

enum { FAINT_ON = 1, FAINT_OFF, FAINT_SAVE, FAINT_RESTORE, FAINT_RESET, ALT_SAVE, ALT_RESTORE };
enum { COLS_80 = 10, COLS_132, ENTER_VT52, REPORT_PARAMS, REPORT_PARAMS_SOL,
       REPORT_ID, REPORT_CURSOR, IGNORE_CSI, DESIGNATE_ASCII, DESIGNATE_GRAPHICS };

static int faint_csi_action(hb_vt *v, unsigned char final)
{
    unsigned values[64];
    bool sub[64];
    size_t n = 0, p = 0;
    bool private = v->faint_len && v->faint_csi[0] == '?';
    if (final == 'c' && v->faint_len && v->faint_csi[0] == '=' &&
        (v->faint_len == 1 || (v->faint_len == 2 && v->faint_csi[1] == '0')))
        return REPORT_ID;
    if (final == 'p' && v->faint_len == 1 && v->faint_csi[0] == '!') {
        v->origin = false;
        v->margin_top = 0;
    }
    if (private) p++;
    do {
        unsigned value = 0;
        bool colon = false;
        if (n == sizeof values / sizeof *values) return 0;
        while (p < v->faint_len && v->faint_csi[p] != ';') {
            unsigned char c = (unsigned char)v->faint_csi[p++];
            if (c == ':') colon = true;
            else if (c < '0' || c > '9') return 0; /* leader/intermediate */
            else if (!colon && value <= 1000000) value = value * 10 + c - '0';
        }
        values[n] = value;
        sub[n++] = colon;
    } while (p++ < v->faint_len);
    if (private && (final == 'h' || final == 'l')) {
        int mode = 0;
        for (size_t i = 0; i < n; i++) {
            if (sub[i]) continue;
            if (values[i] == 6) v->origin = final == 'h';
            if (values[i] == 3) mode = final == 'h' ? COLS_132 : COLS_80;
            if (values[i] == 2 && final == 'l') mode = ENTER_VT52;
        }
        if (mode) return mode;
        for (size_t i = 0; i < n; i++)
            if (!sub[i] && values[i] == 1049)
                return final == 'h' ? ALT_SAVE : ALT_RESTORE;
            else if (!sub[i] && values[i] == 1048)
                return final == 'h' ? FAINT_SAVE : FAINT_RESTORE;
        return 0;
    }
    if (!private && final == 'r' && n <= 2 && !sub[0] && (n == 1 || !sub[1])) {
        int top = values[0] ? (int)values[0] : 1;
        int bottom = n == 2 && values[1] ? (int)values[1] : v->rows;
        /* DECSTBM requires at least two rows. Ignore invalid margins before
         * libvterm moves the cursor or starts scrolling a single line. */
        if (top >= bottom || bottom > v->rows) return IGNORE_CSI;
        v->margin_top = top - 1;
    }
    if (!private && n == 1 && !sub[0]) {
        if (final == 'x' && values[0] <= 1)
            return values[0] ? REPORT_PARAMS_SOL : REPORT_PARAMS;
        if (final == 'n' && values[0] == 6 && v->origin) return REPORT_CURSOR;
    }
    if (private || final != 'm') return 0;
    int action = 0;
    for (size_t i = 0; i < n; i++) {
        if (values[i] == 0 || values[i] == 22) action = FAINT_OFF;
        else if (values[i] == 2) action = FAINT_ON;
        else if (!sub[i] && (values[i] == 38 || values[i] == 48 || values[i] == 58)) {
            /* Semicolon colours consume mode plus channels. Colon colours
             * already occupy one group; 4:2 is underline, not faint. */
            if (i + 1 < n) {
                unsigned mode = values[i + 1];
                i += mode == 2 ? 4 : mode == 5 ? 2 : 1;
            }
        }
    }
    return action;
}

static int faint_byte(hb_vt *v, unsigned char c)
{
    if (c == 0x18 || c == 0x1a) { v->faint_scan = FAINT_TEXT; return 0; }
    if (c == 0 || c == 0x7f) return 0;
    if (v->faint_scan == FAINT_STRING || v->faint_scan == FAINT_ST) {
        if (c == '\a' || (v->faint_scan == FAINT_ST && c == '\\')) {
            v->faint_scan = FAINT_TEXT;
            return 0;
        }
        if (c == 0x1b) { v->faint_scan = FAINT_ST; return 0; }
        if (v->faint_scan == FAINT_STRING || c < 0x20) return 0;
        /* A non-ST escape cancels a control string in libvterm. */
        v->faint_scan = FAINT_ESC;
    } else if (c == 0x1b) { v->faint_scan = FAINT_ESC; return 0; }
    if (c < 0x20) return 0;
    switch (v->faint_scan) {
    case FAINT_ESC:
        v->faint_scan = FAINT_TEXT;
        if (c == '[') {
            v->faint_scan = FAINT_CSI;
            v->faint_len = 0; v->faint_bad = false;
        } else if (c == ']' || c == 'P' || c == 'X' || c == '^' || c == '_')
            v->faint_scan = FAINT_STRING;
        else if (c >= 0x20 && c <= 0x2f) {
            v->faint_scan = FAINT_INTERMED;
            v->designate = c >= '(' && c <= '+';
        }
        else if (c == '7') return FAINT_SAVE;
        else if (c == '8') return FAINT_RESTORE;
        else if (c == 'c') return FAINT_RESET;
        return 0;
    case FAINT_CSI:
        if (c >= 0x40 && c <= 0x7e) {
            v->faint_scan = FAINT_TEXT;
            return v->faint_bad ? 0 : faint_csi_action(v, c);
        }
        if (v->faint_len < sizeof v->faint_csi)
            v->faint_csi[v->faint_len++] = (char)c;
        else v->faint_bad = true;
        return 0;
    case FAINT_INTERMED:
        if (c < 0x30) { v->designate = false; return 0; }
        v->faint_scan = FAINT_TEXT;
        /* Alternate ROMs use the standard glyphs when no ROM is installed. */
        if (v->designate && c == '1') return DESIGNATE_ASCII;
#ifndef __APPLE__
        if (v->designate && c == '2') return DESIGNATE_GRAPHICS;
#endif
        return 0;
    default: return 0;
    }
}

static void vt_control(hb_vt *v, int action)
{
    char reply[64];
    VTermPos pos;
    switch (action) {
    case IGNORE_CSI:
        return;
    case COLS_80: case COLS_132:
        vterm_set_size(v->vt, v->rows, action == COLS_132 ? 132 : 80);
        v->margin_top = 0;
        vt_write_stream(v, "\033[r\033[2J\033[H", 10);
        return;
    case ENTER_VT52:
        v->vt52 = true;
        return;
    case REPORT_CURSOR:
        vterm_state_get_cursorpos(v->state, &pos);
        snprintf(reply, sizeof reply, "\033[%d;%dR",
                 pos.row >= v->margin_top ? pos.row - v->margin_top + 1 : 1, pos.col + 1);
        break;
    case REPORT_ID:
        strcpy(reply, "\033P!|00000000\033\\");
        break;
    default:
        snprintf(reply, sizeof reply, "\033[%d;1;1;112;112;1;0x", action == REPORT_PARAMS ? 2 : 3);
    }
    out_cb(reply, strlen(reply), v);
}

/* Translate VT52 addressing and graphics to the same grid as ANSI output. */
static void vt52_byte(hb_vt *v, unsigned char c)
{
    const char *seq = NULL;
    char cup[32];
    if (c == 0x1b) { v->vt52_step = 1; return; }
    if (c == 0x18 || c == 0x1a) { v->vt52_step = 0; return; }
    if (!v->vt52_step && v->vt52_graphics && c >= '^' && c <= '~') {
        /* VT52 uses a different ROM from VT100. Use single-cell Unicode
         * approximations for the numerator and paired scan-line glyphs. */
        static const char *const graphics[] = {
            " ", " ", " ", "█", "⅟", "³", "⁵", "⁷", "°", "±", "→", "…", "÷", "↓",
            "⎺", "⎺", "⎻", "⎻", "─", "─", "⎼", "⎼",
            "₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉", "¶"
        };
        seq = graphics[c - '^'];
#ifdef __APPLE__
        v->vt52_symbol = c;
#endif
        vt_write_stream(v, seq, strlen(seq));
#ifdef __APPLE__
        v->vt52_symbol = 0;
#endif
        return;
    }
    if (!v->vt52_step || c < 32) { vt_write_stream(v, (const char *)&c, 1); return; }
    if (v->vt52_step == 2) {
        v->vt52_row = c - 31;
        v->vt52_step = 3;
        return;
    }
    if (v->vt52_step == 3) {
        snprintf(cup, sizeof cup, "\033[%d;%dH", v->vt52_row, c - 31);
        seq = cup;
    } else switch (c) {
    case 'Y': v->vt52_step = 2; return;
    case 'A': seq = "\033[A"; break;
    case 'B': seq = "\033[B"; break;
    case 'C': seq = "\033[C"; break;
    case 'D': seq = "\033[D"; break;
    case 'F': v->vt52_graphics = true; break;
    case 'G': v->vt52_graphics = false; break;
    case 'H': seq = "\033[H"; break;
    case 'I': seq = "\033M"; break;
    case 'J': seq = "\033[J"; break;
    case 'K': seq = "\033[K"; break;
    case 'Z': out_cb("\033/Z", 3, v); break;
    case '=': seq = "\033="; break;
    case '>': seq = "\033>"; break;
    case '<': v->vt52 = v->vt52_graphics = false; seq = "\033(B"; break;
    }
    v->vt52_step = 0;
    if (seq) vt_write_stream(v, seq, strlen(seq));
}

static void vt_write_styled(hb_vt *v, const char *bytes, size_t len)
{
    size_t off = 0, i = 0;
    while (i < len) {
        if (v->vt52) {
            vt52_byte(v, (unsigned char)bytes[i++]);
            off = i;
            continue;
        }
        if (v->faint_scan == FAINT_TEXT) {
            const char *esc = memchr(bytes + i, 0x1b, len - i);
            if (!esc) break; /* ordinary output stays batched */
            i = (size_t)(esc - bytes);
        }
        int action = faint_byte(v, (unsigned char)bytes[i++]);
        if (!action) continue;
        /* A library-only control sequence can clear faint (reset), but cannot
         * turn this missing attribute on. Keep the usual SGR 0 fast path. */
        if (action == FAINT_OFF && !(v->pen.attrs & HB_ATTR_DIM)) continue;
        /* Apply only after the preceding glyphs/control sequence reached VT,
         * and before any following glyph: never pre-scan a batch into its pen. */
        if (action == DESIGNATE_ASCII || action == DESIGNATE_GRAPHICS) {
            vt_write_stream(v, bytes + off, i - off - 1);
            vt_write_stream(v, action == DESIGNATE_ASCII ? "B" : "0", 1);
            off = i;
            continue;
        }
        if (action >= REPORT_PARAMS) {
            /* Cancel the pending CSI so libvterm cannot send a second reply. */
            vt_write_stream(v, bytes + off, i - off - 1);
            vt_write_stream(v, "\030", 1);
        } else vt_write_stream(v, bytes + off, i - off);
        off = i;
        if (action >= COLS_80) { vt_control(v, action); continue; }
        if (action == ALT_SAVE) {
            vterm_state_get_cursorpos(v->state, &v->primary_cursor);
            v->primary_saved = v->alt_active;
            v->primary_resized = false;
            action = FAINT_SAVE;
        } else if (action == ALT_RESTORE) {
            /* libvterm resizes only the live cursor. Correct its 1049 restore
             * before processing any prompt bytes in this same input batch. */
            if (v->primary_saved && v->primary_resized && !v->alt_active) {
                char cup[48];
                int row = v->primary_cursor.row - (v->origin ? v->margin_top : 0);
                snprintf(cup, sizeof cup, "\033[%d;%dH", row < 0 ? 1 : row + 1,
                         v->primary_cursor.col + 1);
                vt_write_stream(v, cup, strlen(cup));
            }
            v->primary_saved = false;
            action = FAINT_RESTORE;
        }
        if (action == FAINT_RESET) { v->origin = false; v->margin_top = 0; v->primary_saved = false; }
        if (action == FAINT_RESET) { v->current_link = 0; v->faint_saved = false; }
        if (action == FAINT_SAVE) v->faint_saved = !!(v->pen.attrs & HB_ATTR_DIM);
        else if (action == FAINT_ON || (action == FAINT_RESTORE && v->faint_saved))
            v->pen.attrs |= HB_ATTR_DIM;
        else v->pen.attrs &= (uint16_t)~HB_ATTR_DIM;
    }
    if (off < len) vt_write_stream(v, bytes + off, len - off);
}

void hb_vt_feed(hb_vt *v, const char *bytes, size_t len)
{
    const unsigned char *p = (const unsigned char *)bytes;
    const unsigned char *end = p + len;
    lock(v);
    v->gen++;
    /* 只为 ?2004 侦测扫描转义序列：memchr 定位 ESC/C1，非私有 CSI 直接
     * 跳到终止字节，只有 "?" 开头的序列走状态机。 */
    while (v->scan != SCAN_TEXT && p < end)
        scan_byte(v, *p++);
    while (p < end) {
        const unsigned char *e = memchr(p, 0x1b, (size_t)(end - p));
        /* C1 CSI(0x9b) 只需在下个 ESC 之前找（这避免 memchr 扫到末尾形成 O(n^2)） */
        const unsigned char *lim = e ? e : end;
        const unsigned char *c = memchr(p, 0x9b, (size_t)(lim - p));
        const unsigned char *q = e ? e : c;
        const unsigned char *seq;
        int csi;
        if (!q)
            break;
        seq = q;
        if (*q == 0x1b) {
            q++;
            csi = (q < end && *q == '[');
            if (csi)
                q++;
        } else {
            q++;                    /* C1 CSI：参数直接跟在后面 */
            csi = 1;
        }
        if (!csi) {
            /* DECPAM/DECPNM（ESC=/ESC>）不走状态机也要跟踪 keypad 模式 */
            if (q < end && *q == '=')
                v->app_keypad = true;
            else if (q < end && *q == '>')
                v->app_keypad = false;
            p = q;                  /* 非 CSI 的 ESC 序列：略过 ESC 一字节 */
            continue;
        }
        if (q < end && *q == '?') {
            /* 私有 CSI：交给状态机直到收尾 */
            do {
                scan_byte(v, *seq);
                seq++;
            } while (seq < end && v->scan != SCAN_TEXT);
            p = seq;
        } else {
            /* 非私有序列：跳到 CSI 终止字节（0x40-0x7E） */
            while (q < end && !(*q >= 0x40 && *q <= 0x7e))
                q++;
            p = q < end ? q + 1 : end;
        }
    }
    /* Only the parser knows the active tab stops and double-width margin.
     * Preserve the actual motion without replacing printed spaces or glyphs. */
    while (len) {
        const char *tab = memchr(bytes, '\t', len);
        if (!tab) { vt_write_styled(v, bytes, len); break; }
        size_t before = (size_t)(tab - bytes);
        if (before) vt_write_styled(v, bytes, before);
        VTermPos from, to;
        vterm_state_get_cursorpos(v->state, &from);
        vt_write_styled(v, tab, 1);
        vterm_state_get_cursorpos(v->state, &to);
        int span = to.col - from.col;
        /* HT can clamp to the last column without reaching a tab stop.
         * Export that clipped movement as its actual number of spaces. */
        if (to.row == from.row && from.row >= 0 && from.row < v->rows &&
            from.col >= 0 && span > 0 && span <= UINT8_MAX && to.col < v->cols - 1) {
            row_t *r = v->buf[from.row];
            if (r) {
                row_ensure(r, to.col);
                if (r->cap >= to.col) {
                    row_gap(v, r, to.col);
                    int col = from.col;
                    while (col < to.col && r->cells[col].width == 1 &&
                           !r->cells[col].chars[0]) col++;
                    if (col == to.col) {
                        r->ascii_prefix = 0;
                        r->cells[from.col].tab_span = (uint8_t)span;
                    }
                }
            }
        }
        len -= before + 1;
        bytes = tab + 1;
    }
    unlock(v);
}

void hb_vt_resize(hb_vt *v, int rows, int cols)
{
    lock(v);
    vterm_set_size(v->vt, rows, cols);
    unlock(v);
}

void hb_vt_size(hb_vt *v, int *rows, int *cols)
{
    lock(v);
    if (rows) *rows = v->rows;
    if (cols) *cols = v->cols;
    unlock(v);
}

/* ------------------------- 读取 ------------------------- */

int hb_vt_scrollback_count(hb_vt *v)
{
    int n;
    lock(v);
    n = v->sb_len;
    unlock(v);
    return n;
}

uint64_t hb_vt_total_pushed(hb_vt *v)
{
    uint64_t n;
    lock(v);
    n = v->total_pushed;
    unlock(v);
    return n;
}

bool hb_vt_get_cell(hb_vt *v, int row, int col, hb_cell *out)
{
    lock(v);
    if (col < 0 || col >= v->cols)
        goto fail;
    if (row >= 0 && row < v->rows) {
        row_t *r = v->buf[row];
        if (!r)
            goto fail;
        if (col < r->used && col < r->cap)
            *out = r->cells[col];
        else {
            memset(out, 0, sizeof *out);
            out->width = 1;
            out->fg = r->fill_fg;
            out->bg = r->fill_bg;
        }
    } else if (row < 0 && row >= -v->sb_len) {
        const sb_line *l = sb_desc_at(v, row);
        if (col < l->n && v->sb_arena)
            *out = v->sb_arena[l->off + (size_t)col];
        else {
            memset(out, 0, sizeof *out);
            out->width = 1;
            out->fg = l->fg;
            out->bg = l->bg;
        }
    } else {
        goto fail;
    }
    unlock(v);
    return true;
fail:
    unlock(v);
    return false;
}

const char *hb_vt_hyperlink(hb_vt *v, int row, int col)
{
    hb_cell cell;
    if (!v) return NULL;
    lock(v);
    const char *uri = hb_vt_get_cell(v, row, col, &cell) ? link_uri(v, cell.hyperlink) : NULL;
    unlock(v);
    return uri;
}

bool hb_vt_copy_cells(hb_vt *v, int first_row, int rows, int cols,
                      hb_cell *out, size_t out_count)
{
    if (!v || !out || rows <= 0 || cols <= 0 || (size_t)rows > out_count / (size_t)cols)
        return false;
    lock(v);
    if (cols > v->cols || first_row < -v->sb_len ||
        (int64_t)first_row + rows > v->rows) {
        unlock(v); return false;
    }
    for (int index = 0; index < rows; index++) {
        int row = first_row + index, used;
        const hb_cell *cells;
        hb_color fg, bg;
        if (row < 0) {
            const sb_line *line = sb_desc_at(v, row);
            cells = v->sb_arena + line->off; used = line->n;
            fg = line->fg; bg = line->bg;
        } else {
            const row_t *line = v->buf[row];
            cells = line->cells; used = line->used;
            fg = line->fill_fg; bg = line->fill_bg;
        }
        int copy = used < cols ? used : cols;
        hb_cell *destination = out + (size_t)index * cols;
        if (copy) memcpy(destination, cells, (size_t)copy * sizeof(*destination));
        /* Match get_cell, including padding when copying snapshots. */
        for (int col = copy; col < cols; col++) {
            memset(&destination[col], 0, sizeof *destination);
            destination[col].width = 1;
            destination[col].fg = fg;
            destination[col].bg = bg;
        }
    }
    unlock(v);
    return true;
}

bool hb_vt_line_wrapped(hb_vt *v, int row)
{
    bool w = false;
    lock(v);
    if (row >= 0) {
        /* 本行软续到下一行 = 下一行的 continuation 标记（state 的 lineinfo
         * 是最新真值，含 autowrap 直写） */
        if (row + 1 < v->rows) {
            const VTermLineInfo *li = vterm_state_get_lineinfo(v->state, row + 1);
            w = li ? li->continuation != 0 : false;
        }
    } else if (row >= -v->sb_len) {
        int idx = (v->sb_start + v->sb_len + row) % v->sb_cap;
        w = v->sb[idx].wraps_next;
    }
    unlock(v);
    return w;
}

void hb_vt_cursor(hb_vt *v, int *row, int *col, bool *visible, bool *blink,
                  int *shape)
{
    VTermPos pos = {0, 0};
    lock(v);
    vterm_state_get_cursorpos(v->state, &pos);
    if (row) *row = pos.row;
    if (col) *col = pos.col;
    if (visible) *visible = v->cursor_visible;
    if (blink)   *blink = v->cursor_blink;
    if (shape)   *shape = v->cursor_shape;
    unlock(v);
}

bool hb_vt_altscreen(hb_vt *v)
{
    bool a;
    lock(v);
    a = v->alt_active;
    unlock(v);
    return a;
}

const char *hb_vt_title(hb_vt *v)
{
    return v ? v->title : NULL;
}

int hb_vt_mouse_mode(hb_vt *v)
{
    int m;
    lock(v);
    m = v->mouse_mode;
    unlock(v);
    return m;
}

bool hb_vt_bracketed_paste(hb_vt *v)
{
    bool b;
    lock(v);
    b = v->bracketed_paste;
    unlock(v);
    return b;
}

bool hb_vt_app_cursor(hb_vt *v)
{
    bool b;
    lock(v);
    b = v->app_cursor;
    unlock(v);
    return b;
}

bool hb_vt_app_keypad(hb_vt *v)
{
    bool b;
    lock(v);
    b = v->app_keypad;
    unlock(v);
    return b;
}

/* ------------------------- ANSI 快照（FR-12 §5） ------------------------- */

static size_t utf8_encode(uint32_t cp, char out[4]);

typedef struct {
    char  *buf;
    size_t len, cap;
    pen_t  pen;             /* 已发出的当前 pen */
    uint32_t link;
} sbuf;

static void sb_put(sbuf *b, const char *s, size_t n)
{
    if (b->len + n + 1 > b->cap) {
        size_t nc = b->cap ? b->cap : 4096;
        char *nb;
        while (b->len + n + 1 > nc)
            nc *= 2;
        nb = realloc(b->buf, nc);
        if (!nb)
            return;
        b->buf = nb;
        b->cap = nc;
    }
    memcpy(b->buf + b->len, s, n);
    b->len += n;
    b->buf[b->len] = 0;
}

static void sb_puts(sbuf *b, const char *s) { sb_put(b, s, strlen(s)); }

static void sb_fmt(sbuf *b, const char *fmt, int a, int c)
{
    char t[32];
    int n = snprintf(t, sizeof t, fmt, a, c);
    if (n > 0)
        sb_put(b, t, (size_t)n);
}

static bool pen_eq(const pen_t *a, const pen_t *b)
{
    return a->attrs == b->attrs &&
           a->fg.type == b->fg.type && a->fg.idx == b->fg.idx &&
           a->fg.r == b->fg.r && a->fg.g == b->fg.g && a->fg.b == b->fg.b &&
           a->bg.type == b->bg.type && a->bg.idx == b->bg.idx &&
           a->bg.r == b->bg.r && a->bg.g == b->bg.g && a->bg.b == b->bg.b;
}

/* 颜色 → SGR 参数段（如 "38;5;196" / "48;2;1;2;3"；默认色 → 空） */
static void sgr_color(char *out, int prefix, const hb_color *c)
{
    if (c->type == HB_COLOR_INDEXED)
        sprintf(out, "%d;5;%d", prefix, c->idx);
    else if (c->type == HB_COLOR_RGB)
        sprintf(out, "%d;2;%d;%d;%d", prefix, c->r, c->g, c->b);
    else
        out[0] = 0;
}

/* pen 变化时发完整 SGR：0m 复位后逐项设置（简单且确定） */
static void sgr_set(sbuf *b, const pen_t *p)
{
    char seg[192], col[40];
    size_t n = 0;
    if (pen_eq(&b->pen, p))
        return;
    memcpy(seg, "\x1b[0", 3);
    n = 3;
    if (p->attrs & HB_ATTR_BOLD)        seg[n++] = ';', seg[n++] = '1';
    if (p->attrs & HB_ATTR_DIM)         { seg[n++]=';'; seg[n++]='2'; }
    if (p->attrs & HB_ATTR_ITALIC)      { seg[n++]=';'; seg[n++]='3'; }
    if (p->attrs & HB_ATTR_UNDERLINE)   { seg[n++]=';'; seg[n++]='4'; }
    if (p->attrs & HB_ATTR_DUNDERLINE)  { memcpy(seg+n,";4:2",4); n+=4; }
    if (p->attrs & HB_ATTR_CURLY)       { memcpy(seg+n,";4:3",4); n+=4; }
    if (p->attrs & HB_ATTR_BLINK)       { seg[n++]=';'; seg[n++]='5'; }
    if (p->attrs & HB_ATTR_REVERSE)     { seg[n++]=';'; seg[n++]='7'; }
    if (p->attrs & HB_ATTR_CONCEAL)     { seg[n++]=';'; seg[n++]='8'; }
    if (p->attrs & HB_ATTR_STRIKE)      { seg[n++]=';'; seg[n++]='9'; }
    sgr_color(col, 38, &p->fg);
    if (col[0]) {
        size_t l = strlen(col);
        seg[n++] = ';';
        memcpy(seg + n, col, l);
        n += l;
    }
    sgr_color(col, 48, &p->bg);
    if (col[0]) {
        size_t l = strlen(col);
        seg[n++] = ';';
        memcpy(seg + n, col, l);
        n += l;
    }
    seg[n++] = 'm';
    sb_put(b, seg, n);
    b->pen = *p;
}

static pen_t cell_pen(const hb_cell *c)
{
    pen_t p;
    p.attrs = c->attrs;
    p.fg = c->fg;
    p.bg = c->bg;
    return p;
}

/* 输出一行 cells（含 SGR run、宽字符尾随跳过）。空白格用 ECH
 * （擦除为当前 pen 的空白）而不是写字面空格，保证回放侧 cell 仍
 * 为“未写入空白”（chars[0]==0）与源一致。 */
static void emit_link(sbuf *b, hb_vt *v, uint32_t id)
{
    if (b->link == id) return;
    const char *uri = link_uri(v, id);
    sb_puts(b, "\x1b]8;;");
    if (uri) sb_puts(b, uri);
    sb_puts(b, "\x1b\\");
    b->link = uri ? id : 0;
}

static void emit_cells(sbuf *b, hb_vt *v, const hb_cell *cells, int n)
{
    int i;
    for (i = 0; i < n; i++) {
        const hb_cell *c = &cells[i];
        pen_t p;
        int k;
        if (c->width == 0)
            continue;                  /* 宽字符尾随格 */
        emit_link(b, v, c->hyperlink);
        p = cell_pen(c);
        if (c->chars[0] == 0) {
            int run = 1;
            pen_t pp;
            /* 连续同 pen 的空白合并成一次 ECH */
            while (i + run < n &&
                   cells[i + run].width != 0 &&
                   cells[i + run].chars[0] == 0 &&
                   (pp = cell_pen(&cells[i + run]), pen_eq(&pp, &p)))
                run++;
            sgr_set(b, &p);
            /* ECH 以当前 pen 擦成空白（不移动光标），再 CUF 跳过 */
            sb_fmt(b, "\x1b[%dX\x1b[%dC", run, run);
            i += run - 1;
            continue;
        }
        sgr_set(b, &p);
        {
            char enc[4 * HB_VT_MAX_CHARS];
            size_t l = 0;
            for (k = 0; k < HB_VT_MAX_CHARS && c->chars[k]; k++)
                l += utf8_encode(c->chars[k], enc + l);
            sb_put(b, enc, l);
        }
    }
    emit_link(b, v, 0);
}

/* 把一屏绘制进流：每行 CUP 定位 + cells；wrapped 行不加 CUP 让其续行 */
static void emit_screen(sbuf *b, hb_vt *v, row_t **screen)
{
    int r;
    for (r = 0; r < v->rows; r++) {
        row_t *row = screen[r];
        if (r == 0 || !row || !row->wrapped) {
            /* wrapped 行是上一行的软续行：不加 CUP，内容直接续写 */
            sb_fmt(b, "\x1b[%d;1H", r + 1, 0);
        }
        if (row) {
            emit_cells(b, v, row->cells, row->used);
            /* 下一行是本行的软续行 → 本行必须写满 cols 才触发 autowrap */
            if (r + 1 < v->rows && screen[r + 1] &&
                screen[r + 1]->wrapped && row->used < v->cols) {
                pen_t fp;
                int pad;
                fp.attrs = 0;
                fp.fg = row->fill_fg;
                fp.bg = row->fill_bg;
                sgr_set(b, &fp);
                for (pad = row->used; pad < v->cols; pad++)
                    sb_put(b, " ", 1);
            }
        }
    }
}

void hb_vt_snapshot_ansi(hb_vt *v, int max_scrollback, char **out, size_t *len)
{
    sbuf b = {0};
    int i, nlines, first, r, c, shape;
    bool vis, bl;
    VTermPos pos = {0, 0};

    *out = NULL;
    *len = 0;
    lock(v);

    memset(&b.pen, 0, sizeof b.pen);
    b.pen.fg.type = HB_COLOR_DEFAULT_FG;
    b.pen.bg.type = HB_COLOR_DEFAULT_BG;

    /* ---- scrollback 尾部：最旧→最新；wrapped 行无换行让回放自然续行 ---- */
    nlines = v->sb_len < max_scrollback ? v->sb_len : max_scrollback;
    first = v->sb_len - nlines;           /* ring 中跳过最旧的 */
    for (i = 0; i < nlines; i++) {
        int idx = (v->sb_start + first + i) % v->sb_cap;
        const sb_line *l = &v->sb[idx];
        emit_cells(&b, v, v->sb_arena + l->off, l->n);
        if (l->wraps_next) {
            /* 满宽才续行：不足则以 fill 色补空格到 cols 触发 autowrap */
            pen_t fp;
            int pad;
            fp.attrs = 0;
            fp.fg = l->fg;
            fp.bg = l->bg;
            sgr_set(&b, &fp);
            for (pad = l->n; pad < v->cols; pad++)
                sb_put(&b, " ", 1);
        } else {
            sb_put(&b, "\r\n", 2);
        }
    }
    /* A final soft-wrapped history row leaves autowrap pending. Materialize
     * its continuation before CR/LF filler cancels that pending wrap, or the
     * replay loses one history row when the visible screen is redrawn. */
    if (nlines && v->sb[(v->sb_start + v->sb_len - 1) % v->sb_cap].wraps_next)
        sb_put(&b, " ", 1);
    /* 补 rows-1 个换行：光标从 row0 出发，到行底之前不产生 scroll；
     * 之后每个 \r\n 推一行 → 恰好 nlines 行滚入 scrollback，余下的
     * 空行留在屏上被 2J 清掉。 */
    if (nlines)
        for (i = 0; i + 1 < v->rows; i++)
            sb_put(&b, "\r\n", 2);

    /* ---- 可见屏：清屏后逐行 ---- */
    sb_puts(&b, "\x1b[H\x1b[2J");
    emit_screen(&b, v, v->prim);
    if (v->alt_active) {
        sb_puts(&b, "\x1b[?1049h");
        emit_screen(&b, v, v->alt);
    }

    /* ---- 模式（影响输入编码的） ---- */
    sb_puts(&b, v->app_cursor ? "\x1b[?1h" : "\x1b[?1l");
    sb_puts(&b, v->app_keypad ? "\x1b=" : "\x1b>");
    sb_puts(&b, v->bracketed_paste ? "\x1b[?2004h" : "\x1b[?2004l");
    if (v->mouse_mode == 1)      sb_puts(&b, "\x1b[?1000h");
    else if (v->mouse_mode == 2) sb_puts(&b, "\x1b[?1002h");
    else if (v->mouse_mode == 3) sb_puts(&b, "\x1b[?1003h");
    else                         sb_puts(&b, "\x1b[?1000l\x1b[?1002l\x1b[?1003l");

    /* ---- 光标 ---- */
    vterm_state_get_cursorpos(v->state, &pos);
    r = pos.row; c = pos.col; vis = v->cursor_visible;
    bl = v->cursor_blink; shape = v->cursor_shape;
    sb_fmt(&b, "\x1b[%d;%dH", r + 1, c + 1);
    sb_puts(&b, vis ? "\x1b[?25h" : "\x1b[?25l");
    {
        /* DECSCUSR：奇数=闪烁；1/2 块 3/4 下划线 5/6 竖条 */
        int base = shape == VTERM_PROP_CURSORSHAPE_UNDERLINE ? 3
                 : shape == VTERM_PROP_CURSORSHAPE_BAR_LEFT  ? 5 : 1;
        sb_fmt(&b, "\x1b[%d q", bl ? base : base + 1, 0);
    }

    /* The last painted cell can use a different pen from the live cursor.
     * Subsequent raw output must inherit the actual current attributes. */
    sgr_set(&b, &v->pen);
    emit_link(&b, v, v->current_link);
    unlock(v);
    *out = b.buf;
    *len = b.len;
}

uint64_t hb_vt_generation(hb_vt *v)
{
    uint64_t g;
    lock(v);
    g = v->gen;
    unlock(v);
    return g;
}

void hb_vt_clear_scrollback(hb_vt *v)
{
    lock(v);
    sb_clear(v);
    v->gen++;
    unlock(v);
}

void hb_vt_hard_reset(hb_vt *v)
{
    int i;
    if (!v)
        return;
    lock(v);
    v->utf8_tail_len = 0;
    v->faint_scan = FAINT_TEXT;
    v->origin = v->vt52 = v->vt52_graphics = false;
    v->margin_top = v->vt52_step = 0;
    v->faint_saved = false;
    links_clear(v);
    vterm_state_reset(v->state, 1);
    for (i = 0; i < v->rows; i++) {
        row_blank(v, v->prim[i]);
        row_blank(v, v->alt[i]);
    }
    v->buf = v->prim;
    v->alt_active = false;
    v->primary_saved = false;
    sb_clear(v);
    v->total_pushed = 0;
    memset(&v->pen, 0, sizeof v->pen);
    v->pen.fg.type = HB_COLOR_DEFAULT_FG;
    v->pen.bg.type = HB_COLOR_DEFAULT_BG;
    v->pg_row = -1;
    v->mouse_mode = 0;
    v->cursor_shape = VTERM_PROP_CURSORSHAPE_BLOCK;
    v->cursor_visible = true;
    v->cursor_blink = false;
    v->bracketed_paste = false;
    v->app_cursor = false;
    v->app_keypad = false;
    v->scan = SCAN_TEXT;
    v->scan_pend = 0;
    v->scan_have = false;
    v->gen++;
    unlock(v);
}

void hb_vt_reset_for_reuse(hb_vt *v)
{
    if (!v)
        return;
    lock(v);
    v->utf8_tail_len = 0;
    v->faint_scan = FAINT_TEXT;
    v->faint_len = 0;
    v->faint_bad = false;
    v->faint_saved = false;
    v->origin = v->vt52 = v->vt52_graphics = false;
    v->margin_top = v->vt52_step = 0;
    v->designate = false;
    v->scan = SCAN_TEXT;
    v->scan_pend = 0;
    v->scan_have = false;
    if (v->alt_active)
        hb_vt_feed(v, "\x1b[?1049l", 8);
    vterm_state_reset(v->state, 0);
    hb_vt_feed(v, "\x1b[?1006l", 8);
    v->alt_active = false;
    v->primary_saved = false;
    v->buf = v->prim;
    v->mouse_mode = 0;
    v->bracketed_paste = false;
    v->app_cursor = false;
    v->app_keypad = false;
    v->pg_row = -1;
    v->gen++;
    unlock(v);
}

/* ------------------------- 输入 ------------------------- */

static VTermKey map_key(hb_key k)
{
    switch (k) {
    case HB_KEY_ENTER:     return VTERM_KEY_ENTER;
    case HB_KEY_TAB:       return VTERM_KEY_TAB;
    case HB_KEY_BACKSPACE: return VTERM_KEY_BACKSPACE;
    case HB_KEY_ESCAPE:    return VTERM_KEY_ESCAPE;
    case HB_KEY_UP:        return VTERM_KEY_UP;
    case HB_KEY_DOWN:      return VTERM_KEY_DOWN;
    case HB_KEY_LEFT:      return VTERM_KEY_LEFT;
    case HB_KEY_RIGHT:     return VTERM_KEY_RIGHT;
    case HB_KEY_INS:       return VTERM_KEY_INS;
    case HB_KEY_DEL:       return VTERM_KEY_DEL;
    case HB_KEY_HOME:      return VTERM_KEY_HOME;
    case HB_KEY_END:       return VTERM_KEY_END;
    case HB_KEY_PAGEUP:    return VTERM_KEY_PAGEUP;
    case HB_KEY_PAGEDOWN:  return VTERM_KEY_PAGEDOWN;
    default:
        if (k >= HB_KEY_F1 && k <= HB_KEY_F1 + 11)
            return VTERM_KEY_FUNCTION((int)(k - HB_KEY_F1) + 1);
        if (k >= HB_KEY_KP_0 && k <= HB_KEY_KP_0 + 9)
            return (VTermKey)(VTERM_KEY_KP_0 + (int)(k - HB_KEY_KP_0));
        return VTERM_KEY_NONE;
    }
}

void hb_vt_key(hb_vt *v, hb_key key, int mods)
{
    VTermKey vk = map_key(key);
    if (vk == VTERM_KEY_NONE)
        return;
    lock(v);
    char final = 0;
    if (v->vt52 && !mods) {
        switch (key) {
        case HB_KEY_UP:    final = 'A'; break;
        case HB_KEY_DOWN:  final = 'B'; break;
        case HB_KEY_RIGHT: final = 'C'; break;
        case HB_KEY_LEFT:  final = 'D'; break;
        default:
            if (key >= HB_KEY_F1 && key < HB_KEY_F1 + 4)
                final = (char)('P' + key - HB_KEY_F1);
        }
    }
    if (final) {
        const char seq[] = { '\033', final };
        out_cb(seq, sizeof seq, v);
    } else {
        vterm_keyboard_key(v->vt, vk, (VTermModifier)mods);
    }
    unlock(v);
}

void hb_vt_unichar(hb_vt *v, uint32_t c, int mods)
{
    lock(v);
    vterm_keyboard_unichar(v->vt, c, (VTermModifier)mods);
    unlock(v);
}

void hb_vt_paste(hb_vt *v, const char *utf8)
{
    lock(v);
    if (v->bracketed_paste)
        vterm_keyboard_start_paste(v->vt);
    if (v->out_fn && utf8)
        v->out_fn(utf8, strlen(utf8), v->out_ud);
    if (v->bracketed_paste)
        vterm_keyboard_end_paste(v->vt);
    unlock(v);
}

typedef struct {
    char *bytes;
    size_t len, cap;
    bool failed;
} input_encoding;

static void encode_output(const char *bytes, size_t len, void *ud)
{
    input_encoding *out = ud;
    if (out->failed) return;
    if (len > out->cap - out->len) { out->failed = true; return; }
    memcpy(out->bytes + out->len, bytes, len);
    out->len += len;
}

bool hb_vt_encode_input(hb_vt *v, const hb_input_event *events, size_t count,
                        char **out, size_t *len)
{
    if (out) *out = NULL;
    if (len) *len = 0;
    if (!v || !events || !count || count > HB_INPUT_ENCODE_LIMIT || !out || !len)
        return false;
    size_t capacity = 0;
    for (size_t i = 0; i < count; i++) {
        const hb_input_event *e = &events[i];
        size_t cost;
        switch (e->kind) {
        case HB_INPUT_EVENT_RAW:
        case HB_INPUT_EVENT_PASTE:
            if (!e->bytes || !e->len || e->len > HB_INPUT_ENCODE_LIMIT) return false;
            cost = e->len + (e->kind == HB_INPUT_EVENT_PASTE ? 12 : 0);
            break;
        case HB_INPUT_EVENT_KEY:
            if (map_key(e->key) == VTERM_KEY_NONE) return false;
            cost = 64;
            break;
        case HB_INPUT_EVENT_UNICHAR:
            if (e->unichar > 0x10ffff ||
                (e->unichar >= 0xd800 && e->unichar <= 0xdfff)) return false;
            cost = 8;
            break;
        default: return false;
        }
        if ((e->kind == HB_INPUT_EVENT_KEY || e->kind == HB_INPUT_EVENT_UNICHAR) &&
            (e->mods & ~(HB_MOD_SHIFT | HB_MOD_ALT | HB_MOD_CTRL))) return false;
        if (cost > HB_INPUT_ENCODE_LIMIT - capacity) return false;
        capacity += cost;
    }
    input_encoding encoded = { .bytes = sodium_malloc(capacity + 1), .cap = capacity };
    if (!encoded.bytes) return false;
    lock(v);
    hb_vt_output_fn saved_fn = v->out_fn;
    void *saved_ud = v->out_ud;
    v->out_fn = encode_output; v->out_ud = &encoded;
    for (size_t i = 0; i < count && !encoded.failed; i++) {
        const hb_input_event *e = &events[i];
        switch (e->kind) {
        case HB_INPUT_EVENT_KEY: hb_vt_key(v, e->key, e->mods); break;
        case HB_INPUT_EVENT_UNICHAR: hb_vt_unichar(v, e->unichar, e->mods); break;
        case HB_INPUT_EVENT_PASTE:
            if (v->bracketed_paste) vterm_keyboard_start_paste(v->vt);
            encode_output(e->bytes, e->len, &encoded);
            if (v->bracketed_paste) vterm_keyboard_end_paste(v->vt);
            break;
        case HB_INPUT_EVENT_RAW: encode_output(e->bytes, e->len, &encoded); break;
        }
    }
    v->out_fn = saved_fn; v->out_ud = saved_ud;
    unlock(v);
    if (encoded.failed || !encoded.len) { sodium_free(encoded.bytes); return false; }
    encoded.bytes[encoded.len] = 0;
    *out = encoded.bytes; *len = encoded.len;
    return true;
}

void hb_vt_mouse(hb_vt *v, int row, int col, int button, bool pressed, int mods)
{
    lock(v);
    /* button 事件使用最近上报的坐标：先 move 再按 */
    vterm_mouse_move(v->vt, row, col, (VTermModifier)mods);
    if (button > 0)
        vterm_mouse_button(v->vt, button, pressed, (VTermModifier)mods);
    unlock(v);
}

void hb_vt_focus(hb_vt *v, bool in)
{
    lock(v);
    if (in)
        vterm_state_focus_in(v->state);
    else
        vterm_state_focus_out(v->state);
    unlock(v);
}

/* ------------------------- 文本提取 ------------------------- */

static size_t utf8_encode(uint32_t cp, char out[4])
{
    if (cp < 0x80) {
        out[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        out[0] = (char)(0xc0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3f));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xe0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3f));
        out[2] = (char)(0x80 | (cp & 0x3f));
        return 3;
    }
    out[0] = (char)(0xf0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3f));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3f));
    out[3] = (char)(0x80 | (cp & 0x3f));
    return 4;
}

static uint32_t cell_cp(const hb_cell *c)
{
    return c->chars[0] ? c->chars[0] : ' ';
}

/* 把一行 [c0,c1) 追加到 buf；hard 边界（非 wrap）先去尾部空白。返回新 len。 */
static size_t append_line(hb_vt *v, int row, int c0, int c1,
                          char *buf, size_t len, bool hard)
{
    int e = c1;
    hb_cell c;
    if (hard) {
        while (e > c0) {
            if (!hb_vt_get_cell(v, row, e - 1, &c))
                break;
            if (c.width && (cell_cp(&c) != ' ' || c.chars[1]))
                break;
            e--;
        }
    }
    for (int i = c0; i < e; i++) {
        if (!hb_vt_get_cell(v, row, i, &c) || (c.width && !c.chars[0])) {
            buf[len++] = ' ';
            continue;
        }
        /* A wide glyph's trailing cell has no text of its own. Preserve all
         * stored combining codepoints on the leading cell when copying. */
        if (!c.width)
            continue;
        for (int j = 0; j < HB_VT_MAX_CHARS && c.chars[j]; j++) {
            char enc[4];
            size_t n = utf8_encode(c.chars[j], enc);
            memcpy(buf + len, enc, n);
            len += n;
        }
    }
    return len;
}

char *hb_vt_get_text(hb_vt *v, int r0, int c0, int r1, int c1, bool block)
{
    char *buf;
    size_t len = 0;
    int r;

    lock(v);
    /* 每 cell 最多 HB_VT_MAX_CHARS 个码点，各占最多 4 UTF-8 字节。 */
    {
        int lines = (r1 - r0) + 1;
        if (lines < 1)
            lines = 1;
        buf = malloc(((size_t)v->cols * HB_VT_MAX_CHARS * 4 + 2) * (size_t)lines + 1);
    }
    if (!buf) {
        unlock(v);
        return NULL;
    }

    for (r = r0; r <= r1; r++) {
        bool wrapped;
        int sc, ec;
        if (block) {
            len = append_line(v, r, c0, c1, buf, len, true);
            if (r < r1)
                buf[len++] = '\n';
            continue;
        }
        wrapped = hb_vt_line_wrapped(v, r);
        sc = (r == r0) ? c0 : 0;
        ec = (r == r1) ? c1 : v->cols;
        len = append_line(v, r, sc, ec, buf, len, !wrapped);
        if (!wrapped && r < r1)
            buf[len++] = '\n';
    }
    buf[len] = 0;
    unlock(v);
    return buf;
}

/* ------------------------- 搜索 ------------------------- */

static uint32_t fold_cp(uint32_t cp, bool ci)
{
    if (ci && cp >= 'A' && cp <= 'Z')
        return cp + 32;
    return cp;
}

/* One word per display cell. Zero marks a wide continuation. Only cells
 * with combining characters need a separate, immutable codepoint sequence. */
#define SEARCH_CLUSTER UINT32_C(0x80000000)
typedef struct { uint32_t chars[HB_VT_MAX_CHARS]; } search_cluster;
struct hb_vt_search_snapshot {
    hb_vt_search_info info;
    search_cluster *clusters;
    uint32_t cells[];
};

hb_vt_search_snapshot *hb_vt_search_snapshot_new(hb_vt *v, hb_vt_search_info *info)
{
    hb_vt_search_snapshot *snapshot;
    if (!v) return NULL;
    lock(v);
    size_t rows = (size_t)v->sb_len + (size_t)v->rows;
    if (rows > INT_MAX || v->cols <= 0 ||
        rows > (SIZE_MAX - sizeof(*snapshot)) / sizeof(uint32_t) / (size_t)v->cols) {
        unlock(v); return NULL;
    }
    snapshot = malloc(sizeof(*snapshot) + rows * (size_t)v->cols * sizeof(uint32_t));
    if (!snapshot) { unlock(v); return NULL; }
    size_t count = 0, capacity = 0;
    snapshot->clusters = NULL;
    snapshot->info = (hb_vt_search_info) {
        .generation = v->gen, .total_pushed = v->total_pushed,
        .first_row = -v->sb_len, .rows = (int)rows, .cols = v->cols,
        .altscreen = v->alt_active
    };
    for (int row = -v->sb_len; row < v->rows; row++) {
        const hb_cell *cells;
        int used;
        if (row < 0) {
            const sb_line *line = sb_desc_at(v, row);
            cells = v->sb_arena + line->off; used = line->n;
        } else {
            const row_t *line = v->buf[row];
            cells = line->cells; used = line->used;
        }
        uint32_t *destination = snapshot->cells + (size_t)(row + v->sb_len) * v->cols;
        for (int col = 0; col < v->cols; col++) {
            if (col >= used) destination[col] = ' ';
            else if (!cells[col].width) destination[col] = 0;
            else if (!cells[col].chars[1]) destination[col] = cell_cp(&cells[col]);
            else {
                if (count == capacity) {
                    size_t next = capacity ? capacity * 2 : 16;
                    if (next > SEARCH_CLUSTER || next > SIZE_MAX / sizeof(search_cluster))
                        goto failed;
                    search_cluster *grown = realloc(snapshot->clusters, next * sizeof *grown);
                    if (!grown) goto failed;
                    snapshot->clusters = grown;
                    capacity = next;
                }
                memcpy(snapshot->clusters[count].chars, cells[col].chars, sizeof cells[col].chars);
                destination[col] = SEARCH_CLUSTER | (uint32_t)count++;
            }
        }
    }
    if (info) *info = snapshot->info;
    unlock(v);
    return snapshot;
failed:
    unlock(v);
    hb_vt_search_snapshot_free(snapshot);
    return NULL;
}

void hb_vt_search_snapshot_free(hb_vt_search_snapshot *snapshot)
{
    if (snapshot) free(snapshot->clusters);
    free(snapshot);
}

size_t hb_vt_search_snapshot_find(const hb_vt_search_snapshot *snapshot, const char *needle, bool case_insensitive,
                    hb_vt_match **out)
{
    uint32_t npat[256];
    size_t nlen = 0;
    hb_vt_match *res = NULL;
    size_t nres = 0, cap = 0;
    int r;

    *out = NULL;
    if (!snapshot || !needle) return 0;
    /* 解码 needle → codepoints（只取前 256 个） */
    {
        const unsigned char *p = (const unsigned char *)needle;
        while (*p && nlen < 256) {
            uint32_t cp;
            if (*p < 0x80) cp = *p++;
            else if ((*p & 0xe0) == 0xc0 && p[1]) { cp = (*p & 0x1f) << 6 | (p[1] & 0x3f); p += 2; }
            else if ((*p & 0xf0) == 0xe0 && p[1] && p[2]) { cp = (*p & 0x0f) << 12 | (p[1] & 0x3f) << 6 | (p[2] & 0x3f); p += 3; }
            else if ((*p & 0xf8) == 0xf0 && p[1] && p[2] && p[3]) { cp = (*p & 0x07) << 18 | (p[1] & 0x3f) << 12 | (p[2] & 0x3f) << 6 | (p[3] & 0x3f); p += 4; }
            else { p++; continue; }
            npat[nlen++] = fold_cp(cp, case_insensitive);
        }
    }
    if (nlen == 0) {
        return 0;
    }

    for (r = 0; r < snapshot->info.rows; r++) {
        int col = 0;
        const uint32_t *row = snapshot->cells + (size_t)r * snapshot->info.cols;
        while (col < snapshot->info.cols) {
            size_t k = 0;
            int end = col;
            bool match = true;
            while (k < nlen && end < snapshot->info.cols) {
                uint32_t cell = row[end];
                if (!cell) break;
                const uint32_t *chars = &cell;
                int limit = 1;
                if (cell & SEARCH_CLUSTER) {
                    chars = snapshot->clusters[cell & ~SEARCH_CLUSTER].chars;
                    limit = HB_VT_MAX_CHARS;
                }
                for (int j = 0; j < limit && chars[j] && k < nlen; j++) {
                    if (fold_cp(chars[j], case_insensitive) != npat[k++]) {
                        match = false;
                        break;
                    }
                }
                if (!match) break;
                end++;
                if (end < snapshot->info.cols && !row[end]) end++;
            }
            if (match && k == nlen) {
                if (nres == cap) {
                    size_t ncap = cap ? cap * 2 : 16;
                    hb_vt_match *na = realloc(res, ncap * sizeof *na);
                    if (!na) {
                        free(res);
                        *out = NULL;
                        return 0;
                    }
                    res = na;
                    cap = ncap;
                }
                res[nres].row = r + snapshot->info.first_row;
                res[nres].col = col;
                res[nres].len = end - col;
                nres++;
                col = end;
            } else {
                col++;
            }
        }
    }
    *out = res;
    return nres;
}

size_t hb_vt_search(hb_vt *v, const char *needle, bool case_insensitive,
                    hb_vt_match **out)
{
    hb_vt_search_snapshot *snapshot = hb_vt_search_snapshot_new(v, NULL);
    size_t count = hb_vt_search_snapshot_find(snapshot, needle, case_insensitive, out);
    hb_vt_search_snapshot_free(snapshot);
    return count;
}
