/* rd_vnc.c — VNC 后端（libvncclient）。所有 libvncclient 调用只发生在 rd worker 线程；
 * hb_rd_close 仅通过 be->sock 的 shutdown 打断阻塞中的 I/O。 */

#include "rd_priv.h"
#include "harbor/common.h"
#include "resolve.h"
#include "sockutil.h"

#include <rfb/rfbclient.h>

#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <netdb.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <sodium.h>
#include <limits.h>

#if defined(rfbEncodingExtendedClipboard) && defined(LIBVNCSERVER_HAVE_LIBZ)
#define HB_VNC_EXTENDED_CLIPBOARD 1
#endif

typedef struct {
    pthread_mutex_t mu;
    int sock;           /* 我们预连的 fd；abort 用，-1 无 */
    bool auth_attempted; /* 到过密码阶段 → init 失败映射 AUTH */
    bool cancelled;      /* PROMPT 被取消 → ERROR CANCELLED */
    bool connected;
    bool latin1_warned;
    uint8_t *converted;
    size_t converted_size;
} rd_vnc;

static rd_vnc *beptr(hb_rd *rd) { return rd->be; }

static void vnc_log_quiet(const char *fmt, ...)
{
    (void)fmt;
}

/* ---------- Latin-1 ↔ UTF-8（VNC ClientCutText 语义） ---------- */

static char *latin1_to_utf8(const char *s, int len)
{
    /* 每个 Latin-1 字节 → 1 或 2 个 UTF-8 字节 */
    char *out = malloc((size_t)len * 2 + 1);
    if (!out)
        return NULL;
    char *p = out;
    for (int i = 0; i < len; i++) {
        unsigned c = (unsigned char)s[i];
        if (c < 0x80)
            *p++ = (char)c;
        else {
            *p++ = (char)(0xC0 | (c >> 6));
            *p++ = (char)(0x80 | (c & 0x3F));
        }
    }
    *p = 0;
    return out;
}

static char *utf8_to_latin1(const char *u, int *out_len)
{
    size_t n = strlen(u);
    char *out = malloc(n + 1);
    if (!out)
        return NULL;
    int j = 0;
    for (size_t i = 0; i < n;) {
        unsigned char c = (unsigned char)u[i];
        uint32_t cp;
        size_t adv;
        if (c < 0x80) { cp = c; adv = 1; }
        else if ((c & 0xE0) == 0xC0 && i + 1 < n) {
            cp = ((c & 0x1F) << 6) | (u[i + 1] & 0x3F); adv = 2;
        } else if ((c & 0xF0) == 0xE0 && i + 2 < n) {
            cp = ((c & 0x0F) << 12) | ((u[i + 1] & 0x3F) << 6) | (u[i + 2] & 0x3F); adv = 3;
        } else if ((c & 0xF8) == 0xF0 && i + 3 < n) {
            cp = 0x110000; adv = 4; /* >Latin-1 一律 ? */
        } else { cp = 0x110000; adv = 1; }
        out[j++] = cp <= 0xFF ? (char)cp : '?';
        i += adv;
    }
    out[j] = 0;
    if (out_len)
        *out_len = j;
    return out;
}

/* ---------- libvncclient 回调 ---------- */

static char *vnc_get_password(rfbClient *client)
{
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    rd_vnc *be = beptr(rd);
    be->auth_attempted = true;
    hb__rd_stage(rd, HB_RD_STAGE_AUTHENTICATION, HB_TR("VNC 密码认证…"));
    if (rd->password)
        return strdup(rd->password); /* libvncclient 用后 free() */
    if (rd->o.noninteractive) { be->cancelled=true; return NULL; }
    hb__rd_conn_guard_pause(rd);
    hb__rd_arm_prompt(rd);
    hb_rd_event ev = { .type = HB_RD_EV_PROMPT, .code = 0,
                       .text = (char *)HB_TR("服务器要求 VNC 密码") };
    hb__rd_push(rd, &ev);
    char *user = NULL, *pass = NULL, *dom = NULL;
    bool prompted = hb__rd_wait_prompt(rd, &user, &pass, &dom);
    hb__rd_conn_guard_resume(rd);
    if (!prompted) {
        free(user);
        free(dom);
        be->cancelled = true;
        return NULL;
    }
    free(user);
    free(dom);
    if (!pass) {
        be->cancelled = true;
        return NULL;
    }
    char *ret = strdup(pass); /* 给 libvncclient 的普通 malloc 副本 */
    sodium_free(pass);
    return ret;
}

