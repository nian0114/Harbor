import AppKit
import CoreText

/// The table header has its own text role, independent of form captions.
enum TableHeaderTypography {
    static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 12, weight: .semibold)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL), let graphics = CGFont(provider) else { return base }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): 600]] as CFDictionary)
        return CTFontCreateWithGraphicsFont(graphics, 12, nil, descriptor) as NSFont
    }()
    static func text(_ title: String) -> NSAttributedString {
        vSystemText(title, font: font,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 12) ?? font)
    }
    static func size(_ title: String) -> NSSize {
        // An empty actions heading still participates in the declared strut.
        let line = CTLineCreateWithAttributedString(text(title.isEmpty ? " " : title))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return NSSize(width: title.isEmpty ? 0 : width, height: ascent.rounded() + descent.rounded())
    }
    static func height(for table: NSTableView, border: CGFloat = 0.5) -> CGFloat {
        let line = table.tableColumns.map { size($0.headerCell.stringValue).height }.max() ?? size(" ").height
        return line + 22 + border
    }
}
