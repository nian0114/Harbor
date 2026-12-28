/* 共享 Snippet 发送流（FR-08）：解析目标终端 / Broadcast workspace，
 * {{var}} 变量对话框（记住上次值、预填默认）、run 追加回车、广播确认。 */

#include "hb-snippet-send.h"
#include "hb-dialogs.h"
#include "hb-icons.h"
#include "hb-session-page.h"
#include "hb-terminal.h"
#include "hb-window.h"
#include "hb-workspace.h"

#include <harbor/snippet.h>
#include <harbor/keys.h>
#include <glib/gi18n.h>

gboolean hb_snippet_scope_match(const char *scope, const char *host_id,
                                const char *group)
{
    if (!scope || !*scope ||
        !strcmp(scope, "global") || !strcmp(scope, _("全局")))
        return TRUE;
    if (!strncmp(scope, "host:", 5))
        return host_id && !strcmp(scope + 5, host_id);
    if (!strncmp(scope, "group:", 6))
        return group && *group && !strcmp(scope + 6, group);
    return TRUE;
}

char *hb_snippet_startup_reference(const hb_obj *host, hb_vault *vault)
{
    if (!host) return g_strdup("");
    const char *canonical = hb_obj_get_str(host, "startup_snippet");
    if (canonical) return g_strdup(canonical);
    const char *legacy = hb_obj_get_str(host, "snippet");
    if (!legacy || !*legacy) return g_strdup("");
    /* Deleted/missing IDs must not become a different snippet whose title
     * happens to equal that ID. Object existence also covers older opaque IDs. */
    if (g_uuid_string_is_valid(legacy)) return g_strdup(legacy);
    hb_obj *object = NULL;
    if (hb_vault_get(vault, legacy, &object) == HB_OK && object) {
        hb_obj_free(object);
        return g_strdup(legacy);
    }
    hb_obj **snippets = NULL;
    size_t count = 0, matches = 0;
    char *match = NULL;
    if (hb_vault_list(vault, "snippet", &snippets, &count) == HB_OK) {
        for (size_t i = 0; i < count; i++) {
            if (!g_strcmp0(hb_obj_get_str(snippets[i], "title"), legacy)) {
                if (!matches) match = g_strdup(hb_obj_id(snippets[i]));
                matches++;
            }
        }
        hb_obj_list_free(snippets, count);
    }
    if (matches == 1) return match;
    g_free(match);
    return g_strdup(legacy);
}

/* ---------------------------- 记忆的上次变量值 ---------------------------- */

static GHashTable *last_vals;   /* snippet_id → GHashTable(name → value) */

static GHashTable *last_for(const char *snip_id, gboolean create)
{
    GHashTable *t;
    if (!last_vals)
        last_vals = g_hash_table_new_full(g_str_hash, g_str_equal,
                                          g_free,
                                          (GDestroyNotify)g_hash_table_unref);
    t = g_hash_table_lookup(last_vals, snip_id);
    if (!t && create) {
        t = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
        g_hash_table_insert(last_vals, g_strdup(snip_id), t);
    }
    return t;
}

/* -------------------------------- 作业 ---------------------------------- */

typedef struct {
    GWeakRef page, terminal;
    guint64 generation;
    hb_input_snapshot input;
    char *title;
} SendTarget;

typedef struct {
    GWeakRef win, route, workspace;
    HbStore *store;
    hb_obj *snip;
    GPtrArray *targets;
    guint64 activation, membership, focus;
    gboolean startup, broadcast, needs_confirmation;
    char *text;
    gboolean run;
} SendCtx;

static void target_free(gpointer data)
{
    SendTarget *t = data;
    g_weak_ref_clear(&t->page);
    g_weak_ref_clear(&t->terminal);
    g_free(t->title);
    g_free(t);
}

static void send_ctx_free(SendCtx *c)
{
    if (!c) return;
    g_weak_ref_clear(&c->win);
    g_weak_ref_clear(&c->route);
    g_weak_ref_clear(&c->workspace);
    g_clear_object(&c->store);
    g_ptr_array_unref(c->targets);
    hb_obj_free(c->snip);
    g_free(c->text);
    g_free(c);
}

static void send_feedback(SendCtx *c, const char *message)
{
    g_autoptr(GtkWidget) win = g_weak_ref_get(&c->win);
    if (win && gtk_widget_get_visible(win)) hb_toast(win, message);
}

