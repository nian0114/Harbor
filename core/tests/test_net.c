#include "net.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#ifdef _WIN32
#include <windows.h>
_Static_assert(sizeof(hb_socket) == sizeof(void *), "SOCKET must retain pointer width");
#else
#include <fcntl.h>
#include <netinet/in.h>
#endif

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "line %d: %s (native error %d)\n", __LINE__, #expr, hb_net_error()); exit(1); } } while (0)

static void check_pair(void)
{
    hb_socket pair[2];
    CHECK(hb_net_pair(pair) == 0);
    CHECK(pair[0] != HB_SOCKET_INVALID && pair[1] != HB_SOCKET_INVALID);
    for (int i = 0; i < 2; ++i) {
#ifdef _WIN32
        DWORD flags;
        CHECK(GetHandleInformation((HANDLE)pair[i], &flags));
        CHECK(!(flags & HANDLE_FLAG_INHERIT));
#else
        CHECK(fcntl(pair[i], F_GETFL) & O_NONBLOCK);
        CHECK(fcntl(pair[i], F_GETFD) & FD_CLOEXEC);
#endif
    }
    char bytes[8192];
    CHECK(hb_net_recv(pair[1], bytes, sizeof(bytes)) < 0);
    CHECK(hb_net_would_block(hb_net_error()));
    hb_net_watch watches[2] = {{pair[0], HB_NET_READ, 0}, {pair[1], HB_NET_READ, 0}};
    CHECK(hb_net_wait(watches, 2, 5) == 0);
    CHECK(!watches[0].ready && !watches[1].ready);
    const char forward[] = "wake";
    const char reverse[] = "reply";
    CHECK(hb_net_send(pair[0], forward, sizeof(forward)) == sizeof(forward));
    CHECK(hb_net_wait(watches, 2, 1000) > 0);
    CHECK(watches[1].ready & HB_NET_READ);
    CHECK(hb_net_recv(pair[1], bytes, sizeof(bytes)) == sizeof(forward));
    CHECK(!memcmp(bytes, forward, sizeof(forward)));
    CHECK(hb_net_send(pair[1], reverse, sizeof(reverse)) == sizeof(reverse));
    CHECK(hb_net_wait(watches, 2, 1000) > 0);
    CHECK(watches[0].ready & HB_NET_READ);
    CHECK(hb_net_recv(pair[0], bytes, sizeof(bytes)) == sizeof(reverse));
    CHECK(!memcmp(bytes, reverse, sizeof(reverse)));

    /* Fill the pipe until real backpressure, then drain and verify each byte.
     * A dropped byte or accidental blocking call fails or times out. */
    char block[8192];
    memset(block, 0x5a, sizeof(block));
    size_t sent = 0, received = 0;
    int blocked = 0;
    while (sent < 64u * 1024 * 1024) {
        intptr_t n = hb_net_send(pair[0], block, sizeof(block));
        if (n < 0) {
            CHECK(hb_net_would_block(hb_net_error()));
            blocked = 1;
            break;
        }
        CHECK(n > 0);
        sent += (size_t)n;
    }
    CHECK(blocked);
    while (received < sent) {
        hb_net_watch watch = {pair[1], HB_NET_READ, 0};
        CHECK(hb_net_wait(&watch, 1, 1000) > 0);
        intptr_t n = hb_net_recv(pair[1], bytes, sizeof(bytes));
        CHECK(n > 0);
        for (intptr_t i = 0; i < n; ++i) CHECK(bytes[i] == 0x5a);
        received += (size_t)n;
    }
    CHECK(received == sent);
    CHECK(hb_net_shutdown_write(pair[0]) == 0);
    hb_net_watch watch = {pair[1], HB_NET_READ, 0};
    CHECK(hb_net_wait(&watch, 1, 1000) > 0);
    CHECK(hb_net_recv(pair[1], bytes, sizeof(bytes)) == 0);
    CHECK(hb_net_send(pair[1], reverse, sizeof(reverse)) == sizeof(reverse));
    watch.socket = pair[0];
    CHECK(hb_net_wait(&watch, 1, 1000) > 0);
    CHECK(hb_net_recv(pair[0], bytes, sizeof(bytes)) == sizeof(reverse));
    CHECK(hb_net_close(pair[0]) == 0);
    CHECK(hb_net_close(pair[1]) == 0);
}

