import AppKit
import HarborKit

/// The empty caption is an inline parent font plus a smaller subtitle, not
/// two native cell heights. Measure at the real width before sizing the panel.
final class NotificationEmptyContent: NSView {
    let titleLabel = NotificationTextLabel(L("暂无通知"), role: .emptyTitle)
    let subtitleLabel = NotificationTextLabel(L("会话完成提醒会出现在这里（FR-13）"), role: .emptySubtitle)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("notif-empty")
        titleLabel.setAccessibilityIdentifier("notif-empty-title")
        subtitleLabel.setAccessibilityIdentifier("notif-empty-subtitle")
        for label in [titleLabel, subtitleLabel] { label.alignment = .center; addSubview(label) }
    }
    required init?(coder: NSCoder) { nil }
    func height(for width: CGFloat) -> CGFloat {
        let available = max(1, width-52)
        return 52 + titleLabel.textLayout(width: available).height + subtitleLabel.textLayout(width: available).height
    }
    override func layout() {
        super.layout()
        let available = max(1, bounds.width-52)
        let titleHeight = titleLabel.textLayout(width: available).height
        let titleWidth = min(available, titleLabel.naturalTextWidth)
        titleLabel.preferredMaxLayoutWidth = titleWidth
        titleLabel.frame = NSRect(x: (bounds.width-titleWidth)/2, y: 26, width: titleWidth, height: titleHeight)
        subtitleLabel.preferredMaxLayoutWidth = available
        subtitleLabel.frame = NSRect(x: 26, y: 26+titleHeight, width: available, height: subtitleLabel.textLayout(width: available).height)
    }
}
