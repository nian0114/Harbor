#include "test.h"

#include "harbor/vt.h"
#include <vterm.h>

#include <stdlib.h>
#include <string.h>

/* 收集 vt 输出字节与事件 */
static char g_out[8192];
static size_t g_out_len;

static hb_vt_event g_evs[64];
static int g_n_evs;
static char g_ev_text[64][256];
static char g_ev_text2[64][256];
static const char *g_ev_strs[64];
static const char *g_ev_str2s[64];

static void out_fn(const char *b, size_t n, void *ud)
{
    (void)ud;
    if (g_out_len + n < sizeof g_out) {
        memcpy(g_out + g_out_len, b, n);
        g_out_len += n;
        g_out[g_out_len] = 0;
    }
}

static void ev_fn(const hb_vt_event *ev, void *ud)
{
    int i;
    (void)ud;
    if (g_n_evs >= 64)
        return;
    i = g_n_evs++;
    g_evs[i] = *ev;
    if (ev->text) {
        snprintf(g_ev_text[i], sizeof g_ev_text[i], "%s", ev->text);
        g_ev_strs[i] = g_ev_text[i];
    } else
        g_ev_strs[i] = NULL;
    if (ev->text2) {
        snprintf(g_ev_text2[i], sizeof g_ev_text2[i], "%s", ev->text2);
        g_ev_str2s[i] = g_ev_text2[i];
    } else
        g_ev_str2s[i] = NULL;
    g_evs[i].text = g_ev_strs[i];
    g_evs[i].text2 = g_ev_str2s[i];
}

static void reset(void)
{
    g_out_len = 0;
    g_out[0] = 0;
    g_n_evs = 0;
}

static hb_vt *mkvt(int rows, int cols, int sb)
{
    hb_vt *v = hb_vt_new(rows, cols, sb);
    hb_vt_set_output_fn(v, out_fn, NULL);
    hb_vt_set_event_fn(v, ev_fn, NULL);
    return v;
}

static int count_ev(hb_vt_ev_type t)
{
    int n = 0;
    for (int i = 0; i < g_n_evs; i++)
        if (g_evs[i].type == t)
            n++;
    return n;
}

static const hb_vt_event *find_ev(hb_vt_ev_type t, char mark)
{
    for (int i = 0; i < g_n_evs; i++)
        if (g_evs[i].type == t && (!mark || g_evs[i].mark == mark))
            return &g_evs[i];
    return NULL;
}

static uint32_t cp_at(hb_vt *v, int row, int col)
{
    hb_cell c;
    if (!hb_vt_get_cell(v, row, col, &c))
        return 0;
    return c.chars[0];
}

static void test_ascii_block_boundaries(void)
{
    for (int n = 7; n <= 17; n++) {
        hb_vt *v = mkvt(4, 24, 0);
        char buf[64];
        memset(buf, 'a', n);
        strcpy(buf + n, "\xcc\x81\xe4\xb8\xad" "12345678");
        hb_vt_feed(v, buf, strlen(buf));
        hb_cell c;
        CHECK(hb_vt_get_cell(v, 0, n - 1, &c));
        CHECK_EQ_INT(c.chars[0], 'a');
        CHECK_EQ_INT(c.chars[1], 0x301);
        CHECK_EQ_INT(cp_at(v, 0, n), 0x4e2d);
        CHECK_EQ_INT(cp_at(v, (n + 9) / 24, (n + 9) % 24), '8');
        hb_vt_free(v);
    }
}

static void test_dec_controls(void)
{
    hb_vt *tabs = mkvt(2, 16, 0);
    const char tab_text[] = "a\tb\r\na       b";
    hb_vt_feed(tabs, tab_text, sizeof tab_text - 1);
    hb_cell cells[32];
    CHECK(hb_vt_copy_cells(tabs, 0, 2, 16, cells, 32));
    CHECK_EQ_INT(cells[1].tab_span, 7);
    CHECK_EQ_INT(cells[8].chars[0], 'b');
    CHECK_EQ_INT(cells[17].tab_span, 0);
    hb_vt_feed(tabs, "\tZ", 2);
    CHECK(hb_vt_copy_cells(tabs, 0, 2, 16, cells, 32));
    CHECK_EQ_INT(cells[25].tab_span, 0);
    CHECK_EQ_INT(cells[31].chars[0], 'Z');
    hb_vt_free(tabs);
    hb_vt *region = mkvt(24, 80, 0);
    const char margins[] = "\e[3;20r\e[?6h\e[2;1HA\e[0;1rB\e[20;10rC\e[1;25rD\e[6n";
    reset();
    for (size_t i = 0; i < sizeof margins - 1; i++)
        hb_vt_feed(region, margins + i, 1);
    CHECK_EQ_INT(cp_at(region, 3, 3), 'D');
    CHECK(strcmp(g_out, "\e[2;5R") == 0);
    hb_vt_free(region);
    hb_vt *rom = mkvt(24, 80, 0);
    const char sets[] = "\e(2q\e(1q\e[?2l\eFahjt~\eGq\eF\e<q";
    for (size_t i = 0; i < sizeof sets - 1; i++)
        hb_vt_feed(rom, sets + i, 1);
    const unsigned expected[] = {0x2500, 'q', 0x2588, 0x2192, 0xf7, 0x2080, 0xb6, 'q', 'q'};
    for (size_t i = 0; i < sizeof expected / sizeof *expected; i++)
        CHECK_EQ_INT(cp_at(rom, 0, i), expected[i]);
    hb_vt_free(rom);
#ifdef __APPLE__
    hb_vt *variants = mkvt(2, 16, 0);
    const char fractions[] = "\e[?2l\eFcde lm\eG\e<";
    hb_vt_feed(variants, fractions, sizeof fractions - 1);
    for (int i = 0; i < 3; i++) {
        hb_cell glyph;
        CHECK(hb_vt_get_cell(variants, 0, i, &glyph));
        CHECK_EQ_INT(glyph.width, 1);
        CHECK_EQ_INT(glyph.chars[0], '3' + 2 * i);
        CHECK_EQ_INT(glyph.chars[1], 0x2044);
        CHECK_EQ_INT(glyph.chars[2], 0xf87f);
    }
    hb_cell scan;
    CHECK(hb_vt_get_cell(variants, 0, 5, &scan));
    CHECK_EQ_INT(scan.chars[1], 0xf87f);
    hb_vt_feed(variants, "\rX", 2);
    CHECK(hb_vt_get_cell(variants, 0, 0, &scan));
    CHECK_EQ_INT(scan.chars[1], 0);
    hb_vt_free(variants);
    hb_vt *alternate = mkvt(2, 16, 0);
    const char banks[] = "\e(0~\e)2\016q~\e7\017\e8~\017~\e(B~";
    for (size_t i = 0; i < sizeof banks - 1; i++)
        hb_vt_feed(alternate, banks + i, 1);
    const unsigned symbols[] = {0xb7, 0x2500, 0xf8ff, 0xf8ff, 0xb7, '~'};
    for (size_t i = 0; i < sizeof symbols / sizeof *symbols; i++)
        CHECK_EQ_INT(cp_at(alternate, 0, i), symbols[i]);
    hb_vt_free(alternate);
#endif
    hb_vt *keys = mkvt(24, 80, 0);
    reset();
    const char enter[] = "\e[?2l";
    for (size_t i = 0; i < sizeof enter - 1; i++)
        hb_vt_feed(keys, enter + i, 1);
    hb_vt_key(keys, HB_KEY_UP, 0);
    hb_vt_key(keys, HB_KEY_DOWN, 0);
    hb_vt_key(keys, HB_KEY_RIGHT, 0);
    hb_vt_key(keys, HB_KEY_LEFT, 0);
    for (int i = 0; i < 4; i++)
        hb_vt_key(keys, (hb_key)(HB_KEY_F1 + i), 0);
    hb_vt_feed(keys, "\e<", 2);
    hb_vt_key(keys, HB_KEY_UP, 0);
    CHECK(strcmp(g_out, "\eA\eB\eC\eD\eP\eQ\eR\eS\e[A") == 0);
    hb_vt_free(keys);
#ifdef VTERM_HARBOR_ASCII_RUN
    hb_vt *graphics = mkvt(24, 80, 0);
    const char drawing[] = "\e8A\e)0\016q\e7\017\e)B\e8qyz\017q";
    for (size_t i = 0; i < sizeof drawing - 1; i++)
        hb_vt_feed(graphics, drawing + i, 1);
    CHECK_EQ_INT(cp_at(graphics, 0, 0), 'A');
    CHECK_EQ_INT(cp_at(graphics, 0, 1), 0x2500);
    CHECK_EQ_INT(cp_at(graphics, 0, 2), 0x2500);
    CHECK_EQ_INT(cp_at(graphics, 0, 3), 0x2264);
    CHECK_EQ_INT(cp_at(graphics, 0, 4), 0x2265);
    CHECK_EQ_INT(cp_at(graphics, 0, 5), 'q');
    hb_vt_free(graphics);
#endif
    for (int chunk = 0; chunk < 2; chunk++) {
        reset();
        hb_vt *v = mkvt(24, 80, 10);
        const char data[] = "old\e[?3h\e[3;100HX\e[4;20r\e[?6h\e[5;1H\e[6n"
                            "\e[?6l\e[0x\e[1x\e[=c\e[?2l\eY!!V\eZ\e<";
        if (chunk) {
            for (size_t i = 0; i < sizeof data - 1; i++) hb_vt_feed(v, data + i, 1);
        } else hb_vt_feed(v, data, sizeof data - 1);
        int cols;
        hb_vt_size(v, NULL, &cols);
        CHECK_EQ_INT(cols, 132);
        CHECK_EQ_INT(cp_at(v, 2, 99), 'X');
        CHECK_EQ_INT(cp_at(v, 1, 1), 'V');
        CHECK(strcmp(g_out, "\e[5;1R\e[2;1;1;112;112;1;0x\e[3;1;1;112;112;1;0x"
                            "\eP!|00000000\e\\\e/Z") == 0);
        hb_vt_feed(v, "\e[?3lA", 6);
        hb_vt_size(v, NULL, &cols);
        CHECK_EQ_INT(cols, 80);
        CHECK_EQ_INT(cp_at(v, 0, 0), 'A');
        CHECK(cp_at(v, 1, 1) != 'V');
        hb_vt_free(v);
    }
}

