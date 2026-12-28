#include <harbor/platform.h>
#include "hb-keychain-view.h"
#include "hb-ssh-agent.h"
#include "hb-switch.h"
#include "hb-icons.h"
#include "hb-dialogs.h"
#include "hb-window.h"

#include <harbor/keys.h>
#include <harbor/ssh.h>
#include <harbor/vault.h>
#include <harbor/fido.h>

#include <openssl/crypto.h>
#include <sodium.h>
#include <string.h>
#include <stdio.h>
#include <glib/gi18n.h>

/* ==================================================================
 * Keychain（PRD FR-02）：表格列出密钥对象 + 生成 / 导入 / 详情 /
 * 删除-撤销 / 导出公钥。私钥本体只走 vault secret。
 *
 * key 对象字段（data-model.md）：
 *   name, kind(ed25519|ecdsa|rsa), bits, format(openssh|pem|pkcs8|pkcs12),
 *   public, fingerprint, comment, confirm, created
 *   secrets: private（私钥文本）, passphrase（可选记住的口令）
 * ================================================================== */

#define COL_TYPE_W  118
#define COL_FP_W    200
#define COL_CONF_W   84
#define COL_REF_W    76
#define COL_ACT_W    80

struct _HbKeychainView {
    GtkBox      parent;
    HbStore    *store;
    GtkWidget  *search;
    GtkWidget  *rows;        /* 数据行容器 */
    GtkWidget  *body;        /* stack: table / empty / nomatch */
    GtkWidget  *hint;
    hb_obj    **keys;        /* 当前 vault key 列表（拥有） */
    size_t      nkeys;
    guint       pending_reload;
    gulong      changed_handler;
};

G_DEFINE_TYPE(HbKeychainView, hb_keychain_view, GTK_TYPE_BOX)

/* ------------------------------ 工具 ------------------------------ */

static const char *key_type_label(hb_obj *k, char *buf, size_t n)
{
    const char *kind = hb_obj_get_str(k, "kind");
    int bits = (int)hb_obj_get_int(k, "bits", 0);
    if (!kind || !*kind) {
        g_strlcpy(buf, "—", n);
    } else if (!strcmp(kind, "ed25519")) {
        g_strlcpy(buf, "ED25519", n);
    } else if (!strcmp(kind, "ecdsa")) {
        g_snprintf(buf, n, "ECDSA P-%d", bits);
    } else if (!strcmp(kind, "rsa")) {
        g_snprintf(buf, n, bits ? "RSA %d" : "RSA", bits);
    } else {
        g_strlcpy(buf, kind, n);
    }
    return buf;
}

static const char *format_label(hb_obj *k)
{
    const char *f = hb_obj_get_str(k, "format");
    if (!f) return "openssh";
    return f;
}

static void copy_text(GtkWidget *any, const char *text)
{
    GdkClipboard *cl = gtk_widget_get_clipboard(any);
    gdk_clipboard_set_text(cl, text);
}

/* ------------------------------ 行构建 ------------------------------ */

static void on_row_copy(GtkButton *b, gpointer ud);
static void on_row_del(GtkButton *b, gpointer ud);
static void on_row_click(GtkGestureClick *g, int n, double x, double y,
                         gpointer ud);
static void open_detail(HbKeychainView *v, const char *key_id);

static GtkWidget *key_row_new(HbKeychainView *v, hb_obj *k, size_t refs)
{
    GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    GtkWidget *c1, *ic, *name, *typ, *fp, *pill, *ref, *act, *bc, *bd;
    char tbuf[32], rbuf[32];
    const char *nm = hb_obj_get_str(k, "name");
    const char *pub = hb_obj_get_str(k, "public");
    const char *fpv = hb_obj_get_str(k, "fingerprint");
    gboolean cred = !strcmp(hb_obj_type(k), "cred");
    gboolean conf = !cred && hb_obj_get_bool(k, "confirm", false);
    GtkGesture *click;

    gtk_widget_add_css_class(row, "hb-table-row");

    /* 名称列 */
    c1 = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_hexpand(c1, TRUE);
    gtk_widget_set_size_request(c1, 160, -1);
    gtk_widget_set_margin_start(c1, 14);
    ic = hb_icon_new("key", 15);
    gtk_widget_set_valign(ic, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(ic, "hb-dim");
    name = gtk_label_new(nm && *nm ? nm : _("key"));
    gtk_label_set_xalign(GTK_LABEL(name), 0);
    gtk_label_set_ellipsize(GTK_LABEL(name), PANGO_ELLIPSIZE_END);
    gtk_widget_set_valign(name, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(c1), ic);
    gtk_box_append(GTK_BOX(c1), name);
    gtk_box_append(GTK_BOX(row), c1);

    typ = gtk_label_new(cred ? _("密码凭据") : key_type_label(k, tbuf, sizeof tbuf));
    gtk_label_set_xalign(GTK_LABEL(typ), 0);
    gtk_widget_set_size_request(typ, COL_TYPE_W, -1);
    gtk_widget_set_margin_start(typ, 14);
    gtk_box_append(GTK_BOX(row), typ);

    fp = gtk_label_new(cred ? "—" : fpv && *fpv ? fpv : _("加密 · 首次使用后显示"));
    gtk_widget_add_css_class(fp, "mono");
    gtk_label_set_ellipsize(GTK_LABEL(fp), PANGO_ELLIPSIZE_MIDDLE);
    gtk_label_set_xalign(GTK_LABEL(fp), 0);
    gtk_widget_set_size_request(fp, COL_FP_W, -1);
    gtk_widget_set_margin_start(fp, 14);
    gtk_box_append(GTK_BOX(row), fp);

    /* 使用确认 pill（原型：开=绿底+圆点，关=灰底无点） */
    pill = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_add_css_class(pill, "pill");
    gtk_widget_add_css_class(pill, conf ? "on" : "off");
    gtk_widget_set_halign(pill, GTK_ALIGN_START);
    gtk_widget_set_valign(pill, GTK_ALIGN_CENTER);
    if (conf) {
        GtkWidget *dot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_add_css_class(dot, "pill-dot");
        gtk_widget_set_valign(dot, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(pill), dot);
    }
    {
        GtkWidget *pl = gtk_label_new(cred ? "—" : conf ? _("开") : _("关"));
        gtk_widget_add_css_class(pl, "pill-txt");
        gtk_box_append(GTK_BOX(pill), pl);
    }
    {
        GtkWidget *cell = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_set_size_request(cell, COL_CONF_W, -1);
        gtk_widget_set_margin_start(cell, 14);
        gtk_box_append(GTK_BOX(cell), pill);
        gtk_box_append(GTK_BOX(row), cell);
    }

    g_snprintf(rbuf, sizeof rbuf, ngettext("%d 台主机", "%d 台主机", refs), (int)refs);
    ref = gtk_label_new(rbuf);
    gtk_label_set_xalign(GTK_LABEL(ref), 0);
    gtk_widget_set_size_request(ref, COL_REF_W, -1);
    gtk_widget_set_margin_start(ref, 14);
    gtk_box_append(GTK_BOX(row), ref);

    act = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
    gtk_widget_set_size_request(act, COL_ACT_W, -1);
    gtk_widget_set_margin_start(act, 8);
    gtk_widget_set_valign(act, GTK_ALIGN_CENTER);
    bc = gtk_button_new();
    gtk_widget_add_css_class(bc, "hb-iconbtn");
    gtk_button_set_child(GTK_BUTTON(bc), hb_icon_new("copy", 13));
    gtk_widget_set_tooltip_text(bc, pub && *pub ? _("复制公钥")
                                              : _("公钥未知（加密导入）"));
    gtk_widget_set_visible(bc, !cred);
    gtk_widget_set_sensitive(bc, !cred && pub && *pub);
    g_object_set_data_full(G_OBJECT(bc), "pub",
                           g_strdup(pub ? pub : ""), g_free);
    g_object_set_data(G_OBJECT(bc), "kv", v);
    g_signal_connect(bc, "clicked", G_CALLBACK(on_row_copy), NULL);
    gtk_box_append(GTK_BOX(act), bc);
    bd = gtk_button_new();
    gtk_widget_add_css_class(bd, "hb-iconbtn");
    gtk_widget_add_css_class(bd, "del");
    gtk_button_set_child(GTK_BUTTON(bd), hb_icon_new("trash", 13));
    gtk_widget_set_tooltip_text(bd, cred ? _("删除密码凭据") : _("删除密钥"));
    g_object_set_data_full(G_OBJECT(bd), "kid",
                           g_strdup(hb_obj_id(k)), g_free);
    g_signal_connect_object(bd, "clicked", G_CALLBACK(on_row_del), v, 0);
    gtk_box_append(GTK_BOX(act), bd);
    gtk_box_append(GTK_BOX(row), act);

    /* 单击行 → 详情 */
    click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click),
                                  GDK_BUTTON_PRIMARY);
    g_object_set_data_full(G_OBJECT(row), "kid",
                           g_strdup(hb_obj_id(k)), g_free);
    g_signal_connect_object(click, "released", G_CALLBACK(on_row_click), v, 0);
    gtk_widget_add_controller(row, GTK_EVENT_CONTROLLER(click));

    return row;
}

static void on_row_copy(GtkButton *b, gpointer ud)
{
    const char *pub = g_object_get_data(G_OBJECT(b), "pub");
    (void)ud;
    if (pub && *pub) {
        copy_text(GTK_WIDGET(b), pub);
        hb_toast(GTK_WIDGET(b), _("公钥已复制"));
    }
}

static void on_row_click(GtkGestureClick *g, int n, double x, double y,
                         gpointer ud)
{
    GtkWidget *row = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(g));
    if (!row) return;
    const char *kid = g_object_get_data(G_OBJECT(row), "kid");
    HbKeychainView *v = ud;
    (void)n; (void)x; (void)y;
    if (kid && v)
        open_detail(v, kid);
}

/* ------------------------------ reload ------------------------------ */

static gboolean key_matches(hb_obj *k, const char *needle)
{
    char *hay, *hit;
    gboolean ok;
    if (!needle || !*needle) return TRUE;
    hay = g_strjoin(" ",
        hb_obj_get_str(k, "name") ?: "",
        hb_obj_get_str(k, "kind") ?: "",
        hb_obj_get_str(k, "fingerprint") ?: "",
        hb_obj_get_str(k, "comment") ?: "", NULL);
    hit = g_utf8_casefold(hay, -1);
    ok = strstr(hit, needle) != NULL;
    g_free(hay); g_free(hit);
    return ok;
}

static GHashTable *credential_counts(HbStore *store)
{
    GHashTable *counts = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    size_t n = 0;
    hb_obj **hosts = hb_store_list(store, "host", &n);
    for (size_t i = 0; i < n; i++) {
        const char *id = hb_obj_get_str(hosts[i], "cred_id");
        if (!id || !*id) continue;
        guint count = GPOINTER_TO_UINT(g_hash_table_lookup(counts, id));
        g_hash_table_replace(counts, g_strdup(id), GUINT_TO_POINTER(count + 1));
    }
    hb_obj_list_free(hosts, n);
    return counts;
}

static void reload(HbKeychainView *v)
{
    hb_vault *vault = hb_store_vault(v->store);
    const char *q = gtk_editable_get_text(GTK_EDITABLE(v->search));
    char *needle = g_utf8_casefold(q ? q : "", -1);
    size_t i, shown = 0;
    GtkWidget *ch;

    while ((ch = gtk_widget_get_first_child(v->rows)))
        gtk_widget_unparent(ch);
    if (v->keys) {
        hb_obj_list_free(v->keys, v->nkeys);
        v->keys = NULL;
    }
    v->keys = hb_store_list(v->store, "key", &v->nkeys);

    for (i = 0; i < v->nkeys; i++) {
        if (!key_matches(v->keys[i], needle))
            continue;
        gtk_box_append(GTK_BOX(v->rows),
            key_row_new(v, v->keys[i],
                hb_vault_key_ref_count(vault, hb_obj_id(v->keys[i]))));
        shown++;
    }
    size_t ncred = 0;
    hb_obj **creds = hb_store_list(v->store, "cred", &ncred);
    if (ncred) {
        g_autoptr(GHashTable) counts = credential_counts(v->store);
        for (i = 0; i < ncred; i++) {
            if (!key_matches(creds[i], needle)) continue;
            guint refs = GPOINTER_TO_UINT(g_hash_table_lookup(counts, hb_obj_id(creds[i])));
            gtk_box_append(GTK_BOX(v->rows), key_row_new(v, creds[i], refs));
            shown++;
        }
    }
    hb_obj_list_free(creds, ncred);
    g_free(needle);

    if (!v->nkeys && !ncred)
        gtk_stack_set_visible_child_name(GTK_STACK(v->body), "empty");
    else if (shown == 0)
        gtk_stack_set_visible_child_name(GTK_STACK(v->body), "nomatch");
    else
        gtk_stack_set_visible_child_name(GTK_STACK(v->body), "table");
}

