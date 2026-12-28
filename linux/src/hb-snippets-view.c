/* hb-snippets-view — Snippets 页 + Shell History 子页（FR-08）
 *
 * Snippets：卡片列表（title/scope/正文预览），点击 → 共享发送流；
 * 新建/编辑模态（标题/正文 {{var}}/作用范围/执行开关）；导入/导出 JSON；
 * 删除确认 + 9s 撤销。
 * Shell History：命令列表（mono + 主机/Local + 相对时间），搜索、
 * 主机过滤、行操作（转为 Snippet/复制/删除）、清空、history_enabled 开关。
 * ================================================================== */

#include "hb-switch.h"
#include "hb-snippets-view.h"
#include "hb-dialogs.h"
#include "hb-form-editor.h"
#include "hb-form-row.h"
#include "hb-icons.h"
#include "hb-snippet-send.h"
#include "hb-window.h"
#include "hb-vault-page.h"

#include <string.h>
#include <stdbool.h>
#include <stdio.h>
#include <glib/gi18n.h>
#include <json-glib/json-glib.h>

struct _HbSnippetsView {
    GtkBox parent;

    HbStore   *store;
    GtkWidget *stack;          /* "snips" | "hist" */

    /* snippets page */
    GtkWidget *search;
    GtkWidget *list;

    /* history page */
    GtkWidget *h_search;
    GtkWidget *h_host_sel;     /* GtkDropDown */
    GtkWidget *h_list;
    GPtrArray *h_hosts;        /* 与 dropdown 对齐的过滤值：NULL=全部,""=Local */
    GtkWidget *hist_sw;
    gboolean   hist_loading;
    gboolean   hist_enabled;
    gboolean   hist_hosts_loading;

    gulong   changed_h;
    gboolean dead;         /* dispose 中：dropdown notify 不再重建 */
};

G_DEFINE_TYPE(HbSnippetsView, hb_snippets_view, GTK_TYPE_BOX)

static void fill_snips(HbSnippetsView *v);
static void fill_hist(HbSnippetsView *v);

static GtkWidget *win_of(HbSnippetsView *v)
{
    return gtk_widget_get_ancestor(GTK_WIDGET(v), HB_TYPE_WINDOW);
}

/* ============================ 编辑 / 新建对话框 ============================ */

typedef struct {
    HbSnippetsView *v;
    AdwDialog  *dlg;
    GtkWidget  *title_e;
    GtkWidget  *body_tv;
    GtkWidget  *scope_dd;      /* 0=全局 1=主机 2=分组 */
    GtkWidget  *host_dd;
    GtkWidget  *group_e;
    GtkWidget  *host_row, *group_row;
    GtkWidget  *run_sw;
    GtkWidget  *save_error;
    GPtrArray  *hosts;         /* 借用 host id 数组（与 host_dd 对齐） */
    char       *edit_id;       /* NULL = 新建 */
    gboolean    closed;
    GtkWidget  *save_button;
    gulong      save_h;
    GtkEventController *submit_keys;
    gulong      submit_h;
    gulong      scope_h;       /* scope_dd notify::selected —— 关闭时断开 */
} EditCtx;

static void edit_ctx_free(EditCtx *e)
{
    if (e->v) g_object_remove_weak_pointer(G_OBJECT(e->v), (gpointer *)&e->v);
    if (e->hosts) g_ptr_array_unref(e->hosts);
    g_free(e->edit_id);
    g_free(e);
}

/* The dialog owns the context; closures cannot outlive its disposal. */
static gulong edit_connect(EditCtx *e, gpointer source, const char *signal, GCallback callback)
{
    GClosure *closure = g_cclosure_new(callback, e, NULL);
    g_object_watch_closure(G_OBJECT(e->dlg), closure);
    return g_signal_connect_closure(source, signal, closure, FALSE);
}

static void on_scope_sel(GObject *dd, GParamSpec *ps, gpointer ud)
{
    EditCtx *e = ud;
    guint s;
    (void)dd; (void)ps;
    /* 对话框销毁中 model 可能先被摘掉 —— get_selected 会崩 */
    if (!e || e->closed || !e->v || !gtk_drop_down_get_model(GTK_DROP_DOWN(e->scope_dd)))
        return;
    s = gtk_drop_down_get_selected(GTK_DROP_DOWN(e->scope_dd));
    gtk_widget_set_visible(e->host_row, s == 1);
    gtk_widget_set_visible(e->group_row, s == 2);
    adw_dialog_set_content_height(e->dlg, -1);
}

static char *tv_text(GtkTextView *tv)
{
    GtkTextBuffer *b = gtk_text_view_get_buffer(tv);
    GtkTextIter a, z;
    gtk_text_buffer_get_bounds(b, &a, &z);
    return gtk_text_buffer_get_text(b, &a, &z, FALSE);
}

static void edit_save(GtkButton *b, gpointer ud)
{
    EditCtx *e = ud;
    HbSnippetsView *v = e->v;
    hb_obj *o = NULL;
    const char *title;
    char *body, *scope = NULL;
    guint s;
    (void)b;

    if (e->closed || !v) return;
    title = gtk_editable_get_text(GTK_EDITABLE(e->title_e));
    body = tv_text(GTK_TEXT_VIEW(e->body_tv));
    s = gtk_drop_down_get_selected(GTK_DROP_DOWN(e->scope_dd));
    if (s == 1) {
        guint h = gtk_drop_down_get_selected(GTK_DROP_DOWN(e->host_dd));
        if (e->hosts && h < e->hosts->len)
            scope = g_strdup_printf("host:%s",
                                    (char *)e->hosts->pdata[h]);
    } else if (s == 2) {
        const char *g = gtk_editable_get_text(GTK_EDITABLE(e->group_e));
        scope = g_strdup_printf("group:%s", g ? g : "");
    } else {
        scope = g_strdup("global");
    }

    hb_err err;
    const char *saved_title = title && *title ? title : _("未命名");
    const char *saved_body = *body ? body : "echo hello";
    gboolean run = gtk_switch_get_active(GTK_SWITCH(e->run_sw));
    if (e->edit_id) {
        err = hb_vault_update_snippet(hb_store_vault(v->store), e->edit_id,
                                     saved_title, saved_body, scope, run);
    } else {
        o = hb_obj_new("snippet");
        hb_obj_set_str(o, "title", saved_title);
        hb_obj_set_str(o, "body", saved_body);
        hb_obj_set_str(o, "scope", scope);
        hb_obj_set_bool(o, "run", run);
        err = hb_vault_put(hb_store_vault(v->store), o);
        hb_obj_free(o);
    }
    g_free(body);
    g_free(scope);
    if (err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(e->save_error),
            _("保存代码片段失败，请重试。输入内容已保留。"));
        gtk_widget_set_visible(e->save_error, TRUE);
        return;
    }
    adw_dialog_close(e->dlg);
}

static gboolean edit_submit_key(GtkEventControllerKey *keys, guint keyval,
                                guint keycode, GdkModifierType state, EditCtx *e)
{
    (void)keys; (void)keycode;
    if ((keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter) ||
        (state & gtk_accelerator_get_default_mod_mask()) != GDK_CONTROL_MASK)
        return FALSE;
    edit_save(NULL, e);
    return TRUE;
}

static void edit_closed(AdwDialog *d, gpointer ud)
{
    EditCtx *e = ud;
    (void)d;
    /* closed 可能在 widget 拆卸前触发 —— 先断开 notify::selected，
     * 否则拆卸时 dropdown 再发信号会摸到已释放的 EditCtx。 */
    e->closed = TRUE;
    if (e->scope_h)
        g_signal_handler_disconnect(e->scope_dd, e->scope_h);
    if (e->save_h)
        g_signal_handler_disconnect(e->save_button, e->save_h);
    if (e->submit_h)
        g_signal_handler_disconnect(e->submit_keys, e->submit_h);
    e->scope_h = e->save_h = e->submit_h = 0;
}

