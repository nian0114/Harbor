/* FR-12 共享会话 vault 区（prototype sharedView）：本机共享卡片 +
 * 同账号发现的共享 + 配对码 guest 加入。 */

#include "hb-share-view.h"
#include "hb-share.h"
#include "hb-share-page.h"
#include "hb-share-join.h"
#include "hb-sync.h"
#include "hb-window.h"
#include "hb-vault-page.h"
#include "hb-icons.h"

#include <sodium.h>
#include <string.h>
#include <glib/gi18n.h>

struct _HbShareView {
    GtkBox       parent;
    GtkWidget   *local_box;    /* 本机正在共享的会话 */
    GtkWidget   *remote_box;   /* 来自其它设备的共享 */
    GtkWidget   *remote_empty;
    GtkWidget   *list_status, *list_spinner, *list_message, *list_retry;
    GtkWidget   *join_status, *join_spinner, *join_cancel_button;
    GtkWidget   *refresh_button;
    GtkWidget   *signedout;
    GtkWidget   *content;
    gulong       sig_shares, sig_changed, sig_account;
    gboolean     disposed, account_signed_in;
    guint        account_generation;
    guint64      list_serial, join_serial;
    GCancellable *join_cancel;
};

#define HB_TYPE_SHAREVIEW (hb_share_view_get_type())
G_DECLARE_FINAL_TYPE(HbShareView, hb_share_view, HB, SHAREVIEW,
                     GtkBox)
G_DEFINE_TYPE(HbShareView, hb_share_view, GTK_TYPE_BOX)

static void refresh(HbShareView *v);
static void list_remote(HbShareView *v);

/* --------------------------- 卡片 --------------------------- */

typedef struct {
    GWeakRef view, root;
    guint64 serial;
    guint account_generation;
} ViewRequest;

static ViewRequest *view_request_new(HbShareView *v, guint64 serial)
{
    ViewRequest *request = g_new0(ViewRequest, 1);
    g_weak_ref_init(&request->view, v);
    g_weak_ref_init(&request->root, gtk_widget_get_root(GTK_WIDGET(v)));
    request->serial = serial;
    request->account_generation = hb_sync_service_generation(hb_sync_service_default());
    return request;
}

static void view_request_free(ViewRequest *request)
{
    g_weak_ref_clear(&request->view);
    g_weak_ref_clear(&request->root);
    g_free(request);
}

static gboolean request_current(HbShareView *v, ViewRequest *request)
{
    return v && !v->disposed &&
        request->account_generation == hb_sync_service_generation(hb_sync_service_default()) &&
        hb_sync_service_state(hb_sync_service_default()) != HB_SYNC_SIGNED_OUT;
}

static void show_list_status(HbShareView *v, const char *message, gboolean loading)
{
    if (v->disposed) return;
    gtk_label_set_text(GTK_LABEL(v->list_message), message ? message : "");
    gtk_widget_set_visible(v->list_status, message != NULL);
    gtk_spinner_set_spinning(GTK_SPINNER(v->list_spinner), loading);
    gtk_widget_set_visible(v->list_spinner, loading);
    gtk_widget_set_visible(v->list_retry, message && !loading);
    if (message && !loading) gtk_widget_add_css_class(v->list_message, "error");
    else gtk_widget_remove_css_class(v->list_message, "error");
}

static void show_join_pending(HbShareView *v, gboolean pending)
{
    if (v->disposed) return;
    gtk_widget_set_sensitive(v->remote_box, !pending);
    gtk_widget_set_visible(v->join_status, pending);
    gtk_spinner_set_spinning(GTK_SPINNER(v->join_spinner), pending);
}

static void cancel_join(HbShareView *v)
{
    v->join_serial++;
    GCancellable *cancel = g_steal_pointer(&v->join_cancel);
    show_join_pending(v, FALSE);
    if (cancel) {
        g_cancellable_cancel(cancel);
        g_object_unref(cancel);
    }
}