static void test_text_and_sgr(void)
{
    hb_vt *v = mkvt(10, 20, 100);
    hb_cell c;
    int row, col;

    hb_vt_feed(v, "abc", 3);
    CHECK_EQ_INT(cp_at(v, 0, 0), 'a');
    CHECK_EQ_INT(cp_at(v, 0, 2), 'c');
    hb_vt_feed(v, "\r\nxy", 4);
    CHECK_EQ_INT(cp_at(v, 1, 0), 'x');
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 1);
    CHECK_EQ_INT(col, 2);

    /* SGR 31 → indexed 1 */
    hb_vt_feed(v, "\e[31mR", 6);
    CHECK(hb_vt_get_cell(v, 1, 2, &c));
    CHECK_EQ_INT(c.fg.type, HB_COLOR_INDEXED);
    CHECK_EQ_INT(c.fg.idx, 1);
    /* 38;5;196 → indexed 196 */
    hb_vt_feed(v, "\e[38;5;196mQ", 12);
    CHECK(hb_vt_get_cell(v, 1, 3, &c));
    CHECK_EQ_INT(c.fg.idx, 196);
    /* 38;2;1;2;3 → RGB */
    hb_vt_feed(v, "\e[38;2;1;2;3mZ", 14);
    CHECK(hb_vt_get_cell(v, 1, 4, &c));
    CHECK_EQ_INT(c.fg.type, HB_COLOR_RGB);
    CHECK_EQ_INT(c.fg.r, 1);
    CHECK_EQ_INT(c.fg.b, 3);
    /* bold + underline */
    hb_vt_feed(v, "\e[1;4mB", 7);
    CHECK(hb_vt_get_cell(v, 1, 5, &c));
    CHECK((c.attrs & HB_ATTR_BOLD) && (c.attrs & HB_ATTR_UNDERLINE));
    hb_vt_free(v);
}

static void test_faint_sgr(void)
{
    const char *stream = "A\033[2mB\033[1mC\033[22mD\033[1;2mE\033[0mF"
        "\033[38;2;2;22;0mG\033[38:2::2:22:0;2mH\033[22mI"
        "\033[4:2mJ\033[;2mK\033[mL\033[2;0;2mM"
        "\033[0;38;2;0;22;2mN\033[2;48;2;2;22;0mO"
        "\033[0;38;5;2mP\033[2;48;5;0mQ\033[22;4:2mR";
    const bool faint[] = {0,1,1,0,1,0,0,1,0,0,1,0,1,0,1,0,1,0};
    const bool bold[] = {0,0,1,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0};
    size_t len = strlen(stream);
    for (size_t split = 0; split <= len; split++) {
        hb_vt *v = mkvt(3, 40, 10);
        if (split == len) {
            for (size_t i = 0; i < len; i++) hb_vt_feed(v, stream + i, 1);
        } else {
            hb_vt_feed(v, stream, split);
            hb_vt_feed(v, stream + split, len - split);
        }
        for (int i = 0; i < 18; i++) {
            hb_cell cell;
            CHECK(hb_vt_get_cell(v, 0, i, &cell));
            CHECK_EQ_INT(cell.chars[0], 'A' + i);
            CHECK(!!(cell.attrs & HB_ATTR_DIM) == faint[i]);
            CHECK(!!(cell.attrs & HB_ATTR_BOLD) == bold[i]);
        }
        char *snapshot; size_t n;
        hb_vt_snapshot_ansi(v, 10, &snapshot, &n);
        hb_vt *replayed = mkvt(3, 40, 10);
        hb_vt_feed(replayed, snapshot, n);
        for (int i = 0; i < 18; i++) {
            hb_cell cell;
            CHECK(hb_vt_get_cell(replayed, 0, i, &cell));
            CHECK_EQ_INT(cell.chars[0], 'A' + i);
            CHECK(!!(cell.attrs & HB_ATTR_DIM) == faint[i]);
        }
        free(snapshot);
        hb_vt_free(replayed);
        hb_vt_free(v);
    }
}

static void test_faint_controls_and_saved_pen(void)
{
    hb_vt *v = mkvt(3, 40, 10);
    const char *s = "\033]2;[2m\aA\033P[2m\033\\B"
        "\033[2mC\0337\033[0m\0338D\033[22mE"
        "\033[2m\033[?1048h\033[22m\033[?1048lF"
        "\033[2\030mG\033[!pH";
    hb_vt_feed(v, s, strlen(s));
    for (int i = 0; i < 9; i++) {
        hb_cell cell;
        CHECK(hb_vt_get_cell(v, 0, i, &cell));
        CHECK_EQ_INT(cell.chars[0], "ABCDEFmGH"[i]);
        /* The cancelled CSI's literal 'm' is at col 6. */
        CHECK(!!(cell.attrs & HB_ATTR_DIM) == (i == 2 || i == 3 || i == 5 || i == 6 || i == 7));
    }
    hb_vt_hard_reset(v);
    hb_vt_feed(v, "Z", 1);
    hb_cell cell;
    CHECK(hb_vt_get_cell(v, 0, 0, &cell));
    CHECK(!(cell.attrs & HB_ATTR_DIM));
    hb_vt_free(v);

    v = mkvt(3, 40, 10);
    s = "\033[2mA\033[?1049h\033[0mB\033[?1049lC"
        "\033[!p\033[2mD";
    hb_vt_feed(v, s, strlen(s));
    for (int i = 0; i < 3; i++) {
        CHECK(hb_vt_get_cell(v, 0, i, &cell));
        CHECK_EQ_INT(cell.chars[0], "ACD"[i]);
        CHECK(cell.attrs & HB_ATTR_DIM);
    }
    s = "\033cE\0337\033[2m\0338F";
    hb_vt_feed(v, s, strlen(s));
    CHECK(hb_vt_get_cell(v, 0, 0, &cell));
    CHECK_EQ_INT(cell.chars[0], 'E');
    CHECK(!(cell.attrs & HB_ATTR_DIM));
    CHECK(hb_vt_get_cell(v, 0, 1, &cell));
    CHECK_EQ_INT(cell.chars[0], 'F');
    CHECK(!(cell.attrs & HB_ATTR_DIM));
    hb_vt_free(v);
}

