/* FR-12 owner 共享对话框（prototype openShareModal）。 */

#include "hb-switch.h"
#include "hb-share-dialog.h"
#include "hb-share.h"
#include "hb-sync.h"
#include "hb-icons.h"
#include "hb-vault-page.h"
#include "hb-window.h"
#include "hb-session-page.h"

#include <string.h>
#include <glib/gi18n.h>

struct _HbShareDialog {
    AdwDialog    parent;

    hb_session  *sess;          /* borrowed */
    char        *title, *host;
    char        *share_id;      /* owned；active 或 starting */
    gboolean     starting;
    gboolean     stopping;
    gboolean     closed;
    GWeakRef     origin;        /* session page; never keep a closed tab alive */

    GtkWidget   *active_badge;
    GtkWidget   *progress;
    GtkWidget   *progress_label;
    GtkWidget   *spinner;
    GtkWidget   *error;
    GtkWidget   *sw;            /* 开启云端共享 */
    GtkWidget   *mode_dd;       /* 参与权限 */
    GtkWidget   *body;          /* 共享信息区（激活后可见） */
    GtkWidget   *link_row;
    GtkWidget   *code_lbl;
    GtkWidget   *participants_title;
    GtkWidget   *plist;         /* 参与者列表 */
    GtkWidget   *empty_lbl;
    GtkWidget   *stop_btn;
    GtkWidget   *signedout;     /* 未登录提示 */
    gulong       sig_changed, sig_event;
    gboolean     updating;
};

#define HB_TYPE_SHARE_DIALOG (hb_share_dialog_get_type())
G_DECLARE_FINAL_TYPE(HbShareDialog, hb_share_dialog, HB, SHARE_DIALOG,
                     AdwDialog)
G_DEFINE_TYPE(HbShareDialog, hb_share_dialog, ADW_TYPE_DIALOG)

static void refresh(HbShareDialog *d);
static void refresh_plist(HbShareDialog *d, GList *snapshot);

static void unsubscribe(HbShareDialog *d)
{
    HbShareService *service = hb_share_service_default();
    if (d->sig_changed) g_signal_handler_disconnect(service, d->sig_changed);
    if (d->sig_event) g_signal_handler_disconnect(service, d->sig_event);
    d->sig_changed = d->sig_event = 0;
}

static void on_closed(HbShareDialog *d, gpointer unused)
{
    (void)unused;
    d->closed = TRUE;
    unsubscribe(d);
}

static void on_origin_destroy(GtkWidget *origin, HbShareDialog *d)
{
    (void)origin;
    d->sess = NULL;
    on_closed(d, NULL);
    if (gtk_widget_get_root(GTK_WIDGET(d)))
        adw_dialog_force_close(ADW_DIALOG(d));
}

static gboolean session_available(HbShareDialog *d)
{
    g_autoptr(GtkWidget) origin = g_weak_ref_get(&d->origin);
    if (d->closed || !origin || !d->sess) return FALSE;
    if (HB_IS_SESSION_PAGE(origin)) {
        HbTerminal *term = hb_session_page_terminal(HB_SESSION_PAGE(origin));
        if (!term || hb_terminal_get_session(term) != d->sess) return FALSE;
    }
    return hb_session_alive(d->sess);
}

static void on_kick_btn(GtkButton *b, HbShareDialog *d)
{
    if (d->closed || !d->share_id) return;
    GtkWidget *row = gtk_widget_get_parent(GTK_WIDGET(b));
    if (!row || gtk_widget_get_parent(row) != d->plist) return;
    hb_share_service_kick(hb_share_service_default(), d->share_id,
        (uint32_t)GPOINTER_TO_UINT(
            g_object_get_data(G_OBJECT(b), "pid")));
}

