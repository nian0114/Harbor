/* Exercise production input dispatch with actual GTK widgets and external VT. */
#include "../src/hb-terminal.c"

static GString *delivered;
static guint buffered, mirrored;
static void output(const char *bytes, size_t size, void *data)
{ (void)data; g_string_append_len(delivered, bytes, size); }
static void offline_input(HbTerminal *t, const hb_input_event *event, gpointer data)
{
    (void)t; (void)data;
    g_assert_cmpint(event->kind, ==, HB_INPUT_EVENT_PASTE);
    g_assert_cmpmem(event->bytes, event->len, "paste", 5); buffered++;
}
static void mirror(HbTerminal *t, const hb_terminal_mirror_event *event, gpointer data)
{ (void)t; (void)event; (void)data; mirrored++; }

static void clipboard_boundaries(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(24, 80, 100);
    g_assert_nonnull(v);
    delivered = g_string_new(NULL);
    buffered = mirrored = 0;
    hb_vt_set_output_fn(v, output, NULL);
    hb_terminal_set_external_vt(t, v);
    hb_terminal_set_external_writable(t, TRUE);
    hb_terminal_set_input_mirror(t, mirror, NULL);
    g_signal_connect(t, "offline-input", G_CALLBACK(offline_input), NULL);

    PasteRequest *request = paste_request_new(t);
    paste_request_apply(request, "paste");
    g_assert_cmpstr(delivered->str, ==, "paste");
    paste_request_free(request);
    g_string_truncate(delivered, 0);

    request = paste_request_new(t);
    hb_terminal_set_external_writable(t, FALSE);
    paste_request_apply(request, "paste");
    g_assert_cmpuint(buffered, ==, 0); /* Permission changed during read. */
    paste_request_free(request);

    hb_terminal_set_external_writable(t, TRUE);
    request = paste_request_new(t);
    hb_terminal_set_offline_capture(t, TRUE);
    paste_request_apply(request, "paste");
    g_assert_cmpuint(buffered, ==, 0); /* Old paste cannot enter a new queue. */
    paste_request_free(request);
    request = paste_request_new(t);
    paste_request_apply(request, "paste");
    g_assert_cmpuint(buffered, ==, 1);
    g_assert_cmpuint(mirrored, ==, 0);
    g_assert_cmpuint(delivered->len, ==, 0);
    paste_request_free(request);

    request = paste_request_new(t);
    hb_terminal_set_session(t, NULL);
    paste_request_apply(request, "paste");
    g_assert_cmpuint(buffered, ==, 1);
    paste_request_free(request);

    request = paste_request_new(t);
    g_object_run_dispose(G_OBJECT(t));
    paste_request_apply(request, "paste");
    g_assert_cmpuint(buffered, ==, 1);
    g_object_unref(t);
    paste_request_apply(request, "paste"); /* Weak reference after finalization. */
    paste_request_free(request);
    hb_vt_free(v);
    g_string_free(delivered, TRUE);
}

typedef struct {
    hb_input_event events[8];
    guint count, refused;
    GString *text;
} CapturedInput;
static void capture_event(HbTerminal *t, const hb_input_event *event, CapturedInput *capture)
{
    (void)t;
    g_assert_cmpuint(capture->count, <, G_N_ELEMENTS(capture->events));
    capture->events[capture->count++] = *event;
    if (event->bytes) g_string_append_len(capture->text, event->bytes, event->len);
}
static void refused_event(HbTerminal *t, const char *text, CapturedInput *capture)
{ (void)t; (void)text; capture->refused++; }