static void test_wide_and_wrap(void)
{
    hb_vt *v = mkvt(5, 10, 50);
    hb_cell c;
    char *t;

    /* CJK 中 = width 2，次格 width 0 */
    hb_vt_feed(v, "中", 3); /* utf8 e4 b8 ad */
    CHECK(hb_vt_get_cell(v, 0, 0, &c));
    CHECK_EQ_INT(c.width, 2);
    CHECK_EQ_INT(c.chars[0], 0x4e2d);
    CHECK(hb_vt_get_cell(v, 0, 1, &c));
    CHECK_EQ_INT(c.width, 0);

    /* 软换行：10 列塞 15 个字符 */
    hb_vt_feed(v, "\r\nabcdefghijklmno", 17);
    CHECK(hb_vt_line_wrapped(v, 1));
    CHECK(!hb_vt_line_wrapped(v, 2));
    t = hb_vt_get_text(v, 1, 0, 2, 10, false);
    CHECK(t && strcmp(t, "abcdefghijklmno") == 0);
    free(t);
    hb_vt_free(v);
}

/* Native renderers must handle a cursor explicitly addressed into the
 * continuation cell of a wide glyph, including the last terminal column. */
static void test_cursor_wide_cell(void)
{
    hb_vt *v = mkvt(2, 4, 0);
    const char *screen = "\033[1;3H\033[8m\xe4\xb8\xad\033[0m\033[1;4H";
    hb_vt_feed(v, screen, strlen(screen));
    for (int mode = 1; mode <= 6; ++mode) {
        char escape[16];
        snprintf(escape, sizeof escape, "\033[%d q", mode);
        hb_vt_feed(v, escape, strlen(escape));
        int row = -1, col = -1, shape = 0;
        bool visible = false, blink = false;
        hb_vt_cursor(v, &row, &col, &visible, &blink, &shape);
        CHECK_EQ_INT(row, 0);
        CHECK_EQ_INT(col, 3);
        CHECK(visible);
        CHECK_EQ_INT(shape, (mode + 1) / 2);
        CHECK_EQ_INT(blink, mode % 2);
        hb_cell head, tail;
        CHECK(hb_vt_get_cell(v, row, col, &tail));
        CHECK_EQ_INT(tail.width, 0);
        CHECK(hb_vt_get_cell(v, row, col - 1, &head));
        CHECK_EQ_INT(head.width, 2);
        CHECK_EQ_INT(head.chars[0], 0x4e2d);
        CHECK(head.attrs & HB_ATTR_CONCEAL);
    }
    hb_vt_feed(v, "\033[?25l", 6);
    bool visible = true;
    hb_vt_cursor(v, NULL, NULL, &visible, NULL, NULL);
    CHECK(!visible);
    hb_vt_free(v);
}

static void check_text(hb_vt *v, int r0, int c0, int r1, int c1,
                       bool block, const char *expected)
{
    char *text = hb_vt_get_text(v, r0, c0, r1, c1, block);
    CHECK_EQ_STR(text, expected);
    free(text);
}

static void test_extract_unicode(void)
{
    hb_vt *v = mkvt(3, 20, 10);
    const char *text = "中文 a\xcc\x81  b";
    hb_vt_feed(v, text, strlen(text));
    check_text(v, 0, 0, 0, 20, false, text);
    check_text(v, 0, 0, 0, 20, true, text);
    check_text(v, 0, 0, 0, 1, false, "中");
    check_text(v, 0, 0, 0, 2, false, "中");
    check_text(v, 0, 1, 0, 2, false, ""); /* wide continuation is not a space */
    check_text(v, 0, 1, 0, 4, false, "文");
    hb_vt_free(v);

    v = mkvt(2, 4, 10);
    text = "中文abc\r\nz";
    hb_vt_feed(v, text, strlen(text));
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 1);
    check_text(v, -1, 0, 0, 3, false, "中文abc");
    check_text(v, -1, 0, 0, 4, true, "中文\nabc");
    hb_vt_free(v);

    /* Six stored codepoints can exceed four UTF-8 bytes per cell. */
    v = mkvt(2, 1, 10);
    text = "a\xcc\x81\xcc\x81\xcc\x81\xcc\x81\xcc\x81";
    hb_vt_feed(v, text, strlen(text));
    check_text(v, 0, 0, 0, 1, false, text);
    hb_vt_hard_reset(v);
    text = " \xcc\x81";
    hb_vt_feed(v, text, strlen(text));
    check_text(v, 0, 0, 0, 1, false, text); /* marked space is not padding */
    hb_vt_free(v);
}

static void test_non_bmp_text_roundtrip(void)
{
    hb_vt *v = mkvt(3, 30, 10);
    const char *text = "emoji \xf0\x9f\x98\x80 \xf0\x90\x90\x80";
    hb_vt_feed(v, text, strlen(text));
    CHECK_EQ_INT(cp_at(v, 0, 6), 0x1f600);
    CHECK_EQ_INT(cp_at(v, 0, 9), 0x10400);
    check_text(v, 0, 0, 0, 30, false, text);
    char *snapshot; size_t len;
    hb_vt_snapshot_ansi(v, 10, &snapshot, &len);
    hb_vt *replayed = mkvt(3, 30, 10);
    hb_vt_feed(replayed, snapshot, len);
    CHECK_EQ_INT(cp_at(replayed, 0, 6), 0x1f600);
    CHECK_EQ_INT(cp_at(replayed, 0, 9), 0x10400);
    check_text(replayed, 0, 0, 0, 30, false, text);
    free(snapshot);
    hb_vt_free(replayed);
    hb_vt_free(v);
}

static void test_utf8_feed_boundaries(void)
{
    const char *stream =
        "ascii caf\xc3\xa9 中文 \xf0\x9f\x98\x80 e\xcc\x81\r\n"
        "\033[31mmix \xce\xb1 \xf0\x90\x90\x80 end\033[0m\r\n"
        "\033(0lqk\033(B"
        "\033]2;titre caf\xc3\xa9 中文\033\\"
        "\033]777;notify;titre 中文;body \xf0\x9f\x98\x80\033\\";
    size_t len = strlen(stream), reference_len;
    char *reference;
    hb_vt *whole = mkvt(4, 40, 10);
    hb_vt_feed(whole, stream, len);
    hb_vt_snapshot_ansi(whole, 10, &reference, &reference_len);
    hb_vt_free(whole);
    for (size_t split = 0; split <= len; split++) {
        hb_vt *v = mkvt(4, 40, 10);
        reset();
        if (split == len) {
            for (size_t i = 0; i < len; i++) hb_vt_feed(v, stream + i, 1);
        } else {
            hb_vt_feed(v, stream, split);
            hb_vt_feed(v, stream + split, len - split);
        }
        check_text(v, 0, 0, 0, 40, false, "ascii caf\xc3\xa9 中文 \xf0\x9f\x98\x80 e\xcc\x81");
        check_text(v, 1, 0, 1, 40, false, "mix \xce\xb1 \xf0\x90\x90\x80 end");
        check_text(v, 2, 0, 2, 40, false, "┌─┐");
        CHECK_EQ_STR(hb_vt_title(v), "titre caf\xc3\xa9 中文");
        CHECK_EQ_INT(count_ev(HB_VT_EV_NOTIFY), 1);
        const hb_vt_event *e = find_ev(HB_VT_EV_NOTIFY, 0);
        if (e) {
            CHECK_EQ_STR(e->text, "titre 中文");
            CHECK_EQ_STR(e->text2, "body \xf0\x9f\x98\x80");
        }
        char *actual; size_t actual_len;
        hb_vt_snapshot_ansi(v, 10, &actual, &actual_len);
        CHECK_EQ_INT(actual_len, reference_len);
        CHECK_EQ_STR(actual, reference);
        free(actual);
        hb_vt_free(v);
    }
    free(reference);
}

