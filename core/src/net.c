/* Private WinSock select sets must cover the forwarding engine's 256 clients
 * plus transport, wakeup and listeners. No fd_set crosses this module's ABI. */
#ifdef _WIN32
#ifndef FD_SETSIZE
#define FD_SETSIZE 512
#endif
#endif
#include "net.h"
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#else
#include "sockutil.h"
#include <poll.h>
#endif

#ifdef _WIN32
static INIT_ONCE startup_once = INIT_ONCE_STATIC_INIT;
static int startup_error;
static BOOL CALLBACK startup(PINIT_ONCE once, PVOID param, PVOID *context)
{
    WSADATA data;
    (void)once; (void)param; (void)context;
    startup_error = WSAStartup(MAKEWORD(2, 2), &data);
    return TRUE;
}
#endif

int hb_net_init(void)
{
#ifdef _WIN32
    InitOnceExecuteOnce(&startup_once, startup, NULL, NULL);
    if (startup_error) { WSASetLastError(startup_error); return -1; }
#endif
    return 0;
}

int hb_net_error(void)
{
#ifdef _WIN32
    return WSAGetLastError();
#else
    return errno;
#endif
}

static void set_error(int error)
{
#ifdef _WIN32
    WSASetLastError(error);
#else
    errno = error;
#endif
}

int hb_net_would_block(int error)
{
#ifdef _WIN32
    return error == WSAEWOULDBLOCK;
#else
    return error == EAGAIN || error == EWOULDBLOCK;
#endif
}

int hb_net_interrupted(int error)
{
#ifdef _WIN32
    return error == WSAEINTR;
#else
    return error == EINTR;
#endif
}

int hb_net_close(hb_socket socket)
{
    if (socket == HB_SOCKET_INVALID) return 0;
#ifdef _WIN32
    return closesocket(socket);
#else
    return close(socket);
#endif
}

intptr_t hb_net_recv(hb_socket socket, void *buffer, size_t length)
{
    if (length > INT_MAX) length = INT_MAX;
    return recv(socket, buffer, (int)length, 0);
}

intptr_t hb_net_send(hb_socket socket, const void *buffer, size_t length)
{
    if (length > INT_MAX) length = INT_MAX;
#ifdef _WIN32
    return send(socket, buffer, (int)length, 0);
#else
    return send(socket, buffer, length, HB_MSG_NOSIGNAL);
#endif
}

int hb_net_shutdown_write(hb_socket socket)
{
#ifdef _WIN32
    return shutdown(socket, SD_SEND);
#else
    return shutdown(socket, SHUT_WR);
#endif
}

