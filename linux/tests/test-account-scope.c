/* GTK scope controls with the production service and real encrypted Vaults.
 * Only the app singleton/store are injected; network scheduling is disabled by
 * leaving has_vk false. The core VK still exercises actual E2EE upload/pull. */
#include "../src/hb-store.h"
#include <glib/gstdio.h>
#include <sqlite3.h>

static char *directory;
static hb_vault *vault;
static const uint8_t dek[32] = {7}, vk[32] = {9};
static const char *fixture_dir(HbStore *store) { (void)store; return directory; }
static hb_vault *fixture_vault(HbStore *store) { (void)store; return vault; }
static hb_obj **fixture_list(HbStore *store, const char *type, size_t *n)
{
    (void)store;
    hb_obj **objects = NULL;
    g_assert_cmpint(hb_vault_list(vault, type, &objects, n), ==, HB_OK);
    return objects;
}
#define hb_store_data_dir fixture_dir
#define hb_store_vault fixture_vault
#define hb_store_list fixture_list
#include "../src/hb-sync.c"
#undef hb_store_data_dir
#undef hb_store_vault
#undef hb_store_list
static HbSyncService *service;
static HbSyncService *fixture_service(void) { return service; }
#define hb_sync_service_default fixture_service
#include "../src/hb-account-view.c"
#undef hb_sync_service_default
int hb_opt_restart = 0;

typedef struct {
    AdwWindow *window;
    HbAccountView *view;
    sqlite3 *db;
} Fixture;

