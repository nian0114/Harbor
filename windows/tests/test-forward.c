/* Real, explicitly supplied disposable SSH fixture. The server must allow
 * forwarding and expose an echo target. Never uses a production Vault. */
#include "net.h"
#include "harbor/common.h"
#include "harbor/pf.h"
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sqlite3.h>
#include <wchar.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s (socket %d)\n", __LINE__, #x, hb_net_error()); exit(1); } } while (0)

typedef struct {
    int connected, listening, port, exited, error;
    uint64_t up, down;
    uint32_t active, total;
} state;

static void pump(hb_session *s, state *st)
{
    hb_sess_event ev;
    while (hb_session_next_event(s, &ev)) {
        if (ev.type == HB_SESS_EV_HOSTKEY) hb_session_hostkey_reply(s, true);
        if (ev.type == HB_SESS_EV_PROMPT) hb_session_prompt_reply(s, NULL);
        if (ev.type == HB_SESS_EV_CONNECTED) st->connected = 1;
        if (ev.type == HB_SESS_EV_EXIT) st->exited = 1;
        if (ev.type == HB_SESS_EV_ERROR) {
            st->error = ev.code;
            fprintf(stderr, "Forward session: %d %s\n", ev.code, ev.text ? ev.text : "");
        }
        if (ev.type == HB_SESS_EV_FORWARD && ev.pf) {
            if (ev.pf->kind == HB_PF_EV_LISTENING) {st->listening = 1; st->port = ev.pf->bound_port;}
            st->up = ev.pf->bytes_up; st->down = ev.pf->bytes_down;
            st->active = ev.pf->active; st->total = ev.pf->total;
            if (ev.pf->message) fprintf(stderr, "Forward warning: %s\n", ev.pf->message);
        }
        hb_sess_event_clear(&ev);
    }
}

static hb_session *start(const hb_ssh_opts *opts, const hb_pf_rule *rule, state *st)
{
    char *error = NULL;
    hb_session *s = hb_session_new_forward(opts, rule, NULL, &error);
    if (!s) fprintf(stderr, "Cannot create forward: %s\n", error ? error : "");
    free(error); CHECK(s);
    int64_t until = hb_now_ms() + 20000;
    while (!st->listening && !st->error && !st->exited && hb_now_ms() < until) {pump(s, st); Sleep(2);}
    CHECK(st->connected && st->listening && st->port > 0);
    return s;
}

static hb_socket connect_to(const char *host, int port)
{
    struct addrinfo hints = {0}, *addresses = NULL;
    hints.ai_socktype = SOCK_STREAM; hints.ai_family = AF_INET;
    char service[16]; snprintf(service, sizeof service, "%d", port);
    CHECK(getaddrinfo(host, service, &hints, &addresses) == 0);
    hb_socket fd = hb_net_open(addresses->ai_family, SOCK_STREAM, IPPROTO_TCP);
    CHECK(fd != HB_SOCKET_INVALID);
    int result = hb_net_connect(fd, addresses->ai_addr, addresses->ai_addrlen);
    freeaddrinfo(addresses);
    CHECK(result >= 0);
    hb_net_watch watch = {fd, HB_NET_WRITE, 0};
    CHECK(hb_net_wait(&watch, 1, 5000) > 0 && hb_net_connect_error(fd) == 0);
    return fd;
}

static void bytes(hb_socket fd, void *buffer, size_t length, int sending)
{
    size_t done = 0;
    int64_t until = hb_now_ms() + 15000;
    while (done < length && hb_now_ms() < until) {
        intptr_t n = sending ? hb_net_send(fd, (char *)buffer+done, length-done)
                             : hb_net_recv(fd, (char *)buffer+done, length-done);
        if (n > 0) done += (size_t)n;
        else {CHECK(n < 0 && hb_net_would_block(hb_net_error())); Sleep(1);}
    }
    CHECK(done == length);
}

