/* Exercise private dialog lifetime paths without exposing production test hooks.
 * Unused view code is removed by section GC at link time. */
#include "../src/hb-keychain-view.c"
#include <sqlite3.h>
#include <glib/gstdio.h>

static hb_vault *active_vault;
static guint toast_count;

/* Any Store access after close violates the callback contract. */
hb_obj **hb_store_list(HbStore *store, const char *type, size_t *count)
{
    (void)store; (void)type; (void)count;
    g_error("closed import accessed the Store");
    return NULL;
}

hb_vault *hb_store_vault(HbStore *store)
{
    (void)store;
    g_assert_nonnull(active_vault);
    return active_vault;
}

void hb_toast(GtkWidget *widget, const char *message)
{
    (void)widget;
    g_assert_nonnull(active_vault);
    g_assert_nonnull(message);
    toast_count++;
}

static void dialog_closed(AdwDialog *dialog, gpointer data)
{
    (void)dialog;
    *(gboolean *)data = TRUE;
}

static void test_import_write_failure(gconstpointer data)
{
    const char *triggers[] = {
        "CREATE TRIGGER deny_key BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'metadata denied'); END",
        "CREATE TRIGGER deny_key BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'private denied'); END",
        "CREATE TRIGGER deny_key BEFORE UPDATE OF secret ON objects WHEN OLD.secret IS NOT NULL BEGIN SELECT RAISE(ABORT,'passphrase denied'); END"
    };
    guint stage = GPOINTER_TO_UINT(data);
    char *dir = g_dir_make_tmp("harbor-gtk-import-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db, triggers[stage], NULL, NULL, NULL), ==, SQLITE_OK);

    ImpDlg d = {0};
    g_assert_cmpint(hb_key_generate(HB_KEY_ED25519, 0, "gtk-fixture", &d.info), ==, HB_OK);
    d.info_err = HB_OK;
    d.src = g_strdup(d.info.private_text);
    d.src_len = strlen(d.src);
    d.have_src = TRUE;
    d.buf = gtk_text_buffer_new(NULL);
    gtk_text_buffer_set_text(d.buf, d.src, -1);
    d.dlg = g_object_ref_sink(adw_dialog_new());
    GtkWidget *body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
    adw_dialog_set_child(d.dlg, body);
    d.name_e = gtk_entry_new();
    d.pw_e = gtk_password_entry_new();
    d.pw_rem = gtk_check_button_new();
    d.err_l = gtk_label_new("");
    gtk_box_append(GTK_BOX(body), d.name_e);
    gtk_box_append(GTK_BOX(body), d.pw_e);
    gtk_box_append(GTK_BOX(body), d.pw_rem);
    gtk_box_append(GTK_BOX(body), d.err_l);
    gtk_editable_set_text(GTK_EDITABLE(d.name_e), "retained-name");
    gtk_editable_set_text(GTK_EDITABLE(d.pw_e), "retained-passphrase");
    gtk_check_button_set_active(GTK_CHECK_BUTTON(d.pw_rem), TRUE);
    gboolean closed = FALSE;
    g_signal_connect(d.dlg, "closed", G_CALLBACK(dialog_closed), &closed);
    GtkWidget *window = g_object_ref_sink(gtk_window_new());
    gtk_window_present(GTK_WINDOW(window));
    adw_dialog_present(d.dlg, window);
    gtk_editable_select_region(GTK_EDITABLE(d.name_e), 2, 7);
    toast_count = 0;
    char *original_private = d.info.private_text;
    imp_save(NULL, &d);
    g_assert_false(closed);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_true(gtk_widget_get_visible(d.err_l));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.name_e)), ==, "retained-name");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.pw_e)), ==, "retained-passphrase");
    int start = 0, end = 0;
    g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(d.name_e), &start, &end));
    g_assert_cmpint(start, ==, 2);
    g_assert_cmpint(end, ==, 7);
    g_assert_true(d.info.private_text == original_private);
    g_assert_cmpstr(d.src, ==, original_private);
    hb_obj **keys = NULL;
    size_t n = 0;
    g_assert_cmpint(hb_vault_list(active_vault, "key", &keys, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 0);
    hb_obj_list_free(keys, n);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_key", NULL, NULL, NULL), ==, SQLITE_OK);
    imp_save(NULL, &d);
    g_assert_cmpuint(toast_count, ==, 1);
    g_assert_cmpint(hb_vault_list(active_vault, "key", &keys, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 1);
    char *private = hb_vault_get_secret(active_vault, hb_obj_id(keys[0]), "private");
    char *passphrase = hb_vault_get_secret(active_vault, hb_obj_id(keys[0]), "passphrase");
    g_assert_cmpstr(private, ==, original_private);
    g_assert_cmpstr(passphrase, ==, "retained-passphrase");
    hb_secret_free(private);
    hb_secret_free(passphrase);
    hb_obj_list_free(keys, n);
    gtk_window_destroy(GTK_WINDOW(window));
    g_object_unref(d.dlg);
    g_object_unref(window);
    g_object_unref(d.buf);
    imp_clear_src(&d);
    sqlite3_close(db);
    hb_vault_close(active_vault);
    active_vault = NULL;
    g_remove(path);
    char *wal = g_strconcat(path, "-wal", NULL);
    char *shm = g_strconcat(path, "-shm", NULL);
    g_remove(wal); g_remove(shm);
    g_free(wal); g_free(shm);
    g_rmdir(dir); g_free(dir); g_free(path);
}

static void test_detail_clear_failure(void)
{
    char *dir = g_dir_make_tmp("harbor-gtk-key-details-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    hb_obj *key = hb_obj_new("key");
    g_assert_cmpint(hb_vault_create_key(active_vault, key, "detail-private", "detail-passphrase"), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_clear BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    HbKeychainView view = {0}; /* only borrowed Store field is used */
    DetDlg d = { .v = &view, .key_id = (char *)hb_obj_id(key) };
    d.dlg = g_object_ref_sink(adw_dialog_new());
    d.err_l = g_object_ref_sink(gtk_label_new(""));
    d.clear_pw = g_object_ref_sink(gtk_button_new());
    toast_count = 0;
    det_clear_pw(NULL, &d);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_true(gtk_widget_get_visible(d.err_l));
    g_assert_true(gtk_widget_get_visible(d.clear_pw));
    char *secret = hb_vault_get_secret(active_vault, hb_obj_id(key), "passphrase");
    g_assert_cmpstr(secret, ==, "detail-passphrase");
    hb_secret_free(secret);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_clear", NULL, NULL, NULL), ==, SQLITE_OK);
    det_clear_pw(NULL, &d);
    g_assert_cmpuint(toast_count, ==, 1);
    g_assert_false(gtk_widget_get_visible(d.clear_pw));
    g_assert_false(gtk_widget_get_visible(d.err_l));
    g_assert_null(hb_vault_get_secret(active_vault, hb_obj_id(key), "passphrase"));
    secret = hb_vault_get_secret(active_vault, hb_obj_id(key), "private");
    g_assert_cmpstr(secret, ==, "detail-private"); hb_secret_free(secret);
    g_object_unref(d.dlg); g_object_unref(d.err_l); g_object_unref(d.clear_pw);
    hb_obj_free(key); sqlite3_close(db); hb_vault_close(active_vault); active_vault = NULL;
    g_remove(path);
    g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

static void test_detail_save_failure(void)
{
    char *dir = g_dir_make_tmp("harbor-gtk-edit-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    hb_obj *key = hb_obj_new("key"), *stored = NULL;
    hb_obj_set_str(key, "name", "before");
    hb_obj_set_str(key, "comment", "before-note");
    hb_obj_set_str(key, "certificate", "current-certificate");
    g_assert_cmpint(hb_vault_create_key(active_vault, key, "edit-private", NULL), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_edit BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    HbKeychainView view = {0}; /* failure path only reads its Store field */
    DetDlg d = { .v = &view, .key_id = (char *)hb_obj_id(key) };
    d.dlg = g_object_ref_sink(adw_dialog_new());
    d.name_e = g_object_ref_sink(gtk_entry_new());
    d.comment_e = g_object_ref_sink(gtk_entry_new());
    d.confirm_sw = g_object_ref_sink(gtk_switch_new());
    d.err_l = g_object_ref_sink(gtk_label_new(""));
    gtk_editable_set_text(GTK_EDITABLE(d.name_e), "edited");
    gtk_editable_set_text(GTK_EDITABLE(d.comment_e), "edited-note");
    gtk_editable_select_region(GTK_EDITABLE(d.name_e), 1, 4);
    gtk_switch_set_active(GTK_SWITCH(d.confirm_sw), TRUE);
    gboolean closed = FALSE;
    g_signal_connect(d.dlg, "closed", G_CALLBACK(dialog_closed), &closed);
    toast_count = 0;
    det_save(NULL, &d);
    g_assert_false(closed);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_true(gtk_widget_get_visible(d.err_l));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.name_e)), ==, "edited");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.comment_e)), ==, "edited-note");
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(d.confirm_sw)));
    int start, end;
    g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(d.name_e), &start, &end));
    g_assert_cmpint(start, ==, 1);
    g_assert_cmpint(end, ==, 4);
    g_assert_cmpint(hb_vault_get(active_vault, hb_obj_id(key), &stored), ==, HB_OK);
    g_assert_cmpstr(hb_obj_get_str(stored, "name"), ==, "before");
    g_assert_cmpstr(hb_obj_get_str(stored, "comment"), ==, "before-note");
    g_assert_cmpstr(hb_obj_get_str(stored, "certificate"), ==, "current-certificate");
    hb_obj_free(stored);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_edit", NULL, NULL, NULL), ==, SQLITE_OK);
    g_assert_cmpint(hb_vault_delete(active_vault, hb_obj_id(key)), ==, HB_OK);
    det_save(NULL, &d);
    g_assert_false(closed);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(d.err_l)), ==, _("密钥已被删除，无法保存更改"));
    g_assert_cmpint(hb_vault_get(active_vault, hb_obj_id(key), &stored), ==, HB_OK);
    g_assert_true(hb_obj_tombstone(stored));
    hb_obj_free(stored);
    g_object_unref(d.dlg); g_object_unref(d.name_e); g_object_unref(d.comment_e);
    g_object_unref(d.confirm_sw); g_object_unref(d.err_l);
    hb_obj_free(key); sqlite3_close(db); hb_vault_close(active_vault); active_vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}


