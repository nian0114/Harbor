import AppKit
import HarborKit

/// A presentation of the real service state, also usable by isolated view tests.
/// It never changes authentication, sync settings or service state.
struct SidebarAccountPresentation {
    let title, subtitle, token: String
    let letter: String?
    init(state: SyncService.State,email: String?,status: String) {
        if state == .signedOut {
            title = L("账号与同步"); subtitle = L("未登录 · 点击登录")
            token = "text3"; letter = nil
        } else {
            title = email.flatMap { $0.isEmpty ? nil : $0 } ?? L("账号")
            subtitle = String(format: L("● E2EE · %@"),status)
            letter = email?.first.map { String($0).uppercased() }
            switch state {
            case .idle: token = "greenPillFg"
            case .syncing: token = "blue"
            case .offline: token = "amber"
            case .error: token = "pillErrFg"
            case .signedOut: token = "text3"
            }
        }
    }
}

final class SidebarAccountChip: FocusVisibleButton {
    let nameLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    let avatar = SidebarAvatar()
    private(set) var hovered = false
    var compact = false {
        didSet {
            nameLabel.isHidden = compact; statusLabel.isHidden = compact
            invalidateIntrinsicContentSize(); needsLayout = true
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        title = ""; isBordered = false; wantsLayer = true
        layer?.cornerRadius = 8
        setAccessibilityIdentifier("sidebar-account"); setAccessibilityLabel(L("账号与同步"))
        nameLabel.font = .systemFont(ofSize: 12.5,weight: .semibold); nameLabel.hbText = "text"
        statusLabel.font = .systemFont(ofSize: 11)
        nameLabel.setAccessibilityIdentifier("sidebar-account-name")
        statusLabel.setAccessibilityIdentifier("sidebar-account-status")
        avatar.setAccessibilityIdentifier("sidebar-account-avatar")
        for view in [avatar,nameLabel,statusLabel] {
            view.setAccessibilityElement(false); addSubview(view)
        }
        for label in [nameLabel,statusLabel] { label.lineBreakMode = .byTruncatingTail }
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner: self,userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    private var titleHeight: CGFloat { ceil(nameLabel.intrinsicContentSize.height) }
    private var subtitleHeight: CGFloat { ceil(statusLabel.intrinsicContentSize.height) }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,height: max(26,compact ? 0 : titleHeight+subtitleHeight)+18)
    }
    func apply(_ value: SidebarAccountPresentation) {
        nameLabel.stringValue = value.title; statusLabel.stringValue = value.subtitle
        statusLabel.hbText = value.token; avatar.letter = value.letter
        toolTip = value.title+" · "+value.subtitle; setAccessibilityHelp(toolTip)
        invalidateIntrinsicContentSize(); needsLayout = true
    }
    override func layout() {
        super.layout()
        let avatarX = compact ? bounds.midX-13 : 12
        avatar.frame = NSRect(x: avatarX,y: bounds.midY-13,width: 26,height: 26)
        let textX: CGFloat = 47 // padding12 + avatar26 + gap9
        let width = max(0,bounds.width-textX-12)
        let height = titleHeight+subtitleHeight
        let top = (bounds.height-height)/2
        let name = NSRect(x: textX,y: top,width: width,height: titleHeight)
        let sub = NSRect(x: textX,y: top+titleHeight,width: width,height: subtitleHeight)
        // Native button cells use flipped coordinates; alignment rectangles
        // retain full text bearings while constraining long emails/statuses.
        nameLabel.frame = nameLabel.frame(forAlignmentRect: name)
        statusLabel.frame = statusLabel.frame(forAlignmentRect: sub)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.hbBgResolver = { [weak self] in self?.hovered == true ? Theme.hover.color.cgColor : nil }
        CATransaction.commit()
    }
}

final class SidebarAvatar: NSView {
    var letter: String? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        let path = NSBezierPath(ovalIn: bounds)
        if let letter {
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            NSGradient(colors: [Theme.grad1.color,Theme.grad2.color])?.draw(
                from: NSPoint(x: bounds.minX,y: bounds.minY),
                to: NSPoint(x: bounds.maxX,y: bounds.maxY),options: [])
            NSGraphicsContext.restoreGraphicsState()
            let style = NSMutableParagraphStyle(); style.alignment = .center
            (letter as NSString).draw(in: NSRect(x: 0,y: bounds.midY-7.5,width: bounds.width,height: 15),
                withAttributes: [.font:NSFont.systemFont(ofSize: 12,weight: .bold),.foregroundColor:NSColor.white,.paragraphStyle:style])
        } else {
            Theme.chip.color.setFill(); path.fill()
            hbIcon("user",size: 14,tint: Theme.text2.color).draw(in: NSRect(x: 6,y: 6,width: 14,height: 14))
        }
    }
}