static void socks(hb_socket fd, const char *host, int port, int domain)
{
    unsigned char greeting[] = {5,1,0}, reply[16], request[300] = {5,1,0,1};
    /* Fragmentation, including between version and method count. */
    bytes(fd, greeting, 1, 1); Sleep(5); bytes(fd, greeting+1, 2, 1);
    bytes(fd, reply, 2, 0); CHECK(reply[0] == 5 && reply[1] == 0);
    int length;
    if (domain) {
        request[3] = 3; request[4] = (unsigned char)strlen(host);
        memcpy(request+5, host, strlen(host)); length = 5+(int)strlen(host);
    } else {CHECK(inet_pton(AF_INET, host, request+4) == 1); length = 8;}
    request[length++] = (unsigned char)(port>>8); request[length++] = (unsigned char)port;
    bytes(fd, request, (size_t)length, 1);
    bytes(fd, reply, 10, 0); CHECK(reply[0] == 5 && reply[1] == 0 && reply[3] == 1);
}

static void exchange(hb_session *s, state *st, const char *host, int port,
                     const char *dest, int dest_port, int clients, size_t length, int dynamic)
{
    hb_socket fds[96];
    size_t sent[96] = {0}, received[96] = {0};
    int shut[96] = {0}, done[96] = {0}, remaining = clients;
    CHECK(clients <= 96);
    for (int i = 0; i < clients; ++i) {
        fds[i] = connect_to(host, port);
        if (dynamic) socks(fds[i], i & 1 ? "localhost" : dest, dest_port, i & 1);
    }
    int64_t until = hb_now_ms() + 90000;
    unsigned char data[16384];
    while (remaining && hb_now_ms() < until) {
        int progress = 0;
        for (int i = 0; i < clients; ++i) {
            if (done[i]) continue;
            if (sent[i] < length) {
                size_t chunk = length-sent[i]; if (chunk > sizeof data) chunk = sizeof data;
                for (size_t k = 0; k < chunk; ++k) data[k] = (unsigned char)((sent[i]+k)*31u+i);
                intptr_t n = hb_net_send(fds[i], data, chunk);
                if (n > 0) {sent[i] += (size_t)n; progress = 1;}
                else CHECK(n < 0 && hb_net_would_block(hb_net_error()));
            } else if (!shut[i]) {CHECK(hb_net_shutdown_write(fds[i]) == 0); shut[i] = 1;}
            intptr_t n = hb_net_recv(fds[i], data, sizeof data);
            if (n > 0) {
                CHECK(received[i]+(size_t)n <= length);
                for (intptr_t k = 0; k < n; ++k) CHECK(data[k] == (unsigned char)((received[i]+k)*31u+i));
                received[i] += (size_t)n; progress = 1;
            } else if (!n) {
                CHECK(sent[i] == length && received[i] == length);
                done[i] = 1; --remaining; hb_net_close(fds[i]);
            } else CHECK(hb_net_would_block(hb_net_error()));
        }
        pump(s, st); CHECK(!st->error && !st->exited);
        if (!progress) Sleep(1);
    }
    CHECK(!remaining);
    until = hb_now_ms()+4000;
    while ((st->up < length*(size_t)clients || st->down < length*(size_t)clients || st->active) && hb_now_ms() < until) {
        pump(s, st); Sleep(5);
    }
    CHECK(st->up >= length*(size_t)clients && st->down >= length*(size_t)clients && !st->active);
}

static void stop(hb_session *s, state *st)
{
    int64_t before = hb_now_ms();
    hb_session_close(s);
    while (!st->exited && hb_now_ms()-before < 5000) {pump(s, st); Sleep(2);}
    CHECK(st->exited && !st->error);
    hb_session_free(s);
    CHECK(hb_now_ms()-before < 6000);
}

typedef struct {
    hb_socket listener;
    volatile LONG stop;
} echo_server;