/* Generated-key fixture has no application window; notification stays local. */
GType hb_window_get_type(void) { return GTK_TYPE_WINDOW; }
void hb_window_toast_action2(HbWindow *window, const char *text,
    const char *label, int timeout, GCallback cb, GDestroyNotify destroy, gpointer ud)
{
    (void)window; (void)text; (void)label; (void)timeout; (void)cb;
    if (destroy) destroy(ud);
    g_error("unexpected application-window notification");
}

static GenWork *generated_work(void)
{
    GenWork *w = g_new0(GenWork, 1);
    w->err = hb_key_generate(HB_KEY_ED25519, 0, "generated-fixture", &w->info);
    g_assert_cmpint(w->err, ==, HB_OK);
    return w;
}

static void deliver_generated(GenDlg *d, GenWork *w)
{
    GTask *task = g_task_new(NULL, NULL, NULL, NULL);
    g_task_set_task_data(task, w, NULL);
    g_object_ref(d->dlg); /* gen_start worker reference */
    d->busy = TRUE;
    gen_done(NULL, G_ASYNC_RESULT(task), d);
    g_object_unref(task);
}

static void test_generated_save_failure(gconstpointer data)
{
    const char *triggers[] = {
        "CREATE TRIGGER deny_gen BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'metadata denied'); END",
        "CREATE TRIGGER deny_gen BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'private denied'); END"
    };
    char *dir = g_dir_make_tmp("harbor-gtk-generated-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db, triggers[GPOINTER_TO_UINT(data)], NULL, NULL, NULL), ==, SQLITE_OK);
    GenDlg d = {0};
    d.dlg = g_object_ref_sink(adw_dialog_new());
    GtkWidget *body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
    adw_dialog_set_child(d.dlg, body);
    d.name_e = gtk_entry_new();
    d.comment_e = gtk_entry_new();
    d.confirm_sw = gtk_switch_new();
    d.gen_btn = gtk_button_new();
    d.spin = gtk_spinner_new();
    d.err_l = gtk_label_new("");
    GtkWidget *widgets[] = { d.name_e, d.comment_e, d.confirm_sw, d.gen_btn, d.spin, d.err_l };
    for (guint i = 0; i < G_N_ELEMENTS(widgets); i++) gtk_box_append(GTK_BOX(body), widgets[i]);
    gtk_editable_set_text(GTK_EDITABLE(d.name_e), "retained-generated");
    gtk_editable_select_region(GTK_EDITABLE(d.name_e), 2, 6);
    gtk_editable_set_text(GTK_EDITABLE(d.comment_e), "retained-note");
    gtk_switch_set_active(GTK_SWITCH(d.confirm_sw), TRUE);
    gboolean closed = FALSE;
    g_signal_connect(d.dlg, "closed", G_CALLBACK(dialog_closed), &closed);
    toast_count = 0;
    deliver_generated(&d, generated_work());
    g_assert_false(closed);
    g_assert_false(d.busy);
    g_assert_null(d.result_id);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_true(gtk_widget_get_visible(d.err_l));
    g_assert_true(gtk_widget_get_sensitive(d.gen_btn));
    g_assert_false(gtk_widget_get_visible(d.spin));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.name_e)), ==, "retained-generated");
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(d.comment_e)), ==, "retained-note");
    g_assert_true(gtk_switch_get_active(GTK_SWITCH(d.confirm_sw)));
    int start, end;
    g_assert_true(gtk_editable_get_selection_bounds(GTK_EDITABLE(d.name_e), &start, &end));
    g_assert_cmpint(start, ==, 2); g_assert_cmpint(end, ==, 6);
    hb_obj **keys = NULL; size_t n = 0;
    g_assert_cmpint(hb_vault_list(active_vault, "key", &keys, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 0); hb_obj_list_free(keys, n);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_gen", NULL, NULL, NULL), ==, SQLITE_OK);
    GenWork *retry = generated_work();
    char *private = hb_secret_strdup(retry->info.private_text);
    deliver_generated(&d, retry);
    g_assert_nonnull(d.result_id);
    g_assert_cmpuint(toast_count, ==, 1);
    g_assert_cmpint(hb_vault_list(active_vault, "key", &keys, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 1);
    g_assert_cmpstr(hb_obj_id(keys[0]), ==, d.result_id);
    char *stored = hb_vault_get_secret(active_vault, d.result_id, "private");
    g_assert_cmpstr(stored, ==, private);
    hb_secret_free(private); hb_secret_free(stored); hb_obj_list_free(keys, n);
    g_free(d.result_id); g_object_unref(d.dlg);
    sqlite3_close(db); hb_vault_close(active_vault); active_vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

static void changed_count(gpointer object, gpointer data)
{
    (void)object;
    (void)data;
    g_error("form callback ran while closing");
}

static void test_import_close_pending(gconstpointer data)
{
    ImpDlg *d = g_new0(ImpDlg, 1);
    d->refs = 2; /* dialog and pending chooser */
    d->picking = TRUE;
    d->buf = gtk_text_buffer_new(NULL);
    d->pw_e = g_object_ref_sink(gtk_password_entry_new());
    d->fcancel = g_cancellable_new();
    GCancellable *cancel = g_object_ref(d->fcancel);
    d->src = g_strdup("private-fixture");
    d->src_len = strlen(d->src);
    d->have_src = TRUE;
    gtk_text_buffer_set_text(d->buf, "private-fixture", -1);
    gtk_editable_set_text(GTK_EDITABLE(d->pw_e), "passphrase-fixture");
    /* These signals must be disconnected before close clears the widgets. */
    g_signal_connect(d->buf, "changed", G_CALLBACK(changed_count), d);
    g_signal_connect(d->pw_e, "changed", G_CALLBACK(changed_count), d);
    GtkTextBuffer *buf = d->buf;
    GtkWidget *pw = d->pw_e;
    imp_closed(NULL, d);
    g_assert_true(d->closed);
    g_assert_cmpuint(d->refs, ==, 1);
    g_assert_true(g_cancellable_is_cancelled(cancel));
    g_assert_null(d->src);
    g_assert_null(d->info.private_text);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(pw)), ==, "");
    g_assert_cmpint(gtk_text_buffer_get_char_count(buf), ==, 0);
    GtkFileDialog *chooser = gtk_file_dialog_new();
    GTask *result = g_task_new(chooser, NULL, NULL, NULL);
    g_task_set_source_tag(result, gtk_file_dialog_open);
    if (GPOINTER_TO_INT(data)) {
        GFile *file = g_file_new_for_path("/missing/late-private-key");
        GListStore *files = g_list_store_new(G_TYPE_FILE);
        g_list_store_append(files, file);
        g_object_unref(file);
        g_task_return_pointer(result, files, g_object_unref);
    } else {
        g_task_return_new_error(result, G_IO_ERROR, G_IO_ERROR_CANCELLED, "cancelled");
    }
    imp_file_done(G_OBJECT(chooser), G_ASYNC_RESULT(result), d);
    g_object_unref(result);
    g_object_unref(chooser);
    g_object_unref(cancel);
    g_object_unref(buf);
    g_object_unref(pw);
}

