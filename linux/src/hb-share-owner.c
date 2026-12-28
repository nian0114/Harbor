/* owner 侧页胶合（hb-share-owner.h）。 */

#include "hb-share-owner.h"
#include "hb-share.h"
#include "hb-notify.h"

#include <string.h>
#include <glib/gi18n.h>

typedef struct {
    hb_session *sess;            /* borrowed */
    GtkWidget  *page;
    GtkWidget  *btn;
    GtkWidget  *status;          /* page-owned status label */
    char       *tab_id;
    gulong      s1, s2, destroy_id;
} ShareWire;

gboolean hb_share_owner_active(hb_session *sess)
{
    HbShareService *s = hb_share_service_default();
    const char *sid = sess ? hb_share_service_share_for_session(s, sess) : NULL;
    return sid && !hb_share_service_starting(s, sid);
}

static void wire_refresh(ShareWire *w)
{
    HbShareService *s = hb_share_service_default();
    const char *sid = hb_share_service_share_for_session(s, w->sess);
    gboolean on = sid && !hb_share_service_starting(s, sid);
    if (on)
        gtk_widget_add_css_class(w->btn, "share-on");
    else
        gtk_widget_remove_css_class(w->btn, "share-on");
    gtk_accessible_update_property(GTK_ACCESSIBLE(w->btn),
        GTK_ACCESSIBLE_PROPERTY_LABEL, on ? _("共享中") : _("共享 Console"), -1);
    gtk_widget_set_visible(w->status, on);
    if (sid && w->tab_id)
        hb_share_service_bind_tab(s, sid, w->tab_id);
}

static void on_changed(HbShareService *s, const char *sid, ShareWire *w)
{
    (void)s; (void)sid;
    wire_refresh(w);
}

static gboolean participant_can_input(HbShareService *s, const char *sid, guint pid)
{
    gboolean input = FALSE;
    GList *parts = hb_share_service_participants(s, sid);
    for (GList *it = parts; it; it = it->next) {
        hb_share_part *part = it->data;
        if (part->id == pid) {
            input = !part->guest && part->perm == HB_SHARE_COLLAB;
            break;
        }
    }
    g_list_free_full(parts, (GDestroyNotify)hb_share_part_free);
    return input;
}

static void on_owner_event(HbShareService *s, const char *sid,
                           int type, guint pid,
                           const char *name, const char *device,
                           const char *text, ShareWire *w)
{
    const char *my;
    char *title, *body;
    (void)text;
    my = hb_share_service_share_for_session(s, w->sess);
    if (!my || !sid || strcmp(sid, my)) return;
    switch (type) {
    case HB_SH_EV_JOINED:
    case HB_SH_EV_PAKE_OK:
        title = g_strdup_printf(_("%s 加入共享"),
            device && *device ? device :
            (name && *name ? name : "guest"));
        body = g_strdup_printf(_("正在%s"),
            type == HB_SH_EV_JOINED && participant_can_input(s, my, pid)
                ? _("协作") : _("观看"));
        hb_notify_post("share", title, body, w->tab_id);
        g_free(title); g_free(body);
        break;
    case HB_SH_EV_LEFT:
        title = g_strdup_printf(_("%s 离开"),
            device && *device ? device :
            (name && *name ? name : "guest"));
        hb_notify_post("share", title, NULL, w->tab_id);
        g_free(title);
        break;
    default:
        break;
    }
}

static void wire_free(gpointer p)
{
    ShareWire *w = p;
    if (w->destroy_id && g_signal_handler_is_connected(w->page, w->destroy_id))
        g_signal_handler_disconnect(w->page, w->destroy_id);
    g_signal_handler_disconnect(hb_share_service_default(), w->s1);
    g_signal_handler_disconnect(hb_share_service_default(), w->s2);
    g_free(w->tab_id);
    g_free(w);
}

static void on_page_destroy(GtkWidget *page, gpointer ud)
{ (void)ud; g_object_set_data(G_OBJECT(page), "hb-share-wire", NULL); }

void hb_share_owner_wire(GtkWidget *page, hb_session *sess,
                         GtkWidget *share_btn,
                         GtkWidget *share_status, const char *tab_id)
{
    ShareWire *w;
    if (!page || !sess || !share_btn || !share_status) return;
    g_object_set_data(G_OBJECT(page), "hb-share-wire", NULL);
    w = g_new0(ShareWire, 1);
    w->page = page;
    w->sess = sess;
    w->btn = share_btn;
    w->status = share_status;
    w->tab_id = g_strdup(tab_id);
    w->s1 = g_signal_connect(hb_share_service_default(),
        "share-changed", G_CALLBACK(on_changed), w);
    w->s2 = g_signal_connect(hb_share_service_default(),
        "owner-event", G_CALLBACK(on_owner_event), w);
    g_object_set_data_full(G_OBJECT(page), "hb-share-wire", w, wire_free);
    w->destroy_id = g_signal_connect(page, "destroy",
                     G_CALLBACK(on_page_destroy), w);
    wire_refresh(w);
}