/* obj NULL → 新建（pref_body/pref_title 可预填）；非 NULL → 编辑该对象 */
static void open_edit_dialog(HbSnippetsView *v, hb_obj *obj,
                             const char *pref_title, const char *pref_body)
{
    EditCtx *e = g_new0(EditCtx, 1);
    GtkWidget *body, *foot, *f, *cancel, *ok, *row, *l, *sw, *tv_sw;
    GtkStringList *sm;
    hb_obj **hosts;
    size_t nh = 0, i;
    const char *scope;
    guint sidx = 0;
    const char *want_host = "", *want_group = "";

    e->v = v;
    g_object_add_weak_pointer(G_OBJECT(v), (gpointer *)&e->v);
    e->dlg = hb_modal_new(obj ? _("编辑代码片段") : _("新建代码片段"),
                          &body, &foot);
    g_object_set_data_full(G_OBJECT(e->dlg), "snippet-editor", e, (GDestroyNotify)edit_ctx_free);
    adw_dialog_set_follows_content_size(e->dlg, FALSE);
    if (obj)
        e->edit_id = g_strdup(hb_obj_id(obj));

    gtk_widget_add_css_class(body, "hb-snippet-editor");
    gtk_box_set_spacing(GTK_BOX(body), 13);
    GtkWidget *title_field = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
    GtkWidget *scope_field = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
    gtk_box_append(GTK_BOX(body), hb_form_row_new(title_field, scope_field, 1.6));
    /* 标题 */
    l = gtk_label_new(_("标题"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_box_append(GTK_BOX(title_field), l);
    e->title_e = gtk_entry_new();
    gtk_accessible_update_property(GTK_ACCESSIBLE(e->title_e),
        GTK_ACCESSIBLE_PROPERTY_LABEL, _("标题"), -1);
    gtk_entry_set_placeholder_text(GTK_ENTRY(e->title_e), _("重启服务"));
    gtk_editable_set_text(GTK_EDITABLE(e->title_e),
        obj ? (hb_obj_get_str(obj, "title") ?: "") :
              (pref_title ? pref_title : ""));
    gtk_box_append(GTK_BOX(title_field), e->title_e);

    /* 解析现有 scope */
    scope = obj ? hb_obj_get_str(obj, "scope") : NULL;
    if (scope && !strncmp(scope, "host:", 5)) {
        sidx = 1;
        want_host = scope + 5;
    } else if (scope && !strncmp(scope, "group:", 6)) {
        sidx = 2;
        want_group = scope + 6;
    }

    /* 作用范围 */
    l = gtk_label_new(_("作用范围"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_box_append(GTK_BOX(scope_field), l);
    sm = gtk_string_list_new(NULL);
    gtk_string_list_append(sm, _("全局"));
    gtk_string_list_append(sm, _("指定主机"));
    gtk_string_list_append(sm, _("分组"));
    e->scope_dd = gtk_drop_down_new(G_LIST_MODEL(sm), NULL);
    gtk_accessible_update_property(GTK_ACCESSIBLE(e->scope_dd),
        GTK_ACCESSIBLE_PROPERTY_LABEL, _("作用范围"), -1);
    /* sm 不 unref：GTK 拆卸 dropdown 时仍会读 model（host-form 同约定） */
    gtk_drop_down_set_selected(GTK_DROP_DOWN(e->scope_dd), sidx);
    gtk_box_append(GTK_BOX(scope_field), e->scope_dd);

    /* 主机选择 */
    e->host_row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
    l = gtk_label_new(_("主机"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_box_append(GTK_BOX(e->host_row), l);
    sm = gtk_string_list_new(NULL);
    e->hosts = g_ptr_array_new();
    hosts = hb_store_list(v->store, "host", &nh);
    {
        guint sel = 0;
        gboolean found = FALSE;
        for (i = 0; hosts && i < nh; i++) {
            const char *nm = hb_obj_get_str(hosts[i], "name");
            const char *id = hb_obj_id(hosts[i]);
            gtk_string_list_append(sm, nm && *nm ? nm : id);
            g_ptr_array_add(e->hosts, (gpointer)id);   /* 借用：objs 活到函数外？不——见下 */
            if (*want_host && !strcmp(id, want_host)) {
                sel = (guint)e->hosts->len - 1;
                found = TRUE;
            }
        }
        /* hosts[] 里 id 指针随 hb_obj_list_free 释放 —— 先深拷贝进 e->hosts */
        for (i = 0; i < e->hosts->len; i++)
            e->hosts->pdata[i] = g_strdup(e->hosts->pdata[i]);
        g_ptr_array_set_free_func(e->hosts, g_free);
        /* A host outside this device's sync scope still identifies the snippet.
         * Show its ID rather than silently selecting a different live host. */
        if (*want_host && !found) {
            gtk_string_list_append(sm, want_host);
            g_ptr_array_add(e->hosts, g_strdup(want_host));
            sel = e->hosts->len - 1;
        }
        if (hosts) hb_obj_list_free(hosts, nh);
        e->host_dd = gtk_drop_down_new(G_LIST_MODEL(sm), NULL);
        gtk_drop_down_set_selected(GTK_DROP_DOWN(e->host_dd), sel);
    }
    gtk_accessible_update_property(GTK_ACCESSIBLE(e->host_dd),
        GTK_ACCESSIBLE_PROPERTY_LABEL, _("主机"), -1);
    gtk_box_append(GTK_BOX(e->host_row), e->host_dd);
    gtk_widget_set_visible(e->host_row, sidx == 1);
    gtk_box_append(GTK_BOX(body), e->host_row);

    /* 分组名 */
    e->group_row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
    l = gtk_label_new(_("分组名"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_box_append(GTK_BOX(e->group_row), l);
    e->group_e = gtk_entry_new();
    gtk_accessible_update_property(GTK_ACCESSIBLE(e->group_e),
        GTK_ACCESSIBLE_PROPERTY_LABEL, _("分组名"), -1);
    gtk_editable_set_text(GTK_EDITABLE(e->group_e), want_group);
    gtk_box_append(GTK_BOX(e->group_row), e->group_e);
    gtk_widget_set_visible(e->group_row, sidx == 2);
    gtk_box_append(GTK_BOX(body), e->group_row);

    e->scope_h = edit_connect(e, e->scope_dd, "notify::selected", G_CALLBACK(on_scope_sel));

    /* 正文 */
    l = gtk_label_new(_("命令（支持 {{变量}} 占位）"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    GtkWidget *command_field = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_box_append(GTK_BOX(command_field), l);
    tv_sw = hb_form_editor_new(3, 0, &e->body_tv);
    hb_form_editor_set_placeholder(e->body_tv, "sudo systemctl restart {{service}}");
    gtk_accessible_update_property(GTK_ACCESSIBLE(e->body_tv),
        GTK_ACCESSIBLE_PROPERTY_LABEL, gtk_label_get_text(GTK_LABEL(l)), -1);
    gtk_text_buffer_set_text(gtk_text_view_get_buffer(
        GTK_TEXT_VIEW(e->body_tv)),
        obj ? (hb_obj_get_str(obj, "body") ?: "") :
              (pref_body ? pref_body : ""), -1);
    e->submit_keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(e->submit_keys, GTK_PHASE_CAPTURE);
    e->submit_h = edit_connect(e, e->submit_keys, "key-pressed", G_CALLBACK(edit_submit_key));
    gtk_widget_add_controller(e->body_tv, e->submit_keys);
    gtk_box_append(GTK_BOX(command_field), tv_sw);
    gtk_box_append(GTK_BOX(body), command_field);

    /* 执行开关 */
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    sw = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    l = gtk_label_new(_("执行（追加回车）"));
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(sw), l);
    {
        GtkWidget *sub = gtk_label_new(_("发送后自动回车执行命令"));
        gtk_widget_add_css_class(sub, "hb-dim");
        gtk_label_set_xalign(GTK_LABEL(sub), 0);
        gtk_box_append(GTK_BOX(sw), sub);
    }
    gtk_box_append(GTK_BOX(row), sw);
    e->run_sw = hb_switch_new();
    gtk_switch_set_active(GTK_SWITCH(e->run_sw),
        obj ? hb_obj_get_bool(obj, "run", FALSE) : FALSE);
    gtk_widget_set_valign(e->run_sw, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand(e->run_sw, TRUE);
    gtk_widget_set_halign(e->run_sw, GTK_ALIGN_END);
    gtk_box_append(GTK_BOX(row), e->run_sw);
    gtk_box_append(GTK_BOX(body), row);

    e->save_error = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(e->save_error), 0);
    gtk_label_set_wrap(GTK_LABEL(e->save_error), TRUE);
    gtk_widget_add_css_class(e->save_error, "hb-red");
    gtk_widget_set_visible(e->save_error, FALSE);
    gtk_box_append(GTK_BOX(body), e->save_error);

    /* footer */
    f = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(f, "hb-modal-footer");
    gtk_widget_set_halign(f, GTK_ALIGN_END);
    cancel = gtk_button_new_with_label(_("取消"));
    gtk_widget_add_css_class(cancel, "hb-btn");
    g_signal_connect_object(cancel, "clicked",
                             G_CALLBACK(adw_dialog_close), e->dlg, G_CONNECT_SWAPPED);
    gtk_box_append(GTK_BOX(f), cancel);
    ok = gtk_button_new_with_label(_("保存"));
    gtk_widget_add_css_class(ok, "hb-btn");
    gtk_widget_add_css_class(ok, "primary");
    gtk_widget_set_tooltip_text(ok, "Ctrl+Enter");
    e->save_button = ok;
    e->save_h = edit_connect(e, ok, "clicked", G_CALLBACK(edit_save));
    gtk_box_append(GTK_BOX(f), ok);
    gtk_widget_set_margin_start(f, 20);
    gtk_widget_set_margin_end(f, 20);
    gtk_widget_set_margin_top(f, 4);
    gtk_widget_set_margin_bottom(f, 16);
    gtk_box_append(GTK_BOX(foot), f);

    g_signal_connect(e->dlg, "closed", G_CALLBACK(edit_closed), e);
    adw_dialog_present(e->dlg, GTK_WIDGET(v));
}

/* ============================ 删除 + 撤销 ============================ */

typedef struct {
    GWeakRef view;
    GWeakRef window;
    HbStore *store;
    char *id;
    char *title;
    char *tombstone_revision;
    gint64 deadline;
    gboolean finished;
} DelSnip;

static gboolean snips_current(HbSnippetsView *v);

static gboolean snip_control_current(HbSnippetsView *v, GtkWidget *control)
{
    return snips_current(v) && gtk_widget_is_ancestor(control, v->list);
}

static void snip_undo_free(gpointer ud)
{
    DelSnip *d = ud;
    g_weak_ref_clear(&d->view);
    g_weak_ref_clear(&d->window);
    g_object_unref(d->store);
    g_free(d->id);
    g_free(d->title);
    g_free(d->tombstone_revision);
    g_free(d);
}

static void snip_undo_cb(gpointer ud)
{
    DelSnip *d = ud;
    if (d->finished) return;
    d->finished = TRUE;
    g_autoptr(HbWindow) win = g_weak_ref_get(&d->window);
    if (!win || !gtk_widget_get_mapped(GTK_WIDGET(win))) return;
    hb_obj *current = NULL;
    gboolean valid = FALSE;
    hb_vault *vault = hb_store_vault(d->store);
    if (g_get_monotonic_time() < d->deadline && d->tombstone_revision &&
        hb_vault_get(vault, d->id, &current) == HB_OK && current) {
        g_autofree char *revision = hb_obj_to_json(current);
        valid = hb_obj_tombstone(current) && !g_strcmp0(hb_obj_type(current), "snippet") &&
            revision && !strcmp(revision, d->tombstone_revision);
    }
    hb_obj_free(current);
    if (!valid || hb_vault_undelete(vault, d->id) != HB_OK)
        hb_toast(GTK_WIDGET(win), _("撤销失败，数据未恢复"));
}

static void del_done(gboolean ok, gpointer ud)
{
    DelSnip *d = ud;
    g_autoptr(HbSnippetsView) v = g_weak_ref_get(&d->view);
    g_autoptr(HbWindow) win = g_weak_ref_get(&d->window);
    if (!ok || !v || !win || !snips_current(v) || win_of(v) != GTK_WIDGET(win)) {
        snip_undo_free(d);
        return;
    }
    hb_vault *vault = hb_store_vault(d->store);
    hb_obj *current = NULL;
    gboolean live = hb_vault_get(vault, d->id, &current) == HB_OK && current &&
        !hb_obj_tombstone(current) && !g_strcmp0(hb_obj_type(current), "snippet");
    hb_obj_free(current);
    if (!live || hb_vault_delete(vault, d->id) != HB_OK) {
        hb_toast(GTK_WIDGET(win), _("删除失败，数据未更改"));
        snip_undo_free(d);
        return;
    }
    /* Match macOS VaultDeletion: an undo capability covers this tombstone,
     * never a later restore/re-delete or an object that replaced its identity. */
    current = NULL;
    if (hb_vault_get(vault, d->id, &current) == HB_OK && current &&
        hb_obj_tombstone(current) && !g_strcmp0(hb_obj_type(current), "snippet"))
        d->tombstone_revision = hb_obj_to_json(current);
    hb_obj_free(current);
    d->deadline = g_get_monotonic_time() + 9 * G_USEC_PER_SEC;
    if (!gtk_widget_get_mapped(GTK_WIDGET(win))) {
        snip_undo_free(d);
        return;
    }
    g_autofree char *title = g_markup_escape_text(d->title, -1);
    g_autofree char *message = g_strdup_printf(_("已删除代码片段「%s」"), title);
    /* Undo belongs to the window and remains usable after the page is closed. */
    hb_toast_undo_destroy(GTK_WIDGET(win), message, snip_undo_cb, snip_undo_free, d);
}

static void on_del_snip(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!snip_control_current(v, GTK_WIDGET(b))) return;
    GtkWidget *win = win_of(v);
    if (!win) return;
    const char *id = g_object_get_data(G_OBJECT(b), "sid");
    const char *title = g_object_get_data(G_OBJECT(b), "stitle");
    DelSnip *d = g_new0(DelSnip, 1);
    g_weak_ref_init(&d->view, v);
    g_weak_ref_init(&d->window, win);
    d->store = g_object_ref(v->store);
    d->id = g_strdup(id);
    d->title = g_strdup(title ? title : "");
    g_autofree char *escaped = g_markup_escape_text(d->title, -1);
    g_autofree char *message = g_strdup_printf(_("确定删除 <b>%s</b>？删除后 9 秒内可撤销。"),
                                              escaped);
    hb_dialog_confirm(GTK_WIDGET(v), _("删除代码片段"), message, _("删除"), TRUE, del_done, d);
}

static void on_edit_snip(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!snip_control_current(v, GTK_WIDGET(b))) return;
    const char *id = g_object_get_data(G_OBJECT(b), "sid");
    hb_obj *o = NULL;
    if (hb_vault_get(hb_store_vault(v->store), id, &o) == HB_OK && o &&
        !hb_obj_tombstone(o) && !g_strcmp0(hb_obj_type(o), "snippet"))
        open_edit_dialog(v, o, NULL, NULL);
    hb_obj_free(o);
}

static void on_new_snip(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!snips_current(v) ||
        (b && !gtk_widget_is_ancestor(GTK_WIDGET(b), GTK_WIDGET(v)))) return;
    open_edit_dialog(v, NULL, NULL, NULL);
}

/* ============================ 卡片 ============================ */

typedef struct {
    gboolean pointer_down;
    gboolean pointer_cancelled;
    double press_x, press_y;
    guint keys_down;
    gboolean space_armed;
    gboolean dispatching;
    GWeakRef window;
    gulong active_h;
} SnipActivation;

static SnipActivation *snip_activation(GtkWidget *card)
{ return g_object_get_data(G_OBJECT(card), "snippet-activation"); }

static void snip_activation_cancel(GtkWidget *card)
{
    SnipActivation *a = snip_activation(card);
    a->pointer_down = FALSE;
    a->pointer_cancelled = TRUE;
    a->space_armed = FALSE;
    /* Keep keys_down until key-up so returning to this card while a key is
     * still physically held cannot treat an auto-repeat as a fresh press. */
    gtk_widget_unset_state_flags(card, GTK_STATE_FLAG_ACTIVE);
}

static gboolean snip_activation_ready(GtkWidget *card)
{
    GtkRoot *root = gtk_widget_get_root(card);
    return gtk_widget_get_mapped(card) && gtk_widget_is_sensitive(card) &&
        GTK_IS_WINDOW(root) && gtk_window_is_active(GTK_WINDOW(root));
}

static void snip_activation_dispatch(GtkWidget *card)
{
    g_autoptr(GtkWidget) hold = g_object_ref(card);
    SnipActivation *a = snip_activation(card);
    if (!snip_activation_ready(card) || a->dispatching) return;
    a->dispatching = TRUE;
    g_signal_emit_by_name(card, "clicked");
    a->dispatching = FALSE;
}

static void snip_native_activate(GtkButton *button, gpointer ud)
{
    (void)ud;
    /* Keep the public GtkWidget/accessible activation entry point. The native
     * button's later animated clicked signal is ignored by the send handler. */
    snip_activation_dispatch(GTK_WIDGET(button));
}

static void snip_card_unmap(GtkWidget *card, gpointer ud)
{ (void)ud; snip_activation_cancel(card); }

static void snip_activation_free(gpointer data)
{
    SnipActivation *a = data;
    g_autoptr(GObject) window = g_weak_ref_get(&a->window);
    if (window && a->active_h && g_signal_handler_is_connected(window, a->active_h))
        g_signal_handler_disconnect(window, a->active_h);
    g_weak_ref_clear(&a->window);
    g_free(a);
}

static void snip_window_active(GObject *window, GParamSpec *ps, gpointer ud)
{
    (void)ps;
    if (!gtk_window_is_active(GTK_WINDOW(window))) snip_activation_cancel(ud);
}

static void snip_card_root(GObject *object, GParamSpec *ps, gpointer ud)
{
    (void)ps; (void)ud;
    GtkWidget *card = GTK_WIDGET(object);
    SnipActivation *a = snip_activation(card);
    g_autoptr(GObject) previous = g_weak_ref_get(&a->window);
    if (previous && a->active_h && g_signal_handler_is_connected(previous, a->active_h))
        g_signal_handler_disconnect(previous, a->active_h);
    a->active_h = 0;
    GtkRoot *root = gtk_widget_get_root(card);
    g_weak_ref_set(&a->window, root);
    if (GTK_IS_WINDOW(root))
        a->active_h = g_signal_connect_object(root, "notify::is-active",
                                              G_CALLBACK(snip_window_active), card, 0);
    snip_activation_cancel(card);
}

static void snip_card_focus(GObject *object, GParamSpec *ps, gpointer ud)
{
    (void)ps; (void)ud;
    if (!gtk_widget_has_focus(GTK_WIDGET(object))) snip_activation_cancel(GTK_WIDGET(object));
}

static void snip_pointer_pressed(GtkGestureClick *gesture, int n, double x, double y, gpointer ud)
{
    (void)n;
    GtkWidget *card = ud;
    GtkWidget *target = gtk_widget_pick(card, x, y, GTK_PICK_DEFAULT);
    while (target && target != card && !GTK_IS_BUTTON(target))
        target = gtk_widget_get_parent(target);
    if (target != card || !snip_activation_ready(card)) {
        gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_DENIED);
        return; /* embedded Edit/Delete buttons retain their native gestures */
    }
    gtk_widget_grab_focus(card);
    SnipActivation *a = snip_activation(card);
    a->pointer_down = TRUE;
    a->pointer_cancelled = FALSE;
    a->press_x = x; a->press_y = y;
    gtk_widget_set_state_flags(card, GTK_STATE_FLAG_ACTIVE, FALSE);
    /* Own this sequence; the native GtkButton must not emit a second click. */
    gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
}

static void snip_pointer_motion(GtkEventControllerMotion *motion, double x, double y, gpointer ud)
{
    (void)motion;
    GtkWidget *card = ud;
    SnipActivation *a = snip_activation(card);
    double dx = x - a->press_x, dy = y - a->press_y;
    if (a->pointer_down && dx * dx + dy * dy > 9) {
        a->pointer_cancelled = TRUE;
        gtk_widget_unset_state_flags(card, GTK_STATE_FLAG_ACTIVE);
    }
}

static void snip_pointer_left(GtkEventControllerMotion *motion, gpointer ud)
{
    (void)motion;
    SnipActivation *a = snip_activation(ud);
    if (a->pointer_down) {
        a->pointer_cancelled = TRUE;
        gtk_widget_unset_state_flags(ud, GTK_STATE_FLAG_ACTIVE);
    }
}

static void snip_pointer_stopped(GtkGestureClick *gesture, gpointer ud)
{ (void)gesture; snip_activation_cancel(ud); }

static void snip_pointer_released(GtkGestureClick *gesture, int n, double x, double y, gpointer ud)
{
    (void)gesture; (void)n;
    GtkWidget *card = ud;
    SnipActivation *a = snip_activation(card);
    double dx = x - a->press_x, dy = y - a->press_y;
    gboolean send = a->pointer_down && !a->pointer_cancelled &&
        dx * dx + dy * dy <= 9 && gtk_widget_contains(card, x, y) && snip_activation_ready(card);
    snip_activation_cancel(card);
    if (send) snip_activation_dispatch(card);
}

static guint snip_activation_key(guint keyval)
{
    return keyval == GDK_KEY_Return ? 1 : keyval == GDK_KEY_KP_Enter ? 2 :
        keyval == GDK_KEY_space ? 4 : 0;
}

static gboolean snip_key_pressed(GtkEventControllerKey *keys, guint keyval, guint keycode,
                                 GdkModifierType state, gpointer ud)
{
    (void)keys; (void)keycode;
    GtkWidget *card = ud;
    guint bit = snip_activation_key(keyval);
    if (!bit || !gtk_widget_has_focus(card)) return FALSE;
    SnipActivation *a = snip_activation(card);
    gboolean repeat = (a->keys_down & bit) != 0;
    a->keys_down |= bit;
    if (repeat || (state & gtk_accelerator_get_default_mod_mask()) || !snip_activation_ready(card))
        return TRUE;
    if (bit == 4) {
        a->space_armed = TRUE;
        gtk_widget_set_state_flags(card, GTK_STATE_FLAG_ACTIVE, FALSE);
    } else snip_activation_dispatch(card);
    return TRUE;
}

static void snip_key_released(GtkEventControllerKey *keys, guint keyval, guint keycode,
                              GdkModifierType state, gpointer ud)
{
    (void)keys; (void)keycode;
    GtkWidget *card = ud;
    guint bit = snip_activation_key(keyval);
    SnipActivation *a = snip_activation(card);
    gboolean send = bit == 4 && (a->keys_down & bit) && a->space_armed &&
        !(state & gtk_accelerator_get_default_mod_mask()) &&
        gtk_widget_has_focus(card) && snip_activation_ready(card);
    a->keys_down &= ~bit;
    if (bit == 4) {
        a->space_armed = FALSE;
        gtk_widget_unset_state_flags(card, GTK_STATE_FLAG_ACTIVE);
    }
    if (send) snip_activation_dispatch(card);
}

static void snip_install_activation(GtkWidget *card)
{
    /* GtkButton's capture click gesture would also claim Edit/Delete's input.
     * Replace its pointer handling through public controller APIs; retain the
     * native button role and activate signal for keyboard/accessibility. */
    g_autoptr(GListModel) controllers = gtk_widget_observe_controllers(card);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        g_autoptr(GtkEventController) controller = g_list_model_get_item(controllers, i);
        if (GTK_IS_GESTURE_CLICK(controller))
            gtk_event_controller_set_propagation_phase(controller, GTK_PHASE_NONE);
    }
    SnipActivation *a = g_new0(SnipActivation, 1);
    g_weak_ref_init(&a->window, NULL);
    g_object_set_data_full(G_OBJECT(card), "snippet-activation", a, snip_activation_free);
    g_signal_connect(card, "notify::root", G_CALLBACK(snip_card_root), NULL);
    g_signal_connect(card, "notify::has-focus", G_CALLBACK(snip_card_focus), NULL);
    g_signal_connect(card, "unmap", G_CALLBACK(snip_card_unmap), NULL);
    g_signal_connect(card, "activate", G_CALLBACK(snip_native_activate), NULL);
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_PRIMARY);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click), GTK_PHASE_CAPTURE);
    g_signal_connect_object(click, "pressed", G_CALLBACK(snip_pointer_pressed), card, 0);
    g_signal_connect_object(click, "released", G_CALLBACK(snip_pointer_released), card, 0);
    g_signal_connect_object(click, "stopped", G_CALLBACK(snip_pointer_stopped), card, 0);
    gtk_widget_add_controller(card, GTK_EVENT_CONTROLLER(click));
    GtkEventController *motion = gtk_event_controller_motion_new();
    gtk_event_controller_set_propagation_phase(motion, GTK_PHASE_CAPTURE);
    g_signal_connect_object(motion, "motion", G_CALLBACK(snip_pointer_motion), card, 0);
    g_signal_connect_object(motion, "leave", G_CALLBACK(snip_pointer_left), card, 0);
    gtk_widget_add_controller(card, motion);
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect_object(keys, "key-pressed", G_CALLBACK(snip_key_pressed), card, 0);
    g_signal_connect_object(keys, "key-released", G_CALLBACK(snip_key_released), card, 0);
    gtk_widget_add_controller(card, keys);
}

static void on_card_click(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!snip_activation(GTK_WIDGET(b))->dispatching ||
        !snip_control_current(v, GTK_WIDGET(b)) || !snip_activation_ready(GTK_WIDGET(b))) return;
    const char *id = g_object_get_data(G_OBJECT(b), "sid");
    GtkWidget *win = win_of(v);
    (void)b;
    if (win)
        hb_snippet_send(win, v->store, id);
}