static gboolean input_allowed(hb_input_state state)
{
    return state == HB_INPUT_IDLE || state == HB_INPUT_BUSY || state == HB_INPUT_UNKNOWN;
}

/* Keep pages (the session owners) alive only during validation/delivery.
 * Never dereference a cached session after a dialog: the same address can have
 * been freed and reused. A terminal's generation detects even same-pointer ABA.
 * All widget access and ownership changes run on the GTK main context. */
static GPtrArray *validated_targets(SendCtx *c)
{
    g_autoptr(GtkWidget) win = g_weak_ref_get(&c->win);
    g_autoptr(GtkWidget) route = g_weak_ref_get(&c->route);
    g_autoptr(HbWorkspace) ws = g_weak_ref_get(&c->workspace);
    if (!win || !gtk_widget_get_visible(win)) return NULL;
    if (!c->startup) {
        if (!route || hb_window_active_page(HB_WINDOW(win)) != route ||
            hb_window_activation_serial(HB_WINDOW(win)) != c->activation)
            return NULL;
        if (HB_IS_WORKSPACE(route) &&
            (!ws || hb_workspace_input_generation(ws) != c->membership ||
             (!c->broadcast && hb_workspace_focus_generation(ws) != c->focus)))
            return NULL;
    }
    GPtrArray *pages = g_ptr_array_new_with_free_func(g_object_unref);
    for (guint i = 0; i < c->targets->len; i++) {
        SendTarget *t = g_ptr_array_index(c->targets, i);
        g_autoptr(GtkWidget) page = g_weak_ref_get(&t->page);
        g_autoptr(HbTerminal) term = g_weak_ref_get(&t->terminal);
        if (!page || !term || gtk_widget_get_root(page) != GTK_ROOT(win) ||
            hb_session_page_terminal(HB_SESSION_PAGE(page)) != term ||
            hb_terminal_input_generation(term) != t->generation ||
            hb_terminal_offline_capture(term))
            goto stale;
        hb_session *session = hb_terminal_get_session(term);
        if (!session) goto stale;
        hb_input_snapshot now = hb_session_input_state(session);
        if (!input_allowed(now.state) || now.state != t->input.state ||
            now.revision != t->input.revision)
            goto stale;
        g_ptr_array_add(pages, g_steal_pointer(&page));
    }
    return pages;
stale:
    g_ptr_array_unref(pages);
    return NULL;
}

static gboolean snippet_live(SendCtx *c)
{
    hb_obj *current = NULL;
    gboolean live = hb_vault_get(hb_store_vault(c->store), hb_obj_id(c->snip),
                                 &current) == HB_OK && current &&
        !hb_obj_tombstone(current) && !g_strcmp0(hb_obj_type(current), "snippet");
    if (current) hb_obj_free(current);
    if (!live) send_feedback(c, _("代码片段不存在"));
    return live;
}

static void deliver(SendCtx *c)
{
    if (!snippet_live(c)) { send_ctx_free(c); return; }
    g_autoptr(GPtrArray) pages = validated_targets(c);
    guint sent = 0;
    if (pages) {
        for (guint i = 0; i < pages->len; i++) {
            SendTarget *t = g_ptr_array_index(c->targets, i);
            HbTerminal *term = hb_session_page_terminal(g_ptr_array_index(pages, i));
            /* Paste and Return are one batch: a failed guard queues neither.
             * Each pane encodes its own VT modes, with no broadcast mirroring. */
            if (!hb_session_paste_guarded(hb_terminal_get_session(term),
                    t->input, c->text, c->run))
                break;
            sent++;
            hb_terminal_scroll_to_bottom(term);
        }
    }
    if (sent != c->targets->len)
        send_feedback(c, sent
            ? _("部分目标未发送：目标或输入状态发生变化，请检查各终端。")
            : _("发送已取消：目标或输入状态发生变化"));
    send_ctx_free(c);
}

static void open_confirmation(SendCtx *c);

static void maybe_send(SendCtx *c)
{
    if (!snippet_live(c)) { send_ctx_free(c); return; }
    g_autoptr(GPtrArray) pages = validated_targets(c);
    if (!pages) {
        send_feedback(c, _("发送已取消：目标或输入状态发生变化"));
        send_ctx_free(c);
        return;
    }
    if (c->broadcast || c->needs_confirmation)
        open_confirmation(c);
    else
        deliver(c);
}

