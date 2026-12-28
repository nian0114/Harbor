#include "test.h"
#include "harbor/offline_input.h"
#include "harbor/ssh.h"
#include <stdlib.h>

static void queue_contract(void)
{
    hb_offline_input *q = hb_offline_input_new();
    CHECK(q != NULL); if (!q) return;
    CHECK(!hb_offline_input_append(q, "x", 1));
    CHECK(hb_offline_input_bind(q, "route-a"));
    CHECK(hb_offline_input_append(q, "echo hello\r", 11));
    uint64_t revision = hb_offline_input_revision(q);
    size_t len = 99;
    CHECK(hb_offline_input_take(q, "route-b", revision, &len) == NULL);
    CHECK_EQ_INT(len, 0);
    CHECK(hb_offline_input_bind(q, "route-a"));
    CHECK_EQ_INT(hb_offline_input_revision(q), revision);
    CHECK(hb_offline_input_append(q, "next", 4));
    CHECK(hb_offline_input_take(q, "route-a", revision, &len) == NULL);
    CHECK_EQ_INT(hb_offline_input_size(q), 15);
    revision = hb_offline_input_revision(q);
    CHECK(hb_offline_input_copy(q, "route-b", revision, &len) == NULL);
    char *copy = hb_offline_input_copy(q, "route-a", revision, &len);
    CHECK(copy && len == 15 && !memcmp(copy, "echo hello\rnext", 15));
    hb_secret_free(copy);
    CHECK_EQ_INT(hb_offline_input_size(q), 15);
    CHECK_EQ_INT(hb_offline_input_revision(q), revision);
    char *bytes = hb_offline_input_take(q, "route-a", revision, &len);
    CHECK(bytes && len == 15 && !memcmp(bytes, "echo hello\rnext", 15));
    hb_secret_free(bytes);
    CHECK_EQ_INT(hb_offline_input_size(q), 0);
    CHECK(hb_offline_input_take(q, "route-a", revision, &len) == NULL);

    char *full = malloc(HB_OFFLINE_INPUT_LIMIT + 1);
    memset(full, 'x', HB_OFFLINE_INPUT_LIMIT + 1);
    CHECK(!hb_offline_input_append(q, full, HB_OFFLINE_INPUT_LIMIT + 1));
    CHECK(hb_offline_input_full(q));
    CHECK_EQ_INT(hb_offline_input_size(q), 0);
    CHECK(hb_offline_input_append(q, full, HB_OFFLINE_INPUT_LIMIT));
    revision = hb_offline_input_revision(q);
    CHECK(!hb_offline_input_append(q, "y", 1));
    CHECK(hb_offline_input_revision(q) != revision);
    CHECK_EQ_INT(hb_offline_input_size(q), HB_OFFLINE_INPUT_LIMIT);
    CHECK(hb_offline_input_take(q, "route-a", revision, &len) == NULL);
    bytes = hb_offline_input_take(q, "route-a", hb_offline_input_revision(q), &len);
    CHECK(bytes && len == HB_OFFLINE_INPUT_LIMIT && !memcmp(bytes, full, len));
    hb_secret_free(bytes); free(full);
    CHECK(!hb_offline_input_full(q));
    CHECK(hb_offline_input_append(q, "secret", 6));
    CHECK(hb_offline_input_bind(q, "route-b"));
    CHECK_EQ_INT(hb_offline_input_size(q), 0);
    CHECK(hb_offline_input_append(q, "x", 1));
    CHECK(hb_offline_input_bind(q, NULL));
    CHECK_EQ_INT(hb_offline_input_size(q), 0);
    CHECK(!hb_offline_input_append(q, "x", 1));
    hb_offline_input_clear(q);
    hb_offline_input_free(q);
    hb_offline_input_free(NULL);
}

