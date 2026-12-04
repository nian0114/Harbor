import AppKit

/// The hint's fixed CSS line-height is independent of its fallback font.
/// Measure fractional line boxes instead of NSTextField's integer cell height.
final class HintBoxLabel: VWrappingLabel {
    private var styling = false
    // Blink lays out 12px * 1.6 on its 1/64px layout grid.
    static let lineBox: CGFloat = floor(12 * 1.6 * 64) / 64

    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        // NSTextField's cell may drop the final line when Auto Layout rounds
        // its allocated height down by a fraction. Draw the full measured text
        // block; its glyphs fit within the fixed leading, without cell insets.
        let text = NSMutableAttributedString(attributedString: attributedStringValue)
        if text.length > 0, let foreground = textColor {
            text.addAttribute(.foregroundColor, value: foreground, range: NSRange(location: 0, length: text.length))
        }
        let height = intrinsicContentSize.height
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        if usesGrayscaleText { context?.setShouldSmoothFonts(false) }
        text.draw(with: NSRect(x: 0, y: bounds.height-height, width: bounds.width, height: height),
                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        context?.restoreGState()
    }

    override var stringValue: String {
        get { super.stringValue }
        set {
            guard !styling else { super.stringValue = newValue; return }
            styling = true
            let foreground = textColor
            let base = NSFont.systemFont(ofSize: 12)
            super.attributedStringValue = vSystemText(newValue, font: base,
                fallbackFont: NSFont(name: "PingFangSC-Regular", size: 12) ?? base,
                lineHeight: Self.lineBox)
            textColor = foreground
            styling = false
            invalidateIntrinsicContentSize(); needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        let natural = super.intrinsicContentSize
        guard !stringValue.isEmpty else { return NSSize(width: natural.width, height: 0) }
        let width = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : CGFloat.greatestFiniteMagnitude
        let size = attributedStringValue.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: natural.width, height: size.height)
    }
}
