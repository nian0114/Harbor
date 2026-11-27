import AppKit
import HarborKit

/// .theme-card keeps its halo outside the border, so selection never changes
/// the card's content size or the two-column layout.
final class AppearanceThemeButton: NSButton {
    let theme: TermTheme
    private let halo = CAShapeLayer()
    static let height: CGFloat = 96
    var previewRect: NSRect {
        NSRect(x: 9.5, y: 9.5, width: max(0, bounds.width-19), height: 52)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 136, height: Self.height) }
    override var state: NSControl.StateValue {
        didSet { updateHalo(); needsDisplay = true }
    }
    init(theme: TermTheme) {
        self.theme = theme
        super.init(frame: .zero)
        title = theme.name
        isBordered = false
        setButtonType(.onOff)
        setAccessibilityLabel(theme.name)
        setAccessibilityIdentifier("appearance-theme-" + theme.id)
        toolTip = theme.name
        wantsLayer = true
        layer?.masksToBounds = false
        if #available(macOS 14, *) { clipsToBounds = false }
        halo.fillColor = nil
        halo.lineWidth = 3
        halo.strokeColor = Theme.RGBA(0x2f7cf6, 0.14).color.cgColor
        layer?.addSublayer(halo)
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        updateHalo()
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        halo.frame = bounds
        halo.path = CGPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5),
            cornerWidth: 12.5, cornerHeight: 12.5, transform: nil)
    }
    private func updateHalo() { halo.isHidden = state != .on }
    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                   xRadius: 10.25, yRadius: 10.25)
        Theme.card.color.setFill(); outline.fill()
        outline.lineWidth = 1.5
        (selected ? Theme.blue : Theme.line).color.setStroke(); outline.stroke()
        let sample = previewRect
        theme.bg.color.setFill()
        NSBezierPath(roundedRect: sample, xRadius: 8, yRadius: 8).fill()
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        for (index, text, color) in [(0, "nian@host:~$ ai-task", theme.cursor),
                                      (1, "✔ Task completed (6.1s)", theme.dim)] {
            (text as NSString).draw(in: NSRect(x: sample.minX+11,
                y: sample.minY+10+CGFloat(index)*16, width: max(0, sample.width-22), height: 13),
                withAttributes: [.font: font, .foregroundColor: color.color, .paragraphStyle: paragraph])
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: (selected ? Theme.blue : Theme.text).color]
        let nameOrigin = NSPoint(x: sample.minX+3, y: sample.maxY+8)
        let nameWidth = (theme.name as NSString).size(withAttributes: attributes).width
        (theme.name as NSString).draw(at: nameOrigin, withAttributes: attributes)
        if selected {
            hbIcon("check", size: 12, tint: Theme.blue.color).draw(in:
                NSRect(x: nameOrigin.x+nameWidth+6, y: nameOrigin.y+1.5, width: 12, height: 12))
        }
    }
}