static void test_utf8_pending_reset(void)
{
    static const char *partial[] = {
        "x\xc3", "x\xe4", "x\xe4\xb8", "x\xf0", "x\xf0\x9f", "x\xf0\x9f\x98"
    };
    for (size_t i = 0; i < sizeof partial / sizeof *partial; i++) {
        hb_vt *v = mkvt(3, 20, 10);
        hb_vt_feed(v, partial[i], strlen(partial[i]));
        check_text(v, 0, 0, 0, 20, false, "x");
        hb_vt_hard_reset(v);
        const char *text = "中文 caf\xc3\xa9";
        hb_vt_feed(v, text, strlen(text));
        check_text(v, 0, 0, 0, 20, false, text);
        hb_vt_free(v);
    }
}

static void test_utf8_buffer_preserves_osc_bytes(void)
{
    /* OSC payloads are raw strings. Deferring a possible UTF-8 suffix must not
     * rewrite malformed payload bytes, swallow their terminator or delay BEL. */
    const char *body = "bytes \xc3Z \xed\xa0 \xf4\x90 \xe4\xb8";
    char stream[128];
    int len = snprintf(stream, sizeof stream, "\033]777;notify;t;%s\a\a", body);
    for (int split = 0; split <= len; split++) {
        hb_vt *v = mkvt(3, 20, 10);
        reset();
        hb_vt_feed(v, stream, (size_t)split);
        hb_vt_feed(v, stream + split, (size_t)(len - split));
        CHECK_EQ_INT(count_ev(HB_VT_EV_NOTIFY), 1);
        CHECK_EQ_INT(count_ev(HB_VT_EV_BELL), 1);
        const hb_vt_event *e = find_ev(HB_VT_EV_NOTIFY, 0);
        if (e) CHECK_EQ_STR(e->text2, body);
        hb_vt_free(v);
    }
}