static void typed_keys_and_ime(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *vt = hb_vt_new(24, 80, 100);
    GtkEventController *controller = gtk_event_controller_key_new();
    CapturedInput capture = { .text=g_string_new(NULL) };
    delivered = g_string_new(NULL); mirrored = 0;
    hb_vt_set_output_fn(vt, output, NULL);
    hb_terminal_set_external_vt(t, vt);
    hb_terminal_set_external_writable(t, TRUE);
    hb_terminal_set_offline_capture(t, TRUE);
    hb_terminal_set_input_mirror(t, mirror, NULL);
    g_signal_connect(t, "offline-input", G_CALLBACK(capture_event), &capture);
    g_signal_connect(t, "dead-input", G_CALLBACK(refused_event), &capture);
    const guint keys[] = { GDK_KEY_Up, GDK_KEY_ISO_Left_Tab, GDK_KEY_space,
                           GDK_KEY_f, GDK_KEY_F12, GDK_KEY_Return };
    const GdkModifierType mods[] = { 0, 0, GDK_CONTROL_MASK, GDK_ALT_MASK, 0, 0 };
    for (guint i=0; i<G_N_ELEMENTS(keys); i++)
        g_assert_true(on_key_pressed(GTK_EVENT_CONTROLLER_KEY(controller), keys[i], 0, mods[i], t));
    on_im_commit(t->im, "\xe4\xb8\xad\xe6\x96\x87", t);
    g_assert_cmpuint(capture.count, ==, 7);
    g_assert_cmpint(capture.events[0].key, ==, HB_KEY_UP);
    g_assert_cmpint(capture.events[1].key, ==, HB_KEY_TAB);
    g_assert_cmpint(capture.events[1].mods, ==, HB_MOD_SHIFT);
    g_assert_cmpint(capture.events[2].kind, ==, HB_INPUT_EVENT_UNICHAR);
    g_assert_cmpuint(capture.events[2].unichar, ==, ' ');
    g_assert_cmpint(capture.events[2].mods, ==, HB_MOD_CTRL);
    g_assert_cmpint(capture.events[3].mods, ==, HB_MOD_ALT);
    g_assert_cmpint(capture.events[4].key, ==, HB_KEY_F1 + 11);
    g_assert_cmpint(capture.events[5].key, ==, HB_KEY_ENTER);
    g_assert_cmpint(capture.events[6].kind, ==, HB_INPUT_EVENT_RAW);
    g_assert_cmpstr(capture.text->str, ==, "\xe4\xb8\xad\xe6\x96\x87");
    g_assert_cmpuint(delivered->len, ==, 0);
    g_assert_cmpuint(mirrored, ==, 0);
    /* A read-only viewer gets refusal feedback, never recovery events. */
    hb_terminal_set_offline_capture(t, FALSE);
    hb_terminal_set_external_writable(t, FALSE);
    g_assert_true(on_key_pressed(GTK_EVENT_CONTROLLER_KEY(controller), GDK_KEY_Up, 0, 0, t));
    g_assert_cmpuint(capture.refused, ==, 1);
    g_assert_cmpuint(capture.count, ==, 7);
    g_assert_cmpuint(delivered->len, ==, 0);
    g_object_unref(controller);
    g_object_unref(t);
    hb_vt_free(vt);
    g_string_free(capture.text, TRUE); g_string_free(delivered, TRUE);
}

static void viewport_copy(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(3, 12, 20);
    const char *text = "\x1b[31mA\xe4\xb8\xad" "e\xcc\x81\r\nsecond\r\nthird\r\nfourth";
    hb_vt_feed(v, text, strlen(text));
    hb_vt_lock(v);
    g_assert_cmpint(hb_vt_scrollback_count(v), >, 0);
    g_assert_true(copy_viewport(t, v, -1, 3, 12));
    hb_cell *allocation = t->frame_cells;
    g_assert_cmpuint(t->frame_cells[1].chars[0], ==, 0x4e2d);
    g_assert_cmpuint(t->frame_cells[1].width, ==, 2);
    g_assert_cmpuint(t->frame_cells[3].chars[1], ==, 0x301);
    for (int row = 0; row < 3; row++) {
        for (int col = 0; col < 12; col++) {
            hb_cell expected;
            g_assert_true(hb_vt_get_cell(v, row - 1, col, &expected));
            hb_cell *actual = &t->frame_cells[row * 12 + col];
            g_assert_cmpmem(actual->chars, sizeof actual->chars, expected.chars, sizeof expected.chars);
            g_assert_cmpuint(actual->width, ==, expected.width);
            g_assert_cmpuint(actual->attrs, ==, expected.attrs);
            g_assert_cmpuint(actual->fg.type, ==, expected.fg.type);
            g_assert_cmpuint(actual->fg.idx, ==, expected.fg.idx);
        }
    }
    g_assert_true(copy_viewport(t, v, 0, 3, 12));
    g_assert_true(allocation == t->frame_cells);
    hb_vt_feed(v, "\x1b[?1049h\x1b[HALT", 14);
    g_assert_true(copy_viewport(t, v, 0, 3, 12));
    g_assert_cmpuint(t->frame_cells[0].chars[0], ==, 'A');
    g_assert_cmpuint(t->frame_cells[1].chars[0], ==, 'L');
    hb_vt_resize(v, 8, 24);
    g_assert_true(copy_viewport(t, v, 0, 8, 24));
    g_assert_cmpuint(t->frame_capacity, >=, 192);
    g_assert_false(copy_viewport(t, v, 0, 0, 24));
    hb_vt_unlock(v);
    g_object_unref(t);
    hb_vt_free(v);
}