static void join_cb(HbShareService *s, gpointer ctx, const char *err,
                    gpointer ud)
{
    ViewRequest *request = ud;
    g_autoptr(HbShareView) v = g_weak_ref_get(&request->view);
    g_autoptr(GObject) root = g_weak_ref_get(&request->root);
    gboolean current = request_current(v, request) &&
        request->serial == v->join_serial && root && HB_IS_WINDOW(root) &&
        gtk_widget_get_mapped(GTK_WIDGET(v)) &&
        (gpointer)gtk_widget_get_root(GTK_WIDGET(v)) == root;
    if (v && !v->disposed && request->serial == v->join_serial) {
        g_clear_object(&v->join_cancel);
        show_join_pending(v, FALSE);
    }
    if (current) {
        /* Clear pending state before handing off: switching tabs unmaps us. */
        if (!err && ctx)
            hb_share_open_viewer(GTK_WIDGET(root), ctx, hb_share_peer_ctx_title(ctx));
        else if (err)
            hb_window_toast(HB_WINDOW(root), err);
    }
    if (ctx && (!current || err)) hb_share_service_release_peer(s, ctx);
    view_request_free(request);
}

static void on_remote_card(GtkButton *b, gpointer ud)
{
    HbShareView *v = ud;
    if (v->disposed || v->join_cancel || !gtk_widget_get_mapped(GTK_WIDGET(v)) ||
        !gtk_widget_is_ancestor(GTK_WIDGET(b), v->remote_box) ||
        !HB_IS_WINDOW(gtk_widget_get_root(GTK_WIDGET(v))) ||
        hb_sync_service_state(hb_sync_service_default()) == HB_SYNC_SIGNED_OUT)
        return;
    const char *sid = g_object_get_data(G_OBJECT(b), "sid");
    const char *meta = g_object_get_data(G_OBJECT(b), "meta");
    v->join_cancel = g_cancellable_new();
    ViewRequest *request = view_request_new(v, ++v->join_serial);
    show_join_pending(v, TRUE);
    hb_share_service_join_member(hb_share_service_default(),
                                 sid, meta, v->join_cancel, join_cb, request);
}

static void on_local_card(GtkButton *b, gpointer ud)
{
    HbShareView *v = ud;
    GtkRoot *r;
    const char *tab = g_object_get_data(G_OBJECT(b), "tab");
    (void)v;
    r = gtk_widget_get_root(GTK_WIDGET(b));
    if (tab && HB_IS_WINDOW(r))
        hb_window_switch_tab(HB_WINDOW(r), tab);
}

static GtkWidget *card(const char *title, const char *sub,
                       const char *pill, GCallback cb, gpointer ud)
{
    GtkWidget *b = gtk_button_new();
    GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    GtkWidget *txt = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    GtkWidget *t = gtk_label_new(title);
    GtkWidget *s;
    gtk_widget_add_css_class(b, "hb-share-card");
    gtk_label_set_xalign(GTK_LABEL(t), 0);
    gtk_widget_add_css_class(t, "hb-share-card-title");
    gtk_box_append(GTK_BOX(txt), t);
    s = gtk_label_new(sub);
    gtk_label_set_xalign(GTK_LABEL(s), 0);
    gtk_widget_add_css_class(s, "hb-share-card-sub");
    gtk_box_append(GTK_BOX(txt), s);
    gtk_widget_set_hexpand(txt, TRUE);
    gtk_box_append(GTK_BOX(row), txt);
    if (pill) {
        GtkWidget *pl = gtk_label_new(pill);
        gtk_widget_add_css_class(pl, "hb-share-pill");
        gtk_widget_set_valign(pl, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(row), pl);
    }
    gtk_button_set_child(GTK_BUTTON(b), row);
    g_signal_connect_object(b, "clicked", cb, ud, 0);
    return b;
}

/* --------------------------- 填充 --------------------------- */

static void fill_local(HbShareView *v)
{
    GtkWidget *ch;
    GList *l, *it;
    while ((ch = gtk_widget_get_first_child(v->local_box)))
        gtk_box_remove(GTK_BOX(v->local_box), ch);
    l = hb_share_service_own_shares(hb_share_service_default());
    for (it = l; it; it = it->next) {
        HbShareOwnInfo *i = it->data;
        GtkWidget *c;
        char *sub = g_strdup_printf("%s · %s",
            i->host ? i->host : "localhost",
            i->mode == HB_SHARE_COLLAB ? _("可协作输入") : _("仅观看"));
        const char *status = hb_share_service_starting(hb_share_service_default(), i->share_id)
            ? _("正在开启共享…") : _("共享中");
        c = card(i->title ? i->title : _("共享"), sub, status,
                 G_CALLBACK(on_local_card), v);
        g_free(sub);
        if (i->tab_id)
            g_object_set_data_full(G_OBJECT(c), "tab",
                                   g_strdup(i->tab_id), g_free);
        gtk_box_append(GTK_BOX(v->local_box), c);
    }
    if (!l) {
        GtkWidget *hint = gtk_label_new(
            _("悬停活动终端标签页或工作区分屏标题栏，点击「共享」即可开启多端同屏（FR-12）；也可用键盘聚焦共享按钮。同账号其它设备会自动发现。"));
        gtk_widget_add_css_class(hint, "hb-term-muted");
        gtk_widget_add_css_class(hint, "hb-share-empty");
        gtk_label_set_xalign(GTK_LABEL(hint), 0);
        gtk_label_set_wrap(GTK_LABEL(hint), TRUE);
        gtk_box_append(GTK_BOX(v->local_box), hint);
    }
    g_list_free_full(l, hb_share_own_info_free);
}