static void on_goto_account(GtkButton *b, HbShareDialog *d)
{
    GtkRoot *r;
    GtkWidget *vp;
    (void)b;
    if (d->closed) return;
    r = gtk_widget_get_root(GTK_WIDGET(d));
    if (HB_IS_WINDOW(r) &&
        (vp = hb_window_vault_page(HB_WINDOW(r))))
        hb_vault_page_set_section(HB_VAULT_PAGE(vp), "account");
    adw_dialog_close(ADW_DIALOG(d));
}

/* --------------------------- 参与者列表 --------------------------- */
/* The service applies owner events before notifying dialogs; its snapshot
 * carries the effective grant, including guests that must remain read-only. */
typedef struct {
    uint32_t id;
    char    *name, *device;
    int      perm;
    gboolean guest;
    GtkWidget *row;             /* owned across removal/disposal */
    GtkWidget *icon, *label, *pill, *remove;
} PartRow;

static void free_prow(gpointer p)
{
    PartRow *r = p;
    GtkWidget *parent = gtk_widget_get_parent(r->row);
    if (parent) gtk_box_remove(GTK_BOX(parent), r->row);
    g_object_unref(r->row);
    g_free(r->name); g_free(r->device); g_free(r);
}

static const char *participant_icon(const char *device)
{
    g_autofree char *lower = g_ascii_strdown(device ? device : "", -1);
    const char *phones[] = {"android", "iphone", "ipad", "pixel", "phone"};
    const char *computers[] = {"mac", "windows", "linux", "laptop", "desktop"};
    for (guint i = 0; i < G_N_ELEMENTS(phones); i++)
        if (strstr(lower, phones[i])) return "phone";
    for (guint i = 0; i < G_N_ELEMENTS(computers); i++)
        if (strstr(lower, computers[i])) return "laptop";
    return "monitor";
}

static PartRow *new_part(HbShareDialog *d, guint id)
{
    PartRow *r = g_new0(PartRow, 1);
    r->id = id;
    r->row = g_object_ref_sink(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10));
    gtk_widget_add_css_class(r->row, "hb-share-participant");
    r->icon = hb_icon_new("monitor", 16);
    gtk_widget_set_valign(r->icon, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(r->row), r->icon);
    r->label = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(r->label), 0);
    gtk_label_set_single_line_mode(GTK_LABEL(r->label), TRUE);
    gtk_label_set_ellipsize(GTK_LABEL(r->label), PANGO_ELLIPSIZE_END);
    gtk_box_append(GTK_BOX(r->row), r->label);
    r->pill = gtk_label_new("");
    gtk_widget_add_css_class(r->pill, "hb-share-pill");
    gtk_widget_set_valign(r->pill, GTK_ALIGN_CENTER);
    gtk_label_set_single_line_mode(GTK_LABEL(r->pill), TRUE);
    gtk_box_append(GTK_BOX(r->row), r->pill);
    GtkWidget *space = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(space, TRUE);
    gtk_box_append(GTK_BOX(r->row), space);
    r->remove = gtk_button_new_with_label(_("移除"));
    gtk_widget_add_css_class(r->remove, "tbtn");
    gtk_widget_set_valign(r->remove, GTK_ALIGN_CENTER);
    g_object_set_data(G_OBJECT(r->remove), "pid", GUINT_TO_POINTER(id));
    g_signal_connect_object(r->remove, "clicked", G_CALLBACK(on_kick_btn), d, 0);
    gtk_box_append(GTK_BOX(r->row), r->remove);
    gtk_box_append(GTK_BOX(d->plist), r->row);
    return r;
}