/* Keep the visible scope and its search terms identical to macOS SnipKit.
 * A missing/deleted/wrong-type host keeps its stable ID as the display fallback. */
static char *snippet_scope_label(HbSnippetsView *v, const char *scope)
{
    if (scope && g_str_has_prefix(scope, "host:")) {
        const char *id = scope + 5;
        hb_obj *host = NULL;
        char *label = NULL;
        if (hb_vault_get(hb_store_vault(v->store), id, &host) == HB_OK && host) {
            const char *name = hb_obj_get_str(host, "name");
            if (!hb_obj_tombstone(host) && !g_strcmp0(hb_obj_type(host), "host") && name && *name)
                label = g_strdup_printf(_("主机: %s"), name);
            hb_obj_free(host);
        }
        return label ? label : g_strdup_printf(_("主机: %s"), id);
    }
    if (scope && g_str_has_prefix(scope, "group:"))
        return g_strdup_printf(_("分组: %s"), scope + 6);
    return g_strdup(_("全局"));
}

/* Trim only the matching copy, including Unicode whitespace. Never rewrite the
 * GtkEditable, so a refresh preserves the query, caret, selection and IME state. */
static char *snippet_search_query(const char *query)
{
    const char *start = query, *end = query + strlen(query);
    while (start < end && g_unichar_isspace(g_utf8_get_char(start)))
        start = g_utf8_next_char(start);
    while (end > start) {
        const char *previous = g_utf8_find_prev_char(start, end);
        if (!g_unichar_isspace(g_utf8_get_char(previous))) break;
        end = previous;
    }
    return g_utf8_strdown(start, end - start);
}

