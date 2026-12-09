#include "harbor/serial.h"
#include "session_priv.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

typedef struct {
    int fd, code;
    bool ended, saved, exclusive;
    struct termios original;
} serial_port;

static speed_t baud_rate(int value)
{
    switch (value) {
    case 1200: return B1200;
    case 2400: return B2400;
    case 4800: return B4800;
    case 9600: return B9600;
    case 19200: return B19200;
    case 38400: return B38400;
    case 57600: return B57600;
    case 115200: return B115200;
    case 230400: return B230400;
    default: return (speed_t)-1;
    }
}
static int port_fd(void *ctx) { return ((serial_port *)ctx)->fd; }
static ssize_t port_read(void *ctx, char *buf, size_t len)
{
    serial_port *p = ctx;
    ssize_t n = read(p->fd, buf, len);
    if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
        p->ended = true; p->code = -1;
    }
    return n;
}
static ssize_t port_write(void *ctx, const char *buf, size_t len)
{
    serial_port *p = ctx;
    ssize_t n = write(p->fd, buf, len);
    if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
        p->ended = true; p->code = -1;
    }
    return n;
}
static int port_resize(void *ctx, int rows, int cols) { (void)ctx; (void)rows; (void)cols; return 0; }
static bool port_exit(void *ctx, int *code)
{
    serial_port *p = ctx;
    struct pollfd fd = { .fd = p->fd, .events = 0 };
    if (!p->ended && poll(&fd, 1, 0) > 0 && (fd.revents & (POLLHUP | POLLERR | POLLNVAL))) {
        p->ended = true; p->code = -1;
    }
    if (p->ended && code) *code = p->code;
    return p->ended;
}
static const char *port_reason(void *ctx) { return ((serial_port *)ctx)->code == 0 ? "serial closed" : "serial disconnected"; }
static void port_release(serial_port *p)
{
    if (p->fd >= 0) {
        if (p->saved) tcsetattr(p->fd, TCSANOW, &p->original);
        if (p->exclusive) ioctl(p->fd, TIOCNXCL);
        close(p->fd);
        p->fd = -1;
    }
}
static void port_close(void *ctx) { serial_port *p = ctx; p->ended = true; p->code = 0; port_release(p); }
static void port_destroy(void *ctx) { port_release(ctx); free(ctx); }
hb_session *hb_session_new_serial(const hb_serial_opts *opts, int rows, int cols,
                                  int scrollback_lines, hb_vt *reuse)
{
    struct termios attr;
    struct stat st;
    speed_t speed;
    serial_port *p;
    hb_session *s;
    int error;
    if (!opts || !opts->device || !*opts->device || rows <= 0 || cols <= 0 ||
        opts->data_bits < 5 || opts->data_bits > 8 || opts->stop_bits < 1 || opts->stop_bits > 2 ||
        opts->parity < HB_SERIAL_PARITY_NONE || opts->parity > HB_SERIAL_PARITY_ODD ||
        opts->flow < HB_SERIAL_FLOW_NONE || opts->flow > HB_SERIAL_FLOW_SOFTWARE ||
        (speed = baud_rate(opts->baud)) == (speed_t)-1) { errno = EINVAL; return NULL; }
    p = calloc(1, sizeof *p);
    if (!p) return NULL;
    p->fd = open(opts->device, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (p->fd < 0) { free(p); return NULL; }
    if (fstat(p->fd, &st) != 0 || !S_ISCHR(st.st_mode) || !isatty(p->fd)) { errno = ENOTTY; goto fail; }
    // Some pseudo-terminal drivers accept TIOCEXCL without enforcing open-time
    // exclusion. An advisory vnode lock also prevents competing Harbor owners.
    if (flock(p->fd, LOCK_EX | LOCK_NB) < 0) goto fail;
    if (ioctl(p->fd, TIOCEXCL) < 0) goto fail;
    p->exclusive = true;
    if (tcgetattr(p->fd, &p->original) < 0) goto fail;
    p->saved = true;
    attr = p->original;
    cfmakeraw(&attr);
    attr.c_cflag = (attr.c_cflag & ~(CSIZE | PARENB | PARODD | CSTOPB | CRTSCTS)) | CLOCAL | CREAD;
    attr.c_cflag |= opts->data_bits == 5 ? CS5 : opts->data_bits == 6 ? CS6 : opts->data_bits == 7 ? CS7 : CS8;
    if (opts->stop_bits == 2) attr.c_cflag |= CSTOPB;
    if (opts->parity != HB_SERIAL_PARITY_NONE) {
        attr.c_cflag |= PARENB;
        attr.c_iflag |= INPCK;
        if (opts->parity == HB_SERIAL_PARITY_ODD) attr.c_cflag |= PARODD;
    }
    if (opts->flow == HB_SERIAL_FLOW_HARDWARE) attr.c_cflag |= CRTSCTS;
    attr.c_iflag &= ~(IXON | IXOFF | IXANY);
    if (opts->flow == HB_SERIAL_FLOW_SOFTWARE) attr.c_iflag |= IXON | IXOFF;
    attr.c_cc[VMIN] = 1; attr.c_cc[VTIME] = 0;
    if (cfsetispeed(&attr, speed) < 0 || cfsetospeed(&attr, speed) < 0 || tcsetattr(p->fd, TCSANOW, &attr) < 0) goto fail;
    hb_session_transport tr = { .ctx = p, .fd = port_fd, .read = port_read, .write = port_write,
        .resize = port_resize, .poll_exit = port_exit, .close = port_close, .destroy = port_destroy,
        .exit_text = port_reason, .raw_device = true };
    s = hb_session_new_transport(&tr, rows, cols, scrollback_lines, reuse);
    if (!s) { errno = ENOMEM; goto fail; }
    return s;
fail:
    error = errno; port_destroy(p); errno = error; return NULL;
}