static GBytes *draw_layout_pixels(HbTerminal *t, const GdkRGBA *color, guint16 attrs)
{
    GtkSnapshot *snapshot = gtk_snapshot_new();
    append_run(t, snapshot, gtk_widget_get_pango_context(GTK_WIDGET(t)),
               "cache e\xcc\x81 \xe4\xb8\xad", 4, 4, color, attrs);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 360, 80);
    cairo_t *cr = cairo_create(surface);
    gsk_render_node_draw(node, cr);
    cairo_surface_flush(surface);
    GBytes *pixels = g_bytes_new(cairo_image_surface_get_data(surface),
                                cairo_image_surface_get_stride(surface) * 80);
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    gsk_render_node_unref(node);
    return pixels;
}

static void layout_cache_colors(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    const GdkRGBA red = {1, 0, 0, 1}, blue = {0, 0, 1, .5};
    const guint16 styles[] = {0, HB_ATTR_BOLD | HB_ATTR_ITALIC,
        HB_ATTR_UNDERLINE, HB_ATTR_DUNDERLINE, HB_ATTR_CURLY, HB_ATTR_STRIKE};
    for (guint i = 0; i < G_N_ELEMENTS(styles); i++) {
        GBytes *before = draw_layout_pixels(t, &red, styles[i]);
        GBytes *cached = draw_layout_pixels(t, &blue, styles[i]);
        g_assert_false(g_bytes_equal(before, cached));
        clear_run_layouts(t);
        GBytes *fresh = draw_layout_pixels(t, &blue, styles[i]);
        g_assert_true(g_bytes_equal(cached, fresh));
        g_bytes_unref(before); g_bytes_unref(cached); g_bytes_unref(fresh);
    }
    g_object_unref(t);
}

static void wide_glyph_bounds(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    PangoContext *ctx = gtk_widget_get_pango_context(GTK_WIDGET(t));
    const char *samples[] = { "\xe4\xb8\xad", "\xe3\x81\x82", "\xed\x95\x9c" };
    const double sizes[] = {10, 13, 20};
    const GdkRGBA color = {1, 1, 1, 1};
    for (guint size = 0; size < G_N_ELEMENTS(sizes); size++) {
        hb_terminal_set_font(t, "Monospace", sizes[size], 1.2);
        for (guint i = 0; i < G_N_ELEMENTS(samples); i++) {
            for (int compact = 0; compact < 2; compact++) {
                if (compact) { t->cw = 3; t->ch = 5; }
                GtkSnapshot *snap = gtk_snapshot_new();
                append_wide_cell(t, snap, ctx, samples[i], 20, 30, &color, HB_ATTR_BOLD);
                GskRenderNode *node = gtk_snapshot_free_to_node(snap);
                g_assert_nonnull(node);
                graphene_rect_t bounds;
                gsk_render_node_get_bounds(node, &bounds);
                /* GSK glyph bounds include pixel-rounded raster padding. */
                g_assert_cmpfloat(bounds.origin.x, >=, 19);
                g_assert_cmpfloat(bounds.origin.y, >=, 29);
                g_assert_cmpfloat(bounds.origin.x + bounds.size.width, <=, 21 + 2*t->cw);
                g_assert_cmpfloat(bounds.origin.y + bounds.size.height, <=, 31 + t->ch);
                gsk_render_node_unref(node);
                update_metrics(t);
            }
        }
    }
    g_object_unref(t);
}

