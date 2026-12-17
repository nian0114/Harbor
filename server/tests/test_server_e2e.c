/* harbor-server ↔ harbor-core 互通测试：用真实 hb_sync_* 客户端加密栈
 * 对真实服务端做 register/login/push/pull 往返。 */

#include <harbor/backup.h>
#include <harbor/sync.h>
#include <harbor/vault.h>
#include <json-glib/json-glib.h>
#include <libsoup/soup.h>
#include <signal.h>
#include <sodium.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>

static int t_failures, t_checks;

#define CHECK(cond)                                                       \
    do {                                                                  \
        t_checks++;                                                       \
        if (!(cond)) {                                                    \
            t_failures++;                                                 \
            fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__,        \
                    __LINE__, #cond);                                     \
        }                                                                 \
    } while (0)
#define CHECK_EQ_INT(a, b)                                                \
    do {                                                                  \
        t_checks++;                                                       \
        long long _a = (long long)(a), _b = (long long)(b);               \
        if (_a != _b) {                                                   \
            t_failures++;                                                 \
            fprintf(stderr,                                               \
                    "%s:%d: CHECK_EQ_INT failed: %s=%lld %s=%lld\n",      \
                    __FILE__, __LINE__, #a, _a, #b, _b);                  \
        }                                                                 \
    } while (0)
#define CHECK_EQ_STR(a, b)                                                \
    do {                                                                  \
        t_checks++;                                                       \
        const char *_a = (a), *_b = (b);                                  \
        if ((_a == NULL) != (_b == NULL) ||                               \
            (_a && _b && strcmp(_a, _b))) {                               \
            t_failures++;                                                 \
            fprintf(stderr,                                               \
                    "%s:%d: CHECK_EQ_STR failed: %s='%s' %s='%s'\n",      \
                    __FILE__, __LINE__, #a, _a, #b, _b);                  \
        }                                                                 \
    } while (0)

static SoupSession *g_sess;
static char *g_base;
static GPid g_pid = -1;
static char *g_dir;
static char *g_srv_log;

static char *http_req(const char *method, const char *path,
                      const char *body, const char *token, guint *status)
{
    g_autofree char *url = g_strconcat(g_base, path, NULL);
    SoupMessage *m = soup_message_new(method, url);
    GBytes *rb;
    gsize bn;
    char *out = NULL;
    if (token) {
        g_autofree char *a = g_strdup_printf("Bearer %s", token);
        soup_message_headers_append(soup_message_get_request_headers(m),
                                    "Authorization", a);
    }
    if (body) {
        GBytes *bb = g_bytes_new(body, strlen(body));
        soup_message_set_request_body_from_bytes(m, "application/json", bb);
        g_bytes_unref(bb);
    }
    rb = soup_session_send_and_read(g_sess, m, NULL, NULL);
    *status = soup_message_get_status(m);
    if (rb) {
        const char *d = g_bytes_get_data(rb, &bn);
        out = g_malloc(bn + 1);
        memcpy(out, d, bn);
        out[bn] = 0;
        g_bytes_unref(rb);
    }
    g_object_unref(m);
    return out;
}

static int free_port(void)
{
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = {0};
    socklen_t l = sizeof a;
    int port;
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    bind(fd, (struct sockaddr *)&a, sizeof a);
    getsockname(fd, (struct sockaddr *)&a, &l);
    port = ntohs(a.sin_port);
    close(fd);
    return port;
}

static void start_server(void)
{
    int port = free_port();
    char **env, *listen_a, **argv;
    char dir[] = "/tmp/hbsrv-e2e-XXXXXX";
    CHECK(port > 0);
    if (!mkdtemp(dir)) { CHECK(0); return; }
    g_dir = strdup(dir);
    g_base = g_strdup_printf("http://127.0.0.1:%d", port);
    listen_a = g_strdup_printf("127.0.0.1:%d", port);
    env = g_environ_setenv(g_get_environ(), "HARBOR_SERVER_TEST_LOCK_MS",
                           "200", TRUE);
    env = g_environ_setenv(env, "HARBOR_SERVER_TEST_IP_LIMIT", "10000",
                           TRUE);
    argv = g_new0(char *, 9);
    argv[0] = (char *)SERVER_BIN;
    argv[1] = "--listen";
    argv[2] = listen_a;
    argv[3] = "--data";
    argv[4] = g_dir;
    argv[5] = "--log-level";
    argv[6] = "debug";
    g_srv_log = g_build_filename(g_dir, "server.log", NULL);
    {
        int lfd = open(g_srv_log, O_WRONLY | O_CREAT | O_APPEND, 0600);
        int efd = lfd >= 0 ? dup(lfd) : -1;
        if (!g_spawn_async_with_fds(NULL, argv, env,
                                    G_SPAWN_DO_NOT_REAP_CHILD, NULL, NULL,
                                    &g_pid, -1, lfd, efd, NULL)) {
            CHECK(0);
            if (lfd >= 0) close(lfd);
            if (efd >= 0) close(efd);
            return;
        }
        if (lfd >= 0) close(lfd);
        if (efd >= 0) close(efd);
    }
    for (int i = 0; i < 100; i++) {
        guint st;
        char *r = http_req(SOUP_METHOD_POST, "/v1/prelogin",
                           "{\"email\":\"w@u.p\"}", NULL, &st);
        if (r) { g_free(r); break; }
        g_usleep(50000);
    }
    g_free(listen_a);
    g_free(argv);
    g_strfreev(env);
}


/* ============================ G3 隐私回归 ============================ */

static bool bytes_has(const uint8_t *d, size_t n, const void *needle,
                      size_t nl)
{
    if (!nl || n < nl) return false;
    return memmem(d, n, needle, nl) != NULL;
}

#include "privacy_scan.h"

static bool file_has(const char *path, const void *needle, size_t nl)
{
    gchar *d = NULL;
    gsize n = 0;
    bool found;
    if (!privacy_read(path, &d, &n))
        return false;
    found = bytes_has((const uint8_t *)d, n, needle, nl);
    g_free(d);
    return found;
}

static bool file_has_str(const char *path, const char *needle)
{
    return file_has(path, needle, strlen(needle));
}

static bool server_files_has_str(const char *needle)
{
    char *paths[5];
    const char *names[5] = {
        "harbor-server.db", "harbor-server.db-wal",
        "harbor-server.db-shm", "server.log", "server.secret"
    };
    bool found = false;
    int i;
    for (i = 0; i < 5; i++) {
        paths[i] = g_build_filename(g_dir, names[i], NULL);
        if (file_has_str(paths[i], needle))
            found = true;
    }
    for (i = 0; i < 5; i++)
        g_free(paths[i]);
    return found;
}

static bool server_files_has_bytes(const void *needle, size_t nl)
{
    char *paths[5];
    const char *names[5] = {
        "harbor-server.db", "harbor-server.db-wal",
        "harbor-server.db-shm", "server.log", "server.secret"
    };
    bool found = false;
    int i;
    for (i = 0; i < 5; i++) {
        paths[i] = g_build_filename(g_dir, names[i], NULL);
        if (file_has(paths[i], needle, nl))
            found = true;
    }
    for (i = 0; i < 5; i++)
        g_free(paths[i]);
    return found;
}

static bool vault_files_has_str(const char *dbpath, const char *needle)
{
    char *paths[3];
    int i;
    bool found = false;
    paths[0] = g_strdup(dbpath);
    paths[1] = g_strdup_printf("%s-wal", dbpath);
    paths[2] = g_strdup_printf("%s-shm", dbpath);
    for (i = 0; i < 3; i++) {
        GError *error = NULL;
        gchar *data = NULL;
        gsize len = 0;
        if (g_file_get_contents(paths[i], &data, &len, &error)) {
            found |= bytes_has((const uint8_t *)data, len, needle, strlen(needle));
            g_free(data);
        } else {
            /* SQLite may omit the sidecars, but the main DB must exist. */
            if (i == 0 || !g_error_matches(error, G_FILE_ERROR, G_FILE_ERROR_NOENT)) {
                g_printerr("Vault scan failed: %s\n", error->message);
                CHECK(false);
            }
            g_clear_error(&error);
        }
    }
    for (i = 0; i < 3; i++)
        g_free(paths[i]);
    return found;
}

static char *b64u(const uint8_t *d, size_t n)
{
    size_t sz = sodium_base64_encoded_len(
        n, sodium_base64_VARIANT_URLSAFE_NO_PADDING);
    char *o = malloc(sz);
    if (o)
        sodium_bin2base64(o, sz, d, n,
                          sodium_base64_VARIANT_URLSAFE_NO_PADDING);
    return o;
}

static bool sync_push_all(hb_sync *s, const char *token, guint *status_out)
{
    int tries;
    *status_out = 0;
    for (tries = 0; tries < 5; tries++) {
        hb_sync_push *p = NULL;
        bool retry = false;
        guint st = 0;
        char *resp;
        hb_err e;
        if (hb_sync_build_push(s, &p) != HB_OK)
            return false;
        if (!p)
            return true;
        resp = http_req(SOUP_METHOD_POST, "/v1/objects",
                        hb_sync_push_body(p), token, &st);
        *status_out = st;
        if (st != 200) {
            g_free(resp);
            hb_sync_push_free(p);
            return false;
        }
        e = hb_sync_apply_push(s, p, resp, &retry);
        g_free(resp);
        hb_sync_push_free(p);
        if (e != HB_OK)
            return false;
        if (!retry)
            return true;
    }
    return false;
}

static bool sync_pull_all(hb_sync *s, const char *token, size_t *applied)
{
    int guard;
    for (guard = 0; guard < 20; guard++) {
        char *path = NULL;
        char *resp;
        guint st = 0;
        hb_sync_pull_stats ps;
        if (hb_sync_pull_path(s, &path) != HB_OK)
            return false;
        resp = http_req(SOUP_METHOD_GET, path, NULL, token, &st);
        free(path);
        if (st != 200) {
            g_free(resp);
            return false;
        }
        if (hb_sync_apply_pull(s, resp, &ps) != HB_OK) {
            g_free(resp);
            return false;
        }
        g_free(resp);
        if (applied) *applied += ps.applied;
        if (!ps.more)
            return true;
    }
    return false;
}

static bool count_log_cb(const hb_log *l, void *ud)
{
    (void)l;
    (*(int *)ud)++;
    return true;
}

static bool count_history_cb(const hb_history_entry *e, void *ud)
{
    (void)e;
    (*(int *)ud)++;
    return true;
}

static const char *const G3_MARKERS[] = {
    "G3-PW-A1-hunter2", "G3-WRONG-PW-0001", "G3-PW-NEW2-hunter2",
    "G3-BACKUP-PW-5d2a",
    "G3-HOSTPW-9f3a", "G3-PRIVKEY-7c2d", "G3-KEYPASS-4e8b",
    "G3-CREDPW-2a6c", "G3-SNIPPET-5b1d", "G3-HISTORY-8d4e",
    "G3-LOGREASON-3f7a", "G3-HOSTNAME-6c9b", "G3-A-CONFLICT",
    "G3-B-CONFLICT", "G3-A-CONFLICT-PW", "G3-B-CONFLICT-PW",
    "G3-FWDHOST-1a2b", "G3-KNOWNKEY-9e0f", "G3-KNOWNLINE-9e0f",
    "G3-KNOWNHOST-9e0f", "g3-theme-7f1c", "G3-PUBKEY-8a1c",
    "G3-LOCAL-ONLY-PATH",
};

static void t_g3_privacy(void)
{
    const char *email = "g3@x.y";
    const char *pw = "G3-PW-A1-hunter2";
    const char *wrong_pw = "G3-WRONG-PW-0001";
    const char *new_pw = "G3-PW-NEW2-hunter2";
    const char *backup_pw = "G3-BACKUP-PW-5d2a";
    const char *host_pw = "G3-HOSTPW-9f3a";
    const char *privkey = "G3-PRIVKEY-7c2d-OPENSSH-PRIVATE";
    const char *keypass = "G3-KEYPASS-4e8b";
    const char *credpw = "G3-CREDPW-2a6c";
    const char *snippet_body = "G3-SNIPPET-5b1d";
    const char *hist_cmd = "echo G3-HISTORY-8d4e";
    const char *log_reason = "G3-LOGREASON-3f7a";
    const char *host_name = "G3-HOSTNAME-6c9b";
    const char *a_name = "G3-A-CONFLICT-NAME";
    const char *b_name = "G3-B-CONFLICT-NAME";
    const char *a_pw = "G3-A-CONFLICT-PW";
    const char *b_pw = "G3-B-CONFLICT-PW";
    const char *fwd_dest = "G3-FWDHOST-1a2b";
    const char *known_key = "G3-KNOWNKEY-9e0f";
    const char *known_line = "G3-KNOWNLINE-9e0f";
    const char *theme = "g3-theme-7f1c";
    char tmpa[] = "/tmp/hbv-g3a-XXXXXX.db";
    char tmpb[] = "/tmp/hbv-g3b-XXXXXX.db";
    char tmpc[] = "/tmp/hbv-g3c-XXXXXX.db";
    uint8_t dek_a[32], dek_b[32], dek_c[32], vk[32], vk_b[32];
    uint8_t salt[16], salt2[16];
    uint64_t ops = 0, mem = 0, ops2 = 0, mem2 = 0;
    hb_vault *va = NULL, *vb = NULL, *vc = NULL;
    hb_sync *sa = NULL, *sb = NULL;
    char *body = NULL, *words = NULL, *resp = NULL;
    char *acct_id = NULL, *dev_id = NULL, *token_a = NULL;
    char *acct_b = NULL, *dev_b = NULL, *token_b = NULL;
    char *acct_r = NULL, *dev_r = NULL, *token_r = NULL;
    char *host_id = NULL, *key_id = NULL, *cred_id = NULL;
    char *snippet_id = NULL, *fwd_id = NULL, *known_id = NULL;
    uint8_t *backup = NULL;
    size_t backup_len = 0;
    guint st = 0;
    size_t applied = 0;
    int i;
    {
        int fd;
        fd = mkstemps(tmpa, 3); close(fd); unlink(tmpa);
        fd = mkstemps(tmpb, 3); close(fd); unlink(tmpb);
        fd = mkstemps(tmpc, 3); close(fd); unlink(tmpc);
    }
    memset(dek_a, 0x3a, 32);
    memset(dek_b, 0x4b, 32);
    memset(dek_c, 0x5c, 32);

    /* ---- 注册 A：真实 core 加密栈 ---- */
    CHECK_EQ_INT(hb_sync_register_body(email, pw, "g3-dev-a", "macos",
                                       2, 67108864, &body, &words, vk),
                 HB_OK);
    CHECK(body && words);
    resp = http_req(SOUP_METHOD_POST, "/v1/register", body, NULL, &st);
    CHECK_EQ_INT(st, 200);
    CHECK_EQ_INT(hb_sync_auth_resp_parse(resp, &acct_id, &dev_id, &token_a),
                 HB_OK);
    g_free(resp);
    free(body); body = NULL;

    /* prelogin 取 KDF 参数（用于派生密钥材料做落盘扫描） */
    CHECK_EQ_INT(hb_sync_prelogin_body(email, &body), HB_OK);
    resp = http_req(SOUP_METHOD_POST, "/v1/prelogin", body, NULL, &st);
    CHECK_EQ_INT(st, 200);
    CHECK_EQ_INT(hb_sync_prelogin_parse(resp, salt, &ops, &mem), HB_OK);
    g_free(resp); free(body); body = NULL;

    /* ---- vault A：各类对象 + secret + history/logs ---- */
    CHECK_EQ_INT(hb_vault_open(tmpa, dek_a, &va), HB_OK);
    sa = hb_sync_new(va);
    CHECK_EQ_INT(hb_sync_set_vk(sa, vk), HB_OK);
    CHECK_EQ_INT(hb_sync_set_account(sa, acct_id, email, g_base, dev_id),
                 HB_OK);
    CHECK_EQ_INT(hb_sync_scope_set(sa, "history", true), HB_OK);
    CHECK_EQ_INT(hb_sync_scope_set(sa, "logs", true), HB_OK);
    {
        hb_obj *h = hb_obj_new("host");
        hb_obj_set_str(h, "name", host_name);
        hb_obj_set_str(h, "address", "10.20.30.40");
        hb_obj_set_int(h, "port", 2222);
        hb_obj_set_str(h, "user", "g3user");
        hb_obj_set_str(h, "proto", "ssh");
        hb_obj_set_str(h, "auth", "password");
        hb_obj_set_str(h, "identity_file", "G3-LOCAL-ONLY-PATH");
        CHECK_EQ_INT(hb_vault_put(va, h), HB_OK);
        host_id = strdup(hb_obj_id(h));
        hb_obj_free(h);
        CHECK_EQ_INT(hb_vault_set_secret(va, host_id, "password", host_pw),
                     HB_OK);
    }
    {
        hb_obj *k = hb_obj_new("key");
        hb_obj_set_str(k, "name", "g3-key");
        hb_obj_set_str(k, "kind", "ed25519");
        hb_obj_set_str(k, "public", "G3-PUBKEY-8a1c ssh-ed25519");
        hb_obj_set_str(k, "fingerprint", "SHA256:g3");
        CHECK_EQ_INT(hb_vault_create_key(va, k, privkey, keypass),
                     HB_OK);
        key_id = strdup(hb_obj_id(k));
        hb_obj_free(k);
    }
    {
        hb_obj *c = hb_obj_new("cred");
        hb_obj_set_str(c, "name", "g3-cred");
        hb_obj_set_int(c, "created", hb_now_ms());
        CHECK_EQ_INT(hb_vault_create_credential(va, c, credpw), HB_OK);
        cred_id = strdup(hb_obj_id(c));
        hb_obj_free(c);
    }
    {
        hb_obj *s = hb_obj_new("snippet");
        hb_obj_set_str(s, "title", "g3-snippet");
        hb_obj_set_str(s, "body", snippet_body);
        hb_obj_set_str(s, "scope", "global");
        CHECK_EQ_INT(hb_vault_put(va, s), HB_OK);
        snippet_id = strdup(hb_obj_id(s));
        hb_obj_free(s);
    }
    {
        hb_obj *f = hb_obj_new("forward");
        hb_obj_set_str(f, "kind", "local");
        hb_obj_set_str(f, "bind_addr", "127.0.0.1");
        hb_obj_set_int(f, "bind_port", 18080);
        hb_obj_set_str(f, "dest_addr", fwd_dest);
        hb_obj_set_int(f, "dest_port", 80);
        hb_obj_set_bool(f, "enabled", true);
        CHECK_EQ_INT(hb_vault_put(va, f), HB_OK);
        fwd_id = strdup(hb_obj_id(f));
        hb_obj_free(f);
    }
    {
        hb_obj *k = hb_obj_new("known");
        hb_obj_set_str(k, "host", "G3-KNOWNHOST-9e0f");
        hb_obj_set_int(k, "port", 22);
        hb_obj_set_str(k, "keytype", "ssh-ed25519");
        hb_obj_set_str(k, "key", known_key);
        hb_obj_set_str(k, "fingerprint", "SHA256:g3known");
        hb_obj_set_int(k, "added", hb_now_ms());
        hb_obj_set_str(k, "line", known_line);
        CHECK_EQ_INT(hb_vault_put(va, k), HB_OK);
        known_id = strdup(hb_obj_id(k));
        hb_obj_free(k);
    }
    {
        hb_obj *s = NULL;
        CHECK_EQ_INT(hb_vault_settings(va, &s), HB_OK);
        hb_obj_set_str(s, "theme", theme);
        hb_obj_set_int(s, "font_size", 19);
        CHECK_EQ_INT(hb_vault_put(va, s), HB_OK);
        hb_obj_free(s);
    }
    CHECK_EQ_INT(hb_vault_history_add(va, host_id, hist_cmd), HB_OK);
    {
        hb_log lg = {0};
        lg.ts = hb_now_ms();
        lg.user = "g3user";
        lg.host = "G3-LOG-HOST";
        lg.host_id = host_id;
        lg.proto = "ssh";
        lg.result = "error";
        lg.reason = log_reason;
        lg.duration_s = 7;
        lg.saved = true;
        CHECK_EQ_INT(hb_vault_log_add(va, &lg, NULL), HB_OK);
    }

    CHECK(!vault_files_has_str(tmpa, host_pw));
    CHECK(!vault_files_has_str(tmpa, privkey));
    CHECK(!vault_files_has_str(tmpa, keypass));
    CHECK(!vault_files_has_str(tmpa, credpw));

    /* 推送体本身不含任何合成明文/本地字段 */
    {
        hb_sync_push *p = NULL;
        const char *pb;
        CHECK_EQ_INT(hb_sync_build_push(sa, &p), HB_OK);
        CHECK(p != NULL);
        if (p) {
            pb = hb_sync_push_body(p);
            for (i = 0; i < (int)G_N_ELEMENTS(G3_MARKERS); i++)
                CHECK(!bytes_has((const uint8_t *)pb, strlen(pb),
                                 G3_MARKERS[i], strlen(G3_MARKERS[i])));
            resp = http_req(SOUP_METHOD_POST, "/v1/objects", pb, token_a,
                            &st);
            CHECK_EQ_INT(st, 200);
            {
                bool retry = false;
                CHECK_EQ_INT(hb_sync_apply_push(sa, p, resp, &retry),
                             HB_OK);
                CHECK(!retry);
            }
            g_free(resp); resp = NULL;
            hb_sync_push_free(p);
        }
    }

    /* ---- 设备 B：登录 → 拉取 → 验证全部对象与投影 ---- */
    {
        uint8_t wrap_key[32];
        bool totp_en = false;
        CHECK_EQ_INT(hb_sync_login_body(email, pw, salt, ops, mem, NULL,
                                        "g3-dev-b", "linux", &body,
                                        wrap_key),
                     HB_OK);
        resp = http_req(SOUP_METHOD_POST, "/v1/login", body, NULL, &st);
        CHECK_EQ_INT(st, 200);
        CHECK_EQ_INT(hb_sync_login_parse(resp, wrap_key, vk_b, &acct_b,
                                         &dev_b, &token_b, &totp_en),
                     HB_OK);
        g_free(resp); resp = NULL;
        free(body); body = NULL;
        CHECK_EQ_INT(memcmp(vk, vk_b, 32), 0);
        sodium_memzero(wrap_key, 32);
        CHECK_EQ_INT(hb_vault_open(tmpb, dek_b, &vb), HB_OK);
        sb = hb_sync_new(vb);
        CHECK_EQ_INT(hb_sync_set_vk(sb, vk_b), HB_OK);
        CHECK_EQ_INT(hb_sync_set_account(sb, acct_b, email, g_base, dev_b),
                     HB_OK);
        CHECK_EQ_INT(hb_sync_scope_set(sb, "history", true), HB_OK);
        CHECK_EQ_INT(hb_sync_scope_set(sb, "logs", true), HB_OK);
        CHECK(sync_pull_all(sb, token_b, &applied));
        CHECK(applied >= 9);
    }
    {
        char *sec;
        hb_obj *o = NULL;
        int n = 0;
        CHECK_EQ_INT(hb_vault_get(vb, host_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "name"), host_name);
        CHECK_EQ_STR(hb_obj_get_str(o, "address"), "10.20.30.40");
        CHECK(hb_obj_get_str(o, "identity_file") == NULL);
        hb_obj_free(o);
        sec = hb_vault_get_host_password(vb, host_id);
        CHECK_EQ_STR(sec, host_pw);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vb, key_id, "private");
        CHECK_EQ_STR(sec, privkey);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vb, key_id, "passphrase");
        CHECK_EQ_STR(sec, keypass);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vb, cred_id, "password");
        CHECK_EQ_STR(sec, credpw);
        hb_secret_free(sec);
        CHECK_EQ_INT(hb_vault_get(vb, snippet_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "body"), snippet_body);
        hb_obj_free(o);
        CHECK_EQ_INT(hb_vault_get(vb, fwd_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "dest_addr"), fwd_dest);
        CHECK(!hb_obj_get_bool(o, "enabled", false));
        hb_obj_free(o);
        CHECK_EQ_INT(hb_vault_get(vb, known_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "key"), known_key);
        hb_obj_free(o);
        CHECK_EQ_INT(hb_vault_get(vb, "settings", &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "theme"), theme);
        CHECK(!hb_obj_has(o, "font_size"));
        hb_obj_free(o);
        CHECK_EQ_INT(hb_vault_history_foreach(vb, hist_cmd, NULL,
                                              count_history_cb, &n),
                     HB_OK);
        CHECK_EQ_INT(n, 1);
        n = 0;
        CHECK_EQ_INT(hb_vault_log_foreach(vb, NULL, false, count_log_cb, &n),
                     HB_OK);
        CHECK_EQ_INT(n, 1);
        /* 本地 Vault 的 secret 列不得出现明文 */
        CHECK(!vault_files_has_str(tmpb, host_pw));
        CHECK(!vault_files_has_str(tmpb, privkey));
        CHECK(!vault_files_has_str(tmpb, keypass));
        CHECK(!vault_files_has_str(tmpb, credpw));
    }

    /* ---- 并发冲突：A/B 同改 name 与 password；loser secret 只加密保存 ---- */
    CHECK_EQ_INT(hb_vault_set_secret(va, host_id, "password", a_pw), HB_OK);
    CHECK(!vault_files_has_str(tmpa, a_pw));
    {
        hb_obj *o = NULL;
        CHECK_EQ_INT(hb_vault_get(va, host_id, &o), HB_OK);
        hb_obj_set_str(o, "name", a_name);
        CHECK_EQ_INT(hb_vault_put(va, o), HB_OK);
        hb_obj_free(o);
    }
    CHECK(sync_push_all(sa, token_a, &st));
    CHECK_EQ_INT(st, 200);
    g_usleep(5000);
    CHECK_EQ_INT(hb_vault_set_secret(vb, host_id, "password", b_pw), HB_OK);
    {
        hb_obj *o = NULL;
        CHECK_EQ_INT(hb_vault_get(vb, host_id, &o), HB_OK);
        hb_obj_set_str(o, "name", b_name);
        CHECK_EQ_INT(hb_vault_put(vb, o), HB_OK);
        hb_obj_free(o);
    }
    {
        hb_sync_push *p = NULL;
        bool retry = false;
        CHECK_EQ_INT(hb_sync_build_push(sb, &p), HB_OK);
        CHECK(p != NULL);
        if (p) {
            resp = http_req(SOUP_METHOD_POST, "/v1/objects",
                            hb_sync_push_body(p), token_b, &st);
            CHECK_EQ_INT(st, 200);
            CHECK_EQ_INT(hb_sync_apply_push(sb, p, resp, &retry), HB_OK);
            CHECK(retry);
            g_free(resp); resp = NULL;
            hb_sync_push_free(p);
        }
    }
    CHECK(hb_sync_conflict_count(sb) >= 1);
    {
        hb_sync_conflict *cf = NULL;
        size_t ncf = 0;
        CHECK_EQ_INT(hb_sync_conflicts(sb, &cf, &ncf), HB_OK);
        CHECK(ncf >= 1);
        if (ncf) {
            CHECK_EQ_STR(cf[0].id, host_id);
            CHECK(cf[0].fields_json &&
                  strstr(cf[0].fields_json, "name") != NULL);
            CHECK(cf[0].loser_summary != NULL);
            CHECK(strstr(cf[0].loser_summary, host_pw) == NULL);
            CHECK(strstr(cf[0].loser_summary, a_pw) == NULL);
            CHECK(strstr(cf[0].loser_summary, b_pw) == NULL);
            CHECK(strstr(cf[0].loser_summary, a_name) != NULL ||
                  strstr(cf[0].loser_summary, b_name) != NULL);
        }
        hb_sync_conflicts_free(cf, ncf);
    }
    /* 冲突表 secret 列本机 DEK 加密：明文密码不落盘 */
    CHECK(!vault_files_has_str(tmpb, host_pw));
    CHECK(!vault_files_has_str(tmpb, a_pw));
    CHECK(!vault_files_has_str(tmpb, b_pw));
    CHECK_EQ_INT(hb_sync_conflict_keep_local(sb, host_id), HB_OK);
    CHECK_EQ_INT(hb_sync_conflict_count(sb), 0);
    CHECK(sync_push_all(sb, token_b, &st));
    CHECK(sync_pull_all(sa, token_a, &applied));
    {
        char *sec;
        hb_obj *o = NULL;
        CHECK_EQ_INT(hb_vault_get(va, host_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "name"), b_name);
        hb_obj_free(o);
        sec = hb_vault_get_host_password(va, host_id);
        CHECK_EQ_STR(sec, b_pw);
        hb_secret_free(sec);
    }

    CHECK(!vault_files_has_str(tmpa, host_pw));
    CHECK(!vault_files_has_str(tmpa, a_pw));
    CHECK(!vault_files_has_str(tmpa, b_pw));

    /* ---- 加密备份：导出/预览/错误口令/导入恢复 ---- */
    CHECK_EQ_INT(hb_backup_export(va, backup_pw, &backup, &backup_len),
                 HB_OK);
    CHECK(backup && backup_len > 60);
    CHECK(!memcmp(backup, "HBBK", 4));
    for (i = 0; i < (int)G_N_ELEMENTS(G3_MARKERS); i++)
        CHECK(!bytes_has(backup, backup_len, G3_MARKERS[i],
                         strlen(G3_MARKERS[i])));
    CHECK(!bytes_has(backup, backup_len, words, strlen(words)));
    CHECK(!bytes_has(backup, backup_len, vk, 32));
    {
        char *vk64 = b64u(vk, 32);
        CHECK(vk64 && !bytes_has(backup, backup_len, vk64, strlen(vk64)));
        free(vk64);
    }
    CHECK(!bytes_has(backup, backup_len, token_a, strlen(token_a)));
    {
        hb_backup_stat bs;
        CHECK(hb_backup_preview(backup, backup_len, "wrong-backup-pw",
                                &bs) != HB_OK);
        CHECK_EQ_INT(hb_backup_preview(backup, backup_len, backup_pw, &bs),
                     HB_OK);
        CHECK(bs.total >= 7);
        CHECK_EQ_INT(hb_vault_open(tmpc, dek_c, &vc), HB_OK);
        CHECK_EQ_INT(hb_backup_import(vc, backup, backup_len, backup_pw,
                                      &bs),
                     HB_OK);
        CHECK(bs.created >= 7);
    }
    {
        char *sec;
        hb_obj *o = NULL;
        CHECK_EQ_INT(hb_vault_get(vc, host_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "name"), b_name);
        CHECK_EQ_STR(hb_obj_get_str(o, "identity_file"),
                     "G3-LOCAL-ONLY-PATH");
        hb_obj_free(o);
        sec = hb_vault_get_host_password(vc, host_id);
        CHECK_EQ_STR(sec, b_pw);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vc, key_id, "private");
        CHECK_EQ_STR(sec, privkey);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vc, key_id, "passphrase");
        CHECK_EQ_STR(sec, keypass);
        hb_secret_free(sec);
        sec = hb_vault_get_secret(vc, cred_id, "password");
        CHECK_EQ_STR(sec, credpw);
        hb_secret_free(sec);
        CHECK_EQ_INT(hb_vault_get(vc, snippet_id, &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "body"), snippet_body);
        hb_obj_free(o);
        CHECK_EQ_INT(hb_vault_get(vc, "settings", &o), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(o, "theme"), theme);
        hb_obj_free(o);
        CHECK(!vault_files_has_str(tmpc, host_pw));
        CHECK(!vault_files_has_str(tmpc, a_pw));
        CHECK(!vault_files_has_str(tmpc, b_pw));
        CHECK(!vault_files_has_str(tmpc, privkey));
        CHECK(!vault_files_has_str(tmpc, keypass));
        CHECK(!vault_files_has_str(tmpc, credpw));
    }

    /* ---- 失败路径：错误口令 401 且不下发任何 Vault 数据 ---- */
    {
        uint8_t wrap_key[32];
        CHECK_EQ_INT(hb_sync_login_body(email, wrong_pw, salt, ops, mem,
                                        NULL, "g3-bad", "linux", &body,
                                        wrap_key),
                     HB_OK);
        sodium_memzero(wrap_key, 32);
        resp = http_req(SOUP_METHOD_POST, "/v1/login", body, NULL, &st);
        CHECK_EQ_INT(st, 401);
        CHECK(resp && strstr(resp, "invalid_credentials") != NULL);
        CHECK(resp && strstr(resp, "blob") == NULL);
        CHECK(resp && strstr(resp, "wrapped_vk_pw") == NULL);
        CHECK(resp && strstr(resp, "token") == NULL);
        for (i = 0; i < (int)G_N_ELEMENTS(G3_MARKERS); i++)
            CHECK(!bytes_has((const uint8_t *)resp, strlen(resp),
                             G3_MARKERS[i], strlen(G3_MARKERS[i])));
        g_free(resp); resp = NULL;
        free(body); body = NULL;
    }

    /* ---- 恢复码：start 解出 VK → finish 改口令 → 新旧口令行为 ---- */
    {
        uint8_t E[32];
        uint8_t vkr[32];
        char *rtok = NULL;
        char *rbody = NULL;
        char *rresp;
        char *acct2 = NULL, *dev2 = NULL, *tok2 = NULL;
        CHECK(hb_bip39_decode(words, E) == 0);
        CHECK_EQ_INT(hb_sync_recover_start_body(email, words, &rbody),
                     HB_OK);
        rresp = http_req(SOUP_METHOD_POST, "/v1/recover/start", rbody,
                         NULL, &st);
        CHECK_EQ_INT(st, 200);
        CHECK_EQ_INT(hb_sync_recover_start_parse(rresp, words, vkr, &rtok),
                     HB_OK);
        CHECK_EQ_INT(memcmp(vk, vkr, 32), 0);
        g_free(rresp); free(rbody); rbody = NULL;
        CHECK_EQ_INT(hb_sync_recover_finish_body(rtok, new_pw, 2, 67108864,
                                                 "g3-dev-r", "macos", vk,
                                                 &rbody),
                     HB_OK);
        rresp = http_req(SOUP_METHOD_POST, "/v1/recover/finish", rbody,
                         NULL, &st);
        CHECK_EQ_INT(st, 200);
        CHECK_EQ_INT(hb_sync_auth_resp_parse(rresp, &acct_r, &dev_r,
                                             &token_r),
                     HB_OK);
        CHECK_EQ_STR(acct_r, acct_id);
        g_free(rresp); free(rbody); rbody = NULL;
        free(rtok);
        sodium_memzero(E, 32);
        sodium_memzero(vkr, 32);
        (void)acct2; (void)dev2; (void)tok2;

        /* 旧口令已失效 */
        {
            uint8_t wrap_key[32];
            CHECK_EQ_INT(hb_sync_login_body(email, pw, salt, ops, mem,
                                            NULL, "g3-old", "linux", &body,
                                            wrap_key),
                         HB_OK);
            sodium_memzero(wrap_key, 32);
            resp = http_req(SOUP_METHOD_POST, "/v1/login", body, NULL, &st);
            CHECK_EQ_INT(st, 401);
            g_free(resp); resp = NULL;
            free(body); body = NULL;
        }
        /* 新口令可登录并解出同一 VK */
        {
            uint8_t wrap_key[32];
            bool totp_en = false;
            CHECK_EQ_INT(hb_sync_prelogin_body(email, &body), HB_OK);
            resp = http_req(SOUP_METHOD_POST, "/v1/prelogin", body, NULL,
                            &st);
            CHECK_EQ_INT(st, 200);
            CHECK_EQ_INT(hb_sync_prelogin_parse(resp, salt2, &ops2, &mem2),
                         HB_OK);
            g_free(resp); resp = NULL;
            free(body); body = NULL;
            CHECK_EQ_INT(hb_sync_login_body(email, new_pw, salt2, ops2, mem2,
                                            NULL, "g3-new", "linux", &body,
                                            wrap_key),
                         HB_OK);
            resp = http_req(SOUP_METHOD_POST, "/v1/login", body, NULL, &st);
            CHECK_EQ_INT(st, 200);
            {
                char *a3 = NULL, *d3 = NULL, *t3 = NULL;
                uint8_t vk3[32];
                CHECK_EQ_INT(hb_sync_login_parse(resp, wrap_key, vk3, &a3,
                                                 &d3, &t3, &totp_en),
                             HB_OK);
                CHECK_EQ_INT(memcmp(vk3, vk, 32), 0);
                free(a3); free(d3); free(t3);
                sodium_memzero(vk3, 32);
            }
            g_free(resp); resp = NULL;
            free(body); body = NULL;
            sodium_memzero(wrap_key, 32);
        }
    }

    /* ---- 吊销设备 B + 远程擦除标记 ---- */
    {
        g_autofree char *revoke = g_strdup_printf(
            "/v1/devices/%s/revoke", dev_b);
        resp = http_req(SOUP_METHOD_POST, revoke, "{\"wipe\":true}",
                        token_a, &st);
        CHECK_EQ_INT(st, 200);
        g_free(resp); resp = NULL;
        resp = http_req(SOUP_METHOD_GET, "/v1/objects?since=0&limit=10",
                        NULL, token_b, &st);
        CHECK_EQ_INT(st, 401);
        CHECK(resp && strstr(resp, "device_revoked") != NULL);
        CHECK(resp && strstr(resp, "\"wipe\":true") != NULL);
        g_free(resp); resp = NULL;
        CHECK_EQ_INT(hb_sync_wipe(sb), HB_OK);
        CHECK_EQ_INT(hb_sync_conflict_count(sb), 0);
        {
            hb_obj *o = NULL;
            CHECK_EQ_INT(hb_vault_get(vb, host_id, &o), HB_ERR_NOT_FOUND);
            hb_obj_free(o);
        }
    }

    /* ---- 服务端存储/日志静态取证：无任何合成明文与密钥材料 ---- */
    g_usleep(100000);
    for (i = 0; i < (int)G_N_ELEMENTS(G3_MARKERS); i++)
        CHECK(!server_files_has_str(G3_MARKERS[i]));
    CHECK(!server_files_has_str(words));
    CHECK(!server_files_has_str(token_a));
    CHECK(!server_files_has_str(token_b));
    CHECK(!server_files_has_str(token_r));
    CHECK(!server_files_has_str(wrong_pw));
    CHECK(!server_files_has_bytes(vk, 32));
    {
        char *vk64 = b64u(vk, 32);
        CHECK(vk64 && !server_files_has_str(vk64));
        free(vk64);
    }
    {
        uint8_t mk[32], ak[32], wrap[32], mk2[32], ak2[32], wrap2[32];
        uint8_t E[32], rc_wrap[32], rc_auth[32];
        char *b;
        CHECK_EQ_INT(hb_sync_pwhash(pw, salt, ops, mem, mk), HB_OK);
        hb_sync_derive_mk(mk, ak, wrap);
        CHECK_EQ_INT(hb_sync_pwhash(new_pw, salt2, ops2, mem2, mk2), HB_OK);
        hb_sync_derive_mk(mk2, ak2, wrap2);
        CHECK(hb_bip39_decode(words, E) == 0);
        hb_sync_derive_rc(E, rc_wrap, rc_auth);
        CHECK(!server_files_has_bytes(mk, 32));
        CHECK(!server_files_has_bytes(ak, 32));
        CHECK(!server_files_has_bytes(wrap, 32));
        CHECK(!server_files_has_bytes(mk2, 32));
        CHECK(!server_files_has_bytes(ak2, 32));
        CHECK(!server_files_has_bytes(wrap2, 32));
        CHECK(!server_files_has_bytes(E, 32));
        CHECK(!server_files_has_bytes(rc_wrap, 32));
        CHECK(!server_files_has_bytes(rc_auth, 32));
        {
            uint8_t *keys[4] = {mk, ak, rc_auth, rc_wrap};
            int k;
            for (k = 0; k < 4; k++) {
                b = b64u(keys[k], 32);
                CHECK(b && !server_files_has_str(b));
                free(b);
            }
        }
        /* 登录 token 仅存 SHA-256 hex：明文不在库，hash 在库 */
        {
            uint8_t raw[64];
            size_t rn = 0;
            uint8_t dig[crypto_hash_sha256_BYTES];
            char hex[65];
            CHECK_EQ_INT(
                sodium_base642bin(raw, sizeof raw, token_a,
                                  strlen(token_a), NULL, &rn, NULL,
                                  sodium_base64_VARIANT_URLSAFE_NO_PADDING),
                0);
            crypto_hash_sha256(dig, raw, rn);
            sodium_bin2hex(hex, sizeof hex, dig, 32);
            CHECK(!server_files_has_str(token_a));
            CHECK(server_files_has_str(hex));
        }
        sodium_memzero(mk, 32); sodium_memzero(ak, 32);
        sodium_memzero(wrap, 32); sodium_memzero(mk2, 32);
        sodium_memzero(ak2, 32); sodium_memzero(wrap2, 32);
        sodium_memzero(E, 32); sodium_memzero(rc_wrap, 32);
        sodium_memzero(rc_auth, 32);
    }
    /* 服务端日志必须已产生（debug 级），否则扫描无意义 */
    {
        gchar *logdata = NULL;
        gsize loglen = 0;
        CHECK(g_file_get_contents(g_srv_log, &logdata, &loglen, NULL));
        CHECK(loglen > 100);
        g_free(logdata);
    }

    free(backup);
    free(host_id); free(key_id); free(cred_id); free(snippet_id);
    free(fwd_id); free(known_id);
    hb_sync_free(sa); hb_sync_free(sb);
    hb_vault_close(va); hb_vault_close(vb); hb_vault_close(vc);
    free(acct_id); free(dev_id); free(token_a);
    free(acct_b); free(dev_b); free(token_b);
    free(acct_r); free(dev_r); free(token_r);
    free(words); free(body);
    unlink(tmpa); unlink(tmpb); unlink(tmpc);
    {
        char p[256];
        snprintf(p, sizeof p, "%s-wal", tmpa); unlink(p);
        snprintf(p, sizeof p, "%s-shm", tmpa); unlink(p);
        snprintf(p, sizeof p, "%s-wal", tmpb); unlink(p);
        snprintf(p, sizeof p, "%s-shm", tmpb); unlink(p);
        snprintf(p, sizeof p, "%s-wal", tmpc); unlink(p);
        snprintf(p, sizeof p, "%s-shm", tmpc); unlink(p);
    }
    sodium_memzero(vk, 32); sodium_memzero(vk_b, 32);
    sodium_memzero(dek_a, 32); sodium_memzero(dek_b, 32);
    sodium_memzero(dek_c, 32);
    g_free(g_srv_log); g_srv_log = NULL;
}