static gboolean reload_idle(gpointer ud)
{
    HbKeychainView *v = ud;
    v->pending_reload = 0;
    reload(v);
    return G_SOURCE_REMOVE;
}

static void on_store_changed(HbStore *st, const char *type, const char *id,
                             gpointer ud)
{
    HbKeychainView *v = ud;
    (void)st; (void)id;
    if (strcmp(type, "key") && strcmp(type, "cred") && strcmp(type, "host")) return;
    if (!v->pending_reload)
        v->pending_reload = g_idle_add(reload_idle, v);
}

static void on_search(GtkSearchEntry *e, gpointer ud)
{
    (void)e;
    reload((HbKeychainView *)ud);
}

/* ------------------------------ 删除 + 撤销 ------------------------------ */

typedef struct {
    HbStore    *store;
    char       *key_id;
    hb_key_ref *refs;
    size_t      nrefs;
    gboolean credential;
} KeyUndo;

static void key_undo_cb(gpointer ud)
{
    KeyUndo *u = ud;
    hb_vault *vault = hb_store_vault(u->store);
    if (u->credential)
        hb_vault_undo_credential_cascade(vault, u->key_id, u->refs, u->nrefs);
    else
        hb_vault_undo_key_cascade(vault, u->key_id, u->refs, u->nrefs);
}
static void key_undo_free(gpointer ud)
{
    KeyUndo *u = ud;
    hb_key_refs_free(u->refs, u->nrefs);
    g_free(u->key_id);
    g_free(u);
}

typedef struct {
    HbKeychainView *v;
    char *key_id;
    char *name;
    gboolean credential;
} DelCtx;

static void del_done(gboolean ok, gpointer ud)
{
    DelCtx *d = ud;
    hb_vault *vault;
    KeyUndo *u;
    char *msg;

    if (!ok) {
        g_object_unref(d->v); g_free(d->key_id); g_free(d->name); g_free(d);
        return;
    }
    vault = hb_store_vault(d->v->store);
    u = g_new0(KeyUndo, 1);
    u->store = d->v->store;
    u->key_id = g_strdup(d->key_id);
    u->credential = d->credential;
    hb_err result = d->credential
        ? hb_vault_delete_credential_cascade(vault, d->key_id, &u->refs, &u->nrefs)
        : hb_vault_delete_key_cascade(vault, d->key_id, &u->refs, &u->nrefs);
    if (result != HB_OK) {
        hb_toast(GTK_WIDGET(d->v), d->credential ? _("删除密码凭据失败") : _("删除密钥失败"));
        key_undo_free(u);
    } else {
        msg = g_strdup_printf(d->credential ? _("已删除密码凭据 %s") : _("已删除密钥 %s"), d->name);
        hb_toast_undo_destroy(GTK_WIDGET(d->v), msg,
                              key_undo_cb, key_undo_free, u);
        g_free(msg);
    }
    g_object_unref(d->v); g_free(d->key_id); g_free(d->name); g_free(d);
}

static void delete_key(HbKeychainView *v, const char *key_id)
{
    hb_vault *vault = hb_store_vault(v->store);
    hb_obj *k = NULL;
    DelCtx *d;
    char *mk;
    const char *nm = "key";
    size_t refs = 0;

    if (hb_vault_get(vault, key_id, &k) != HB_OK || !k || hb_obj_tombstone(k)) {
        hb_obj_free(k);
        return;
    }
    gboolean credential = !strcmp(hb_obj_type(k), "cred");
    const char *s = hb_obj_get_str(k, "name");
    if (s && *s) nm = s;
    if (credential) {
        g_autoptr(GHashTable) counts = credential_counts(v->store);
        refs = GPOINTER_TO_UINT(g_hash_table_lookup(counts, key_id));
    } else {
        refs = hb_vault_key_ref_count(vault, key_id);
    }
    {
        GString *g = g_string_new(NULL);
        char *esc = g_markup_escape_text(nm ? nm : "key", -1);
        g_string_append_printf(g, _("确定删除 <b>%s</b>？"), esc);
        g_free(esc);
        if (refs)
            g_string_append_printf(g,
                credential ? _("有 %d 台主机引用此凭据，删除后将改为每次连接时输入密码。") :
                _("有 %d 台主机引用此密钥，删除后这些主机将改为自动认证。"),
                (int)refs);
        g_string_append(g, _("删除后 9 秒内可撤销。"));
        mk = g_strdup(g->str);
        g_string_free(g, TRUE);
    }
    d = g_new0(DelCtx, 1);
    d->v = g_object_ref(v);
    d->key_id = g_strdup(key_id);
    d->name = g_strdup(nm);
    d->credential = credential;
    hb_dialog_confirm(GTK_WIDGET(v), credential ? _("删除密码凭据") : _("删除密钥"), mk, _("删除"), TRUE,
                      del_done, d);
    g_free(mk);
    if (k) hb_obj_free(k);
}

static void on_row_del(GtkButton *b, gpointer ud)
{
    const char *kid = g_object_get_data(G_OBJECT(b), "kid");
    HbKeychainView *v = ud;
    if (kid && v)
        delete_key(v, kid);
}

/* ------------------------------ 生成 ------------------------------ */

static const struct {
    const char *label, *defname;
    hb_key_type type; int rsa_bits;
} kTypes[] = {
    { "Ed25519",     "id_ed25519",    HB_KEY_ED25519,    0    },
    { "ECDSA P-256", "id_ecdsa_p256", HB_KEY_ECDSA_P256, 0    },
    { "ECDSA P-384", "id_ecdsa_p384", HB_KEY_ECDSA_P384, 0    },
    { "ECDSA P-521", "id_ecdsa_p521", HB_KEY_ECDSA_P521, 0    },
    { "RSA 3072",    "id_rsa_3072",   HB_KEY_RSA,        3072 },
    { "RSA 4096",    "id_rsa_4096",   HB_KEY_RSA,        4096 },
};
#define N_TYPES (sizeof(kTypes) / sizeof(kTypes[0]))

#ifdef HAVE_FIDO2
typedef struct {
    GPtrArray *devices;
    GtkWidget *name_e, *comment_e, *device_dd, *pin_e, *error;
    AdwDialog *dlg;
    GtkWidget *parent;
    HbStore *store;
    char *result_id;
    gboolean cancelled, busy;
} FidoDialog;

typedef struct {
    hb_key_info info;
    hb_err err;
    char *error;
    char *path, *pin, *comment;
} FidoWork;

static void fido_dialog_free(FidoDialog *d)
{
    g_ptr_array_unref(d->devices);
    g_clear_object(&d->store);
    g_free(d->result_id);
    g_free(d);
}

static void fido_device_free(gpointer data)
{
    hb_fido_device *dev = data;
    if (!dev) return;
    g_free(dev->path); g_free(dev->name); g_free(dev);
}

static void fido_work_free(FidoWork *w)
{
    hb_key_info_clear(&w->info);
    if (w->pin) sodium_memzero(w->pin, strlen(w->pin));
    g_free(w->pin); g_free(w->path); g_free(w->comment); g_free(w->error); g_free(w);
}

static void fido_thread(GTask *task, gpointer src, gpointer data, GCancellable *cancel)
{
    FidoWork *w = data;
    (void)task; (void)src; (void)cancel;
    w->err = hb_fido_generate(w->path, w->pin, w->comment, &w->info, &w->error);
}

static void fido_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    FidoDialog *d = ud;
    FidoWork *w = g_task_get_task_data(G_TASK(res));
    g_autoptr(AdwDialog) worker_dialog = d->dlg; /* worker reference */
    (void)src;
    d->busy = FALSE;
    if (!d->cancelled)
        gtk_widget_set_sensitive(GTK_WIDGET(d->dlg), TRUE);
    if (!d->cancelled)
        gtk_editable_set_text(GTK_EDITABLE(d->pin_e), "");
    if (d->cancelled) {
        fido_work_free(w);
        fido_dialog_free(d);
        return;
    }
    if (w->err == HB_OK) {
        hb_obj *o = hb_obj_new("key");
        const char *name = gtk_editable_get_text(GTK_EDITABLE(d->name_e));
        hb_obj_set_str(o, "name", name && *name ? name : "security-key");
        hb_obj_set_str(o, "kind", w->info.kind);
        hb_obj_set_int(o, "bits", w->info.bits);
        hb_obj_set_str(o, "public", w->info.public_line);
        hb_obj_set_str(o, "fingerprint", w->info.fingerprint);
        hb_obj_set_str(o, "comment", w->info.comment);
        hb_obj_set_str(o, "format", "openssh");
        hb_obj_set_int(o, "created", g_get_real_time() / 1000);
        hb_err save_err = hb_vault_create_key(hb_store_vault(d->store), o,
                                               w->info.private_text, NULL);
        if (save_err == HB_OK) {
            d->result_id = g_strdup(hb_obj_id(o));
            gtk_label_set_text(GTK_LABEL(d->error), _("安全密钥已加密保存"));
            gtk_widget_add_css_class(d->error, "hb-green");
        } else {
            gtk_label_set_text(GTK_LABEL(d->error), _("无法保存安全密钥，请重试"));
            gtk_widget_set_visible(d->error, TRUE);
        }
        hb_obj_free(o);
        if (save_err == HB_OK)
            adw_dialog_close(d->dlg);
    } else if (!d->cancelled) {
        gtk_widget_set_sensitive(GTK_WIDGET(d->dlg), TRUE);
        gtk_label_set_text(GTK_LABEL(d->error), w->error ? w->error : _("FIDO2 生成失败，请确认设备和权限"));
        gtk_widget_set_visible(d->error, TRUE);
    }
    fido_work_free(w);
}

static void fido_generate_clicked(GtkButton *b, gpointer ud)
{
    FidoDialog *d = ud;
    guint idx = gtk_drop_down_get_selected(GTK_DROP_DOWN(d->device_dd));
    FidoWork *w;
    GTask *task;
    (void)b;
    if (d->busy || d->cancelled || idx >= d->devices->len) return;
    hb_fido_device *dev = g_ptr_array_index(d->devices, idx);
    w = g_new0(FidoWork, 1);
    w->path = g_strdup(dev->path);
    w->pin = g_strdup(gtk_editable_get_text(GTK_EDITABLE(d->pin_e)));
    w->comment = g_strdup(gtk_editable_get_text(GTK_EDITABLE(d->comment_e)));
    d->busy = TRUE;
    gtk_widget_set_sensitive(GTK_WIDGET(d->dlg), FALSE);
    g_object_ref(d->dlg); /* keep widgets alive until completion */
    task = g_task_new(NULL, NULL, fido_done, d);
    g_task_set_task_data(task, w, NULL);
    g_task_run_in_thread(task, fido_thread);
    g_object_unref(task);
}

static void fido_closed(AdwDialog *dlg, gpointer ud)
{
    FidoDialog *d = ud;
    (void)dlg;
    d->cancelled = TRUE;
    if (!d->busy) fido_dialog_free(d);
}

