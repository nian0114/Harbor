#include "hb-sessions-view.h"
#include "hb-window.h"
#include "hb-workspace.h"
#include "hb-dialogs.h"
#include "hb-icons.h"
#include <glib/gi18n.h>

typedef struct {
    char *id;
    GWeakRef page;
    GtkWidget *open, *title, *detail, *icon, *shared, *close;
    gboolean closing;
} SessionCard;

struct _HbSessionsView {
    GtkBox parent;
    GtkWidget *grid, *empty;
    guint refresh_source;
};
G_DEFINE_TYPE(HbSessionsView, hb_sessions_view, GTK_TYPE_BOX)

static void card_free(gpointer data)
{
    SessionCard *card = data;
    g_weak_ref_clear(&card->page);
    g_free(card->id);
    g_free(card);
}

static gboolean matches(HbWindow *win, const char *id, GWeakRef *reference)
{
    GtkWidget *page = g_weak_ref_get(reference);
    gboolean equal = page && hb_window_tab_page(win, id) == page;
    g_clear_object(&page);
    return equal;
}

static void activate_card(GtkButton *button, gpointer data)
{
    SessionCard *card = g_object_get_data(G_OBJECT(data), "session-card");
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(button));
    if (HB_IS_WINDOW(root) && matches(HB_WINDOW(root), card->id, &card->page))
        hb_window_switch_tab(HB_WINDOW(root), card->id);
}

typedef struct {
    GWeakRef window, page, child;
    char *id;
} CloseRequest;

static void close_answer(gboolean accepted, gpointer data)
{
    CloseRequest *request = data;
    HbWindow *win = g_weak_ref_get(&request->window);
    GtkWidget *child = g_weak_ref_get(&request->child);
    if (child) {
        SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
        if (card) card->closing = FALSE;
    }
    if (accepted && win && matches(win, request->id, &request->page))
        hb_window_close_tab(win, request->id);
    g_clear_object(&child); g_clear_object(&win);
    g_weak_ref_clear(&request->window);
    g_weak_ref_clear(&request->page);
    g_weak_ref_clear(&request->child);
    g_free(request->id); g_free(request);
}

static void close_card(GtkButton *button, gpointer data)
{
    GtkWidget *child = data;
    SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(button));
    if (card->closing || !HB_IS_WINDOW(root) ||
        !matches(HB_WINDOW(root), card->id, &card->page)) return;
    /* Query live state: a card's last refresh may predate a reconnect. */
    GPtrArray *entries = hb_window_session_entries(HB_WINDOW(root));
    gboolean ended = FALSE;
    for (guint i = 0; i < entries->len; i++) {
        HbSessionEntry *entry = g_ptr_array_index(entries, i);
        if (!g_strcmp0(entry->id, card->id)) {
            ended = entry->state == HB_SESSION_ENDED;
            break;
        }
    }
    g_ptr_array_unref(entries);
    if (ended) {
        hb_window_close_tab(HB_WINDOW(root), card->id);
        return;
    }
    CloseRequest *request = g_new0(CloseRequest, 1);
    g_weak_ref_init(&request->window, root);
    g_weak_ref_init(&request->page, hb_window_tab_page(HB_WINDOW(root), card->id));
    g_weak_ref_init(&request->child, child);
    request->id = g_strdup(card->id);
    card->closing = TRUE;
    char *markup = g_markup_printf_escaped(
        _("关闭“%s”将结束该标签页中的会话。"),
        gtk_label_get_text(GTK_LABEL(card->title)));
    hb_dialog_confirm(GTK_WIDGET(root), _("关闭会话"), markup, _("关闭"), TRUE,
                      close_answer, request);
    g_free(markup);
}