static void fill_remote(HbShareView *v, GList *items)
{
    GtkWidget *ch;
    GList *it;
    guint n = 0;
    const char *dev = hb_sync_service_device_id(
        hb_sync_service_default());
    uint8_t vk[32];
    gboolean have_vk = hb_sync_service_vk_copy(
        hb_sync_service_default(), vk);
    while ((ch = gtk_widget_get_first_child(v->remote_box)))
        gtk_box_remove(GTK_BOX(v->remote_box), ch);
    for (it = items; it; it = it->next) {
        HbShareItem *i = it->data;
        GtkWidget *c;
        char *sub, *when;
        hb_share_peer *peek = NULL;
        const char *title = NULL, *host = NULL;
        int mode = HB_SHARE_VIEW;
        if (i->owner_device && dev && !strcmp(i->owner_device, dev))
            continue;               /* 本机的在上方 */
        /* 用引擎解密 meta（title/host/mode/started） */
        if (have_vk && i->meta_b64) {
            peek = hb_share_peer_new_member(
                i->share_id, vk, i->meta_b64, "", "", NULL);
            if (peek) {
                title = hb_share_peer_title(peek);
                host = hb_share_peer_host(peek);
                mode = hb_share_peer_meta_mode(peek);
            }
        }
        when = i->created
            ? g_strdup_printf(ngettext("%ld 分钟前", "%ld 分钟前",
                                  (g_get_real_time() / 1000 - i->created) / 60000),
                              (long)((g_get_real_time() / 1000 -
                                      i->created) / 60000))
            : g_strdup("");
        sub = g_strdup_printf("%s@%s · %s · %s",
                              i->owner_device,
                              (host && *host) ? host : "?",
                              mode == HB_SHARE_COLLAB
                                  ? _("可协作输入") : _("仅观看"),
                              when);
        g_free(when);
        c = card((title && *title) ? title : _("共享会话"), sub, _("加入"),
                 G_CALLBACK(on_remote_card), v);
        g_free(sub);
        g_object_set_data_full(G_OBJECT(c), "sid",
                               g_strdup(i->share_id), g_free);
        g_object_set_data_full(G_OBJECT(c), "meta",
                               g_strdup(i->meta_b64), g_free);
        gtk_box_append(GTK_BOX(v->remote_box), c);
        if (peek) hb_share_peer_free(peek);
        n++;
    }
    sodium_memzero(vk, sizeof vk);
    gtk_widget_set_visible(v->remote_empty, n == 0);
}

static void list_cb(HbShareService *s, GList *items, const char *err,
                    gpointer ud)
{
    ViewRequest *request = ud;
    g_autoptr(HbShareView) v = g_weak_ref_get(&request->view);
    (void)s;
    if (request_current(v, request) && request->serial == v->list_serial) {
        show_list_status(v, err, FALSE);
        if (!err) fill_remote(v, items);
    }
    view_request_free(request);
}

static void list_remote(HbShareView *v)
{
    if (v->disposed || !gtk_widget_get_mapped(GTK_WIDGET(v)) ||
        hb_sync_service_state(hb_sync_service_default()) == HB_SYNC_SIGNED_OUT)
        return;
    show_list_status(v, _("正在获取共享列表…"), TRUE);
    gtk_widget_set_visible(v->remote_empty, FALSE);
    ViewRequest *request = view_request_new(v, ++v->list_serial);
    hb_share_service_list(hb_share_service_default(), list_cb, request);
}

