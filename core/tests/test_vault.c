/* test_vault.c — vault 对象库单元测试。临时目录在 /tmp，测试后清理。 */

#include "test.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>

#include "harbor/harbor_core.h"
#include "harbor/sync.h"
#include "harbor/backup.h"
#include "vault_priv.h"
#include "cJSON.h"
#include <sqlite3.h>

static char tmpdir[256];
static char dbpath[300];

static const uint8_t DEK_A[32] = {0};
static const uint8_t DEK_B[32] = {1};

static void mk_tmp(void)
{
    snprintf(tmpdir, sizeof tmpdir, "/tmp/hbtest-XXXXXX");
    if (!mkdtemp(tmpdir)) {
        perror("mkdtemp");
        exit(2);
    }
    snprintf(dbpath, sizeof dbpath, "%s/vault.db", tmpdir);
}

static void rm_tmp(void)
{
    char cmd[400];
    snprintf(cmd, sizeof cmd, "rm -rf '%s'", tmpdir);
    if (system(cmd) != 0)
        fprintf(stderr, "cleanup failed\n");
}

static hb_vault *open_v(const uint8_t *dek)
{
    hb_vault *v = NULL;
    hb_err e = hb_vault_open(dbpath, dek, &v);
    if (e != HB_OK) {
        fprintf(stderr, "vault_open: %s\n", hb_strerror(e));
        exit(2);
    }
    return v;
}

/* 在目录所有文件里做二进制子串搜索；找到返回 1。 */
static int dir_grep(const char *needle)
{
    char cmd[600];
    snprintf(cmd, sizeof cmd, "grep -rqF '%s' '%s'", needle, tmpdir);
    return system(cmd) == 0;
}

static hb_obj *mk_host(const char *name, int order)
{
    hb_obj *o = hb_obj_new("host");
    hb_obj_set_str(o, "name", name);
    hb_obj_set_int(o, "order", order);
    return o;
}

/* 从 data JSON 里取 _fv[field][1]（counter），不存在返回 -1。 */
static int64_t fv_counter(const hb_obj *o, const char *field)
{
    char *js = hb_obj_to_json(o);
    cJSON *d = cJSON_Parse(js);
    cJSON *fv, *ent;
    int64_t r = -1;
    free(js);
    fv = cJSON_GetObjectItemCaseSensitive(d, "_fv");
    if (fv) {
        ent = cJSON_GetObjectItemCaseSensitive(fv, field);
        if (cJSON_IsArray(ent)) {
            cJSON *c = cJSON_GetArrayItem(ent, 1);
            if (cJSON_IsNumber(c))
                r = (int64_t)c->valuedouble;
        }
    }
    cJSON_Delete(d);
    return r;
}

static void test_open_device_id(void)
{
    hb_vault *v = open_v(DEK_A);
    char dev1[64];
    snprintf(dev1, sizeof dev1, "%s", hb_vault_device_id(v));
    CHECK(strlen(dev1) == 36);
    CHECK(access(dbpath, F_OK) == 0);
    hb_vault_close(v);

    v = open_v(DEK_A);
    CHECK_EQ_STR(hb_vault_device_id(v), dev1);
    hb_vault_close(v);
}

static void test_put_get_list(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *a = mk_host("bravo", 2);
    hb_obj *b = mk_host("Alpha", 2);
    hb_obj *c = mk_host("charlie", 1);
    hb_obj *g = NULL;
    hb_obj **list = NULL;
    size_t n = 0;

    CHECK_EQ_INT(hb_vault_put(v, a), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, b), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, c), HB_OK);

    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(b), &g), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(g, "name"), "Alpha");
    CHECK_EQ_INT(hb_obj_get_int(g, "order", -1), 2);
    CHECK(hb_obj_updated_at(g) > 0);
    hb_obj_free(g);

    /* order asc, then name nocase: charlie(1), Alpha(2), bravo(2) */
    CHECK_EQ_INT(hb_vault_list(v, "host", &list, &n), HB_OK);
    CHECK_EQ_INT(n, 3);
    CHECK_EQ_STR(hb_obj_get_str(list[0], "name"), "charlie");
    CHECK_EQ_STR(hb_obj_get_str(list[1], "name"), "Alpha");
    CHECK_EQ_STR(hb_obj_get_str(list[2], "name"), "bravo");
    hb_obj_list_free(list, n);

    CHECK_EQ_INT(hb_vault_get(v, "nonexistent", &g), HB_ERR_NOT_FOUND);

    hb_obj_free(a);
    hb_obj_free(b);
    hb_obj_free(c);
    hb_vault_close(v);
}

static void test_fv_and_noop(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("web", 1);
    int64_t c_name1, c_port1, c_name2, c_name3;

    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    c_name1 = fv_counter(o, "name");
    c_port1 = fv_counter(o, "port");
    CHECK(c_name1 > 0);
    CHECK_EQ_INT(c_port1, -1); /* 未设置的字段无 _fv 项 */

    /* 重复 put 同一数据 = no-op，不 bump counter */
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(fv_counter(o, "name"), c_name1);

    /* 改 name → 只有 name 的 _fv 更新 */
    hb_obj_set_str(o, "name", "web2");
    hb_obj_set_int(o, "port", 22);
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    c_name2 = fv_counter(o, "name");
    c_port1 = fv_counter(o, "port");
    CHECK(c_name2 > c_name1);
    CHECK(c_port1 > 0);

    /* 再 noop */
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(fv_counter(o, "name"), c_name2);

    /* 删除字段 → _fv 也标记 */
    hb_obj_set_str(o, "name", NULL);
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    c_name3 = fv_counter(o, "name");
    CHECK(c_name3 > c_name2);

    /* 保留键被拒绝 */
    hb_obj_set_str(o, "_evil", "x");
    CHECK(!hb_obj_has(o, "_evil"));

    hb_obj_free(o);
    hb_vault_close(v);
}

static void test_delete_undelete(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("temp", 1);
    hb_obj **list = NULL;
    hb_obj *g = NULL;
    size_t n = 0;
    char id[64], *sec;

    snprintf(id, sizeof id, "%s", hb_obj_id(o));
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v, id, "password", "s3cret"), HB_OK);

    CHECK_EQ_INT(hb_vault_delete(v, id), HB_OK);
    CHECK_EQ_INT(hb_vault_list(v, "host", &list, &n), HB_OK);
    CHECK_EQ_INT(n, 0);
    hb_obj_list_free(list, n);

    CHECK_EQ_INT(hb_vault_get(v, id, &g), HB_OK);
    CHECK(hb_obj_tombstone(g));
    hb_obj_free(g);

    CHECK_EQ_INT(hb_vault_undelete(v, id), HB_OK);
    CHECK_EQ_INT(hb_vault_get(v, id, &g), HB_OK);
    CHECK(!hb_obj_tombstone(g));
    CHECK_EQ_STR(hb_obj_get_str(g, "name"), "temp");
    hb_obj_free(g);

    /* secret 保留 */
    sec = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(sec, "s3cret");
    hb_secret_free(sec);

    /* 不存在的 id */
    CHECK_EQ_INT(hb_vault_delete(v, "nope"), HB_ERR_NOT_FOUND);

    hb_obj_free(o);
    hb_vault_close(v);
}

