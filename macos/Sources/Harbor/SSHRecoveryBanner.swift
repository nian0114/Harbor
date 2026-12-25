import AppKit
import HarborKit

final class SSHRecoveryBanner: TabNoticeBar {
    private let message = NSTextField(labelWithString: "")
    private let send = NSButton(title: L("发送缓冲输入"), target: nil, action: nil)
    private let discard = NSButton(title: L("丢弃"), target: nil, action: nil)
    private let recoveryHelp = NSButton(title: L("会话恢复说明"), target: nil, action: nil)
    var persistent = false
    var onSend: (() -> Void)?, onDiscard: (() -> Void)?, onRecoveryHelp: (() -> Void)?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        message.hbText = "text"
        for (button, action) in [(send,#selector(sendInput)),(discard,#selector(discardInput)),(recoveryHelp,#selector(showRecoveryHelp))] {
            button.bezelStyle = .rounded; button.controlSize = .small
            button.target = self; button.action = action
        }
        installRow(message:message, trailing:[send,discard,recoveryHelp])
        setAccessibilityIdentifier("ssh-recovery-banner")
    }
    required init?(coder: NSCoder) { nil }
    func update(connected: Bool, buffer: OfflineInputBuffer) {
        layer?.hbBg = connected && !buffer.full ? "greenPillBg" : "pillWaitBg"
        message.stringValue = (connected ? (persistent ? L("已恢复原远端会话。") : L("标准 SSH 已重连到新 Shell。")) : L("连接已断开，输入仅保存在本机。"))
            + " " + String(format: L("已缓冲 %d 项输入"), buffer.entries.count)
            + (buffer.full ? " · " + L("缓冲已满，后续输入未保存") : "")
        message.toolTip = message.stringValue
        send.isEnabled = connected && !buffer.entries.isEmpty
        discard.isEnabled = !buffer.entries.isEmpty
    }
    @objc private func sendInput() { onSend?() }
    @objc private func discardInput() { onDiscard?() }
    @objc private func showRecoveryHelp() { onRecoveryHelp?() }
}
