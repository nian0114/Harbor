/* Production owner binding lifecycle; service events are controlled. */
#include "../src/hb-share-owner.c"

struct _HbShareService { GObject parent; };
G_DEFINE_TYPE(HbShareService, hb_share_service, G_TYPE_OBJECT)
static HbShareService *service;
static hb_session *shared;
static guint notifications;
static gboolean starting;
static int mode = HB_SHARE_VIEW, participant_perm = HB_SHARE_VIEW;
static gboolean participant_guest, participant_present;
static char *last_body, *last_title, *last_tab;
static void hb_share_service_init(HbShareService *s) { (void)s; }
static void hb_share_service_class_init(HbShareServiceClass *c)
{
    g_signal_new("share-changed", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 1, G_TYPE_STRING);
    g_signal_new("owner-event", G_TYPE_FROM_CLASS(c), G_SIGNAL_RUN_FIRST, 0,
        NULL, NULL, NULL, G_TYPE_NONE, 6, G_TYPE_STRING, G_TYPE_INT, G_TYPE_UINT,
        G_TYPE_STRING, G_TYPE_STRING, G_TYPE_STRING);
}
HbShareService *hb_share_service_default(void) { return service; }
const char *hb_share_service_share_for_session(HbShareService *s, hb_session *session)
{ (void)s; return session == shared ? "fixture" : NULL; }
int hb_share_service_mode(HbShareService *s, const char *id)
{ (void)s; (void)id; return mode; }
void hb_share_service_bind_tab(HbShareService *s, const char *id, const char *tab)
{ (void)s; (void)id; (void)tab; }
gboolean hb_share_service_starting(HbShareService *s, const char *id)
{ (void)s; (void)id; return starting; }
GList *hb_share_service_participants(HbShareService *s, const char *id)
{
    g_assert_true(s == service); g_assert_cmpstr(id, ==, "fixture");
    /* An unrelated collaborator must never determine the joining peer's grant. */
    hb_share_part *other = g_new0(hb_share_part, 1);
    other->id = 3; other->perm = HB_SHARE_COLLAB;
    GList *parts = g_list_append(NULL, other);
    if (participant_present) {
        hb_share_part *part = g_new0(hb_share_part, 1);
        part->id = 2; part->perm = participant_perm; part->guest = participant_guest;
        parts = g_list_append(parts, part);
    }
    return parts;
}
void hb_share_part_free(hb_share_part *part) { g_free(part); }
void hb_notify_post(const char *kind, const char *title, const char *body, const char *tab)
{
    g_assert_cmpstr(kind, ==, "share"); notifications++;
    g_free(last_body); last_body = g_strdup(body);
    g_free(last_title); last_title = g_strdup(title);
    g_free(last_tab); last_tab = g_strdup(tab);
}
static void clear_notification(void)
{
    g_clear_pointer(&last_body, g_free); g_clear_pointer(&last_title, g_free);
    g_clear_pointer(&last_tab, g_free); notifications = 0;
}