int main(void)
{
    hb_vault *va = NULL, *vb = NULL;
    hb_sync *sa = NULL, *sb = NULL;
    uint8_t dek_a[32] = {0}, dek_b[32] = {0}, vk[32];
    uint8_t salt[16];
    uint64_t ops, mem;
    char *body = NULL, *words = NULL, *resp;
    char *acct_id = NULL, *dev_id = NULL, *token = NULL;
    guint st;
    hb_sync_push *push = NULL;
    bool retry;
    char tmpa[] = "/tmp/hbv-a-XXXXXX.db";
    char tmpb[] = "/tmp/hbv-b-XXXXXX.db";
    {
        int fd = mkstemps(tmpa, 3);
        close(fd); unlink(tmpa);
        fd = mkstemps(tmpb, 3);
        close(fd); unlink(tmpb);
    }

    CHECK(sodium_init() >= 0);
    g_sess = soup_session_new();
    start_server();

    /* ---- register：core 生成 body（含 auth_key/rc_auth/VK 封装） ---- */
    CHECK_EQ_INT(hb_sync_register_body("e2e@x.y", "pw-hunter2", "devA",
                                     "linux", 2, 67108864, &body, &words,
                                     vk),
                 HB_OK);
    CHECK(body && words && strrchr(words, ' '));
    resp = http_req(SOUP_METHOD_POST, "/v1/register", body, NULL, &st);
    CHECK_EQ_INT(st, 200);
    CHECK_EQ_INT(hb_sync_auth_resp_parse(resp, &acct_id, &dev_id, &token),
                 HB_OK);
    CHECK(acct_id && dev_id && token);
    g_free(resp);

    /* vault A：建 host，set VK + account，build push → POST → apply */
    memset(dek_a, 0xa1, 32);
    CHECK_EQ_INT(hb_vault_open(tmpa, dek_a, &va), HB_OK);
    sa = hb_sync_new(va);
    CHECK_EQ_INT(hb_sync_set_vk(sa, vk), HB_OK);
    CHECK_EQ_INT(hb_sync_set_account(sa, acct_id, "e2e@x.y", g_base, dev_id),
                 HB_OK);
    {
        hb_obj *o = hb_obj_new("host");
        hb_obj_set_str(o, "name", "e2e-host");
        hb_obj_set_str(o, "address", "10.0.0.7");
        hb_obj_set_str(o, "user", "ops");
        CHECK_EQ_INT(hb_vault_put(va, o), HB_OK);
        hb_obj_free(o);
    }
    CHECK_EQ_INT(hb_sync_build_push(sa, &push), HB_OK);
    CHECK(push != NULL);
    resp = http_req(SOUP_METHOD_POST, "/v1/objects",
                    hb_sync_push_body(push), token, &st);
    CHECK_EQ_INT(st, 200);
    CHECK_EQ_INT(hb_sync_apply_push(sa, push, resp, &retry), HB_OK);
    CHECK(!retry);
    g_free(resp);
    hb_sync_push_free(push);

    /* ---- device B：login → wrapped_vk_pw 解出 VK → pull ---- */
    {
        uint8_t wrap_key[32], vkb[32];
        char *acct_b = NULL, *dev_b = NULL, *token_b = NULL;
        bool totp_en;
        free(body);
        body = NULL;
        /* prelogin → kdf */
        CHECK_EQ_INT(hb_sync_prelogin_body("e2e@x.y", &body), HB_OK);
        resp = http_req(SOUP_METHOD_POST, "/v1/prelogin", body, NULL, &st);
        CHECK_EQ_INT(st, 200);
        CHECK_EQ_INT(hb_sync_prelogin_parse(resp, salt, &ops, &mem), HB_OK);
        CHECK_EQ_INT(mem, 67108864);
        g_free(resp);
        free(body);
        body = NULL;
        CHECK_EQ_INT(hb_sync_login_body("e2e@x.y", "pw-hunter2", salt, ops,
                                        mem, NULL, "devB", "linux", &body,
                                        wrap_key),
                     HB_OK);
        resp = http_req(SOUP_METHOD_POST, "/v1/login", body, NULL, &st);
        CHECK_EQ_INT(st, 200);
        CHECK_EQ_INT(hb_sync_login_parse(resp, wrap_key, vkb, &acct_b,
                                         &dev_b, &token_b, &totp_en),
                     HB_OK);
        g_free(resp);
        CHECK_EQ_INT(memcmp(vk, vkb, 32), 0); /* 同一把 VK */
        sodium_memzero(wrap_key, 32);

        memset(dek_b, 0xb2, 32);
        CHECK_EQ_INT(hb_vault_open(tmpb, dek_b, &vb), HB_OK);
        sb = hb_sync_new(vb);
        CHECK_EQ_INT(hb_sync_set_vk(sb, vkb), HB_OK);
        CHECK_EQ_INT(hb_sync_set_account(sb, acct_b, "e2e@x.y", g_base,
                                         dev_b),
                     HB_OK);
        sodium_memzero(vkb, 32);
        {
            char *ppath = NULL;
            hb_sync_pull_stats ps;
            CHECK_EQ_INT(hb_sync_pull_path(sb, &ppath), HB_OK);
            resp = http_req(SOUP_METHOD_GET, ppath, NULL, token_b, &st);
            CHECK_EQ_INT(st, 200);
            CHECK_EQ_INT(hb_sync_apply_pull(sb, resp, &ps), HB_OK);
            CHECK_EQ_INT(ps.applied, 1);
            g_free(resp);
            free(ppath);
        }
        /* B 看到同一对象 */
        {
            /* 取对象 id：A vault 里的 host */
            hb_obj *ob = NULL;
            /* 通过 objects 表查：直接遍历不可行，用已知的 data 比对：
             * 让 B pull 后 get 同一 id —— 从 A 的对象列表里取。 */
            {
                /* 从 A vault rows 拿不到 id（公开 API 无 list），
                 * 用 pull 的响应 blob id —— 重新 GET 记录 id */
                char *ppath2 = NULL;
                char *rid = NULL;
                JsonParser *jp;
                CHECK_EQ_INT(hb_sync_pull_path(sa, &ppath2), HB_OK);
                /* A 的游标已推进；直接查服务端拿 id */
                g_free(ppath2);
                ppath2 = g_strdup("/v1/objects?since=0&limit=10");
                resp = http_req(SOUP_METHOD_GET, ppath2, NULL, token, &st);
                CHECK_EQ_INT(st, 200);
                jp = json_parser_new();
                json_parser_load_from_data(jp, resp, -1, NULL);
                JsonArray *os = json_object_get_array_member(
                    json_node_get_object(json_parser_get_root(jp)),
                    "objects");
                CHECK_EQ_INT(json_array_get_length(os), 1);
                JsonObject *o0 = json_array_get_object_element(os, 0);
                rid = g_strdup(json_object_get_string_member(o0, "id"));
                g_object_unref(jp);
                g_free(resp);
                g_free(ppath2);
                /* B 取该对象验证字段 */
                CHECK_EQ_INT(hb_vault_get(vb, rid, &ob), HB_OK);
                CHECK_EQ_STR(hb_obj_get_str(ob, "name"), "e2e-host");
                CHECK_EQ_STR(hb_obj_get_str(ob, "address"), "10.0.0.7");
                CHECK_EQ_STR(hb_obj_get_str(ob, "user"), "ops");
                hb_obj_free(ob);
                g_free(rid);
            }
        }
        free(acct_b); free(dev_b); free(token_b);
    }

    hb_sync_free(sa);
    hb_sync_free(sb);
    hb_vault_close(va);
    hb_vault_close(vb);
    free(acct_id); free(dev_id); free(token);
    free(body); free(words);
    t_g3_privacy();
    if (g_pid > 0) {
        kill(g_pid, SIGTERM);
        g_spawn_close_pid(g_pid);
    }
    printf("server-e2e: %d checks, %d failures\n", t_checks, t_failures);
    return t_failures ? 1 : 0;
}