static void test_secrets(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("s", 1);
    char id[64], *sec;
    sqlite3 *db;
    sqlite3_stmt *st;
    const void *blob = NULL;
    int blob_len = 0;
    uint8_t *pt = NULL;
    size_t pt_len = 0;
    hb_vault *v2;

    snprintf(id, sizeof id, "%s", hb_obj_id(o));
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);

    CHECK_EQ_INT(hb_vault_set_secret(v, id, "password", "P@ss,w\"ord"), HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v, id, "otp", "123456"), HB_OK);

    sec = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(sec, "P@ss,w\"ord");
    hb_secret_free(sec);
    sec = hb_vault_get_secret(v, id, "otp");
    CHECK_EQ_STR(sec, "123456");
    hb_secret_free(sec);

    /* 不存在字段 -> NULL */
    CHECK(hb_vault_get_secret(v, id, "nothing") == NULL);
    CHECK(hb_vault_get_secret(v, "no-such-obj", "password") == NULL);

    /* 清除字段 */
    CHECK_EQ_INT(hb_vault_set_secret(v, id, "otp", NULL), HB_OK);
    CHECK(hb_vault_get_secret(v, id, "otp") == NULL);
    sec = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(sec, "P@ss,w\"ord");
    hb_secret_free(sec);

    /* put 改 data 后 secret 仍保留 */
    hb_obj_set_int(o, "port", 2222);
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    sec = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(sec, "P@ss,w\"ord");
    hb_secret_free(sec);

    /* 明文不落盘 */
    CHECK(!dir_grep("P@ss,w\"ord"));
    CHECK(!dir_grep("123456"));

    /* 错误 DEK：get_secret -> NULL，直接解密 -> HB_ERR_CRYPTO */
    hb_vault_close(v);
    v2 = open_v(DEK_B);
    CHECK(hb_vault_get_secret(v2, id, "password") == NULL);

    /* 直接从 db 读 blob，调用内部解密 */
    CHECK_EQ_INT(sqlite3_open_v2(dbpath, &db, SQLITE_OPEN_READONLY, NULL), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_prepare_v2(db,
        "SELECT secret FROM objects WHERE id=?1", -1, &st, NULL), SQLITE_OK);
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    blob_len = sqlite3_column_bytes(st, 0);
    blob = sqlite3_column_blob(st, 0);
    CHECK(blob_len > 40);
    CHECK_EQ_INT(hb__vault_secret_decrypt(v2, id, "host", blob, blob_len,
                                          &pt, &pt_len), HB_ERR_CRYPTO);
    sqlite3_finalize(st);
    sqlite3_close(db);

    hb_vault_close(v2);
    hb_obj_free(o);
}

static void test_key_cascade(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *k = hb_obj_new("key");
    hb_obj *h1 = mk_host("h1", 1);
    hb_obj *h2 = mk_host("h2", 2);
    hb_obj *h3 = mk_host("h3", 3);
    hb_obj *g = NULL;
    hb_key_ref *refs = NULL;
    size_t nrefs = 0;
    char kid[64], h3id[64];

    hb_obj_set_str(k, "name", "mykey");
    snprintf(kid, sizeof kid, "%s", hb_obj_id(k));
    hb_obj_set_str(h1, "auth", "key");
    hb_obj_set_str(h1, "key_id", kid);
    hb_obj_set_str(h2, "auth", "auto");        /* 引用 key 但 auth 已是 auto */
    hb_obj_set_str(h2, "key_id", kid);
    hb_obj_set_str(h3, "auth", "key");
    hb_obj_set_str(h3, "key_id", kid);
    snprintf(h3id, sizeof h3id, "%s", hb_obj_id(h3));

    CHECK_EQ_INT(hb_vault_put(v, k), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, h1), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, h2), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, h3), HB_OK);

    CHECK_EQ_INT(hb_vault_key_ref_count(v, kid), 3);
    CHECK_EQ_INT(hb_vault_delete_key_cascade(v, kid, &refs, &nrefs), HB_OK);
    CHECK_EQ_INT(nrefs, 3);
    CHECK_EQ_INT(hb_vault_key_ref_count(v, kid), 0);

    CHECK_EQ_INT(hb_vault_get(v, kid, &g), HB_OK);
    CHECK(hb_obj_tombstone(g));
    hb_obj_free(g);

    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(h1), &g), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(g, "auth"), "auto");   /* 回落 auto，不是 none */
    CHECK(!hb_obj_has(g, "key_id"));
    hb_obj_free(g);

    /* 级联后撤销前删掉 h3 → undo 必须跳过它 */
    CHECK_EQ_INT(hb_vault_delete(v, h3id), HB_OK);
    CHECK_EQ_INT(hb_vault_undo_key_cascade(v, kid, refs, nrefs), HB_OK);
    hb_key_refs_free(refs, nrefs);

    CHECK_EQ_INT(hb_vault_get(v, kid, &g), HB_OK);
    CHECK(!hb_obj_tombstone(g));
    hb_obj_free(g);

    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(h1), &g), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(g, "auth"), "key");    /* prev_auth 恢复 */
    CHECK_EQ_STR(hb_obj_get_str(g, "key_id"), kid);
    hb_obj_free(g);

    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(h2), &g), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(g, "auth"), "auto");
    CHECK_EQ_STR(hb_obj_get_str(g, "key_id"), kid);
    hb_obj_free(g);

    CHECK_EQ_INT(hb_vault_get(v, h3id, &g), HB_OK);
    CHECK(hb_obj_tombstone(g));                       /* 不复活已删主机 */
    CHECK(!hb_obj_has(g, "key_id"));
    hb_obj_free(g);

    hb_obj_free(k);
    hb_obj_free(h1);
    hb_obj_free(h2);
    hb_obj_free(h3);
    hb_vault_close(v);
}

static void test_export_import(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("exp", 1);
    char *js = NULL, *js2 = NULL;
    size_t imported = 0;
    cJSON *arr, *it;
    int count = 0;

    hb_obj_set_str(o, "address", "10.0.0.1");
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v, hb_obj_id(o), "password", "hideme"), HB_OK);

    CHECK_EQ_INT(hb_vault_export_json(v, "host", &js), HB_OK);
    arr = cJSON_Parse(js);
    CHECK(cJSON_IsArray(arr));
    CHECK_EQ_INT(cJSON_GetArraySize(arr), 1);
    it = cJSON_GetArrayItem(arr, 0);
    CHECK(cJSON_GetObjectItemCaseSensitive(it, "id") != NULL);
    CHECK(cJSON_GetObjectItemCaseSensitive(it, "_fv") == NULL);
    CHECK(strstr(js, "hideme") == NULL);
    CHECK_EQ_STR(cJSON_GetObjectItemCaseSensitive(it, "name")->valuestring, "exp");

    /* 导入：新 id */
    cJSON_Delete(arr);
    CHECK_EQ_INT(hb_vault_import_json(v, "host", js, &imported), HB_OK);
    CHECK_EQ_INT(imported, 1);
    CHECK_EQ_INT(hb_vault_export_json(v, "host", &js2), HB_OK);
    {
        cJSON *a2 = cJSON_Parse(js2);
        count = cJSON_GetArraySize(a2);
        cJSON_Delete(a2);
    }
    CHECK_EQ_INT(count, 2);

    /* 导入畸形 json */
    CHECK_EQ_INT(hb_vault_import_json(v, "host", "not json", NULL), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_import_json(v, "host", "{\"a\":1}", NULL), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_import_json(v, "host", "[1,\"x\",{\"name\":\"ok\"}]", &imported), HB_OK);
    CHECK_EQ_INT(imported, 1);

    free(js);
    free(js2);
    hb_obj_free(o);
    hb_vault_close(v);
}

static int log_count;
static bool count_cb(const hb_log *l, void *ud)
{
    (void)ud;
    (void)l;
    log_count++;
    return true;
}

