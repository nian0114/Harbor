#ifndef HB_NET_H
#define HB_NET_H
#include <stddef.h>
#include <stdint.h>
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
typedef SOCKET hb_socket;
#define HB_SOCKET_INVALID INVALID_SOCKET
#else
#include <sys/socket.h>
typedef int hb_socket;
#define HB_SOCKET_INVALID (-1)
#endif

enum { HB_NET_READ = 1, HB_NET_WRITE = 2, HB_NET_ERROR = 4, HB_NET_HANGUP = 8 };
typedef struct {
    hb_socket socket;
    unsigned events, ready;
} hb_net_watch;

/* Internal socket-only primitives. Never truncate Windows handles to int or
 * close them with CRT close(). Startup is process-scoped and thread-safe. */
int hb_net_init(void);
int hb_net_error(void); /* native WSA/errno code; capture before cleanup */
int hb_net_would_block(int error);
int hb_net_interrupted(int error);
int hb_net_close(hb_socket socket);
/* Nonblocking, non-inheritable full-duplex pair for wakeups/ProxyJump pumps.
 * Windows uses an endpoint-verified loopback pair. Failure invalidates both
 * outputs and retains no sockets. */
int hb_net_pair(hb_socket pair[2]);
/* Ready socket count, zero on timeout, -1 on error. Timeout >= 0.
 * Windows supports up to 512 watches (private WinSock select capacity). */
int hb_net_wait(hb_net_watch *watches, size_t count, int timeout_ms);
/* Short I/O and would-block expected; zero recv means EOF. */
intptr_t hb_net_recv(hb_socket socket, void *buffer, size_t length);
intptr_t hb_net_send(hb_socket socket, const void *buffer, size_t length);
int hb_net_shutdown_write(hb_socket socket);
int hb_net_shutdown(hb_socket socket);
hb_socket hb_net_open(int family, int type, int protocol);
/* connect: 0 connected, 1 pending, -1 failed; finish: native socket error. */
int hb_net_connect(hb_socket socket, const struct sockaddr *address, size_t size);
int hb_net_connect_error(hb_socket socket);
int hb_net_refused(int error);
int hb_net_send_buffer(hb_socket socket, int size);
/* Accepted sockets are nonblocking and non-inheritable, just like open(). */
hb_socket hb_net_accept(hb_socket listener, struct sockaddr *address, socklen_t *size);
#endif
