#include "hb-share-join.h"
#include "hb-dialogs.h"
#include "hb-share.h"
#include "hb-share-page.h"
#include "hb-sync.h"
#include "hb-window.h"

#include <glib/gi18n.h>
#include <string.h>

typedef struct {
    GWeakRef window;
    GtkWidget *link, *code, *submit, *error;
    GCancellable *request;
    gboolean closed;
} JoinForm;

static JoinForm *join_form(AdwDialog *dialog)
{ return g_object_get_data(G_OBJECT(dialog), "share-join"); }

static void join_form_free(gpointer data)
{
    JoinForm *form = data;
    if (form->request) g_cancellable_cancel(form->request);
    g_clear_object(&form->request);
    g_weak_ref_clear(&form->window);
    g_free(form);
}

static void join_close(AdwDialog *dialog)
{
    JoinForm *form = join_form(dialog);
    if (form->closed) return;
    form->closed = TRUE;
    if (form->request) g_cancellable_cancel(form->request);
    gtk_editable_set_text(GTK_EDITABLE(form->code), "");
    gtk_editable_set_text(GTK_EDITABLE(form->link), "");
}

static void join_close_attempt(AdwDialog *dialog, gpointer data)
{
    (void)data;
    if (join_form(dialog)->closed) return;
    /* Invalidate before the closing animation can yield to a network result. */
    join_close(dialog);
    adw_dialog_force_close(dialog);
}

static void join_closed(AdwDialog *dialog, gpointer data)
{ (void)data; join_close(dialog); }

static void join_window_unrealize(GtkWidget *window, AdwDialog *dialog)
{ (void)window; join_close_attempt(dialog, NULL); }

static void join_pending(JoinForm *form, gboolean pending)
{
    gtk_widget_set_sensitive(form->link, !pending);
    gtk_widget_set_sensitive(form->code, !pending);
    gtk_widget_set_sensitive(form->submit, !pending);
    gtk_button_set_label(GTK_BUTTON(form->submit), pending ? _("连接中…") : _("加入"));
}

static void join_error(JoinForm *form, const char *error)
{
    gtk_label_set_text(GTK_LABEL(form->error), error ? error : "");
    gtk_widget_set_visible(form->error, error && *error);
}

static void join_result(HbShareService *service, gpointer peer, const char *error, gpointer data)
{
    g_autoptr(AdwDialog) dialog = data; /* owned until this callback completes */
    JoinForm *form = join_form(dialog);
    g_autoptr(GtkWidget) window = g_weak_ref_get(&form->window);
    gboolean canceled = !form->request || g_cancellable_is_cancelled(form->request);
    g_clear_object(&form->request);
    if (form->closed || canceled || !window || !gtk_widget_get_realized(window)) {
        if (peer) hb_share_service_release_peer(service, peer);
        join_close_attempt(dialog, NULL);
        return;
    }
    join_pending(form, FALSE);
    if (error || !peer) {
        if (peer) hb_share_service_release_peer(service, peer);
        join_error(form, error ? error : _("共享连接失败"));
        return;
    }
    join_close_attempt(dialog, NULL);
    if (HB_IS_WINDOW(window) && gtk_widget_get_realized(window))
        hb_share_open_viewer(window, peer, hb_share_peer_ctx_title(peer));
    else
        hb_share_service_release_peer(service, peer);
}

static void join_submit(GtkWidget *button, AdwDialog *dialog)
{
    (void)button;
    JoinForm *form = join_form(dialog);
    if (form->closed || form->request) return;
    g_autofree char *link = g_strdup(gtk_editable_get_text(GTK_EDITABLE(form->link)));
    g_strstrip(link);
    GString *digits = g_string_new(NULL);
    const char *raw = gtk_editable_get_text(GTK_EDITABLE(form->code));
    for (const char *p = raw; *p; p = g_utf8_next_char(p))
        if (!g_unichar_isspace(g_utf8_get_char(p)))
            g_string_append_len(digits, p, g_utf8_next_char(p) - p);
    g_autofree char *code = g_string_free(digits, FALSE);
    if (!*link || !*code) {
        join_error(form, _("需要链接和配对码"));
        return;
    }
    if (strlen(code) != 6 || strspn(code, "0123456789") != 6) {
        join_error(form, _("链接或配对码无效"));
        return;
    }
    /* Core checks the complete link, including the 16-byte secret. No request
     * is made while validating. The server uses the same policy as account UI. */
    hb_share_peer *probe = hb_share_peer_new_guest(link, code, NULL);
    g_autofree char *server = probe ? hb_sync_check_server(hb_share_peer_server(probe)) : NULL;
    gboolean valid = probe && server && g_uuid_string_is_valid(hb_share_peer_share_id(probe));
    if (probe) hb_share_peer_free(probe);
    if (!valid) {
        join_error(form, _("链接或配对码无效"));
        return;
    }
    join_error(form, NULL);
    join_pending(form, TRUE);
    form->request = g_cancellable_new();
    hb_share_service_join_guest(hb_share_service_default(), link, code,
        form->request, join_result, g_object_ref(dialog));
}