static bool grab_cb(const hb_log *l, void *ud)
{
    hb_log *dst = ud;
    if (log_count++ == 0) {
        memcpy(dst, l, sizeof *dst);
    }
    return true;
}

static void test_logs(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_log l = {0};
    int64_t id1 = 0, id2 = 0;
    hb_log g = {0};
    char *csv = NULL, *js = NULL;

    l.user = "alice"; l.host = "web1"; l.proto = "ssh";
    l.result = "ok"; l.duration_s = -1; l.host_id = "h-1";
    CHECK_EQ_INT(hb_vault_log_add(v, &l, &id1), HB_OK);
    CHECK(id1 > 0);

    l.user = "bob"; l.host = "db,prod"; l.proto = "rdp";
    l.result = "auth_failed"; l.reason = "bad \"password\"";
    CHECK_EQ_INT(hb_vault_log_add(v, &l, &id2), HB_OK);

    CHECK_EQ_INT(hb_vault_log_finish(v, id1, "timeout", "no route", 42), HB_OK);
    CHECK_EQ_INT(hb_vault_log_set_saved(v, id1, true), HB_OK);

    log_count = 0;
    CHECK_EQ_INT(hb_vault_log_foreach(v, NULL, false, count_cb, NULL), HB_OK);
    CHECK_EQ_INT(log_count, 2);

    /* filter 子串 */
    log_count = 0;
    CHECK_EQ_INT(hb_vault_log_foreach(v, "alice", false, count_cb, NULL), HB_OK);
    CHECK_EQ_INT(log_count, 1);
    log_count = 0;
    CHECK_EQ_INT(hb_vault_log_foreach(v, "auth_failed", false, count_cb, NULL), HB_OK);
    CHECK_EQ_INT(log_count, 1);

    /* desc：后插的(id2) 在前 */
    log_count = 0;
    CHECK_EQ_INT(hb_vault_log_foreach(v, NULL, true, grab_cb, &g), HB_OK);
    CHECK_EQ_INT(g.id, id2);

    /* CSV */
    CHECK_EQ_INT(hb_vault_log_export_csv(v, &csv), HB_OK);
    CHECK((unsigned char)csv[0] == 0xef && (unsigned char)csv[1] == 0xbb &&
          (unsigned char)csv[2] == 0xbf);
    CHECK(strstr(csv, "Date,User,Host,Protocol,Result,Reason,Duration") != NULL);
    CHECK(strstr(csv, "Saved") == NULL);
    CHECK(strstr(csv, "\"db,prod\"") != NULL);        /* 逗号字段被引号包裹 */
    CHECK(strstr(csv, "\"bad \"\"password\"\"\"") != NULL); /* 引号双写 */
    CHECK(strstr(csv, "\"timeout\"") != NULL);

    /* JSON */
    CHECK_EQ_INT(hb_vault_log_export_json(v, &js), HB_OK);
    {
        cJSON *a = cJSON_Parse(js);
        CHECK(cJSON_IsArray(a));
        CHECK_EQ_INT(cJSON_GetArraySize(a), 2);
        CHECK(cJSON_GetObjectItem(cJSON_GetArrayItem(a, 0), "saved") == NULL);
        cJSON_Delete(a);
    }

    /* purge：retention<=0 不清理；大 days 也不清理新日志 */
    CHECK_EQ_INT(hb_vault_log_purge(v, 0), HB_OK);
    CHECK_EQ_INT(hb_vault_log_purge(v, 90), HB_OK);
    log_count = 0;
    hb_vault_log_foreach(v, NULL, false, count_cb, NULL);
    CHECK_EQ_INT(log_count, 2);

    free(csv);
    free(js);
    hb_vault_close(v);
}

static void test_history(void)
{
    hb_vault *v = open_v(DEK_A);
    char **out = NULL;
    size_t n = 0;

    CHECK_EQ_INT(hb_vault_history_add(v, "h1", "  ls -la  "), HB_OK);
    CHECK_EQ_INT(hb_vault_history_add(v, "h1", "ls -la"), HB_OK);   /* 重复跳过 */
    CHECK_EQ_INT(hb_vault_history_add(v, "h1", "   "), HB_OK);      /* 空白跳过 */
    CHECK_EQ_INT(hb_vault_history_add(v, "h1", "uptime"), HB_OK);
    CHECK_EQ_INT(hb_vault_history_add(v, "h2", "ls -la"), HB_OK);   /* 别的 host 不判重 */
    CHECK_EQ_INT(hb_vault_history_add(v, "h1", "top"), HB_OK);

    CHECK_EQ_INT(hb_vault_history_search(v, "ls", 10, &out, &n), HB_OK);
    CHECK_EQ_INT(n, 1);                       /* distinct */
    CHECK_EQ_STR(out[0], "ls -la");
    hb_strfreev(out, n);

    CHECK_EQ_INT(hb_vault_history_search(v, "", 10, &out, &n), HB_OK);
    CHECK_EQ_INT(n, 3);                        /* 全部 3 条 distinct 命令 */
    CHECK_EQ_STR(out[0], "top");               /* 最近优先 */
    hb_strfreev(out, n);

    CHECK_EQ_INT(hb_vault_history_search(v, "zzz", 10, &out, &n), HB_OK);
    CHECK_EQ_INT(n, 0);
    hb_strfreev(out, n);

    hb_vault_close(v);
}

static void test_settings(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *s = NULL;

    CHECK_EQ_INT(hb_vault_settings(v, &s), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(s, "theme"), "harbor");
    CHECK_EQ_INT(hb_obj_get_int(s, "font_size", 0), 13);
    CHECK(hb_obj_get_double(s, "line_height", 0) > 1.4 &&
          hb_obj_get_double(s, "line_height", 0) < 1.6);
    CHECK_EQ_INT(hb_obj_get_bool(s, "autocomplete", true), false);
#ifdef __APPLE__
    CHECK_EQ_STR(hb_obj_get_str(s, "font_family"), "SF Mono");
#else
    CHECK_EQ_STR(hb_obj_get_str(s, "font_family"), "Monospace");
#endif
    CHECK_EQ_STR(hb_obj_get_str(s, "app_theme"), "harbor-light");
    CHECK_EQ_INT(hb_obj_get_int(s, "scrollback", 0), 10000);
    CHECK_EQ_INT(hb_obj_get_bool(s, "close_to_tray", false), true);
    CHECK_EQ_STR(hb_obj_get_str(s, "notify_body"), "full");
    CHECK_EQ_INT(hb_obj_get_bool(s, "watch_default_ssh", false), true);
    hb_obj_free(s);

    hb_vault_close(v);
}

static void test_migration_reopen(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("persist", 1);
    hb_obj *g = NULL;
    char id[64];

    snprintf(id, sizeof id, "%s", hb_obj_id(o));
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    hb_obj_free(o);
    hb_vault_close(v);

    /* 重开：数据还在，迁移幂等 */
    v = open_v(DEK_A);
    CHECK_EQ_INT(hb_vault_get(v, id, &g), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(g, "name"), "persist");
    hb_obj_free(g);
    hb_vault_close(v);
}