static void fido_dialog_open(GtkButton *button, gpointer ud)
{
    GtkWidget *parent = GTK_WIDGET(button);
    HbStore *st = HB_KEYCHAIN_VIEW(ud)->store;
    hb_fido_device *devices = NULL;
    size_t n = 0;
    hb_err e = hb_fido_devices(&devices, &n);
    if (e != HB_OK || !n) {
        hb_toast(parent, _("未发现可用 FIDO2 设备。检查 USB/HIDRAW 连接及 udev 权限后重试。"));
        hb_fido_devices_free(devices, n);
        return;
    }
    FidoDialog *d = g_new0(FidoDialog, 1);
    GtkWidget *body, *foot, *l, *row, *ok, *cancel;
    d->devices = g_ptr_array_new_with_free_func(fido_device_free);
    /* Keep each path/name in GTK-owned objects; release the C list after copying. */
    for (size_t i = 0; i < n; i++) {
        hb_fido_device *copy = g_new0(hb_fido_device, 1);
        copy->path = g_strdup(devices[i].path); copy->name = g_strdup(devices[i].name);
        g_ptr_array_add(d->devices, copy);
    }
    hb_fido_devices_free(devices, n);
    d->store = g_object_ref(st); d->parent = parent;
    d->dlg = hb_modal_new(_("生成 FIDO2 SSH 密钥"), &body, &foot);
    l = gtk_label_new(_("触碰安全密钥以创建 sk-ssh-ed25519@openssh.com 凭据。私钥句柄加密保存在保险库中。"));
    gtk_label_set_wrap(GTK_LABEL(l), TRUE); gtk_label_set_xalign(GTK_LABEL(l), 0); gtk_box_append(GTK_BOX(body), l);
    d->name_e = gtk_entry_new(); gtk_entry_set_placeholder_text(GTK_ENTRY(d->name_e), _("密钥名称")); gtk_box_append(GTK_BOX(body), d->name_e);
    d->comment_e = gtk_entry_new(); gtk_entry_set_placeholder_text(GTK_ENTRY(d->comment_e), _("注释")); gtk_box_append(GTK_BOX(body), d->comment_e);
    const char **labels = g_new0(const char *, n + 1);
    for (size_t i = 0; i < n; i++) labels[i] = ((hb_fido_device *)g_ptr_array_index(d->devices, i))->name;
    d->device_dd = gtk_drop_down_new_from_strings(labels); g_free(labels); gtk_box_append(GTK_BOX(body), d->device_dd);
    d->pin_e = gtk_password_entry_new(); gtk_password_entry_set_show_peek_icon(GTK_PASSWORD_ENTRY(d->pin_e), TRUE); g_object_set(d->pin_e, "placeholder-text", _("PIN（若设备要求；仅本次使用）"), NULL); gtk_box_append(GTK_BOX(body), d->pin_e);
    d->error = gtk_label_new(""); gtk_label_set_xalign(GTK_LABEL(d->error), 0); gtk_widget_add_css_class(d->error, "hb-red"); gtk_widget_set_visible(d->error, FALSE); gtk_box_append(GTK_BOX(body), d->error);
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8); gtk_widget_set_halign(row, GTK_ALIGN_END);
    cancel = gtk_button_new_with_label(_("取消")); ok = gtk_button_new_with_label(_("生成并保存")); gtk_widget_add_css_class(cancel, "hb-btn"); gtk_widget_add_css_class(ok, "hb-btn"); gtk_widget_add_css_class(ok, "primary");
    g_signal_connect_swapped(cancel, "clicked", G_CALLBACK(adw_dialog_close), d->dlg); g_signal_connect(ok, "clicked", G_CALLBACK(fido_generate_clicked), d); gtk_box_append(GTK_BOX(row), cancel); gtk_box_append(GTK_BOX(row), ok); gtk_box_append(GTK_BOX(foot), row);
    g_signal_connect(d->dlg, "closed", G_CALLBACK(fido_closed), d); adw_dialog_present(d->dlg, parent);
}
#endif

typedef struct {
    HbStore           *st;
    AdwDialog         *dlg;
    GtkWidget         *name_e, *type_dd, *comment_e, *confirm_sw;
    GtkWidget         *gen_btn, *spin, *err_l;
    hb_keychain_gen_cb cb;
    gpointer           ud;
    guint              prev_type;
    gboolean           busy, cancelled;
    char              *result_id;
} GenDlg;

typedef struct {
    hb_key_type  t;
    int          rsa_bits;
    char        *comment;
    hb_key_info  info;
    hb_err       err;
} GenWork;

static void gen_thread(GTask *task, gpointer src, gpointer data,
                       GCancellable *c)
{
    GenWork *w = data;
    (void)task; (void)src; (void)c;
    w->err = hb_key_generate(w->t, w->rsa_bits, w->comment, &w->info);
}

static void pub_copy_cb(gpointer ud)
{
    /* ud = strdup 的 public_line（toast dismiss 时 g_free） */
    GdkClipboard *cl = gdk_display_get_clipboard(gdk_display_get_default());
    gdk_clipboard_set_text(cl, ud);
}

static void gen_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    GenDlg *d = ud;
    GenWork *w = g_task_get_task_data(G_TASK(res));
    g_autoptr(AdwDialog) worker_dialog = d->dlg;
    hb_vault *v;
    hb_obj *o;
    const char *nm;
    char *toast;
    (void)src;

    d->busy = FALSE;
    if (d->cancelled) {             /* 对话框已关 → 丢弃结果 */
        if (w)
            hb_key_info_clear(&w->info);
        g_free(w ? w->comment : NULL);
        g_free(w);
        g_free(d->result_id);
        g_clear_object(&d->st);
        g_free(d);
        return;
    }
    gtk_widget_set_sensitive(GTK_WIDGET(d->dlg), TRUE);
    gtk_widget_set_visible(d->spin, FALSE);
    gtk_spinner_stop(GTK_SPINNER(d->spin));
    gtk_widget_set_sensitive(d->gen_btn, TRUE);

    if (!w || w->err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(d->err_l),
            _("生成失败，请重试"));
        gtk_widget_set_visible(d->err_l, TRUE);
        if (w) { hb_key_info_clear(&w->info); g_free(w->comment); g_free(w); }
        return;
    }

    v = hb_store_vault(d->st);
    o = hb_obj_new("key");
    nm = gtk_editable_get_text(GTK_EDITABLE(d->name_e));
    hb_obj_set_str(o, "name", nm && *nm ? nm : "key");
    hb_obj_set_str(o, "kind", w->info.kind);
    hb_obj_set_int(o, "bits", w->info.bits);
    hb_obj_set_str(o, "public", w->info.public_line);
    hb_obj_set_str(o, "fingerprint", w->info.fingerprint);
    hb_obj_set_str(o, "comment", w->info.comment);
    hb_obj_set_bool(o, "confirm",
        gtk_switch_get_active(GTK_SWITCH(d->confirm_sw)));
    hb_obj_set_str(o, "format", "openssh");
    hb_obj_set_int(o, "created", g_get_real_time() / 1000);
    hb_err save_err = hb_vault_create_key(v, o, w->info.private_text, NULL);
    if (save_err != HB_OK) {
        hb_obj_free(o);
        gtk_label_set_text(GTK_LABEL(d->err_l),
            _("无法保存 SSH 密钥，请解锁保险库并重试"));
        gtk_widget_set_visible(d->err_l, TRUE);
        hb_key_info_clear(&w->info);
        g_free(w->comment);
        g_free(w);
        return;
    }
    d->result_id = g_strdup(hb_obj_id(o));
    hb_obj_free(o);

    toast = g_strdup_printf(_("已生成 %s"),
                            nm && *nm ? nm : "key");
    {
        GtkWidget *any = GTK_WIDGET(d->dlg);
        /* toast action 带 destroy：pub strdup 在 dismiss 后释放 */
        GtkRoot *root = gtk_widget_get_root(any);
        HbWindow *w2 = HB_IS_WINDOW(root) ? HB_WINDOW(root) : NULL;
        if (w2)
            hb_window_toast_action2(w2, toast, _("复制公钥"), 6,
                (GCallback)pub_copy_cb, g_free,
                g_strdup(w->info.public_line));
        else
            hb_toast(any, toast);
    }
    g_free(toast);

    hb_key_info_clear(&w->info);    /* private_text 进锁页并擦除 */
    g_free(w->comment);
    g_free(w);
    adw_dialog_close(d->dlg);
}

static void gen_start(GtkButton *b, gpointer ud)
{
    GenDlg *d = ud;
    GTask *task;
    GenWork *w;
    guint ti = gtk_drop_down_get_selected(GTK_DROP_DOWN(d->type_dd));
    (void)b;
    if (d->busy || ti >= N_TYPES) return;
    w = g_new0(GenWork, 1);
    w->t = kTypes[ti].type;
    w->rsa_bits = kTypes[ti].rsa_bits;
    w->comment = g_strdup(gtk_editable_get_text(
        GTK_EDITABLE(d->comment_e)));
    d->busy = TRUE;
    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_widget_set_sensitive(d->gen_btn, FALSE);
    gtk_widget_set_sensitive(GTK_WIDGET(d->dlg), FALSE);
    gtk_widget_set_visible(d->spin, TRUE);
    gtk_spinner_start(GTK_SPINNER(d->spin));
    /* RSA 4096 可能要几秒 → 线程里跑；dialog widget ref 保活到 done */
    g_object_ref(d->dlg);
    task = g_task_new(NULL, NULL, gen_done, d);
    g_task_set_task_data(task, w, NULL);
    g_task_run_in_thread(task, gen_thread);
    g_object_unref(task);
}

static void gen_closed(AdwDialog *dlg, gpointer ud)
{
    GenDlg *d = ud;
    (void)dlg;
    if (d->busy) {
        /* 生成中关闭：结果丢弃，cb 报 NULL；GenDlg 由 gen_done 释放 */
        d->cancelled = TRUE;
        if (d->cb) d->cb(NULL, d->ud);
        return;
    }
    if (d->cb) d->cb(d->result_id, d->ud);
    g_free(d->result_id);
    g_clear_object(&d->st);
    g_free(d);
}

static void gen_type_sel(GtkDropDown *dd, GParamSpec *ps, gpointer ud)
{
    GenDlg *d = ud;
    guint ti = gtk_drop_down_get_selected(dd);
    const char *cur;
    (void)ps;
    if (ti >= N_TYPES || d->prev_type >= N_TYPES) {
        d->prev_type = ti;
        return;
    }
    /* 名称还挂着上一类型的默认 → 跟随改名 */
    cur = gtk_editable_get_text(GTK_EDITABLE(d->name_e));
    if (!strcmp(cur, kTypes[d->prev_type].defname))
        gtk_editable_set_text(GTK_EDITABLE(d->name_e),
                              kTypes[ti].defname);
    d->prev_type = ti;
}

