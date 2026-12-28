/* Production GTK share page with controlled async service completions.
 * Protocol and network lifecycle are covered by separate share fixtures. */
#include "../src/hb-share-view.c"

struct _HbSyncService { GObject parent; };
G_DEFINE_TYPE(HbSyncService, hb_sync_service, G_TYPE_OBJECT)
static HbSyncService *sync_service;
static guint generation;
static HbSyncState state;
static uint8_t vk[32] = {7};
static void hb_sync_service_init(HbSyncService *s) { (void)s; }
static void hb_sync_service_class_init(HbSyncServiceClass *c)
{
    g_signal_new("shares", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 0);
    g_signal_new("changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 0);
}
HbSyncService *hb_sync_service_default(void) { return sync_service; }
HbSyncState hb_sync_service_state(HbSyncService *s) { (void)s; return state; }
guint hb_sync_service_generation(HbSyncService *s) { (void)s; return generation; }
const char *hb_sync_service_device_name(HbSyncService *s) { (void)s; return "local-name"; }
const char *hb_sync_service_device_id(HbSyncService *s) { (void)s; return "local-id"; }
gboolean hb_sync_service_vk_copy(HbSyncService *s, uint8_t out[32])
{ (void)s; memcpy(out, vk, 32); return TRUE; }

struct _HbShareService { GObject parent; };
G_DEFINE_TYPE(HbShareService, hb_share_service, G_TYPE_OBJECT)
static HbShareService *service;
static gboolean local_cards, local_starting;
static void hb_share_service_init(HbShareService *s) { (void)s; }
static void hb_share_service_class_init(HbShareServiceClass *c)
{
    g_signal_new("share-changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_STRING);
}
HbShareService *hb_share_service_default(void) { return service; }
gboolean hb_share_service_starting(HbShareService *s, const char *id)
{ g_assert_true(s == service); g_assert_cmpstr(id, ==, "local-share"); return local_starting; }
GList *hb_share_service_own_shares(HbShareService *s)
{
    (void)s;
    if (!local_cards) return NULL;
    HbShareOwnInfo *info = g_new0(HbShareOwnInfo, 1);
    info->share_id = g_strdup("local-share"); info->title = g_strdup("Local terminal");
    info->host = g_strdup("localhost"); info->tab_id = g_strdup("local-tab");
    info->mode = HB_SHARE_VIEW;
    return g_list_append(NULL, info);
}
void hb_share_own_info_free(gpointer p)
{
    HbShareOwnInfo *info = p;
    g_free(info->share_id); g_free(info->title); g_free(info->host); g_free(info->tab_id); g_free(info);
}

typedef struct { hb_share_list_cb cb; gpointer data; gboolean done; } List;
typedef struct { hb_share_join_cb cb; gpointer data; GCancellable *cancel; gboolean done; } Join;
static GPtrArray *lists, *joins;
static gboolean inline_failure;
static guint opened, toasts;
struct hb_share_peer_ctx { guint released; };
static GtkWindow *window;
static HbShareView *view;
static const char *sid_a = "11111111-2222-3333-4444-555555555555";
static const char *sid_b = "99999999-8888-7777-6666-555555555555";

void hb_share_service_list(HbShareService *s, hb_share_list_cb cb, gpointer data)
{
    g_assert_true(s == service);
    List *l = g_new0(List, 1); l->cb = cb; l->data = data;
    g_ptr_array_add(lists, l);
}
void hb_share_service_join_member(HbShareService *s, const char *id, const char *meta,
    GCancellable *cancel, hb_share_join_cb cb, gpointer data)
{
    g_assert_true(s == service);
    g_assert_cmpstr(id, ==, sid_a); g_assert_nonnull(meta);
    g_assert_nonnull(cancel);
    if (inline_failure) { cb(s, NULL, "inline failure", data); return; }
    Join *j = g_new0(Join, 1); j->cb = cb; j->data = data; j->cancel = g_object_ref(cancel);
    g_ptr_array_add(joins, j);
}
void hb_share_service_release_peer(HbShareService *s, hb_share_peer_ctx *p)
{ g_assert_true(s == service); p->released++; }
const char *hb_share_peer_ctx_title(hb_share_peer_ctx *p) { (void)p; return "fixture"; }
GType hb_window_get_type(void) { return GTK_TYPE_WINDOW; }
void hb_window_toast(HbWindow *w, const char *message)
{ g_assert_true((gpointer)w == window); g_assert_nonnull(message); toasts++; }
void hb_share_open_viewer(GtkWidget *w, hb_share_peer_ctx *p, const char *title)
{
    g_assert_true(w == GTK_WIDGET(window)); g_assert_nonnull(p); g_assert_nonnull(title);
    opened++;
    gtk_widget_set_visible(GTK_WIDGET(view), FALSE); /* tab handoff unmaps page */
}
void hb_window_switch_tab(HbWindow *w, const char *id) { (void)w; (void)id; }
GtkWidget *hb_window_vault_page(HbWindow *w) { (void)w; return NULL; }
GType hb_vault_page_get_type(void) { return GTK_TYPE_BOX; }
void hb_vault_page_set_section(HbVaultPage *p, const char *section) { (void)p; (void)section; }
AdwDialog *hb_share_join_present(GtkWidget *parent) { (void)parent; return NULL; }

static void answer_list(guint index, const char *id, const char *error)
{
    List *l = g_ptr_array_index(lists, index);
    g_assert_false(l->done); l->done = TRUE;
    hb_share_owner *owner = id ? hb_share_owner_new(id, vk, HB_SHARE_VIEW) : NULL;
    g_autofree char *meta = owner ? hb_share_owner_meta(owner, "fixture", "local", "remote") : NULL;
    HbShareItem item = { .share_id=(char *)id, .meta_b64=meta, .owner_device="remote-id" };
    GList row = {.data=&item};
    l->cb(service, id ? &row : NULL, error, l->data);
    if (owner) hb_share_owner_free(owner);
}
static void answer_join(guint index, hb_share_peer_ctx *peer, const char *error)
{
    Join *j = g_ptr_array_index(joins, index);
    g_assert_false(j->done); j->done = TRUE;
    j->cb(service, peer, error, j->data);
}
static GtkWidget *first_card(void) { return gtk_widget_get_first_child(view->remote_box); }
static void card_is(const char *id)
{
    GtkWidget *b = first_card();
    if (!id) g_assert_null(b);
    else {
        g_assert_nonnull(b);
        g_assert_null(gtk_widget_get_next_sibling(b));
        g_assert_cmpstr(g_object_get_data(G_OBJECT(b), "sid"), ==, id);
    }
}
static void join_free(gpointer data)
{ Join *j = data; g_clear_object(&j->cancel); g_free(j); }
static void setup(void)
{
    local_cards = local_starting = FALSE;
    generation = 1; state = HB_SYNC_IDLE; opened = toasts = 0; inline_failure = FALSE;
    lists = g_ptr_array_new_with_free_func(g_free);
    joins = g_ptr_array_new_with_free_func(join_free);
    sync_service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    window = GTK_WINDOW(gtk_window_new());
    view = HB_SHAREVIEW(hb_share_view_new());
    gtk_window_set_default_size(window, 700, 500);
    gtk_window_set_child(window, GTK_WIDGET(view));
    gtk_window_present(window);
    while (!gtk_widget_get_mapped(GTK_WIDGET(view))) g_main_context_iteration(NULL, TRUE);
    g_assert_cmpuint(lists->len, ==, 1);
    GtkWidget *hint = gtk_widget_get_first_child(view->local_box);
    g_assert_true(GTK_IS_LABEL(hint));
    g_assert_true(gtk_label_get_wrap(GTK_LABEL(hint)));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(hint)), ==,
        _("悬停活动终端标签页或工作区分屏标题栏，点击「共享」即可开启多端同屏（FR-12）；也可用键盘聚焦共享按钮。同账号其它设备会自动发现。"));
}
static void teardown(void)
{
    if (window) gtk_window_destroy(window);
    for (guint i=0; i<lists->len; i++)
        if (!((List *)g_ptr_array_index(lists, i))->done) answer_list(i, NULL, "closed");
    for (guint i=0; i<joins->len; i++)
        if (!((Join *)g_ptr_array_index(joins, i))->done) answer_join(i, NULL, "closed");
    g_ptr_array_unref(lists); g_ptr_array_unref(joins);
    g_object_unref(sync_service); g_object_unref(service);
}
static const char *local_badge(void)
{
    GtkWidget *card = gtk_widget_get_first_child(view->local_box);
    g_assert_true(GTK_IS_BUTTON(card));
    GtkWidget *row = gtk_button_get_child(GTK_BUTTON(card));
    return gtk_label_get_text(GTK_LABEL(gtk_widget_get_last_child(row)));
}
static void local_start_state(void)
{
    setup();
    local_cards = local_starting = TRUE;
    g_signal_emit_by_name(service, "share-changed", "local-share");
    g_assert_cmpstr(local_badge(), ==, _("正在开启共享…"));
    local_starting = FALSE;
    g_signal_emit_by_name(service, "share-changed", "local-share");
    g_assert_cmpstr(local_badge(), ==, _("共享中"));
    local_cards = FALSE;
    g_signal_emit_by_name(service, "share-changed", "local-share");
    g_assert_true(GTK_IS_LABEL(gtk_widget_get_first_child(view->local_box)));
    /* Starting again and then failing/canceling must restore the empty state. */
    local_cards = local_starting = TRUE;
    g_signal_emit_by_name(service, "share-changed", "local-share");
    g_assert_cmpstr(local_badge(), ==, _("正在开启共享…"));
    local_cards = FALSE;
    g_signal_emit_by_name(service, "share-changed", "local-share");
    g_assert_true(GTK_IS_LABEL(gtk_widget_get_first_child(view->local_box)));
    g_assert_cmpuint(lists->len, ==, 1); /* local events never request remote lists */
    teardown();
}
static void list_order_account(void)
{
    setup();
    list_remote(view);
    answer_list(1, sid_b, NULL);
    answer_list(0, sid_a, NULL);
    card_is(sid_b);
    list_remote(view); answer_list(2, NULL, "offline"); card_is(sid_b);
    list_remote(view);
    state = HB_SYNC_SIGNED_OUT; generation++;
    g_signal_emit_by_name(sync_service, "changed");
    card_is(NULL);
    g_assert_false(gtk_widget_get_visible(view->content));
    answer_list(3, sid_a, NULL); card_is(NULL);
    state = HB_SYNC_IDLE; generation++;
    g_signal_emit_by_name(sync_service, "changed");
    answer_list(4, sid_a, NULL); card_is(sid_a);
    g_assert_true(gtk_widget_get_visible(view->content));
    teardown();
}
static void local_device_filter(void)
{
    setup();
    hb_share_owner *a = hb_share_owner_new(sid_a, vk, HB_SHARE_VIEW);
    hb_share_owner *b = hb_share_owner_new(sid_b, vk, HB_SHARE_VIEW);
    /* Device names are mutable and can be identical on different devices. */
    g_autofree char *meta_a = hb_share_owner_meta(a, "local", "host", "local-name");
    g_autofree char *meta_b = hb_share_owner_meta(b, "remote", "host", "local-name");
    HbShareItem local = {.share_id=(char *)sid_a, .meta_b64=meta_a, .owner_device="local-id"};
    HbShareItem remote = {.share_id=(char *)sid_b, .meta_b64=meta_b, .owner_device="remote-id"};
    GList rows[2] = {{.data=&local}, {.data=&remote}};
    rows[0].next = &rows[1]; rows[1].prev = &rows[0];
    List *l = g_ptr_array_index(lists, 0); l->done = TRUE;
    l->cb(service, rows, NULL, l->data);
    card_is(sid_b);
    g_assert_false(gtk_widget_get_visible(view->remote_empty));
    fill_remote(view, &rows[0]);
    card_is(sid_b);
    rows[0].next = NULL;
    fill_remote(view, &rows[0]);
    card_is(NULL);
    g_assert_true(gtk_widget_get_visible(view->remote_empty));
    hb_share_owner_free(a); hb_share_owner_free(b);
    teardown();
}
static void list_feedback(void)
{
    setup();
    g_assert_true(gtk_widget_get_visible(view->list_status));
    g_assert_true(gtk_spinner_get_spinning(GTK_SPINNER(view->list_spinner)));
    g_assert_false(gtk_widget_get_visible(view->remote_empty));
    answer_list(0, NULL, "server offline");
    g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(view->list_spinner)));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(view->list_message)), ==, "server offline");
    g_assert_true(gtk_widget_get_visible(view->list_retry));
    g_assert_false(gtk_widget_get_visible(view->remote_empty));
    g_signal_emit_by_name(view->list_retry, "clicked");
    g_assert_cmpuint(lists->len, ==, 2);
    g_assert_true(gtk_spinner_get_spinning(GTK_SPINNER(view->list_spinner)));
    answer_list(1, sid_a, NULL);
    card_is(sid_a);
    g_assert_false(gtk_widget_get_visible(view->list_status));
    GtkWidget *retained = first_card();
    g_signal_emit_by_name(view->refresh_button, "clicked");
    answer_list(2, NULL, "refresh failed");
    g_assert_true(first_card() == retained);
    g_assert_true(gtk_widget_get_visible(view->list_status));
    g_signal_emit_by_name(view->list_retry, "clicked");
    answer_list(3, NULL, NULL);
    card_is(NULL);
    g_assert_false(gtk_widget_get_visible(view->list_status));
    g_assert_true(gtk_widget_get_visible(view->remote_empty));
    g_signal_emit_by_name(view->refresh_button, "clicked");
    generation++; state = HB_SYNC_SIGNED_OUT;
    g_signal_emit_by_name(sync_service, "changed");
    answer_list(4, NULL, "old account error");
    g_assert_false(gtk_widget_get_sensitive(view->refresh_button));
    g_assert_false(gtk_widget_get_visible(view->list_status));
    g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(view->list_spinner)));
    teardown();
}
static void join_cancel_feedback(void)
{
    setup(); answer_list(0, sid_a, NULL);
    g_signal_emit_by_name(first_card(), "clicked");
    g_assert_true(gtk_widget_get_visible(view->join_status));
    g_assert_true(gtk_spinner_get_spinning(GTK_SPINNER(view->join_spinner)));
    Join *first = g_ptr_array_index(joins, 0);
    g_signal_emit_by_name(view->join_cancel_button, "clicked");
    g_assert_true(g_cancellable_is_cancelled(first->cancel));
    g_assert_false(gtk_widget_get_visible(view->join_status));
    g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(view->join_spinner)));
    g_assert_true(gtk_widget_get_sensitive(view->remote_box));
    g_signal_emit_by_name(first_card(), "clicked");
    hb_share_peer_ctx old = {0};
    answer_join(0, &old, NULL);
    g_assert_cmpuint(old.released, ==, 1);
    g_assert_cmpuint(opened, ==, 0);
    g_assert_true(gtk_widget_get_visible(view->join_status));
    g_assert_true(gtk_spinner_get_spinning(GTK_SPINNER(view->join_spinner)));
    answer_join(1, NULL, "retry failed");
    g_assert_false(gtk_widget_get_visible(view->join_status));
    g_assert_false(gtk_spinner_get_spinning(GTK_SPINNER(view->join_spinner)));
    g_assert_true(gtk_widget_get_sensitive(view->remote_box));
    teardown();
}
static void closed_page(void)
{
    setup();
    HbShareView *weak = view;
    g_object_add_weak_pointer(G_OBJECT(view), (gpointer *)&weak);
    gtk_window_destroy(window); window = NULL;
    g_assert_null(weak);
    answer_list(0, sid_a, NULL);
    teardown();
}
static void repeated_dispose(void)
{
    setup();
    answer_list(0, sid_a, NULL);
    GtkWidget *old_card = g_object_ref(first_card());
    list_remote(view);
    g_object_ref(view);
    gtk_window_set_child(window, NULL);
    g_object_run_dispose(G_OBJECT(view)); g_object_run_dispose(G_OBJECT(view));
    answer_list(1, sid_b, NULL);
    g_object_unref(view);
    g_signal_emit_by_name(old_card, "clicked");
    g_assert_cmpuint(joins->len, ==, 0);
    g_object_unref(old_card);
    teardown();
}
static void join_retry(void)
{
    setup(); answer_list(0, sid_a, NULL);
    g_signal_emit_by_name(first_card(), "clicked");
    g_signal_emit_by_name(first_card(), "clicked");
    g_assert_cmpuint(joins->len, ==, 1);
    g_assert_false(gtk_widget_get_sensitive(view->remote_box));
    answer_join(0, NULL, "network failure");
    g_assert_cmpuint(toasts, ==, 1);
    g_assert_true(gtk_widget_get_sensitive(view->remote_box));
    inline_failure = TRUE;
    g_signal_emit_by_name(first_card(), "clicked");
    g_assert_true(gtk_widget_get_sensitive(view->remote_box));
    g_assert_null(view->join_cancel);
    inline_failure = FALSE;
    g_signal_emit_by_name(first_card(), "clicked");
    hb_share_peer_ctx peer = {0};
    answer_join(1, &peer, NULL);
    g_assert_cmpuint(opened, ==, 1);
    g_assert_cmpuint(peer.released, ==, 0);
    g_assert_null(view->join_cancel);
    teardown();
}
static void join_late(gconstpointer data)
{
    setup(); answer_list(0, sid_a, NULL);
    g_signal_emit_by_name(first_card(), "clicked");
    Join *first = g_ptr_array_index(joins, 0);
    switch (GPOINTER_TO_INT(data)) {
    case 0:
        gtk_widget_set_visible(GTK_WIDGET(view), FALSE);
        gtk_widget_set_visible(GTK_WIDGET(view), TRUE);
        while (!gtk_widget_get_mapped(GTK_WIDGET(view))) g_main_context_iteration(NULL, TRUE);
        answer_list(1, sid_a, NULL);
        g_signal_emit_by_name(first_card(), "clicked");
        break;
    case 1:
        gtk_window_destroy(window); window = NULL;
        break;
    case 2:
        generation++; state = HB_SYNC_SIGNED_OUT;
        g_signal_emit_by_name(sync_service, "changed");
        break;
    }
    g_assert_true(g_cancellable_is_cancelled(first->cancel));
    hb_share_peer_ctx old = {0};
    answer_join(0, &old, NULL);
    g_assert_cmpuint(old.released, ==, 1);
    g_assert_cmpuint(opened, ==, 0);
    if (GPOINTER_TO_INT(data) == 0) {
        g_assert_nonnull(view->join_cancel);
        g_assert_false(gtk_widget_get_sensitive(view->remote_box));
        hb_share_peer_ctx replacement = {0};
        answer_join(1, &replacement, NULL);
        g_assert_cmpuint(opened, ==, 1);
        g_assert_cmpuint(replacement.released, ==, 0);
    }
    teardown();
}
static void settle(void)
{
    gint64 until = g_get_monotonic_time() + 200000;
    while (g_get_monotonic_time() < until) {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    }
}
static GskRenderNode *find_node(GskRenderNode *node, GskRenderNodeType type)
{
    if (gsk_render_node_get_node_type(node) == type) return node;
    if (gsk_render_node_get_node_type(node) == GSK_CONTAINER_NODE) {
        for (guint i = 0; i < gsk_container_node_get_n_children(node); i++) {
            GskRenderNode *found = find_node(gsk_container_node_get_child(node, i), type);
            if (found) return found;
        }
    }
    if (gsk_render_node_get_node_type(node) == GSK_ROUNDED_CLIP_NODE)
        return find_node(gsk_rounded_clip_node_get_child(node), type);
    return NULL;
}
static void assert_rgba(const GdkRGBA *actual, const GdkRGBA *expected)
{
    g_assert_cmpfloat_with_epsilon(actual->red, expected->red, .0001);
    g_assert_cmpfloat_with_epsilon(actual->green, expected->green, .0001);
    g_assert_cmpfloat_with_epsilon(actual->blue, expected->blue, .0001);
    g_assert_cmpfloat_with_epsilon(actual->alpha, expected->alpha, .0001);
}
/* GTK 4.10 baseline: style snapshots expose the rendered border and shadow;
 * color lookup remains necessary to compare with the prototype skin tokens. */
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static void assert_card_surface(GtkWidget *card, gboolean dark, gboolean hover)
{
    GtkStyleContext *context = gtk_widget_get_style_context(card);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    /* Style renderers take the border box, whereas get_width/height exclude
     * CSS padding and borders on GTK widgets. */
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(card, GTK_WIDGET(window), &bounds));
    float width = bounds.size.width, height = bounds.size.height;
    g_assert_cmpfloat(width, >, 0); g_assert_cmpfloat(height, >, 0);
    gtk_snapshot_render_background(snapshot, context, 0, 0, width, height);
    gtk_snapshot_render_frame(snapshot, context, 0, 0, width, height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    GskRenderNode *border = find_node(node, GSK_BORDER_NODE);
    GskRenderNode *shadow = find_node(node, GSK_OUTSET_SHADOW_NODE);
    GskRenderNode *background = find_node(node, GSK_COLOR_NODE);
    g_assert_nonnull(border); g_assert_nonnull(shadow); g_assert_nonnull(background);
    GdkRGBA color;
    g_assert_true(gtk_style_context_lookup_color(context, "hb_token_card", &color));
    assert_rgba(gsk_color_node_get_color(background), &color);
    g_assert_true(gtk_style_context_lookup_color(context,
        hover ? "hb_token_line_strong" : "hb_token_card_border", &color));
    const GdkRGBA *colors = gsk_border_node_get_colors(border);
    const float *widths = gsk_border_node_get_widths(border);
    const GskRoundedRect *outline = gsk_border_node_get_outline(border);
    for (guint i = 0; i < 4; i++) {
        g_assert_cmpfloat(widths[i], ==, 1);
        assert_rgba(&colors[i], &color);
        g_assert_cmpfloat(outline->corner[i].width, ==, 10);
        g_assert_cmpfloat(outline->corner[i].height, ==, 10);
    }
    g_assert_true(gtk_style_context_lookup_color(context,
        hover ? "hb_token_shadow_hover_color" : "hb_token_shadow_card_color", &color));
    assert_rgba(gsk_outset_shadow_node_get_color(shadow), &color);
    g_assert_cmpfloat(gsk_outset_shadow_node_get_dx(shadow), ==, 0);
    g_assert_cmpfloat(gsk_outset_shadow_node_get_dy(shadow), ==, hover ? (dark ? 8 : 6) : 1);
    g_assert_cmpfloat(gsk_outset_shadow_node_get_spread(shadow), ==, 0);
    g_assert_cmpfloat(gsk_outset_shadow_node_get_blur_radius(shadow), ==,
                     hover ? (dark ? 22 : 18) : (dark ? 3 : 2));
    gsk_render_node_unref(node);
}
G_GNUC_END_IGNORE_DEPRECATIONS
static void capture_theme(const char *theme)
{
    const char *dir = g_getenv("HARBOR_TEST_SCREENSHOTS");
    if (!dir) return;
    g_assert_cmpint(g_mkdir_with_parents(dir, 0700), ==, 0);
    GtkWidget *widget = GTK_WIDGET(window);
    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot,
        gtk_widget_get_width(widget), gtk_widget_get_height(widget));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    GdkTexture *texture = gsk_renderer_render_texture(
        gtk_native_get_renderer(GTK_NATIVE(window)), node, NULL);
    g_autofree char *name = g_strconcat("share-cards-", theme, ".png", NULL);
    g_autofree char *path = g_build_filename(dir, name, NULL);
    g_assert_true(gdk_texture_save_to_png(texture, path));
    g_object_unref(texture); gsk_render_node_unref(node); g_object_unref(paintable);
}
static void card_themes(void)
{
    setup();
    GtkSettings *settings = gtk_settings_get_default();
    gboolean animations;
    g_object_get(settings, "gtk-enable-animations", &animations, NULL);
    g_object_set(settings, "gtk-enable-animations", FALSE, NULL);
    GdkDisplay *display = gdk_display_get_default();
    GtkCssProvider *css = gtk_css_provider_new();
    g_autofree char *base = g_build_filename(TEST_DATA_DIR, "style.css", NULL);
    gtk_css_provider_load_from_path(css, base);
    gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(css),
                                               GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    local_cards = TRUE;
    fill_local(view); answer_list(0, sid_a, NULL);
    GtkWidget *local = gtk_widget_get_first_child(view->local_box), *remote = first_card();
    GtkWidget *host = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(host, "hb-host-card");
    gtk_box_append(GTK_BOX(host), gtk_label_new("Host card reference"));
    gtk_box_append(GTK_BOX(view->content), host);
    const char *themes[] = {"harbor-light", "nordic-mist", "warm-sand",
        "midnight-slate", "graphite-pro", "forest-night", "harbor-light"};
    GtkCssProvider *skin = gtk_css_provider_new();
    gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(skin),
                                               GTK_STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    GtkWidget *cards[] = {local, remote, host};
    for (guint i = 0; i < G_N_ELEMENTS(themes); i++) {
        g_test_message("card surface: %s", themes[i]);
        g_autofree char *file = g_strdup_printf("%s/theme-%s.css", TEST_DATA_DIR, themes[i]);
        gtk_css_provider_load_from_path(skin, file);
        settle();
        for (guint j = 0; j < G_N_ELEMENTS(cards); j++)
            assert_card_surface(cards[j], i >= 3 && i < 6, FALSE);
        capture_theme(themes[i]);
        for (guint j = 0; j < G_N_ELEMENTS(cards); j++)
            gtk_widget_set_state_flags(cards[j], GTK_STATE_FLAG_PRELIGHT, FALSE);
        settle();
        for (guint j = 0; j < G_N_ELEMENTS(cards); j++)
            assert_card_surface(cards[j], i >= 3 && i < 6, TRUE);
        for (guint j = 0; j < G_N_ELEMENTS(cards); j++)
            gtk_widget_unset_state_flags(cards[j], GTK_STATE_FLAG_PRELIGHT);
        settle();
        g_assert_true(local == gtk_widget_get_first_child(view->local_box));
        g_assert_true(remote == first_card());
    }
    teardown();
    gtk_style_context_remove_provider_for_display(display, GTK_STYLE_PROVIDER(skin));
    gtk_style_context_remove_provider_for_display(display, GTK_STYLE_PROVIDER(css));
    g_object_unref(skin); g_object_unref(css);
    g_object_set(settings, "gtk-enable-animations", animations, NULL);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); gtk_init(); hb_core_init();
    g_test_add_func("/share-view/list-order-account", list_order_account);
    g_test_add_func("/share-view/local-device-filter", local_device_filter);
    g_test_add_func("/share-view/list-feedback", list_feedback);
    g_test_add_func("/share-view/join-cancel-feedback", join_cancel_feedback);
    g_test_add_func("/share-view/closed-page", closed_page);
    g_test_add_func("/share-view/repeated-dispose", repeated_dispose);
    g_test_add_func("/share-view/join-retry", join_retry);
    g_test_add_data_func("/share-view/join-away-and-back", GINT_TO_POINTER(0), join_late);
    g_test_add_data_func("/share-view/join-window-closed", GINT_TO_POINTER(1), join_late);
    g_test_add_data_func("/share-view/join-account-changed", GINT_TO_POINTER(2), join_late);
    g_test_add_func("/share-view/card-themes", card_themes);
    g_test_add_func("/share-view/local-start-state", local_start_state);
    return g_test_run();
}
