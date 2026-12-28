#ifndef HB_SESSION_STATE_H
#define HB_SESSION_STATE_H
#include <harbor/session.h>
#include <glib/gi18n.h>

typedef enum {
    HB_SESSION_CONNECTING, HB_SESSION_RECONNECTING, HB_SESSION_READY,
    HB_SESSION_IDLE, HB_SESSION_BUSY, HB_SESSION_SENSITIVE,
    HB_SESSION_ENDED, HB_SESSION_FAILED
} HbSessionState;

/* Surface prompts and transitions before ordinary pane activity. */
static inline HbSessionState hb_workspace_combine_state(HbSessionState a, HbSessionState b)
{
    static const unsigned priority[] = {
        [HB_SESSION_ENDED] = 0, [HB_SESSION_IDLE] = 1, [HB_SESSION_READY] = 2,
        [HB_SESSION_BUSY] = 3, [HB_SESSION_CONNECTING] = 4, [HB_SESSION_FAILED] = 5,
        [HB_SESSION_RECONNECTING] = 6, [HB_SESSION_SENSITIVE] = 7,
    };
    return priority[a] >= priority[b] ? a : b;
}

static inline HbSessionState hb_session_state(hb_session *session)
{
    if (!session) return HB_SESSION_ENDED;
    switch (hb_session_input_state(session).state) {
    case HB_INPUT_CONNECTING: return HB_SESSION_CONNECTING;
    case HB_INPUT_IDLE: return HB_SESSION_IDLE;
    case HB_INPUT_BUSY: return HB_SESSION_BUSY;
    case HB_INPUT_SENSITIVE: return HB_SESSION_SENSITIVE;
    case HB_INPUT_ENDED: return HB_SESSION_ENDED;
    default: return HB_SESSION_READY;
    }
}

static inline const char *hb_session_state_label(HbSessionState state)
{
    switch (state) {
    case HB_SESSION_CONNECTING: return _("连接中…");
    case HB_SESSION_RECONNECTING: return _("正在重连…");
    case HB_SESSION_READY: return _("终端已连接");
    case HB_SESSION_IDLE: return _("空闲 · 等待输入");
    case HB_SESSION_BUSY: return _("任务运行中");
    case HB_SESSION_SENSITIVE: return _("等待安全输入");
    case HB_SESSION_FAILED: return _("连接失败");
    default: return _("已结束");
    }
}
#endif
