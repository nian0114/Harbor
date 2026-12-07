import AppKit
import CoreText
import HarborKit

/// Shared .kbd hint: 11pt text, 1pt border with a 2pt bottom edge.
/// Only actionable hints participate in focus and hover feedback.
final class KeycapHint: FocusVisibleButton {
    private let bottomEdge = CALayer()
    private let onClick: (() -> Void)?
    private let background: String
    private var hovered = false
    init(_ text: String, background: String = "kbdBg", onClick: (() -> Void)? = nil) {
        self.onClick = onClick
        self.background = background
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
        let line = CTLineCreateWithAttributedString(attributedTitle)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return NSSize(width: ceil(width * 64) / 64 + 14,
                      height: ascent.rounded() + descent.rounded() + 5)
    }
    override func layout() {
        super.layout()
        bottomEdge.frame = NSRect(x: 4, y: 1, width: max(0, bounds.width - 8), height: 1)
    }
    override func draw(_ dirtyRect: NSRect) {
        // The cell's native bezel must not paint over the registered surface.
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let text = NSMutableAttributedString(attributedString: attributedTitle)
        text.addAttribute(.foregroundColor, value: Theme.color(hovered && onClick != nil ? "blue" : "text3"),
                          range: NSRange(location: 0, length: text.length))
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.saveGState()
        context.setShouldSmoothFonts(false); context.textMatrix = .identity
        context.textPosition = NSPoint(x: (bounds.width-width)/2,
            y: (bounds.height-ascent-descent)/2+descent)
        CTLineDraw(line, context)
        context.restoreGState()
    }
    @objc private func activate() { onClick?() }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    private func restyle() {
        let border = hovered && onClick != nil ? "blue" : "line"
        layer?.hbBg = background
        layer?.hbBorder = border
        bottomEdge.hbBg = border
        let base = NSFont.systemFont(ofSize: 11)
        let text = NSMutableAttributedString(attributedString: vSystemText(title, font: base,
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 11) ?? base))
        text.addAttribute(.foregroundColor, value: Theme.dyn(hovered && onClick != nil ? "blue" : "text3"),
                          range: NSRange(location: 0, length: text.length))
        attributedTitle = text
    }
}