static void update_part(PartRow *r, const hb_share_part *part)
{
    if (g_strcmp0(r->name, part->name) || g_strcmp0(r->device, part->device)) {
        g_free(r->name); r->name = g_strdup(part->name);
        g_free(r->device); r->device = g_strdup(part->device);
        g_autofree char *label = g_strdup_printf("%s%s%s", r->name ? r->name : "",
            r->name && *r->name && r->device && *r->device ? " · " : "",
            r->device ? r->device : "");
        gtk_label_set_text(GTK_LABEL(r->label), label);
        gtk_widget_set_tooltip_text(r->label, label);
        hb_icon_set_name(HB_ICON(r->icon), participant_icon(r->device));
        g_autofree char *remove_label = g_strdup_printf(_("移除参与者 %s"), label);
        gtk_accessible_update_property(GTK_ACCESSIBLE(r->remove),
            GTK_ACCESSIBLE_PROPERTY_LABEL, remove_label, -1);
    }
    r->guest = part->guest;
    r->perm = part->guest ? HB_SHARE_VIEW : part->perm;
    gboolean collab = r->perm == HB_SHARE_COLLAB;
    gtk_label_set_text(GTK_LABEL(r->pill), collab ? _("可输入") : _("只读"));
    if (collab) gtk_widget_add_css_class(r->pill, "collab");
    else gtk_widget_remove_css_class(r->pill, "collab");
}

static gint compare_part(gconstpointer a, gconstpointer b)
{
    guint x = ((const hb_share_part *)a)->id, y = ((const hb_share_part *)b)->id;
    return (x > y) - (x < y);
}

static void refresh_plist(HbShareDialog *d, GList *snapshot)
{
    GList *old = g_object_steal_data(G_OBJECT(d), "parts"), *rows = NULL;
    /* Hash table iteration order must not move a focused participant around. */
    GList *sorted = g_list_sort(g_list_copy(snapshot), compare_part);
    GtkWidget *previous = NULL;
    for (GList *l = sorted; l; l = l->next) {
        hb_share_part *part = l->data;
        PartRow *r = NULL;
        for (GList *it = old; it; it = it->next) {
            PartRow *candidate = it->data;
            if (candidate->id == part->id) {
                r = candidate;
                old = g_list_delete_link(old, it);
                break;
            }
        }
        if (!r) r = new_part(d, part->id);
        update_part(r, part);
        if (gtk_widget_get_prev_sibling(r->row) != previous)
            gtk_box_reorder_child_after(GTK_BOX(d->plist), r->row, previous);
        previous = r->row;
        rows = g_list_append(rows, r);
    }
    g_list_free(sorted);
    g_list_free_full(old, free_prow);
    g_object_set_data(G_OBJECT(d), "parts", rows);
    gtk_widget_set_visible(d->empty_lbl, rows == NULL);
    g_autofree char *title = g_strdup_printf(_("参与者 (%d)"), (int)g_list_length(rows));
    gtk_label_set_text(GTK_LABEL(d->participants_title), title);
}

/* --------------------------- service signals --------------------------- */

static void on_owner_event(HbShareService *s, const char *sid,
                           int type, guint pid,
                           const char *name, const char *device,
                           const char *text, HbShareDialog *d)
{
    (void)s; (void)pid; (void)name; (void)device; (void)text;
    if (d->closed || !d->share_id || g_strcmp0(sid, d->share_id)) return;
    if (type == HB_SH_EV_JOINED || type == HB_SH_EV_LEFT ||
        type == HB_SH_EV_PAKE_OK || type == HB_SH_EV_PAKE_FAIL)
        refresh(d);
}

static void on_share_changed(HbShareService *s, const char *sid,
                             HbShareDialog *d)
{
    (void)s;
    if (!d->share_id || !sid || !strcmp(sid, d->share_id))
        refresh(d);
}

/* --------------------------- 回调 --------------------------- */

static void started_cb(HbShareService *s, const char *sid,
                       const char *err, gpointer ud)
{
    GWeakRef *request = ud;
    g_autoptr(HbShareDialog) d = g_weak_ref_get(request);
    g_weak_ref_clear(request);
    g_free(request);
    (void)s;
    (void)sid;
    if (!d || d->closed) return;
    d->starting = FALSE;
    gtk_label_set_text(GTK_LABEL(d->error), err ? err : "");
    gtk_widget_set_visible(d->error, err != NULL);
    refresh(d);
}

