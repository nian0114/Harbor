/* Test the actual Linux host-to-hop adapter without display or Secret Service.
 * Section GC removes unrelated view/controller operations. */
#include "../src/hb-conn.c"
#include <glib/gstdio.h>
#include <sqlite3.h>
#include "../../core/src/session_priv.h"

HbShareService *hb_share_service_default(void) { return NULL; }
void hb_share_service_stop_session(HbShareService *service, hb_session *session)
{ (void)service; (void)session; }

static hb_vault *vault;
static gboolean allow_store_list;
hb_vault *hb_store_vault(HbStore *store)
{
    (void)store;
    return vault;
}

static void test_key_reference(gconstpointer data)
{
    gboolean certificate = GPOINTER_TO_INT(data);
    char *dir = g_dir_make_tmp("harbor-conn-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    hb_obj *key = hb_obj_new("key"), *host = hb_obj_new("host");
    hb_obj_set_str(key, "certificate", "certificate-adapter-fixture");
    g_assert_cmpint(hb_vault_create_key(vault, key, "private-adapter-fixture",
                                       "passphrase-adapter-fixture"), ==, HB_OK);
    hb_obj_set_str(host, "auth", certificate ? "cert" : "key");
    hb_obj_set_str(host, "key_id", hb_obj_id(key));
    hb_obj_set_str(host, "address", "localhost");
    HbConnCtl ctl = {0};
    ConnCtx *ctx = g_new0(ConnCtx, 1);
    hb_ssh_hop hop;
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_cmpint(hop.auth, ==, HB_SSH_AUTH_KEY);
    g_assert_cmpstr(hop.privkey, ==, "private-adapter-fixture");
    g_assert_cmpstr(hop.passphrase, ==, "passphrase-adapter-fixture");
    if (certificate)
        g_assert_cmpstr(hop.certificate, ==, "certificate-adapter-fixture");
    else
        g_assert_null(hop.certificate);
    conn_ctx_free(ctx);

    /* Delete directly to simulate a stale saved host or already-open form. */
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(key)), ==, HB_OK);
    char *undo_secret = hb_vault_get_secret(vault, hb_obj_id(key), "private");
    g_assert_nonnull(undo_secret);
    hb_secret_free(undo_secret);
    ctx = g_new0(ConnCtx, 1);
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_cmpint(hop.auth, ==, HB_SSH_AUTH_KEY);
    g_assert_null(hop.privkey);
    g_assert_null(hop.identity_file);
    g_assert_null(hop.passphrase);
    g_assert_null(hop.certificate);
    g_assert_cmpuint(ctx->nsec, ==, 0);
    conn_ctx_free(ctx);

    g_assert_cmpint(hb_vault_undelete(vault, hb_obj_id(key)), ==, HB_OK);
    ctx = g_new0(ConnCtx, 1);
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_cmpstr(hop.privkey, ==, "private-adapter-fixture");
    conn_ctx_free(ctx);
    hb_obj_set_str(host, "key_id", "missing-key");
    ctx = g_new0(ConnCtx, 1);
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_null(hop.privkey);
    g_assert_null(hop.identity_file);
    conn_ctx_free(ctx);

    hb_obj_free(host); hb_obj_free(key);
    hb_vault_close(vault); vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

static void test_certificate_file(void)
{
    HbConnCtl ctl = {0};
    hb_obj *host = hb_obj_new("host");
    hb_obj_set_str(host, "auth", "cert");
    hb_obj_set_str(host, "identity_file", "/fixture/private");
    hb_obj_set_str(host, "certificate_file", "/fixture/cert.pub");
    ConnCtx *ctx = g_new0(ConnCtx, 1);
    hb_ssh_hop hop;
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_cmpint(hop.auth, ==, HB_SSH_AUTH_KEY);
    g_assert_cmpstr(hop.identity_file, ==, "/fixture/private");
    g_assert_cmpstr(hop.certificate_file, ==, "/fixture/cert.pub");
    /* File path is owned independently of mutable host data. */
    hb_obj_set_str(host, "certificate_file", NULL);
    g_assert_cmpstr(hop.certificate_file, ==, "/fixture/cert.pub");
    conn_ctx_free(ctx);
    ctx = g_new0(ConnCtx, 1);
    host_to_hop(&ctl, ctx, host, &hop);
    g_assert_nonnull(hop.certificate);
    g_assert_cmpstr(hop.certificate, ==, "");
    conn_ctx_free(ctx); hb_obj_free(host);
}