/* ------------------------------ 变量对话框 ------------------------------ */

typedef struct {
    SendCtx    *c;
    char      **names;
    GtkWidget **entries;
    size_t      n;
    AdwDialog  *dlg;
    GtkWidget  *ok, *error;
    gboolean    confirmation, accepted, closed;
} VarCtx;

static void var_ctx_free(gpointer data)
{
    VarCtx *v = data;
    send_ctx_free(v->c);
    g_free(v->entries);
    if (v->names) hb_strfreev(v->names, v->n);
    g_free(v);
}

static void var_ok(GtkButton *b, gpointer ud)
{
    VarCtx *v = ud;
    (void)b;
    if (v->closed || v->accepted) return;
    if (!v->confirmation) {
        const char **vals = g_new0(const char *, v->n);
        GHashTable *memo = last_for(hb_obj_id(v->c->snip), TRUE);
        for (size_t i = 0; i < v->n; i++) {
            const char *t = gtk_editable_get_text(GTK_EDITABLE(v->entries[i]));
            vals[i] = t;
            g_hash_table_replace(memo, g_strdup(v->names[i]), g_strdup(t));
        }
        v->c->text = hb_snippet_render(hb_obj_get_str(v->c->snip, "body"),
                                       (const char *const *)v->names, vals, v->n);
        g_free(vals);
        if (!v->c->text) {
            gtk_widget_set_visible(v->error, TRUE);
            adw_dialog_set_content_height(v->dlg, -1);
            return;
        }
    }
    v->accepted = TRUE;
    adw_dialog_close(v->dlg);
}

static void var_closed(AdwDialog *d, gpointer ud)
{
    VarCtx *v = ud;
    (void)d;
    if (v->closed) return;
    v->closed = TRUE;
    g_signal_handlers_disconnect_by_data(v->ok, v);
    SendCtx *c = g_steal_pointer(&v->c);
    if (!v->accepted) send_ctx_free(c);
    else if (v->confirmation) deliver(c);
    else maybe_send(c);
}

/* Both steps are dialog-owned. Retaining a button after closing/disposal cannot
 * invoke freed state, and destroying a parent without "closed" frees the job. */
static void present_send_dialog(VarCtx *v, GtkWidget *foot)
{
    GtkWidget *f = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(f, "hb-modal-footer");
    gtk_widget_set_halign(f, GTK_ALIGN_END);
    GtkWidget *cancel = gtk_button_new_with_label(_("取消"));
    gtk_widget_add_css_class(cancel, "hb-btn");
    g_signal_connect_object(cancel, "clicked", G_CALLBACK(adw_dialog_close),
                            v->dlg, G_CONNECT_SWAPPED);
    gtk_box_append(GTK_BOX(f), cancel);
    v->ok = gtk_button_new_with_label(_("发送"));
    gtk_widget_add_css_class(v->ok, "hb-btn");
    gtk_widget_add_css_class(v->ok, "primary");
    GClosure *closure = g_cclosure_new(G_CALLBACK(var_ok), v, NULL);
    g_object_watch_closure(G_OBJECT(v->dlg), closure);
    g_signal_connect_closure(v->ok, "clicked", closure, FALSE);
    gtk_box_append(GTK_BOX(f), v->ok);
    gtk_widget_set_margin_start(f, 20);
    gtk_widget_set_margin_end(f, 20);
    gtk_widget_set_margin_top(f, 4);
    gtk_widget_set_margin_bottom(f, 16);
    gtk_box_append(GTK_BOX(foot), f);
    g_object_set_data_full(G_OBJECT(v->dlg), "snippet-send", v, var_ctx_free);
    g_signal_connect(v->dlg, "closed", G_CALLBACK(var_closed), v);
    /* The shared skeleton follows natural size while being populated. Freeze
     * the completed dialog's preferred width so wrapped labels/short entries
     * do not collapse it to their minimum widths. AdwDialog still fits its host. */
    adw_dialog_set_follows_content_size(v->dlg, FALSE);
    adw_dialog_set_content_width(v->dlg, 520);
    adw_dialog_set_content_height(v->dlg, -1);
    adw_dialog_set_focus(v->dlg, v->confirmation ? cancel : v->entries[0]);
    g_autoptr(GtkWidget) win = g_weak_ref_get(&v->c->win);
    adw_dialog_present(v->dlg, win);
}