static void test_scrollback(void)
{
    hb_vt *v = mkvt(10, 20, 20);
    char buf[64];
    int i;

    /* 50 行推入 10 行屏，scrollback 上限 20 */
    for (i = 0; i < 50; i++) {
        int n = snprintf(buf, sizeof buf, "line%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 20);
    /* 最新一行 scrollback = line40（见注释：每次底部 CRLF 推走顶行） */
    CHECK_EQ_INT(cp_at(v, -1, 0), 'l');
    CHECK_EQ_INT(cp_at(v, -1, 4), '4');
    CHECK_EQ_INT(cp_at(v, -1, 5), '0');
    /* 最旧一行 = line21 */
    CHECK_EQ_INT(cp_at(v, -20, 4), '2');
    CHECK_EQ_INT(cp_at(v, -20, 5), '1');
    /* 屏底行 = line49 */
    CHECK_EQ_INT(cp_at(v, 8, 4), '4');
    CHECK_EQ_INT(cp_at(v, 8, 5), '9');

    /* alt screen：写入滚动不应长 scrollback */
    reset();
    hb_vt_feed(v, "\e[?1049h", 8);
    CHECK(hb_vt_altscreen(v));
    CHECK_EQ_INT(count_ev(HB_VT_EV_ALTSCREEN), 1);
    CHECK_EQ_INT(g_evs[g_n_evs - 1].code, 1);
    for (i = 0; i < 30; i++) {
        int n = snprintf(buf, sizeof buf, "alt%d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 20);
    hb_vt_feed(v, "\e[?1049l", 8);
    CHECK(!hb_vt_altscreen(v));
    CHECK_EQ_INT(count_ev(HB_VT_EV_ALTSCREEN), 2);
    CHECK_EQ_INT(g_evs[g_n_evs - 1].code, 0);
    hb_vt_free(v);
}

static void test_search(void)
{
    hb_vt *v = mkvt(5, 20, 10);
    hb_vt_match *m = NULL;
    size_t n;
    int i;
    char buf[64];

    for (i = 0; i < 8; i++) {
        int k = snprintf(buf, sizeof buf, "needle-%d\r\n", i);
        hb_vt_feed(v, buf, (size_t)k);
    }
    hb_vt_feed(v, "Hello hello", 11);

    /* scrollback + 屏幕全量 */
    n = hb_vt_search(v, "needle", false, &m);
    CHECK_EQ_INT(n, 8);
    if (n >= 1) {
        CHECK(m[0].row < 0);            /* 旧的在 scrollback */
        CHECK_EQ_INT(m[0].col, 0);
        CHECK_EQ_INT(m[0].len, 6);
        CHECK(m[n - 1].row < 0 || m[n - 1].row >= 0);
    }
    free(m);
    m = NULL;

    /* 大小写不敏感匹配屏幕上两处 */
    n = hb_vt_search(v, "hello", true, &m);
    CHECK_EQ_INT(n, 2);
    if (n == 2) {
        CHECK_EQ_INT(m[0].col, 0);
        CHECK_EQ_INT(m[1].col, 6);
        CHECK_EQ_INT(m[0].row, 4);
    }
    free(m);
    m = NULL;

    /* 大小写敏感不匹配 */
    n = hb_vt_search(v, "HELLO", false, &m);
    CHECK_EQ_INT(n, 0);
    CHECK(m == NULL);
    hb_vt_free(v);
}

static void test_search_unicode(void)
{
    hb_vt *v = mkvt(2, 18, 8);
    const char *text = "x中文 a\xcc\x81Z 中文\r\nnext\r\nlast";
    hb_vt_feed(v, text, strlen(text));
    hb_vt_match *m = NULL;
    size_t n = hb_vt_search(v, "中文", false, &m);
    CHECK_EQ_INT(n, 2);
    if (n == 2) {
        CHECK_EQ_INT(m[0].row, -1);
        CHECK_EQ_INT(m[0].col, 1);
        CHECK_EQ_INT(m[0].len, 4);
        CHECK_EQ_INT(m[1].col, 9);
        CHECK_EQ_INT(m[1].len, 4);
    }
    free(m);
    n = hb_vt_search(v, "a\xcc\x81Z", false, &m);
    CHECK_EQ_INT(n, 1);
    if (n) { CHECK_EQ_INT(m[0].col, 6); CHECK_EQ_INT(m[0].len, 2); }
    free(m);
    n = hb_vt_search(v, "aZ", false, &m);
    CHECK_EQ_INT(n, 0);
    free(m);
    n = hb_vt_search(v, "文 a\xcc\x81", true, &m);
    CHECK_EQ_INT(n, 1);
    if (n) { CHECK_EQ_INT(m[0].col, 3); CHECK_EQ_INT(m[0].len, 4); }
    free(m);
    hb_vt_search_snapshot *snapshot = hb_vt_search_snapshot_new(v, NULL);
    hb_vt_reset_for_reuse(v);
    hb_vt_free(v);
    n = hb_vt_search_snapshot_find(snapshot, "文 a\xcc\x81Z", false, &m);
    CHECK_EQ_INT(n, 1);
    if (n) {
        CHECK_EQ_INT(m[0].row, -1);
        CHECK_EQ_INT(m[0].col, 3);
        CHECK_EQ_INT(m[0].len, 5);
    }
    free(m);
    hb_vt_search_snapshot_free(snapshot);
}

static void test_osc_events(void)
{
    hb_vt *v = mkvt(5, 20, 10);
    const hb_vt_event *e;

    /* OSC 133：BEL 与 ST 两种结尾 + 分段 */
    reset();
    hb_vt_feed(v, "\e]133;A\a", 8);
    e = find_ev(HB_VT_EV_OSC133, 'A');
    CHECK(e != NULL);

    reset();
    hb_vt_feed(v, "\e]133;B", 7);
    hb_vt_feed(v, "\a", 1);                 /* 分两次喂 */
    e = find_ev(HB_VT_EV_OSC133, 'B');
    CHECK(e != NULL);

    reset();
    hb_vt_feed(v, "\e]133;C\e\\", 9);        /* ST 结尾 */
    e = find_ev(HB_VT_EV_OSC133, 'C');
    CHECK(e != NULL);

    reset();
    hb_vt_feed(v, "\e]133;D;1\e\\", 11);
    e = find_ev(HB_VT_EV_OSC133, 'D');
    CHECK(e != NULL);
    CHECK_EQ_INT(e->code, 1);

    /* OSC 9 通知 */
    reset();
    hb_vt_feed(v, "\e]9;hi there\a", 13);
    e = find_ev(HB_VT_EV_NOTIFY, 0);
    CHECK(e != NULL);
    if (e) {
        CHECK(e->text == NULL);
        CHECK_EQ_STR(e->text2, "hi there");
    }

    /* ConEmu 9;4;... 进度应被忽略 */
    reset();
    hb_vt_feed(v, "\e]9;4;3;50\a", 11);
    CHECK_EQ_INT(count_ev(HB_VT_EV_NOTIFY), 0);

    /* OSC 777 notify */
    reset();
    hb_vt_feed(v, "\e]777;notify;MyTitle;MyBody\a", 28);
    e = find_ev(HB_VT_EV_NOTIFY, 0);
    CHECK(e != NULL);
    if (e) {
        CHECK_EQ_STR(e->text, "MyTitle");
        CHECK_EQ_STR(e->text2, "MyBody");
    }

    /* OSC 52：默认禁止 */
    reset();
    hb_vt_feed(v, "\e]52;c;aGVsbG8=\a", strlen("\e]52;c;aGVsbG8=\a"));   /* "hello" b64 */
    CHECK_EQ_INT(count_ev(HB_VT_EV_CLIPBOARD), 0);
    /* 允许后解码（libvterm 已解 base64） */
    hb_vt_set_osc52_allowed(v, true);
    reset();
    hb_vt_feed(v, "\e]52;c;aGVsbG8=\a", strlen("\e]52;c;aGVsbG8=\a"));
    e = find_ev(HB_VT_EV_CLIPBOARD, 0);
    CHECK(e != NULL);
    if (e)
        CHECK_EQ_STR(e->text, "hello");
    /* '?' 查询忽略 */
    reset();
    hb_vt_feed(v, "\e]52;c;?\a", 9);
    CHECK_EQ_INT(count_ev(HB_VT_EV_CLIPBOARD), 0);

    /* OSC 7 → CWD */
    reset();
    hb_vt_feed(v, "\e]7;file://host/home/x\a", 23);
    e = find_ev(HB_VT_EV_CWD, 0);
    CHECK(e != NULL);
    if (e)
        CHECK_EQ_STR(e->text, "file://host/home/x");

    /* 标题 OSC 0 + BEL */
    reset();
    hb_vt_feed(v, "\e]0;My Title\a", 13);
    e = find_ev(HB_VT_EV_TITLE, 0);
    CHECK(e != NULL);
    if (e)
        CHECK_EQ_STR(e->text, "My Title");
    CHECK_EQ_STR(hb_vt_title(v), "My Title");

    reset();
    hb_vt_feed(v, "\a", 1);
    CHECK_EQ_INT(count_ev(HB_VT_EV_BELL), 1);
    hb_vt_free(v);
}

static void test_input(void)
{
    hb_vt *v = mkvt(5, 20, 10);

    reset();
    hb_vt_key(v, HB_KEY_UP, 0);
    CHECK_EQ_STR(g_out, "\e[A");

    /* application cursor keys */
    reset();
    hb_vt_feed(v, "\e[?1h", 5);
    hb_vt_key(v, HB_KEY_UP, 0);
    CHECK_EQ_STR(g_out, "\eOA");

    /* Ctrl+C → 0x03 */
    reset();
    hb_vt_unichar(v, 'c', HB_MOD_CTRL);
    CHECK_EQ_INT(g_out_len, 1);
    CHECK_EQ_INT((unsigned char)g_out[0], 0x03);

    /* 普通字符 */
    reset();
    hb_vt_unichar(v, 'x', 0);
    CHECK_EQ_STR(g_out, "x");

    /* bracketed paste */
    CHECK(!hb_vt_bracketed_paste(v));
    reset();
    hb_vt_feed(v, "\e[?2004h", 8);
    CHECK(hb_vt_bracketed_paste(v));
    reset();
    hb_vt_paste(v, "hello");
    CHECK_EQ_STR(g_out, "\e[200~hello\e[201~");
    reset();
    hb_vt_feed(v, "\e[?2004l", 8);
    CHECK(!hb_vt_bracketed_paste(v));
    reset();
    hb_vt_paste(v, "q");
    CHECK_EQ_STR(g_out, "q");

    /* 鼠标模式 + 上报 */
    reset();
    hb_vt_feed(v, "\e[?1000h", 8);
    CHECK_EQ_INT(hb_vt_mouse_mode(v), 1);
    reset();
    hb_vt_mouse(v, 4, 2, 1, true, 0);   /* row4 col2 → 0-based in vterm, +32/+33 */
    CHECK(g_out_len == 6);
    CHECK(memcmp(g_out, "\e[M", 3) == 0);
    CHECK_EQ_INT((unsigned char)g_out[3], ' ' + 0);       /* button1 press */
    CHECK_EQ_INT((unsigned char)g_out[4], ' ' + 3);       /* col 2 → +1+32 */
    CHECK_EQ_INT((unsigned char)g_out[5], ' ' + 5);       /* row 4 → +1+32 */

    /* focus 上报 */
    reset();
    hb_vt_feed(v, "\e[?1004h", 8);
    hb_vt_focus(v, true);
    CHECK_EQ_STR(g_out, "\e[I");
    reset();
    hb_vt_focus(v, false);
    CHECK_EQ_STR(g_out, "\e[O");
    hb_vt_free(v);
}

static void test_total_pushed(void)
{
    hb_vt *v = mkvt(10, 20, 20);
    char buf[64];
    int i;
    uint64_t t0, t1;

    CHECK_EQ_INT(hb_vt_total_pushed(v), 0);
    for (i = 0; i < 50; i++) {
        int n = snprintf(buf, sizeof buf, "line%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    t0 = hb_vt_total_pushed(v);
    /* ring 满后仍单调增长；绝对行号 abs = total_pushed + row 稳定 */
    CHECK(t0 > 0);
    CHECK(t0 >= (uint64_t)hb_vt_scrollback_count(v));
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 20);

    for (i = 0; i < 5; i++) {
        int n = snprintf(buf, sizeof buf, "more%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    t1 = hb_vt_total_pushed(v);
    CHECK(t1 == t0 + 5);

    /* resize 拉回 scrollback 行 → total 减少 */
    hb_vt_resize(v, 15, 20);
    CHECK(hb_vt_total_pushed(v) <= t1);
    CHECK(hb_vt_scrollback_count(v) <= 20);
    hb_vt_free(v);
}

static void test_generation(void)
{
    hb_vt *v = mkvt(5, 20, 10);
    uint64_t g0 = hb_vt_generation(v);
    hb_vt_feed(v, "x", 1);
    CHECK(hb_vt_generation(v) > g0);
    hb_vt_free(v);
}

static void test_scroll_region(void)
{
    hb_vt *v = mkvt(10, 20, 20);
    char buf[32];
    int i;

    /* 每行写一个不同标记字符 */
    for (i = 0; i < 10; i++) {
        int n = snprintf(buf, sizeof buf, "\e[%d;1H%c", i + 1, 'A' + i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    /* DECSTBM 5;10 → 区域为 0-based 行 4..9 */
    hb_vt_feed(v, "\e[5;10r", strlen("\e[5;10r"));
    /* 移到区域底（第 10 行）并换行 → 区域上滚 1 行 */
    hb_vt_feed(v, "\e[10;1H\n", strlen("\e[10;1H\n"));
    /* 区域外不变 */
    CHECK_EQ_INT(cp_at(v, 0, 0), 'A');
    CHECK_EQ_INT(cp_at(v, 3, 0), 'D');
    /* 区域内上滚：行4 拿到旧行5 的 'F'，行8 拿到旧行9 的 'J' */
    CHECK_EQ_INT(cp_at(v, 4, 0), 'F');
    CHECK_EQ_INT(cp_at(v, 8, 0), 'J');
    /* 行9 变空白 */
    CHECK_EQ_INT(cp_at(v, 9, 0), 0);
    /* 局部区域滚动不入 scrollback */
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    CHECK_EQ_INT(hb_vt_total_pushed(v), 0);
    hb_vt_free(v);
}

static void test_insert_delete_line(void)
{
    hb_vt *v = mkvt(10, 20, 20);

    hb_vt_feed(v, "T0\r\nT1\r\nT2", 11);
    /* 光标第 2 行，插入 2 行：T1/T2 下移 */
    hb_vt_feed(v, "\e[2;1H\e[2L", strlen("\e[2;1H\e[2L"));
    CHECK_EQ_INT(cp_at(v, 0, 0), 'T');
    CHECK_EQ_INT(cp_at(v, 1, 0), 0);
    CHECK_EQ_INT(cp_at(v, 2, 0), 0);
    CHECK_EQ_INT(cp_at(v, 3, 0), 'T');
    CHECK_EQ_INT(cp_at(v, 3, 1), '1');
    CHECK_EQ_INT(cp_at(v, 4, 1), '2');
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    /* 光标第 4 行（T1 所在），删除 2 行：T1、T2 行被删 */
    hb_vt_feed(v, "\e[4;1H\e[2M", strlen("\e[4;1H\e[2M"));
    CHECK_EQ_INT(cp_at(v, 3, 1), 0);
    CHECK_EQ_INT(cp_at(v, 3, 0), 0);
    hb_vt_free(v);
}

static void test_insert_delete_char(void)
{
    hb_vt *v = mkvt(5, 20, 20);

    hb_vt_feed(v, "abcdef", 6);
    hb_vt_feed(v, "\e[1;3H\e[3@", strlen("\e[1;3H\e[3@"));   /* 在第 3 列插入 3 空白 */
    CHECK_EQ_INT(cp_at(v, 0, 1), 'b');
    CHECK_EQ_INT(cp_at(v, 0, 2), 0);
    CHECK_EQ_INT(cp_at(v, 0, 3), 0);
    CHECK_EQ_INT(cp_at(v, 0, 4), 0);
    CHECK_EQ_INT(cp_at(v, 0, 5), 'c');
    CHECK_EQ_INT(cp_at(v, 0, 8), 'f');
    hb_vt_feed(v, "\e[3P", strlen("\e[3P"));            /* 删除 3 格 → 还原 */
    CHECK_EQ_INT(cp_at(v, 0, 2), 'c');
    CHECK_EQ_INT(cp_at(v, 0, 5), 'f');
    CHECK_EQ_INT(cp_at(v, 0, 6), 0);
    hb_vt_free(v);
}

static void test_bce_erase(void)
{
    hb_vt *v = mkvt(5, 20, 20);
    hb_cell c;

    hb_vt_feed(v, "hello", 5);
    hb_vt_feed(v, "\e[41m", 5);            /* bg = indexed 1 */
    hb_vt_feed(v, "\e[2J", 4);             /* ED 全屏 → 擦除格带 bg 1 */
    CHECK(hb_vt_get_cell(v, 0, 0, &c));
    CHECK_EQ_INT(c.chars[0], 0);
    CHECK_EQ_INT(c.bg.type, HB_COLOR_INDEXED);
    CHECK_EQ_INT(c.bg.idx, 1);
    CHECK(hb_vt_get_cell(v, 4, 19, &c));
    CHECK_EQ_INT(c.bg.idx, 1);
    /* EL：写文本后清到行尾 */
    hb_vt_feed(v, "\e[42m\e[1;1Habc\e[K", 17); /* bg=2, "abc", EL */
    CHECK(hb_vt_get_cell(v, 0, 5, &c));
    CHECK_EQ_INT(c.chars[0], 0);
    CHECK_EQ_INT(c.bg.idx, 2);
    CHECK_EQ_INT(cp_at(v, 0, 0), 'a');
    hb_vt_free(v);
}

static void test_wide_overwrite(void)
{
    hb_vt *v = mkvt(5, 10, 20);
    hb_cell c;

    /* 覆盖宽字符尾部 → 前半变孤儿清空 */
    hb_vt_feed(v, "\xe4\xb8\xad", 3);         /* 中 at (0,0), trailer (0,1) */
    hb_vt_feed(v, "\e[1;2Hx", 7);             /* x 覆盖 trailer */
    CHECK(hb_vt_get_cell(v, 0, 0, &c));
    CHECK_EQ_INT(c.chars[0], 0);              /* 孤儿被清 */
    CHECK_EQ_INT(c.width, 1);
    CHECK_EQ_INT(cp_at(v, 0, 1), 'x');
    /* 覆盖宽字符前半 → 后半变孤儿清空 */
    hb_vt_feed(v, "\e[2;1H\xe4\xb8\xad", strlen("\e[2;1H\xe4\xb8\xad")); /* 中 at (1,0), trailer (1,1) */
    hb_vt_feed(v, "\e[2;1Hy", 7);             /* y 覆盖前半 */
    CHECK_EQ_INT(cp_at(v, 1, 0), 'y');
    CHECK(hb_vt_get_cell(v, 1, 1, &c));
    CHECK_EQ_INT(c.chars[0], 0);
    CHECK_EQ_INT(c.width, 1);
    hb_vt_free(v);
}

static void test_ed3_clears_scrollback(void)
{
    hb_vt *v = mkvt(5, 20, 20);
    int i;
    char buf[32];

    for (i = 0; i < 10; i++) {
        int n = snprintf(buf, sizeof buf, "s%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    CHECK(hb_vt_scrollback_count(v) > 0);
    hb_vt_feed(v, "\e[3J", 4);               /* ED 3 → 清 scrollback */
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    CHECK(!hb_vt_get_cell(v, -1, 0, &(hb_cell){0}));
    hb_vt_free(v);
}

static void test_resize_scrollback_roundtrip(void)
{
    hb_vt *v = mkvt(5, 20, 50);
    char buf[32];
    int i;

    for (i = 0; i < 10; i++) {
        int n = snprintf(buf, sizeof buf, "L%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    /* 10 行 × "\r\n" → L00..L05 共 6 行被推，屏 = L06..L09+空 */
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 6);
    CHECK_EQ_INT(cp_at(v, 0, 2), '6');

    /* 缩到 3 行 → 顶部 2 行 L06 L07 推入 scrollback */
    hb_vt_resize(v, 3, 20);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 8);
    CHECK_EQ_INT(cp_at(v, 0, 2), '8');
    CHECK_EQ_INT(cp_at(v, -1, 2), '7');

    /* 增回 5 行 → 拉回 L06 L07，内容原样，末行原为空 */
    hb_vt_resize(v, 5, 20);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 6);
    CHECK_EQ_INT(cp_at(v, 0, 2), '6');
    CHECK_EQ_INT(cp_at(v, 1, 2), '7');
    CHECK_EQ_INT(cp_at(v, 2, 2), '8');
    CHECK_EQ_INT(cp_at(v, 3, 2), '9');
    hb_vt_free(v);
}

static void test_resize_empty_screen_keeps_cursor_at_top(void)
{
    hb_vt *v = mkvt(40, 80, 100);
    int row, col;

    /* Pane construction can shrink a still-empty screen before the shell's
     * first prompt arrives. Spare bottom rows must not become history. */
    hb_vt_resize(v, 24, 80);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    hb_vt_resize(v, 40, 80);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 0);
    CHECK_EQ_INT(col, 0);
    CHECK_EQ_INT(hb_vt_total_pushed(v), 0);
    hb_vt_feed(v, "prompt> ", 8);
    CHECK_EQ_INT(cp_at(v, 0, 0), 'p');
    hb_vt_free(v);
}

static void test_resize_prompt_keeps_unused_rows_below_it(void)
{
    hb_vt *v = mkvt(40, 80, 100);
    int row, col;
    const int heights[] = {24, 40, 1, 52, 20, 40};
    hb_vt_feed(v, "prompt> cd ", 11);
    for (size_t i = 0; i < sizeof heights / sizeof heights[0]; i++) {
        hb_vt_resize(v, heights[i], 80);
        CHECK_EQ_INT(cp_at(v, 0, 0), 'p');
        CHECK_EQ_INT(cp_at(v, 0, 8), 'c');
        hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
        CHECK_EQ_INT(row, 0);
        CHECK_EQ_INT(col, 11);
        CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
        CHECK_EQ_INT(hb_vt_total_pushed(v), 0);
    }
    hb_vt_free(v);
}

static void test_resize_trims_bottom_blanks_before_scrolling_real_output(void)
{
    hb_vt *v = mkvt(10, 20, 50);
    int row, col;
    const char *text = "L0\r\nL1\r\nL2\r\nL3\r\nL4";
    hb_vt_feed(v, text, strlen(text));
    hb_vt_resize(v, 3, 20);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 2);
    CHECK_EQ_INT(cp_at(v, -2, 1), '0');
    CHECK_EQ_INT(cp_at(v, -1, 1), '1');
    for (int r = 0; r < 3; r++)
        CHECK_EQ_INT(cp_at(v, r, 1), '2' + r);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 2);
    CHECK_EQ_INT(col, 2);
    hb_vt_resize(v, 10, 20);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    for (int r = 0; r < 5; r++)
        CHECK_EQ_INT(cp_at(v, r, 1), '0' + r);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 4);
    hb_vt_free(v);
}

static void test_resize_preserves_an_explicit_cursor_below_empty_rows(void)
{
    hb_vt *v = mkvt(40, 80, 100);
    int row, col;
    hb_vt_feed(v, "\e[40;1H", strlen("\e[40;1H"));
    hb_vt_resize(v, 24, 80);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 23);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 16);
    hb_vt_resize(v, 40, 80);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 39);
    hb_vt_free(v);
}

static void test_resize_alternate_screen_does_not_add_blank_primary_history(void)
{
    hb_vt *v = mkvt(40, 80, 100);
    int row, col;
    hb_vt_feed(v, "prompt> ", 8);
    hb_vt_feed(v, "\e[?1049h", strlen("\e[?1049h"));
    hb_vt_resize(v, 24, 80);
    hb_vt_resize(v, 40, 80);
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 0);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    hb_vt_feed(v, "\e[?1049l", strlen("\e[?1049l"));
    CHECK_EQ_INT(cp_at(v, 0, 0), 'p');
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 0);
    CHECK_EQ_INT(col, 8);
    hb_vt_free(v);
}

static void test_resize_alternate_screen_tracks_primary_prompt(void)
{
    const int heights[] = {9, 4, 6};
    const char start[] = "0\r\n1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\nold text\r\n$ codex\r\n"
                         "\e[?1049h\e[Happ";
    const char finish[] = "\e[?1049l$ ls";
    for (size_t i = 0; i < sizeof heights / sizeof heights[0]; i++) {
        hb_vt *v = mkvt(6, 80, 100);
        int row, col, last = heights[i] - 1;
        hb_vt_feed(v, start, strlen(start));
        hb_vt_resize(v, heights[i], 80);
        hb_vt_feed(v, finish, strlen(finish));
        hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
        CHECK_EQ_INT(row, last);
        CHECK_EQ_INT(col, 4);
        CHECK_EQ_INT(cp_at(v, last - 2, 0), 'o');
        CHECK_EQ_INT(cp_at(v, last - 1, 6), 'x');
        CHECK_EQ_INT(cp_at(v, last, 3), 's');
        CHECK_EQ_INT(cp_at(v, last, 4), 0);
        hb_vt_free(v);
    }

    hb_vt *v = mkvt(6, 80, 100);
    const char split[] = "0\r\n1\r\n2\r\n3\r\n4\r\n5\r\n6\r\nshell> \e[?1049h\e[Happ";
    hb_vt_feed(v, split, strlen(split));
    hb_vt_resize(v, 4, 48);
    hb_vt_resize(v, 7, 80);
    hb_vt_feed(v, "\e[?10", 5);
    hb_vt_feed(v, "49lls", 5);
    CHECK_EQ_INT(cp_at(v, 6, 5), '>');
    CHECK_EQ_INT(cp_at(v, 6, 7), 'l');
    CHECK_EQ_INT(cp_at(v, 6, 8), 's');
    hb_vt_free(v);
}

static void test_resize_moves_wrap_metadata_with_retained_rows(void)
{
    hb_vt *v = mkvt(5, 4, 50);
    hb_vt_feed(v, "12345", 5);
    CHECK(hb_vt_line_wrapped(v, 0));
    hb_vt_resize(v, 1, 4);
    CHECK_EQ_INT(cp_at(v, 0, 0), '5');
    CHECK(hb_vt_line_wrapped(v, -1));
    hb_vt_feed(v, "\e[1;2HX", strlen("\e[1;2HX"));
    CHECK(hb_vt_line_wrapped(v, -1));
    hb_vt_resize(v, 5, 4);
    CHECK_EQ_INT(cp_at(v, 0, 0), '1');
    CHECK_EQ_INT(cp_at(v, 1, 1), 'X');
    hb_vt_feed(v, "\e[2;3HY", strlen("\e[2;3HY"));
    CHECK(hb_vt_line_wrapped(v, 0));
    hb_vt_free(v);
}

static void test_ring_eviction(void)
{
    hb_vt *v = mkvt(5, 20, 5);
    char buf[32];
    int i;

    for (i = 0; i < 12; i++) {
        int n = snprintf(buf, sizeof buf, "E%02d\r\n", i);
        hb_vt_feed(v, buf, (size_t)n);
    }
    /* 12 行入 5 行屏 → 推出 8 行，ring 容量 5 → 最旧 3 行逐出 */
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 5);
    CHECK_EQ_INT(hb_vt_total_pushed(v), 8);
    /* 最新 scrollback = E07，最旧 = E03 */
    CHECK_EQ_INT(cp_at(v, -1, 2), '7');
    CHECK_EQ_INT(cp_at(v, -5, 2), '3');
    CHECK(!hb_vt_get_cell(v, -6, 0, &(hb_cell){0}));
    hb_vt_free(v);
}

