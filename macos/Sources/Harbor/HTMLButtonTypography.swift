import AppKit
import CoreText

/// The prototype's HTML button face is distinct from body/system text.
enum HTMLButtonTypography {
    static let normalFont = makeFont(size: 13)
    static let smallFont = makeFont(size: 12)
    private static func makeFont(size: CGFloat) -> NSFont {
        let base = NSFont(name: "Arial", size: size) ?? .systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Medium", size: size)]])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
    static func size(of text: String, font: NSFont) -> NSSize {
        guard !text.isEmpty else { return .zero }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text,
            attributes: [.font: font, .kern: 0]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return NSSize(width: width, height: ascent.rounded() + descent.rounded())
    }
}