/* One remote client's echo endpoint lives on the Windows side. */
static DWORD WINAPI echo_thread(void *context)
{
    echo_server *server = context;
    hb_socket fd = HB_SOCKET_INVALID;
    unsigned char buffer[65536];
    size_t used = 0;
    int eof = 0;
    while (!InterlockedCompareExchange(&server->stop, 0, 0)) {
        if (fd == HB_SOCKET_INVALID) fd = hb_net_accept(server->listener, NULL, NULL);
        if (fd != HB_SOCKET_INVALID) {
            if (!eof && used < sizeof buffer) {
                intptr_t n = hb_net_recv(fd, buffer+used, sizeof buffer-used);
                if (n > 0) used += (size_t)n;
                else if (!n) eof = 1;
                else if (!hb_net_would_block(hb_net_error())) eof = 1;
            }
            if (used) {
                intptr_t n = hb_net_send(fd, buffer, used);
                if (n > 0) {used -= (size_t)n; memmove(buffer, buffer+n, used);}
                else if (!hb_net_would_block(hb_net_error())) used = 0;
            }
            if (eof && !used) {
                hb_net_shutdown_write(fd); hb_net_close(fd);
                fd = HB_SOCKET_INVALID; eof = 0;
            }
        }
        Sleep(1);
    }
    hb_net_close(fd); return 0;
}

/* Fault injection is limited to the desktop fixture's disposable Vault. */
static int vault_fault(const char *mode)
{
    wchar_t directory[32768], path[32768];
    DWORD size=GetEnvironmentVariableW(L"HARBOR_DATA_DIR",directory,32768);
    if (!size || size>=32000 || !wcsstr(directory,L"harbor-forward-")) return 3;
    swprintf_s(path,32768,L"%ls/vault.db",directory);
    if (GetFileAttributesW(path)==INVALID_FILE_ATTRIBUTES) return 3;
    char utf8[131072];
    if (!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,path,-1,utf8,sizeof utf8,NULL,NULL))return 3;
    const char *sql=NULL;
    if (!strcmp(mode,"--block-delete"))
        sql="CREATE TRIGGER fixture_forward_delete BEFORE UPDATE OF tombstone ON objects "
            "WHEN NEW.type='forward' AND NEW.tombstone=1 "
            "BEGIN SELECT RAISE(ABORT,'forward delete fixture failure'); END";
    else if (!strcmp(mode,"--block-restore"))
        sql="CREATE TRIGGER fixture_forward_restore BEFORE UPDATE OF tombstone ON objects "
            "WHEN NEW.type='forward' AND NEW.tombstone=0 "
            "BEGIN SELECT RAISE(ABORT,'forward restore fixture failure'); END";
    else if (!strcmp(mode,"--clear-faults"))
        sql="DROP TRIGGER IF EXISTS fixture_forward_delete; DROP TRIGGER IF EXISTS fixture_forward_restore;";
    if (!sql) return 3;
    sqlite3 *db=NULL;
    if (sqlite3_open_v2(utf8,&db,SQLITE_OPEN_READWRITE,NULL)!=SQLITE_OK) {sqlite3_close(db);return 4;}
    sqlite3_busy_timeout(db,2000);
    int rc=sqlite3_exec(db,sql,NULL,NULL,NULL);
    if (rc!=SQLITE_OK) fprintf(stderr,"Fault injection: %s\n",sqlite3_errmsg(db));
    sqlite3_close(db);
    return rc==SQLITE_OK?0:4;
}