static GtkWidget *snip_card(HbSnippetsView *v, hb_obj *s, const char *scope_label)
{
    const char *title = hb_obj_get_str(s, "title");
    const char *body  = hb_obj_get_str(s, "body");
    GtkWidget *card, *r1, *t, *tag, *sp, *eb, *db, *bl;

    card = gtk_button_new();
    snip_install_activation(card);
    gtk_widget_add_css_class(card, "snip-card");

    r1 = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    t = gtk_label_new(title && *title ? title : _("未命名"));
    gtk_widget_add_css_class(t, "snip-title");
    gtk_label_set_xalign(GTK_LABEL(t), 0);
    gtk_box_append(GTK_BOX(r1), t);

    tag = gtk_label_new(scope_label);
    gtk_widget_add_css_class(tag, "hb-tag");
    gtk_box_append(GTK_BOX(r1), tag);

    sp = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(sp, TRUE);
    gtk_box_append(GTK_BOX(r1), sp);

    eb = gtk_button_new();
    gtk_widget_add_css_class(eb, "hb-iconbtn");
    gtk_button_set_child(GTK_BUTTON(eb), hb_icon_new("pencil", 13));
    gtk_widget_set_tooltip_text(eb, _("编辑"));
    g_object_set_data_full(G_OBJECT(eb), "sid",
                           g_strdup(hb_obj_id(s)), g_free);
    g_signal_connect_object(eb, "clicked", G_CALLBACK(on_edit_snip), v, 0);
    gtk_box_append(GTK_BOX(r1), eb);

    db = gtk_button_new();
    gtk_widget_add_css_class(db, "hb-iconbtn");
    gtk_widget_add_css_class(db, "del");
    gtk_button_set_child(GTK_BUTTON(db), hb_icon_new("trash", 13));
    gtk_widget_set_tooltip_text(db, _("删除"));
    g_object_set_data_full(G_OBJECT(db), "sid",
                           g_strdup(hb_obj_id(s)), g_free);
    g_object_set_data_full(G_OBJECT(db), "stitle",
                           g_strdup(title ? title : ""), g_free);
    g_signal_connect_object(db, "clicked", G_CALLBACK(on_del_snip), v, 0);
    gtk_box_append(GTK_BOX(r1), db);

    /* card 本体 = 垂直盒：标题行 + 代码预览 */
    {
        GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        gtk_box_append(GTK_BOX(box), r1);
        bl = gtk_label_new(body ? body : "");
        gtk_widget_add_css_class(bl, "mono");
        gtk_widget_add_css_class(bl, "snip-code");
        gtk_label_set_xalign(GTK_LABEL(bl), 0);
        gtk_label_set_lines(GTK_LABEL(bl), 4);
        gtk_label_set_ellipsize(GTK_LABEL(bl), PANGO_ELLIPSIZE_END);
        gtk_box_append(GTK_BOX(box), bl);
        gtk_button_set_child(GTK_BUTTON(card), box);
    }

    g_object_set_data_full(G_OBJECT(card), "sid",
                           g_strdup(hb_obj_id(s)), g_free);
    g_signal_connect_object(card, "clicked", G_CALLBACK(on_card_click), v, 0);
    gtk_widget_set_tooltip_text(card, _("点击发送到当前终端"));
    return card;
}

