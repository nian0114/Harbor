import AppKit
import HarborKit

final class SSHRecoveryBanner: TabNoticeBar {
    let message = NSTextField(labelWithString: "")
    let send = NSButton(title: L("发送缓冲输入"), target: nil, action: nil)
    let discard = NSButton(title: L("丢弃"), target: nil, action: nil)
    private var dismissal: Timer?
    var onClose: (() -> Void)?
    private let recoveryHelp = NSButton(title: L("会话恢复说明"), target: nil, action: nil)
    var persistent = false
    var onSend: (() -> Void)?, onDiscard: (() -> Void)?, onRecoveryHelp: (() -> Void)?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let close = HBtn("", style:.ghost, sm:true, icon:"x")
        close.toolTip = L("关闭")
        close.setAccessibilityLabel(L("关闭"))
        close.target = self
        close.action = #selector(closeBanner)
        for (button, action) in [(send,#selector(sendInput)),(discard,#selector(discardInput)),(recoveryHelp,#selector(showRecoveryHelp))] {
            button.bezelStyle = .rounded; button.controlSize = .small
            button.target = self; button.action = action
        }
        installRow(message:message, trailing:[send,discard,recoveryHelp,close])
        setAccessibilityIdentifier("ssh-recovery-banner")
    }
    required init?(coder: NSCoder) { nil }
    func update(connected: Bool, buffer: OfflineInputBuffer) {
        dismissal?.invalidate()
        let success = connected && !buffer.full
        layer?.hbBg = success ? "greenPillBg" : "pillWaitBg"
        message.hbText = success ? "greenPillFg" : "pillWaitFg"
        let empty = buffer.entries.isEmpty
        send.isHidden = empty
        discard.isHidden = empty
        if success && empty {
            dismissal = Timer.scheduledTimer(withTimeInterval:3, repeats:false) { [weak self] _ in
                self?.closeBanner()
            }
        }
        message.stringValue = (connected ? (persistent ? L("已恢复原远端会话。") : L("标准 SSH 已重连到新 Shell。")) : L("连接已断开，输入仅保存在本机。"))
            + (empty ? "" : " " + String(format: L("已缓冲 %d 项输入"), buffer.entries.count))
            + (buffer.full ? " · " + L("缓冲已满，后续输入未保存") : "")
        message.toolTip = message.stringValue
        send.isEnabled = connected && !buffer.entries.isEmpty
        discard.isEnabled = !buffer.entries.isEmpty
    }
    deinit { dismissal?.invalidate() }
    @objc private func closeBanner() {
        dismissal?.invalidate()
        onClose?()
    }
    @objc private func sendInput() { onSend?() }
    @objc private func discardInput() { onDiscard?() }
    @objc private func showRecoveryHelp() { onRecoveryHelp?() }
}