static void test_certificate_confirmation(void)
{
    char *dir = g_dir_make_tmp("harbor-confirm-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    hb_obj *key = hb_obj_new("key"), *target = hb_obj_new("host"), *jump = hb_obj_new("host");
    hb_obj_set_str(key, "name", "confirmed-key");
    hb_obj_set_bool(key, "confirm", true);
    g_assert_cmpint(hb_vault_create_key(vault, key, "confirm-private-fixture", NULL), ==, HB_OK);
    hb_obj *hosts[] = {target, jump};
    for (guint i = 0; i < G_N_ELEMENTS(hosts); i++) {
        hb_obj_set_str(hosts[i], "auth", "cert");
        hb_obj_set_str(hosts[i], "key_id", hb_obj_id(key));
        hb_obj_set_str(hosts[i], "user", "alice");
        hb_obj_set_str(hosts[i], "name", i ? "jump" : "target");
    }
    const char *jumps[] = { hb_obj_id(jump) };
    hb_obj_set_strv(target, "jump", jumps, 1);
    g_assert_cmpint(hb_vault_put(vault, jump), ==, HB_OK);
    g_assert_cmpint(hb_vault_put(vault, target), ==, HB_OK);
    HbConnCtl ctl = {0};
    ctl.host_id = (char *)hb_obj_id(target);
    GPtrArray *lines = collect_confirm_keys(&ctl);
    g_assert_nonnull(lines);
    g_assert_cmpuint(lines->len, ==, 2);
    g_assert_nonnull(strstr(g_ptr_array_index(lines, 0), "jump"));
    g_assert_nonnull(strstr(g_ptr_array_index(lines, 1), "target"));
    g_ptr_array_unref(lines);

    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(target)), ==, HB_OK);
    g_assert_null(collect_confirm_keys(&ctl));
    g_assert_cmpint(hb_vault_undelete(vault, hb_obj_id(target)), ==, HB_OK);

    /* Plain key authentication still requires confirmation. */
    hb_obj_set_str(target, "auth", "key");
    g_assert_cmpint(hb_vault_put(vault, target), ==, HB_OK);
    lines = collect_confirm_keys(&ctl);
    g_assert_nonnull(lines);
    g_assert_cmpuint(lines->len, ==, 2);
    g_ptr_array_unref(lines);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(jump)), ==, HB_OK);
    lines = collect_confirm_keys(&ctl);
    g_assert_nonnull(lines);
    g_assert_cmpuint(lines->len, ==, 1);
    g_ptr_array_unref(lines);

    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(key)), ==, HB_OK);
    g_assert_null(collect_confirm_keys(&ctl));
    g_assert_cmpint(hb_vault_undelete(vault, hb_obj_id(key)), ==, HB_OK);
    hb_obj_set_bool(key, "confirm", false);
    g_assert_cmpint(hb_vault_put(vault, key), ==, HB_OK);
    g_assert_null(collect_confirm_keys(&ctl));
    hb_obj_free(key); hb_obj_free(target); hb_obj_free(jump);
    hb_vault_close(vault); vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

/* Allocate the controller-sized state with a plain GObject lifetime: these
 * callback tests must not pull in GUI/service startup or real sessions. */
static HbConnCtl *reply_fixture(void)
{
    static GType type;
    if (!type)
        type = g_type_register_static_simple(G_TYPE_OBJECT, "ConnReplyFixture",
            sizeof(GObjectClass), NULL, sizeof(HbConnCtl), NULL, 0);
    return g_object_new(type, NULL);
}

hb_obj **hb_store_list(HbStore *store, const char *type, size_t *n)
{
    (void)store;
    if (allow_store_list) {
        hb_obj **out = NULL;
        g_assert_cmpint(hb_vault_list(vault, type, &out, n), ==, HB_OK);
        return out;
    }
    g_error("stale callback accessed the Store");
    return NULL;
}

void hb_toast(GtkWidget *widget, const char *text)
{
    (void)widget; (void)text;
    g_error("stale callback displayed feedback");
}

