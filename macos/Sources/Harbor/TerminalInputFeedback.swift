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
    view.subviews.filter { $0.identifier?.rawValue == "terminal-input-feedback" }
        .forEach { $0.removeFromSuperview() }
    let toast = SftpToast(text: message, ttl: 6)
    toast.identifier = NSUserInterfaceItemIdentifier("terminal-input-feedback")
    toast.setAccessibilityIdentifier("terminal-input-feedback")
    toast.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(toast)
    NSLayoutConstraint.activate([
        toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        toast.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
    ])
}