#ifdef _WIN32
int hb_net_wait(hb_net_watch *watches, size_t count, int timeout_ms)
{
    /* Older Win10 WSAPoll can omit failed connects; select reports them. */
    if (!watches || !count || count > FD_SETSIZE || timeout_ms < 0) {
        WSASetLastError(WSAEINVAL);
        return -1;
    }
    fd_set reads, writes, errors;
    FD_ZERO(&reads); FD_ZERO(&writes); FD_ZERO(&errors);
    for (size_t i = 0; i < count; ++i) {
        watches[i].ready = 0;
        if (watches[i].socket == HB_SOCKET_INVALID) {
            WSASetLastError(WSAENOTSOCK); return -1;
        }
        if (watches[i].events & HB_NET_READ) FD_SET(watches[i].socket, &reads);
        if (watches[i].events & HB_NET_WRITE) FD_SET(watches[i].socket, &writes);
        FD_SET(watches[i].socket, &errors);
    }
    struct timeval timeout = {timeout_ms / 1000, (timeout_ms % 1000) * 1000};
    int result = select(0, &reads, &writes, &errors, &timeout);
    if (result <= 0) return result;
    int ready = 0;
    for (size_t i = 0; i < count; ++i) {
        hb_socket socket = watches[i].socket;
        if (FD_ISSET(socket, &reads)) watches[i].ready |= HB_NET_READ;
        if (FD_ISSET(socket, &writes)) watches[i].ready |= HB_NET_WRITE;
        if (FD_ISSET(socket, &errors)) watches[i].ready |= HB_NET_ERROR;
        if (watches[i].ready) ++ready;
    }
    return ready;
}
#else
int hb_net_wait(hb_net_watch *watches, size_t count, int timeout_ms)
{
    if (!watches || !count || count > INT_MAX || timeout_ms < 0) {
        set_error(EINVAL);
        return -1;
    }
    struct pollfd local[8];
    struct pollfd *items = count <= 8 ? local : calloc(count, sizeof *items);
    if (!items) return -1;
    for (size_t i = 0; i < count; ++i) {
        watches[i].ready = 0;
        items[i] = (struct pollfd){ .fd = watches[i].socket };
        if (watches[i].events & HB_NET_READ) items[i].events |= POLLIN;
        if (watches[i].events & HB_NET_WRITE) items[i].events |= POLLOUT;
    }
    int result = poll(items, count, timeout_ms);
    int error = result < 0 ? hb_net_error() : 0;
    if (result > 0) {
        for (size_t i = 0; i < count; ++i) {
            if (items[i].revents & POLLIN) watches[i].ready |= HB_NET_READ;
            if (items[i].revents & POLLOUT) watches[i].ready |= HB_NET_WRITE;
            if (items[i].revents & (POLLERR | POLLNVAL)) watches[i].ready |= HB_NET_ERROR;
            if (items[i].revents & POLLHUP) watches[i].ready |= HB_NET_READ | HB_NET_HANGUP;
        }
    }
    if (items != local) free(items);
    if (result < 0) set_error(error);
    return result;
}
#endif

#ifdef _WIN32
static int configure(hb_socket socket)
{
    u_long nonblocking = 1;
    if (!SetHandleInformation((HANDLE)socket, HANDLE_FLAG_INHERIT, 0)) {
        WSASetLastError(WSAEACCES);
        return -1;
    }
    return ioctlsocket(socket, FIONBIO, &nonblocking);
}
#endif

int hb_net_pair(hb_socket pair[2])
{
    if (!pair) {
#ifdef _WIN32
        set_error(WSAEINVAL);
#else
        set_error(EINVAL);
#endif
        return -1;
    }
    pair[0] = pair[1] = HB_SOCKET_INVALID;
    if (hb_net_init() < 0) return -1;
#ifdef _WIN32
    hb_socket listener = HB_SOCKET_INVALID, client = HB_SOCKET_INVALID;
    hb_socket server = HB_SOCKET_INVALID;
    struct sockaddr_in address = {0}, local = {0}, peer = {0};
    int size = sizeof(address), error, exclusive = 1;
    listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (listener == HB_SOCKET_INVALID) goto failed;
    if (configure(listener) < 0) goto failed;
    if (setsockopt(listener, SOL_SOCKET, SO_EXCLUSIVEADDRUSE,
                   (const char *)&exclusive, sizeof(exclusive)) != 0) goto failed;
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)) != 0
        || listen(listener, SOMAXCONN) != 0
        || getsockname(listener, (struct sockaddr *)&address, &size) != 0) goto failed;
    client = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (client == HB_SOCKET_INVALID || configure(client) < 0) goto failed;
    if (connect(client, (struct sockaddr *)&address, sizeof(address)) != 0) {
        if (!hb_net_would_block(hb_net_error())) goto failed;
        hb_net_watch watch = { client, HB_NET_WRITE, 0 };
        int pending = 0, pending_size = sizeof(pending);
        int ready = hb_net_wait(&watch, 1, 2000);
        if (ready == 0) WSASetLastError(WSAETIMEDOUT);
        if (ready <= 0) goto failed;
        if (getsockopt(client, SOL_SOCKET, SO_ERROR, (char *)&pending, &pending_size) != 0) goto failed;
        if (pending) { WSASetLastError(pending); goto failed; }
    }
    size = sizeof(local);
    if (getsockname(client, (struct sockaddr *)&local, &size) != 0) goto failed;
    ULONGLONG deadline = GetTickCount64() + 2000;
    for (;;) {
        ULONGLONG now = GetTickCount64();
        if (now >= deadline) { WSASetLastError(WSAETIMEDOUT); goto failed; }
        hb_net_watch watch = { listener, HB_NET_READ, 0 };
        int ready = hb_net_wait(&watch, 1, (int)(deadline - now));
        if (ready == 0) WSASetLastError(WSAETIMEDOUT);
        if (ready <= 0) goto failed;
        size = sizeof(peer);
        server = accept(listener, (struct sockaddr *)&peer, &size);
        if (server == HB_SOCKET_INVALID) {
            if (hb_net_would_block(hb_net_error())) continue;
            goto failed;
        }
        if (peer.sin_addr.s_addr == local.sin_addr.s_addr && peer.sin_port == local.sin_port) break;
        hb_net_close(server); server = HB_SOCKET_INVALID;
    }
    if (configure(server) < 0) goto failed;
    hb_net_close(listener);
    pair[0] = client; pair[1] = server;
    return 0;