int main(int argc, char **argv)
{
    if (argc==2) return vault_fault(argv[1]);
    if (argc != 6) {fprintf(stderr, "Usage: test-forward SSH_HOST SSH_PORT USER KEY ECHO_PORT\n"); return 2;}
    CHECK(hb_core_init() == HB_OK && hb_net_init() == 0);
    hb_ssh_opts opts = {0};
    opts.target.host = argv[1]; opts.target.port = atoi(argv[2]); opts.target.user = argv[3];
    opts.target.auth = HB_SSH_AUTH_KEY; opts.target.identity_file = argv[4];
    opts.connect_timeout_s = 8; opts.keepalive_s = 2;
    hb_pf_rule rule = {HB_PF_LOCAL, "127.0.0.1", 0, argv[1], atoi(argv[5])};
    state st = {0}; hb_session *s = start(&opts, &rule, &st);
    char *error = NULL;
    CHECK(hb_pf_probe_bind("127.0.0.1", st.port, &error) != HB_OK && error); free(error); error = NULL;
    hb_pf_rule duplicate = rule; duplicate.bind_port = st.port;
    CHECK(!hb_session_new_forward(&opts, &duplicate, NULL, &error) && error); free(error);
    exchange(s, &st, "127.0.0.1", st.port, argv[1], rule.dest_port, 80, 128*1024, 0);
    exchange(s, &st, "127.0.0.1", st.port, argv[1], rule.dest_port, 1, 8*1024*1024, 0);
    int port = st.port; stop(s, &st);
    CHECK(hb_pf_probe_bind("127.0.0.1", port, NULL) == HB_OK);
    puts("Local: 80 concurrent binary echoes, 8 MiB transfer, half-close, stats, exclusive bind and cleanup: OK");

    st = (state){0}; rule.kind = HB_PF_DYNAMIC; s = start(&opts, &rule, &st);
    exchange(s, &st, "127.0.0.1", st.port, argv[1], rule.dest_port, 4, 1024*1024, 1);
    hb_socket invalid = connect_to("127.0.0.1", st.port);
    unsigned char greeting[] = {5,1,2}, response[2]; bytes(invalid, greeting, 3, 1); bytes(invalid, response, 2, 0);
    CHECK(response[0] == 5 && response[1] == 0xff); hb_net_close(invalid);
    invalid = connect_to("127.0.0.1", st.port);
    greeting[2] = 0; bytes(invalid, greeting, 3, 1); bytes(invalid, response, 2, 0);
    unsigned char udp[] = {5,3,0,1,127,0,0,1,0,80}, refused[10];
    bytes(invalid, udp, 10, 1); bytes(invalid, refused, 10, 0); CHECK(refused[1] == 7);
    hb_net_close(invalid); stop(s, &st);
    puts("SOCKS5: fragmented IPv4/domain CONNECT, binary data, half-close, no-auth negotiation and UDP refusal: OK");

    echo_server echo = {hb_net_open(AF_INET, SOCK_STREAM, IPPROTO_TCP), 0};
    CHECK(echo.listener != HB_SOCKET_INVALID);
    struct sockaddr_in address = {0}; address.sin_family = AF_INET; address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(bind(echo.listener, (struct sockaddr *)&address, sizeof address) == 0 && listen(echo.listener, 8) == 0);
    int size = sizeof address; CHECK(getsockname(echo.listener, (struct sockaddr *)&address, &size) == 0);
    HANDLE worker = CreateThread(NULL, 0, echo_thread, &echo, 0, NULL); CHECK(worker);
    st = (state){0}; rule = (hb_pf_rule){HB_PF_REMOTE, "0.0.0.0", 0, "127.0.0.1", ntohs(address.sin_port)};
    s = start(&opts, &rule, &st);
    exchange(s, &st, argv[1], st.port, NULL, 0, 1, 2*1024*1024, 0);
    stop(s, &st); InterlockedExchange(&echo.stop, 1);
    CHECK(WaitForSingleObject(worker, 3000) == WAIT_OBJECT_0);
    CloseHandle(worker); hb_net_close(echo.listener);
    puts("Remote: server-selected port to Windows loopback, 2 MiB binary data, half-close, counters and shutdown: OK");

    hb_ssh_hop jump = opts.target; opts.jumps = &jump; opts.njumps = 1;
    opts.target.host = "127.0.0.1";
    st = (state){0}; rule = (hb_pf_rule){HB_PF_LOCAL, "127.0.0.1", 0, argv[1], atoi(argv[5])};
    s = start(&opts, &rule, &st);
    exchange(s, &st, "127.0.0.1", st.port, NULL, 0, 2, 1024*1024, 0);
    hb_socket active = connect_to("127.0.0.1", st.port);
    unsigned char pending[8192] = {1}; bytes(active, pending, sizeof pending, 1);
    stop(s, &st); hb_net_close(active);
    puts("ProxyJump: real nested SSH forwarding, binary echoes and active cancellation: OK");
    return 0;
}