static void test_stale_reply(gconstpointer data)
{
    guint boundary = GPOINTER_TO_UINT(data);
    HbConnCtl *c = reply_fixture();
    c->awaiting_reply = TRUE;
    c->pend_key_id = g_strdup("new-key");
    c->prompt_key_id = g_strdup("new-key");
    c->pend_is_pass = TRUE;
    c->prompt_remember_allowed = TRUE;
    c->pending_line = g_strdup("new-hostkey");
    c->pend_secret = g_strdup("new-secret");
    ConnReply *pw = conn_reply_new(c);
    ConnReply *tofu = conn_reply_new(c);
    ConnReply *changed = conn_reply_new(c);
    ConnReply *current = conn_reply_new(c);
    /* All were issued by the same visible prompt for this boundary test. */
    pw->serial = tofu->serial = changed->serial = current->serial;
    g_assert_true(conn_reply_current(pw));
    g_assert_true(conn_reply_current(tofu));
    g_assert_true(conn_reply_current(changed));
    g_assert_true(conn_reply_current(current));
    if (boundary == 0) c->attempt++;       /* restart/cancel/transfer */
    if (boundary == 1) c->dialog_serial++; /* another dialog */
    if (boundary == 2) c->sess = (hb_session *)c; /* replaced session identity */
    g_assert_false(conn_reply_current(current));
    on_pw_done("old-secret", TRUE, pw);
    on_tofu_done(2, tofu); /* must not save a host fingerprint */
    on_hk_changed_done(TRUE, changed);
    g_assert_true(c->awaiting_reply);
    g_assert_cmpstr(c->pend_secret, ==, "new-secret");
    g_assert_cmpstr(c->pending_line, ==, "new-hostkey");
    g_assert_null(c->fill_pass);
    g_assert_null(c->fill_key_id);
    conn_reply_free(current);
    g_free(c->pend_key_id); g_free(c->prompt_key_id);
    wipe_free(c->pend_secret); g_free(c->pending_line);
    g_object_unref(c);
}

static void test_remember_policy(void)
{
    HbConnCtl *c = reply_fixture();
    c->pend_key_id = g_strdup("ask-host");
    c->prompt_remember_allowed = FALSE;
    on_pw_done("ephemeral-password", TRUE, conn_reply_new(c));
    g_assert_null(c->pend_secret);
    c->prompt_remember_allowed = TRUE;
    on_pw_done("remembered-after-connect", TRUE, conn_reply_new(c));
    g_assert_cmpstr(c->pend_secret, ==, "remembered-after-connect");
    wipe_free(c->pend_secret); g_free(c->pend_key_id);
    g_object_unref(c);
}

static void test_attempt_secret_cleanup(void)
{
    HbConnCtl *c = reply_fixture();
    c->pend_secret = g_strdup("old-password");
    c->fill_pass = g_strdup("old-passphrase");
    c->pend_key_id = g_strdup("old-owner");
    c->prompt_key_id = g_strdup("old-owner");
    c->fill_key_id = g_strdup("old-owner");
    c->pending_line = g_strdup("old-hostkey");
    c->pending_host = g_strdup("old-host");
    c->pending_keyfp = g_strdup("old-fingerprint");
    ConnReply *reply = conn_reply_new(c); /* includes pre-session key confirm */
    g_assert_true(conn_reply_current(reply));
    invalidate_attempt(c);
    g_assert_false(conn_reply_current(reply));
    g_assert_null(c->pend_secret); g_assert_null(c->fill_pass);
    g_assert_null(c->pend_key_id); g_assert_null(c->prompt_key_id);
    g_assert_null(c->fill_key_id);
    g_assert_null(c->pending_line); g_assert_null(c->pending_host);
    g_assert_null(c->pending_keyfp);
    on_pw_done("late-old-password", TRUE, reply);
    g_assert_null(c->pend_secret);
    g_object_unref(c);
}

static void queue_secret(HbConnCtl *c, const char *id)
{
    c->pend_key_id = g_strdup(id);
    c->pend_secret = g_strdup("next-secret");
}

