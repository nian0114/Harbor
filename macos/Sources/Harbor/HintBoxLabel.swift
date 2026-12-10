import AppKit
import CoreText

/// The hint's fixed CSS line-height is independent of its fallback font.
/// Measure fractional line boxes instead of NSTextField's integer cell height.
final class HintBoxLabel: VWrappingLabel {
    private var styling = false
    // Blink lays out 12px * 1.55 on its 1/64px layout grid.
    static let lineBox: CGFloat = floor(12 * 1.55 * 64) / 64

    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }

    private func lines(width: CGFloat) -> [CTLine] {
        let text = NSMutableAttributedString(attributedString: attributedStringValue)
        text.addAttribute(NSAttributedString.Key(rawValue: kCTForegroundColorFromContextAttributeName as String),
                          value: true, range: NSRange(location: 0, length: text.length))
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        var offset = 0, result: [CTLine] = []
        while offset < text.length {
            let count = min(text.length-offset, max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(max(1,width)))))
            result.append(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count)))
            offset += count
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        // The native field editor owns glyphs and selection during a drag.
        // Painting our calibrated baseline underneath it produces doubled text.
        guard currentEditor() == nil else { return }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        if isFlipped { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
        context.textMatrix = .identity
        if usesGrayscaleText { context.setShouldSmoothFonts(false) }
        context.setFillColor((textColor ?? NSColor.labelColor).cgColor)
        let base = NSFont.systemFont(ofSize: 12)
        for (index,line) in lines(width: bounds.width).enumerated() {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            ascent = max(ascent.rounded(), base.ascender.rounded())
            descent = max(descent.rounded(), (-base.descender).rounded())
            // Center each actual font strut inside the fixed CSS line box.
            // NSString's paragraph drawing adds different leading for CJK.
            let baseline = ascent+floor((Self.lineBox-ascent-descent)/2)
            context.textPosition = CGPoint(x: 0, y: bounds.height-CGFloat(index)*Self.lineBox-baseline)
            CTLineDraw(line, context)
        }
        context.restoreGState()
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
        return NSSize(width: natural.width, height: CGFloat(lines(width: width).count)*Self.lineBox)
    }
}