void hb_keychain_generate_dialog(GtkWidget *parent, HbStore *st,
                                 hb_keychain_gen_cb done_cb, gpointer ud)
{
    GenDlg *d = g_new0(GenDlg, 1);
    GtkWidget *body, *foot, *l, *row, *swr, *f;
    GtkRoot *root = gtk_widget_get_root(parent);
    char *defcomment;
    const char *labels[N_TYPES + 1];
    size_t i;

    d->st = g_object_ref(st);
    d->cb = done_cb;
    d->ud = ud;
    d->dlg = hb_modal_new(_("新建密钥"), &body, &foot);

    /* 名称 */
    l = gtk_label_new(_("名称"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    d->name_e = gtk_entry_new();
    gtk_editable_set_text(GTK_EDITABLE(d->name_e), kTypes[0].defname);
    gtk_box_append(GTK_BOX(body), d->name_e);

    /* 类型 */
    l = gtk_label_new(_("类型"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    for (i = 0; i < N_TYPES; i++) labels[i] = kTypes[i].label;
    labels[N_TYPES] = NULL;
    d->type_dd = gtk_drop_down_new_from_strings(
        (const char *const *)labels);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(d->type_dd), 0);
    g_signal_connect(d->type_dd, "notify::selected",
                     G_CALLBACK(gen_type_sel), d);
    gtk_box_append(GTK_BOX(body), d->type_dd);

    /* 注释 */
    l = gtk_label_new(_("注释"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    d->comment_e = gtk_entry_new();
    defcomment = g_strdup_printf("%s@%s", g_get_user_name(),
                                 g_get_host_name());
    gtk_editable_set_text(GTK_EDITABLE(d->comment_e), defcomment);
    g_free(defcomment);
    gtk_box_append(GTK_BOX(body), d->comment_e);

    /* 使用前确认 */
    swr = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    {
        GtkWidget *col = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
        GtkWidget *t = gtk_label_new(_("使用前确认"));
        GtkWidget *s = gtk_label_new(_("每次用此密钥签名前先弹确认框"));
        gtk_label_set_xalign(GTK_LABEL(t), 0);
        gtk_label_set_xalign(GTK_LABEL(s), 0);
        gtk_widget_add_css_class(s, "hb-dim");
        gtk_widget_set_hexpand(col, TRUE);
        gtk_box_append(GTK_BOX(col), t);
        gtk_box_append(GTK_BOX(col), s);
        gtk_box_append(GTK_BOX(swr), col);
    }
    d->confirm_sw = hb_switch_new();
    gtk_widget_set_valign(d->confirm_sw, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(swr), d->confirm_sw);
    gtk_widget_add_css_class(swr, "check-row");
    gtk_box_append(GTK_BOX(body), swr);

    /* 错误行 */
    d->err_l = gtk_label_new("");
    gtk_widget_add_css_class(d->err_l, "hb-red");
    gtk_label_set_xalign(GTK_LABEL(d->err_l), 0);
    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_box_append(GTK_BOX(body), d->err_l);

    /* footer：spinner + 取消 + 生成 */
    f = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(f, "hb-modal-footer");
    gtk_widget_set_halign(f, GTK_ALIGN_END);
    gtk_widget_set_margin_start(f, 20);
    gtk_widget_set_margin_end(f, 20);
    gtk_widget_set_margin_top(f, 4);
    gtk_widget_set_margin_bottom(f, 16);
    d->spin = gtk_spinner_new();
    gtk_widget_set_visible(d->spin, FALSE);
    gtk_box_append(GTK_BOX(f), d->spin);
    {
        GtkWidget *c = gtk_button_new_with_label(_("取消"));
        gtk_widget_add_css_class(c, "hb-btn");
        g_signal_connect_swapped(c, "clicked",
            G_CALLBACK(adw_dialog_close), d->dlg);
        gtk_box_append(GTK_BOX(f), c);
    }
    d->gen_btn = gtk_button_new_with_label(_("生成"));
    gtk_widget_add_css_class(d->gen_btn, "hb-btn");
    gtk_widget_add_css_class(d->gen_btn, "primary");
    g_signal_connect(d->gen_btn, "clicked", G_CALLBACK(gen_start), d);
    gtk_box_append(GTK_BOX(f), d->gen_btn);
    gtk_box_append(GTK_BOX(foot), f);
    row = NULL; (void)row;

    g_signal_connect(d->dlg, "closed", G_CALLBACK(gen_closed), d);
    adw_dialog_present(d->dlg,
                       GTK_IS_WIDGET(root) ? GTK_WIDGET(root) : NULL);
}

/* ------------------------------ 导入 ------------------------------ */

static const char *fmt_str(hb_key_format f)
{
    switch (f) {
    case HB_KEYFMT_PEM:    return "pem";
    case HB_KEYFMT_PKCS8:  return "pkcs8";
    case HB_KEYFMT_PKCS12: return "pkcs12";
    default:               return "openssh";
    }
}

typedef struct {
    HbStore     *st;
    AdwDialog   *dlg;
    GtkWidget   *name_e;
    GtkTextBuffer *buf;
    GtkWidget   *info_l;       /* 识别到的信息 */
    GtkWidget   *pw_row;       /* 口令行（PasswordEntry+remember） */
    GtkWidget   *pw_e, *pw_rem;
    GtkWidget   *pw_note;
    GtkWidget   *pw_err;
    GtkWidget   *err_l;        /* 非私钥/重复 提示 */
    GtkWidget   *imp_btn;
    char        *src;          /* 当前源数据（拥有） */
    size_t       src_len;
    char        *src_path;
    hb_key_info  info;
    hb_err       info_err;
    gboolean     have_src;
    gboolean     inspecting;
    gboolean     closed, picking;
    guint        refs;         /* dialog + outstanding file chooser */
    GCancellable *fcancel;    /* 文件选择器：关对话框时取消，防 use-after-free */
} ImpDlg;

static void imp_clear_src(ImpDlg *d)
{
    if (d->src) {
        OPENSSL_cleanse(d->src, d->src_len);
        g_free(d->src);
    }
    d->src = NULL;
    d->src_len = 0;
    d->have_src = FALSE;
    g_clear_pointer(&d->src_path, g_free);
    hb_key_info_clear(&d->info);
    d->info_err = HB_ERR_INVALID;
}

static void imp_unref(ImpDlg *d)
{
    if (--d->refs) return;
    g_clear_object(&d->fcancel);
    g_clear_object(&d->st);
    g_free(d);
}

static void imp_refresh(ImpDlg *d)
{
    const char *pw;
    char *desc = NULL, *mk = NULL;
    gboolean need_pw = FALSE, dup = FALSE;
    hb_obj **ks = NULL;
    size_t n = 0, i;

    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_widget_set_visible(d->pw_err, FALSE);
    gtk_label_set_text(GTK_LABEL(d->info_l), "");
    gtk_widget_set_sensitive(d->imp_btn, FALSE);
    d->info_err = HB_ERR_INVALID;
    if (!d->have_src) {
        gtk_widget_set_visible(d->pw_row, FALSE);
        return;
    }

    pw = gtk_editable_get_text(GTK_EDITABLE(d->pw_e));
    hb_key_info_clear(&d->info);
    d->info_err = hb_key_inspect((const unsigned char *)d->src, d->src_len,
                                 pw && *pw ? pw : NULL, &d->info);

    if (d->info_err == HB_ERR_PASSPHRASE) {
        /* info 在 PASSPHRASE 下无有效 format；DER 总以 0x30 SEQUENCE 开头 */
        gboolean is_der = d->src_len > 0 &&
                          (unsigned char)d->src[0] == 0x30;
        if (pw && *pw) {
            gtk_label_set_text(GTK_LABEL(d->pw_err), _("口令错误"));
            gtk_widget_set_visible(d->pw_err, TRUE);
        }
        gtk_widget_set_visible(d->pw_row, TRUE);
        gtk_label_set_text(GTK_LABEL(d->pw_note),
            is_der ? _("PKCS#12 密码（必需）") : _("私钥口令"));
        gtk_label_set_text(GTK_LABEL(d->info_l),
            _("已识别为加密私钥 —— 请输入口令"));
        gtk_widget_set_visible(d->pw_row, TRUE);
        return;
    }
    if (d->info_err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(d->err_l),
            _("不是受支持的私钥（OpenSSH / PEM / PKCS#8 / PKCS#12）"));
        gtk_widget_set_visible(d->err_l, TRUE);
        gtk_widget_set_visible(d->pw_row, FALSE);
        return;
    }

    /* 识别成功 */
    {
        const char *kind = d->info.kind ? d->info.kind : "?";
        char tb[48];
        if (d->info.bits)
            g_snprintf(tb, sizeof tb, "%s %d%s · %s", kind, d->info.bits,
                       d->info.encrypted ? _("（加密）") : "",
                       fmt_str(d->info.format));
        else
            g_snprintf(tb, sizeof tb, "%s%s · %s", kind,
                       d->info.encrypted ? _("（加密）") : "",
                       fmt_str(d->info.format));
        desc = g_strdup(tb);
    }
    if (d->info.fingerprint) {
        mk = g_strdup_printf(_("%s\n指纹 %s"), desc, d->info.fingerprint);
        g_free(desc);
        desc = mk;
    } else if (d->info.encrypted) {
        mk = g_strdup_printf(_("%s\n指纹首次使用后显示"), desc);
        g_free(desc);
        desc = mk;
    }
    gtk_label_set_text(GTK_LABEL(d->info_l), desc);
    g_free(desc);

    need_pw = d->info.encrypted || d->info.format == HB_KEYFMT_PKCS12;
    gtk_widget_set_visible(d->pw_row, need_pw);
    if (need_pw) {
        gtk_label_set_text(GTK_LABEL(d->pw_note),
            d->info.format == HB_KEYFMT_PKCS12
                ? _("PKCS#12 密码（必需）")
                : _("可留空，首次连接时询问"));
    }

    /* 重复检测：同指纹 */
    if (d->info.fingerprint) {
        ks = hb_store_list(d->st, "key", &n);
        for (i = 0; i < n; i++) {
            const char *fp = hb_obj_get_str(ks[i], "fingerprint");
            if (fp && *fp && !strcmp(fp, d->info.fingerprint)) {
                const char *onm = hb_obj_get_str(ks[i], "name");
                char *t = g_strdup_printf(_("该密钥已存在：%s"),
                                          onm && *onm ? onm : "key");
                gtk_label_set_text(GTK_LABEL(d->err_l), t);
                g_free(t);
                gtk_widget_set_visible(d->err_l, TRUE);
                dup = TRUE;
                break;
            }
        }
        if (ks) hb_obj_list_free(ks, n);
    }
    /* PKCS12 必须口令正确后才到这里；encrypted 无 public 也允许导入 */
    gtk_widget_set_sensitive(d->imp_btn, !dup);
}

static void imp_text_changed(GtkTextBuffer *b, gpointer ud)
{
    ImpDlg *d = ud;
    GtkTextIter s, e;
    char *t;
    (void)b;
    if (d->inspecting) return;
    gtk_text_buffer_get_bounds(d->buf, &s, &e);
    t = gtk_text_buffer_get_text(d->buf, &s, &e, FALSE);
    imp_clear_src(d);
    if (t && *t) {
        d->src = t;
        d->src_len = strlen(t);
        d->have_src = TRUE;
        if (!*gtk_editable_get_text(GTK_EDITABLE(d->name_e)))
            gtk_editable_set_text(GTK_EDITABLE(d->name_e), "imported-key");
    } else {
        g_free(t);
    }
    imp_refresh(d);
}

static void imp_pw_changed(GtkEditable *e, gpointer ud)
{ (void)e; imp_refresh((ImpDlg *)ud); }

static void imp_file_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    ImpDlg *d = ud;
    GFile *gf = gtk_file_dialog_open_finish(GTK_FILE_DIALOG(src),
                                            res, NULL);
    char *data = NULL;
    gsize len = 0;
    GFileInfo *fi;
    gboolean ok;
    (void)src;
    d->picking = FALSE;
    if (d->closed || !gf) {
        g_clear_object(&gf);
        imp_unref(d);
        return;
    }
    /* 与 hb_key_inspect_file 同规则：仅普通文件且 ≤ 1 MiB */
    fi = g_file_query_info(gf,
                           G_FILE_ATTRIBUTE_STANDARD_TYPE ","
                           G_FILE_ATTRIBUTE_STANDARD_SIZE,
                           G_FILE_QUERY_INFO_NONE, NULL, NULL);
    ok = fi && g_file_info_get_file_type(fi) == G_FILE_TYPE_REGULAR &&
         g_file_info_get_size(fi) > 0 &&
         g_file_info_get_size(fi) <= 1024 * 1024;
    g_clear_object(&fi);
    if (ok && g_file_load_contents(gf, NULL, &data, &len, NULL, NULL) &&
        len && len <= 1024 * 1024) {
        imp_clear_src(d);
        d->src = data;
        d->src_len = len;
        d->have_src = TRUE;
        d->src_path = g_file_get_path(gf);
        {
            char *base = g_path_get_basename(d->src_path);
            gtk_editable_set_text(GTK_EDITABLE(d->name_e), base);
            g_free(base);
        }
        /* 清掉粘贴区，避免双源 */
        d->inspecting = TRUE;
        gtk_text_buffer_set_text(d->buf, "", 0);
        d->inspecting = FALSE;
    } else {
        g_free(data);
        gtk_label_set_text(GTK_LABEL(d->err_l),
                           ok ? _("无法读取该文件")
                              : _("仅支持普通文件，且不超过 1 MiB"));
        gtk_widget_set_visible(d->err_l, TRUE);
    }
    imp_refresh(d);
    g_object_unref(gf);
    imp_unref(d);
}

static void imp_pick(GtkButton *b, gpointer ud)
{
    ImpDlg *d = ud;
    GtkFileDialog *fd;
    GFile *home;
    char *sshdir;
    (void)b;
    if (d->closed || d->picking) return;
    fd = gtk_file_dialog_new();
    sshdir = g_build_filename(hb_platform_path("home"), ".ssh", NULL);
    if (g_file_test(sshdir, G_FILE_TEST_IS_DIR)) {
        home = g_file_new_for_path(sshdir);
        gtk_file_dialog_set_initial_folder(fd, home);
        g_object_unref(home);
    }
    g_free(sshdir);
    if (!d->fcancel)
        d->fcancel = g_cancellable_new();
    d->picking = TRUE;
    d->refs++;
    gtk_file_dialog_open(fd, NULL, d->fcancel, imp_file_done, d);
    g_object_unref(fd);
}

static void imp_save(GtkButton *b, gpointer ud)
{
    ImpDlg *d = ud;
    hb_vault *v;
    hb_obj *o;
    const char *nm, *pw;
    gboolean rem;
    char *t;
    (void)b;
    if (!d->have_src || d->info_err != HB_OK) return;

    v = hb_store_vault(d->st);
    nm = gtk_editable_get_text(GTK_EDITABLE(d->name_e));
    o = hb_obj_new("key");
    hb_obj_set_str(o, "name", nm && *nm ? nm : "imported-key");
    hb_obj_set_str(o, "kind", d->info.kind);
    if (d->info.bits) hb_obj_set_int(o, "bits", d->info.bits);
    if (d->info.public_line)
        hb_obj_set_str(o, "public", d->info.public_line);
    if (d->info.fingerprint)
        hb_obj_set_str(o, "fingerprint", d->info.fingerprint);
    if (d->info.comment)
        hb_obj_set_str(o, "comment", d->info.comment);
    hb_obj_set_str(o, "format", fmt_str(d->info.format));
    hb_obj_set_int(o, "created", g_get_real_time() / 1000);
    pw = gtk_editable_get_text(GTK_EDITABLE(d->pw_e));
    rem = gtk_check_button_get_active(GTK_CHECK_BUTTON(d->pw_rem));
    hb_err save_err = hb_vault_create_key(v, o, d->info.private_text,
                                           pw && *pw && rem ? pw : NULL);
    if (save_err != HB_OK) {
        hb_obj_free(o);
        gtk_label_set_text(GTK_LABEL(d->err_l),
            save_err == HB_ERR_EXISTS ? _("该密钥已存在") : _("无法保存 SSH 密钥，请解锁保险库并重试"));
        gtk_widget_set_visible(d->err_l, TRUE);
        return;
    }
    t = g_strdup_printf(_("已导入 %s"), hb_obj_get_str(o, "name"));
    hb_obj_free(o);
    hb_toast(GTK_WIDGET(d->dlg), t);
    g_free(t);
    adw_dialog_close(d->dlg);
}

static void imp_closed(AdwDialog *dlg, gpointer ud)
{
    ImpDlg *d = ud;
    (void)dlg;
    d->closed = TRUE;
    g_signal_handlers_disconnect_by_data(d->buf, d);
    g_signal_handlers_disconnect_by_data(d->pw_e, d);
    if (d->fcancel) {
        g_cancellable_cancel(d->fcancel);
        g_object_unref(d->fcancel);
        d->fcancel = NULL;
    }
    imp_clear_src(d);
    gtk_editable_set_text(GTK_EDITABLE(d->pw_e), "");
    /* 尽力清空粘贴区（GTK 不提供底层存储擦除） */
    if (d->buf)
        gtk_text_buffer_set_text(d->buf, "", 0);
    imp_unref(d);
}

static void open_import(HbKeychainView *v)
{
    ImpDlg *d = g_new0(ImpDlg, 1);
    GtkWidget *body, *foot, *l, *row, *f, *sw, *tv, *c;
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(v));

    d->st = g_object_ref(v->store);
    d->refs = 1;
    d->info_err = HB_ERR_INVALID;
    d->dlg = hb_modal_new(_("导入私钥"), &body, &foot);

    /* 源 */
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    {
        GtkWidget *pick = gtk_button_new_with_label(_("选择文件…"));
        gtk_widget_add_css_class(pick, "hb-btn");
        g_signal_connect(pick, "clicked", G_CALLBACK(imp_pick), d);
        gtk_box_append(GTK_BOX(row), pick);
        GtkWidget *orl = gtk_label_new(_("或粘贴私钥内容（PEM / OpenSSH）："));
        gtk_widget_add_css_class(orl, "hb-dim");
        gtk_widget_set_valign(orl, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(row), orl);
    }
    gtk_box_append(GTK_BOX(body), row);

    d->buf = gtk_text_buffer_new(NULL);
    g_signal_connect(d->buf, "changed", G_CALLBACK(imp_text_changed), d);
    tv = gtk_text_view_new_with_buffer(d->buf);
    gtk_text_view_set_monospace(GTK_TEXT_VIEW(tv), TRUE);
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_NONE);
    sw = gtk_scrolled_window_new();
    gtk_widget_add_css_class(sw, "codebox");
    gtk_widget_set_size_request(sw, -1, 110);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), tv);
    gtk_box_append(GTK_BOX(body), sw);

    /* 名称 */
    l = gtk_label_new(_("名称"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    d->name_e = gtk_entry_new();
    gtk_box_append(GTK_BOX(body), d->name_e);

    /* 识别结果 */
    d->info_l = gtk_label_new("");
    gtk_widget_add_css_class(d->info_l, "hb-dim");
    gtk_label_set_xalign(GTK_LABEL(d->info_l), 0);
    gtk_label_set_wrap(GTK_LABEL(d->info_l), TRUE);
    gtk_box_append(GTK_BOX(body), d->info_l);

    /* 口令行 */
    d->pw_row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    {
        GtkWidget *pr = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        d->pw_e = gtk_password_entry_new();
        gtk_password_entry_set_show_peek_icon(
            GTK_PASSWORD_ENTRY(d->pw_e), TRUE);
        gtk_widget_set_hexpand(d->pw_e, TRUE);
        g_signal_connect(d->pw_e, "changed",
                         G_CALLBACK(imp_pw_changed), d);
        gtk_box_append(GTK_BOX(pr), d->pw_e);
        d->pw_note = gtk_label_new(_("可留空，首次连接时询问"));
        gtk_widget_add_css_class(d->pw_note, "hb-dim");
        gtk_widget_set_valign(d->pw_note, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(pr), d->pw_note);
        gtk_box_append(GTK_BOX(d->pw_row), pr);
        d->pw_rem = gtk_check_button_new_with_label(
            _("记住口令（加密保存）"));
        gtk_widget_add_css_class(d->pw_rem, "check-row");
        gtk_widget_set_halign(d->pw_rem, GTK_ALIGN_START);
        gtk_box_append(GTK_BOX(d->pw_row), d->pw_rem);
        d->pw_err = gtk_label_new("");
        gtk_widget_add_css_class(d->pw_err, "hb-red");
        gtk_label_set_xalign(GTK_LABEL(d->pw_err), 0);
        gtk_widget_set_visible(d->pw_err, FALSE);
        gtk_box_append(GTK_BOX(d->pw_row), d->pw_err);
    }
    gtk_widget_set_visible(d->pw_row, FALSE);
    gtk_box_append(GTK_BOX(body), d->pw_row);

    /* 错误 */
    d->err_l = gtk_label_new("");
    gtk_widget_add_css_class(d->err_l, "hb-red");
    gtk_label_set_xalign(GTK_LABEL(d->err_l), 0);
    gtk_label_set_wrap(GTK_LABEL(d->err_l), TRUE);
    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_box_append(GTK_BOX(body), d->err_l);

    f = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(f, "hb-modal-footer");
    gtk_widget_set_halign(f, GTK_ALIGN_END);
    gtk_widget_set_margin_start(f, 20);
    gtk_widget_set_margin_end(f, 20);
    gtk_widget_set_margin_top(f, 4);
    gtk_widget_set_margin_bottom(f, 16);
    c = gtk_button_new_with_label(_("取消"));
    gtk_widget_add_css_class(c, "hb-btn");
    g_signal_connect_swapped(c, "clicked",
        G_CALLBACK(adw_dialog_close), d->dlg);
    gtk_box_append(GTK_BOX(f), c);
    d->imp_btn = gtk_button_new_with_label(_("导入"));
    gtk_widget_add_css_class(d->imp_btn, "hb-btn");
    gtk_widget_add_css_class(d->imp_btn, "primary");
    gtk_widget_set_sensitive(d->imp_btn, FALSE);
    g_signal_connect(d->imp_btn, "clicked", G_CALLBACK(imp_save), d);
    gtk_box_append(GTK_BOX(f), d->imp_btn);
    gtk_box_append(GTK_BOX(foot), f);

    g_signal_connect(d->dlg, "closed", G_CALLBACK(imp_closed), d);
    adw_dialog_present(d->dlg,
                       GTK_IS_WIDGET(root) ? GTK_WIDGET(root) : NULL);
}

/* ------------------------------ 详情/编辑 ------------------------------ */

static char *randomart_for(hb_obj *k)
{
    const char *fp = hb_obj_get_str(k, "fingerprint");
    const char *b64;
    unsigned char dig[64];
    size_t dl = 0;
    char label[40];
    const char *kind;
    int bits;
    char *art;

    if (!fp || strncmp(fp, "SHA256:", 7)) return NULL;
    b64 = fp + 7;
    if (sodium_base642bin(dig, sizeof dig, b64, strlen(b64),
                          NULL, &dl, NULL,
                          sodium_base64_VARIANT_ORIGINAL_NO_PADDING) != 0)
        return NULL;
    kind = hb_obj_get_str(k, "kind");
    bits = (int)hb_obj_get_int(k, "bits", 0);
    if (!kind) kind = "SSH";
    if (!strcmp(kind, "ed25519"))
        g_snprintf(label, sizeof label, "ED25519 %d", bits ? bits : 256);
    else if (!strcmp(kind, "ecdsa"))
        g_snprintf(label, sizeof label, "ECDSA %d", bits);
    else if (!strcmp(kind, "rsa"))
        g_snprintf(label, sizeof label, "RSA %d", bits);
    else
        g_snprintf(label, sizeof label, "SSH %d", bits);
    art = hb_ssh_randomart(label, dig, dl);
    sodium_memzero(dig, sizeof dig);
    return art;
}

typedef struct {
    HbKeychainView *v;
    char           *key_id;
    hb_obj         *obj;      /* 已加载（编辑保存时 put 回去） */
    AdwDialog      *dlg;
    GtkWidget      *name_e, *comment_e, *confirm_sw;
    GtkWidget      *clear_pw, *err_l;
} DetDlg;

static void det_closed(AdwDialog *dlg, gpointer ud)
{
    DetDlg *d = ud;
    (void)dlg;
    if (d->obj) hb_obj_free(d->obj);
    g_clear_object(&d->v);
    g_free(d->key_id);
    g_free(d);
}

static void det_clear_pw(GtkButton *b, gpointer ud)
{
    DetDlg *d = ud;
    (void)b;
    hb_err err = hb_vault_set_secret(hb_store_vault(d->v->store),
                                      d->key_id, "passphrase", NULL);
    if (err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(d->err_l),
            _("无法清除已保存的口令，请重试"));
        gtk_widget_set_visible(d->err_l, TRUE);
        return;
    }
    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_widget_set_visible(d->clear_pw, FALSE);
    hb_toast(GTK_WIDGET(d->dlg), _("已清除保存的口令"));
}

