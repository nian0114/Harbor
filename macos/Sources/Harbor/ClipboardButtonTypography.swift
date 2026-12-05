import AppKit
import CoreText

/// Unlike form inputs, the prototype's HTML buttons retain the user-agent
/// Arial face. Keep its wrapping and normal line boxes inside the36pt policy
/// surface without changing the button's command or accessibility identity.
enum ClipboardButtonTypography {
    static let font = NSFont(name: "Arial-BoldMT", size: 12.5) ?? .boldSystemFont(ofSize: 12.5)

    static func borderWidth(in button: NSView) -> CGFloat {
        let scale = max(1, button.window?.backingScaleFactor ?? 1)
        return floor(1.5*scale)/scale
    }

    static func draw(_ text: String, in button: NSView, color: NSColor) {
        guard !text.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let value = NSMutableAttributedString(attributedString: vSystemText(text, font: font,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 12.5) ?? font))
        value.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: value.length))
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        // Chrome quantizes the1.5px border to the device grid before laying
        // out its content (1px at1x,1.5px at2x). No UA padding survives reset.
        let inset = borderWidth(in: button)
        let width = max(1, button.bounds.width-2*inset)
        var lines: [CTLine] = [], offset = 0
        while offset < value.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(width)))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count)))
            offset += count
        }
        let whole = CTLineCreateWithAttributedString(value)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(whole, &ascent, &descent, nil)
        let height = ascent.rounded()+descent.rounded()
        context.saveGState()
        context.clip(to: button.bounds.insetBy(dx: inset, dy: inset))
        if button.isFlipped { context.translateBy(x: 0, y: button.bounds.height); context.scaleBy(x: 1, y: -1) }
        context.setShouldSmoothFonts(false); context.textMatrix = .identity
        var baseline = (button.bounds.height+CGFloat(lines.count)*height)/2-ascent.rounded()
        for line in lines {
            context.textPosition = CGPoint(x: inset+CTLineGetPenOffsetForFlush(line, 0.5, Double(width)), y: baseline)
            CTLineDraw(line, context); baseline -= height
        }
        context.restoreGState()
    }
}