static void typed_queue_contract(void)
{
    hb_offline_input *q = hb_offline_input_new();
    CHECK(q); if (!q) return;
    CHECK(hb_offline_input_bind(q, "route"));
    hb_input_event bad[] = {
        {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_NONE},
        {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_F1 + 12},
        {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_ENTER, .mods=8},
        {.kind=HB_INPUT_EVENT_UNICHAR, .unichar=0xd800},
        {.kind=HB_INPUT_EVENT_UNICHAR, .unichar=0x110000},
        {.kind=HB_INPUT_EVENT_PASTE, .bytes=NULL, .len=3},
        {.kind=HB_INPUT_EVENT_RAW, .bytes="", .len=0},
        {.kind=(hb_input_event_kind)99}
    };
    uint64_t revision = hb_offline_input_revision(q);
    for (size_t i=0; i<sizeof bad/sizeof *bad; i++) {
        CHECK(!hb_offline_input_append_event(q, &bad[i]));
        CHECK_EQ_INT(hb_offline_input_revision(q), revision);
        CHECK_EQ_INT(hb_offline_input_size(q), 0);
        CHECK(!hb_offline_input_full(q));
    }
    hb_input_event key = {.kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_UP, .mods=HB_MOD_ALT};
    for (size_t i=0; i<HB_OFFLINE_INPUT_LIMIT/8; i++)
        CHECK(hb_offline_input_append_event(q, &key));
    CHECK_EQ_INT(hb_offline_input_size(q), HB_OFFLINE_INPUT_LIMIT);
    revision = hb_offline_input_revision(q);
    CHECK(!hb_offline_input_append_event(q, &key));
    CHECK(hb_offline_input_full(q));
    CHECK(hb_offline_input_revision(q) != revision);
    size_t len=99;
    CHECK(!hb_offline_input_take(q, "route", hb_offline_input_revision(q), &len));
    CHECK_EQ_INT(len, 0);
    CHECK_EQ_INT(hb_offline_input_size(q), HB_OFFLINE_INPUT_LIMIT);
    hb_offline_input_clear(q);
    CHECK(!hb_offline_input_full(q));
    hb_input_event paste = {.kind=HB_INPUT_EVENT_PASTE, .bytes="secret", .len=6};
    CHECK(hb_offline_input_append_event(q, &paste));
    CHECK(!hb_offline_input_copy(q, "route", hb_offline_input_revision(q), &len));
    CHECK(hb_offline_input_bind(q, "new-route"));
    CHECK_EQ_INT(hb_offline_input_size(q), 0);
    hb_offline_input_free(q);
}

static void actual_route_identity(void)
{
    hb_ssh_opts opts = {0};
    opts.target = (hb_ssh_hop){.host="target", .user="alice", .port=22};
    hb_ssh_hop jumps[] = {
        {.host="outer", .user="bob", .port=2222},
        {.host="inner", .user="carol", .port=22}
    };
    opts.jumps = jumps; opts.njumps = 2;
    char *base = hb_ssh_input_identity(&opts), *changed;
    CHECK(base && strlen(base) == 64);
    opts.target.password = "irrelevant"; opts.target.label = "renamed";
    changed = hb_ssh_input_identity(&opts);
    CHECK(base && changed && !strcmp(base, changed)); free(changed);
    for (size_t i = 0; i < 3; i++) {
        hb_ssh_hop *h = i < 2 ? &jumps[i] : &opts.target;
        h->port++;
        changed = hb_ssh_input_identity(&opts);
        CHECK(base && changed && strcmp(base, changed)); free(changed);
        h->port--;
        const char *user = h->user; h->user = "changed";
        changed = hb_ssh_input_identity(&opts);
        CHECK(base && changed && strcmp(base, changed)); free(changed); h->user = user;
        const char *host = h->host; h->host = "changed";
        changed = hb_ssh_input_identity(&opts);
        CHECK(base && changed && strcmp(base, changed)); free(changed); h->host = host;
    }
    hb_ssh_hop tmp = jumps[0]; jumps[0] = jumps[1]; jumps[1] = tmp;
    changed = hb_ssh_input_identity(&opts);
    CHECK(base && changed && strcmp(base, changed)); free(changed);
    opts.njumps = 0;
    changed = hb_ssh_input_identity(&opts);
    CHECK(base && changed && strcmp(base, changed)); free(changed);
    opts.target.user = NULL;
    CHECK(hb_ssh_input_identity(&opts) == NULL);
    opts.target.user = "alice"; opts.target.port = -1;
    CHECK(hb_ssh_input_identity(&opts) == NULL);
    opts.target.port = 0;
    char *implicit = hb_ssh_input_identity(&opts);
    opts.target.port = 22;
    changed = hb_ssh_input_identity(&opts);
    CHECK(implicit && changed && !strcmp(implicit, changed));
    free(implicit); free(changed); free(base);
    opts.njumps = 1; opts.jumps = NULL;
    CHECK(hb_ssh_input_identity(&opts) == NULL);
    CHECK(hb_ssh_input_identity(NULL) == NULL);
    /* Length prefixes prevent field-boundary collisions. */
    opts.njumps = 0; opts.target.host = "ab"; opts.target.user = "c";
    base = hb_ssh_input_identity(&opts);
    opts.target.host = "a"; opts.target.user = "bc";
    changed = hb_ssh_input_identity(&opts);
    CHECK(base && changed && strcmp(base, changed)); free(base); free(changed);
}

int main(void)
{
    hb_core_init();
    queue_contract(); typed_queue_contract(); actual_route_identity();
    printf("offline-input: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    return hb_t_failures ? 1 : 0;
}
