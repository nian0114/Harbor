/*
 * rd.h — FR-07 VNC/RDP 远程桌面客户端（GTK 无关）
 *
 * 模型：每条连接一个 hb_rd 实例，内部一个 worker 线程独占驱动
 * libvncclient / FreeRDP（两者都不是线程安全的，UI 线程绝不能直接调它们）。
 * UI 侧通过 hb_rd_event_fd() 等待、hb_rd_next_event() 取事件；
 * 输入通过 hb_rd_pointer/hb_rd_key/hb_rd_clipboard 排队后由 worker 发送。
 *
 * 事件所有权：hb_rd_next_event 填充的 hb_rd_event，其 text/text2/px
 * 字段为 malloc 内存，由调用方在 hb_rd_event_clear() 中释放。
 * 队列中 FRAME 至多一条（合并损坏区域）；其余事件按序排队。
 *
 * 证书指纹格式（opts.cert_fp / CERT 事件 text）：
 *   "SHA256:" + 服务端证书 DER 编码的 SHA-256 摘要的 base64（标准字母表，无填充，
 *   同 OpenSSH 密钥指纹风格，例如 "SHA256:abCd...9Z"）。
 * Harbor 是证书信任的唯一来源：FreeRDP 的 known_hosts 按 host:port 记录，
 * 而我们总是经 SSH 隧道连 127.0.0.1:<随机端口>，会互相串；因此 rd 模块总是
 * 自己比对指纹，接受也仅限本次会话（绝不写 FreeRDP 的证书库）。
 */

#ifndef HARBOR_RD_H
#define HARBOR_RD_H

#include <stdbool.h>
#include <stdint.h>
#include "common.h"
#include "agent_pair.h"
#ifdef __APPLE__
#include <Security/SecIdentity.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum { HB_RD_VNC, HB_RD_RDP } hb_rd_proto;
typedef enum { HB_RD_Q_FAST, HB_RD_Q_BALANCED, HB_RD_Q_HIGH } hb_rd_quality; /* 流畅/均衡/高清 */
typedef enum { HB_RD_CLIP_BOTH, HB_RD_CLIP_SEND, HB_RD_CLIP_RECEIVE, HB_RD_CLIP_NONE } hb_rd_clipboard_policy;
typedef enum {
    HB_RD_STAGE_TRANSPORT = 1,
    HB_RD_STAGE_HANDSHAKE,
    HB_RD_STAGE_AUTHENTICATION,
} hb_rd_stage;

typedef enum {
    HB_RD_ERR_REFUSED = 1,   /* 连接被拒 */
    HB_RD_ERR_TIMEOUT,       /* 连接/握手超时 */
    HB_RD_ERR_AUTH,          /* 认证失败（密码错误 / NLA 凭据被拒） */
    HB_RD_ERR_CERT_REJECTED, /* 用户拒绝证书 */
    HB_RD_ERR_TLS,           /* TLS/加密协商失败 */
    HB_RD_ERR_PROTOCOL,      /* 协议错误 */
    HB_RD_ERR_DISCONNECTED,  /* 连接中断 */
    HB_RD_ERR_CANCELLED,     /* 用户取消（PROMPT 回复 NULL / 关闭） */
} hb_rd_err;