static rfbBool vnc_malloc_fb(rfbClient *client)
{
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    rd_vnc *be = beptr(rd);
    uint8_t *nb = realloc(client->frameBuffer,
                          (size_t)client->width * client->height * (client->format.bitsPerPixel / 8));
    if (!nb)
        return FALSE;
    client->frameBuffer = nb;
    if (be->connected)
        hb__rd_resize(rd, client->width, client->height);
    return TRUE;
}

static void vnc_got_update(rfbClient *client, int x, int y, int w, int h)
{
    if (client->width <= 0 || client->height <= 0 || x < 0 || y < 0 ||
        w <= 0 || h <= 0 || w > client->width - x || h > client->height - y)
        return;
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    if (client->format.bitsPerPixel == 32) {
        hb__rd_fb_update(rd, client->frameBuffer, client->width * 4,
                         client->width, client->height, x, y, w, h);
        return;
    }
    rd_vnc *be = beptr(rd);
    size_t size = (size_t)client->width * client->height * 4;
    if (be->converted_size != size) {
        uint8_t *pixels = realloc(be->converted, size);
        if (!pixels) return;
        be->converted = pixels;
        be->converted_size = size;
    }
    int bpp = client->format.bitsPerPixel / 8;
    for (int row = y; row < y + h; row++) {
        for (int col = x; col < x + w; col++) {
            size_t i = (size_t)row * client->width + col;
            unsigned value = client->frameBuffer[i*bpp];
            if (bpp == 2) value |= (unsigned)client->frameBuffer[i*bpp+1] << 8;
            be->converted[i*4] = ((value >> client->format.blueShift) & client->format.blueMax)*255/client->format.blueMax;
            be->converted[i*4+1] = ((value >> client->format.greenShift) & client->format.greenMax)*255/client->format.greenMax;
            be->converted[i*4+2] = ((value >> client->format.redShift) & client->format.redMax)*255/client->format.redMax;
            be->converted[i*4+3] = 0;
        }
    }
    hb__rd_fb_update(rd,be->converted,client->width*4,client->width,client->height,x,y,w,h);
}

static void vnc_got_cut(rfbClient *client, const char *text, int len)
{
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    char *u = latin1_to_utf8(text, len);
    if (u) {
        hb__rd_clipboard(rd, u);
        free(u);
    }
}

#ifdef HB_VNC_EXTENDED_CLIPBOARD
static void vnc_got_cut_utf8(rfbClient *client, const char *text, int len)
{
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    if (!text || len <= 0) return;
    if (!text[len-1]) --len;
    if (memchr(text, 0, len)) return;
    char *copy = strndup(text, len);
    if (copy) {
        hb__rd_clipboard(rd, copy);
        free(copy);
    }
}
#endif

static void vnc_got_cursor(rfbClient *client, int xhot, int yhot,
                           int w, int h, int bpp)
{
    hb_rd *rd = rfbClientGetClientData(client, (void *)vnc_get_password);
    if (bpp != 4 || !client->rcSource || w <= 0 || h <= 0)
        return;
    size_t n = (size_t)w * h;
    uint8_t *bgra = calloc(n, 4);
    if (!bgra)
        return;
    for (size_t i = 0; i < n; i++) {
        /* rcMask 每像素 1 bit，MSB first */
        int mb = (client->rcMask[i / 8] >> (7 - (i % 8))) & 1;
        if (mb) {
            memcpy(bgra + i * 4, client->rcSource + i * 4, 4);
            bgra[i * 4 + 3] = 0xFF;
        }
    }
    hb__rd_cursor(rd, w, h, xhot, yhot, bgra);
    free(bgra);
}