static void font_geometry(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    PangoContext *ctx = gtk_widget_get_pango_context(GTK_WIDGET(t));
    g_assert_true(pango_font_description_get_size_is_absolute(t->fdesc));
    g_assert_cmpfloat_with_epsilon(t->ch, 19.5, .0001);
    const double sizes[] = {10, 13, 20};
    const double spacing[] = {1.2, 1.5, 2.0};
    for (guint i = 0; i < G_N_ELEMENTS(sizes); i++) {
        for (guint j = 0; j < G_N_ELEMENTS(spacing); j++) {
            hb_terminal_set_font(t, "Monospace", sizes[i], spacing[j]);
            g_assert_true(pango_font_description_get_size_is_absolute(t->fdesc));
            g_assert_cmpfloat_with_epsilon(t->ch, sizes[i] * spacing[j], .0001);
            PangoLayout *layout = run_layout(t, ctx, "geometry", 0);
            int width96, height96, width192, height192;
            pango_cairo_context_set_resolution(ctx, 96);
            pango_layout_context_changed(layout);
            pango_layout_get_pixel_size(layout, &width96, &height96);
            pango_cairo_context_set_resolution(ctx, 192);
            pango_layout_context_changed(layout);
            pango_layout_get_pixel_size(layout, &width192, &height192);
            g_assert_cmpint(width96, ==, width192);
            g_assert_cmpint(height96, ==, height192);
            g_object_unref(layout);
        }
    }
    hb_terminal_set_font(t, "Monospace", NAN, INFINITY);
    g_assert_cmpfloat_with_epsilon(t->font_px, 13, .0001);
    g_assert_cmpfloat_with_epsilon(t->ch, 19.5, .0001);
    g_object_unref(t);
}

static void layout_cache(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    PangoContext *ctx = gtk_widget_get_pango_context(GTK_WIDGET(t));
    PangoLayout *a = run_layout(t, ctx, "cache", 0);
    PangoLayout *b = run_layout(t, ctx, "cache", HB_ATTR_DIM);
    g_assert_true(a == b); /* color-only attributes must not reshape */
    g_object_unref(b);
    b = run_layout(t, ctx, "cache", HB_ATTR_BOLD);
    g_assert_true(a != b);
    g_assert_cmpint(pango_font_description_get_weight(pango_layout_get_font_description(b)), ==, PANGO_WEIGHT_BOLD);
    g_object_unref(b);
    pango_context_changed(ctx);
    b = run_layout(t, ctx, "cache", 0);
    g_assert_true(a != b);
    g_object_unref(a); a = b;
    hb_terminal_set_font(t, "Monospace", 21, 1.2);
    b = run_layout(t, ctx, "cache", 0);
    g_assert_true(a != b);
    g_assert_cmpint(pango_font_description_get_size(pango_layout_get_font_description(b)), ==, 21 * PANGO_SCALE);
    g_object_unref(a); g_object_unref(b);
    /* Long and continually changing output cannot grow retained layouts forever. */
    for (int i = 0; i < 800; i++) {
        char text[1024]; memset(text, 'x', sizeof text);
        g_snprintf(text, 16, "%d", i);
        text[strlen(text)] = 'x'; text[sizeof text - 1] = 0;
        b = run_layout(t, ctx, text, 0); g_object_unref(b);
        g_assert_cmpuint(t->run_lru.length, <=, RUN_CACHE_ENTRIES);
        g_assert_cmpuint(t->run_bytes, <=, RUN_CACHE_BYTES);
        g_assert_cmpuint(g_hash_table_size(t->run_layouts), ==, t->run_lru.length);
    }
    guint count = t->run_lru.length;
    char *long_text = g_strnfill(RUN_CACHE_TEXT_LIMIT + 1, 'x');
    b = run_layout(t, ctx, long_text, 0); g_object_unref(b); g_free(long_text);
    g_assert_cmpuint(t->run_lru.length, ==, count);
    hb_terminal_set_session(t, NULL);
    g_assert_cmpuint(t->run_lru.length, ==, 0);
    g_assert_cmpuint(t->run_bytes, ==, 0);
    /* Recently used entries survive churn; older entries are evicted. */
    a = run_layout(t, ctx, "hot", 0);
    for (int i = 0; i < RUN_CACHE_ENTRIES + 10; i++) {
        char text[32]; g_snprintf(text, sizeof text, "entry-%d", i);
        b = run_layout(t, ctx, text, 0); g_object_unref(b);
        b = run_layout(t, ctx, "hot", 0);
        g_assert_true(a == b); g_object_unref(b);
    }
    g_assert_null(g_hash_table_lookup(t->run_layouts, "0:entry-0"));
    g_object_unref(a);
    g_object_run_dispose(G_OBJECT(t));
    g_assert_cmpuint(t->run_lru.length, ==, 0);
    g_object_unref(t);
}