static void refresh(HbShareView *v)
{
    if (v->disposed) return;
    gboolean in = hb_sync_service_state(hb_sync_service_default()) != HB_SYNC_SIGNED_OUT;
    guint generation = hb_sync_service_generation(hb_sync_service_default());
    if (generation != v->account_generation || in != v->account_signed_in) {
        v->account_generation = generation;
        v->account_signed_in = in;
        v->list_serial++;
        cancel_join(v);
        show_list_status(v, NULL, FALSE);
        fill_remote(v, NULL);
    }
    gtk_widget_set_visible(v->signedout, !in);
    gtk_widget_set_visible(v->content, in);
    gtk_widget_set_sensitive(v->refresh_button, in);
    fill_local(v);
    if (in) list_remote(v);
}

/* --------------------------- signals --------------------------- */

static void on_shares(HbSyncService *s, HbShareView *v)
{ (void)s; list_remote(v); }

static void on_changed(HbShareService *s, const char *sid,
                       HbShareView *v)
{ (void)s; (void)sid; if (!v->disposed) fill_local(v); }

static void on_map(GtkWidget *w, gpointer ud)
{ (void)ud; refresh(HB_SHAREVIEW(w)); }

static void on_unmap(GtkWidget *w, gpointer ud)
{
    (void)ud;
    HbShareView *v = HB_SHAREVIEW(w);
    v->list_serial++;
    cancel_join(v);
    show_list_status(v, NULL, FALSE);
}

static void on_account_changed(HbSyncService *s, HbShareView *v)
{
    gboolean in = hb_sync_service_state(s) != HB_SYNC_SIGNED_OUT;
    if (hb_sync_service_generation(s) != v->account_generation || in != v->account_signed_in)
        refresh(v);
}

static void on_vault_account(GtkButton *b, HbShareView *v)
{
    GtkRoot *r;
    GtkWidget *vp;
    (void)b;
    r = gtk_widget_get_root(GTK_WIDGET(v));
    if (HB_IS_WINDOW(r) &&
        (vp = hb_window_vault_page(HB_WINDOW(r))))
        hb_vault_page_set_section(HB_VAULT_PAGE(vp), "account");
}

/* --------------------------- join 对话框 --------------------------- */

static void on_join_btn(GtkButton *b, HbShareView *v)
{
    (void)b;
    hb_share_join_present(GTK_WIDGET(v));
}

static void on_refresh_list(GtkButton *button, HbShareView *v)
{ (void)button; list_remote(v); }

static void on_cancel_join(GtkButton *button, HbShareView *v)
{ (void)button; cancel_join(v); }

/* --------------------------- 构造 --------------------------- */

static GtkWidget *sec_title(const char *t)
{
    GtkWidget *l = gtk_label_new(t);
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_widget_add_css_class(l, "hb-share-sec");
    return l;
}