static void rebind(void)
{
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    GtkWidget *page = g_object_ref_sink(gtk_box_new(GTK_ORIENTATION_VERTICAL, 0));
    GtkWidget *button = gtk_button_new();
    gtk_box_append(GTK_BOX(page), button);
    GtkWidget *status = gtk_label_new(_("共享中"));
    gtk_box_append(GTK_BOX(page), status);
    int first, second;
    hb_share_owner_wire(page, (hb_session *)&first, button, status, "first");
    hb_share_owner_wire(page, (hb_session *)&second, button, status, "second");
    guint handlers = g_signal_handlers_block_matched(page, G_SIGNAL_MATCH_FUNC,
        0, 0, NULL, on_page_destroy, NULL);
    g_assert_cmpuint(handlers, ==, 1);
    g_signal_handlers_unblock_matched(page, G_SIGNAL_MATCH_FUNC, 0, 0, NULL, on_page_destroy, NULL);
    shared = (hb_session *)&first;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_false(gtk_widget_has_css_class(button, "share-on"));
    g_assert_false(gtk_widget_get_visible(status));
    shared = (hb_session *)&second;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_true(gtk_widget_has_css_class(button, "share-on"));
    g_assert_true(gtk_widget_get_visible(status));
    g_assert_true(hb_share_owner_active(shared));
    starting = TRUE;
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_assert_false(gtk_widget_has_css_class(button, "share-on"));
    g_assert_false(gtk_widget_get_visible(status));
    g_assert_false(hb_share_owner_active(shared));
    starting = FALSE;
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_JOINED, 2u, "guest", "", "");
    g_assert_cmpuint(notifications, ==, 1);
    g_object_run_dispose(G_OBJECT(page));
    g_assert_null(g_object_get_data(G_OBJECT(page), "hb-share-wire"));
    g_object_run_dispose(G_OBJECT(page));
    g_object_unref(page);
    g_signal_emit_by_name(service, "share-changed", "fixture");
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_JOINED, 2u, "guest", "", "");
    g_assert_cmpuint(notifications, ==, 1);
    g_object_unref(service);
    clear_notification();
}
static void effective_notification_permission(void)
{
    service = g_object_new(HB_TYPE_SHARE_SERVICE, NULL);
    GtkWidget *page = g_object_ref_sink(gtk_box_new(GTK_ORIENTATION_VERTICAL, 0));
    GtkWidget *button = gtk_button_new(), *status = gtk_label_new("");
    gtk_box_append(GTK_BOX(page), button); gtk_box_append(GTK_BOX(page), status);
    int session;
    shared = (hb_session *)&session;
    hb_share_owner_wire(page, shared, button, status, "original-tab");
    const struct { int event, session_mode, perm; gboolean guest, present, input; } cases[] = {
        {HB_SH_EV_PAKE_OK, HB_SHARE_COLLAB, HB_SHARE_VIEW, TRUE, TRUE, FALSE},
        {HB_SH_EV_JOINED, HB_SHARE_COLLAB, HB_SHARE_VIEW, FALSE, TRUE, FALSE},
        {HB_SH_EV_JOINED, HB_SHARE_VIEW, HB_SHARE_COLLAB, FALSE, TRUE, TRUE},
        {HB_SH_EV_JOINED, HB_SHARE_COLLAB, HB_SHARE_COLLAB, TRUE, TRUE, FALSE},
        {HB_SH_EV_JOINED, HB_SHARE_COLLAB, HB_SHARE_COLLAB, FALSE, FALSE, FALSE},
        {HB_SH_EV_PAKE_OK, HB_SHARE_COLLAB, HB_SHARE_COLLAB, FALSE, TRUE, FALSE},
    };
    for (guint i = 0; i < G_N_ELEMENTS(cases); i++) {
        mode = cases[i].session_mode; participant_perm = cases[i].perm;
        participant_guest = cases[i].guest; participant_present = cases[i].present;
        g_signal_emit_by_name(service, "owner-event", "fixture", cases[i].event, 2u,
                              "peer-name", "peer-device", "");
        g_assert_cmpuint(notifications, ==, i + 1);
        g_autofree char *expected = g_strdup_printf(_("正在%s"),
            cases[i].input ? _("协作") : _("观看"));
        g_assert_cmpstr(last_body, ==, expected);
        g_assert_cmpstr(last_tab, ==, "original-tab");
        g_autofree char *title = g_strdup_printf(_("%s 加入共享"), "peer-device");
        g_assert_cmpstr(last_title, ==, title);
    }
    g_signal_emit_by_name(service, "owner-event", "other-share", HB_SH_EV_JOINED,
                          2u, "peer", "", "");
    g_assert_cmpuint(notifications, ==, G_N_ELEMENTS(cases));
    g_signal_emit_by_name(service, "owner-event", "fixture", HB_SH_EV_LEFT,
                          2u, "peer-name", "", "");
    g_assert_null(last_body);
    g_autofree char *title = g_strdup_printf(_("%s 离开"), "peer-name");
    g_assert_cmpstr(last_title, ==, title);
    g_object_unref(page); g_object_unref(service);
    shared = NULL; mode = HB_SHARE_VIEW; clear_notification();
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL); gtk_init();
    g_test_add_func("/share-owner/rebind-dispose", rebind);
    g_test_add_func("/share-owner/effective-notification-permission", effective_notification_permission);
    return g_test_run();
}