typedef enum {
    HB_RD_EV_STAGE,      /* code = hb_rd_stage; text = 阶段描述 */
    HB_RD_EV_CONNECTED,  /* w,h = 桌面尺寸；text = 桌面名；text2 = "NLA · TLS" / "VncAuth · ZRLE" */
    HB_RD_EV_RESIZE,     /* w,h = 新尺寸 */
    HB_RD_EV_FRAME,      /* 帧缓冲有更新；x,y,w,h = 自上次 FRAME 以来的损坏并集；队列中至多一条 */
    HB_RD_EV_CURSOR,     /* 光标形状变化；px = BGRA 图（w*h*4），x,y = hotspot */
    HB_RD_EV_CLIPBOARD,  /* text = 远端剪贴板内容（UTF-8） */
    HB_RD_EV_CERT,       /* code 0 未知 / 1 已变更；text = "SHA256:…" 指纹；text2 = subject/issuer/host 摘要；
                            worker 阻塞等待 hb_rd_cert_reply */
    HB_RD_EV_PROMPT,     /* code 0 = 只要密码（VNC）/ 1 = user+password+domain（RDP）；text = 提示；
                            worker 阻塞等待 hb_rd_prompt_reply */
    HB_RD_EV_ERROR,      /* code = hb_rd_err；text = 中文可读信息；text2 = 技术细节 */
    HB_RD_EV_EXIT,       /* worker 线程已退出（hb_rd_free 前的最后事件） */
    HB_RD_EV_COLOR_DEPTH, /* code = actual negotiated depth; x = requested depth */
    HB_RD_EV_FILE_CLIPBOARD, /* code=hb_rd_file_stage; id/progress; text=stable error key */
    HB_RD_EV_REMOTE_FILES, /* id=selection; code=hb_rd_remote_file_stage; text=metadata JSON or error */
    HB_RD_EV_FILE_RECEIVE, /* id=receive operation; code=hb_rd_receive_stage; progress; text2=completed local path */
    HB_RD_EV_RAIL,       /* code=hb_rd_rail_stage; id=window/active id; text=bounded metadata JSON or stable error */
    HB_RD_EV_HELPER_CATALOG, /* id=reception grant, text=HarborRemoteApps envelope */
} hb_rd_event_type;

typedef enum {
    HB_RD_FILE_OFFERED=1, HB_RD_FILE_PROGRESS, HB_RD_FILE_SENT,
    HB_RD_FILE_CANCELLED, HB_RD_FILE_FAILED
} hb_rd_file_stage;
typedef enum { HB_RD_REMOTE_FILES_CLEARED,HB_RD_REMOTE_FILES_AVAILABLE,HB_RD_REMOTE_FILES_FAILED } hb_rd_remote_file_stage;
typedef enum { HB_RD_RECEIVE_STARTED=1,HB_RD_RECEIVE_PROGRESS,HB_RD_RECEIVE_COMPLETE,
               HB_RD_RECEIVE_CANCELLED,HB_RD_RECEIVE_FAILED } hb_rd_receive_stage;
typedef enum { HB_RD_RAIL_READY=1,HB_RD_RAIL_APP_STARTED,HB_RD_RAIL_EXEC_FAILED,
               HB_RD_RAIL_WINDOW,HB_RD_RAIL_WINDOW_DELETED,HB_RD_RAIL_DESKTOP,
               HB_RD_RAIL_CLEARED,HB_RD_RAIL_UNAVAILABLE,HB_RD_RAIL_NEGOTIATED,
               HB_RD_RAIL_LOCAL_MOVE,HB_RD_RAIL_WINDOW_ICON,
               HB_RD_RAIL_WINDOW_FRAME } hb_rd_rail_stage;
typedef enum { HB_RD_RAIL_ACTIVATE,HB_RD_RAIL_MOVE,HB_RD_RAIL_CLOSE,
               HB_RD_RAIL_MINIMIZE,HB_RD_RAIL_MAXIMIZE,HB_RD_RAIL_RESTORE } hb_rd_rail_action;

typedef struct {
    hb_rd_event_type type;
    int code;
    int x, y, w, h;
    int hx, hy;        /* CURSOR hotspot; WINDOW_FRAME damage [x,hx) × [y,hy), zero = full */
    uint8_t *px;       /* CURSOR / RAIL WINDOW_ICON / WINDOW_FRAME: owned top-first BGRA, w*h*4 */
    char *text, *text2; /* malloc'd，可 NULL */
    uint64_t id,done,total; /* FILE_CLIPBOARD: local operation identity and bytes provided */
} hb_rd_event;

typedef struct {
    hb_rd_proto proto;
    const char *host;
    int port;
    const char *user, *password, *domain; /* password NULL → 需要时 PROMPT 事件 */
    hb_rd_quality quality;
    bool view_only;                        /* 丢弃所有输入 */
    int width, height;                     /* RDP 初始桌面尺寸；VNC 忽略 */
    const char *cert_fp;                   /* RDP："SHA256:…" 受信指纹；NULL = 未知 → CERT */
    const char *tls_hostname;              /* RDP：证书 UI 中显示的真实主机名（隧道下是 127.0.0.1） */
    const char *freerdp_config_dir;        /* RDP：FreeRDP_ConfigPath（私有 0700 目录）；NULL = 默认 */
    int connect_timeout_s;                 /* 0 → 15 */
    int color_depth;                       /* 0 legacy quality; explicit 8/16/24/32 */
    int desktop_scale_factor, device_scale_factor; /* RDP: 100..500 / 100,140,180; 0 = 100 */
    bool audio;                            /* RDP PCM playback; VNC unsupported */
    hb_rd_clipboard_policy clipboard;
    bool noninteractive;                  /* no CERT/PROMPT waits; pinned RDP cert and saved credentials only */
    /* Explicit RDP RemoteApp request, fixed for this connection. NULL keeps a
     * normal desktop. Separate program/arguments/directory are protocol fields,
     * never a local shell command. Initial read-only/VNC requests reject them. */
    const char *remote_app,*remote_app_arguments,*remote_app_directory;
    bool remote_app_local_move; /* opt-in: consumer handles LOCAL_MOVE and calls move_finish */
    bool remote_app_avc420; /* experimental, requires an available desktop AVC decoder */
} hb_rd_opts;