static void test_migration_failure_atomic(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *o = mk_host("migrate-atomic", 1);
    char id[64];
    sqlite3 *db = NULL;
    sqlite3_stmt *st = NULL;
    char *secret;

    snprintf(id, sizeof id, "%s", hb_obj_id(o));
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v, id, "password", "migration-secret"), HB_OK);
    hb_obj_free(o);
    hb_vault_close(v);

    /* Synthetic v1 database: drop v2/v3 schema, then block the v3 migration. */
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(db,
        "DROP TRIGGER IF EXISTS activity_history_insert;"
        "DROP TRIGGER IF EXISTS activity_history_update;"
        "DROP TRIGGER IF EXISTS activity_history_delete;"
        "DROP TRIGGER IF EXISTS activity_logs_insert;"
        "DROP TRIGGER IF EXISTS activity_logs_update;"
        "DROP TRIGGER IF EXISTS activity_logs_delete;"
        "DROP TABLE activity_map; DROP TABLE activity_dirty;"
        "DROP TABLE sync_conflicts;"
        "ALTER TABLE objects DROP COLUMN sync_seq;"
        "PRAGMA user_version=1;"
        "CREATE TABLE activity_map(blocker INTEGER);",
        NULL, NULL, NULL), SQLITE_OK);
    sqlite3_close(db);

    v = NULL;
    CHECK_EQ_INT(hb_vault_open(dbpath, DEK_A, &v), HB_ERR_DB);
    CHECK(v == NULL);

    /* A failure in v3 must roll back the already-applied v2 step too. */
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &st, NULL), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 1);
    sqlite3_finalize(st);
    st = NULL;
    CHECK_EQ_INT(sqlite3_prepare_v2(db,
        "SELECT COUNT(*) FROM pragma_table_info('objects') WHERE name='sync_seq'",
        -1, &st, NULL), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 0);
    sqlite3_finalize(st);
    st = NULL;
    CHECK_EQ_INT(sqlite3_prepare_v2(db,
        "SELECT COUNT(*) FROM sqlite_master WHERE name IN "
        "('sync_conflicts','activity_dirty') OR (type='trigger' AND name LIKE 'activity_%')",
        -1, &st, NULL), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 0);
    sqlite3_finalize(st);
    st = NULL;
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TABLE activity_map", NULL, NULL, NULL), SQLITE_OK);
    sqlite3_close(db);

    /* Retrying after removing the blocker upgrades cleanly and keeps data. */
    v = open_v(DEK_A);
    {
        hb_obj *got = NULL;
        CHECK_EQ_INT(hb_vault_get(v, id, &got), HB_OK);
        CHECK_EQ_STR(hb_obj_get_str(got, "name"), "migrate-atomic");
        hb_obj_free(got);
    }
    secret = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(secret, "migration-secret");
    hb_secret_free(secret);
    hb_vault_close(v);
}

struct cb_ctx { int calls; char last_type[64]; };
static void on_change(hb_vault *v, const char *type, const char *id, void *ud)
{
    struct cb_ctx *c = ud;
    (void)v;
    c->calls++;
    snprintf(c->last_type, sizeof c->last_type, "%s", type);
    (void)id;
}

static void test_change_cb(void)
{
    hb_vault *v = open_v(DEK_A);
    struct cb_ctx c = {0, {0}};
    hb_obj *o = mk_host("cb", 1);

    hb_vault_set_change_cb(v, on_change, &c);
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(c.calls, 1);
    CHECK_EQ_STR(c.last_type, "host");

    /* no-op put 不触发 */
    CHECK_EQ_INT(hb_vault_put(v, o), HB_OK);
    CHECK_EQ_INT(c.calls, 1);

    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(o)), HB_OK);
    CHECK_EQ_INT(c.calls, 2);

    hb_obj_free(o);
    hb_vault_close(v);
}

static void test_strv_and_copy(void)
{
    hb_obj *o = mk_host("arr", 1);
    const char *jump[] = {"j1", "j2", "j3"};
    const char **got = NULL;
    hb_obj *c;
    size_t n;

    hb_obj_set_strv(o, "jump", jump, 3);
    n = hb_obj_get_strv(o, "jump", &got);
    CHECK_EQ_INT(n, 3);
    CHECK_EQ_STR(got[1], "j2");
    free((void *)got);

    c = hb_obj_copy(o);
    CHECK_EQ_STR(hb_obj_id(c), hb_obj_id(o));
    CHECK_EQ_STR(hb_obj_get_str(c, "name"), "arr");
    hb_obj_free(c);

    c = hb_obj_clone_new(o);
    CHECK(strcmp(hb_obj_id(c), hb_obj_id(o)) != 0);
    CHECK_EQ_STR(hb_obj_get_str(c, "name"), "arr");
    hb_obj_free(c);

    hb_obj_free(o);
}

static int wipe_events;
static void on_wipe(hb_vault *v, const char *type, const char *id, void *ud)
{
    hb_obj **objects = NULL;
    size_t n = 0;
    (void)id; (void)ud;
    CHECK_EQ_STR(type, "reset");
    CHECK_EQ_INT(hb_vault_list(v, "key", &objects, &n), HB_OK);
    CHECK_EQ_INT(n, 0);
    hb_obj_list_free(objects, n);
    wipe_events++;
}

static void test_full_wipe_atomic(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_sync *sync = hb_sync_new(v);
    hb_obj *key = hb_obj_new("key"), *tomb = mk_host("deleted", 1), *found = NULL;
    sqlite3 *db = NULL;
    sqlite3_stmt *st = NULL;
    char device[37], *value = NULL;
    snprintf(device, sizeof device, "%s", hb_vault_device_id(v));
    CHECK_EQ_INT(hb_sync_scope_set(sync, "keys", false), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, key), HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v, hb_obj_id(key), "private", "wipe-test-secret"), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, tomb), HB_OK);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(tomb)), HB_OK);
    CHECK_EQ_INT(hb_vault_history_add(v, NULL, "wipe-test-command"), HB_OK);
    CHECK_EQ_INT(hb__vault_meta_set(v, "sync.account_id", "wipe-test-account"), HB_OK);
    CHECK_EQ_INT(hb__vault_meta_set(v, "sync.cursor", "42"), HB_OK);
    CHECK_EQ_INT(hb__vault_conflict_put(v, "conflict", "key", "[]", "{}", NULL, 0), HB_OK);
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(db, "INSERT INTO logs(user) VALUES('wipe-test');"
        "CREATE TRIGGER deny_wipe BEFORE DELETE ON logs BEGIN SELECT RAISE(ABORT,'denied'); END;",
        NULL, NULL, NULL), SQLITE_OK);
    wipe_events = 0;
    hb_vault_set_change_cb(v, on_wipe, NULL);
    CHECK_EQ_INT(hb_vault_wipe(v), HB_ERR_DB);
    CHECK_EQ_INT(wipe_events, 0);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &found), HB_OK);
    hb_obj_free(found); found = NULL;
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(tomb), &found), HB_OK);
    CHECK(hb_obj_tombstone(found)); hb_obj_free(found); found = NULL;
    value = hb_vault_get_secret(v, hb_obj_id(key), "private");
    CHECK_EQ_STR(value, "wipe-test-secret"); hb_secret_free(value); value = NULL;
    CHECK_EQ_INT(hb__vault_meta_get(v, "sync.cursor", &value), HB_OK);
    CHECK_EQ_STR(value, "42"); free(value); value = NULL;
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_wipe", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_wipe(v), HB_OK);
    CHECK_EQ_INT(wipe_events, 1);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &found), HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(tomb), &found), HB_ERR_NOT_FOUND);
    CHECK(hb_vault_get_secret(v, hb_obj_id(key), "private") == NULL);
    CHECK_EQ_INT(hb__vault_meta_get(v, "sync.account_id", &value), HB_ERR_NOT_FOUND);
    CHECK_EQ_STR(hb_vault_device_id(v), device);
    CHECK_EQ_INT(sqlite3_prepare_v2(db, "SELECT (SELECT count(*) FROM objects) +"
        "(SELECT count(*) FROM logs) + (SELECT count(*) FROM history) +"
        "(SELECT count(*) FROM sync_conflicts) +"
        "(SELECT count(*) FROM meta WHERE key GLOB 'sync.*')", -1, &st, NULL), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 0);
    sqlite3_finalize(st); sqlite3_close(db);
    hb_obj_free(key); hb_obj_free(tomb);
    hb_sync_free(sync); hb_vault_close(v);
    CHECK_EQ_INT(hb_vault_wipe(NULL), HB_ERR_INVALID);
}