static GtkSwitch *control(Fixture *f, const char *scope)
{
    GtkWidget *widget = g_object_get_data(G_OBJECT(f->view->scope_box), scope);
    g_assert_true(GTK_IS_SWITCH(widget));
    g_assert_true(gtk_widget_get_sensitive(widget));
    return GTK_SWITCH(widget);
}
static void choose(Fixture *f, const char *scope, gboolean value)
{
    g_autoptr(GtkSwitch) sw = g_object_ref(control(f, scope));
    gtk_switch_set_active(sw, value);
}
static void sql(Fixture *f, const char *query)
{
    g_assert_cmpint(sqlite3_exec(f->db, query, NULL, NULL, NULL), ==, SQLITE_OK);
}
static void setup(Fixture *f, gconstpointer data)
{
    (void)data;
    directory = g_dir_make_tmp("harbor-account-scope-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(directory, "vault.db", NULL);
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    g_assert_cmpint(sqlite3_open(path, &f->db), ==, SQLITE_OK);
    service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    service->sync = hb_sync_new(vault);
    g_assert_cmpint(hb_sync_set_vk(service->sync, vk), ==, HB_OK);
    g_assert_cmpint(hb_sync_set_account(service->sync, "account", "scope@example.test",
        "https://sync.example.test", "self"), ==, HB_OK);
    service->state = HB_SYNC_IDLE;
    f->window = ADW_WINDOW(g_object_ref_sink(adw_window_new()));
    gtk_window_set_default_size(GTK_WINDOW(f->window), 1100, 850);
    f->view = HB_ACCOUNT_VIEW(hb_account_view_new(NULL));
    /* This fixture exercises scope controls, not device-list HTTP. */
    g_source_remove(f->view->dev_src);
    f->view->dev_src = 0;
    f->view->dev_phase = DEV_LOADED;
    adw_window_set_content(f->window, GTK_WIDGET(f->view));
    gtk_window_present(GTK_WINDOW(f->window));
}
static void teardown(Fixture *f, gconstpointer data)
{
    (void)data;
    gtk_window_destroy(GTK_WINDOW(f->window));
    g_object_unref(f->window);
    hb_sync_free(service->sync);
    g_free(service->status);
    g_object_unref(service);
    g_assert_cmpint(sqlite3_close(f->db), ==, SQLITE_OK);
    hb_vault_close(vault);
    GDir *dir = g_dir_open(directory, 0, NULL);
    const char *name;
    while ((name = g_dir_read_name(dir))) {
        g_autofree char *path = g_build_filename(directory, name, NULL);
        g_assert_cmpint(g_unlink(path), ==, 0);
    }
    g_dir_close(dir);
    g_assert_cmpint(g_rmdir(directory), ==, 0);
    g_clear_pointer(&directory, g_free);
}
static void seed_activity(void)
{
    g_assert_cmpint(hb_vault_history_add(vault, NULL, "echo private-history-marker"), ==, HB_OK);
    hb_log log = {.ts = hb_now_ms(), .user = "private-log-marker", .host = "fixture",
                  .proto = "ssh", .result = "connected", .duration_s = 3};
    g_assert_cmpint(hb_vault_log_add(vault, &log, NULL), ==, HB_OK);
}
static bool history_count(const hb_history_entry *entry, void *data)
{
    g_assert_cmpstr(entry->cmd, ==, "echo private-history-marker");
    (*(guint *)data)++;
    return true;
}
static bool logs_count(const hb_log *entry, void *data)
{
    g_assert_cmpstr(entry->user, ==, "private-log-marker");
    (*(guint *)data)++;
    return true;
}
/* A second Vault consumes the real encrypted upload, verifying UI opt-in
 * reaches the shared protocol and the selected records can be recovered. */
static void verify_upload(guint histories, guint logs)
{
    hb_sync_push *push = NULL;
    g_assert_cmpint(hb_sync_build_push(service->sync, &push), ==, HB_OK);
    if (!histories && !logs) { g_assert_null(push); return; }
    g_assert_nonnull(push);
    const char *body = hb_sync_push_body(push);
    g_assert_null(strstr(body, "private-history-marker"));
    g_assert_null(strstr(body, "private-log-marker"));
    g_autoptr(JsonParser) parser = json_parser_new();
    g_assert_true(json_parser_load_from_data(parser, body, -1, NULL));
    JsonArray *changes = json_object_get_array_member(
        json_node_get_object(json_parser_get_root(parser)), "changes");
    g_assert_cmpuint(json_array_get_length(changes), ==, histories + logs);
    JsonObject *response = json_object_new();
    JsonArray *objects = json_array_new();
    for (guint i = 0; i < json_array_get_length(changes); i++) {
        JsonNode *copy = json_node_copy(json_array_get_element(changes, i));
        json_object_set_int_member(json_node_get_object(copy), "seq", i + 1);
        json_array_add_element(objects, copy);
    }
    json_object_set_array_member(response, "objects", objects);
    json_object_set_int_member(response, "next", histories + logs);
    json_object_set_boolean_member(response, "more", FALSE);
    g_autoptr(JsonNode) root = json_node_new(JSON_NODE_OBJECT);
    json_node_take_object(root, response);
    g_autofree char *pull = json_to_string(root, FALSE);
    g_autofree char *path = g_build_filename(directory, "receiver.db", NULL);
    hb_vault *receiver = NULL;
    uint8_t other_dek[32] = {8};
    g_assert_cmpint(hb_vault_open(path, other_dek, &receiver), ==, HB_OK);
    hb_sync *sync = hb_sync_new(receiver);
    g_assert_cmpint(hb_sync_set_vk(sync, vk), ==, HB_OK);
    g_assert_cmpint(hb_sync_scope_set(sync, "history", true), ==, HB_OK);
    g_assert_cmpint(hb_sync_scope_set(sync, "logs", true), ==, HB_OK);
    hb_sync_pull_stats stats;
    g_assert_cmpint(hb_sync_apply_pull(sync, pull, &stats), ==, HB_OK);
    g_assert_cmpuint(stats.decrypt_failed, ==, 0);
    guint nh = 0, nl = 0;
    g_assert_cmpint(hb_vault_history_foreach(receiver, NULL, NULL, history_count, &nh), ==, HB_OK);
    g_assert_cmpint(hb_vault_log_foreach(receiver, NULL, false, logs_count, &nl), ==, HB_OK);
    g_assert_cmpuint(nh, ==, histories);
    g_assert_cmpuint(nl, ==, logs);
    hb_sync_free(sync);
    hb_vault_close(receiver);
    g_assert_cmpint(g_unlink(path), ==, 0);
    hb_sync_push_free(push);
}
static void opt_in(Fixture *f, gconstpointer data)
{
    (void)data;
    seed_activity();
    g_assert_false(gtk_switch_get_active(control(f, "history")));
    g_assert_false(gtk_switch_get_active(control(f, "logs")));
    g_assert_true(gtk_switch_get_active(control(f, "hosts")));
    verify_upload(0, 0);
    choose(f, "history", TRUE);
    g_assert_true(gtk_switch_get_active(control(f, "history")));
    g_assert_false(gtk_switch_get_active(control(f, "logs")));
    verify_upload(1, 0);
    choose(f, "logs", TRUE);
    verify_upload(1, 1);
    g_assert_cmpint(sqlite3_close(f->db), ==, SQLITE_OK);
    hb_sync_free(service->sync);
    hb_vault_close(vault);
    g_autofree char *path = g_build_filename(directory, "vault.db", NULL);
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    g_assert_cmpint(sqlite3_open(path, &f->db), ==, SQLITE_OK);
    service->sync = hb_sync_new(vault);
    g_assert_cmpint(hb_sync_set_vk(service->sync, vk), ==, HB_OK);
    emit_changed(service);
    g_assert_true(gtk_switch_get_active(control(f, "history")));
    g_assert_true(gtk_switch_get_active(control(f, "logs")));
    choose(f, "history", FALSE);
    verify_upload(0, 1);
    g_assert_true(hb_vault_activity_has_data(vault, "history"));
    choose(f, "logs", FALSE);
    verify_upload(0, 0);
}
static void failures(Fixture *f, gconstpointer data)
{
    (void)data;
    seed_activity();
    const char *scopes[] = {"history", "logs"};
    for (guint i = 0; i < G_N_ELEMENTS(scopes); i++) {
        for (guint enabled = 0; enabled < 2; enabled++) {
            g_autofree char *query = g_strdup_printf(
                "CREATE TRIGGER fail_scope BEFORE INSERT ON meta WHEN new.key='sync.scope.%s' "
                "BEGIN SELECT RAISE(ABORT,'scope failure'); END", scopes[i]);
            sql(f, query);
            choose(f, scopes[i], !enabled);
            g_assert_cmpint(gtk_switch_get_active(control(f, scopes[i])), ==, enabled);
            g_assert_cmpint(hb_sync_scope_get(service->sync, scopes[i]), ==, enabled);
            g_assert_true(gtk_widget_get_visible(f->view->scope_error));
            g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(f->view->scope_error)), ==,
                            _("同步范围未保存，请重试"));
            emit_changed(service);
            g_assert_true(gtk_widget_get_visible(f->view->scope_error));
            sql(f, "DROP TRIGGER fail_scope");
            choose(f, scopes[i], !enabled);
            g_assert_cmpint(gtk_switch_get_active(control(f, scopes[i])), ==, !enabled);
            g_assert_false(gtk_widget_get_visible(f->view->scope_error));
        }
    }
}
static void retained_controls(Fixture *f, gconstpointer data)
{
    (void)data;
    g_autoptr(GtkSwitch) old = g_object_ref(control(f, "history"));
    choose(f, "logs", TRUE); /* Rebuilds the account page synchronously. */
    gtk_switch_set_active(old, TRUE);
    g_assert_false(hb_sync_scope_get(service->sync, "history"));
    g_clear_object(&old);
    old = g_object_ref(control(f, "history"));
    ++service->gen;
    set_state(service, HB_SYNC_SIGNED_OUT);
    gtk_switch_set_active(old, TRUE);
    g_assert_false(hb_sync_scope_get(service->sync, "history"));
    adw_window_set_content(f->window, NULL);
    gtk_switch_set_active(old, FALSE); /* Safe after view disposal. */
}
static void merge_activity(Fixture *f, gconstpointer data)
{
    (void)data;
    g_assert_false(has_local_scope_data(service));
    seed_activity();
    g_assert_false(has_local_scope_data(service));
    choose(f, "history", TRUE);
    g_assert_true(has_local_scope_data(service));
    choose(f, "history", FALSE);
    g_assert_false(has_local_scope_data(service));
    choose(f, "logs", TRUE);
    g_assert_true(has_local_scope_data(service));
    choose(f, "logs", FALSE);
    g_assert_false(has_local_scope_data(service));
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    adw_init();
    g_assert_cmpint(sodium_init(), >=, 0);
    g_object_set(gtk_settings_get_default(), "gtk-enable-animations", FALSE, NULL);
    g_test_add("/account/scopes/opt-in", Fixture, NULL, setup, opt_in, teardown);
    g_test_add("/account/scopes/write-failures", Fixture, NULL, setup, failures, teardown);
    g_test_add("/account/scopes/retained-controls", Fixture, NULL, setup, retained_controls, teardown);
    g_test_add("/account/scopes/merge", Fixture, NULL, setup, merge_activity, teardown);
    return g_test_run();
}