static void test_altscreen_save_restore(void)
{
    hb_vt *v = mkvt(5, 20, 20);
    int row, col;

    hb_vt_feed(v, "PRI", 3);
    hb_vt_feed(v, "\e[?1049h", 8);
    CHECK(hb_vt_altscreen(v));
    CHECK_EQ_INT(cp_at(v, 0, 0), 0);          /* alt 屏干净 */
    hb_vt_feed(v, "ALT", 3);                  /* 光标仍在保存的 (0,3) */
    CHECK_EQ_INT(cp_at(v, 0, 3), 'A');
    hb_vt_feed(v, "\e[?1049l", 8);
    CHECK(!hb_vt_altscreen(v));
    /* 主屏内容与光标均恢复 */
    CHECK_EQ_INT(cp_at(v, 0, 0), 'P');
    CHECK_EQ_INT(cp_at(v, 0, 2), 'I');
    hb_vt_cursor(v, &row, &col, NULL, NULL, NULL);
    CHECK_EQ_INT(row, 0);
    CHECK_EQ_INT(col, 3);
    hb_vt_free(v);
}

static void test_bulk_viewport(void)
{
    hb_vt *v = mkvt(3, 12, 10);
    const char *text = "first\r\n\e[31msecond\r\n中文\r\nlast";
    hb_vt_feed(v, text, strlen(text));
    hb_cell cells[4 * 12];
    CHECK(hb_vt_copy_cells(v, -1, 4, 12, cells, 48));
    CHECK_EQ_INT(cells[0].chars[0], 'f');
    CHECK_EQ_INT(cells[12].chars[0], 's');
    CHECK_EQ_INT(cells[24].width, 2);
    CHECK_EQ_INT(cells[25].width, 0);
    for (int row = -1; row < 3; row++) for (int col = 0; col < 12; col++) {
        hb_cell single;
        CHECK(hb_vt_get_cell(v, row, col, &single));
        CHECK(memcmp(&single, &cells[(row + 1) * 12 + col], sizeof single) == 0);
    }
    cells[0].chars[0] = 0x1234;
    CHECK(!hb_vt_copy_cells(v, -2, 4, 12, cells, 48));
    CHECK(!hb_vt_copy_cells(v, -1, 4, 12, cells, 47));
    CHECK(!hb_vt_copy_cells(v, 0, 1, 13, cells, 48));
    CHECK_EQ_INT(cells[0].chars[0], 0x1234);
    hb_vt_free(v);
}