static void det_save(GtkButton *b, gpointer ud)
{
    DetDlg *d = ud;
    (void)b;
    hb_err err = hb_vault_update_key_details(hb_store_vault(d->v->store),
        d->key_id, gtk_editable_get_text(GTK_EDITABLE(d->name_e)),
        gtk_editable_get_text(GTK_EDITABLE(d->comment_e)),
        gtk_switch_get_active(GTK_SWITCH(d->confirm_sw)));
    if (err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(d->err_l),
            err == HB_ERR_NOT_FOUND ? _("密钥已被删除，无法保存更改")
                                   : _("无法保存 SSH 密钥，请解锁保险库并重试"));
        gtk_widget_set_visible(d->err_l, TRUE);
        return;
    }
    g_autoptr(HbKeychainView) view = g_object_ref(d->v);
    adw_dialog_close(d->dlg);
    hb_toast(GTK_WIDGET(view), _("密钥已保存"));
}

static void det_del(GtkButton *b, gpointer ud)
{
    DetDlg *d = ud;
    g_autoptr(HbKeychainView) v = g_object_ref(d->v);
    char *kid = g_strdup(d->key_id);
    (void)b;
    adw_dialog_close(d->dlg);
    delete_key(v, kid);
    g_free(kid);
}

static void det_copy_pub(GtkButton *b, gpointer ud)
{
    DetDlg *d = ud;
    const char *pub;
    (void)b;
    pub = d->obj ? hb_obj_get_str(d->obj, "public") : NULL;
    if (pub && *pub) {
        copy_text(GTK_WIDGET(d->dlg), pub);
        hb_toast(GTK_WIDGET(d->dlg), _("公钥已复制"));
    }
}

static void det_export_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    char *pub = ud;
    GFile *gf = gtk_file_dialog_save_finish(GTK_FILE_DIALOG(src),
                                            res, NULL);
    if (gf) {
        g_file_replace_contents(gf, pub, strlen(pub), NULL, FALSE,
            G_FILE_CREATE_NONE, NULL, NULL, NULL);
        g_object_unref(gf);
    }
    g_free(pub);
}

static void det_export_pub(GtkButton *b, gpointer ud)
{
    DetDlg *d = ud;
    const char *pub;
    char *name;
    GtkFileDialog *fd;
    (void)b;
    pub = d->obj ? hb_obj_get_str(d->obj, "public") : NULL;
    if (!pub || !*pub) return;
    fd = gtk_file_dialog_new();
    name = g_strdup_printf("%s.pub",
        hb_obj_get_str(d->obj, "name") ?: "key");
    gtk_file_dialog_set_initial_name(fd, name);
    g_free(name);
    gtk_file_dialog_save(fd, NULL, NULL, det_export_done,
                         g_strdup_printf("%s\n", pub));
    g_object_unref(fd);
}

