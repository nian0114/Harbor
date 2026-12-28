/* Owner dialog lifetime with controlled asynchronous service completion. */
#include "../src/hb-share-dialog.c"

struct _HbShareService { GObject parent; };
G_DEFINE_TYPE(HbShareService, hb_share_service, G_TYPE_OBJECT)
static HbShareService *service;
static void hb_share_service_init(HbShareService *s) { (void)s; }
static void hb_share_service_class_init(HbShareServiceClass *c)
{
    g_signal_new("share-changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_STRING);
    g_signal_new("owner-event", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 6, G_TYPE_STRING, G_TYPE_INT, G_TYPE_UINT,
        G_TYPE_STRING, G_TYPE_STRING, G_TYPE_STRING);
}
static hb_share_owner_cb completion;
static gpointer completion_data;
static gboolean has_share, pending_start;
static guint starts, stops;
static gboolean inline_error;
static int selected_mode;
static HbShareDialog *stopping_dialog;
static int session_marker;
static gboolean replaced, alive;
static gboolean participants, reject_mode, reverse_parts, member_only;
static const char *member_name, *member_device, *service_id;
static guint kicks, kicked_id;
GType hb_session_page_get_type(void) { return GTK_TYPE_BOX; }
HbTerminal *hb_session_page_terminal(HbSessionPage *p) { return (HbTerminal *)p; }
hb_session *hb_terminal_get_session(HbTerminal *t)
{ (void)t; return replaced ? NULL : (hb_session *)&session_marker; }
bool hb_session_alive(hb_session *session)
{ g_assert_true(session == (hb_session *)&session_marker); return alive; }
HbShareService *hb_share_service_default(void) { return service; }
HbSyncService *hb_sync_service_default(void) { return NULL; }
HbSyncState hb_sync_service_state(HbSyncService *s) { (void)s; return HB_SYNC_IDLE; }
void hb_share_service_start(HbShareService *s, hb_session *session, const char *title,
    const char *host, int mode, hb_share_owner_cb cb, gpointer data)
{
    (void)title; (void)host;
    selected_mode = mode;
    g_assert_true(session == (hb_session *)&session_marker);
    g_assert_null(completion);
    starts++;
    if (inline_error) { cb(s, NULL, "inline failure", data); return; }
    has_share = pending_start = TRUE;
    completion = cb; completion_data = data;
}
const char *hb_share_service_share_for_session(HbShareService *s, hb_session *session)
{ (void)s; return session == (hb_session *)&session_marker && has_share ? service_id : NULL; }
gboolean hb_share_service_starting(HbShareService *s, const char *id)
{ (void)s; (void)id; return pending_start; }
void hb_share_service_stop(HbShareService *s, const char *id)
{
    g_assert_cmpstr(id, ==, "fixture");
    if (stopping_dialog) {
        g_assert_true(stopping_dialog->stopping);
        g_assert_false(gtk_widget_get_visible(stopping_dialog->active_badge));
        g_assert_true(gtk_widget_get_visible(stopping_dialog->progress));
    }
    stops++; has_share = pending_start = FALSE;
    g_signal_emit_by_name(s, "share-changed", id);
}
int hb_share_service_mode(HbShareService *s, const char *id)
{ (void)s; (void)id; return selected_mode; }
void hb_share_service_set_mode(HbShareService *s, const char *id, int mode)
{
    if (!reject_mode) selected_mode = mode;
    g_signal_emit_by_name(s, "share-changed", id);
}
const char *hb_share_service_link(HbShareService *s, const char *id)
{ (void)s; (void)id; return has_share && !pending_start ? "fixture-link" : NULL; }
const char *hb_share_service_code(HbShareService *s, const char *id)
{ (void)s; (void)id; return has_share && !pending_start ? "123456" : NULL; }
GList *hb_share_service_participants(HbShareService *s, const char *id)
{
    (void)s; (void)id;
    if (!participants) return NULL;
    GList *out = NULL;
    for (guint i = 0; i < 2; i++) {
        if (member_only && !i) continue;
        hb_share_part *p = g_new0(hb_share_part, 1);
        p->id = i + 2; p->name = g_strdup(i ? member_name : "guest");
        p->device = g_strdup(i ? member_device : ""); p->guest = !i;
        p->perm = p->guest ? HB_SHARE_VIEW : selected_mode;
        out = g_list_append(out, p);
    }
    return reverse_parts ? g_list_reverse(out) : out;
}
void hb_share_part_free(hb_share_part *p)
{ g_free(p->name); g_free(p->device); g_free(p); }
void hb_share_service_kick(HbShareService *s, const char *id, uint32_t pid)
{ (void)s; g_assert_cmpstr(id, ==, service_id); kicks++; kicked_id = pid; }
void hb_share_service_regen(HbShareService *s, const char *id) { (void)s; (void)id; }
GType hb_window_get_type(void) { return ADW_TYPE_WINDOW; }
GtkWidget *hb_window_vault_page(HbWindow *w) { (void)w; return NULL; }
GType hb_vault_page_get_type(void) { return GTK_TYPE_BOX; }
void hb_vault_page_set_section(HbVaultPage *p, const char *s) { (void)p; (void)s; }

#define WAIT_UNTIL(condition) G_STMT_START { \
    gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND; \
    while (!(condition) && g_get_monotonic_time() < deadline) { \
        g_main_context_iteration(NULL, FALSE); g_usleep(1000); \
    } \
    g_assert_true(condition); \
} G_STMT_END

