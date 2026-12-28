/* Exercise the actual page replay gate against a live session worker. The
 * controller supplies a borrowed session and the actual route identity. */
#include <harbor/session.h>
#include <harbor/offline_input.h>
bool test_replay(hb_offline_input *queue, const char *identity, uint64_t revision,
                  hb_session *session, hb_input_snapshot expected);
#define hb_offline_input_replay test_replay
#include "../src/hb-ssh-page.c"
#undef hb_offline_input_replay
#include "../../core/src/session_priv.h"
#include <errno.h>

/* Inject a state transition precisely after the page's last sample. */
static gboolean change_before_enqueue;
bool test_replay(hb_offline_input *queue, const char *identity, uint64_t revision,
                  hb_session *session, hb_input_snapshot expected)
{
    if (change_before_enqueue)
        hb__session_reply_reset(session, HB__REPLY_PROMPT);
    return hb_offline_input_replay(queue, identity, revision, session, expected);
}

static hb_session *current_session;
static const char *current_identity;
hb_session *hb_conn_ctl_session(HbConnCtl *ctl)
{ (void)ctl; return current_session; }
const char *hb_conn_ctl_input_identity(HbConnCtl *ctl)
{ (void)ctl; return current_identity; }

static hb_socket socket_fd(void *ctx) { return *(hb_socket *)ctx; }
static ssize_t socket_read(void *ctx, char *bytes, size_t size)
{ return hb_net_recv(socket_fd(ctx), bytes, size); }
static ssize_t socket_write(void *ctx, const char *bytes, size_t size)
{ return hb_net_send(socket_fd(ctx), bytes, size); }
static void socket_stop(void *ctx) { hb_net_shutdown(socket_fd(ctx)); }
static void socket_free(void *ctx)
{ hb_net_close(socket_fd(ctx)); free(ctx); }

typedef struct {
    HbSshPage page;
    hb_socket peer;
    hb_session *session;
    BufferReply approval;
} ReplayFixture;

static void setup(ReplayFixture *fx, gconstpointer unused)
{
    (void)unused;
    change_before_enqueue = FALSE;
    hb_socket pair[2];
    g_assert_cmpint(hb_net_pair(pair), ==, 0);
    hb_socket *fd = g_new(hb_socket, 1); *fd = pair[0];
    hb_session_transport transport = { .ctx=fd, .fd=socket_fd,
        .read=socket_read, .write=socket_write, .close=socket_stop,
        .destroy=socket_free };
    fx->session = current_session = hb_session_new_transport(&transport, 24, 80, 100, NULL);
    g_assert_nonnull(fx->session);
    fx->peer = pair[1];
    current_identity = "actual-ordered-route";
    fx->page.inbuf = hb_offline_input_new();
    g_assert_nonnull(fx->page.inbuf);
    g_assert_true(hb_offline_input_bind(fx->page.inbuf, current_identity));
    g_assert_true(hb_offline_input_append(fx->page.inbuf, "echo recovered\r", 15));
    fx->approval = (BufferReply){ .session=fx->session,
        .identity=(char *)current_identity,
        .revision=hb_offline_input_revision(fx->page.inbuf),
        .context=hb_session_input_state(fx->session) };
    g_assert_cmpint(fx->approval.context.state, ==, HB_INPUT_UNKNOWN);
}

static void teardown(ReplayFixture *fx, gconstpointer unused)
{
    (void)unused;
    hb_session_free(fx->session);
    hb_net_close(fx->peer);
    hb_offline_input_free(fx->page.inbuf);
    current_session = NULL;
}

static void no_delivery(ReplayFixture *fx)
{
    hb_net_watch watch = { .socket=fx->peer, .events=HB_NET_READ };
    int ready = hb_net_wait(&watch, 1, 30);
    g_assert_cmpint(ready, >=, 0);
    if (ready) {
        char byte;
        /* A closed session makes EOF readable, but delivers no input. */
        g_assert_cmpint(hb_net_recv(fx->peer, &byte, 1), ==, 0);
    }
}

static void rejects_stale(ReplayFixture *fx, gconstpointer which)
{
    switch (GPOINTER_TO_INT(which)) {
    case 0: fx->page.connecting = TRUE; break;
    case 1: fx->page.dead = TRUE; break;
    case 2: current_session = NULL; break;
    case 3: current_identity = "edited-jump-or-target"; break;
    case 4:
        g_assert_true(hb_offline_input_append(fx->page.inbuf, "next", 4)); break;
    case 5:
        hb__session_reply_reset(fx->session, HB__REPLY_PROMPT); break;
    case 6: {
        hb_vt *vt = hb_session_vt(fx->session);
        hb_vt_lock(vt);
        hb_vt_feed(vt, "\033]133;A\007\033]133;C\007", 16);
        hb_vt_unlock(vt);
        break;
    }
    case 7: hb_session_close(fx->session); break;
    case 8: change_before_enqueue = TRUE; break;
    default: g_assert_not_reached();
    }
    g_assert_false(buffer_replay(&fx->page, &fx->approval));
    g_assert_cmpuint(hb_offline_input_size(fx->page.inbuf), >=, 15);
    no_delivery(fx);
}