static GtkWidget *new_card(HbSessionEntry *entry)
{
    GtkWidget *child = gtk_flow_box_child_new();
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    GtkWidget *content = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    GtkWidget *labels = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    GtkWidget *headline = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    SessionCard *card = g_new0(SessionCard, 1);
    card->id = g_strdup(entry->id);
    g_weak_ref_init(&card->page, entry->page);
    g_object_set_data_full(G_OBJECT(child), "session-card", card, card_free);
    gtk_widget_set_name(child, entry->id);
    gtk_widget_set_focusable(child, FALSE);
    gtk_flow_box_child_set_child(GTK_FLOW_BOX_CHILD(child), box);
    gtk_widget_add_css_class(box, "hb-session-card");
    card->open = gtk_button_new();
    gtk_widget_add_css_class(card->open, "flat");
    gtk_widget_add_css_class(card->open, "hb-session-open");
    gtk_widget_set_hexpand(card->open, TRUE);
    gtk_widget_set_name(card->open, "session-open");
    card->icon = hb_os_avatar_new(entry->icon, 38);
    gtk_box_append(GTK_BOX(content), card->icon);
    card->title = gtk_label_new(NULL);
    card->detail = gtk_label_new(NULL);
    card->shared = gtk_label_new(_("共享中"));
    GtkWidget *label_widgets[] = {card->title, card->detail, card->shared};
    for (guint i = 0; i < G_N_ELEMENTS(label_widgets); i++) {
        gtk_label_set_xalign(GTK_LABEL(label_widgets[i]), 0);
        gtk_label_set_ellipsize(GTK_LABEL(label_widgets[i]), PANGO_ELLIPSIZE_END);
    }
    gtk_widget_set_hexpand(card->title, TRUE);
    gtk_box_append(GTK_BOX(headline), card->title);
    gtk_box_append(GTK_BOX(headline), card->shared);
    gtk_box_append(GTK_BOX(labels), headline);
    gtk_box_append(GTK_BOX(labels), card->detail);
    gtk_widget_set_valign(labels, GTK_ALIGN_CENTER);
    gtk_label_set_max_width_chars(GTK_LABEL(card->title), 28);
    gtk_label_set_max_width_chars(GTK_LABEL(card->detail), 38);
    gtk_widget_add_css_class(card->title, "hb-h-name");
    gtk_widget_add_css_class(card->detail, "hb-h-sub");
    gtk_widget_add_css_class(card->shared, "hb-session-shared");
    gtk_widget_set_hexpand(labels, TRUE);
    gtk_box_append(GTK_BOX(content), labels);
    gtk_button_set_child(GTK_BUTTON(card->open), content);
    gtk_box_append(GTK_BOX(box), card->open);
    card->close = gtk_button_new();
    gtk_widget_set_name(card->close, "session-close");
    gtk_widget_add_css_class(card->close, "hb-icobtn");
    gtk_widget_add_css_class(card->close, "hb-session-close");
    gtk_widget_set_valign(card->close, GTK_ALIGN_CENTER);
    gtk_widget_set_tooltip_text(card->close, _("关闭会话"));
    gtk_button_set_child(GTK_BUTTON(card->close), hb_icon_new("x", 14));
    gtk_box_append(GTK_BOX(box), card->close);
    g_signal_connect_object(card->open, "clicked", G_CALLBACK(activate_card), child, 0);
    g_signal_connect_object(card->close, "clicked", G_CALLBACK(close_card), child, 0);
    return child;
}

static gboolean reload(gpointer data)
{
    HbSessionsView *view = data;
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(view));
    if (!HB_IS_WINDOW(root)) return G_SOURCE_CONTINUE;
    GPtrArray *entries = hb_window_session_entries(HB_WINDOW(root));
    GHashTable *seen = g_hash_table_new(g_direct_hash, g_direct_equal);
    for (guint i = 0; i < entries->len; i++) {
        HbSessionEntry *entry = g_ptr_array_index(entries, i);
        GtkWidget *child = gtk_widget_get_first_child(view->grid);
        for (; child; child = gtk_widget_get_next_sibling(child)) {
            SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
            if (!g_strcmp0(card->id, entry->id) &&
                matches(HB_WINDOW(root), card->id, &card->page)) break;
        }
        if (!child) {
            child = new_card(entry);
            gtk_flow_box_insert(GTK_FLOW_BOX(view->grid), child, i);
        }
        g_hash_table_add(seen, child);
        SessionCard *card = g_object_get_data(G_OBJECT(child), "session-card");
        gtk_label_set_text(GTK_LABEL(card->title), entry->title);
        gtk_label_set_text(GTK_LABEL(card->detail), entry->detail);
        gtk_widget_set_tooltip_text(card->open, entry->title);
        gtk_accessible_update_property(GTK_ACCESSIBLE(card->open),
            GTK_ACCESSIBLE_PROPERTY_LABEL, entry->title,
            GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, entry->detail, -1);
        hb_os_avatar_set_key(card->icon, entry->icon);
        gtk_widget_set_visible(card->shared, entry->shared);
    }
    GtkWidget *child = gtk_widget_get_first_child(view->grid);
    while (child) {
        GtkWidget *next = gtk_widget_get_next_sibling(child);
        if (!g_hash_table_contains(seen, child))
            gtk_flow_box_remove(GTK_FLOW_BOX(view->grid), child);
        child = next;
    }
    gtk_widget_set_visible(view->empty, entries->len == 0);
    gtk_widget_set_visible(view->grid, entries->len > 0);
    g_hash_table_unref(seen); g_ptr_array_unref(entries);
    return G_SOURCE_CONTINUE;
}

