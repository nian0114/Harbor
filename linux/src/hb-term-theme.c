#include "hb-term-theme.h"

#include <string.h>

#define C(rrggbb) { (((rrggbb) >> 16) & 0xff) / 255.0, \
                    (((rrggbb) >> 8) & 0xff) / 255.0, \
                    ((rrggbb) & 0xff) / 255.0, 1.0 }
#define CA(rrggbb, a) { (((rrggbb) >> 16) & 0xff) / 255.0, \
                        (((rrggbb) >> 8) & 0xff) / 255.0, \
                        ((rrggbb) & 0xff) / 255.0, (a) }

static const HbTermTheme THEMES[] = {
    /* Eight prototype palettes; `ubuntu` remains as a legacy-compatible entry. */
    {
        .id = "harbor",
        .bg = C(0x162028), .fg = C(0xcad6de), .cursor = C(0x5ec49e),
        .bar = C(0x121b22), .line = C(0x1d2a34), .border = C(0x283946),
        .green = C(0x5ec49e), .dim = C(0x7a909e), .muted = C(0x6c8290),
        .title = C(0x9ab0be), .selection = CA(0x6da8d6, 0.25),
        .find = CA(0xdbb870, 0.35), .find_cur = CA(0xdbb870, 0.7),
        .ansi = {
            C(0x283946), C(0xe07a7a), C(0x5ec49e), C(0xdbb870),
            C(0x6da8d6), C(0xb198cd), C(0x5fb8cc), C(0xcad6de),
            C(0x6c8290), C(0xe07a7a), C(0x5ec49e), C(0xdbb870),
            C(0x6da8d6), C(0xb198cd), C(0x5fb8cc), C(0xe2ecef),
        },
    },
    {
        .id = "nord",
        .bg = C(0x2e3440), .fg = C(0xd8dee9), .cursor = C(0xa3be8c),
        .bar = C(0x272c36), .line = C(0x353c4a), .border = C(0x434c5e),
        .green = C(0xa3be8c), .dim = C(0x7b88a1), .muted = C(0x76839b),
        .title = C(0xaeb9cc), .selection = CA(0x81a1c1, 0.25),
        .find = CA(0xebcb8b, 0.35), .find_cur = CA(0xebcb8b, 0.7),
        .ansi = {
            C(0x434c5e), C(0xd06f79), C(0xa3be8c), C(0xebcb8b),
            C(0x81a1c1), C(0xb48ead), C(0x88c0d0), C(0xd8dee9),
            C(0x76839b), C(0xd06f79), C(0xa3be8c), C(0xebcb8b),
            C(0x81a1c1), C(0xb48ead), C(0x88c0d0), C(0xeceff4),
        },
    },
    {
        .id = "catppuccin",
        .bg = C(0x1e1e2e), .fg = C(0xcdd6f4), .cursor = C(0xa6e3a1),
        .bar = C(0x181825), .line = C(0x28283d), .border = C(0x363650),
        .green = C(0xa6e3a1), .dim = C(0x7f849c), .muted = C(0x777c94),
        .title = C(0xa6adc8), .selection = CA(0x89b4fa, 0.25),
        .find = CA(0xf9e2af, 0.35), .find_cur = CA(0xf9e2af, 0.7),
        .ansi = {
            C(0x363650), C(0xf38ba8), C(0xa6e3a1), C(0xf9e2af),
            C(0x89b4fa), C(0xcba6f7), C(0x89dceb), C(0xcdd6f4),
            C(0x777c94), C(0xf38ba8), C(0xa6e3a1), C(0xf9e2af),
            C(0x89b4fa), C(0xcba6f7), C(0x89dceb), C(0xe4e9fc),
        },
    },
    {
        .id = "gruvbox",
        .bg = C(0x282828), .fg = C(0xd4be98), .cursor = C(0xa9b665),
        .bar = C(0x1d2021), .line = C(0x32302f), .border = C(0x45403d),
        .green = C(0xa9b665), .dim = C(0x928374), .muted = C(0x887a6c),
        .title = C(0xbdae93), .selection = CA(0x7daea3, 0.25),
        .find = CA(0xd8a657, 0.35), .find_cur = CA(0xd8a657, 0.7),
        .ansi = {
            C(0x45403d), C(0xea6962), C(0xa9b665), C(0xd8a657),
            C(0x7daea3), C(0xd3869b), C(0x89b482), C(0xd4be98),
            C(0x887a6c), C(0xea6962), C(0xa9b665), C(0xd8a657),
            C(0x7daea3), C(0xd3869b), C(0x89b482), C(0xebdbb2),
        },
    },
    {
        .id = "everforest",
        .bg = C(0x272e33), .fg = C(0xd3c6aa), .cursor = C(0xa7c080),
        .bar = C(0x21272b), .line = C(0x303940), .border = C(0x3d4850),
        .green = C(0xa7c080), .dim = C(0x859289), .muted = C(0x7a8478),
        .title = C(0x9da9a0), .selection = CA(0x7fbbb3, 0.25),
        .find = CA(0xdbbc7f, 0.35), .find_cur = CA(0xdbbc7f, 0.7),
        .ansi = {
            C(0x3d4850), C(0xe67e80), C(0xa7c080), C(0xdbbc7f),
            C(0x7fbbb3), C(0xd699b6), C(0x83c092), C(0xd3c6aa),
            C(0x7a8478), C(0xe67e80), C(0xa7c080), C(0xdbbc7f),
            C(0x7fbbb3), C(0xd699b6), C(0x83c092), C(0xe4dcc8),
        },
    },
    {
        .id = "solarized",
        .bg = C(0x002b36), .fg = C(0x93a1a1), .cursor = C(0x859900),
        .bar = C(0x073642), .line = C(0x0b3f4c), .border = C(0x14505e),
        .green = C(0x859900), .dim = C(0x657b83), .muted = C(0x586e75),
        .title = C(0x839496), .selection = CA(0x268bd2, 0.25),
        .find = CA(0xb58900, 0.35), .find_cur = CA(0xb58900, 0.7),
        .ansi = {
            C(0x14505e), C(0xdc322f), C(0x859900), C(0xb58900),
            C(0x268bd2), C(0xd33682), C(0x2aa198), C(0x93a1a1),
            C(0x586e75), C(0xdc322f), C(0x859900), C(0xb58900),
            C(0x268bd2), C(0xd33682), C(0x2aa198), C(0xeee8d5),
        },
    },
    {
        .id = "paper-warm",
        .bg = C(0xfdf6e3), .fg = C(0x586e75), .cursor = C(0x5f8700),
        .bar = C(0xf3ecd8), .line = C(0xe8e0ca), .border = C(0xd8cfb8),
        .green = C(0x5f8700), .dim = C(0x93a1a1), .muted = C(0x839496),
        .title = C(0x586e75), .selection = CA(0x1e70b8, 0.25),
        .find = CA(0x9c7100, 0.35), .find_cur = CA(0x9c7100, 0.7),
        .ansi = {
            C(0xd8cfb8), C(0xc9302c), C(0x5f8700), C(0x9c7100),
            C(0x1e70b8), C(0xa43e82), C(0x1f867e), C(0x586e75),
            C(0x839496), C(0xc9302c), C(0x5f8700), C(0x9c7100),
            C(0x1e70b8), C(0xa43e82), C(0x1f867e), C(0x073642),
        },
    },
    {
        .id = "light",
        .bg = C(0xf2f5f7), .fg = C(0x334155), .cursor = C(0x1f845a),
        .bar = C(0xe7ecef), .line = C(0xdce3e8), .border = C(0xcbd5dd),
        .green = C(0x1f845a), .dim = C(0x7c8b9c), .muted = C(0x7c8b9c),
        .title = C(0x475569), .selection = CA(0x2563eb, 0.25),
        .find = CA(0xa16207, 0.35), .find_cur = CA(0xa16207, 0.7),
        .ansi = {
            C(0xcbd5dd), C(0xc8373d), C(0x1f845a), C(0xa16207),
            C(0x2563eb), C(0x8357b5), C(0x0e7490), C(0x334155),
            C(0x7c8b9c), C(0xc8373d), C(0x1f845a), C(0xa16207),
            C(0x2563eb), C(0x8357b5), C(0x0e7490), C(0x0f172a),
        },
    },
    {
        .id = "ubuntu",
        .bg = C(0x2c1024), .fg = C(0xdfd6dc), .cursor = C(0x8cc265),
        .bar = C(0x230c1c), .line = C(0x3a1830), .border = C(0x4e2342),
        .green = C(0x8cc265), .dim = C(0x9e8797), .muted = C(0x8f7888),
        .title = C(0xc7b4c1), .selection = CA(0x7aa6da, 0.25),
        .find = CA(0xdeb974, 0.35), .find_cur = CA(0xdeb974, 0.7),
        .ansi = {
            C(0x4e2342), C(0xe07676), C(0x8cc265), C(0xdeb974),
            C(0x7aa6da), C(0xb68cc7), C(0x67b7c7), C(0xdfd6dc),
            C(0x8f7888), C(0xe07676), C(0x8cc265), C(0xdeb974),
            C(0x7aa6da), C(0xb68cc7), C(0x67b7c7), C(0xf2edf0),
        },
    },
};
#define N_THEMES (sizeof THEMES / sizeof THEMES[0])