static GtkWidget *det_row(const char *key, GtkWidget *val)
{
    GtkWidget *r = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    GtkWidget *k = gtk_label_new(key);
    gtk_widget_add_css_class(r, "hb-drawer-row");
    gtk_widget_add_css_class(k, "hb-drawer-key");
    gtk_label_set_xalign(GTK_LABEL(k), 0);
    gtk_widget_set_size_request(k, 88, -1);
    gtk_widget_set_valign(k, GTK_ALIGN_START);
    gtk_label_set_yalign(GTK_LABEL(k), 0.0);
    gtk_widget_set_hexpand(val, TRUE);
    gtk_box_append(GTK_BOX(r), k);
    gtk_box_append(GTK_BOX(r), val);
    return r;
}

static GtkWidget *det_val(const char *text)
{
    GtkWidget *l = gtk_label_new(text);
    gtk_widget_add_css_class(l, "hb-drawer-val");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_wrap(GTK_LABEL(l), TRUE);
    gtk_label_set_selectable(GTK_LABEL(l), TRUE);
    return l;
}

typedef struct {
    HbStore *store;
    char *id;
    GtkWidget *name, *password, *error;
    gboolean done;
} CredentialEditor;

static void credential_free(gpointer data)
{
    CredentialEditor *editor = data;
    g_free(editor->id);
    g_free(editor);
}

static void credential_closed(AdwDialog *dialog, CredentialEditor *editor)
{
    (void)dialog;
    editor->done = TRUE;
    gtk_editable_set_text(GTK_EDITABLE(editor->password), "");
}

static void credential_save(AdwDialog *dialog, GtkButton *button)
{
    (void)button;
    CredentialEditor *editor = g_object_get_data(G_OBJECT(dialog), "credential");
    if (editor->done) return;
    const char *name = gtk_editable_get_text(GTK_EDITABLE(editor->name));
    const char *password = gtk_editable_get_text(GTK_EDITABLE(editor->password));
    if (!*name || (!editor->id && !*password)) {
        gtk_label_set_text(GTK_LABEL(editor->error), !*name ? _("名称不能为空") : _("密码不能为空"));
        return;
    }
    editor->done = TRUE;
    hb_vault *vault = hb_store_vault(editor->store);
    hb_err result;
    if (editor->id) {
        result = hb_vault_update_credential(vault, editor->id, name, *password ? password : NULL);
    } else {
        hb_obj *cred = hb_obj_new("cred");
        hb_obj_set_str(cred, "name", name);
        result = hb_vault_create_credential(vault, cred, password);
        hb_obj_free(cred);
    }
    if (result != HB_OK) {
        editor->done = FALSE;
        gtk_label_set_text(GTK_LABEL(editor->error), _("保存密码凭据失败，请重试"));
        return;
    }
    gtk_editable_set_text(GTK_EDITABLE(editor->password), "");
    hb_toast(GTK_WIDGET(dialog), _("密码凭据已保存"));
    adw_dialog_close(dialog);
}

static void credential_open(HbKeychainView *view, hb_obj *cred)
{
    GtkWidget *body, *foot;
    AdwDialog *dialog = hb_modal_new(cred ? _("编辑密码凭据") : _("新建密码凭据"), &body, &foot);
    CredentialEditor *editor = g_new0(CredentialEditor, 1);
    editor->store = view->store;
    editor->id = cred ? g_strdup(hb_obj_id(cred)) : NULL;
    editor->name = gtk_entry_new();
    editor->password = gtk_password_entry_new();
    editor->error = gtk_label_new("");
    gtk_widget_add_css_class(editor->error, "hb-red");
    if (cred) gtk_editable_set_text(GTK_EDITABLE(editor->name), hb_obj_get_str(cred, "name") ?: "");
    gtk_box_append(GTK_BOX(body), gtk_label_new(_("名称")));
    gtk_box_append(GTK_BOX(body), editor->name);
    gtk_box_append(GTK_BOX(body), gtk_label_new(cred ? _("密码（留空保持不变）") : _("密码")));
    gtk_box_append(GTK_BOX(body), editor->password);
    gtk_box_append(GTK_BOX(body), editor->error);
    GtkWidget *buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_halign(buttons, GTK_ALIGN_END);
    GtkWidget *cancel = gtk_button_new_with_label(_("取消"));
    GtkWidget *save = gtk_button_new_with_label(_("保存"));
    gtk_widget_add_css_class(cancel, "hb-btn");
    gtk_widget_add_css_class(save, "hb-btn");
    gtk_widget_add_css_class(save, "primary");
    gtk_box_append(GTK_BOX(buttons), cancel);
    gtk_box_append(GTK_BOX(buttons), save);
    gtk_box_append(GTK_BOX(foot), buttons);
    g_object_set_data_full(G_OBJECT(dialog), "credential", editor, credential_free);
    g_signal_connect(dialog, "closed", G_CALLBACK(credential_closed), editor);
    g_signal_connect_object(cancel, "clicked", G_CALLBACK(adw_dialog_close), dialog, G_CONNECT_SWAPPED);
    g_signal_connect_object(save, "clicked", G_CALLBACK(credential_save), dialog, G_CONNECT_SWAPPED);
    adw_dialog_present(dialog, GTK_WIDGET(view));
}

static void act_credential(GSimpleAction *action, GVariant *parameter, gpointer data)
{
    (void)action; (void)parameter;
    credential_open(data, NULL);
}

static void open_detail(HbKeychainView *v, const char *key_id)
{
    hb_vault *vault = hb_store_vault(v->store);
    DetDlg *d = g_new0(DetDlg, 1);
    GtkWidget *body, *foot, *l, *f, *c;
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(v));
    const char *s;
    char tb[48];
    char *art;

    if (hb_vault_get(vault, key_id, &d->obj) != HB_OK || !d->obj)
        { g_free(d); return; }
    if (hb_obj_tombstone(d->obj))
        { hb_obj_free(d->obj); g_free(d); return; }
    if (!strcmp(hb_obj_type(d->obj), "cred")) {
        credential_open(v, d->obj);
        hb_obj_free(d->obj);
        g_free(d);
        return;
    }

    d->v = g_object_ref(v);
    d->key_id = g_strdup(key_id);
    d->dlg = hb_modal_new(hb_obj_get_str(d->obj, "name") ?: _("密钥"),
                          &body, &foot);

    /* 名称 / 注释 / 使用确认 —— 可编辑 */
    l = gtk_label_new(_("名称"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    d->name_e = gtk_entry_new();
    s = hb_obj_get_str(d->obj, "name");
    gtk_editable_set_text(GTK_EDITABLE(d->name_e), s ? s : "");
    gtk_box_append(GTK_BOX(body), d->name_e);

    l = gtk_label_new(_("注释"));
    gtk_widget_add_css_class(l, "hb-form-label");
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_append(GTK_BOX(body), l);
    d->comment_e = gtk_entry_new();
    s = hb_obj_get_str(d->obj, "comment");
    gtk_editable_set_text(GTK_EDITABLE(d->comment_e), s ? s : "");
    gtk_box_append(GTK_BOX(body), d->comment_e);

    {
        GtkWidget *swr = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        GtkWidget *t = gtk_label_new(_("使用前确认"));
        gtk_label_set_xalign(GTK_LABEL(t), 0);
        gtk_widget_set_hexpand(t, TRUE);
        gtk_box_append(GTK_BOX(swr), t);
        d->confirm_sw = hb_switch_new();
        gtk_switch_set_active(GTK_SWITCH(d->confirm_sw),
            hb_obj_get_bool(d->obj, "confirm", false));
        gtk_widget_set_valign(d->confirm_sw, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(swr), d->confirm_sw);
        gtk_widget_add_css_class(swr, "check-row");
        gtk_box_append(GTK_BOX(body), swr);
    }

    d->err_l = gtk_label_new("");
    gtk_label_set_wrap(GTK_LABEL(d->err_l), TRUE);
    gtk_label_set_xalign(GTK_LABEL(d->err_l), 0);
    gtk_widget_add_css_class(d->err_l, "hb-red");
    gtk_widget_set_visible(d->err_l, FALSE);
    gtk_box_append(GTK_BOX(body), d->err_l);

    /* 只读信息行 */
    g_snprintf(tb, sizeof tb, "%s · %s",
               key_type_label(d->obj, tb, sizeof tb),
               format_label(d->obj));
    {
        char buf[64];
        g_snprintf(buf, sizeof buf, "%s · %s",
                   key_type_label(d->obj, tb, sizeof tb),
                   format_label(d->obj));
        gtk_box_append(GTK_BOX(body), det_row(_("类型"), det_val(buf)));
    }
    {
        int64_t cr = hb_obj_get_int(d->obj, "created", 0);
        char buf[64];
        if (cr > 0) {
            GDateTime *dt = g_date_time_new_from_unix_local(cr / 1000);
            char *ds = dt ? g_date_time_format(dt, "%Y-%m-%d %H:%M")
                          : NULL;
            g_snprintf(buf, sizeof buf, "%s", ds ? ds : "—");
            g_free(ds);
            if (dt) g_date_time_unref(dt);
        } else g_strlcpy(buf, "—", sizeof buf);
        gtk_box_append(GTK_BOX(body), det_row(_("创建时间"), det_val(buf)));
    }

    s = hb_obj_get_str(d->obj, "fingerprint");
    gtk_box_append(GTK_BOX(body),
        det_row(_("指纹"), det_val(s && *s ? s : _("（加密 · 首次使用后显示）"))));
    art = randomart_for(d->obj);
    if (art) {
        GtkWidget *al = gtk_label_new(art);
        gtk_widget_add_css_class(al, "fingerprint-art");
        gtk_label_set_selectable(GTK_LABEL(al), TRUE);
        gtk_box_append(GTK_BOX(body), al);
        g_free(art);
    }

    /* 公钥 + 操作 */
    s = hb_obj_get_str(d->obj, "public");
    if (s && *s) {
        GtkWidget *tv, *sw, *br;
        GtkTextBuffer *tb2 = gtk_text_buffer_new(NULL);
        gtk_text_buffer_set_text(tb2, s, -1);
        tv = gtk_text_view_new_with_buffer(tb2);
        g_object_unref(tb2);
        gtk_text_view_set_editable(GTK_TEXT_VIEW(tv), FALSE);
        gtk_text_view_set_monospace(GTK_TEXT_VIEW(tv), TRUE);
        gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tv), GTK_WRAP_CHAR);
        sw = gtk_scrolled_window_new();
        gtk_widget_add_css_class(sw, "codebox");
        gtk_widget_set_size_request(sw, -1, 74);
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(sw), tv);
        gtk_box_append(GTK_BOX(body), det_row(_("公钥"), sw));
        br = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        gtk_widget_set_halign(br, GTK_ALIGN_END);
        {
            GtkWidget *cb2 = gtk_button_new_with_label(_("复制公钥"));
            gtk_widget_add_css_class(cb2, "hb-btn");
            gtk_widget_add_css_class(cb2, "sm");
            g_signal_connect(cb2, "clicked",
                G_CALLBACK(det_copy_pub), d);
            gtk_box_append(GTK_BOX(br), cb2);
            GtkWidget *eb = gtk_button_new_with_label(_("导出公钥…"));
            gtk_widget_add_css_class(eb, "hb-btn");
            gtk_widget_add_css_class(eb, "sm");
            g_signal_connect(eb, "clicked",
                G_CALLBACK(det_export_pub), d);
            gtk_box_append(GTK_BOX(br), eb);
        }
        gtk_box_append(GTK_BOX(body), br);
    }

    /* 清除已保存口令 */
    {
        char *pw = hb_vault_get_secret(vault, key_id, "passphrase");
        d->clear_pw = gtk_button_new_with_label(_("清除已保存口令"));
        gtk_widget_add_css_class(d->clear_pw, "hb-link");
        gtk_widget_set_halign(d->clear_pw, GTK_ALIGN_START);
        g_signal_connect(d->clear_pw, "clicked",
                         G_CALLBACK(det_clear_pw), d);
        gtk_widget_set_visible(d->clear_pw, pw != NULL);
        gtk_box_append(GTK_BOX(body), d->clear_pw);
        if (pw) hb_secret_free(pw);
    }

    /* 引用主机 */
    {
        hb_obj **hs = NULL;
        size_t n = 0, i;
        GString *names = g_string_new(NULL);
        hs = hb_store_list(v->store, "host", &n);
        for (i = 0; i < n; i++) {
            const char *kid = hb_obj_get_str(hs[i], "key_id");
            if (kid && !strcmp(kid, key_id)) {
                const char *hn = hb_obj_get_str(hs[i], "name");
                if (names->len) g_string_append(names, _("、"));
                g_string_append(names, hn && *hn ? hn : "?");
            }
        }
        if (hs) hb_obj_list_free(hs, n);
        gtk_box_append(GTK_BOX(body),
            det_row(_("被引用"),
                det_val(names->len ? names->str : _("（无主机使用）"))));
        g_string_free(names, TRUE);
    }

    /* footer：删除(左) | 取消 保存(右) */
    f = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(f, "hb-modal-footer");
    gtk_widget_set_margin_start(f, 20);
    gtk_widget_set_margin_end(f, 20);
    gtk_widget_set_margin_top(f, 4);
    gtk_widget_set_margin_bottom(f, 16);
    {
        GtkWidget *del = gtk_button_new_with_label(_("删除"));
        gtk_widget_add_css_class(del, "hb-btn");
        gtk_widget_add_css_class(del, "danger");
        g_signal_connect(del, "clicked", G_CALLBACK(det_del), d);
        gtk_box_append(GTK_BOX(f), del);
        GtkWidget *sp = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_set_hexpand(sp, TRUE);
        gtk_box_append(GTK_BOX(f), sp);
        c = gtk_button_new_with_label(_("取消"));
        gtk_widget_add_css_class(c, "hb-btn");
        g_signal_connect_swapped(c, "clicked",
            G_CALLBACK(adw_dialog_close), d->dlg);
        gtk_box_append(GTK_BOX(f), c);
        GtkWidget *sv = gtk_button_new_with_label(_("保存"));
        gtk_widget_add_css_class(sv, "hb-btn");
        gtk_widget_add_css_class(sv, "primary");
        g_signal_connect(sv, "clicked", G_CALLBACK(det_save), d);
        gtk_box_append(GTK_BOX(f), sv);
    }
    gtk_box_append(GTK_BOX(foot), f);

    g_signal_connect(d->dlg, "closed", G_CALLBACK(det_closed), d);
    adw_dialog_present(d->dlg,
                       GTK_IS_WIDGET(root) ? GTK_WIDGET(root) : NULL);
}