static void fill_snips(HbSnippetsView *v)
{
    GtkWidget *c;
    hb_obj **objs;
    size_t n = 0, i, shown = 0;
    g_autofree char *q = snippet_search_query(gtk_editable_get_text(GTK_EDITABLE(v->search)));

    while ((c = gtk_widget_get_first_child(v->list)))
        gtk_box_remove(GTK_BOX(v->list), c);

    objs = hb_store_list(v->store, "snippet", &n);
    for (i = 0; objs && i < n; i++) {
        hb_obj *s = objs[i];
        const char *title = hb_obj_get_str(s, "title");
        const char *body  = hb_obj_get_str(s, "body");
        const char *scope = hb_obj_get_str(s, "scope");
        g_autofree char *scope_label = snippet_scope_label(v, scope);
        if (*q) {
            g_autofree char *hay = g_strdup_printf("%s %s %s %s",
                title ? title : "", body ? body : "", scope_label, scope ? scope : "");
            g_autofree char *lower = g_utf8_strdown(hay, -1);
            if (!strstr(lower, q)) continue;
        }
        gtk_box_append(GTK_BOX(v->list), snip_card(v, s, scope_label));
        shown++;
    }
    if (objs) hb_obj_list_free(objs, n);
    if (!shown) {
        GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
        GtkWidget *ico = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        GtkWidget *ic = hb_icon_new("snippet", 22);
        GtkWidget *t;
        gtk_widget_add_css_class(box, "hb-empty");
        gtk_widget_set_halign(box, GTK_ALIGN_CENTER);
        gtk_widget_set_margin_top(box, 40);
        gtk_widget_set_margin_bottom(box, 40);
        gtk_widget_add_css_class(ico, "hb-e-ico");
        gtk_widget_set_size_request(ico, 58, 58);
        gtk_widget_set_halign(ico, GTK_ALIGN_CENTER);
        gtk_widget_set_halign(ic, GTK_ALIGN_CENTER);
        gtk_widget_set_valign(ic, GTK_ALIGN_CENTER);
        gtk_widget_set_hexpand(ic, TRUE);
        gtk_box_append(GTK_BOX(ico), ic);
        gtk_box_append(GTK_BOX(box), ico);
        t = gtk_label_new(q && *q ?
            _("无匹配代码片段") : _("暂无代码片段"));
        gtk_widget_add_css_class(t, "hb-e-title");
        gtk_box_append(GTK_BOX(box), t);
        t = gtk_label_new(q && *q ?
            _("试试其他关键词，或清除筛选") :
            _("新建一个代码片段，把常用命令一键发送到终端"));
        gtk_widget_add_css_class(t, "hb-e-sub");
        gtk_box_append(GTK_BOX(box), t);
        gtk_box_append(GTK_BOX(v->list), box);
    }
}

static void on_search(GtkSearchEntry *e, gpointer ud)
{
    (void)e;
    HbSnippetsView *v = ud;
    if (!v->dead) fill_snips(v);
}

/* ============================ 导入 / 导出 JSON ============================ */

typedef struct {
    GWeakRef view;
    GWeakRef root;
    char *export_json;
} SnipFileRequest;

static gboolean snips_current(HbSnippetsView *v)
{
    return !v->dead && gtk_widget_get_mapped(GTK_WIDGET(v)) &&
        !g_strcmp0(gtk_stack_get_visible_child_name(GTK_STACK(v->stack)), "snips");
}

static SnipFileRequest *snip_file_request_new(HbSnippetsView *v)
{
    SnipFileRequest *request = g_new0(SnipFileRequest, 1);
    g_weak_ref_init(&request->view, v);
    g_weak_ref_init(&request->root, gtk_widget_get_root(GTK_WIDGET(v)));
    return request;
}

static void snip_file_request_free(SnipFileRequest *request)
{
    g_weak_ref_clear(&request->view);
    g_weak_ref_clear(&request->root);
    g_free(request->export_json);
    g_free(request);
}

/* Return an owned page reference only while the original window/page is live. */
static HbSnippetsView *snip_file_view(SnipFileRequest *request)
{
    HbSnippetsView *v = g_weak_ref_get(&request->view);
    g_autoptr(GObject) root = g_weak_ref_get(&request->root);
    if (v && (!root || !snips_current(v) ||
              G_OBJECT(gtk_widget_get_root(GTK_WIDGET(v))) != root))
        g_clear_object(&v);
    return v;
}

static gboolean file_dialog_cancelled(GError *error)
{
    return g_error_matches(error, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_DISMISSED) ||
        g_error_matches(error, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_CANCELLED) ||
        g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED);
}

static GtkFileDialog *snip_file_dialog(const char *title)
{
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_title(dialog, title);
    g_autoptr(GListStore) filters = g_list_store_new(GTK_TYPE_FILE_FILTER);
    g_autoptr(GtkFileFilter) json = gtk_file_filter_new();
    gtk_file_filter_set_name(json, "JSON");
    gtk_file_filter_add_mime_type(json, "application/json");
    gtk_file_filter_add_pattern(json, "*.json");
    g_list_store_append(filters, json);
    gtk_file_dialog_set_filters(dialog, G_LIST_MODEL(filters));
    gtk_file_dialog_set_default_filter(dialog, json);
    return dialog;
}

static gboolean json_value_type(JsonNode *node, GType type)
{
    return node && JSON_NODE_HOLDS_VALUE(node) && json_node_get_value_type(node) == type;
}

static gboolean nonblank_title(const char *title)
{
    for (const char *c = title; c && *c; c = g_utf8_next_char(c))
        if (!g_unichar_isspace(g_utf8_get_char(c))) return TRUE;
    return FALSE;
}

static void import_snippets(HbSnippetsView *v, const char *data, gsize len)
{
    g_autoptr(JsonParser) parser = json_parser_new();
    if (!g_utf8_validate(data, len, NULL) ||
        !json_parser_load_from_data(parser, data, len, NULL)) {
        hb_toast(GTK_WIDGET(v), _("JSON 解析失败，请检查格式"));
        return;
    }
    JsonNode *root = json_parser_get_root(parser);
    JsonArray *array = root && JSON_NODE_HOLDS_ARRAY(root) ? json_node_get_array(root) : NULL;
    if (!array && (!root || !JSON_NODE_HOLDS_OBJECT(root))) {
        hb_toast(GTK_WIDGET(v), _("导入格式无效"));
        return;
    }
    guint created = 0, skipped = 0;
    gboolean failed = FALSE;
    guint count = array ? json_array_get_length(array) : 1;
    for (guint i = 0; i < count; i++) {
        JsonNode *node = array ? json_array_get_element(array, i) : root;
        JsonObject *item = JSON_NODE_HOLDS_OBJECT(node) ? json_node_get_object(node) : NULL;
        JsonNode *title = item ? json_object_get_member(item, "title") : NULL;
        JsonNode *body = item ? json_object_get_member(item, "body") : NULL;
        JsonNode *scope = item ? json_object_get_member(item, "scope") : NULL;
        JsonNode *run = item ? json_object_get_member(item, "run") : NULL;
        if (!json_value_type(title, G_TYPE_STRING) ||
            !nonblank_title(json_node_get_string(title)) ||
            !json_value_type(body, G_TYPE_STRING) || !*json_node_get_string(body) ||
            (scope && !json_value_type(scope, G_TYPE_STRING)) ||
            (run && !json_value_type(run, G_TYPE_BOOLEAN))) {
            skipped++;
            continue;
        }
        /* Match macOS VaultImport: fresh identity, four public fields only,
         * preserve command whitespace, default scope=global and run=false. */
        hb_obj *snippet = hb_obj_new("snippet");
        if (!snippet) { failed = TRUE; break; }
        hb_obj_set_str(snippet, "title", json_node_get_string(title));
        hb_obj_set_str(snippet, "body", json_node_get_string(body));
        hb_obj_set_str(snippet, "scope", scope ? json_node_get_string(scope) : "global");
        hb_obj_set_bool(snippet, "run", run ? json_node_get_boolean(run) : FALSE);
        hb_err result = hb_vault_put(hb_store_vault(v->store), snippet);
        hb_obj_free(snippet);
        if (result != HB_OK) { failed = TRUE; break; }
        created++;
    }
    g_autofree char *message = failed
        ? g_strdup_printf(_("导入未完成：已写入 %u 条，跳过 %u 条。保存到保险库失败。"), created, skipped)
        : created ? g_strdup_printf(_("已导入 %u 条代码片段，跳过 %u 条。"), created, skipped)
                  : g_strdup(_("未识别到有效条目"));
    hb_toast(GTK_WIDGET(v), message);
}

static void imp_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    SnipFileRequest *request = ud;
    g_autoptr(GError) error = NULL;
    g_autoptr(GFile) file = gtk_file_dialog_open_finish(GTK_FILE_DIALOG(src), res, &error);
    g_autoptr(HbSnippetsView) v = snip_file_view(request);
    snip_file_request_free(request);
    if (!v) return;
    if (!file) {
        if (error && !file_dialog_cancelled(error))
            hb_toast(GTK_WIDGET(v), _("打开文件选择器失败，请重试。"));
        return;
    }
    g_autofree char *data = NULL;
    gsize len = 0;
    if (!g_file_load_contents(file, NULL, &data, &len, NULL, NULL)) {
        hb_toast(GTK_WIDGET(v), _("读取文件失败"));
        return;
    }
    import_snippets(v, data, len);
}