/* Optional microbenchmark: no timing threshold in the functional suite.
 * Force shaping via extents; measure repeated rows and unique-output churn.
 * Cold mode includes cache clear/allocation overhead, not a historical binary. */
static void benchmark_layouts(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    PangoContext *ctx = gtk_widget_get_pango_context(GTK_WIDGET(t));
    const guint iterations = 10000;
    guint64 checksum = 0;
    g_print("{\"benchmark\":\"linux-pango-layout\",\"iterations\":%u,"
            "\"gtk\":\"%u.%u.%u\",\"pango\":\"%s\",\"samples\":[",
            iterations, gtk_get_major_version(), gtk_get_minor_version(),
            gtk_get_micro_version(), pango_version_string());
    for (guint pass = 0; pass < 6; pass++) {
        clear_run_layouts(t);
        gboolean cold = pass % 2 == 0;
        gboolean unique = pass >= 4;
        /* First pair warms font machinery; subsequent pairs are also reported. */
        gint64 start = g_get_monotonic_time();
        for (guint i = 0; i < iterations; i++) {
            char text[256];
            g_snprintf(text, sizeof text,
                "%08u build output: e\xcc\x81 \xe4\xb8\xad\xe6\x96\x87 abcdefghijklmnopqrstuvwxyz 0123456789",
                unique ? i : i % 24);
            if (cold) clear_run_layouts(t);
            PangoLayout *layout = run_layout(t, ctx, text, i % 2 ? HB_ATTR_BOLD : 0);
            int width, height;
            pango_layout_get_pixel_size(layout, &width, &height);
            checksum += (guint64)width + height;
            g_object_unref(layout);
        }
        gint64 elapsed = g_get_monotonic_time() - start;
        g_print("%s{\"mode\":\"%s\",\"unique\":%s,\"elapsed_us\":%" G_GINT64_FORMAT
                ",\"entries\":%u,\"text_bytes\":%" G_GSIZE_FORMAT "}",
                pass ? "," : "", cold ? "cold" : "cached", unique ? "true" : "false",
                elapsed, t->run_lru.length, t->run_bytes);
    }
    g_print("],\"checksum\":%" G_GUINT64_FORMAT "}\n", checksum);
    g_object_unref(t);
}

static gboolean contains_label(GtkWidget *widget, const char *text)
{
    if (GTK_IS_LABEL(widget) && !strcmp(gtk_label_get_text(GTK_LABEL(widget)), text))
        return TRUE;
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child))
        if (contains_label(child, text)) return TRUE;
    return FALSE;
}

