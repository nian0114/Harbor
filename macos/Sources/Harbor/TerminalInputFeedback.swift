import AppKit
import HarborKit

extension TerminalInputContext.State {
    var label: String {
        switch self {
        case .ended: return L("已结束")
        case .connecting: return L("连接中")
        case .idle: return L("空闲")
        case .busy: return L("忙碌")
        case .sensitive: return L("敏感输入")
        case .unknown: return L("状态未知")
        }
    }
}

/// Feedback must not steal keyboard focus or open another modal over a terminal.
func terminalInputFeedback(_ message: String, in view: NSView) {
    OperationFeedback.dismiss(from: view)
    let toast = SftpToast(text: message)
    toast.setAccessibilityIdentifier("terminal-input-feedback")
    OperationFeedback.show(toast, from: view)
}
