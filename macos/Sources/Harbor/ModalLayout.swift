import AppKit
import HarborKit

/// Effective desktop .modal geometry; native windows keep their own shadow.
enum ModalLayout {
    static let width: CGFloat = 520
    static let headerTop: CGFloat = 18
    static let horizontal: CGFloat = 22
    static let headerBottom: CGFloat = 6
    static let closeSize = NSSize(width: 29, height: 27)
    static let headerHeight: CGFloat = 51 // 18 + 27 + 6
    static let footerHeight: CGFloat = 52 // 32 + 20
    static let bodySpacing: CGFloat = 13
    static let bodyInsets = NSEdgeInsets(top: 12, left: 22, bottom: 20, right: 22)

    static func size(preferred: NSSize, available: NSSize) -> NSSize {
        NSSize(width: min(preferred.width, floor(available.width * 0.92)),
               height: min(preferred.height, floor(available.height * 0.86)))
    }
}

/// Parent resizing must constrain custom sheets too. Use a width-dependent
/// natural height so wrapping is measured before applying the 86% ceiling.
class ModalWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private weak var sizingParent: NSWindow?
    private var preferredWidth: CGFloat = ModalLayout.width
    private var contentHeight: ((CGFloat) -> CGFloat)?

    func fitToParent(_ parent: NSWindow?, preferredWidth: CGFloat = ModalLayout.width,
                     contentHeight: @escaping (CGFloat) -> CGFloat) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: sizingParent)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: sizingParent)
        sizingParent = parent; self.preferredWidth = preferredWidth; self.contentHeight = contentHeight
        if let parent {
            for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(refit), name: name, object: parent)
            }
        }
        refit()
    }
    @objc private func refit() {
        guard let contentHeight else { return }
        let screenSize = (sizingParent?.screen ?? screen ?? NSScreen.main)?.visibleFrame.size
            ?? NSSize(width: 1400, height: 900)
        let parentSize = sizingParent?.contentView?.bounds.size ?? screenSize
        let available = NSSize(width: min(parentSize.width, screenSize.width),
                               height: min(parentSize.height, screenSize.height))
        let width = min(preferredWidth, floor(available.width * 0.92))
        let size = ModalLayout.size(preferred: NSSize(width: preferredWidth, height: contentHeight(width)), available: available)
        if contentView?.frame.size != size { setContentSize(size) }
    }
}

final class ModalCloseButton: NSButton {
    private var hovered = false
    init(target: AnyObject?, action: Selector?) {
        super.init(frame: NSRect(origin: .zero, size: ModalLayout.closeSize))
        self.target = target; self.action = action
        title = ""; isBordered = false; imagePosition = .imageOnly
        image = hbIcon("x", size: 13, tint: Theme.dyn("text3"))
        keyEquivalent = "\u{1b}"; keyEquivalentModifierMask = []
        setAccessibilityIdentifier("modal-close"); setAccessibilityLabel(L("关闭"))
        wantsLayer = true; layer?.cornerRadius = 6
        restyle()
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { ModalLayout.closeSize }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.hbBgResolver = { [weak self] in self?.hovered == true ? Theme.btn.color.cgColor : nil }
        CATransaction.commit()
    }
}