/* Schema invalidation can let prepare succeed, then fail on step/reprepare.
 * Never publish a header-only file or a partial object list as a success. */
static void test_export_read_failure(void)
{
    hb_vault *v = open_v(DEK_A);
    sqlite3 *db = NULL;
    char *text = NULL;
    hb_obj **objects = NULL;
    size_t n = 0;
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(db, "ALTER TABLE logs RENAME TO unavailable_logs", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_log_export_csv(v, &text), HB_ERR_DB);
    CHECK(text == NULL); free(text); text = NULL;
    CHECK_EQ_INT(hb_vault_log_export_json(v, &text), HB_ERR_DB);
    CHECK(text == NULL); free(text); text = NULL;
    CHECK_EQ_INT(sqlite3_exec(db, "ALTER TABLE objects RENAME TO unavailable_objects", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_export_json(v, "snippet", &text), HB_ERR_DB);
    CHECK(text == NULL); free(text); text = NULL;
    CHECK_EQ_INT(hb_vault_list(v, "host", &objects, &n), HB_ERR_DB);
    CHECK(objects == NULL); CHECK_EQ_INT(n, 0);
    CHECK_EQ_INT(hb_hosts_export_json(v, &text), HB_ERR_DB);
    CHECK(text == NULL); free(text); text = NULL;
    CHECK_EQ_INT(hb_known_export_text(v, &text), HB_ERR_DB);
    CHECK(text == NULL); free(text);
    sqlite3_close(db); hb_vault_close(v);
}

typedef struct { sqlite3 *db; int calls; } key_commit_observer;
static void on_key_commit(hb_vault *v, const char *type, const char *id, void *ud)
{
    key_commit_observer *observer = ud;
    sqlite3_stmt *st = NULL;
    char *secret;
    CHECK_EQ_STR(type, "key");
    CHECK_EQ_INT(sqlite3_prepare_v2(observer->db,
        "SELECT count(*) FROM objects WHERE id=?1 AND secret IS NOT NULL", -1, &st, NULL), SQLITE_OK);
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 1);
    sqlite3_finalize(st);
    secret = hb_vault_get_secret(v, id, "private");
    CHECK_EQ_STR(secret, "atomic-key-private-fixture"); hb_secret_free(secret);
    observer->calls++;
}

static void test_create_key_atomic(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *key = hb_obj_new("key"), *found = NULL;
    sqlite3 *db = NULL;
    key_commit_observer observer = {0};
    char *before, *after = NULL, *counter = NULL, *new_counter = NULL, *secret;
    const char *triggers[] = {
        "CREATE TRIGGER deny_key BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'object denied'); END",
        "CREATE TRIGGER deny_key BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'private denied'); END",
        "CREATE TRIGGER deny_key BEFORE UPDATE OF secret ON objects WHEN OLD.secret IS NOT NULL BEGIN SELECT RAISE(ABORT,'passphrase denied'); END"
    };
    hb_obj_set_str(key, "name", "atomic-key");
    hb_obj_set_str(key, "public", "public-fixture");
    before = hb_obj_to_json(key);
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    observer.db = db;
    hb_vault_set_change_cb(v, on_key_commit, &observer);
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &counter), HB_OK);
    for (size_t i = 0; i < sizeof triggers / sizeof triggers[0]; i++) {
        CHECK_EQ_INT(sqlite3_exec(db, triggers[i], NULL, NULL, NULL), SQLITE_OK);
        CHECK_EQ_INT(hb_vault_create_key(v, key, "atomic-key-private-fixture", "atomic-passphrase-fixture"), HB_ERR_DB);
        CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &found), HB_ERR_NOT_FOUND);
        CHECK(hb_vault_get_secret(v, hb_obj_id(key), "private") == NULL);
        CHECK_EQ_INT(observer.calls, 0);
        CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &new_counter), HB_OK);
        CHECK_EQ_STR(new_counter, counter); free(new_counter); new_counter = NULL;
        after = hb_obj_to_json(key); CHECK_EQ_STR(after, before); free(after);
        CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_key", NULL, NULL, NULL), SQLITE_OK);
    }
    CHECK_EQ_INT(hb_vault_create_key(v, key, "atomic-key-private-fixture", "atomic-passphrase-fixture"), HB_OK);
    CHECK_EQ_INT(observer.calls, 1);
    secret = hb_vault_get_secret(v, hb_obj_id(key), "passphrase");
    CHECK_EQ_STR(secret, "atomic-passphrase-fixture"); hb_secret_free(secret);
    CHECK(!dir_grep("atomic-key-private-fixture"));
    CHECK(!dir_grep("atomic-passphrase-fixture"));
    after = hb_obj_to_json(key); CHECK_EQ_STR(after, before); free(after);
    CHECK_EQ_INT(hb_vault_create_key(v, key, "replacement", NULL), HB_ERR_EXISTS);
    CHECK_EQ_INT(observer.calls, 1);
    hb_vault_set_change_cb(v, NULL, NULL);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(key)), HB_OK);
    CHECK_EQ_INT(hb_vault_create_key(v, key, "replacement", NULL), HB_ERR_EXISTS);
    hb_obj_free(key); key = hb_obj_new("key");
    CHECK_EQ_INT(hb_vault_create_key(v, key, "private-without-cache", NULL), HB_OK);
    CHECK(hb_vault_get_secret(v, hb_obj_id(key), "passphrase") == NULL);
    CHECK_EQ_INT(hb_vault_create_key(v, key, NULL, NULL), HB_ERR_INVALID);
    hb_obj_free(key); free(before); free(counter);
    sqlite3_close(db); hb_vault_close(v);
}

static void on_credential_commit(hb_vault *v, const char *type, const char *id, void *ud)
{
    key_commit_observer *observer = ud;
    sqlite3_stmt *st = NULL;
    char *secret;
    CHECK_EQ_STR(type, "cred");
    CHECK_EQ_INT(sqlite3_prepare_v2(observer->db,
        "SELECT count(*) FROM objects WHERE id=?1 AND secret IS NOT NULL", -1, &st, NULL), SQLITE_OK);
    sqlite3_bind_text(st, 1, id, -1, SQLITE_TRANSIENT);
    CHECK_EQ_INT(sqlite3_step(st), SQLITE_ROW);
    CHECK_EQ_INT(sqlite3_column_int(st, 0), 1);
    sqlite3_finalize(st);
    secret = hb_vault_get_secret(v, id, "password");
    CHECK_EQ_STR(secret, "atomic-credential-secret-fixture"); hb_secret_free(secret);
    observer->calls++;
}