static void stop_share(HbShareDialog *d, gboolean close)
{
    if (d->closed || d->starting || d->stopping || !d->share_id) return;
    g_autofree char *id = g_strdup(d->share_id);
    d->stopping = TRUE;
    gtk_widget_set_visible(d->error, FALSE);
    refresh(d);
    hb_share_service_stop(hb_share_service_default(), id);
    d->stopping = FALSE;
    refresh(d);
    if (close) adw_dialog_close(ADW_DIALOG(d));
}

static void on_switch(GtkSwitch *sw, GParamSpec *ps, HbShareDialog *d)
{
    (void)ps;
    if (d->closed || d->updating) return;
    if (d->starting || d->stopping ||
        (d->share_id && hb_share_service_starting(hb_share_service_default(), d->share_id))) {
        refresh(d);
        return;
    }
    gboolean on = gtk_switch_get_active(sw);
    if (on && !d->share_id) {
        if (!session_available(d)) { refresh(d); return; }
        GWeakRef *request = g_new0(GWeakRef, 1);
        g_weak_ref_init(request, d);
        d->starting = TRUE;
        gtk_widget_set_visible(d->error, FALSE);
        refresh(d);
        hb_share_service_start(hb_share_service_default(),
                               d->sess, d->title, d->host,
                               gtk_drop_down_get_selected(
                                   GTK_DROP_DOWN(d->mode_dd)) == 1
                                   ? HB_SHARE_COLLAB : HB_SHARE_VIEW,
                               started_cb, request);
        refresh(d);
    } else if (!on && d->share_id) {
        stop_share(d, FALSE);
    }
}

static void on_mode(GtkDropDown *dd, GParamSpec *ps, HbShareDialog *d)
{
    int mode;
    (void)ps;
    if (d->closed || d->updating || !d->share_id) return;
    mode = gtk_drop_down_get_selected(dd) == 1
           ? HB_SHARE_COLLAB : HB_SHARE_VIEW;
    hb_share_service_set_mode(hb_share_service_default(),
                              d->share_id, mode);
    refresh(d);
}

static void on_copy(GtkButton *b, HbShareDialog *d)
{
    const char *link;
    (void)b;
    if (d->closed) return;
    link = hb_share_service_link(hb_share_service_default(),
                                 d->share_id);
    if (link) {
        GdkClipboard *cb = gdk_display_get_clipboard(
            gtk_widget_get_display(GTK_WIDGET(d)));
        gdk_clipboard_set_text(cb, link);
    }
}

static void on_regen(GtkButton *b, HbShareDialog *d)
{
    (void)b;
    if (d->closed) return;
    if (d->share_id)
        hb_share_service_regen(hb_share_service_default(),
                               d->share_id);
    refresh(d);
}

static void on_stop(GtkButton *b, HbShareDialog *d)
{
    (void)b;
    stop_share(d, TRUE);
}

/* --------------------------- refresh --------------------------- */