static void font_preferences(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    const char *aliases[] = {"system", "ui-monospace", "Monospace"};
    for (guint i = 0; i < G_N_ELEMENTS(aliases); i++) {
        hb_terminal_set_font(t, aliases[i], 13, 1.5);
        g_assert_cmpstr(t->font_family, ==, aliases[i]);
        g_assert_cmpstr(pango_font_description_get_family(t->fdesc), ==, "Monospace");
        g_assert_cmpfloat(t->font_px, ==, 13);
        g_assert_cmpfloat(t->line_h, ==, 1.5);
    }
    const char *choices[] = {"Monospace", "system", NULL};
    GtkWidget *dropdown = g_object_ref_sink(gtk_drop_down_new_from_strings(choices));
    hb_font_install_factory(GTK_DROP_DOWN(dropdown));
    GtkWidget *window = gtk_window_new();
    gtk_window_set_child(GTK_WINDOW(window), dropdown);
    gtk_window_present(GTK_WINDOW(window));
    GtkStringList *model = GTK_STRING_LIST(gtk_drop_down_get_model(GTK_DROP_DOWN(dropdown)));
    const char *requested[] = {"Harbor Missing Font", "SF Mono", "Menlo", "Fira Code", "system"};
    for (guint i = 0; i < G_N_ELEMENTS(requested); i++) {
        hb_font_select_requested(GTK_DROP_DOWN(dropdown), requested[i]);
        guint count = g_list_model_get_n_items(G_LIST_MODEL(model));
        hb_font_select_requested(GTK_DROP_DOWN(dropdown), requested[i]);
        g_assert_cmpuint(g_list_model_get_n_items(G_LIST_MODEL(model)), ==, count);
        guint index = gtk_drop_down_get_selected(GTK_DROP_DOWN(dropdown));
        const char *saved = gtk_string_list_get_string(model, index);
        g_assert_cmpstr(saved, ==, requested[i]);
        hb_terminal_set_font(t, saved, 20, 1.2);
        g_assert_cmpstr(t->font_family, ==, requested[i]);
        g_assert_cmpstr(pango_font_description_get_family(t->fdesc), ==, hb_font_family_stack(saved));
        g_assert_cmpfloat(t->font_px, ==, 20);
        g_assert_cmpfloat(t->line_h, ==, 1.2);
    }
    hb_font_select_requested(GTK_DROP_DOWN(dropdown), NULL);
    g_assert_cmpuint(gtk_drop_down_get_selected(GTK_DROP_DOWN(dropdown)), ==, 0);
    hb_font_select_requested(GTK_DROP_DOWN(dropdown), "system");
    for (int i = 0; i < 20; i++) {
        while (g_main_context_iteration(NULL, FALSE));
        g_usleep(1000);
    }
    g_assert_true(contains_label(dropdown, _("系统默认（等宽）")));
    g_assert_cmpstr(gtk_string_list_get_string(model,
        gtk_drop_down_get_selected(GTK_DROP_DOWN(dropdown))), ==, "system");
    hb_font_select_requested(GTK_DROP_DOWN(dropdown), "Harbor Missing Font");
    while (g_main_context_iteration(NULL, FALSE));
    g_assert_true(contains_label(dropdown, "Harbor Missing Font"));
    gtk_window_destroy(GTK_WINDOW(window));
    g_object_unref(dropdown);
    g_object_unref(t);
}

static GBytes *terminal_pixels(HbTerminal *t)
{
    GtkSnapshot *snapshot = gtk_snapshot_new();
    hb_terminal_snapshot(GTK_WIDGET(t), snapshot);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 320, 160);
    cairo_t *cr = cairo_create(surface);
    gsk_render_node_draw(node, cr);
    cairo_surface_flush(surface);
    GBytes *pixels = g_bytes_new(cairo_image_surface_get_data(surface), 320 * 160 * 4);
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    gsk_render_node_unref(node);
    return pixels;
}

static void bell_edge(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(4, 20, 10);
    hb_terminal_set_external_vt(t, v);
    gtk_widget_allocate(GTK_WIDGET(t), 320, 160, -1, NULL);
    hb_vt_feed(v, "Visible text", 12);
    const char *themes[] = {"harbor", "light"};
    for (guint i = 0; i < G_N_ELEMENTS(themes); i++) {
        hb_terminal_set_theme(t, hb_term_theme_get(themes[i]));
        GBytes *before = terminal_pixels(t);
        gint64 start = g_get_monotonic_time();
        show_bell(t);
        GSource *source = g_main_context_find_source_by_id(NULL, t->flash_src);
        gint64 deadline = g_source_get_ready_time(source);
        g_assert_cmpint(deadline - start, >=, 180000);
        GBytes *during = terminal_pixels(t);
        const guint32 *a = g_bytes_get_data(before, NULL);
        const guint32 *b = g_bytes_get_data(during, NULL);
        guint changed = 0;
        for (int y = 0; y < 160; y++) for (int x = 0; x < 320; x++) {
            if (x >= 2 && x < 318 && y >= 2 && y < 158)
                g_assert_cmphex(a[y * 320 + x], ==, b[y * 320 + x]);
            else changed += a[y * 320 + x] != b[y * 320 + x];
        }
        g_assert_cmpuint(changed, >, 0);
        guint previous = t->flash_src;
        show_bell(t);
        g_assert_null(g_main_context_find_source_by_id(NULL, previous));
        source = g_main_context_find_source_by_id(NULL, t->flash_src);
        g_assert_cmpint(g_source_get_ready_time(source), >=, deadline);
        gint64 limit = g_get_monotonic_time() + G_TIME_SPAN_SECOND;
        while (t->flash_src && g_get_monotonic_time() < limit) {
            g_main_context_iteration(NULL, FALSE);
            g_usleep(1000);
        }
        g_assert_cmpuint(t->flash_src, ==, 0);
        GBytes *after = terminal_pixels(t);
        g_assert_true(g_bytes_equal(before, after));
        g_bytes_unref(before); g_bytes_unref(during); g_bytes_unref(after);
    }
    show_bell(t);
    guint pending = t->flash_src;
    g_object_run_dispose(G_OBJECT(t));
    g_assert_null(g_main_context_find_source_by_id(NULL, pending));
    show_bell(t);
    g_assert_cmpuint(t->flash_src, ==, 0);
    g_object_unref(t);
    hb_vt_free(v);
}