static void test_create_credential_atomic(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *cred = hb_obj_new("cred"), *found = NULL, *wrong_type = hb_obj_new("key");
    sqlite3 *db = NULL;
    key_commit_observer observer = {0};
    char *before, *after, *counter = NULL, *new_counter = NULL;
    const char *triggers[] = {
        "CREATE TRIGGER deny_cred BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'object denied'); END",
        "CREATE TRIGGER deny_cred BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'password denied'); END"
    };
    hb_obj_set_str(cred, "name", "atomic-credential");
    before = hb_obj_to_json(cred);
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    observer.db = db;
    hb_vault_set_change_cb(v, on_credential_commit, &observer);
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &counter), HB_OK);
    for (size_t i = 0; i < sizeof triggers / sizeof triggers[0]; i++) {
        CHECK_EQ_INT(sqlite3_exec(db, triggers[i], NULL, NULL, NULL), SQLITE_OK);
        CHECK_EQ_INT(hb_vault_create_credential(v, cred, "atomic-credential-secret-fixture"), HB_ERR_DB);
        CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(cred), &found), HB_ERR_NOT_FOUND);
        CHECK(hb_vault_get_secret(v, hb_obj_id(cred), "password") == NULL);
        CHECK_EQ_INT(observer.calls, 0);
        CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &new_counter), HB_OK);
        CHECK_EQ_STR(new_counter, counter); free(new_counter); new_counter = NULL;
        after = hb_obj_to_json(cred); CHECK_EQ_STR(after, before); free(after);
        CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_cred", NULL, NULL, NULL), SQLITE_OK);
    }
    CHECK_EQ_INT(hb_vault_create_credential(v, cred, NULL), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_create_credential(v, cred, ""), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_create_credential(v, wrong_type, "password"), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_create_credential(v, cred, "atomic-credential-secret-fixture"), HB_OK);
    CHECK_EQ_INT(observer.calls, 1);
    CHECK(!dir_grep("atomic-credential-secret-fixture"));
    after = hb_obj_to_json(cred); CHECK_EQ_STR(after, before); free(after);
    CHECK_EQ_INT(hb_vault_create_credential(v, cred, "replacement"), HB_ERR_EXISTS);
    CHECK_EQ_INT(observer.calls, 1);
    hb_vault_set_change_cb(v, NULL, NULL);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(cred)), HB_OK);
    CHECK_EQ_INT(hb_vault_create_credential(v, cred, "replacement"), HB_ERR_EXISTS);
    hb_obj_free(cred); hb_obj_free(wrong_type); free(before); free(counter);
    sqlite3_close(db); hb_vault_close(v);
}

static void test_update_key_metadata(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *key = hb_obj_new("key"), *stored = NULL, *wrong_type = hb_obj_new("cred");
    struct cb_ctx observer = {0, {0}};
    sqlite3 *db = NULL;
    char *counter = NULL, *after_counter = NULL, *secret;
    hb_obj_set_str(key, "name", "before");
    hb_obj_set_str(key, "comment", "keep-current-note");
    hb_obj_set_bool(key, "confirm", true);
    CHECK_EQ_INT(hb_vault_create_key(v, key, "metadata-private-fixture", NULL), HB_OK);
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    hb_vault_set_change_cb(v, on_change, &observer);
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &counter), HB_OK);
    CHECK_EQ_INT(sqlite3_exec(db,
        "CREATE TRIGGER deny_metadata BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "rejected", 0), HB_ERR_DB);
    CHECK_EQ_INT(observer.calls, 0);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "name"), "before");
    CHECK(hb_obj_get_bool(stored, "confirm", false)); hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &after_counter), HB_OK);
    CHECK_EQ_STR(counter, after_counter); free(after_counter); after_counter = NULL;
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_metadata", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "renamed", -1), HB_OK);
    CHECK_EQ_INT(observer.calls, 1); CHECK_EQ_STR(observer.last_type, "key");
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "name"), "renamed");
    CHECK_EQ_STR(hb_obj_get_str(stored, "comment"), "keep-current-note");
    CHECK(hb_obj_get_bool(stored, "confirm", false)); hb_obj_free(stored); stored = NULL;
    secret = hb_vault_get_secret(v, hb_obj_id(key), "private");
    CHECK_EQ_STR(secret, "metadata-private-fixture"); hb_secret_free(secret);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "renamed", -1), HB_OK);
    CHECK_EQ_INT(observer.calls, 1);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "renamed", 0), HB_OK);
    CHECK_EQ_INT(observer.calls, 2);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK(!hb_obj_get_bool(stored, "confirm", true)); hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, "missing", "bad", 1), HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "bad", 2), HB_ERR_INVALID);
    hb_vault_set_change_cb(v, NULL, NULL);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(key)), HB_OK);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(key), "must-not-resurrect", 1), HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(key), &stored), HB_OK);
    CHECK(hb_obj_tombstone(stored)); hb_obj_free(stored);
    CHECK_EQ_INT(hb_vault_create_credential(v, wrong_type, "password"), HB_OK);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(wrong_type), "bad", -1), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_update_key_details(v, hb_obj_id(key), "deleted", "note", 1), HB_ERR_NOT_FOUND);
    hb_obj *details = hb_obj_new("key");
    hb_obj_set_str(details, "name", "original");
    hb_obj_set_str(details, "comment", "original-note");
    hb_obj_set_str(details, "certificate", "newer-certificate");
    CHECK_EQ_INT(hb_vault_create_key(v, details, "details-private", "details-passphrase"), HB_OK);
    CHECK_EQ_INT(sqlite3_exec(db,
        "CREATE TRIGGER deny_details BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_key_details(v, hb_obj_id(details), "rejected", "rejected-note", 1), HB_ERR_DB);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(details), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "name"), "original");
    CHECK_EQ_STR(hb_obj_get_str(stored, "comment"), "original-note");
    hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_details", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_key_details(v, hb_obj_id(details), "edited", "edited-note", 1), HB_OK);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(details), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "name"), "edited");
    CHECK_EQ_STR(hb_obj_get_str(stored, "comment"), "edited-note");
    CHECK_EQ_STR(hb_obj_get_str(stored, "certificate"), "newer-certificate");
    CHECK(hb_obj_get_bool(stored, "confirm", false));
    hb_obj_free(stored); stored = NULL;
    secret = hb_vault_get_secret(v, hb_obj_id(details), "private");
    CHECK_EQ_STR(secret, "details-private"); hb_secret_free(secret);
    secret = hb_vault_get_secret(v, hb_obj_id(details), "passphrase");
    CHECK_EQ_STR(secret, "details-passphrase"); hb_secret_free(secret);
    CHECK_EQ_INT(hb_vault_update_key_metadata(v, hb_obj_id(details), "legacy", -1), HB_OK);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(details), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "comment"), "edited-note");
    hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(hb_vault_update_key_details(v, hb_obj_id(details), "legacy", "", -1), HB_OK);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(details), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "comment"), "");
    hb_obj_free(stored); hb_obj_free(details);
    hb_obj_free(key); hb_obj_free(wrong_type); free(counter);
    sqlite3_close(db); hb_vault_close(v);
}

