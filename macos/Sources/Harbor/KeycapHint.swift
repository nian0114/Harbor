import AppKit
import HarborKit

/// Shared .kbd hint: 11pt text, 1pt border with a 2pt bottom edge.
/// Only actionable hints participate in focus and hover feedback.
final class KeycapHint: NSButton {
    private let bottomEdge = CALayer()
    private let onClick: (() -> Void)?
    private var hovered = false
    init(_ text: String, onClick: (() -> Void)? = nil) {
        self.onClick = onClick
        super.init(frame: .zero)
        title = text
        bezelStyle = .shadowlessSquare
        isBordered = false
        (cell as? NSButtonCell)?.highlightsBy = []
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        layer?.addSublayer(bottomEdge)
        font = .systemFont(ofSize: 11)
        target = self; action = #selector(activate)
        if onClick == nil { setAccessibilityRole(.staticText) }
        else {
            addTrackingArea(NSTrackingArea(rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: nil))
        }
        restyle()
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { onClick != nil }
    override var intrinsicContentSize: NSSize {
        let text = attributedTitle.size()
        return NSSize(width: ceil(text.width) + 14, height: ceil(text.height) + 5)
    }
    override func layout() {
        super.layout()
        bottomEdge.frame = NSRect(x: 4, y: 1, width: max(0, bounds.width - 8), height: 1)
    }
    @objc private func activate() { onClick?() }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    private func restyle() {
        let border = hovered && onClick != nil ? "blue" : "line"
        layer?.hbBg = "kbdBg"
        layer?.hbBorder = border
        bottomEdge.hbBg = border
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: Theme.dyn(hovered && onClick != nil ? "blue" : "text3")])
    }
}
