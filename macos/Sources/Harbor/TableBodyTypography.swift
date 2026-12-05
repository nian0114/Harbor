import AppKit
import CoreText

/// Data-cell text is independent from the 12pt/600 table-header role.
enum TableBodyTypography {
    enum Role { case text, bold, code }
    static func font(for role: Role) -> NSFont {
        role == .code ? vCodeFont() : .systemFont(ofSize: 13, weight: role == .bold ? .bold : .regular)
    }
    static func text(_ value: String, role: Role,
                     breakMode: NSLineBreakMode = .byTruncatingTail) -> NSAttributedString {
        let base = font(for: role)
        let fallback = role == .bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        return vSystemText(value, font: base,
            fallbackFont: NSFont(name: fallback, size: base.pointSize) ?? base,
            breakMode: breakMode)
    }
    static func size(_ value: NSAttributedString) -> NSSize {
        let line = CTLineCreateWithAttributedString(value)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return NSSize(width: ceil(width*64)/64, height: ascent.rounded()+descent.rounded())
    }
}