static GtkWidget *join_field(GtkWidget *body, const char *label, const char *placeholder)
{
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    GtkWidget *heading = gtk_label_new(label);
    gtk_label_set_xalign(GTK_LABEL(heading), 0);
    gtk_box_append(GTK_BOX(box), heading);
    GtkWidget *entry = gtk_entry_new();
    gtk_entry_set_placeholder_text(GTK_ENTRY(entry), placeholder);
    gtk_accessible_update_property(GTK_ACCESSIBLE(entry), GTK_ACCESSIBLE_PROPERTY_LABEL, label, -1);
    gtk_box_append(GTK_BOX(box), entry);
    gtk_box_append(GTK_BOX(body), box);
    return entry;
}

AdwDialog *hb_share_join_present(GtkWidget *parent)
{
    GtkRoot *root = gtk_widget_get_root(parent);
    g_return_val_if_fail(GTK_IS_WINDOW(root), NULL);
    GtkWidget *body, *foot;
    AdwDialog *dialog = hb_modal_new(_("加入共享会话"), &body, &foot);
    adw_dialog_set_content_width(dialog, 440);
    JoinForm *form = g_new0(JoinForm, 1);
    g_weak_ref_init(&form->window, root);
    g_object_set_data_full(G_OBJECT(dialog), "share-join", form, join_form_free);
    form->link = join_field(body, _("共享链接"), "harbor://share/...");
    form->code = join_field(body, _("配对码"), "482 913");
    gtk_entry_set_input_purpose(GTK_ENTRY(form->code), GTK_INPUT_PURPOSE_DIGITS);
    gtk_entry_set_max_length(GTK_ENTRY(form->link), 8192);
    gtk_entry_set_max_length(GTK_ENTRY(form->code), 32);
    GtkWidget *hint = gtk_label_new(_("配对码仅在本地通过 PAKE 协商 E2EE 密钥，服务端无法解密画面。"));
    gtk_label_set_wrap(GTK_LABEL(hint), TRUE);
    gtk_label_set_xalign(GTK_LABEL(hint), 0);
    gtk_widget_add_css_class(hint, "hintbox");
    gtk_box_append(GTK_BOX(body), hint);
    form->error = gtk_label_new("");
    gtk_label_set_wrap(GTK_LABEL(form->error), TRUE);
    gtk_label_set_xalign(GTK_LABEL(form->error), 0);
    gtk_widget_add_css_class(form->error, "error");
    gtk_widget_set_visible(form->error, FALSE);
    gtk_box_append(GTK_BOX(body), form->error);
    GtkWidget *buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_add_css_class(buttons, "hb-modal-footer");
    gtk_widget_set_halign(buttons, GTK_ALIGN_END);
    gtk_widget_set_margin_start(buttons, 20);
    gtk_widget_set_margin_end(buttons, 20);
    gtk_widget_set_margin_bottom(buttons, 16);
    GtkWidget *cancel = gtk_button_new_with_label(_("取消"));
    gtk_widget_add_css_class(cancel, "hb-btn");
    form->submit = gtk_button_new_with_label(_("加入"));
    gtk_widget_add_css_class(form->submit, "hb-btn");
    gtk_widget_add_css_class(form->submit, "primary");
    gtk_box_append(GTK_BOX(buttons), cancel);
    gtk_box_append(GTK_BOX(buttons), form->submit);
    gtk_box_append(GTK_BOX(foot), buttons);
    g_signal_connect_object(cancel, "clicked", G_CALLBACK(adw_dialog_close), dialog, G_CONNECT_SWAPPED);
    g_signal_connect_object(form->submit, "clicked", G_CALLBACK(join_submit), dialog, 0);
    g_signal_connect_object(form->code, "activate", G_CALLBACK(join_submit), dialog, 0);
    g_signal_connect_object(root, "unrealize", G_CALLBACK(join_window_unrealize), dialog, 0);
    g_signal_connect(dialog, "close-attempt", G_CALLBACK(join_close_attempt), NULL);
    g_signal_connect(dialog, "closed", G_CALLBACK(join_closed), NULL);
    adw_dialog_set_can_close(dialog, FALSE);
    adw_dialog_set_default_widget(dialog, form->submit);
    adw_dialog_set_focus(dialog, form->link);
    adw_dialog_present(dialog, parent);
    return dialog;
}