/* ---------- 画质预设 ---------- */

static void vnc_apply_quality(hb_rd *rd, rfbClient *cl)
{
    switch (rd->o.quality) {
    case HB_RD_Q_FAST:
        cl->appData.encodingsString = "copyrect tight";
        cl->appData.qualityLevel = 2;
        cl->appData.compressLevel = 1;
        break;
    case HB_RD_Q_HIGH:
        cl->appData.encodingsString = "copyrect zrle hextile raw";
        cl->appData.qualityLevel = 9;
        cl->appData.compressLevel = 9;
        break;
    case HB_RD_Q_BALANCED:
    default:
        cl->appData.encodingsString = "copyrect tight zrle";
        cl->appData.qualityLevel = 6;
        cl->appData.compressLevel = 6;
        break;
    }
}

/* ---------- 自管理 TCP 连接（精确的错误映射 + 可中止） ---------- */

static bool vnc_cancelled(void *ctx)
{
    return hb__rd_closing(ctx);
}

static int tcp_connect(hb_rd *rd, hb_rd_err *err, char *det, size_t dlen)
{
    struct addrinfo *ai = NULL;
    int gai;
    enum hb_resolve_result rc = hb__resolve(rd->o.host, rd->o.port, rd->conn_deadline,
                                             vnc_cancelled, rd, &ai, &gai);
    if (rc != HB_RES_OK) {
        if (gai)
            snprintf(det, dlen, "getaddrinfo: %s", gai_strerror(gai));
        *err = rc == HB_RES_CANCEL ? HB_RD_ERR_CANCELLED :
               rc == HB_RES_TIMEOUT ? HB_RD_ERR_TIMEOUT : HB_RD_ERR_REFUSED;
        return -1;
    }
    int fd = -1;
    *err = HB_RD_ERR_REFUSED;
    for (struct addrinfo *p = ai; p; p = p->ai_next) {
        if (rd->closing || hb_now_ms() >= rd->conn_deadline) {
            *err = rd->closing ? HB_RD_ERR_CANCELLED : HB_RD_ERR_TIMEOUT;
            break;
        }
        fd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
        if (fd < 0)
            continue;
        /* libvncclient 之后要在这个 fd 上 send：macOS 无 MSG_NOSIGNAL，
         * 关 SO_NOSIGPIPE（Linux 该调用为 no-op，libvnc 内部用
         * MSG_NOSIGNAL 或全局屏蔽）。 */
        hb__sock_no_sigpipe(fd);
        int fl = fcntl(fd, F_GETFL);
        if (fl < 0 || fcntl(fd, F_SETFL, fl | O_NONBLOCK) < 0) {
            close(fd);
            fd = -1;
            continue;
        }
        int r = connect(fd, p->ai_addr, p->ai_addrlen);
        if (r == 0)
            break;
        if (errno != EINPROGRESS) {
            snprintf(det, dlen, "connect: %s", strerror(errno));
            close(fd);
            fd = -1;
            continue;
        }
        struct pollfd pfd = { .fd = fd, .events = POLLOUT };
        int pr = 0;
        while (!rd->closing) {
            int64_t left = rd->conn_deadline - hb_now_ms();
            if (left <= 0) {
                pr = 0;
                break;
            }
            pr = poll(&pfd, 1, left > 50 ? 50 : (int)left);
            if (pr > 0 || (pr < 0 && errno != EINTR))
                break;
        }
        if (rd->closing) {
            *err = HB_RD_ERR_CANCELLED;
        } else if (pr == 0) {
            snprintf(det, dlen, "connect timeout %ds", rd->o.connect_timeout_s);
            *err = HB_RD_ERR_TIMEOUT;
        } else if (pr < 0) {
            snprintf(det, dlen, "poll: %s", strerror(errno));
        } else {
            int so = 0;
            socklen_t sl = sizeof so;
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &sl) < 0)
                so = errno;
            if (so == 0)
                break;
            snprintf(det, dlen, "connect: %s", strerror(so));
            *err = so == ETIMEDOUT ? HB_RD_ERR_TIMEOUT : HB_RD_ERR_REFUSED;
        }
        close(fd);
        fd = -1;
        if (hb__rd_closing(rd)) {
            *err = HB_RD_ERR_CANCELLED;
            break;
        }
    }
    freeaddrinfo(ai);
    if (fd >= 0) {
        /* 连接完成，回到阻塞模式便于库内语义一致 */
        int fl = fcntl(fd, F_GETFL);
        fcntl(fd, F_SETFL, fl & ~O_NONBLOCK);
    }
    return fd;
}