static void refresh(HbShareDialog *d)
{
    HbShareService *s = hb_share_service_default();
    gboolean in;
    const char *link, *code;
    char fmt[8];

    if (d->closed) return;
    gboolean available = session_available(d);
    const char *sid = available ? hb_share_service_share_for_session(s, d->sess) : NULL;
    if (g_strcmp0(sid, d->share_id)) {
        /* Participant IDs belong to a share, not to the dialog's lifetime. */
        g_list_free_full(g_object_steal_data(G_OBJECT(d), "parts"), free_prow);
        g_free(d->share_id);
        d->share_id = g_strdup(sid);
    }
    gboolean pending = d->starting || (sid && hb_share_service_starting(s, sid));
    gboolean active = sid && !pending && !d->stopping;
    in = hb_sync_service_state(hb_sync_service_default()) != HB_SYNC_SIGNED_OUT;
    gtk_widget_set_visible(d->signedout, !in);
    gtk_widget_set_sensitive(d->sw, in && available && !pending && !d->stopping);
    gtk_widget_set_sensitive(d->mode_dd, in && available && !pending && !d->stopping);
    gtk_widget_set_visible(d->active_badge, active);
    gtk_widget_set_visible(d->body, active);
    gtk_widget_set_visible(d->progress, pending || d->stopping);
    gtk_label_set_text(GTK_LABEL(d->progress_label),
        d->stopping ? _("正在停止共享…") : _("正在开启共享…"));
    if (pending || d->stopping) gtk_spinner_start(GTK_SPINNER(d->spinner));
    else gtk_spinner_stop(GTK_SPINNER(d->spinner));
    d->updating = TRUE;
    gtk_switch_set_active(GTK_SWITCH(d->sw), sid != NULL || (available && d->starting));
    d->updating = FALSE;
    if (!active) {
        gtk_label_set_text(GTK_LABEL(d->link_row), "");
        gtk_label_set_text(GTK_LABEL(d->code_lbl), "");
        refresh_plist(d, NULL);
        return;
    }

    GList *snapshot = hb_share_service_participants(s, d->share_id);
    refresh_plist(d, snapshot);
    g_list_free_full(snapshot, (GDestroyNotify)hb_share_part_free);

    link = hb_share_service_link(s, d->share_id);
    code = hb_share_service_code(s, d->share_id);
    d->updating = TRUE;
    if (link)
        gtk_label_set_label(GTK_LABEL(d->link_row), link);
    if (code && strlen(code) >= 3) {
        snprintf(fmt, sizeof fmt, "%.3s %.3s", code, code + 3);
        gtk_label_set_label(GTK_LABEL(d->code_lbl), fmt);
    }
    gtk_drop_down_set_selected(GTK_DROP_DOWN(d->mode_dd),
        hb_share_service_mode(s, d->share_id) == HB_SHARE_COLLAB
            ? 1 : 0);
    d->updating = FALSE;
}

/* --------------------------- 构造 --------------------------- */

static GtkWidget *row_lbl(const char *txt, const char *css)
{
    GtkWidget *l = gtk_label_new(txt);
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    if (css) gtk_widget_add_css_class(l, css);
    return l;
}

