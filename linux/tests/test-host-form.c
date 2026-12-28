/* Run the host editor's real pre-save auth validator with GTK widgets and
 * a temporary Vault; discard unrelated UI sections at link time. */
#include "../src/hb-host-form.c"
#include <glib/gstdio.h>

static void test_auth_validation(void)
{
    char *dir = g_dir_make_tmp("harbor-form-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    HostForm f = {0};
    strcpy(f.proto, "ssh");
    g_assert_cmpint(hb_vault_open(path, dek, &f.v), ==, HB_OK);
    const char *auths[] = {"ask", "auto", "password", "key", "cert", "agent", "none", NULL};
    const char *keys[] = {"file", "vault-key", NULL};
    f.auth_dd = g_object_ref_sink(gtk_drop_down_new_from_strings(auths));
    f.key_dd = g_object_ref_sink(gtk_drop_down_new_from_strings(keys));
    f.ident_e = g_object_ref_sink(gtk_entry_new());
    f.cert_e = g_object_ref_sink(gtk_entry_new());
    f.key_ids = g_ptr_array_new_with_free_func(g_free);
    g_ptr_array_add(f.key_ids, NULL);
    hb_obj *key = hb_obj_new("key");
    char *pubpath = g_build_filename(CERT_FIXTURE_DIR, "user.pub", NULL);
    char *certpath = g_build_filename(CERT_FIXTURE_DIR, "ed25519-cert.pub", NULL);
    char *pub = hb_key_certificate_read_file(pubpath);
    char *cert = hb_key_certificate_read_file(certpath);
    g_assert_nonnull(pub); g_assert_nonnull(cert);
    hb_obj_set_str(key, "public", pub);
    g_assert_cmpint(hb_vault_create_key(f.v, key, "form-private-fixture", NULL), ==, HB_OK);
    g_ptr_array_add(f.key_ids, g_strdup(hb_obj_id(key)));

    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.auth_dd), 3);
    g_assert_nonnull(host_auth_error(&f)); /* no key or identity */
    gtk_editable_set_text(GTK_EDITABLE(f.ident_e), "/fixture/private");
    g_assert_null(host_auth_error(&f));
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.auth_dd), 4);
    g_assert_nonnull(host_auth_error(&f)); /* no certificate */
    gtk_editable_set_text(GTK_EDITABLE(f.cert_e), "/fixture/cert.pub");
    g_assert_null(host_auth_error(&f));
    gtk_editable_set_text(GTK_EDITABLE(f.cert_e), "");
    gtk_editable_set_text(GTK_EDITABLE(f.ident_e), "");
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.key_dd), 1);
    g_assert_nonnull(host_auth_error(&f)); /* key has no attachment */
    g_assert_cmpint(hb_vault_attach_key_certificate(f.v, hb_obj_id(key), cert), ==, HB_OK);
    g_assert_null(host_auth_error(&f)); /* attachment needs no duplicate path */
    g_assert_cmpint(hb_vault_delete(f.v, hb_obj_id(key)), ==, HB_OK);
    g_assert_nonnull(host_auth_error(&f));
    gtk_editable_set_text(GTK_EDITABLE(f.cert_e), "/fixture/cert.pub");
    g_assert_nonnull(host_auth_error(&f)); /* path cannot override dead selection */
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.auth_dd), 3);
    g_assert_nonnull(host_auth_error(&f));
    g_assert_cmpint(hb_vault_undelete(f.v, hb_obj_id(key)), ==, HB_OK);
    g_assert_null(host_auth_error(&f));
    g_free(g_ptr_array_index(f.key_ids, 1));
    g_ptr_array_index(f.key_ids, 1) = g_strdup("missing-key");
    g_assert_nonnull(host_auth_error(&f));
    gtk_drop_down_set_selected(GTK_DROP_DOWN(f.auth_dd), 0);
    g_assert_null(host_auth_error(&f)); /* stale hidden selection does not affect ask */
    g_object_unref(f.auth_dd); g_object_unref(f.key_dd);
    g_object_unref(f.ident_e); g_object_unref(f.cert_e);
    g_ptr_array_unref(f.key_ids); hb_obj_free(key);
    g_free(pubpath); g_free(certpath); free(pub); free(cert);
    hb_vault_close(f.v);
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init(); hb_core_init();
    g_test_add_func("/host-form/auth/current-key-and-certificate", test_auth_validation);
    return g_test_run();
}