static void history_adjustment(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(24, 80, 100);
    hb_terminal_set_external_vt(t, v);
    gtk_widget_allocate(GTK_WIDGET(t), 800, 600, -1, NULL);
    for (int count = 0; count < 3; count++) {
        hb_vt_hard_reset(v);
        int lines = count == 0 ? 0 : count == 1 ? 25 : 150;
        for (int i = 0; i < lines; i++) hb_vt_feed(v, "line\r\n", 6);
        hb_terminal_external_poke(t);
        int retained = hb_vt_scrollback_count(v);
        GtkAdjustment *a = hb_terminal_scroll_adjustment(t);
        g_assert_cmpfloat(gtk_adjustment_get_upper(a) -
                         gtk_adjustment_get_page_size(a), ==, retained);
        gtk_adjustment_set_value(a, retained);
        g_assert_cmpint(t->scroll_off, ==, retained);
        hb_terminal_scroll_to_bottom(t);
        g_assert_cmpfloat(gtk_adjustment_get_value(a), ==, 0);
        scroll_lines(t, -10000);
        g_assert_cmpint(t->scroll_off, ==, retained);
        g_assert_cmpfloat(gtk_adjustment_get_value(a), ==, retained);
    }
    hb_vt_hard_reset(v);
    hb_terminal_external_poke(t);
    g_assert_cmpint(t->scroll_off, ==, 0);
    g_object_unref(t);
    hb_vt_free(v);
}

static void url_columns(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(4, 40, 10);
    hb_terminal_set_external_vt(t, v);
    const struct {
        const char *text, *uri;
        int first, end;
    } cases[] = {
        { "\xe4\xb8\xadhttps://example.org", "https://example.org", 2, 21 },
        { "e\xcc\x81 https://example.org", "https://example.org", 2, 21 },
        { "https://example.org/\xe4\xb8\xad", "https://example.org/\xe4\xb8\xad", 0, 22 },
        { "https://example.org/e\xcc\x81", "https://example.org/e\xcc\x81", 0, 21 },
        { "\x1b[22Ghttps://example.org", "https://example.org", 21, 40 },
        { "https://example.org\x1b[25Gtail", "https://example.org", 0, 19 },
    };
    for (guint i = 0; i < G_N_ELEMENTS(cases); i++) {
        hb_vt_hard_reset(v);
        hb_vt_feed(v, cases[i].text, strlen(cases[i].text));
        for (int col = 0; col < 40; col++) {
            int first = -1, end = -1;
            char *uri = NULL;
            gboolean hit = url_at(t, 0, col, &first, &end, &uri);
            g_test_message("case %u column %d", i, col);
            g_assert_cmpint(hit, ==, col >= cases[i].first && col < cases[i].end);
            if (hit) {
                g_assert_cmpstr(uri, ==, cases[i].uri);
                g_assert_cmpint(first, ==, cases[i].first);
                g_assert_cmpint(end, ==, cases[i].end);
            }
            g_free(uri);
        }
    }
    g_object_unref(t);
    hb_vt_free(v);
}

