#include "../src/hb-sync.h"
#include "../src/hb-store.h"
static const char *fixture_error;
static HbSyncService *service;
static guint retries;
static const char *last_error(HbSyncService *s) { (void)s; return fixture_error; }
static HbSyncService *default_service(void) { return service; }
static void logout_service(HbSyncService *s, gboolean wipe)
{
    (void)wipe;
    retries++;
    fixture_error = NULL;
    g_signal_emit_by_name(s, "changed");
}
#define hb_sync_service_last_error last_error
#define hb_sync_service_default default_service
#define hb_sync_service_logout logout_service
#include "../src/hb-account-view.c"
int hb_opt_restart = 0;

static void errors(void)
{
    service = g_object_new(HB_TYPE_SYNC_SERVICE, NULL);
    GtkWidget *widget = g_object_ref_sink(hb_account_view_new(NULL));
    HbAccountView *view = HB_ACCOUNT_VIEW(widget);
    /* The initial signed-out page must actually construct its form. */
    g_assert_nonnull(view->server_label);
    g_assert_nonnull(view->err_l);
    g_assert_false(gtk_widget_get_visible(view->cleanup_retry));
    gtk_editable_set_text(GTK_EDITABLE(view->em_e), "draft@example.test");
    fixture_error = "fixture storage failure";
    g_signal_emit_by_name(service, "changed");
    g_assert_cmpstr(gtk_label_get_text(GTK_LABEL(view->err_l)), ==, fixture_error);
    g_assert_true(gtk_widget_get_visible(view->err_l));
    g_assert_true(gtk_label_get_wrap(GTK_LABEL(view->err_l)));
    g_assert_true(gtk_widget_get_visible(view->cleanup_retry));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(view->em_e)), ==, "draft@example.test");
    g_signal_emit_by_name(view->cleanup_retry, "clicked");
    g_assert_cmpuint(retries, ==, 1);
    g_assert_false(gtk_widget_get_visible(view->err_l));
    g_assert_false(gtk_widget_get_visible(view->cleanup_retry));
    g_assert_cmpstr(gtk_editable_get_text(GTK_EDITABLE(view->em_e)), ==, "draft@example.test");
    g_object_unref(widget);
    g_object_unref(service);
}
int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    gtk_init();
    g_test_add_func("/account/cleanup-error", errors);
    return g_test_run();
}