static void sends_once(ReplayFixture *fx, gconstpointer unused)
{
    (void)unused;
    no_delivery(fx); /* A connection alone must never flush the queue. */
    g_assert_true(buffer_replay(&fx->page, &fx->approval));
    g_assert_cmpuint(hb_offline_input_size(fx->page.inbuf), ==, 0);
    hb_net_watch watch = { .socket=fx->peer, .events=HB_NET_READ };
    g_assert_cmpint(hb_net_wait(&watch, 1, 3000), ==, 1);
    char bytes[32];
    g_assert_cmpint(hb_net_recv(fx->peer, bytes, sizeof bytes), ==, 15);
    g_assert_cmpmem(bytes, 15, "echo recovered\r", 15);
    g_assert_false(buffer_replay(&fx->page, &fx->approval));
    no_delivery(fx);
}

static void discard(ReplayFixture *fx, gconstpointer unused)
{
    (void)unused;
    hb_offline_input_clear(fx->page.inbuf);
    g_assert_false(buffer_replay(&fx->page, &fx->approval));
    no_delivery(fx);
}

static void typed_recovery(ReplayFixture *fx, gconstpointer unused)
{
    (void)unused;
    hb_offline_input_clear(fx->page.inbuf);
    hb_input_event events[] = {
        { .kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_UP },
        { .kind=HB_INPUT_EVENT_PASTE, .bytes="one\ntwo", .len=7 },
        { .kind=HB_INPUT_EVENT_UNICHAR, .unichar=' ', .mods=HB_MOD_CTRL },
        { .kind=HB_INPUT_EVENT_KEY, .key=HB_KEY_ENTER }
    };
    for (size_t i=0; i<G_N_ELEMENTS(events); i++)
        g_assert_true(hb_offline_input_append_event(fx->page.inbuf, &events[i]));
    fx->approval.revision = hb_offline_input_revision(fx->page.inbuf);
    size_t len;
    g_assert_null(hb_offline_input_take(fx->page.inbuf, current_identity,
                                        fx->approval.revision, &len));
    /* Encoding must use the new shell's modes, even if changed after typing. */
    const char *mode = "\033[?1h\033[?2004h";
    hb_vt_feed(hb_session_vt(fx->session), mode, strlen(mode));
    no_delivery(fx);
    g_assert_true(buffer_replay(&fx->page, &fx->approval));
    g_assert_cmpuint(hb_offline_input_size(fx->page.inbuf), ==, 0);
    const char expected[] = "\033OA\033[200~one\ntwo\033[201~\0\r";
    char bytes[64]; size_t got=0;
    hb_net_watch watch = { .socket=fx->peer, .events=HB_NET_READ };
    while (got < sizeof(expected)-1) {
        g_assert_cmpint(hb_net_wait(&watch, 1, 3000), ==, 1);
        ssize_t n=hb_net_recv(fx->peer, bytes+got, sizeof(bytes)-got);
        g_assert_cmpint(n, >, 0); got+=(size_t)n;
    }
    g_assert_cmpmem(bytes, got, expected, sizeof(expected)-1);
    g_assert_false(buffer_replay(&fx->page, &fx->approval));
    no_delivery(fx);
}

int main(int argc, char **argv)
{
    g_test_init(&argc, &argv, NULL);
    hb_core_init();
    const char *paths[] = { "connecting", "ended-page", "replaced-session",
        "route-change", "queue-change", "sensitive", "context-revision", "closed-session", "change-before-enqueue" };
    for (int i=0; i<9; i++) {
        char *name = g_strdup_printf("/offline-replay/reject/%s", paths[i]);
        g_test_add(name, ReplayFixture, GINT_TO_POINTER(i), setup, rejects_stale, teardown);
        g_free(name);
    }
    g_test_add("/offline-replay/approved-once", ReplayFixture, NULL, setup, sends_once, teardown);
    g_test_add("/offline-replay/discard", ReplayFixture, NULL, setup, discard, teardown);
    g_test_add("/offline-replay/typed-new-shell-modes", ReplayFixture, NULL, setup, typed_recovery, teardown);
    return g_test_run();
}