static void on_import(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    (void)b;
    if (!snips_current(v)) return;
    g_autoptr(GtkFileDialog) dialog = snip_file_dialog(_("导入代码片段 JSON"));
    gtk_file_dialog_open(dialog, GTK_WINDOW(gtk_widget_get_root(GTK_WIDGET(v))),
                         NULL, imp_done, snip_file_request_new(v));
}

static void exp_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    SnipFileRequest *request = ud;
    g_autoptr(GError) error = NULL;
    g_autoptr(GFile) file = gtk_file_dialog_save_finish(GTK_FILE_DIALOG(src), res, &error);
    g_autoptr(HbSnippetsView) v = snip_file_view(request);
    if (v) {
        if (!file) {
            if (error && !file_dialog_cancelled(error))
                hb_toast(GTK_WIDGET(v), _("打开文件选择器失败，请重试。"));
        } else if (!g_file_replace_contents(file, request->export_json, strlen(request->export_json),
                                            NULL, FALSE, G_FILE_CREATE_NONE, NULL, NULL, NULL)) {
            hb_toast(GTK_WIDGET(v), _("导出失败"));
        } else {
            hb_toast(GTK_WIDGET(v), _("代码片段已导出"));
        }
    }
    snip_file_request_free(request);
}

static void on_export(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    (void)b;
    if (!snips_current(v)) return;
    SnipFileRequest *request = snip_file_request_new(v);
    /* Snapshot before opening the save dialog, as on macOS. Background edits
     * while the picker is open must not change the user's export request. */
    if (hb_vault_export_json(hb_store_vault(v->store), "snippet", &request->export_json) != HB_OK ||
        !request->export_json) {
        snip_file_request_free(request);
        hb_toast(GTK_WIDGET(v), _("导出失败"));
        return;
    }
    g_autoptr(GtkFileDialog) dialog = snip_file_dialog(_("导出代码片段"));
    gtk_file_dialog_set_initial_name(dialog, "harbor-snippets.json");
    gtk_file_dialog_save(dialog, GTK_WINDOW(gtk_widget_get_root(GTK_WIDGET(v))),
                         NULL, exp_done, request);
}

/* ============================ Shell History ============================ */

static char *rel_time(int64_t ts_ms)
{
    int64_t now = g_get_real_time() / 1000;
    int64_t d = now - ts_ms;
    if (d < 60 * 1000) return g_strdup(_("刚刚"));
    if (d < 3600 * 1000) return g_strdup_printf(ngettext("%d 分钟前", "%d 分钟前", d / 60000), (int)(d / 60000));
    if (d < 86400 * 1000) return g_strdup_printf(ngettext("%d 小时前", "%d 小时前", d / 3600000), (int)(d / 3600000));
    if (d < 30 * 86400LL * 1000)
        return g_strdup_printf(ngettext("%d 天前", "%d 天前", d / 86400000), (int)(d / 86400000));
    {
        time_t t = (time_t)(ts_ms / 1000);
        char buf[32];
        struct tm tm;
        localtime_r(&t, &tm);
        strftime(buf, sizeof buf, "%Y-%m-%d", &tm);
        return g_strdup(buf);
    }
}

static const char *hist_host_filter(HbSnippetsView *v)
{
    guint s = gtk_drop_down_get_selected(GTK_DROP_DOWN(v->h_host_sel));
    if (!v->h_hosts || s >= v->h_hosts->len)
        return NULL;
    return v->h_hosts->pdata[s];   /* NULL=全部, ""=Local, id=主机 */
}

typedef struct {
    HbSnippetsView *v;
    GHashTable   *names;     /* host_id → name */
    const char   *q;
    guint         shown;
} HistFill;

static const char *host_disp(HistFill *hf, const char *host_id)
{
    if (!host_id || !*host_id) return _("本地");
    const char *cached = g_hash_table_lookup(hf->names, host_id);
    if (cached) return cached;
    hb_obj *host = NULL;
    char *name = NULL;
    if (hb_vault_get(hb_store_vault(hf->v->store), host_id, &host) == HB_OK && host) {
        const char *value = hb_obj_get_str(host, "name");
        if (!hb_obj_tombstone(host) && !g_strcmp0(hb_obj_type(host), "host") && value && *value)
            name = g_strdup(value);
        hb_obj_free(host);
    }
    if (!name) name = g_strdup(host_id);
    g_hash_table_insert(hf->names, g_strdup(host_id), name);
    return name;
}

static gboolean hist_current(HbSnippetsView *v)
{
    return !v->dead && gtk_widget_get_mapped(GTK_WIDGET(v)) &&
        !g_strcmp0(gtk_stack_get_visible_child_name(GTK_STACK(v->stack)), "hist");
}

static gboolean hist_row_current(HbSnippetsView *v, GtkButton *button)
{
    return hist_current(v) &&
        gtk_widget_is_ancestor(GTK_WIDGET(button), v->h_list);
}

static void on_hist_copy(GtkButton *b, gpointer ud)
{
    if (!hist_row_current(ud, b)) return;
    const char *cmd = g_object_get_data(G_OBJECT(b), "cmd");
    GdkClipboard *cb = gdk_display_get_clipboard(
        gtk_widget_get_display(GTK_WIDGET(b)));
    gdk_clipboard_set_text(cb, cmd ? cmd : "");
}

static void on_hist_to_snip(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!hist_row_current(v, b)) return;
    const char *cmd = g_object_get_data(G_OBJECT(b), "cmd");
    open_edit_dialog(v, NULL, NULL, cmd);
}

static void on_hist_del(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!hist_row_current(v, b)) return;
    int64_t id = (int64_t)(intptr_t)g_object_get_data(G_OBJECT(b), "hid");
    if (hb_vault_history_delete(hb_store_vault(v->store), id) != HB_OK)
        hb_toast(GTK_WIDGET(v), _("删除命令历史失败，请重试。"));
}

static bool hist_row_cb(const hb_history_entry *e, void *ud)
{
    HistFill *hf = ud;
    HbSnippetsView *v = hf->v;
    GtkWidget *row, *cl, *hl, *tl, *b1, *b2, *b3;
    char *rt;

    if (hf->q && *hf->q && e->cmd &&
        !strstr(e->cmd, hf->q))
        return true;

    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    gtk_widget_add_css_class(row, "hb-table-row");
    gtk_widget_set_margin_start(row, 10);
    gtk_widget_set_margin_end(row, 10);

    cl = gtk_label_new(e->cmd ? e->cmd : "");
    gtk_widget_add_css_class(cl, "mono");
    gtk_label_set_xalign(GTK_LABEL(cl), 0);
    gtk_label_set_ellipsize(GTK_LABEL(cl), PANGO_ELLIPSIZE_MIDDLE);
    gtk_label_set_single_line_mode(GTK_LABEL(cl), TRUE);
    gtk_label_set_selectable(GTK_LABEL(cl), TRUE);
    gtk_widget_set_hexpand(cl, TRUE);
    gtk_box_append(GTK_BOX(row), cl);

    hl = gtk_label_new(host_disp(hf, e->host_id));
    gtk_widget_add_css_class(hl, "hb-dim");
    gtk_box_append(GTK_BOX(row), hl);

    rt = rel_time(e->ts);
    tl = gtk_label_new(rt);
    gtk_widget_add_css_class(tl, "hb-dim");
    gtk_box_append(GTK_BOX(row), tl);
    g_free(rt);

    b1 = gtk_button_new();
    gtk_widget_add_css_class(b1, "hb-iconbtn");
    gtk_button_set_child(GTK_BUTTON(b1), hb_icon_new("snippet", 13));
    gtk_widget_set_tooltip_text(b1, _("存为代码片段"));
    g_object_set_data_full(G_OBJECT(b1), "cmd",
                         g_strdup(e->cmd ? e->cmd : ""), g_free);
    g_signal_connect_object(b1, "clicked", G_CALLBACK(on_hist_to_snip), v, 0);
    gtk_box_append(GTK_BOX(row), b1);

    b2 = gtk_button_new();
    gtk_widget_add_css_class(b2, "hb-iconbtn");
    gtk_button_set_child(GTK_BUTTON(b2), hb_icon_new("copy", 13));
    gtk_widget_set_tooltip_text(b2, _("复制"));
    g_object_set_data_full(G_OBJECT(b2), "cmd",
                         g_strdup(e->cmd ? e->cmd : ""), g_free);
    g_signal_connect_object(b2, "clicked", G_CALLBACK(on_hist_copy), v, 0);
    gtk_box_append(GTK_BOX(row), b2);

    b3 = gtk_button_new();
    gtk_widget_add_css_class(b3, "hb-iconbtn");
    gtk_widget_add_css_class(b3, "del");
    gtk_button_set_child(GTK_BUTTON(b3), hb_icon_new("trash", 13));
    gtk_widget_set_tooltip_text(b3, _("删除"));
    g_object_set_data(G_OBJECT(b3), "hid", (gpointer)(intptr_t)e->id);
    g_signal_connect_object(b3, "clicked", G_CALLBACK(on_hist_del), v, 0);
    gtk_box_append(GTK_BOX(row), b3);

    gtk_box_append(GTK_BOX(v->h_list), row);
    hf->shown++;
    return true;
}

static bool collect_host_id(const hb_history_entry *e, void *ud)
{
    /* SQLite row strings expire when the iterator advances or finalizes. */
    if (e->host_id && *e->host_id)
        g_hash_table_add(ud, g_strdup(e->host_id));
    return true;
}