static void test_connected_secret_write(gconstpointer data)
{
    gboolean key_mode = GPOINTER_TO_INT(data);
    char *dir = g_dir_make_tmp("harbor-remember-XXXXXX", NULL);
    g_assert_nonnull(dir);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    hb_obj *owner = hb_obj_new(key_mode ? "key" : "host");
    const char *field = key_mode ? "passphrase" : "password";
    hb_obj_set_str(owner, "auth", "password");
    g_assert_cmpint(hb_vault_put(vault, owner), ==, HB_OK);
    g_assert_cmpint(hb_vault_set_secret(vault, hb_obj_id(owner), field, "original-secret"), ==, HB_OK);
    sqlite3 *db = NULL;
    g_assert_cmpint(sqlite3_open(path, &db), ==, SQLITE_OK);
    g_assert_cmpint(sqlite3_exec(db,
        "CREATE TRIGGER deny_remember BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), ==, SQLITE_OK);
    HbConnCtl c = {0};
    c.pend_is_pass = key_mode;
    queue_secret(&c, hb_obj_id(owner));
    g_assert_cmpint(save_pending_secret(&c), ==, HB_ERR_DB);
    g_assert_null(c.pend_secret); g_assert_null(c.pend_key_id);
    char *saved = hb_vault_get_secret(vault, hb_obj_id(owner), field);
    g_assert_cmpstr(saved, ==, "original-secret"); hb_secret_free(saved);
    g_assert_cmpint(sqlite3_exec(db, "DROP TRIGGER deny_remember", NULL, NULL, NULL), ==, SQLITE_OK);
    queue_secret(&c, hb_obj_id(owner));
    g_assert_cmpint(save_pending_secret(&c), ==, HB_OK);
    g_assert_null(c.pend_secret); g_assert_null(c.pend_key_id);
    saved = hb_vault_get_secret(vault, hb_obj_id(owner), field);
    g_assert_cmpstr(saved, ==, "next-secret"); hb_secret_free(saved);
    if (!key_mode) {
        hb_obj_set_str(owner, "auth", "ask");
        g_assert_cmpint(hb_vault_put(vault, owner), ==, HB_OK);
        queue_secret(&c, hb_obj_id(owner));
        g_assert_cmpint(save_pending_secret(&c), ==, HB_ERR_INVALID);
        g_assert_null(c.pend_secret); g_assert_null(c.pend_key_id);
    }
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(owner)), ==, HB_OK);
    queue_secret(&c, hb_obj_id(owner));
    g_assert_cmpint(save_pending_secret(&c), ==, HB_ERR_NOT_FOUND);
    g_assert_null(c.pend_secret); g_assert_null(c.pend_key_id);
    hb_obj *deleted = NULL;
    g_assert_cmpint(hb_vault_get(vault, hb_obj_id(owner), &deleted), ==, HB_OK);
    g_assert_true(hb_obj_tombstone(deleted)); hb_obj_free(deleted);
    queue_secret(&c, "missing-owner");
    g_assert_cmpint(save_pending_secret(&c), ==, HB_ERR_NOT_FOUND);
    g_assert_null(c.pend_secret); g_assert_null(c.pend_key_id);
    hb_obj_free(owner); sqlite3_close(db); hb_vault_close(vault); vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
    g_free(path); g_free(dir);
}

static int stop_fixture_connect(void *data, hb_session *session)
{
    (void)data;
    hb__session_reply_reset(session, HB__REPLY_HOSTKEY);
    hb__session_emit(session, HB_SESS_EV_HOSTKEY, 0, 0, "fixture", NULL);
    int accepted = 0;
    hb__session_reply_wait(session, &accepted, NULL);
    return -1;
}