static void hb_share_view_init(HbShareView *v)
{
    GtkWidget *scroll, *tb, *join_btn;

    gtk_orientable_set_orientation(GTK_ORIENTABLE(v),
                                   GTK_ORIENTATION_VERTICAL);
    gtk_widget_add_css_class(GTK_WIDGET(v), "hb-content");

    /* 顶部工具行 */
    tb = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    join_btn = gtk_button_new_with_label(_("通过配对码加入"));
    gtk_widget_add_css_class(join_btn, "suggested-action");
    g_signal_connect_object(join_btn, "clicked", G_CALLBACK(on_join_btn), v, 0);
    gtk_box_append(GTK_BOX(tb), join_btn);
    GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(spacer, TRUE);
    gtk_box_append(GTK_BOX(tb), spacer);
    v->refresh_button = gtk_button_new_with_label(_("刷新"));
    g_signal_connect_object(v->refresh_button, "clicked", G_CALLBACK(on_refresh_list), v, 0);
    gtk_box_append(GTK_BOX(tb), v->refresh_button);
    gtk_box_append(GTK_BOX(v), tb);

    scroll = gtk_scrolled_window_new();
    gtk_widget_set_vexpand(scroll, TRUE);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll),
        GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);

    v->content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 14);
    gtk_widget_set_margin_top(v->content, 6);

    gtk_box_append(GTK_BOX(v->content),
                   sec_title(_("本机正在共享的会话")));
    v->local_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    gtk_box_append(GTK_BOX(v->content), v->local_box);

    gtk_box_append(GTK_BOX(v->content),
        sec_title(_("来自其它设备的共享（同账号自动发现）")));
    v->list_status = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    v->list_spinner = gtk_spinner_new();
    v->list_message = gtk_label_new(NULL);
    gtk_label_set_wrap(GTK_LABEL(v->list_message), TRUE);
    gtk_label_set_xalign(GTK_LABEL(v->list_message), 0);
    gtk_widget_set_hexpand(v->list_message, TRUE);
    v->list_retry = gtk_button_new_with_label(_("重试"));
    gtk_widget_set_valign(v->list_retry, GTK_ALIGN_CENTER);
    g_signal_connect_object(v->list_retry, "clicked", G_CALLBACK(on_refresh_list), v, 0);
    gtk_box_append(GTK_BOX(v->list_status), v->list_spinner);
    gtk_box_append(GTK_BOX(v->list_status), v->list_message);
    gtk_box_append(GTK_BOX(v->list_status), v->list_retry);
    gtk_widget_set_visible(v->list_status, FALSE);
    gtk_box_append(GTK_BOX(v->content), v->list_status);

    v->join_status = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    v->join_spinner = gtk_spinner_new();
    GtkWidget *joining = gtk_label_new(_("正在连接共享会话…"));
    gtk_label_set_wrap(GTK_LABEL(joining), TRUE);
    gtk_label_set_xalign(GTK_LABEL(joining), 0);
    gtk_widget_set_hexpand(joining, TRUE);
    v->join_cancel_button = gtk_button_new_with_label(_("取消"));
    g_signal_connect_object(v->join_cancel_button, "clicked", G_CALLBACK(on_cancel_join), v, 0);
    gtk_box_append(GTK_BOX(v->join_status), v->join_spinner);
    gtk_box_append(GTK_BOX(v->join_status), joining);
    gtk_box_append(GTK_BOX(v->join_status), v->join_cancel_button);
    gtk_widget_set_visible(v->join_status, FALSE);
    gtk_box_append(GTK_BOX(v->content), v->join_status);
    v->remote_empty = gtk_label_new(_("暂无可用共享"));
    gtk_widget_add_css_class(v->remote_empty, "hb-term-muted");
    gtk_label_set_xalign(GTK_LABEL(v->remote_empty), 0);
    gtk_box_append(GTK_BOX(v->content), v->remote_empty);
    v->remote_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    gtk_box_append(GTK_BOX(v->content), v->remote_box);

    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll),
                                  v->content);
    gtk_box_append(GTK_BOX(v), scroll);

    /* 未登录 */
    v->signedout = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
    gtk_widget_set_valign(v->signedout, GTK_ALIGN_CENTER);
    gtk_widget_set_visible(v->signedout, FALSE);
    {
        GtkWidget *l = gtk_label_new(
            _("登录 Harbor 账号后可共享会话或加入共享"));
        GtkWidget *b = gtk_button_new_with_label(_("前往账号登录"));
        gtk_widget_set_halign(b, GTK_ALIGN_CENTER);
        g_signal_connect(b, "clicked",
                         G_CALLBACK(on_vault_account), v);
        gtk_box_append(GTK_BOX(v->signedout), l);
        gtk_box_append(GTK_BOX(v->signedout), b);
    }
    gtk_box_append(GTK_BOX(v), v->signedout);

    v->sig_shares = g_signal_connect(hb_sync_service_default(),
        "shares", G_CALLBACK(on_shares), v);
    v->sig_changed = g_signal_connect(hb_share_service_default(),
        "share-changed", G_CALLBACK(on_changed), v);
    v->sig_account = g_signal_connect(hb_sync_service_default(),
        "changed", G_CALLBACK(on_account_changed), v);
    g_signal_connect(v, "map", G_CALLBACK(on_map), NULL);
    g_signal_connect(v, "unmap", G_CALLBACK(on_unmap), NULL);
}

static void hb_share_view_dispose(GObject *o)
{
    HbShareView *v = HB_SHAREVIEW(o);
    if (!v->disposed) {
        v->disposed = TRUE;
        v->list_serial++;
        cancel_join(v);
        if (v->sig_shares) g_signal_handler_disconnect(hb_sync_service_default(), v->sig_shares);
        if (v->sig_account) g_signal_handler_disconnect(hb_sync_service_default(), v->sig_account);
        if (v->sig_changed) g_signal_handler_disconnect(hb_share_service_default(), v->sig_changed);
        v->sig_shares = v->sig_account = v->sig_changed = 0;
    }
    G_OBJECT_CLASS(hb_share_view_parent_class)->dispose(o);
}

static void hb_share_view_class_init(HbShareViewClass *k)
{
    G_OBJECT_CLASS(k)->dispose = hb_share_view_dispose;
}

GtkWidget *hb_share_view_new(void)
{
    return g_object_new(HB_TYPE_SHAREVIEW, NULL);
}