static void test_snapshot_restores_current_pen(void)
{
    hb_vt *original=mkvt(3,20,10),*copy=mkvt(3,20,10);
    const char *before="\033[31mOLD\033[32;1m";hb_vt_feed(original,before,strlen(before));
    char *snapshot=NULL;size_t length=0;hb_vt_snapshot_ansi(original,10,&snapshot,&length);hb_vt_feed(copy,snapshot,length);free(snapshot);
    hb_vt_feed(original,"NEW",3);hb_vt_feed(copy,"NEW",3);
    for(int col=3;col<6;col++){
        hb_cell left,right;CHECK(hb_vt_get_cell(original,0,col,&left));CHECK(hb_vt_get_cell(copy,0,col,&right));
        CHECK_EQ_INT(left.chars[0],right.chars[0]);CHECK_EQ_INT(left.fg.type,right.fg.type);CHECK_EQ_INT(left.fg.idx,right.fg.idx);CHECK_EQ_INT(left.attrs,right.attrs);
    }
    hb_vt_free(original);hb_vt_free(copy);
}

static void test_detached_search_snapshot(void)
{
    hb_vt *v = mkvt(2, 12, 4);
    const char *text = "One\r\ntwo\r\nONE\r\nlast";
    hb_vt_feed(v, text, strlen(text));
    hb_vt_search_info info;
    hb_vt_search_snapshot *snapshot = hb_vt_search_snapshot_new(v, &info);
    CHECK(snapshot != NULL);
    CHECK_EQ_INT(info.cols, 12);
    CHECK_EQ_INT(info.first_row, -2);
    CHECK_EQ_INT(info.rows, 4);
    uint64_t generation = hb_vt_generation(v);
    CHECK(info.generation == generation);
    hb_vt_resize(v, 3, 20);
    hb_vt_clear_scrollback(v);
    hb_vt_feed(v, "\x1b[2J", 4);
    hb_vt_free(v);
    hb_vt_match *matches = NULL;
    size_t count = hb_vt_search_snapshot_find(snapshot, "one", true, &matches);
    CHECK_EQ_INT(count, 2);
    if (count == 2) {
        CHECK_EQ_INT(matches[0].row, -2);
        CHECK_EQ_INT(matches[1].row, 0);
        CHECK_EQ_INT(matches[0].col, 0);
        CHECK_EQ_INT(matches[0].len, 3);
    }
    free(matches);
    count = hb_vt_search_snapshot_find(snapshot, "One", false, &matches);
    CHECK_EQ_INT(count, 1);
    free(matches);
    hb_vt_search_snapshot_free(snapshot);
}