static void test_stop_attempt(void)
{
    HbConnCtl *ctl = reply_fixture();
    hb_vt *vt = hb_vt_new(24, 80, 100);
    hb_vt_feed(vt, "retained history", 16);
    hb_session_transport transport = {.connect = stop_fixture_connect};
    ctl->sess = hb_session_new_transport(&transport, 24, 80, 100, vt);
    g_assert_nonnull(ctl->sess);
    gboolean prompted = FALSE;
    gint64 end = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
    while (!prompted && g_get_monotonic_time() < end) {
        hb_sess_event event;
        while (hb_session_next_event(ctl->sess, &event)) {
            prompted |= event.type == HB_SESS_EV_HOSTKEY;
            hb_sess_event_clear(&event);
        }
        if (!prompted) g_usleep(1000);
    }
    g_assert_true(prompted);
    ctl->awaiting_reply = TRUE;
    ctl->pend_secret = g_strdup("temporary password");
    ConnReply *reply = conn_reply_new(ctl);
    g_assert_true(hb_conn_ctl_stop(ctl) == vt);
    g_assert_true(ctl->stopped);
    g_assert_false(ctl->awaiting_reply);
    g_assert_null(ctl->pend_secret);
    g_assert_false(hb_session_alive(ctl->sess));
    g_assert_false(conn_reply_current(reply));
    on_pw_done("late password", TRUE, reply);
    g_assert_null(ctl->pend_secret);

    hb_vt *retained = NULL;
    end = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
    while (!retained && g_get_monotonic_time() < end) {
        retained = hb_session_steal_vt(ctl->sess);
        if (!retained) g_usleep(1000);
    }
    g_assert_true(retained == vt);
    char *snapshot = NULL; size_t size = 0;
    hb_vt_snapshot_ansi(retained, 100, &snapshot, &size);
    g_assert_nonnull(strstr(snapshot, "retained history"));
    free(snapshot);
    hb_session_free(ctl->sess); ctl->sess = NULL;
    /* Pre-session key confirmation can also own the retained history. */
    ctl->reuse_vt = retained;
    g_assert_true(hb_conn_ctl_stop(ctl) == retained);
    hb_vt_free(retained); ctl->reuse_vt = NULL;
    g_object_unref(ctl);
}

static void test_host_liveness(void)
{
    char *dir = g_dir_make_tmp("harbor-live-host-XXXXXX", NULL);
    char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    hb_obj *target = hb_obj_new("host"), *jump = hb_obj_new("host"), *wrong = hb_obj_new("snippet");
    hb_obj *objects[] = {target, jump, wrong};
    for (guint i=0; i<G_N_ELEMENTS(objects); i++) {
        hb_obj_set_str(objects[i], "address", "fixture.invalid");
        hb_obj_set_str(objects[i], "auth", "password");
        g_assert_cmpint(hb_vault_put(vault, objects[i]), ==, HB_OK);
        g_assert_cmpint(hb_vault_set_secret(vault, hb_obj_id(objects[i]), "password", "fixture-secret"), ==, HB_OK);
    }
    const char *jumps[] = {hb_obj_id(jump)};
    hb_obj_set_strv(target, "jump", jumps, 1);
    g_assert_cmpint(hb_vault_put(vault, target), ==, HB_OK);
    HbConnCtl ctl = {0};
    ctl.host_id = (char *)hb_obj_id(target);
    allow_store_list = TRUE;
    hb_obj *loaded = NULL;
    ConnCtx *ctx = build_ctx(&ctl, &loaded);
    g_assert_nonnull(ctx->o.target.host);
    g_assert_cmpuint(ctx->o.njumps, ==, 1);
    g_assert_cmpuint(ctx->nsec, ==, 2);
    conn_ctx_free(ctx); hb_obj_free(loaded);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(target)), ==, HB_OK);
    ctx = build_ctx(&ctl, &loaded);
    g_assert_null(ctx->o.target.host);
    g_assert_cmpuint(ctx->nsec, ==, 0);
    conn_ctx_free(ctx); hb_obj_free(loaded);
    g_assert_cmpint(hb_vault_undelete(vault, hb_obj_id(target)), ==, HB_OK);
    g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(jump)), ==, HB_OK);
    for (guint i=0; i<3; i++) {
        const char *id = i == 0 ? hb_obj_id(jump) : i == 1 ? hb_obj_id(wrong) : "missing-host";
        jumps[0] = id;
        hb_obj_set_strv(target, "jump", jumps, 1);
        g_assert_cmpint(hb_vault_put(vault, target), ==, HB_OK);
        ctx = build_ctx(&ctl, &loaded);
        g_assert_cmpstr(ctx->missing_jump, ==, id);
        g_assert_cmpuint(ctx->o.njumps, ==, 0);
        g_assert_cmpuint(ctx->nsec, ==, 1); /* no secret from the invalid hop */
        conn_ctx_free(ctx); hb_obj_free(loaded);
        if (i) {
            ctl.host_id = (char *)id;
            ctx = build_ctx(&ctl, &loaded);
            g_assert_null(ctx->o.target.host);
            g_assert_cmpuint(ctx->nsec, ==, 0);
            conn_ctx_free(ctx); hb_obj_free(loaded);
            ctl.host_id = (char *)hb_obj_id(target);
        }
    }
    g_assert_cmpint(hb_vault_undelete(vault, hb_obj_id(jump)), ==, HB_OK);
    jumps[0] = hb_obj_id(jump);
    hb_obj_set_strv(target, "jump", jumps, 1);
    g_assert_cmpint(hb_vault_put(vault, target), ==, HB_OK);
    ctx = build_ctx(&ctl, &loaded);
    g_assert_null(ctx->missing_jump);
    g_assert_cmpuint(ctx->o.njumps, ==, 1);
    g_assert_cmpuint(ctx->nsec, ==, 2); /* undo restores legitimate use */
    conn_ctx_free(ctx); hb_obj_free(loaded);
    allow_store_list = FALSE;
    for (guint i=0; i<G_N_ELEMENTS(objects); i++) hb_obj_free(objects[i]);
    hb_vault_close(vault); vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0); g_free(path); g_free(dir);
}