static void finalized(gpointer data, GObject *object)
{
    (void)object;
    *(gboolean *)data = TRUE;
}

static void test_fido_cancel_completion(void)
{
    FidoDialog *d = g_new0(FidoDialog, 1);
    gboolean released = FALSE;
    d->devices = g_ptr_array_new_with_free_func(fido_device_free);
    d->dlg = g_object_ref_sink(adw_dialog_new()); /* outstanding worker ref */
    g_object_weak_ref(G_OBJECT(d->dlg), finalized, &released);
    d->busy = TRUE;
    fido_closed(d->dlg, d);
    g_assert_true(d->cancelled);
    g_assert_false(released);
    FidoWork *w = g_new0(FidoWork, 1);
    w->err = HB_OK; /* even a successful late result must be discarded */
    w->info.private_text = hb_secret_strdup("discarded-key-handle");
    w->pin = g_strdup("discarded-pin");
    GTask *task = g_task_new(NULL, NULL, NULL, NULL);
    g_task_set_task_data(task, w, NULL);
    fido_done(NULL, G_ASYNC_RESULT(task), d);
    g_assert_true(released);
    g_object_unref(task);
}

static void test_generated_cancel_completion(void)
{
    GenDlg *d = g_new0(GenDlg, 1);
    gboolean released = FALSE;
    d->dlg = g_object_ref_sink(adw_dialog_new()); /* worker reference */
    g_object_weak_ref(G_OBJECT(d->dlg), finalized, &released);
    d->busy = TRUE;
    gen_closed(d->dlg, d);
    g_assert_true(d->cancelled);
    GTask *task = g_task_new(NULL, NULL, NULL, NULL);
    g_task_set_task_data(task, generated_work(), NULL);
    gen_done(NULL, G_ASYNC_RESULT(task), d);
    g_assert_true(released);
    g_object_unref(task);
}