static void check_large_wait(void)
{
    /* More than WinSock's default 64 entries; forwarding can watch 266. */
    enum { COUNT = 270 };
    hb_socket pairs[COUNT][2];
    hb_net_watch watches[COUNT];
    for (int i = 0; i < COUNT; ++i) {
        CHECK(hb_net_pair(pairs[i]) == 0);
        watches[i] = (hb_net_watch){pairs[i][1], HB_NET_READ, 0};
    }
    CHECK(hb_net_wait(watches, COUNT, 0) == 0);
    CHECK(hb_net_send(pairs[COUNT-1][0], "Z", 1) == 1);
    CHECK(hb_net_wait(watches, COUNT, 2000) == 1);
    CHECK(watches[COUNT-1].ready & HB_NET_READ);
    for (int i = 0; i < COUNT; ++i) {
        hb_net_close(pairs[i][0]); hb_net_close(pairs[i][1]);
    }
}

static void check_connect(void)
{
    hb_socket listener = hb_net_open(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    CHECK(listener != HB_SOCKET_INVALID);
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(bind(listener, (struct sockaddr *)&address, sizeof(address)) == 0);
#ifdef _WIN32
    int size = sizeof(address);
#else
    socklen_t size = sizeof(address);
#endif
    CHECK(getsockname(listener, (struct sockaddr *)&address, &size) == 0);
    CHECK(listen(listener, 1) == 0);
    hb_socket client = hb_net_open(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    CHECK(client != HB_SOCKET_INVALID);
    CHECK(hb_net_send_buffer(client, 4096) == 0);
    int result = hb_net_connect(client, (struct sockaddr *)&address, sizeof(address));
    CHECK(result >= 0);
    hb_net_watch watch = {client, HB_NET_WRITE, 0};
    CHECK(hb_net_wait(&watch, 1, 2000) > 0);
    CHECK(hb_net_connect_error(client) == 0);
    watch = (hb_net_watch){listener, HB_NET_READ, 0};
    CHECK(hb_net_wait(&watch, 1, 2000) > 0);
    hb_socket accepted = hb_net_accept(listener, NULL, NULL);
    CHECK(accepted != HB_SOCKET_INVALID);
#ifdef _WIN32
    DWORD flags;
    CHECK(GetHandleInformation((HANDLE)accepted, &flags) && !(flags & HANDLE_FLAG_INHERIT));
#else
    CHECK(fcntl(accepted, F_GETFL) & O_NONBLOCK);
    CHECK(fcntl(accepted, F_GETFD) & FD_CLOEXEC);
#endif
    char byte;
    CHECK(hb_net_recv(accepted, &byte, 1) < 0 && hb_net_would_block(hb_net_error()));
    hb_net_close(accepted);
    CHECK(hb_net_close(client) == 0);
    CHECK(hb_net_close(listener) == 0);
    /* Bound but non-listening socket deterministically refuses a connection. */
    listener = hb_net_open(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    address.sin_port = 0;
    CHECK(bind(listener, (struct sockaddr *)&address, sizeof(address)) == 0);
    size = sizeof(address);
    CHECK(getsockname(listener, (struct sockaddr *)&address, &size) == 0);
    client = hb_net_open(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    result = hb_net_connect(client, (struct sockaddr *)&address, sizeof(address));
    int error;
    if (result < 0) error = hb_net_error();
    else {
        watch = (hb_net_watch){client, HB_NET_WRITE, 0};
        CHECK(hb_net_wait(&watch, 1, 3000) > 0);
        error = hb_net_connect_error(client);
    }
    CHECK(hb_net_refused(error));
    hb_net_close(client);
    hb_net_close(listener);
}

int main(void)
{
    CHECK(hb_net_init() == 0);
    CHECK(hb_net_init() == 0);
    CHECK(hb_net_pair(NULL) == -1);
    CHECK(hb_net_wait(NULL, 0, 0) == -1);
    check_connect();
    check_large_wait();
    for (int i = 0; i < 20; ++i) check_pair();
    puts("Native socket pair: duplex, nonblocking, noninheritance, backpressure, half-close and repeat cleanup: OK");
    return 0;
}