static void rebuild_host_dropdown(HbSnippetsView *v)
{
    GtkStringList *model = gtk_string_list_new(NULL);
    GPtrArray *ids = g_ptr_array_new_with_free_func(g_free);
    g_autoptr(GHashTable) seen = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    guint selected = gtk_drop_down_get_selected(GTK_DROP_DOWN(v->h_host_sel));
    g_autofree char *previous = !v->h_hosts || selected >= v->h_hosts->len
        ? NULL : g_strdup(g_ptr_array_index(v->h_hosts, selected));
    guint new_selected = previous && !*previous ? 1 : 0;
    hb_vault_history_foreach(hb_store_vault(v->store), NULL, NULL, collect_host_id, seen);
    /* Keep an explicit host filter even after its last command/host is deleted.
     * Otherwise a background update would silently broaden the visible data. */
    if (previous && *previous) g_hash_table_add(seen, g_strdup(previous));
    g_ptr_array_add(ids, NULL);
    g_ptr_array_add(ids, g_strdup(""));
    gtk_string_list_append(model, _("全部主机"));
    gtk_string_list_append(model, _("本地"));

    HistFill names = {.v = v, .names = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free)};
    GList *keys = g_list_sort(g_hash_table_get_keys(seen), (GCompareFunc)g_strcmp0);
    for (GList *it = keys; it; it = it->next) {
        const char *id = it->data;
        g_ptr_array_add(ids, g_strdup(id));
        gtk_string_list_append(model, host_disp(&names, id));
        if (!g_strcmp0(previous, id)) new_selected = ids->len - 1;
    }
    g_list_free(keys);
    g_hash_table_unref(names.names);

    v->hist_hosts_loading = TRUE;
    if (v->h_hosts) g_ptr_array_unref(v->h_hosts);
    v->h_hosts = ids;
    gtk_drop_down_set_model(GTK_DROP_DOWN(v->h_host_sel), G_LIST_MODEL(model));
    gtk_drop_down_set_selected(GTK_DROP_DOWN(v->h_host_sel), new_selected);
    v->hist_hosts_loading = FALSE;
    g_object_unref(model);
}

static void fill_hist(HbSnippetsView *v)
{
    GtkWidget *c;
    HistFill hf;
    const char *q = gtk_editable_get_text(GTK_EDITABLE(v->h_search));

    while ((c = gtk_widget_get_first_child(v->h_list)))
        gtk_box_remove(GTK_BOX(v->h_list), c);

    memset(&hf, 0, sizeof hf);
    hf.v = v;
    hf.q = q;
    hf.names = g_hash_table_new_full(g_str_hash, g_str_equal,
                                   g_free, g_free);
    hb_vault_history_foreach(hb_store_vault(v->store),
                             NULL, hist_host_filter(v),
                             hist_row_cb, &hf);
    g_hash_table_unref(hf.names);

    if (!hf.shown) {
        GtkWidget *l = gtk_label_new(_("暂无命令历史"));
        gtk_widget_add_css_class(l, "hb-e-sub");
        gtk_widget_set_margin_top(l, 30);
        gtk_box_append(GTK_BOX(v->h_list), l);
    }
}

static void on_hist_search(GtkSearchEntry *e, gpointer ud)
{
    (void)e;
    HbSnippetsView *v = ud;
    if (!v->dead) fill_hist(v);
}

static void on_hist_host_sel(GObject *dd, GParamSpec *ps, gpointer ud)
{
    HbSnippetsView *v = ud;
    (void)dd; (void)ps;
    if (v->dead || v->hist_hosts_loading ||
        !gtk_drop_down_get_model(GTK_DROP_DOWN(v->h_host_sel)))
        return;
    fill_hist(v);
}

typedef struct {
    GWeakRef view;
    GWeakRef root;
} HistClear;

static void clear_done(gboolean ok, gpointer ud)
{
    HistClear *pending = ud;
    g_autoptr(HbSnippetsView) v = g_weak_ref_get(&pending->view);
    g_autoptr(GObject) root = g_weak_ref_get(&pending->root);
    if (ok && v && root && hist_current(v) &&
        G_OBJECT(gtk_widget_get_root(GTK_WIDGET(v))) == root &&
        hb_vault_history_clear(hb_store_vault(v->store)) != HB_OK)
        hb_toast(GTK_WIDGET(v), _("清空命令历史失败，请重试。"));
    g_weak_ref_clear(&pending->view);
    g_weak_ref_clear(&pending->root);
    g_free(pending);
}

static void on_clear_hist(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    if (!hist_current(v) ||
        !gtk_widget_is_ancestor(GTK_WIDGET(b), GTK_WIDGET(v))) return;
    HistClear *pending = g_new0(HistClear, 1);
    g_weak_ref_init(&pending->view, v);
    g_weak_ref_init(&pending->root, gtk_widget_get_root(GTK_WIDGET(v)));
    hb_dialog_confirm(GTK_WIDGET(v), _("清空命令历史"),
                      _("确定删除全部 Shell 历史？此操作不可撤销。"),
                      _("清空"), TRUE, clear_done, pending);
}

static void hist_set_enabled(HbSnippetsView *v, gboolean enabled)
{
    v->hist_enabled = enabled;
    v->hist_loading = TRUE;
    gtk_switch_set_active(GTK_SWITCH(v->hist_sw), enabled);
    v->hist_loading = FALSE;
}

static void on_hist_enabled(GObject *sw, GParamSpec *ps, gpointer ud)
{
    HbSnippetsView *v = ud;
    hb_obj *o = NULL;
    (void)ps;
    if (v->hist_loading || !hist_current(v)) return;
    gboolean enabled = gtk_switch_get_active(GTK_SWITCH(sw));
    hb_err result = hb_vault_settings(hb_store_vault(v->store), &o);
    if (result == HB_OK && o) {
        hb_obj_set_bool(o, "history_enabled", enabled);
        result = hb_vault_put(hb_store_vault(v->store), o);
    }
    hb_obj_free(o);
    if (result == HB_OK) {
        v->hist_enabled = enabled;
    } else {
        hist_set_enabled(v, v->hist_enabled);
        hb_toast(GTK_WIDGET(v), _("保存历史记录设置失败，请重试。"));
    }
}

static void on_show_hist(GtkButton *b, gpointer ud)
{
    HbSnippetsView *v = ud;
    gboolean hist;
    (void)b;
    hist = !strcmp(gtk_stack_get_visible_child_name(GTK_STACK(v->stack)),
                   "snips");
    if (hist) {
        rebuild_host_dropdown(v);
        fill_hist(v);
        gtk_stack_set_visible_child_name(GTK_STACK(v->stack), "hist");
    } else {
        gtk_stack_set_visible_child_name(GTK_STACK(v->stack), "snips");
    }
}

/* dev 钩子：等同点击 “Shell History”/返回按钮。 */
void hb_snippets_view_show_hist(HbSnippetsView *v, gboolean hist)
{
    gboolean cur;
    g_return_if_fail(HB_IS_SNIPPETS_VIEW(v));
    cur = !strcmp(gtk_stack_get_visible_child_name(GTK_STACK(v->stack)),
                  "hist");
    if (cur != hist)
        on_show_hist(NULL, v);
}

static void on_snip_action(GSimpleAction *action, GVariant *parameter, gpointer ud)
{
    HbSnippetsView *v = ud;
    (void)parameter;
    if (!snips_current(v)) return;
    const char *name = g_action_get_name(G_ACTION(action));
    if (!strcmp(name, "new")) on_new_snip(NULL, v);
    else if (!strcmp(name, "import")) on_import(NULL, v);
    else if (!strcmp(name, "export")) on_export(NULL, v);
}

/* ============================ 构建 ============================ */