static void test_certificate_save(gconstpointer data)
{
    char *dir = g_dir_make_tmp("harbor-gtk-cert-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    char *pub_path = g_build_filename(CERT_FIXTURE_DIR, "user.pub", NULL);
    char *cert_path = g_build_filename(CERT_FIXTURE_DIR, "ed25519-cert.pub", NULL);
    char *pub = hb_key_certificate_read_file(pub_path);
    char *line = hb_key_certificate_read_file(cert_path);
    g_assert_nonnull(pub); g_assert_nonnull(line);
    hb_obj *key = hb_obj_new("key"), *stored = NULL;
    hb_obj_set_str(key, "public", pub);
    hb_obj_set_str(key, "name", "retained-key");
    g_assert_cmpint(hb_vault_create_key(active_vault, key, "certificate-private-fixture", NULL), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    CertDlg d = {0};
    d.line = line;
    d.ids = g_ptr_array_new_with_free_func(g_free);
    g_ptr_array_add(d.ids, g_strdup(hb_obj_id(key)));
    d.dlg = g_object_ref_sink(adw_dialog_new());
    GtkWidget *body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
    adw_dialog_set_child(d.dlg, body);
    const char *labels[] = { "matching-key", NULL };
    d.select = gtk_drop_down_new_from_strings(labels);
    d.details = gtk_label_new("");
    d.error = gtk_label_new("");
    gtk_box_append(GTK_BOX(body), d.select);
    gtk_box_append(GTK_BOX(body), d.details);
    gtk_box_append(GTK_BOX(body), d.error);
    cert_selected(GTK_DROP_DOWN(d.select), NULL, &d);
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(d.details)), "deploy, alice"));
    g_assert_nonnull(strstr(gtk_label_get_text(GTK_LABEL(d.details)), "SHA256:"));
    gboolean closed = FALSE;
    g_signal_connect(d.dlg, "closed", G_CALLBACK(dialog_closed), &closed);
    if (GPOINTER_TO_INT(data)) {
        g_assert_cmpint(hb_vault_delete(active_vault, hb_obj_id(key)), ==, HB_OK);
    } else {
        g_assert_cmpint(sqlite3_exec(db,
            "CREATE TRIGGER deny_cert BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
            NULL,NULL,NULL), ==, SQLITE_OK);
    }
    cert_save(NULL, &d);
    g_assert_false(closed);
    g_assert_true(gtk_widget_get_visible(d.error));
    g_assert_cmpuint(gtk_drop_down_get_selected(GTK_DROP_DOWN(d.select)), ==, 0);
    g_assert_cmpstr(d.line, ==, line);
    g_assert_cmpint(hb_vault_get(active_vault, hb_obj_id(key), &stored), ==, HB_OK);
    g_assert_null(hb_obj_get_str(stored, "certificate"));
    g_assert_cmpint(hb_obj_tombstone(stored), ==, GPOINTER_TO_INT(data));
    hb_obj_free(stored);
    if (!GPOINTER_TO_INT(data)) {
        g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_cert",NULL,NULL,NULL), ==, SQLITE_OK);
        cert_save(NULL, &d);
        g_assert_cmpint(hb_vault_get(active_vault, hb_obj_id(key), &stored), ==, HB_OK);
        g_assert_nonnull(hb_obj_get_str(stored, "certificate"));
        g_assert_cmpstr(hb_obj_get_str(stored, "name"), ==, "retained-key");
        hb_obj_free(stored);
        char *private = hb_vault_get_secret(active_vault, hb_obj_id(key), "private");
        g_assert_cmpstr(private, ==, "certificate-private-fixture");
        hb_secret_free(private);
    }
    g_object_unref(d.dlg); g_ptr_array_unref(d.ids);
    hb_obj_free(key); g_free(pub); g_free(line);
    g_free(pub_path); g_free(cert_path);
    sqlite3_close(db); hb_vault_close(active_vault); active_vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