void hb__rd_vnc_abort(hb_rd *rd)
{
    rd_vnc *be = beptr(rd);
    if (!be)
        return;
    pthread_mutex_lock(&be->mu);
    if (be->sock >= 0)
        shutdown(be->sock, SHUT_RDWR);
    pthread_mutex_unlock(&be->mu);
}

/* ---------- worker ---------- */

void hb__rd_vnc_run(hb_rd *rd)
{
    rd_vnc *be = calloc(1, sizeof *be);
    if (!be) {
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("无法连接到服务器"), "allocation failed");
        return;
    }
    pthread_mutex_init(&be->mu, NULL);
    be->sock = -1;
    rd->be = be;
    char det[512] = { 0 };
    hb_rd_err err;

    hb__rd_stage(rd, HB_RD_STAGE_TRANSPORT, HB_TR("正在连接…"));
    int fd = tcp_connect(rd, &err, det, sizeof det);
    if (fd < 0) {
        const char *cn = err == HB_RD_ERR_TIMEOUT   ? HB_TR("连接超时")
                         : err == HB_RD_ERR_CANCELLED ? HB_TR("已取消")
                                                      : HB_TR("无法连接到服务器");
        hb__rd_error(rd, err, cn, det);
        return;
    }
    hb__rd_stage(rd, HB_RD_STAGE_HANDSHAKE, HB_TR("RFB 握手…"));
    /* 静默 libvncclient 日志（可能含协议细节；口令永不经此路径） */
    rfbClientLog = vnc_log_quiet;
    rfbClientErr = vnc_log_quiet;
    rfbClient *cl = rfbGetClient(8, 3, 4);
    if (!cl) {
        close(fd);
        hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("RFB 握手失败"), "allocation failed");
        return;
    }
    /* rd.h 帧缓冲契约是 BGRX（内存字节 B,G,R,X）。rfbGetClient(8,3,4)
     * 在 LE 主机上给 redShift=0 → 实际产出 RGBX（0.9.14/0.9.15 相同），
     * 显式指定位移，让 SetPixelFormat 请求 BGRX，与 RDP 后端一致。
     * 必须在 rfbInitClient 前设置——像素格式随初始化发给服务器。 */
    cl->format.redShift = 16;
    cl->format.greenShift = 8;
    cl->format.blueShift = 0;
    if (rd->o.color_depth == 8 || rd->o.color_depth == 16) {
        bool low = rd->o.color_depth == 8;
        cl->format.bitsPerPixel = low ? 8 : 16;
        cl->format.depth = low ? 8 : 16;
        cl->format.bigEndian = FALSE;
        cl->format.trueColour = TRUE;
        cl->format.redMax = low ? 7 : 31; cl->format.greenMax = low ? 7 : 63; cl->format.blueMax = low ? 3 : 31;
        cl->format.redShift = low ? 5 : 11; cl->format.greenShift = low ? 2 : 5; cl->format.blueShift = 0;
    }
    cl->programName = "harbor";
    cl->serverHost = strdup(rd->o.host);
    cl->serverPort = rd->o.port;
    cl->sock = fd;
    cl->listenSpecified = TRUE; /* Already connected. Do not open a second socket. */
    cl->canHandleNewFBSize = TRUE;
    cl->connectTimeout = rd->o.connect_timeout_s;
    vnc_apply_quality(rd, cl);
    cl->appData.useRemoteCursor = TRUE;
    cl->GetPassword = vnc_get_password;
    cl->MallocFrameBuffer = vnc_malloc_fb;
    cl->GotFrameBufferUpdate = vnc_got_update;
    cl->GotXCutText = vnc_got_cut;