/* ------------------------------ 导出全部公钥 ------------------------------ */

static void expall_done(GObject *src, GAsyncResult *res, gpointer ud)
{
    HbKeychainView *v = ud;
    GFile *gf = gtk_file_dialog_save_finish(GTK_FILE_DIALOG(src),
                                            res, NULL);
    GString *out;
    size_t i, n = 0;
    char *t;
    if (!gf) return;
    out = g_string_new(NULL);
    for (i = 0; i < v->nkeys; i++) {
        const char *pub = hb_obj_get_str(v->keys[i], "public");
        const char *nm = hb_obj_get_str(v->keys[i], "name");
        if (!pub || !*pub) continue;
        g_string_append_printf(out, "# %s\n%s\n",
                               nm && *nm ? nm : "key", pub);
        n++;
    }
    g_file_replace_contents(gf, out->str, out->len, NULL, FALSE,
        G_FILE_CREATE_NONE, NULL, NULL, NULL);
    g_object_unref(gf);
    g_string_free(out, TRUE);
    t = g_strdup_printf(ngettext("已导出 %d 个公钥（私钥不会导出）", "已导出 %d 个公钥（私钥不会导出）", n), (int)n);
    hb_toast(GTK_WIDGET(v), t);
    g_free(t);
}

static void export_all_pubkeys(HbKeychainView *v)
{
    GtkFileDialog *fd = gtk_file_dialog_new();
    gtk_file_dialog_set_initial_name(fd, "harbor_pubkeys.txt");
    gtk_file_dialog_save(fd, NULL, NULL, expall_done, v);
    g_object_unref(fd);
}

/* ------------------------------ actions ------------------------------ */

static void act_newkey(GSimpleAction *a, GVariant *p, gpointer ud)
{
    (void)a; (void)p;
    hb_keychain_generate_dialog(GTK_WIDGET(ud),
        HB_KEYCHAIN_VIEW(ud)->store, NULL, NULL);
}
static void act_import(GSimpleAction *a, GVariant *p, gpointer ud)
{
    (void)a; (void)p;
    open_import((HbKeychainView *)ud);
}
static void act_export(GSimpleAction *a, GVariant *p, gpointer ud)
{
    (void)a; (void)p;
    export_all_pubkeys((HbKeychainView *)ud);
}

static void act_agent(GSimpleAction *action,GVariant *parameter,gpointer data)
{(void)action;(void)parameter;hb_ssh_agent_present(GTK_WIDGET(data));}

static void add_view_actions(HbKeychainView *v)
{
    GSimpleActionGroup *g = g_simple_action_group_new();
    GSimpleAction *a;
    a=g_simple_action_new("agent",NULL);g_signal_connect(a,"activate",G_CALLBACK(act_agent),v);
    g_action_map_add_action(G_ACTION_MAP(g),G_ACTION(a));g_object_unref(a);
    a = g_simple_action_new("credential", NULL);
    g_signal_connect_object(a, "activate", G_CALLBACK(act_credential), v, 0);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a));
    g_object_unref(a);
    a = g_simple_action_new("newkey", NULL);
    g_signal_connect(a, "activate", G_CALLBACK(act_newkey), v);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a));
    a = g_simple_action_new("importkey", NULL);
    g_signal_connect(a, "activate", G_CALLBACK(act_import), v);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a));
    a = g_simple_action_new("exportpub", NULL);
    g_signal_connect(a, "activate", G_CALLBACK(act_export), v);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a));
    gtk_widget_insert_action_group(GTK_WIDGET(v), "key",
                                   G_ACTION_GROUP(g));
    g_object_unref(g);
}

/* ------------------------------ 视图构建 ------------------------------ */

static void on_newkey_click(GtkButton *b, gpointer ud)
{
    (void)b;
    hb_keychain_generate_dialog(GTK_WIDGET(ud),
        HB_KEYCHAIN_VIEW(ud)->store, NULL, NULL);
}

/* Certificate imports retain the Store across the native chooser. */
typedef struct {
    HbStore *store;
    AdwDialog *dlg;
    GtkWidget *select, *details, *error;
    GPtrArray *ids;
    char *line;
} CertDlg;

static void cert_closed(AdwDialog *dialog, gpointer data)
{
    CertDlg *d = data;
    (void)dialog;
    g_object_unref(d->store);
    g_ptr_array_unref(d->ids);
    g_free(d->line);
    g_free(d);
}

static void cert_selected(GtkDropDown *select, GParamSpec *ps, gpointer data)
{
    CertDlg *d = data;
    hb_obj *key = NULL;
    hb_key_certificate info = {0};
    guint i = gtk_drop_down_get_selected(select);
    (void)ps;
    gtk_label_set_text(GTK_LABEL(d->details), "");
    if (i >= d->ids->len) return;
    if (hb_vault_get(hb_store_vault(d->store), g_ptr_array_index(d->ids, i), &key) == HB_OK &&
        !hb_obj_tombstone(key) &&
        hb_key_certificate_inspect(d->line, hb_obj_get_str(key, "public"),
                                   (uint64_t)(g_get_real_time() / G_USEC_PER_SEC), &info) == HB_OK) {
        GDateTime *date = info.valid_before <= G_MAXINT64 ?
            g_date_time_new_from_unix_utc((gint64)info.valid_before) : NULL;
        char *expiry = date ? g_date_time_format(date, "%Y-%m-%d %H:%M UTC") : g_strdup(_("永久"));
        char *text = g_strdup_printf("%s: %s\n%s: %s\nCA: %s", _("授权主体"),
            info.principals && *info.principals ? info.principals : _("由服务器决定"),
            _("有效期至"), expiry, info.ca_fingerprint);
        gtk_label_set_text(GTK_LABEL(d->details), text);
        g_free(text); g_free(expiry);
        if (date) g_date_time_unref(date);
    }
    hb_key_certificate_clear(&info);
    hb_obj_free(key);
}

static void cert_save(GtkButton *button, gpointer data)
{
    CertDlg *d = data;
    guint i = gtk_drop_down_get_selected(GTK_DROP_DOWN(d->select));
    (void)button;
    if (i >= d->ids->len) return;
    hb_err err = hb_vault_attach_key_certificate(hb_store_vault(d->store),
        g_ptr_array_index(d->ids, i), d->line);
    if (err != HB_OK) {
        gtk_label_set_text(GTK_LABEL(d->error), err == HB_ERR_DB ?
            _("无法保存 SSH 证书，请重试") :
            _("证书无效、已过期、尚未生效，或没有匹配的私钥；请先导入对应私钥。"));
        gtk_widget_set_visible(d->error, TRUE);
        return;
    }
    adw_dialog_close(d->dlg);
}

static void cert_file_done(GObject *source, GAsyncResult *result, gpointer data)
{
    HbKeychainView *view = data; /* chooser owns a reference */
    GFile *file = gtk_file_dialog_open_finish(GTK_FILE_DIALOG(source), result, NULL);
    if (!file || !GTK_IS_WINDOW(gtk_widget_get_root(GTK_WIDGET(view)))) {
        g_clear_object(&file);
        g_object_unref(view);
        return;
    }
    char *path = g_file_get_path(file);
    char *line = hb_key_certificate_read_file(path);
    g_free(path); g_object_unref(file);
    if (!line) {
        hb_toast(GTK_WIDGET(view), _("无法读取 SSH 证书文件"));
        g_object_unref(view);
        return;
    }
    GPtrArray *ids = g_ptr_array_new_with_free_func(g_free);
    GPtrArray *labels = g_ptr_array_new_with_free_func(g_free);
    size_t n = 0;
    hb_obj **keys = hb_store_list(view->store, "key", &n);
    for (size_t i = 0; i < n; i++) {
        hb_key_certificate info = {0};
        if (!hb_obj_tombstone(keys[i]) &&
            hb_key_certificate_inspect(line, hb_obj_get_str(keys[i], "public"),
                (uint64_t)(g_get_real_time() / G_USEC_PER_SEC), &info) == HB_OK) {
            g_ptr_array_add(ids, g_strdup(hb_obj_id(keys[i])));
            const char *name = hb_obj_get_str(keys[i], "name");
            g_ptr_array_add(labels, g_strdup(name ? name : hb_obj_id(keys[i])));
        }
        hb_key_certificate_clear(&info);
    }
    hb_obj_list_free(keys, n);
    if (!ids->len) {
        hb_toast(GTK_WIDGET(view), _("证书无效、已过期、尚未生效，或没有匹配的私钥；请先导入对应私钥。"));
        g_ptr_array_unref(ids); g_ptr_array_unref(labels); g_free(line);
        g_object_unref(view);
        return;
    }
    CertDlg *d = g_new0(CertDlg, 1);
    d->store = g_object_ref(view->store);
    d->ids = ids; d->line = line;
    GtkWidget *body, *foot;
    d->dlg = hb_modal_new(_("导入 SSH 用户证书"), &body, &foot);
    gtk_box_append(GTK_BOX(body), gtk_label_new(_("匹配的密钥")));
    g_ptr_array_add(labels, NULL);
    d->select = gtk_drop_down_new_from_strings((const char *const *)labels->pdata);
    g_ptr_array_unref(labels);
    gtk_box_append(GTK_BOX(body), d->select);
    d->details = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(d->details), 0);
    gtk_label_set_wrap(GTK_LABEL(d->details), TRUE);
    gtk_label_set_selectable(GTK_LABEL(d->details), TRUE);
    gtk_box_append(GTK_BOX(body), d->details);
    GtkWidget *hint = gtk_label_new(_("本机验证证书签名、有效期和密钥匹配；CA 信任及账号授权由 SSH 服务器决定。在主机认证方式中选择 SSH 证书认证。"));
    gtk_label_set_wrap(GTK_LABEL(hint), TRUE);
    gtk_box_append(GTK_BOX(body), hint);
    d->error = gtk_label_new("");
    gtk_label_set_wrap(GTK_LABEL(d->error), TRUE);
    gtk_widget_add_css_class(d->error, "hb-red");
    gtk_widget_set_visible(d->error, FALSE);
    gtk_box_append(GTK_BOX(body), d->error);
    GtkWidget *buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_halign(buttons, GTK_ALIGN_END);
    GtkWidget *cancel = gtk_button_new_with_label(_("取消"));
    GtkWidget *save = gtk_button_new_with_label(_("导入"));
    gtk_widget_add_css_class(cancel, "hb-btn");
    gtk_widget_add_css_class(save, "hb-btn");
    gtk_widget_add_css_class(save, "primary");
    g_signal_connect_swapped(cancel, "clicked", G_CALLBACK(adw_dialog_close), d->dlg);
    g_signal_connect(save, "clicked", G_CALLBACK(cert_save), d);
    gtk_box_append(GTK_BOX(buttons), cancel); gtk_box_append(GTK_BOX(buttons), save);
    gtk_box_append(GTK_BOX(foot), buttons);
    g_signal_connect(d->select, "notify::selected", G_CALLBACK(cert_selected), d);
    cert_selected(GTK_DROP_DOWN(d->select), NULL, d);
    g_signal_connect(d->dlg, "closed", G_CALLBACK(cert_closed), d);
    adw_dialog_present(d->dlg, GTK_WIDGET(view));
    g_object_unref(view);
}