static void test_checked_string_list(void)
{
    hb_vault *v = open_v(DEK_A);
    size_t imported = 0;
    CHECK_EQ_INT(hb_vault_import_json(v,
        "host", "[{\"name\":\"bad-route\",\"jump\":[\"outer\",42,\"inner\"]}]", &imported), HB_OK);
    hb_obj **hosts = NULL; size_t nhosts = 0;
    CHECK_EQ_INT(hb_vault_list(v, "host", &hosts, &nhosts), HB_OK);
    CHECK_EQ_INT(nhosts, 1);
    if (nhosts == 1) {
        const char **values = NULL; size_t count = 99;
        CHECK_EQ_INT(hb_obj_get_strv_checked(hosts[0], "jump", 32, &values, &count), HB_ERR_INVALID);
        CHECK(values == NULL && count == 0);
        hb_obj_set_str(hosts[0], "jump", NULL);
        CHECK_EQ_INT(hb_obj_get_strv_checked(hosts[0], "jump", 0, &values, &count), HB_OK);
        CHECK(values == NULL && count == 0);
        const char *valid[] = {"outer", "inner"};
        hb_obj_set_strv(hosts[0], "jump", valid, 2);
        CHECK_EQ_INT(hb_obj_get_strv_checked(hosts[0], "jump", 1, &values, &count), HB_ERR_INVALID);
        CHECK(values == NULL && count == 0);
        CHECK_EQ_INT(hb_obj_get_strv_checked(hosts[0], "jump", 2, &values, &count), HB_OK);
        CHECK_EQ_INT(count, 2);
        if (count == 2) { CHECK_EQ_STR(values[0], "outer"); CHECK_EQ_STR(values[1], "inner"); }
        free(values);
    }
    hb_obj_list_free(hosts, nhosts);
    hb_vault_close(v);
}

static void test_local_secrets(void)
{
    hb_vault *v = open_v(DEK_A);
    char *out = NULL, *cipher = NULL;
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_ERR_NOT_FOUND);
    CHECK(out == NULL);
    CHECK(hb_vault_local_secret_set(v, "../bad", "value") == HB_ERR_INVALID);
    CHECK(hb_vault_local_secret_set(v, "account", "private-token-marker") == HB_OK);
    CHECK(hb__vault_meta_get(v, "sync.local-secret.account", &cipher) == HB_OK);
    CHECK(cipher && !strstr(cipher, "private-token-marker"));
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_OK);
    CHECK(out && !strcmp(out, "private-token-marker"));
    hb_secret_free(out); out = NULL;
    CHECK_EQ_INT(hb_vault_verify_key(dbpath, DEK_A), HB_OK);
    CHECK_EQ_INT(hb_vault_verify_key(dbpath, DEK_B), HB_ERR_CRYPTO);
    char large[65538];
    memset(large, 'x', sizeof large);
    large[65537] = 0;
    CHECK_EQ_INT(hb_vault_local_secret_set(v, "limit", large), HB_ERR_INVALID);
    large[65536] = 0;
    CHECK_EQ_INT(hb_vault_local_secret_set(v, "limit", large), HB_OK);
    CHECK_EQ_INT(hb_vault_local_secret_get(v, "limit", &out), HB_OK);
    CHECK_EQ_STR(out, large); hb_secret_free(out); out = NULL;
    /* A portable backup must not carry device credentials. */
    uint8_t *backup = NULL;
    size_t backup_len = 0;
    CHECK(hb_backup_export(v, "fixture-password", &backup, &backup_len) == HB_OK);
    char destination[320];
    snprintf(destination, sizeof destination, "%s/restored.db", tmpdir);
    hb_vault *restored = NULL;
    CHECK(hb_vault_open(destination, DEK_B, &restored) == HB_OK);
    hb_backup_stat stat = {0};
    CHECK(hb_backup_import(restored, backup, backup_len, "fixture-password", &stat) == HB_OK);
    CHECK(hb_vault_local_secret_get(restored, "account", &out) == HB_ERR_NOT_FOUND);
    CHECK(out == NULL);
    hb_vault_close(restored);
    free(backup);
    /* Associated data prevents copying ciphertext to another local slot. */
    CHECK(hb__vault_meta_set(v, "sync.local-secret.other", cipher) == HB_OK);
    CHECK(hb_vault_local_secret_get(v, "other", &out) == HB_ERR_CRYPTO);
    CHECK_EQ_INT(hb_vault_verify_key(dbpath, DEK_A), HB_ERR_CRYPTO);
    CHECK_EQ_INT(hb_vault_local_secret_set(v, "other", NULL), HB_OK);
    CHECK(out == NULL);
    hb_vault_close(v);
    v = open_v(DEK_A);
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_OK);
    CHECK(out && !strcmp(out, "private-token-marker"));
    hb_secret_free(out); out = NULL;
    sqlite3 *db = NULL;
    CHECK(sqlite3_open(dbpath, &db) == SQLITE_OK);
    CHECK(sqlite3_exec(db, "CREATE TRIGGER deny_local BEFORE INSERT ON meta BEGIN SELECT RAISE(ABORT,'denied'); END", NULL, NULL, NULL) == SQLITE_OK);
    CHECK(hb_vault_local_secret_set(v, "account", "replacement") == HB_ERR_DB);
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_OK);
    CHECK(out && !strcmp(out, "private-token-marker"));
    hb_secret_free(out); out = NULL;
    CHECK(sqlite3_exec(db, "DROP TRIGGER deny_local", NULL, NULL, NULL) == SQLITE_OK);
    sqlite3_close(db);
    CHECK(hb_vault_local_secret_set(v, "account", NULL) == HB_OK);
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_ERR_NOT_FOUND);
    CHECK(hb_vault_local_secret_set(v, "account", "") == HB_OK);
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_OK);
    CHECK(out && !*out); hb_secret_free(out); out = NULL;
    CHECK(hb_vault_wipe(v) == HB_OK);
    CHECK(hb_vault_local_secret_get(v, "account", &out) == HB_ERR_NOT_FOUND);
    free(cipher);
    hb_vault_close(v);
}