typedef struct { AdwWindow *window; GtkWidget *page; HbShareDialog *dialog; } Fixture;
static gboolean frame(GtkWidget *widget, GdkFrameClock *clock, gpointer data)
{ (void)widget; (void)clock; return ++*(guint *)data < 3; }
static Fixture fixture_with_state(gboolean existing, gboolean pending)
{
    Fixture f = {0};
    has_share = existing; pending_start = pending; replaced = inline_error = FALSE;
    alive = TRUE; participants = reject_mode = FALSE; starts = stops = 0;
    selected_mode = HB_SHARE_VIEW; stopping_dialog = NULL;
    member_name = "member"; member_device = ""; service_id = "fixture";
    reverse_parts = member_only = FALSE; kicks = kicked_id = 0;
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    f.window = ADW_WINDOW(g_object_ref_sink(adw_window_new()));
    f.page = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    adw_window_set_content(f.window, f.page);
    gtk_window_set_default_size(GTK_WINDOW(f.window), 700, 600);
    gtk_window_present(GTK_WINDOW(f.window));
    hb_share_dialog_present(f.page, (hb_session *)&session_marker, "fixture", "localhost");
    f.dialog = HB_SHARE_DIALOG(g_object_ref(adw_window_get_visible_dialog(f.window)));
    guint frames = 0;
    gtk_widget_add_tick_callback(GTK_WIDGET(f.dialog), frame, &frames, NULL);
    WAIT_UNTIL(frames == 3);
    return f;
}
static Fixture fixture(void) { return fixture_with_state(FALSE, FALSE); }
static void capture(Fixture *f, const char *name)
{
    const char *dir = g_getenv("HARBOR_TEST_SCREENSHOTS");
    if (!dir) return;
    gint64 until = g_get_monotonic_time() + 400000;
    while (g_get_monotonic_time() < until) {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    }
    g_assert_cmpint(g_mkdir_with_parents(dir, 0700), ==, 0);
    GtkWidget *widget = GTK_WIDGET(f->window);
    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, snapshot,
        gtk_widget_get_width(widget), gtk_widget_get_height(widget));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_assert_nonnull(node);
    GdkTexture *texture = gsk_renderer_render_texture(
        gtk_native_get_renderer(GTK_NATIVE(widget)), node, NULL);
    char *path = g_build_filename(dir, name, NULL);
    g_assert_true(gdk_texture_save_to_png(texture, path));
    g_free(path); g_object_unref(texture); gsk_render_node_unref(node); g_object_unref(paintable);
}
static void finish(const char *error)
{
    hb_share_owner_cb cb = completion; gpointer data = completion_data;
    g_assert_nonnull(cb);
    completion = NULL; completion_data = NULL;
    pending_start = FALSE; has_share = !error;
    cb(service, error ? NULL : "fixture", error, data);
}
static void close_pending(gconstpointer error)
{
    Fixture f = fixture();
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_cmpuint(starts, ==, 1);
    gpointer weak = f.dialog;
    g_object_add_weak_pointer(G_OBJECT(f.dialog), &weak);
    gtk_window_destroy(GTK_WINDOW(f.window));
    g_object_unref(f.dialog); g_object_unref(f.window);
    WAIT_UNTIL(!weak);
    finish(error);
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_object_unref(service);
}
static void cleanup(Fixture *f)
{
    gpointer weak = f->dialog;
    g_object_add_weak_pointer(G_OBJECT(f->dialog), &weak);
    gtk_window_destroy(GTK_WINDOW(f->window));
    g_object_unref(f->dialog); g_object_unref(f->window);
    WAIT_UNTIL(!weak);
    g_assert_null(completion);
    g_object_unref(service);
}
static void retained_closed(void)
{
    Fixture f = fixture();
    GtkWidget *toggle = g_object_ref(f.dialog->sw);
    gtk_switch_set_active(GTK_SWITCH(toggle), TRUE);
    g_autofree char *old_id = g_strdup(f.dialog->share_id);
    g_assert_true(adw_dialog_close(ADW_DIALOG(f.dialog)));
    WAIT_UNTIL(f.dialog->closed);
    finish(NULL); /* Closing the sheet does not revoke the requested share. */
    g_assert_cmpuint(stops, ==, 0);
    g_assert_cmpstr(f.dialog->share_id, ==, old_id);
    gtk_switch_set_active(GTK_SWITCH(toggle), FALSE);
    gtk_switch_set_active(GTK_SWITCH(toggle), TRUE);
    g_assert_cmpuint(starts, ==, 1);
    g_object_run_dispose(G_OBJECT(f.dialog));
    g_object_run_dispose(G_OBJECT(f.dialog));
    cleanup(&f);
    gtk_switch_set_active(GTK_SWITCH(toggle), FALSE);
    g_object_unref(toggle);
}
static void stale_session(void)
{
    Fixture f = fixture();
    replaced = TRUE;
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    g_assert_cmpuint(starts, ==, 0);
    replaced = FALSE; alive = FALSE;
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_cmpuint(starts, ==, 0);
    alive = TRUE;
    adw_window_set_content(f.window, gtk_box_new(GTK_ORIENTATION_VERTICAL, 0));
    WAIT_UNTIL(f.dialog->closed);
    g_assert_null(f.dialog->sess);
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_cmpuint(starts, ==, 0);
    cleanup(&f);
}
static void retry(void)
{
    Fixture f = fixture();
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_false(gtk_widget_is_sensitive(f.dialog->sw));
    finish("failed");
    g_assert_true(gtk_widget_is_sensitive(f.dialog->sw));
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    finish(NULL);
    g_assert_cmpstr(f.dialog->share_id, ==, "fixture");
    g_assert_true(gtk_widget_get_visible(f.dialog->body));
    g_assert_cmpuint(starts, ==, 2);
    cleanup(&f);
}
static void states(void)
{
    Fixture f = fixture();
    GtkWidget *toggle = f.dialog->sw, *mode = f.dialog->mode_dd, *body = f.dialog->body;
    g_assert_cmpstr(adw_dialog_get_title(ADW_DIALOG(f.dialog)), ==, _("共享 Console"));
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    capture(&f, "owner-off.png");
    gtk_drop_down_set_selected(GTK_DROP_DOWN(mode), 1);
    gtk_switch_set_active(GTK_SWITCH(toggle), TRUE);
    g_assert_cmpint(selected_mode, ==, HB_SHARE_COLLAB);
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_false(gtk_widget_get_visible(body));
    g_assert_true(gtk_widget_get_visible(f.dialog->progress));
    g_assert_false(gtk_widget_is_sensitive(toggle));
    g_assert_false(gtk_widget_is_sensitive(mode));
    capture(&f, "owner-starting.png");
    finish("relay rejected the start");
    g_assert_true(gtk_widget_get_visible(f.dialog->error));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(f.dialog->error)), ==, "relay rejected the start");
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(toggle)));
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_cmpuint(gtk_drop_down_get_selected(GTK_DROP_DOWN(mode)), ==, 1);
    g_assert_true(gtk_widget_is_sensitive(toggle));
    g_assert_false(gtk_widget_get_visible(f.dialog->progress));
    capture(&f, "owner-error.png");
    gtk_switch_set_active(GTK_SWITCH(toggle), TRUE);
    g_assert_false(gtk_widget_get_visible(f.dialog->error));
    finish(NULL);
    g_assert_true(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_true(gtk_widget_get_visible(body));
    g_assert_false(gtk_widget_get_visible(f.dialog->progress));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(f.dialog->code_lbl)), ==, "123 456");
    g_assert_true(f.dialog->sw == toggle && f.dialog->mode_dd == mode && f.dialog->body == body);
    capture(&f, "owner-active.png");
    stopping_dialog = f.dialog;
    gtk_switch_set_active(GTK_SWITCH(toggle), FALSE);
    g_assert_false(f.dialog->closed);
    g_assert_cmpuint(stops, ==, 1);
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_false(gtk_widget_get_visible(body));
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(toggle)));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(f.dialog->code_lbl)), ==, "");
    capture(&f, "owner-stopped.png");
    cleanup(&f);
}
static void external_states(void)
{
    Fixture f = fixture();
    has_share = pending_start = TRUE;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    g_assert_false(gtk_widget_is_sensitive(f.dialog->sw));
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_false(gtk_widget_get_visible(f.dialog->body));
    pending_start = FALSE;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_true(gtk_widget_get_visible(f.dialog->active_badge));
    has_share = FALSE;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    g_assert_false(gtk_widget_get_visible(f.dialog->active_badge));
    g_assert_false(gtk_widget_get_visible(f.dialog->body));
    g_assert_cmpuint(starts, ==, 0);
    g_assert_cmpuint(stops, ==, 0);
    cleanup(&f);
}
static void inline_failure(void)
{
    Fixture f = fixture();
    inline_error = TRUE;
    gtk_switch_set_active(GTK_SWITCH(f.dialog->sw), TRUE);
    g_assert_true(gtk_widget_get_visible(f.dialog->error));
    g_assert_false(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    g_assert_true(gtk_widget_is_sensitive(f.dialog->sw));
    g_assert_false(gtk_widget_get_visible(f.dialog->progress));
    cleanup(&f);
}
static void existing_share(gconstpointer data)
{
    gboolean pending = GPOINTER_TO_INT(data);
    Fixture f = fixture_with_state(TRUE, pending);
    g_assert_cmpuint(starts, ==, 0);
    g_assert_cmpuint(stops, ==, 0);
    g_assert_cmpstr(f.dialog->share_id, ==, "fixture");
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(f.dialog->sw)));
    g_assert_cmpint(gtk_widget_get_visible(f.dialog->active_badge), ==, !pending);
    g_assert_cmpint(gtk_widget_get_visible(f.dialog->progress), ==, pending);
    cleanup(&f);
}
static void participant_permissions(void)
{
    Fixture f = fixture_with_state(TRUE, FALSE);
    participants = TRUE;
    selected_mode = HB_SHARE_COLLAB;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    GList *parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    g_assert_cmpuint(g_list_length(parts), ==, 2);
    PartRow *guest = parts->data, *member = parts->next->data;
    g_assert_cmpint(guest->perm, ==, HB_SHARE_VIEW);
    g_assert_cmpint(member->perm, ==, HB_SHARE_COLLAB);
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_PAKE_OK,
                          2u, "guest", "", "");
    parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    guest = parts->data;
    g_assert_cmpint(guest->perm, ==, HB_SHARE_VIEW);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.dialog->mode_dd), 0);
    parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    member = parts->next->data;
    g_assert_cmpint(member->perm, ==, HB_SHARE_VIEW);
    reject_mode = TRUE;
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.dialog->mode_dd), 1);
    g_assert_cmpuint(gtk_drop_down_get_selected(GTK_DROP_DOWN(f.dialog->mode_dd)), ==, 0);
    parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    member = parts->next->data;
    g_assert_cmpint(member->perm, ==, HB_SHARE_VIEW);
    reject_mode = FALSE;
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.dialog->mode_dd), 1);
    parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    guest = parts->data;
    g_assert_cmpint(guest->perm, ==, HB_SHARE_VIEW);
    cleanup(&f);
}
static void participant_focus(void)
{
    Fixture f = fixture_with_state(TRUE, FALSE);
    participants = TRUE;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    GtkWidget *row = gtk_widget_get_first_child(f.dialog->plist);
    GtkWidget *remove = g_object_ref(gtk_widget_get_last_child(row));
    g_assert_true(gtk_widget_grab_focus(remove));
    selected_mode = HB_SHARE_COLLAB;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_true(row == gtk_widget_get_first_child(f.dialog->plist));
    g_assert_true(remove == gtk_widget_get_last_child(row));
    g_assert_true(gtk_widget_has_focus(remove));
    cleanup(&f);
    g_object_unref(remove);
}
static void settle(void)
{
    gint64 until = g_get_monotonic_time() + 250000;
    while (g_get_monotonic_time() < until) {
        while (g_main_context_iteration(NULL, FALSE)) {}
        g_usleep(1000);
    }
}
static graphene_rect_t bounds_in(GtkWidget *widget, GtkWidget *parent)
{
    graphene_rect_t bounds;
    g_assert_true(gtk_widget_compute_bounds(widget, parent, &bounds));
    return bounds;
}
static void assert_part_layout(PartRow *r, gboolean truncated)
{
    graphene_rect_t icon = bounds_in(r->icon, r->row);
    graphene_rect_t name = bounds_in(r->label, r->row);
    graphene_rect_t pill = bounds_in(r->pill, r->row);
    graphene_rect_t remove = bounds_in(r->remove, r->row);
    g_assert_cmpfloat_with_epsilon(name.origin.x, icon.origin.x + icon.size.width + 10, .1);
    g_assert_cmpfloat_with_epsilon(pill.origin.x, name.origin.x + name.size.width + 10, .1);
    g_assert_cmpfloat(pill.origin.x + pill.size.width + 10, <=, remove.origin.x);
    g_assert_cmpfloat(remove.origin.x + remove.size.width, <=, gtk_widget_get_width(r->row));
    int minimum, natural;
    gtk_widget_measure(r->pill, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
    g_assert_cmpfloat(pill.size.width, >=, natural);
    gtk_widget_measure(r->remove, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
    g_assert_cmpfloat(remove.size.width, >=, natural);
    gtk_widget_measure(r->label, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
    if (truncated) g_assert_cmpfloat(name.size.width, <, natural);
    else g_assert_cmpfloat_with_epsilon(name.size.width, natural, .1);
    g_assert_cmpint(pango_layout_is_ellipsized(gtk_label_get_layout(GTK_LABEL(r->label))), ==, truncated);
}
static void participant_layout(void)
{
    Fixture f = fixture_with_state(TRUE, FALSE);
    participants = TRUE; member_name = "Ada"; member_device = "Mac";
    selected_mode = HB_SHARE_COLLAB;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    settle();
    GList *parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    PartRow *guest = parts->data, *member = parts->next->data;
    assert_part_layout(guest, FALSE); assert_part_layout(member, FALSE);
    g_assert_true(HB_IS_ICON(member->icon));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(member->pill)), ==, _("可输入"));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(guest->pill)), ==, _("只读"));
    g_autofree char *count_title = g_strdup_printf(_("参与者 (%d)"), 2);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(f.dialog->participants_title)), ==, count_title);
    capture(&f, "participants-short.png");
    GtkWidget *remove = g_object_ref(member->remove);
    g_assert_true(gtk_widget_grab_focus(remove));
    g_autofree char *long_name = g_strnfill(300, 'W');
    member_name = long_name; member_device = "Pixel 8"; reverse_parts = TRUE;
    selected_mode = HB_SHARE_VIEW;
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_JOINED, 3u, "", "", "");
    settle();
    parts = g_object_get_data(G_OBJECT(f.dialog), "parts");
    g_assert_true(member == parts->next->data);
    g_assert_true(member->remove == remove);
    g_assert_true(gtk_widget_has_focus(remove));
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(member->pill)), ==, _("只读"));
    g_assert_true(g_str_has_prefix(gtk_widget_get_tooltip_text(member->label), long_name));
    assert_part_layout(member, TRUE);
    capture(&f, "participants-long.png");
    gtk_window_set_default_size(GTK_WINDOW(f.window), 480, 600);
    settle(); assert_part_layout(member, TRUE);
    graphene_rect_t row = bounds_in(member->row, GTK_WIDGET(f.window));
    g_assert_cmpfloat(row.origin.x, >=, 0);
    g_assert_cmpfloat(row.origin.x + row.size.width, <=, gtk_widget_get_width(GTK_WIDGET(f.window)));
    capture(&f, "participants-narrow.png");
    g_signal_emit_by_name(remove, "clicked");
    g_assert_cmpuint(kicks, ==, 1); g_assert_cmpuint(kicked_id, ==, 3);
    GtkWidget *old_guest_remove = g_object_ref(guest->remove);
    member_only = TRUE;
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_LEFT, 2u, "", "", "");
    g_assert_true(gtk_widget_has_focus(remove));
    g_assert_true(gtk_widget_get_first_child(f.dialog->plist) == member->row);
    g_signal_emit_by_name(old_guest_remove, "clicked");
    g_assert_cmpuint(kicks, ==, 1);
    g_object_unref(old_guest_remove);
    /* A new share reuses peer IDs, but not the previous share's controls. */
    service_id = "replacement";
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_true(gtk_widget_get_last_child(gtk_widget_get_first_child(f.dialog->plist)) != remove);
    g_signal_emit_by_name(remove, "clicked");
    g_assert_cmpuint(kicks, ==, 1);
    participants = FALSE;
    g_signal_emit_by_name(service, "share-changed", "replacement");
    g_assert_null(gtk_widget_get_first_child(f.dialog->plist));
    g_assert_true(gtk_widget_get_visible(f.dialog->empty_lbl));
    cleanup(&f);
    g_signal_emit_by_name(remove, "clicked"); g_object_unref(remove);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); adw_init();
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_path(css, TEST_STYLE_PATH);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
    g_test_add_data_func("/share-dialog/destroy-late-failure", "late failure", close_pending);
    g_test_add_data_func("/share-dialog/destroy-late-success", NULL, close_pending);
    g_test_add_func("/share-dialog/retained-closed", retained_closed);
    g_test_add_func("/share-dialog/stale-session", stale_session);
    g_test_add_func("/share-dialog/retry", retry);
    g_test_add_func("/share-dialog/states", states);
    g_test_add_func("/share-dialog/external-states", external_states);
    g_test_add_func("/share-dialog/inline-failure", inline_failure);
    g_test_add_data_func("/share-dialog/open-starting", GINT_TO_POINTER(TRUE), existing_share);
    g_test_add_data_func("/share-dialog/open-active", GINT_TO_POINTER(FALSE), existing_share);
    g_test_add_func("/share-dialog/participant-permissions", participant_permissions);
    g_test_add_func("/share-dialog/participant-focus", participant_focus);
    g_test_add_func("/share-dialog/participant-layout", participant_layout);
    return g_test_run();
}