const HbTermTheme *hb_term_theme_get(const char *id)
{
    size_t i;
    for (i = 0; i < N_THEMES; i++)
        if (id && !strcmp(id, THEMES[i].id))
            return &THEMES[i];
    return &THEMES[0];
}

void hb_term_theme_indexed(const HbTermTheme *t, int idx, GdkRGBA *out)
{
    static const int levels[6] = { 0, 95, 135, 175, 215, 255 };
    int n;

    if (idx < 0) idx = 0;
    if (idx > 255) idx = 255;
    if (idx < 16) {
        *out = t->ansi[idx];
        return;
    }
    if (idx < 232) {                 /* 6×6×6 cube */
        n = idx - 16;
        out->red   = levels[n / 36] / 255.0;
        out->green = levels[(n / 6) % 6] / 255.0;
        out->blue  = levels[n % 6] / 255.0;
        out->alpha = 1.0;
        return;
    }
    n = 8 + (idx - 232) * 10;        /* 232-255 grayscale */
    out->red = out->green = out->blue = n / 255.0;
    out->alpha = 1.0;
}

/* ------------------------- 运行时生成 chrome CSS ------------------------- */

static void hex_rgb(const GdkRGBA *c, char out[8])
{
    g_snprintf(out, 8, "#%02x%02x%02x",
               (int)(c->red * 255.0 + 0.5),
               (int)(c->green * 255.0 + 0.5),
               (int)(c->blue * 255.0 + 0.5));
}