static void open_local(GtkButton *button, gpointer data)
{
    (void)data;
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(button));
    if (HB_IS_WINDOW(root)) hb_window_open_local(HB_WINDOW(root), NULL);
}
static void open_workspace(GtkButton *button, gpointer data)
{
    (void)data;
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(button));
    if (HB_IS_WINDOW(root)) hb_workspace_pick_targets(GTK_WIDGET(root), hb_store_default());
}
static void stop_refresh(HbSessionsView *view)
{
    if (view->refresh_source) g_source_remove(view->refresh_source);
    view->refresh_source = 0;
}
static void view_map(GtkWidget *widget)
{
    GTK_WIDGET_CLASS(hb_sessions_view_parent_class)->map(widget);
    HbSessionsView *view = HB_SESSIONS_VIEW(widget);
    reload(view);
    if (!view->refresh_source) view->refresh_source = g_timeout_add(250, reload, view);
}
static void view_unmap(GtkWidget *widget)
{
    stop_refresh(HB_SESSIONS_VIEW(widget));
    GTK_WIDGET_CLASS(hb_sessions_view_parent_class)->unmap(widget);
}
static void view_dispose(GObject *object)
{
    stop_refresh(HB_SESSIONS_VIEW(object));
    G_OBJECT_CLASS(hb_sessions_view_parent_class)->dispose(object);
}
static void hb_sessions_view_class_init(HbSessionsViewClass *klass)
{
    G_OBJECT_CLASS(klass)->dispose = view_dispose;
    GTK_WIDGET_CLASS(klass)->map = view_map;
    GTK_WIDGET_CLASS(klass)->unmap = view_unmap;
}
static void hb_sessions_view_init(HbSessionsView *view)
{
    gtk_orientable_set_orientation(GTK_ORIENTABLE(view), GTK_ORIENTATION_VERTICAL);
    gtk_widget_set_name(GTK_WIDGET(view), "sessions-page");
    GtkWidget *toolbar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(toolbar, "hb-toolbar");
    GtkWidget *local = gtk_button_new_with_label(_("本地终端"));
    GtkWidget *workspace = gtk_button_new_with_label(_("工作区"));
    gtk_widget_add_css_class(local, "hb-btn");
    gtk_widget_add_css_class(workspace, "hb-btn");
    gtk_widget_set_name(local, "sessions-new-local");
    gtk_widget_set_name(workspace, "sessions-new-workspace");
    g_signal_connect(local, "clicked", G_CALLBACK(open_local), NULL);
    g_signal_connect(workspace, "clicked", G_CALLBACK(open_workspace), NULL);
    gtk_box_append(GTK_BOX(toolbar), local);
    gtk_box_append(GTK_BOX(toolbar), workspace);
    gtk_box_append(GTK_BOX(view), toolbar);
    GtkWidget *scroll = gtk_scrolled_window_new();
    gtk_scrolled_window_set_overlay_scrolling(GTK_SCROLLED_WINDOW(scroll), TRUE);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_widget_set_vexpand(scroll, TRUE);
    GtkWidget *body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_widget_set_margin_start(body, 18); gtk_widget_set_margin_end(body, 18);
    gtk_widget_set_margin_top(body, 18); gtk_widget_set_margin_bottom(body, 20);
    GtkWidget *title = gtk_label_new(_("会话"));
    gtk_label_set_xalign(GTK_LABEL(title), 0);
    gtk_widget_add_css_class(title, "hb-section-title");
    gtk_box_append(GTK_BOX(body), title);
    view->empty = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
    gtk_widget_set_name(view->empty, "sessions-empty");
    gtk_widget_add_css_class(view->empty, "hb-empty");
    gtk_widget_set_margin_top(view->empty, 40);
    gtk_widget_set_margin_bottom(view->empty, 40);
    gtk_box_append(GTK_BOX(view->empty), hb_icon_new("terminal", 32));
    GtkWidget *empty_title = gtk_label_new(_("暂无会话"));
    gtk_label_set_wrap(GTK_LABEL(empty_title), TRUE);
    gtk_label_set_justify(GTK_LABEL(empty_title), GTK_JUSTIFY_CENTER);
    gtk_widget_add_css_class(empty_title, "hb-e-title");
    gtk_box_append(GTK_BOX(view->empty), empty_title);
    GtkWidget *hint = gtk_label_new(_("从主机页建立连接，或新建本地终端 / 工作区分屏。"));
    gtk_label_set_wrap(GTK_LABEL(hint), TRUE);
    gtk_label_set_justify(GTK_LABEL(hint), GTK_JUSTIFY_CENTER);
    gtk_widget_add_css_class(hint, "hb-e-sub");
    gtk_box_append(GTK_BOX(view->empty), hint);
    gtk_box_append(GTK_BOX(body), view->empty);
    view->grid = gtk_flow_box_new();
    gtk_widget_set_name(view->grid, "sessions-grid");
    gtk_flow_box_set_selection_mode(GTK_FLOW_BOX(view->grid), GTK_SELECTION_NONE);
    gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(view->grid), 1);
    gtk_flow_box_set_max_children_per_line(GTK_FLOW_BOX(view->grid), 6);
    gtk_flow_box_set_homogeneous(GTK_FLOW_BOX(view->grid), TRUE);
    gtk_flow_box_set_column_spacing(GTK_FLOW_BOX(view->grid), 12);
    gtk_flow_box_set_row_spacing(GTK_FLOW_BOX(view->grid), 12);
    gtk_widget_set_valign(view->grid, GTK_ALIGN_START);
    gtk_box_append(GTK_BOX(body), view->grid);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll), body);
    gtk_box_append(GTK_BOX(view), scroll);
}
GtkWidget *hb_sessions_view_new(void)
{
    return g_object_new(HB_TYPE_SESSIONS_VIEW, NULL);
}