static void open_var_dialog(SendCtx *c, char **names, char **defs, size_t n)
{
    VarCtx *v = g_new0(VarCtx, 1);
    GtkWidget *body, *foot;
    v->c = c;
    v->names = names;
    v->n = n;
    v->entries = g_new0(GtkWidget *, n);
    v->dlg = hb_modal_new(_("填写变量"), &body, &foot);
    GHashTable *memo = last_for(hb_obj_id(c->snip), FALSE);
    for (size_t i = 0; i < n; i++) {
        GtkWidget *row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
        GtkWidget *l = gtk_label_new(names[i]);
        const char *pre = memo ? g_hash_table_lookup(memo, names[i]) : NULL;
        gtk_widget_add_css_class(l, "hb-form-label");
        gtk_label_set_xalign(GTK_LABEL(l), 0);
        gtk_box_append(GTK_BOX(row), l);
        v->entries[i] = gtk_entry_new();
        gtk_accessible_update_property(GTK_ACCESSIBLE(v->entries[i]),
                                       GTK_ACCESSIBLE_PROPERTY_LABEL, names[i], -1);
        if (!pre) pre = defs ? defs[i] : NULL;
        if (pre) gtk_editable_set_text(GTK_EDITABLE(v->entries[i]), pre);
        gtk_box_append(GTK_BOX(row), v->entries[i]);
        gtk_box_append(GTK_BOX(body), row);
    }
    if (defs) hb_strfreev(defs, n);
    v->error = gtk_label_new(_("无法准备代码片段，请重试。"));
    gtk_label_set_wrap(GTK_LABEL(v->error), TRUE);
    gtk_label_set_xalign(GTK_LABEL(v->error), 0);
    gtk_widget_add_css_class(v->error, "hb-red");
    gtk_widget_set_visible(v->error, FALSE);
    gtk_box_append(GTK_BOX(body), v->error);
    present_send_dialog(v, foot);
}

static void open_confirmation(SendCtx *c)
{
    VarCtx *v = g_new0(VarCtx, 1);
    GtkWidget *body, *foot;
    v->c = c;
    v->confirmation = TRUE;
    v->dlg = hb_modal_new(_("确认 Snippet 目标"), &body, &foot);
    GString *msg = g_string_new(c->run ? _("粘贴并执行（追加回车）") : _("仅粘贴，不追加回车"));
    if (c->needs_confirmation)
        g_string_append_printf(msg, "\n%s", _("忙碌或未知目标可能正在运行程序，请核实后发送。"));
    g_string_append_c(msg, '\n');
    for (guint i = 0; i < c->targets->len; i++) {
        SendTarget *t = g_ptr_array_index(c->targets, i);
        const char *state = t->input.state == HB_INPUT_IDLE ? _("空闲") :
            t->input.state == HB_INPUT_BUSY ? _("忙碌") : _("状态未知");
        g_string_append_printf(msg, "\n%u. %s · %s", i + 1, t->title, state);
    }
    GtkWidget *label = gtk_label_new(msg->str); /* Host titles are plain text. */
    gtk_label_set_wrap(GTK_LABEL(label), TRUE);
    gtk_label_set_wrap_mode(GTK_LABEL(label), PANGO_WRAP_WORD_CHAR);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_widget_add_css_class(label, "hb-modal-msg");
    gtk_box_append(GTK_BOX(body), label);
    g_string_free(msg, TRUE);
    present_send_dialog(v, foot);
}

/* ---------------------------- 目标解析 + 入口 ---------------------------- */

static void send_with_ctx(SendCtx *c)
{
    const char *body = hb_obj_get_str(c->snip, "body");
    char **names = NULL, **defs = NULL;
    c->run = hb_obj_get_bool(c->snip, "run", FALSE);
    size_t nv = 0;
    if (hb_snippet_vars_checked(body ? body : "", &names, &defs, &nv) != HB_OK) {
        send_feedback(c, _("无法准备代码片段，请重试。"));
        send_ctx_free(c);
        return;
    }
    if (!nv) {
        if (names) hb_strfreev(names, nv);
        if (defs) hb_strfreev(defs, nv);
        c->text = g_strdup(body ? body : "");
        maybe_send(c);
        return;
    }
    open_var_dialog(c, names, defs, nv);
}