static void hb_share_dialog_init(HbShareDialog *d)
{
    GtkWidget *tb, *root, *hd, *swrow, *mrow, *lrow, *crow, *hint,
              *stopwrap, *join;
    const char *modes[] = { _("仅观看"), _("可协作输入"), NULL };

    g_weak_ref_init(&d->origin, NULL);
    g_signal_connect(d, "closed", G_CALLBACK(on_closed), NULL);
    tb = adw_toolbar_view_new();
    hd = adw_header_bar_new();
    adw_dialog_set_title(ADW_DIALOG(d), _("共享 Console"));
    GtkWidget *heading = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    gtk_box_append(GTK_BOX(heading), adw_window_title_new(_("共享 Console"), NULL));
    d->active_badge = gtk_label_new(_("共享中"));
    gtk_widget_add_css_class(d->active_badge, "hb-share-pill");
    gtk_widget_add_css_class(d->active_badge, "collab");
    gtk_widget_set_valign(d->active_badge, GTK_ALIGN_CENTER);
    gtk_widget_set_visible(d->active_badge, FALSE);
    gtk_box_append(GTK_BOX(heading), d->active_badge);
    adw_header_bar_set_title_widget(ADW_HEADER_BAR(hd), heading);
    adw_toolbar_view_add_top_bar(ADW_TOOLBAR_VIEW(tb), hd);

    root = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
    gtk_widget_set_margin_start(root, 18);
    gtk_widget_set_margin_end(root, 18);
    gtk_widget_set_margin_top(root, 10);
    gtk_widget_set_margin_bottom(root, 18);
    gtk_widget_set_size_request(root, 420, -1);

    /* 未登录提示 */
    d->signedout = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    gtk_box_append(GTK_BOX(d->signedout),
        row_lbl(_("共享需要登录 Harbor 账号"), "hb-share-hint-title"));
    join = gtk_button_new_with_label(_("前往账号登录"));
    gtk_widget_set_halign(join, GTK_ALIGN_CENTER);
    g_signal_connect_object(join, "clicked",
                     G_CALLBACK(on_goto_account), d, 0);
    gtk_box_append(GTK_BOX(d->signedout), join);
    gtk_box_append(GTK_BOX(root), d->signedout);

    /* 开启云端共享 */
    swrow = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_box_append(GTK_BOX(swrow),
        row_lbl(_("开启云端共享"), "hb-share-row-title"));
    d->sw = hb_switch_new();
    gtk_widget_set_hexpand(d->sw, TRUE);
    gtk_widget_set_halign(d->sw, GTK_ALIGN_END);
    gtk_widget_set_valign(d->sw, GTK_ALIGN_CENTER);
    g_signal_connect_object(d->sw, "notify::active",
                     G_CALLBACK(on_switch), d, 0);
    gtk_box_append(GTK_BOX(swrow), d->sw);
    gtk_box_append(GTK_BOX(root), swrow);

    /* 参与权限 */
    mrow = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_box_append(GTK_BOX(mrow),
        row_lbl(_("参与权限"), "hb-share-row-title"));
    d->mode_dd = gtk_drop_down_new_from_strings(modes);
    gtk_widget_set_hexpand(d->mode_dd, TRUE);
    gtk_widget_set_halign(d->mode_dd, GTK_ALIGN_END);
    g_signal_connect_object(d->mode_dd, "notify::selected",
                     G_CALLBACK(on_mode), d, 0);
    gtk_box_append(GTK_BOX(mrow), d->mode_dd);
    gtk_box_append(GTK_BOX(root), mrow);

    d->progress = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    d->spinner = gtk_spinner_new();
    d->progress_label = gtk_label_new("");
    gtk_box_append(GTK_BOX(d->progress), d->spinner);
    gtk_box_append(GTK_BOX(d->progress), d->progress_label);
    gtk_widget_set_visible(d->progress, FALSE);
    gtk_box_append(GTK_BOX(root), d->progress);
    d->error = row_lbl("", "error");
    gtk_label_set_wrap(GTK_LABEL(d->error), TRUE);
    gtk_widget_set_visible(d->error, FALSE);
    gtk_box_append(GTK_BOX(root), d->error);

    /* 共享信息区 */
    d->body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    gtk_widget_set_visible(d->body, FALSE);

    lrow = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_box_append(GTK_BOX(lrow),
        row_lbl(_("共享链接"), "hb-share-row-title"));
    d->link_row = gtk_label_new("");
    gtk_label_set_selectable(GTK_LABEL(d->link_row), TRUE);
    gtk_label_set_ellipsize(GTK_LABEL(d->link_row),
                            PANGO_ELLIPSIZE_MIDDLE);
    gtk_widget_set_hexpand(d->link_row, TRUE);
    gtk_widget_add_css_class(d->link_row, "hb-share-code");
    gtk_box_append(GTK_BOX(lrow), d->link_row);
    {
        GtkWidget *cp = gtk_button_new();
        gtk_widget_add_css_class(cp, "tbtn");
        gtk_button_set_child(GTK_BUTTON(cp), hb_icon_new("copy", 13));
        gtk_widget_set_tooltip_text(cp, _("复制"));
        g_signal_connect_object(cp, "clicked", G_CALLBACK(on_copy), d, 0);
        gtk_box_append(GTK_BOX(lrow), cp);
    }
    gtk_box_append(GTK_BOX(d->body), lrow);

    crow = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_box_append(GTK_BOX(crow),
        row_lbl(_("配对码"), "hb-share-row-title"));
    d->code_lbl = gtk_label_new("");
    gtk_widget_add_css_class(d->code_lbl, "hb-share-code");
    gtk_box_append(GTK_BOX(crow), d->code_lbl);
    gtk_box_append(GTK_BOX(crow),
        row_lbl(_("30 分钟内有效"), "hb-term-muted"));
    {
        GtkWidget *rg = gtk_button_new_with_label(_("重新生成"));
        gtk_widget_add_css_class(rg, "tbtn");
        gtk_widget_set_hexpand(rg, TRUE);
        gtk_widget_set_halign(rg, GTK_ALIGN_END);
        g_signal_connect_object(rg, "clicked", G_CALLBACK(on_regen), d, 0);
        gtk_box_append(GTK_BOX(crow), rg);
    }
    gtk_box_append(GTK_BOX(d->body), crow);

    d->participants_title = row_lbl("", "hb-share-row-title");
    gtk_box_append(GTK_BOX(d->body), d->participants_title);
    d->empty_lbl = row_lbl(_("还没有人加入"), "hb-term-muted");
    gtk_box_append(GTK_BOX(d->body), d->empty_lbl);
    d->plist = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_box_append(GTK_BOX(d->body), d->plist);

    hint = row_lbl(_("共享期间对方可以看到终端内容；"
                   "可随时停止。端到端加密。"), "hb-term-muted");
    gtk_label_set_wrap(GTK_LABEL(hint), TRUE);


    d->stop_btn = gtk_button_new_with_label(_("停止共享"));
    gtk_widget_add_css_class(d->stop_btn, "destructive-action");
    gtk_widget_add_css_class(d->stop_btn, "pill");
    stopwrap = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_halign(d->stop_btn, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(stopwrap), d->stop_btn);
    g_signal_connect_object(d->stop_btn, "clicked",
                     G_CALLBACK(on_stop), d, 0);
    gtk_box_append(GTK_BOX(d->body), stopwrap);

    gtk_box_append(GTK_BOX(root), d->body);
    gtk_box_append(GTK_BOX(root), hint);
    adw_toolbar_view_set_content(ADW_TOOLBAR_VIEW(tb), root);
    adw_dialog_set_content_width(ADW_DIALOG(d), 460);
    adw_dialog_set_follows_content_size(ADW_DIALOG(d), TRUE);
    adw_dialog_set_child(ADW_DIALOG(d), tb);

    d->sig_changed = g_signal_connect_object(
        hb_share_service_default(), "share-changed",
        G_CALLBACK(on_share_changed), d, 0);
    d->sig_event = g_signal_connect_object(
        hb_share_service_default(), "owner-event",
        G_CALLBACK(on_owner_event), d, 0);
}