static void shared_password(void)
{
    g_autofree char *dir = g_dir_make_tmp("harbor-cred-XXXXXX", NULL);
    g_autofree char *path = g_build_filename(dir, "vault.db", NULL);
    const uint8_t dek[32] = {0};
    g_assert_cmpint(hb_vault_open(path, dek, &vault), ==, HB_OK);
    hb_obj *cred = hb_obj_new("cred"), *host = hb_obj_new("host");
    hb_obj_set_str(cred, "name", "fixture");
    g_assert_cmpint(hb_vault_create_credential(vault, cred, "shared"), ==, HB_OK);
    hb_obj_set_str(host, "address", "localhost");
    hb_obj_set_str(host, "cred_id", hb_obj_id(cred));
    g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
    g_assert_cmpint(hb_vault_set_secret(vault, hb_obj_id(host), "password", "stale"), ==, HB_OK);
    const char *modes[] = {"password", "auto", "ask", "password", "auto"};
    const char *expected[] = {"shared", "updated", NULL, NULL, NULL};
    HbConnCtl ctl = {0};
    for (guint i = 0; i < G_N_ELEMENTS(modes); i++) {
        if (i == 1) g_assert_cmpint(hb_vault_update_credential(vault, hb_obj_id(cred), "fixture", "updated"), ==, HB_OK);
        if (i == 3) g_assert_cmpint(hb_vault_delete(vault, hb_obj_id(cred)), ==, HB_OK);
        hb_obj_set_str(host, "auth", modes[i]);
        g_assert_cmpint(hb_vault_put(vault, host), ==, HB_OK);
        ConnCtx *ctx = g_new0(ConnCtx, 1);
        hb_ssh_hop hop;
        host_to_hop(&ctl, ctx, host, &hop);
        g_assert_cmpstr(hop.password, ==, expected[i]);
        conn_ctx_free(ctx);
    }
    hb_obj_free(cred); hb_obj_free(host); hb_vault_close(vault); vault = NULL;
    g_remove(path); g_assert_cmpint(g_rmdir(dir), ==, 0);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    hb_core_init();
    g_test_add_func("/conn/shared-password", shared_password);
    g_test_add_func("/conn/host/live-delete-undo-and-type", test_host_liveness);
    g_test_add_func("/conn/stop/auth-wait-and-history", test_stop_attempt);
    g_test_add_data_func("/conn/key/live-delete-undo", GINT_TO_POINTER(0), test_key_reference);
    g_test_add_data_func("/conn/cert/live-delete-undo", GINT_TO_POINTER(1), test_key_reference);
    g_test_add_func("/conn/cert/file-and-missing", test_certificate_file);
    g_test_add_func("/conn/cert/confirmation-target-and-jump", test_certificate_confirmation);
    g_test_add_data_func("/conn/reply/stale-attempt", GUINT_TO_POINTER(0), test_stale_reply);
    g_test_add_data_func("/conn/reply/stale-dialog", GUINT_TO_POINTER(1), test_stale_reply);
    g_test_add_data_func("/conn/reply/stale-session", GUINT_TO_POINTER(2), test_stale_reply);
    g_test_add_func("/conn/reply/remember-policy", test_remember_policy);
    g_test_add_func("/conn/reply/attempt-secret-cleanup", test_attempt_secret_cleanup);
    g_test_add_data_func("/conn/remember/password-write-failure", GINT_TO_POINTER(0), test_connected_secret_write);
    g_test_add_data_func("/conn/remember/passphrase-write-failure", GINT_TO_POINTER(1), test_connected_secret_write);
    return g_test_run();
}