failed:
    error = hb_net_error();
    hb_net_close(listener); hb_net_close(client); hb_net_close(server);
    set_error(error);
    return -1;
#else
    if (hb__socketpair(AF_UNIX, SOCK_STREAM | HB_SOCK_NONBLOCK | HB_SOCK_CLOEXEC, 0, pair) < 0) {
        /* The Darwin shim may have already closed both sockets after creation. */
        pair[0] = pair[1] = HB_SOCKET_INVALID;
        return -1;
    }
    return 0;
#endif
}

int hb_net_shutdown(hb_socket socket)
{
#ifdef _WIN32
    return shutdown(socket, SD_BOTH);
#else
    return shutdown(socket, SHUT_RDWR);
#endif
}

hb_socket hb_net_open(int family, int type, int protocol)
{
    if (hb_net_init() < 0) return HB_SOCKET_INVALID;
#ifdef _WIN32
    hb_socket value = socket(family, type, protocol);
    if (value != HB_SOCKET_INVALID && configure(value) < 0) {
        int error = hb_net_error();
        hb_net_close(value);
        set_error(error);
        return HB_SOCKET_INVALID;
    }
    return value;
#else
    return hb__socket(family, type | HB_SOCK_NONBLOCK | HB_SOCK_CLOEXEC, protocol);
#endif
}

int hb_net_connect(hb_socket socket, const struct sockaddr *address, size_t size)
{
    if (connect(socket, address, (int)size) == 0) return 0;
    int error = hb_net_error();
#ifdef _WIN32
    if (error == WSAEWOULDBLOCK || error == WSAEINPROGRESS) return 1;
#else
    if (error == EINPROGRESS) return 1;
#endif
    return -1;
}

int hb_net_connect_error(hb_socket socket)
{
    int error = 0;
#ifdef _WIN32
    int size = sizeof(error);
    if (getsockopt(socket, SOL_SOCKET, SO_ERROR, (char *)&error, &size) != 0)
#else
    socklen_t size = sizeof(error);
    if (getsockopt(socket, SOL_SOCKET, SO_ERROR, &error, &size) != 0)
#endif
        return hb_net_error();
    return error;
}

int hb_net_refused(int error)
{
#ifdef _WIN32
    return error == WSAECONNREFUSED;
#else
    return error == ECONNREFUSED;
#endif
}

int hb_net_send_buffer(hb_socket socket, int size)
{
#ifdef _WIN32
    return setsockopt(socket, SOL_SOCKET, SO_SNDBUF, (const char *)&size, sizeof(size));
#else
    return setsockopt(socket, SOL_SOCKET, SO_SNDBUF, &size, sizeof(size));
#endif
}

hb_socket hb_net_accept(hb_socket listener, struct sockaddr *address, socklen_t *size)
{
#ifdef _WIN32
    hb_socket socket = accept(listener, address, size);
    if (socket != HB_SOCKET_INVALID && configure(socket) < 0) {
        int error = hb_net_error();
        hb_net_close(socket);
        set_error(error);
        return HB_SOCKET_INVALID;
    }
    return socket;
#else
    return hb__accept4(listener, address, size, HB_SOCK_NONBLOCK | HB_SOCK_CLOEXEC);
#endif
}