static void osc8_links(void)
{
    HbTerminal *t = HB_TERMINAL(g_object_ref_sink(hb_terminal_new()));
    hb_vt *v = hb_vt_new(24, 80, 100);
    hb_terminal_set_external_vt(t, v);
    gtk_widget_allocate(GTK_WIDGET(t), 800, 600, -1, NULL);
    const char *link = "\x1b]8;;https://example.org/target\x1b\\label\x1b]8;;\x1b\\";
    hb_vt_feed(v, link, strlen(link));
    int c0, c1; char *url = NULL;
    g_assert_true(url_at(t, 0, 2, &c0, &c1, &url));
    g_assert_cmpstr(url, ==, "https://example.org/target");
    g_assert_cmpint(c0, ==, 0); g_assert_cmpint(c1, ==, 5); g_free(url);
    double x = PAD_X + t->cw / 2, y = PAD_Y + t->ch / 2;
    g_assert_true(arm_link(t, x, y));
    url = release_link(t, x, y, TRUE);
    g_assert_cmpstr(url, ==, "https://example.org/target"); g_free(url);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    g_assert_null(release_link(t, x, y, FALSE));
    g_assert_true(arm_link(t, x, y));
    g_assert_null(release_link(t, x + 8, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    on_link_leave(NULL, t);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    on_focus_leave(NULL, t);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    on_drag_end(NULL, 8, 0, t);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    hb_terminal_set_external_vt(t, v);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    const char *replace = "\r\x1b]8;;https://example.org/changed\x1b\\label\x1b]8;;\x1b\\";
    hb_vt_feed(v, replace, strlen(replace));
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_false(arm_link(t, 0, y));
    g_assert_false(allowed_link("file:///tmp/test"));
    g_assert_false(allowed_link("javascript:alert(1)"));
    g_assert_true(allowed_link("mailto:test@example.org"));
    const char *blocked = "\r\x1b]8;;file:///tmp/test\x1b\\https://example.org\x1b]8;;\x1b\\";
    hb_vt_feed(v, blocked, strlen(blocked));
    g_assert_false(url_at(t, 0, 2, &c0, &c1, NULL));
    hb_vt_hard_reset(v);
    hb_vt_feed(v, link, strlen(link));
    for (int i = 0; i < 24; i++) hb_vt_feed(v, "\r\n", 2);
    /* Mouse coordinates refer to the last displayed viewport. */
    GtkSnapshot *snapshot = gtk_snapshot_new();
    hb_terminal_snapshot(GTK_WIDGET(t), snapshot);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    gsk_render_node_unref(node);
    g_assert_true(url_at(t, -1, 1, &c0, &c1, &url));
    g_assert_cmpstr(url, ==, "https://example.org/target"); g_free(url);
    scroll_lines(t, -1);
    g_assert_cmpint(t->scroll_off, ==, 1);
    g_assert_true(arm_link(t, x, y));
    scroll_lines(t, 1);
    scroll_lines(t, -1);
    g_assert_null(release_link(t, x, y, TRUE));
    g_assert_true(arm_link(t, x, y));
    hb_terminal_scroll_to_bottom(t);
    scroll_lines(t, -1);
    g_assert_null(release_link(t, x, y, TRUE));
    g_object_unref(t); hb_vt_free(v);
}

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--benchmark-layout")) {
        gtk_init(); hb_core_init(); benchmark_layouts(); return 0;
    }
    g_test_init(&argc, &argv, NULL);
    gtk_init();
    hb_core_init();
    g_test_add_func("/terminal-render/font-preferences", font_preferences);
    g_test_add_func("/terminal-render/bell-edge", bell_edge);
    g_test_add_func("/terminal-input/osc8-links", osc8_links);
    g_test_add_func("/terminal-input/url-columns", url_columns);
    g_test_add_func("/terminal-input/history-adjustment", history_adjustment);
    g_test_add_func("/terminal-render/font-geometry", font_geometry);
    g_test_add_func("/terminal-render/wide-glyph-bounds", wide_glyph_bounds);
    g_test_add_func("/terminal-render/layout-cache-colors", layout_cache_colors);
    g_test_add_func("/terminal-render/layout-cache", layout_cache);
    g_test_add_func("/terminal-render/bulk-viewport", viewport_copy);
    g_test_add_func("/terminal-input/clipboard-lifetime-and-route", clipboard_boundaries);
    g_test_add_func("/terminal-input/typed-keys-ime-and-readonly", typed_keys_and_ime);
    return g_test_run();
}