/* A one-byte reference cannot use decoded ASCII spans. Compare whole runs
 * against it at transport boundaries, including the cells around wide glyphs
 * and combining marks which arrive in a subsequent write. */
static void check_ascii_stream_equal(hb_vt *run, hb_vt *reference)
{
    CHECK_EQ_INT(hb_vt_scrollback_count(run), hb_vt_scrollback_count(reference));
    CHECK(hb_vt_total_pushed(run) == hb_vt_total_pushed(reference));
    int ar, ac, ashape, br, bc, bshape;
    bool av, ab, bv, bb;
    hb_vt_cursor(run, &ar, &ac, &av, &ab, &ashape);
    hb_vt_cursor(reference, &br, &bc, &bv, &bb, &bshape);
    CHECK(ar == br && ac == bc && av == bv && ab == bb && ashape == bshape);
    int history = hb_vt_scrollback_count(run);
    for (int row = -history; row < 4; row++) {
        CHECK(hb_vt_line_wrapped(run, row) == hb_vt_line_wrapped(reference, row));
        for (int col = 0; col < 13; col++) {
            hb_cell a, b;
            CHECK(hb_vt_get_cell(run, row, col, &a));
            CHECK(hb_vt_get_cell(reference, row, col, &b));
            CHECK(!memcmp(a.chars, b.chars, sizeof a.chars));
            CHECK(a.width == b.width && a.attrs == b.attrs && a.hyperlink == b.hyperlink);
            CHECK(!memcmp(&a.fg, &b.fg, sizeof a.fg) && !memcmp(&a.bg, &b.bg, sizeof a.bg));
        }
    }
    char *a = hb_vt_get_text(run, -history, 0, 3, 13, true);
    char *b = hb_vt_get_text(reference, -history, 0, 3, 13, true);
    CHECK_EQ_STR(a, b); free(a); free(b);
}

static void test_ascii_run_transport_equivalence(void)
{
    const char *cases[][5] = {
        {"abcdefghijklm", "n", "opqrstuvwxyz\r\nnext", NULL},
        {"base", "\xcc\x81", " and e\xcc\x81nd", NULL},
        {"abcdefghijkl", "m", "\xcc\x81", "n", NULL},
        {"\xe4\xb8\xad\xe6\x96\x87", "\033[1;2HABCDEFG", "\033[1;1Hxy", NULL},
        {"0123456789\xe4\xb8\xad", "\033[1;1HABCDEFGHIJK", "Z", NULL},
        {"\033[?7labcdefghijklmnopqrstuv", "more ASCII", "\033[?7hX", NULL},
        {"existing text", "\033[1;2H\033[4hINSERT", "\033[4lreplace", NULL},
        {"\033#6double width line", "\r\n\033#3top", "\r\n\033#4bottom", NULL},
        {"\033(0lqqqk\033(Btext", "\r\n\033[31;2mcolored text", "\033[0mplain", NULL},
        {"\033]8;;https://example.invalid\033\\linked ASCII", "\033]8;;\033\\plain", NULL},
        {"one\r\ntwo\r\nthree\r\nfour\r\nfive", "\r\nsix\r\nseven\r\neight", NULL},
        {"before", "\033[?1049halternate ASCII", "\033[?1049lafter", NULL},
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        hb_vt *run = mkvt(4, 13, 20), *reference = mkvt(4, 13, 20);
        for (size_t j = 0; j < 5 && cases[i][j]; j++) {
            const char *text = cases[i][j]; size_t length = strlen(text);
            hb_vt_feed(run, text, length);
            for (size_t at = 0; at < length; at++) hb_vt_feed(reference, text + at, 1);
            check_ascii_stream_equal(run, reference);
        }
        hb_vt_free(run); hb_vt_free(reference);
    }
    /* A width reduction retains physical cells outside the viewport. A later
     * write must trim the logical used extent just as putglyph does, or hidden
     * text makes an erased bottom row incorrectly enter scrollback on resize. */
    hb_vt *v = mkvt(4, 20, 20);
    const char *hidden = "\033[4;15Hhidden";
    hb_vt_feed(v, hidden, strlen(hidden));
    hb_vt_resize(v, 4, 8);
    const char *replace = "\033[4;1HAB\033[2K\033[H";
    hb_vt_feed(v, replace, strlen(replace));
    hb_vt_resize(v, 3, 8);
    CHECK_EQ_INT(hb_vt_scrollback_count(v), 0);
    hb_vt_free(v);
}

int main(void)

{
    test_ascii_run_transport_equivalence();
    test_snapshot_restores_current_pen();
    test_detached_search_snapshot();
    test_ascii_block_boundaries();
    test_dec_controls();
    test_text_and_sgr();
    test_bulk_viewport();
    test_faint_sgr();
    test_faint_controls_and_saved_pen();
    test_wide_and_wrap();
    test_cursor_wide_cell();
    test_extract_unicode();
    test_non_bmp_text_roundtrip();
    test_utf8_feed_boundaries();
    test_utf8_pending_reset();
    test_utf8_buffer_preserves_osc_bytes();
    test_scrollback();
    test_search();
    test_search_unicode();
    test_total_pushed();
    test_osc_events();
    test_input();
    test_generation();
    test_scroll_region();
    test_insert_delete_line();
    test_insert_delete_char();
    test_bce_erase();
    test_wide_overwrite();
    test_ed3_clears_scrollback();
    test_resize_scrollback_roundtrip();
    test_resize_empty_screen_keeps_cursor_at_top();
    test_resize_prompt_keeps_unused_rows_below_it();
    test_resize_trims_bottom_blanks_before_scrolling_real_output();
    test_resize_preserves_an_explicit_cursor_below_empty_rows();
    test_resize_alternate_screen_does_not_add_blank_primary_history();
    test_resize_alternate_screen_tracks_primary_prompt();
    test_resize_moves_wrap_metadata_with_retained_rows();
    test_ring_eviction();
    test_altscreen_save_restore();
    fprintf(stderr, "test_vt: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