typedef struct hb_rd hb_rd;

/* 深拷贝选项（口令进 sodium 锁定内存，认证完成后立即擦除），启动 worker 线程。
 * 失败返回 NULL（此时没有事件可读）。 */
hb_rd *hb_rd_new(const hb_rd_opts *o);
int hb_rd_event_fd(hb_rd *rd);
bool hb_rd_next_event(hb_rd *rd, hb_rd_event *ev);
void hb_rd_event_clear(hb_rd_event *ev);

/* 答复 CERT：accept=true 仅本次会话接受；false → ERROR CERT_REJECTED + 断开。 */
void hb_rd_cert_reply(hb_rd *rd, bool accept);
/* 答复 PROMPT：password NULL = 取消 → ERROR CANCELLED（RDP 会复制 user/domain；VNC 只用 password）。 */
void hb_rd_prompt_reply(hb_rd *rd, const char *user, const char *password, const char *domain);

/* 帧缓冲：32 位 BGRX（内存字节序 B,G,R,X，即 LE uint32 0xXXRRGGBB），stride 字节。
 * 仅在拷贝期间持有锁：返回后尽快 unlock；锁内 worker 的像素拷贝会阻塞（几十 µs 级）。 */
bool hb_rd_fb_lock(hb_rd *rd, const uint8_t **px, int *w, int *h, int *stride);
void hb_rd_fb_unlock(hb_rd *rd);

/* 输入：线程安全，排队给 rd worker 发送；view_only 时被丢弃。
 * buttons: bit0 左 bit1 中 bit2 右 bit3/4 滚轮上下 bit5/6 滚轮左右 */
void hb_rd_pointer(hb_rd *rd, int x, int y, unsigned buttons);
/* VNC 发 keysym；RDP 用 freerdp 键盘表把 x11_keycode 映射为 scancode（含扩展键）。 */
void hb_rd_key(hb_rd *rd, uint32_t keysym, uint32_t x11_keycode, bool down);
/* Additional explicit launch on an existing RemoteApp connection. One request
 * at a time, only after the initial receipt. Nonzero is a local request ID,
 * echoed in APP_STARTED/EXEC_FAILED (initial launch uses 0), not execution.
 * Timeout keeps the slot occupied until a matching late receipt or reconnect;
 * no retries or automatic replay. Strings are copied, never shell commands. */
bool hb_rd_rail_can_launch(hb_rd *rd);
uint64_t hb_rd_rail_launch(hb_rd *rd,const char *program,const char *arguments,const char *directory);
/* Explicit RemoteApp window control, queued only. WINDOW events carry the
 * current generation in done; stale/deleted instances are ignored by worker.
 * MOVE uses signed 16-bit desktop bounds; ACTIVATE uses active. Read-only gates
 * apply at enqueue and dispatch. System commands are limited to CLOSE,
 * MINIMIZE, MAXIMIZE and RESTORE; acceptance is not a peer state receipt. */
bool hb_rd_rail_window(hb_rd *rd,uint32_t window,uint64_t generation,hb_rd_rail_action action,
                      int x,int y,int width,int height,bool active);
/* Completes one server LOCAL_MOVE interaction (event.total). Worker rechecks
 * window generation, interaction and limits, then sends geometry and, for a
 * pointer operation, its terminating left-button release. Never replays. */
bool hb_rd_rail_move_finish(hb_rd *rd,uint32_t window,uint64_t generation,uint64_t interaction,
                           int x,int y,int width,int height,int pointer_x,int pointer_y);