#ifdef HB_VNC_EXTENDED_CLIPBOARD
    cl->GotXCutTextUTF8 = vnc_got_cut_utf8;
#endif
    cl->GotCursorShape = vnc_got_cursor;
    rfbClientSetClientData(cl, (void *)vnc_get_password, rd);
    /* rfbInitClient frees cl and closes its socket on failure. Keep a separate
     * descriptor for abort until both the call and the watchdog have ended. */
    int control = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    pthread_mutex_lock(&be->mu);
    be->sock = control;
    pthread_mutex_unlock(&be->mu);
    bool started = control >= 0 && !rd->closing && hb__rd_conn_guard_start(rd);
    bool initialized = started && rfbInitClient(cl, NULL, NULL);
    if (started)
        hb__rd_conn_guard_stop(rd);
    pthread_mutex_lock(&be->mu);
    if (control >= 0)
        close(control);
    bool ready = initialized && !rd->closing && !hb__rd_conn_timed_out(rd);
    be->sock = ready ? cl->sock : -1;
    pthread_mutex_unlock(&be->mu);
    if (initialized && cl->sock != fd)
        close(fd);
    if (!ready) {
        if (!started || initialized)
            rfbClientCleanup(cl);
        if (hb__rd_conn_timed_out(rd))
            hb__rd_error(rd, HB_RD_ERR_TIMEOUT, HB_TR("连接超时"), "handshake timeout");
        else if (hb__rd_closing(rd) || be->cancelled)
            hb__rd_error(rd, HB_RD_ERR_CANCELLED, HB_TR("已取消"), NULL);
        else if (!started)
            hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("RFB 握手失败"), "watchdog unavailable");
        else if (be->auth_attempted)
            hb__rd_error(rd, HB_RD_ERR_AUTH, HB_TR("密码错误"), "vncAuth failed");
        else
            hb__rd_error(rd, HB_RD_ERR_PROTOCOL, HB_TR("RFB 握手失败"),
                         "server does not speak RFB or auth type mismatch");
        return;
    }

    be->connected = true;
    hb__rd_color_depth(rd, cl->format.depth);
    const char *sec = rd->o.quality == HB_RD_Q_HIGH   ? "VncAuth · ZRLE"
                      : rd->o.quality == HB_RD_Q_FAST ? "VncAuth · Tight"
                                                      : "VncAuth · Tight+ZRLE";
    hb__rd_connected(rd, cl->width, cl->height,
                     cl->desktopName ? cl->desktopName : "", sec);
    /* 已认证：擦掉主存里的口令副本 */
    hb__rd_wipe_password(rd);

    int cmdfd = hb__rd_in_wait_fd(rd);
    while (!hb__rd_closing(rd)) {
        /* poll(cl->sock + cmd_r)：输入经 cmd 管道立刻唤醒，不等 RFB 消息。
         * WaitForMessage 只看 socket，输入会排在最长 50ms 后——鼠标延迟感明显。
         * cl->buffered > 0 说明 libvncclient 缓冲里已有（部分）报文，直接交给
         * HandleRFBServerMessage 消化，不必等 socket 再有数据。
         * TLS（VeNCrypt）会话 gnutls 可能有内部明文凭缓冲我们看不见——但我们
         * 不设 GetCredential，协商不到 TLS 安全类型，tlsSession 恒为 NULL。 */
        struct pollfd pfd[2] = {
            { .fd = cl->sock, .events = POLLIN },
            { .fd = cmdfd, .events = POLLIN },
        };
        /* 队列还有积压 → 非阻塞轮询，继续排空（500ms 等待会漏掉 drain 后剩余） */
        int i = cl->buffered > 0 ? 1
                               : poll(pfd, 2, hb__rd_in_pending(rd) ? 0 : 500);
        if (i < 0) {
            if (errno == EINTR)
                continue;
            if (!hb__rd_closing(rd))
                hb__rd_error(rd, HB_RD_ERR_DISCONNECTED, HB_TR("连接中断"),
                             "poll failed");
            break;
        }
        if (cl->buffered == 0 && (pfd[0].revents & (POLLERR | POLLHUP | POLLNVAL)) &&
            !(pfd[0].revents & POLLIN)) {
            if (!hb__rd_closing(rd))
                hb__rd_error(rd, HB_RD_ERR_DISCONNECTED, HB_TR("连接中断"),
                             "socket closed");
            break;
        }
        /* 输入队列 */
        rd_in in[64];
        size_t n = hb__rd_in_drain(rd, in, 64);
        for (size_t k = 0; k < n; k++) {
            switch (in[k].t) {
            case RD_IN_POINTER:
                SendPointerEvent(cl, in[k].x, in[k].y, in[k].buttons);
                break;
            case RD_IN_KEY:
                SendKeyEvent(cl, in[k].keysym, in[k].down ? TRUE : FALSE);
                break;
            case RD_IN_CLIPBOARD: {
                if (!hb__rd_clip_send(rd)) { free(in[k].text); break; }
#ifdef HB_VNC_EXTENDED_CLIPBOARD
                size_t bytes = strlen(in[k].text);
                if (bytes < INT_MAX && SendClientCutTextUTF8(cl, in[k].text, (int)bytes)) {
                    free(in[k].text);
                    break;
                }
#endif
                int l1len = 0;
                char *l1 = utf8_to_latin1(in[k].text, &l1len);
                if (l1) {
                    SendClientCutText(cl, l1, l1len);
                    free(l1);
                }
                free(in[k].text);
                break;
            }
            case RD_IN_FILES: free(in[k].text); break; /* public API rejects VNC */
            case RD_IN_FILES_CANCEL: break;
            case RD_IN_FILE_RECEIVE: free(in[k].text); break;
            case RD_IN_FILE_RECEIVE_CANCEL:
            case RD_IN_RECEIVE_POLICY: break;
            case RD_IN_RAIL_EXEC: free(in[k].text); break; /* public API rejects VNC */
            case RD_IN_QUALITY:
                vnc_apply_quality(rd, cl);
                SetFormatAndEncodings(cl);
                break;
            case RD_IN_SIZE:
                if (cl->supportedMessages.client2server[rfbSetDesktopSize/8] & (1 << (rfbSetDesktopSize%8)))
                    SendExtDesktopSize(cl,(uint16_t)in[k].w,(uint16_t)in[k].h);
                break; /* Without the extension, retain the server framebuffer. */
            }
        }
        hb__rd_in_drain_fd(rd);
        bool sock_ready = cl->buffered > 0 || (pfd[0].revents & POLLIN);
        if (sock_ready && !HandleRFBServerMessage(cl)) {
            if (!hb__rd_closing(rd))
                hb__rd_error(rd, HB_RD_ERR_DISCONNECTED, HB_TR("连接中断"),
                             "HandleRFBServerMessage failed");
            break;
        }
    }

    pthread_mutex_lock(&be->mu);
    be->sock = -1;
    pthread_mutex_unlock(&be->mu);
    rfbClientCleanup(cl);
}

void hb__rd_vnc_destroy(hb_rd *rd)
{
    rd_vnc *be = beptr(rd);
    pthread_mutex_destroy(&be->mu);
    free(be->converted);
    free(be);
    rd->be = NULL;
}