static void test_credentials(void)
{
    g_autofree char *dir = g_dir_make_tmp("harbor-gtk-credential-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &active_vault), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    const char *deny = "CREATE TRIGGER deny BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END";
    g_assert_cmpint(sqlite3_exec(db, deny, NULL, NULL, NULL), ==, SQLITE_OK);
    CredentialEditor editor = {0};
    AdwDialog *dialog = g_object_ref_sink(adw_dialog_new());
    g_object_set_data(G_OBJECT(dialog), "credential", &editor);
    editor.name = g_object_ref_sink(gtk_entry_new());
    editor.password = g_object_ref_sink(gtk_password_entry_new());
    editor.error = g_object_ref_sink(gtk_label_new(""));
    GtkWidget *window = g_object_ref_sink(gtk_window_new());
    gtk_window_present(GTK_WINDOW(window));
    adw_dialog_present(dialog, window);
    gtk_editable_set_text(GTK_EDITABLE(editor.name), "fixture");
    toast_count = 0;
    credential_save(dialog, NULL);
    g_assert_false(editor.done);
    gtk_editable_set_text(GTK_EDITABLE(editor.password), "temporary");
    credential_save(dialog, NULL);
    g_assert_false(editor.done);
    g_assert_cmpuint(toast_count, ==, 0);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(editor.password)), ==, "temporary");
    hb_obj **creds = NULL;
    size_t n = 0;
    g_assert_cmpint(hb_vault_list(active_vault, "cred", &creds, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 0);
    hb_obj_list_free(creds, n);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny", NULL, NULL, NULL), ==, SQLITE_OK);
    credential_save(dialog, NULL); credential_save(dialog, NULL);
    g_assert_true(editor.done);
    g_assert_cmpuint(toast_count, ==, 1);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(editor.password)), ==, "");
    g_assert_cmpint(hb_vault_list(active_vault, "cred", &creds, &n), ==, HB_OK);
    g_assert_cmpuint(n, ==, 1);
    editor.id = g_strdup(hb_obj_id(creds[0]));
    hb_obj_list_free(creds, n);
    g_assert_cmpint(hb_vault_delete(active_vault, editor.id), ==, HB_OK);
    editor.done = FALSE;
    credential_save(dialog, NULL);
    g_assert_false(editor.done);
    gtk_editable_set_text(GTK_EDITABLE(editor.password), "cancelled");
    credential_closed(dialog, &editor);
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(editor.password)), ==, "");
    g_free(editor.id); g_object_unref(editor.name); g_object_unref(editor.password);
    g_object_unref(editor.error); g_object_unref(dialog);
    gtk_window_destroy(GTK_WINDOW(window)); g_object_unref(window);
    sqlite3_close(db); hb_vault_close(active_vault); active_vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init();
    g_test_add_func("/keychain/credentials", test_credentials);
    g_test_add_data_func("/keychain/import/close-pending-cancel", GINT_TO_POINTER(0), test_import_close_pending);
    g_test_add_data_func("/keychain/import/close-pending-success", GINT_TO_POINTER(1), test_import_close_pending);
    g_test_add_func("/keychain/fido/cancel-completion", test_fido_cancel_completion);
    g_test_add_data_func("/keychain/import/write-failure-metadata", GUINT_TO_POINTER(0), test_import_write_failure);
    g_test_add_data_func("/keychain/import/write-failure-private", GUINT_TO_POINTER(1), test_import_write_failure);
    g_test_add_data_func("/keychain/import/write-failure-passphrase", GUINT_TO_POINTER(2), test_import_write_failure);
    g_test_add_func("/keychain/details/clear-failure", test_detail_clear_failure);
    g_test_add_func("/keychain/details/save-failure-deleted", test_detail_save_failure);
    g_test_add_data_func("/keychain/generate/failure-metadata", GUINT_TO_POINTER(0), test_generated_save_failure);
    g_test_add_data_func("/keychain/generate/failure-private", GUINT_TO_POINTER(1), test_generated_save_failure);
    g_test_add_func("/keychain/generate/cancel-completion", test_generated_cancel_completion);
    g_test_add_data_func("/keychain/certificate/save-failure-retry", GINT_TO_POINTER(0), test_certificate_save);
    g_test_add_data_func("/keychain/certificate/deleted-key", GINT_TO_POINTER(1), test_certificate_save);
    return g_test_run();
}