static gboolean capture_target(SendCtx *c, GtkWidget *page)
{
    if (!page || !HB_IS_SESSION_PAGE(page)) return FALSE;
    HbTerminal *term = hb_session_page_terminal(HB_SESSION_PAGE(page));
    hb_session *sess = term ? hb_terminal_get_session(term) : NULL;
    if (!sess || hb_terminal_offline_capture(term)) return FALSE;
    hb_input_snapshot input = hb_session_input_state(sess);
    if (!input_allowed(input.state)) return FALSE;
    SendTarget *t = g_new0(SendTarget, 1);
    g_weak_ref_init(&t->page, page);
    g_weak_ref_init(&t->terminal, term);
    t->generation = hb_terminal_input_generation(term);
    t->input = input;
    const char *title = hb_session_page_title(HB_SESSION_PAGE(page));
    t->title = g_strdup(title && *title ? title : _("终端"));
    g_ptr_array_add(c->targets, t);
    if (input.state != HB_INPUT_IDLE) c->needs_confirmation = TRUE;
    return TRUE;
}

static void send_common(GtkWidget *parent, GtkWidget *page, HbWorkspace *ws,
                        HbStore *store, const char *snippet_id, gboolean startup)
{
    GtkWidget *win = GTK_WIDGET(gtk_widget_get_root(parent));
    if (!win) return;
    SendCtx *c = g_new0(SendCtx, 1);
    g_weak_ref_init(&c->win, win);
    g_weak_ref_init(&c->route, startup ? NULL : hb_window_active_page(HB_WINDOW(win)));
    g_weak_ref_init(&c->workspace, ws);
    c->targets = g_ptr_array_new_with_free_func(target_free);
    c->store = g_object_ref(store);
    c->startup = startup;
    if (hb_vault_get(hb_store_vault(store), snippet_id, &c->snip) != HB_OK ||
        !c->snip || hb_obj_tombstone(c->snip) || g_strcmp0(hb_obj_type(c->snip), "snippet")) {
        send_feedback(c, _("代码片段不存在"));
        send_ctx_free(c);
        return;
    }
    if (!startup) c->activation = hb_window_activation_serial(HB_WINDOW(win));
    if (ws) {
        c->broadcast = hb_workspace_is_broadcast(ws);
        c->membership = hb_workspace_input_generation(ws);
        c->focus = hb_workspace_focus_generation(ws);
    }
    gboolean available = TRUE;
    if (c->broadcast) {
        g_autoptr(GPtrArray) pages = hb_workspace_pages(ws);
        for (guint i = 0; i < pages->len; i++)
            if (!capture_target(c, g_ptr_array_index(pages, i))) { available = FALSE; break; }
    } else {
        available = capture_target(c, page);
    }
    if (!available || !c->targets->len) {
        send_feedback(c, _("无法发送：没有可用目标或目标正在接收敏感输入"));
        send_ctx_free(c);
        return;
    }
    send_with_ctx(c);
}

void hb_snippet_send(GtkWidget *win, HbStore *store, const char *snippet_id)
{
    if (!HB_IS_WINDOW(win) || !store || !snippet_id) return;
    GtkWidget *content = hb_window_active_page(HB_WINDOW(win));
    HbWorkspace *ws = HB_IS_WORKSPACE(content) ? HB_WORKSPACE(content) : NULL;
    GtkWidget *page = ws ? hb_workspace_focused_page(ws) : content;
    send_common(win, page, ws, store, snippet_id, FALSE);
}

void hb_snippet_send_to_session(GtkWidget *parent, hb_session *sess,
                                HbStore *store, const char *snippet_id)
{
    if (!parent || !store || !snippet_id) return;
    HbTerminal *term = HB_IS_SESSION_PAGE(parent)
        ? hb_session_page_terminal(HB_SESSION_PAGE(parent)) : NULL;
    if (!sess || !term || hb_terminal_get_session(term) != sess) {
        hb_toast(parent, _("没有活动终端"));
        return;
    }
    send_common(parent, parent, NULL, store, snippet_id, TRUE);
}
