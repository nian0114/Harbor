import Foundation

/// Only explicit transport/readiness failures select the desktop fallback.
/// Launch denials and unknown execute results must retain their own workflow.
public enum RemoteAppFallbackReason: String, CaseIterable {
    case channelUnavailable = "channel_unavailable"
    case desktopNotReady = "desktop_not_ready"
    case callbacksUnavailable = "window_callbacks_unavailable"
    case desktopNotMonitored = "desktop_not_monitored"

    public var message: String {
        switch self {
        case .channelUnavailable: return L("远端没有提供 RAIL 通道，已改用整桌连接。")
        case .desktopNotReady: return L("远端未完成 RAIL 桌面就绪，尚未请求启动应用；已改用整桌连接。")
        case .callbacksUnavailable: return L("RAIL 窗口回调不可用，已改用整桌连接。")
        case .desktopNotMonitored: return L("远端不再提供 RAIL 窗口监控，已改用整桌连接。")
        }
    }
}