void hb_term_theme_install_css(void)
{
    static gboolean done = FALSE;
    GtkCssProvider *prov;
    GString *s;
    size_t i;
    char bar[8], line[8], border[8], green[8], dim[8], muted[8],
         title[8], bg[8], fg[8];

    if (done)
        return;
    done = TRUE;

    s = g_string_new(NULL);
    for (i = 0; i < N_THEMES; i++) {
        const HbTermTheme *t = &THEMES[i];
        hex_rgb(&t->bar, bar);   hex_rgb(&t->line, line);
        hex_rgb(&t->border, border); hex_rgb(&t->green, green);
        hex_rgb(&t->dim, dim);   hex_rgb(&t->muted, muted);
        hex_rgb(&t->title, title); hex_rgb(&t->bg, bg);
        hex_rgb(&t->fg, fg);
        g_string_append_printf(s,
            ".hb-term-view.theme-%s { background-color: %s; }\n"
            ".hb-term-view.theme-%s .hb-term-toolbar {"
            "  background-color: %s; border-bottom: 1px solid %s; }\n"
            ".hb-term-view.theme-%s .hb-term-status {"
            "  background-color: %s; border-top: 1px solid %s; color: %s; }\n"
            ".hb-term-view.theme-%s .hb-term-tt { color: %s; }\n"
            ".hb-term-view.theme-%s .hb-term-ok { color: %s; }\n"
            ".hb-term-view.theme-%s .hb-term-warn { color: %s; }\n"
            ".hb-term-view.theme-%s .hb-term-dead {"
            "  color: %s; background-color: alpha(%s, .85); }\n"
            ".hb-term-view.theme-%s .hb-term-sb trough {"
            "  background: none; border: none; }\n"
            ".hb-term-view.theme-%s .hb-term-sb slider {"
            "  background-color: %s; border-radius: 5px;"
            "  min-width: 6px; min-height: 30px; }\n"
            /* find bar 按终端主题取色（原型 .find-bar 的 --t-* 变量） */
            ".hb-term-view.theme-%s .find-bar {"
            "  background-color: %s; border-bottom: 1px solid %s;"
            "  color: %s; }\n"
            ".hb-term-view.theme-%s .find-bar entry {"
            "  background-color: %s; border-color: %s;"
            "  color: %s; caret-color: %s; }\n"
            ".hb-term-view.theme-%s .find-bar entry:focus-within {"
            "  border-color: #2f7cf6; }\n"
            ".hb-term-view.theme-%s .find-bar .f-count { color: %s; }\n"
            ".hb-term-view.theme-%s .find-bar button.icon-btn {"
            "  color: %s; }\n"
            ".hb-term-view.theme-%s .find-bar button.icon-btn:hover {"
            "  background-color: %s; }\n"
            /* workspace pane-head / assist 走同一组主题色 */
            ".hb-term-view.theme-%s .pane-head {"
            "  background-color: %s; border-bottom: 1px solid %s;"
            "  color: %s; }\n"
            ".hb-term-view.theme-%s .assist {"
            "  background-color: %s; border-left: 1px solid %s;"
            "  color: %s; }\n"
            ".hb-term-view.theme-%s .pane-head-btn { color: %s; }\n",
            t->id, bg,
            t->id, bar, line,
            t->id, bar, line, muted,
            t->id, title,
            t->id, green,
            t->id, dim,
            t->id, dim, bar,
            t->id,
            t->id, border,
            t->id, bar, line, title,
            t->id, line, border, fg, fg,
            t->id,
            t->id, dim,
            t->id, title,
            t->id, line,
            t->id, bar, line, title,
            t->id, bar, line, dim,
            t->id, title);
        /* light 主题的 "ended" 黄：保持 e8c66a 在所有主题（原型固定色） */
    }
    /* 会话结束的黄统一用原型色 e8c66a（light 主题下仍可读） */
    g_string_append(s,
        ".hb-term-view .hb-term-ended { color: #e8c66a; }\n");

    prov = gtk_css_provider_new();
    gtk_css_provider_load_from_string(prov, s->str);
    gtk_style_context_add_provider_for_display(
        gdk_display_get_default(), GTK_STYLE_PROVIDER(prov),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(prov);
    g_string_free(s, TRUE);
}