static void cert_import_clicked(GtkButton *button, gpointer data)
{
    HbKeychainView *view = data;
    GtkFileDialog *picker = gtk_file_dialog_new();
    char *path = g_build_filename(hb_platform_path("home"), ".ssh", NULL);
    GFile *folder = g_file_new_for_path(path);
    gtk_file_dialog_set_initial_folder(picker, folder);
    GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(button));
    gtk_file_dialog_open(picker, GTK_IS_WINDOW(root) ? GTK_WINDOW(root) : NULL,
                         NULL, cert_file_done, g_object_ref(view));
    g_object_unref(folder); g_free(path); g_object_unref(picker);
}

static GtkWidget *build_toolbar(HbKeychainView *v)
{
    GtkWidget *bar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    GtkWidget *spacer;

    /* New key 分割按钮 */
    {
        GtkWidget *split = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        GtkWidget *newb, *menub;
        GMenu *m = g_menu_new();
        gtk_widget_add_css_class(split, "linked");
        newb = gtk_button_new_with_label(_("新建密钥"));
        gtk_widget_add_css_class(newb, "hb-btn");
        gtk_widget_add_css_class(newb, "primary");
        g_signal_connect(newb, "clicked", G_CALLBACK(on_newkey_click), v);
        gtk_box_append(GTK_BOX(split), newb);
        menub = gtk_menu_button_new();
        gtk_menu_button_set_label(GTK_MENU_BUTTON(menub), "▾");
        gtk_widget_add_css_class(menub, "hb-btn");
        gtk_widget_add_css_class(menub, "primary");
        g_menu_append(m, _("新建密码凭据"), "key.credential");
        g_menu_append(m, _("生成新密钥"), "key.newkey");
        g_menu_append(m, _("导入私钥…"), "key.importkey");
        g_menu_append(m, _("导出全部公钥…"), "key.exportpub");
        g_menu_append(m,_("Harbor SSH Agent…"),"key.agent");
        gtk_menu_button_set_menu_model(GTK_MENU_BUTTON(menub),
                                       G_MENU_MODEL(m));
        g_object_unref(m);
        gtk_box_append(GTK_BOX(split), menub);
        gtk_box_append(GTK_BOX(bar), split);
    }

    /* Certificate imports use shared validation. FIDO2 is offered
     * only when the optional libfido2 backend was compiled in. */
    {
        GtkWidget *cert = gtk_button_new_with_label(_("证书"));
        gtk_widget_add_css_class(cert, "hb-btn");
        g_signal_connect(cert, "clicked", G_CALLBACK(cert_import_clicked), v); gtk_box_append(GTK_BOX(bar), cert);
        GtkWidget *fido = gtk_button_new();
        GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
        gtk_box_append(GTK_BOX(row), hb_icon_new("fido", 13));
        gtk_box_append(GTK_BOX(row), gtk_label_new(_("FIDO2 安全密钥")));
        gtk_button_set_child(GTK_BUTTON(fido), row); gtk_widget_add_css_class(fido, "hb-btn");
#ifdef HAVE_FIDO2
        g_signal_connect(fido, "clicked", G_CALLBACK(fido_dialog_open), v);
        gtk_widget_set_tooltip_text(fido, _("使用 USB FIDO2 安全密钥生成 SSH 密钥"));
#else
        gtk_widget_set_sensitive(fido, FALSE);
        gtk_widget_set_tooltip_text(fido, _("此构建未包含 libfido2。安装 libfido2-dev 并重新构建；设备访问还需要适当的 udev/hidraw 权限。"));
#endif
        gtk_box_append(GTK_BOX(bar), fido);
    }

    spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(spacer, TRUE);
    gtk_box_append(GTK_BOX(bar), spacer);

    v->search = gtk_search_entry_new();
    gtk_search_entry_set_placeholder_text(GTK_SEARCH_ENTRY(v->search),
                                          _("搜索密钥…"));
    gtk_widget_set_size_request(v->search, 220, -1);
    gtk_widget_set_valign(v->search, GTK_ALIGN_CENTER);
    g_signal_connect(v->search, "search-changed",
                     G_CALLBACK(on_search), v);
    gtk_box_append(GTK_BOX(bar), v->search);

    gtk_widget_add_css_class(bar, "hb-toolbar");
    return bar;
}

static GtkWidget *build_table_head(void)
{
    GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    struct { const char *txt; int w; gboolean grow; } cols[] = {
        { _("名称"),     160,        TRUE  },
        { _("类型"),     COL_TYPE_W, FALSE },
        { _("指纹"),     COL_FP_W,   FALSE },
        { _("使用确认"), COL_CONF_W, FALSE },
        { _("被引用"),   COL_REF_W,  FALSE },
        { "",         COL_ACT_W,  FALSE },
    };
    int i;
    gtk_widget_add_css_class(row, "hb-table-head");
    for (i = 0; i < 6; i++) {
        GtkWidget *l = gtk_label_new(cols[i].txt);
        gtk_label_set_xalign(GTK_LABEL(l), 0);
        gtk_widget_set_margin_start(l, cols[i].grow ? 14 : 14);
        if (i == 3) gtk_widget_set_halign(l, GTK_ALIGN_START);
        if (cols[i].grow) gtk_widget_set_hexpand(l, TRUE);
        gtk_widget_set_size_request(l, cols[i].w, -1);
        gtk_box_append(GTK_BOX(row), l);
    }
    return row;
}

static GtkWidget *build_empty(HbKeychainView *v, gboolean nomatch)
{
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    GtkWidget *ico = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    GtkWidget *ic = hb_icon_new("key", 24);
    GtkWidget *t, *s;

    gtk_widget_add_css_class(box, "hb-empty");
    gtk_widget_set_valign(box, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(ico, "hb-e-ico");
    gtk_widget_set_size_request(ico, 58, 58);
    gtk_widget_set_halign(ico, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand_set(ico, TRUE);
    gtk_widget_set_hexpand(ico, FALSE);
    gtk_widget_set_halign(ic, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(ic, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand(ic, TRUE);
    gtk_box_append(GTK_BOX(ico), ic);
    gtk_box_append(GTK_BOX(box), ico);

    t = gtk_label_new(nomatch ? _("无匹配密钥") : _("密钥链中还没有密钥"));
    gtk_widget_add_css_class(t, "hb-e-title");
    gtk_box_append(GTK_BOX(box), t);
    s = gtk_label_new(nomatch ? _("试试其他关键词，或清除筛选")
                              : _("生成或导入一个私钥用于主机认证"));
    gtk_widget_add_css_class(s, "hb-e-sub");
    gtk_box_append(GTK_BOX(box), s);

    if (!nomatch) {
        GtkWidget *r = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
        GtkWidget *g, *im;
        gtk_widget_set_halign(r, GTK_ALIGN_CENTER);
        gtk_widget_set_margin_top(r, 8);
        g = gtk_button_new_with_label(_("生成新密钥"));
        gtk_widget_add_css_class(g, "hb-btn");
        gtk_widget_add_css_class(g, "primary");
        g_signal_connect(g, "clicked", G_CALLBACK(on_newkey_click), v);
        gtk_box_append(GTK_BOX(r), g);
        im = gtk_button_new_with_label(_("导入私钥"));
        gtk_widget_add_css_class(im, "hb-btn");
        g_signal_connect_swapped(im, "clicked",
            G_CALLBACK(open_import), v);
        gtk_box_append(GTK_BOX(r), im);
        gtk_box_append(GTK_BOX(box), r);
    }
    return box;
}

/* ------------------------------ 生命周期 ------------------------------ */

static void hb_keychain_view_dispose(GObject *o)
{
    HbKeychainView *v = HB_KEYCHAIN_VIEW(o);
    if (v->store && v->changed_handler)
        g_signal_handler_disconnect(v->store, v->changed_handler);
    v->changed_handler = 0;
    if (v->pending_reload) {
        g_source_remove(v->pending_reload);
        v->pending_reload = 0;
    }
    if (v->keys) {
        hb_obj_list_free(v->keys, v->nkeys);
        v->keys = NULL;
    }
    G_OBJECT_CLASS(hb_keychain_view_parent_class)->dispose(o);
}

static void hb_keychain_view_class_init(HbKeychainViewClass *klass)
{
    G_OBJECT_CLASS(klass)->dispose = hb_keychain_view_dispose;
}

static void hb_keychain_view_init(HbKeychainView *v)
{
    gtk_orientable_set_orientation(GTK_ORIENTABLE(v),
                                   GTK_ORIENTATION_VERTICAL);
}

GtkWidget *hb_keychain_view_new(HbStore *st)
{
    HbKeychainView *v = g_object_new(HB_TYPE_KEYCHAIN_VIEW, NULL);
    GtkWidget *toolbar, *table, *scrolled, *hint, *hl;

    v->store = st;

    toolbar = build_toolbar(v);
    gtk_box_append(GTK_BOX(v), toolbar);

    v->body = gtk_stack_new();
    gtk_stack_set_transition_type(GTK_STACK(v->body),
                                  GTK_STACK_TRANSITION_TYPE_NONE);
    gtk_widget_set_vexpand(v->body, TRUE);
    gtk_widget_set_margin_start(v->body, 18);
    gtk_widget_set_margin_end(v->body, 18);
    gtk_widget_set_margin_top(v->body, 4);

    /* 表 */
    table = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_add_css_class(table, "hb-table");
    gtk_box_append(GTK_BOX(table), build_table_head());
    v->rows = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    scrolled = gtk_scrolled_window_new();
    gtk_widget_set_vexpand(scrolled, TRUE);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scrolled), v->rows);
    gtk_box_append(GTK_BOX(table), scrolled);
    gtk_stack_add_named(GTK_STACK(v->body), table, "table");

    gtk_stack_add_named(GTK_STACK(v->body), build_empty(v, FALSE), "empty");
    gtk_stack_add_named(GTK_STACK(v->body), build_empty(v, TRUE), "nomatch");
    gtk_box_append(GTK_BOX(v), v->body);

    /* hint */
    hint = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    if (hb_store_dek_fallback(st)) {
        gtk_widget_add_css_class(hint, "hintbox");
        gtk_widget_add_css_class(hint, "amber");
        hl = gtk_label_new(
            _("数据密钥保存在用户目录（0700）中的 vault.key（0600），仅靠系统用户权限保护。同时复制数据库和密钥文件即可解密凭据。"));
    } else {
        gtk_widget_add_css_class(hint, "hintbox");
        gtk_widget_add_css_class(hint, "plain");
        hl = gtk_label_new(
            _("私钥以 XChaCha20-Poly1305 加密存于本机保险库，数据密钥由"
            "系统密钥环（libsecret）保护；明文仅在连接时进入锁定内存"
            "并随即擦除。"));
    }
    gtk_box_append(GTK_BOX(hint), hb_icon_new("info", 15));
    gtk_label_set_wrap(GTK_LABEL(hl), TRUE);
    gtk_label_set_xalign(GTK_LABEL(hl), 0);
    gtk_widget_set_hexpand(hl, TRUE);
    gtk_box_append(GTK_BOX(hint), hl);
    gtk_widget_set_margin_start(hint, 18);
    gtk_widget_set_margin_end(hint, 18);
    gtk_widget_set_margin_top(hint, 14);
    gtk_widget_set_margin_bottom(hint, 20);
    gtk_box_append(GTK_BOX(v), hint);

    add_view_actions(v);
    v->changed_handler = g_signal_connect(st, "changed",
        G_CALLBACK(on_store_changed), v);

    reload(v);
    return GTK_WIDGET(v);
}