static void hb_share_dialog_dispose(GObject *o)
{
    HbShareDialog *d = HB_SHARE_DIALOG(o);
    on_closed(d, NULL);
    g_list_free_full(g_object_steal_data(G_OBJECT(d), "parts"),
                     free_prow);
    G_OBJECT_CLASS(hb_share_dialog_parent_class)->dispose(o);
}

static void hb_share_dialog_finalize(GObject *o)
{
    HbShareDialog *d = HB_SHARE_DIALOG(o);
    g_weak_ref_clear(&d->origin);
    g_free(d->title); g_free(d->host); g_free(d->share_id);
    G_OBJECT_CLASS(hb_share_dialog_parent_class)->finalize(o);
}

static void hb_share_dialog_class_init(HbShareDialogClass *k)
{
    G_OBJECT_CLASS(k)->dispose = hb_share_dialog_dispose;
    G_OBJECT_CLASS(k)->finalize = hb_share_dialog_finalize;
}

/* --------------------------- 入口 --------------------------- */

void hb_share_dialog_present(GtkWidget *parent, hb_session *sess,
                             const char *title, const char *host)
{
    HbShareDialog *d = g_object_new(HB_TYPE_SHARE_DIALOG, NULL);
    g_weak_ref_set(&d->origin, parent);
    g_signal_connect_object(parent, "destroy", G_CALLBACK(on_origin_destroy), d, 0);
    d->sess = sess;
    d->title = g_strdup(title);
    d->host = g_strdup(host);
    refresh(d);
    adw_dialog_present(ADW_DIALOG(d), parent);
}