void hb_rd_clipboard(hb_rd *rd, const char *utf8);
/* RDP only: queue 1..64 explicit absolute file/directory paths for a streamed
 * file clipboard offer; 0 means rejected/not queued. No remote file is created
 * until the remote clipboard consumer requests it. FILE_SENT confirms bytes
 * served, not remote filesystem persistence. Initial validation failure leaves
 * the prior offer; source changes during transfer revoke the changed offer.
 * Directories retain empty entries and relative hierarchy. At most 64 total
 * entries, 16 path components and 259 UTF-16 units; no links or special files.
 * Owner keeps rd alive; paths are copied. cancel revokes retained offer handles. */
uint64_t hb_rd_clipboard_files(hb_rd *rd,const char *const *paths,size_t count);
void hb_rd_clipboard_files_cancel(hb_rd *rd,uint64_t id);
/* RDP only: explicitly receive one file or directory tree from an AVAILABLE
 * remote selection, using its advertised wire index. Directory sizes/progress
 * count all descendant file bytes; its root appears only after full completion.
 * The destination is absolute, must not exist, and is published only after all
 * expected bytes arrive. One receive runs at a time; queueing is not success.
 * No content is fetched merely because a remote selection was announced. */
uint64_t hb_rd_receive_file(hb_rd *rd,uint64_t selection,uint32_t index,const char *destination);
void hb_rd_receive_file_cancel(hb_rd *rd,uint64_t operation);
/* Change the initial opts.view_only gate without reconnecting. The caller
 * releases held keys/buttons before enabling it. Previously queued releases
 * are retained; newly submitted keyboard/pointer/clipboard input is dropped.
 * Clipboard receive policy is unchanged, and disabling restores send policy. */
void hb_rd_set_view_only(hb_rd *rd, bool view_only);
/* RDP Display Control / VNC ExtendedDesktopSize；服务器未支持时保持实际帧缓冲。
 * 尺寸须为200–5120 × 200–2880；仅发送请求，RESIZE事件才代表服务端已调整。 */
void hb_rd_request_size(hb_rd *rd, int w, int h);
/* RDP physical pixel dimensions plus desktop/device scale percentages.
 * Invalid factors are rejected; VNC accepts only 100/100 and emits no DPI hint. */
void hb_rd_request_scaled_size(hb_rd *rd,int w,int h,int desktop_scale,int device_scale);
/* VNC 即时重新协商编码/画质；RDP 存下、下次连接生效。 */
void hb_rd_set_quality(hb_rd *rd, hb_rd_quality q);
/* Direction revocation also gates queued data and late server requests. */
void hb_rd_set_clipboard_policy(hb_rd *rd, hb_rd_clipboard_policy policy);
/* Returns the one-shot reception ID, or zero when disabled. */
uint64_t hb_rd_allow_helper_catalog(hb_rd *rd, bool allow);
bool hb_rd_agent_offer(hb_rd *rd, const hb_agent_pair *endpoint);
bool hb_rd_agent_status(hb_rd *rd, hb_agent_pair *snapshot);
bool hb_rd_agent_approve(hb_rd *rd, const hb_agent_pair *snapshot);
void hb_rd_agent_revoke(hb_rd *rd);
#ifdef __APPLE__
SecIdentityRef hb_agent_create_identity(uint8_t fingerprint[32]) CF_RETURNS_RETAINED;
#endif
void hb_rd_set_audio(hb_rd *rd, bool enabled);
/* PCM bytes successfully queued to the native output (not a claim of audibility). */
uint64_t hb_rd_audio_bytes(hb_rd *rd);
/* Latest FreeRDP transport byte count for this session, including all channels. */
uint64_t hb_rd_rdp_received(hb_rd *rd);
/* Successful macOS VideoToolbox AVC pictures, not presented FPS. Hardware is
 * the actual decoder property of the last successful picture; unknown before
 * the frame count becomes nonzero. Neither getter implies server negotiation. */
uint64_t hb_rd_h264_frames(hb_rd *rd);
bool hb_rd_h264_hardware(hb_rd *rd);

/* 异步关闭：置位后 worker 尽快退出并发 EXIT；hb_rd_free 有界等待线程汇合。 */
void hb_rd_close(hb_rd *rd);
void hb_rd_free(hb_rd *rd);

#ifdef __cplusplus
}
#endif

#endif