static void test_update_snippet(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *snippet = hb_obj_new("snippet"), *stored = NULL, *host = hb_obj_new("host");
    hb_obj_set_str(snippet, "title", "before");
    hb_obj_set_str(snippet, "body", "original");
    hb_obj_set_str(snippet, "future_metadata", "preserve");
    CHECK_EQ_INT(hb_vault_put(v, snippet), HB_OK);
    CHECK_EQ_INT(hb_vault_put(v, host), HB_OK);
    struct cb_ctx observer = {0, {0}};
    hb_vault_set_change_cb(v, on_change, &observer);
    sqlite3 *db = NULL;
    CHECK_EQ_INT(sqlite3_open(dbpath, &db), SQLITE_OK);
    char *counter = NULL, *after = NULL;
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &counter), HB_OK);
    CHECK_EQ_INT(sqlite3_exec(db,
        "CREATE TRIGGER deny_snippet BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",
        NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_snippet(v, hb_obj_id(snippet), "new", "command", "global", true), HB_ERR_DB);
    CHECK_EQ_INT(observer.calls, 0);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(snippet), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "body"), "original"); hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(hb__vault_meta_get(v, "device_counter", &after), HB_OK);
    CHECK_EQ_STR(counter, after); free(counter); free(after);
    CHECK_EQ_INT(sqlite3_exec(db, "DROP TRIGGER deny_snippet", NULL, NULL, NULL), SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_snippet(v, hb_obj_id(snippet), "new", "command", "group:ops", true), HB_OK);
    CHECK_EQ_INT(observer.calls, 1);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(snippet), &stored), HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(stored, "title"), "new");
    CHECK_EQ_STR(hb_obj_get_str(stored, "body"), "command");
    CHECK_EQ_STR(hb_obj_get_str(stored, "scope"), "group:ops");
    CHECK_EQ_STR(hb_obj_get_str(stored, "future_metadata"), "preserve");
    CHECK(hb_obj_get_bool(stored, "run", false)); hb_obj_free(stored); stored = NULL;
    CHECK_EQ_INT(hb_vault_update_snippet(v, hb_obj_id(snippet), "new", "command", "group:ops", true), HB_OK);
    CHECK_EQ_INT(observer.calls, 1);
    CHECK_EQ_INT(hb_vault_update_snippet(v, hb_obj_id(host), "bad", "bad", "global", false), HB_ERR_INVALID);
    CHECK_EQ_INT(hb_vault_update_snippet(v, "missing", "bad", "bad", "global", false), HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(observer.calls, 1);
    CHECK_EQ_INT(hb_vault_delete(v, hb_obj_id(snippet)), HB_OK);
    observer.calls = 0;
    CHECK_EQ_INT(hb_vault_update_snippet(v, hb_obj_id(snippet), "bad", "bad", "global", false), HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(observer.calls, 0);
    CHECK_EQ_INT(hb_vault_get(v, hb_obj_id(snippet), &stored), HB_OK);
    CHECK(hb_obj_tombstone(stored));
    CHECK_EQ_STR(hb_obj_get_str(stored, "body"), "command");
    hb_obj_free(stored); hb_obj_free(snippet); hb_obj_free(host);
    sqlite3_close(db); hb_vault_close(v);
}

static void test_password_credential_lifecycle(void)
{
    hb_vault *v = open_v(DEK_A);
    hb_obj *cred = hb_obj_new("cred"), *host = hb_obj_new("host"), *current = NULL;
    sqlite3 *db = NULL;
    char *secret;
    hb_key_ref *refs = NULL;
    size_t nrefs = 0;
    hb_obj_set_str(cred,"name","original");
    CHECK_EQ_INT(hb_vault_create_credential(v,cred,"old-password"),HB_OK);
    CHECK_EQ_INT(sqlite3_open(dbpath,&db),SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(db,"CREATE TRIGGER deny_password BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",NULL,NULL,NULL),SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_credential(v,hb_obj_id(cred),"renamed","new-password"),HB_ERR_DB);
    CHECK_EQ_INT(hb_vault_get(v,hb_obj_id(cred),&current),HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(current,"name"),"original"); hb_obj_free(current);
    secret = hb_vault_get_secret(v,hb_obj_id(cred),"password");
    CHECK_EQ_STR(secret,"old-password"); hb_secret_free(secret);
    CHECK_EQ_INT(sqlite3_exec(db,"DROP TRIGGER deny_password",NULL,NULL,NULL),SQLITE_OK);
    CHECK_EQ_INT(hb_vault_update_credential(v,hb_obj_id(cred),"renamed",NULL),HB_OK);
    secret = hb_vault_get_secret(v,hb_obj_id(cred),"password");
    CHECK_EQ_STR(secret,"old-password"); hb_secret_free(secret);
    CHECK_EQ_INT(hb_vault_update_credential(v,hb_obj_id(cred),"renamed","new-password"),HB_OK);
    secret = hb_vault_get_secret(v,hb_obj_id(cred),"password");
    CHECK_EQ_STR(secret,"new-password"); hb_secret_free(secret);
    hb_obj_set_str(host,"auth","password"); hb_obj_set_str(host,"cred_id",hb_obj_id(cred));
    CHECK_EQ_INT(hb_vault_put(v,host),HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v,hb_obj_id(host),"password","stale-local-password"),HB_OK);
    secret = hb_vault_get_host_password(v,hb_obj_id(host));
    CHECK_EQ_STR(secret,"new-password"); hb_secret_free(secret);
    CHECK_EQ_INT(hb_vault_delete_credential_cascade(v,hb_obj_id(host),NULL,NULL),HB_ERR_INVALID);
    hb_obj_set_str(host,"cred_id","missing-credential"); CHECK_EQ_INT(hb_vault_put(v,host),HB_OK);
    CHECK(hb_vault_get_host_password(v,hb_obj_id(host)) == NULL);
    hb_obj_set_str(host,"cred_id",hb_obj_id(cred)); CHECK_EQ_INT(hb_vault_put(v,host),HB_OK);
    CHECK_EQ_INT(hb_vault_delete_credential_cascade(v,hb_obj_id(cred),&refs,&nrefs),HB_OK);
    CHECK(hb_vault_get_host_password(v,hb_obj_id(host)) == NULL);
    CHECK_EQ_INT(nrefs,1);
    CHECK_EQ_INT(hb_vault_get(v,hb_obj_id(host),&current),HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(current,"auth"),"ask"); CHECK(hb_obj_get_str(current,"cred_id") == NULL);
    hb_obj_free(current);
    CHECK_EQ_INT(hb_vault_update_credential(v,hb_obj_id(cred),"resurrect",NULL),HB_ERR_NOT_FOUND);
    CHECK_EQ_INT(hb_vault_undo_credential_cascade(v,hb_obj_id(cred),refs,nrefs),HB_OK);
    hb_key_refs_free(refs,nrefs); refs = NULL;
    CHECK_EQ_INT(hb_vault_get(v,hb_obj_id(host),&current),HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(current,"cred_id"),hb_obj_id(cred));
    CHECK_EQ_STR(hb_obj_get_str(current,"auth"),"password"); hb_obj_free(current);
    CHECK_EQ_INT(hb_vault_delete_credential_cascade(v,hb_obj_id(cred),&refs,&nrefs),HB_OK);
    CHECK_EQ_INT(hb_vault_get(v,hb_obj_id(host),&current),HB_OK);
    hb_obj_set_str(current,"auth","key"); CHECK_EQ_INT(hb_vault_put(v,current),HB_OK); hb_obj_free(current);
    CHECK_EQ_INT(hb_vault_undo_credential_cascade(v,hb_obj_id(cred),refs,nrefs),HB_OK);
    CHECK_EQ_INT(hb_vault_get(v,hb_obj_id(host),&current),HB_OK);
    CHECK_EQ_STR(hb_obj_get_str(current,"auth"),"key"); CHECK(hb_obj_get_str(current,"cred_id") == NULL);
    hb_obj_free(current); hb_key_refs_free(refs,nrefs);
    hb_obj_free(cred); hb_obj_free(host); sqlite3_close(db); hb_vault_close(v);
}

int main(void)
{
    mk_tmp();
    test_open_device_id();      rm_tmp();
    mk_tmp();
    test_put_get_list();        rm_tmp();
    mk_tmp();
    test_fv_and_noop();         rm_tmp();
    mk_tmp();
    test_delete_undelete();     rm_tmp();
    mk_tmp();
    test_secrets();             rm_tmp();
    mk_tmp();
    test_key_cascade();         rm_tmp();
    mk_tmp();
    test_export_import();       rm_tmp();
    mk_tmp();
    test_logs();                rm_tmp();
    mk_tmp();
    test_history();             rm_tmp();
    mk_tmp();
    test_settings();            rm_tmp();
    mk_tmp();
    test_migration_reopen();    rm_tmp();
    mk_tmp();
    test_migration_failure_atomic(); rm_tmp();
    mk_tmp();
    test_change_cb();           rm_tmp();
    mk_tmp();
    test_strv_and_copy();       rm_tmp();
    mk_tmp();
    test_checked_string_list(); rm_tmp();
    mk_tmp();
    test_update_snippet(); rm_tmp();
    mk_tmp();
    test_local_secrets(); rm_tmp();
    mk_tmp();
    test_full_wipe_atomic();    rm_tmp();
    mk_tmp();
    test_export_read_failure(); rm_tmp();
    mk_tmp();
    test_create_key_atomic();   rm_tmp();
    mk_tmp();
    test_create_credential_atomic(); rm_tmp();
    mk_tmp();
    test_update_key_metadata(); rm_tmp();
    mk_tmp();
    test_password_credential_lifecycle(); rm_tmp();

    fprintf(stderr, "%d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