static GtkWidget *build_snips_page(HbSnippetsView *v)
{
    GtkWidget *page = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
    GtkWidget *bar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    GtkWidget *split, *newb, *menub, *hb, *hb_r, *spacer, *sw;

    /* New snippet split ▾ */
    split = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(split, "linked");
    newb = gtk_button_new_with_label(_("新建代码片段"));
    gtk_widget_add_css_class(newb, "hb-btn");
    gtk_widget_add_css_class(newb, "primary");
    g_signal_connect_object(newb, "clicked", G_CALLBACK(on_new_snip), v, 0);
    gtk_box_append(GTK_BOX(split), newb);
    menub = gtk_menu_button_new();
    gtk_menu_button_set_label(GTK_MENU_BUTTON(menub), "▾");
    gtk_widget_add_css_class(menub, "hb-btn");
    gtk_widget_add_css_class(menub, "primary");
    {
        GMenu *m = g_menu_new();
        g_menu_append(m, _("新建代码片段"), "snip.new");
        g_menu_append(m, _("导入 JSON…"), "snip.import");
        g_menu_append(m, _("导出 JSON"), "snip.export");
        gtk_menu_button_set_menu_model(GTK_MENU_BUTTON(menub),
                                       G_MENU_MODEL(m));
        g_object_unref(m);
    }
    gtk_box_append(GTK_BOX(split), menub);
    gtk_box_append(GTK_BOX(bar), split);

    /* actions 供 menu model 派发 */
    {
        GSimpleActionGroup *ag = g_simple_action_group_new();
        GSimpleAction *a;
        a = g_simple_action_new("new", NULL);
        g_signal_connect_object(a, "activate", G_CALLBACK(on_snip_action), v, 0);
        g_action_map_add_action(G_ACTION_MAP(ag), G_ACTION(a));
        g_object_unref(a);
        a = g_simple_action_new("import", NULL);
        g_signal_connect_object(a, "activate", G_CALLBACK(on_snip_action), v, 0);
        g_action_map_add_action(G_ACTION_MAP(ag), G_ACTION(a));
        g_object_unref(a);
        a = g_simple_action_new("export", NULL);
        g_signal_connect_object(a, "activate", G_CALLBACK(on_snip_action), v, 0);
        g_action_map_add_action(G_ACTION_MAP(ag), G_ACTION(a));
        g_object_unref(a);
        gtk_widget_insert_action_group(GTK_WIDGET(v), "snip",
                                       G_ACTION_GROUP(ag));
        g_object_unref(ag);
    }

    /* Shell History 切换 */
    hb = gtk_button_new();
    gtk_widget_add_css_class(hb, "hb-btn");
    gtk_widget_add_css_class(hb, "ghost");
    hb_r = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
    gtk_box_append(GTK_BOX(hb_r), hb_icon_new("clock", 13));
    gtk_box_append(GTK_BOX(hb_r), gtk_label_new(_("Shell 历史")));
    gtk_button_set_child(GTK_BUTTON(hb), hb_r);
    g_signal_connect(hb, "clicked", G_CALLBACK(on_show_hist), v);
    gtk_box_append(GTK_BOX(bar), hb);

    spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(spacer, TRUE);
    gtk_box_append(GTK_BOX(bar), spacer);

    v->search = gtk_search_entry_new();
    gtk_search_entry_set_placeholder_text(GTK_SEARCH_ENTRY(v->search),
                                          _("搜索代码片段…"));
    gtk_widget_set_size_request(v->search, 220, -1);
    gtk_widget_set_valign(v->search, GTK_ALIGN_CENTER);
    g_signal_connect_object(v->search, "search-changed",
                            G_CALLBACK(on_search), v, 0);
    gtk_box_append(GTK_BOX(bar), v->search);

    gtk_widget_add_css_class(bar, "hb-toolbar");
    gtk_box_append(GTK_BOX(page), bar);

    sw = gtk_scrolled_window_new();
    gtk_widget_set_vexpand(sw, TRUE);
    v->list = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
    gtk_widget_add_css_class(v->list, "snip-list");
    gtk_widget_set_margin_start(v->list, 18);
    gtk_widget_set_margin_end(v->list, 18);
    gtk_widget_set_margin_top(v->list, 4);
    gtk_widget_set_margin_bottom(v->list, 20);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), v->list);
    gtk_box_append(GTK_BOX(page), sw);
    return page;
}

static void on_history_sync_settings(GtkButton *button, gpointer data)
{
    HbSnippetsView *v = data;
    if (v->dead || !gtk_widget_is_ancestor(GTK_WIDGET(button), GTK_WIDGET(v))) return;
    GtkWidget *page = gtk_widget_get_ancestor(GTK_WIDGET(v), HB_TYPE_VAULT_PAGE);
    if (page) hb_vault_page_set_section(HB_VAULT_PAGE(page), "account");
}

static GtkWidget *build_hist_page(HbSnippetsView *v)
{
    GtkWidget *page = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    GtkWidget *bar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    GtkWidget *back, *br, *row, *l, *sw, *clr;
    hb_obj *o = NULL;
    gboolean enabled = TRUE;

    /* 返回 */
    back = gtk_button_new();
    gtk_widget_add_css_class(back, "hb-btn");
    gtk_widget_add_css_class(back, "ghost");
    br = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
    gtk_box_append(GTK_BOX(br), hb_icon_new("back", 13));
    gtk_box_append(GTK_BOX(br), gtk_label_new(_("代码片段")));
    gtk_button_set_child(GTK_BUTTON(back), br);
    g_signal_connect(back, "clicked", G_CALLBACK(on_show_hist), v);
    gtk_box_append(GTK_BOX(bar), back);

    /* history_enabled 开关 */
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
    l = gtk_label_new(_("记录命令历史"));
    gtk_widget_set_valign(l, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(row), l);
    if (hb_vault_settings(hb_store_vault(v->store), &o) == HB_OK && o) {
        enabled = hb_obj_get_bool(o, "history_enabled", true);
        hb_obj_free(o);
    }
    v->hist_sw = hb_switch_new();
    hist_set_enabled(v, enabled);
    gtk_widget_set_valign(v->hist_sw, GTK_ALIGN_CENTER);
    g_signal_connect_object(v->hist_sw, "notify::active",
                            G_CALLBACK(on_hist_enabled), v, 0);
    gtk_box_append(GTK_BOX(row), v->hist_sw);
    gtk_box_append(GTK_BOX(bar), row);

    /* Account scopes are independent of local history recording. */
    GtkWidget *sync = gtk_button_new_with_label(_("账号与同步"));
    gtk_widget_add_css_class(sync, "hb-btn");
    g_signal_connect_object(sync, "clicked", G_CALLBACK(on_history_sync_settings), v, 0);
    gtk_box_append(GTK_BOX(bar), sync);

    /* 主机过滤 */
    v->h_host_sel = gtk_drop_down_new(NULL, NULL);
    gtk_widget_set_size_request(v->h_host_sel, 130, -1);
    gtk_widget_set_valign(v->h_host_sel, GTK_ALIGN_CENTER);
    g_signal_connect_object(v->h_host_sel, "notify::selected",
                            G_CALLBACK(on_hist_host_sel), v, 0);
    gtk_box_append(GTK_BOX(bar), v->h_host_sel);

    /* 搜索 */
    v->h_search = gtk_search_entry_new();
    gtk_search_entry_set_placeholder_text(GTK_SEARCH_ENTRY(v->h_search),
                                          _("搜索命令…"));
    gtk_widget_set_size_request(v->h_search, 180, -1);
    gtk_widget_set_valign(v->h_search, GTK_ALIGN_CENTER);
    g_signal_connect_object(v->h_search, "search-changed",
                            G_CALLBACK(on_hist_search), v, 0);
    gtk_box_append(GTK_BOX(bar), v->h_search);

    {
        GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_set_hexpand(spacer, TRUE);
        gtk_box_append(GTK_BOX(bar), spacer);
    }

    clr = gtk_button_new_with_label(_("清空历史"));
    gtk_widget_add_css_class(clr, "hb-btn");
    g_signal_connect_object(clr, "clicked", G_CALLBACK(on_clear_hist), v, 0);
    gtk_box_append(GTK_BOX(bar), clr);

    gtk_widget_add_css_class(bar, "hb-toolbar");
    gtk_box_append(GTK_BOX(page), bar);

    sw = gtk_scrolled_window_new();
    gtk_widget_set_vexpand(sw, TRUE);
    v->h_list = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_add_css_class(v->h_list, "hb-table");
    gtk_widget_set_margin_start(v->h_list, 18);
    gtk_widget_set_margin_end(v->h_list, 18);
    gtk_widget_set_margin_top(v->h_list, 4);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), v->h_list);
    gtk_box_append(GTK_BOX(page), sw);
    return page;
}

static void on_store_changed(HbStore *st, const char *type, const char *id,
                             gpointer ud)
{
    HbSnippetsView *v = ud;
    (void)st; (void)id;
    if (v->dead) return;
    if (!strcmp(type, "settings")) {
        hb_obj *settings = NULL;
        if (hb_vault_settings(hb_store_vault(v->store), &settings) == HB_OK && settings)
            hist_set_enabled(v, hb_obj_get_bool(settings, "history_enabled", true));
        hb_obj_free(settings);
    } else if (!strcmp(type, "snippet") || !strcmp(type, "host")) {
        fill_snips(v);
    }
    if ((!strcmp(type, "history") || !strcmp(type, "host")) &&
               !strcmp(gtk_stack_get_visible_child_name(
                           GTK_STACK(v->stack)), "hist")) {
        rebuild_host_dropdown(v);
        fill_hist(v);
    }
}

static void hb_snippets_view_init(HbSnippetsView *v)
{
    gtk_orientable_set_orientation(GTK_ORIENTABLE(v),
                                   GTK_ORIENTATION_VERTICAL);
}

/* store 指派后构建（init 时 store 尚未设置） */
static void build_ui(HbSnippetsView *v)
{
    v->stack = gtk_stack_new();
    gtk_widget_set_vexpand(v->stack, TRUE);
    gtk_stack_add_named(GTK_STACK(v->stack),
                        build_snips_page(v), "snips");
    gtk_stack_add_named(GTK_STACK(v->stack),
                        build_hist_page(v), "hist");
    gtk_box_append(GTK_BOX(v), v->stack);
    fill_snips(v);
    v->changed_h = g_signal_connect(v->store, "changed",
                                    G_CALLBACK(on_store_changed), v);
}

static void hb_snippets_view_dispose(GObject *o)
{
    HbSnippetsView *v = HB_SNIPPETS_VIEW(o);
    v->dead = TRUE;
    if (v->changed_h)
        g_signal_handler_disconnect(v->store, v->changed_h);
    v->changed_h = 0;
    G_OBJECT_CLASS(hb_snippets_view_parent_class)->dispose(o);
}

static void hb_snippets_view_finalize(GObject *o)
{
    HbSnippetsView *v = HB_SNIPPETS_VIEW(o);
    if (v->h_hosts) g_ptr_array_unref(v->h_hosts);
    G_OBJECT_CLASS(hb_snippets_view_parent_class)->finalize(o);
}

static void hb_snippets_view_class_init(HbSnippetsViewClass *klass)
{
    GObjectClass *oc = G_OBJECT_CLASS(klass);
    oc->dispose = hb_snippets_view_dispose;
    oc->finalize = hb_snippets_view_finalize;
}

GtkWidget *hb_snippets_view_new(HbStore *store)
{
    HbSnippetsView *v = g_object_new(HB_TYPE_SNIPPETS_VIEW, NULL);
    v->store = store;
    build_ui(v);
    return GTK_WIDGET(v);
}
