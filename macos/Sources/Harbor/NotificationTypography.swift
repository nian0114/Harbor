import AppKit
import CoreText
import HarborKit

/// Match the browser's actual system-text and HTML-button font resolution.
enum NotificationTypography {
    static let buttonFont: NSFont = {
        let base = NSFont(name: "Arial", size: 12) ?? .systemFont(ofSize: 12)
        // CSS500 keeps Arial regular for Latin but chooses PingFang Medium.
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Medium", size: 12)]])
        return NSFont(descriptor: descriptor, size: 12) ?? base
    }()
    static func headerFont(for text: String) -> NSFont {
        // The supported Chinese title uses the public fallback selected by
        // Chrome; the hidden AppKit UI variant changes both glyphs and advance.
        if text.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }),
           let font = NSFont(name: "PingFangSC-Semibold", size: 13.5) { return font }
        return .systemFont(ofSize: 13.5, weight: .bold)
    }
    static func headerText(_ text: String) -> NSAttributedString {
        let font = headerFont(for: text)
        let paragraph = NSMutableParagraphStyle()
        let height = lineBox(text, font: font)
        paragraph.minimumLineHeight = height; paragraph.maximumLineHeight = height
        return NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
    }
    static func lineBox(_ text: String, font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return ascent.rounded()+descent.rounded()
    }
    static func width(_ text: NSAttributedString) -> CGFloat {
        ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)*64)/64
    }
    static var inlineSpace: CGFloat {
        width(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: .bold)]))
    }
}

/// Frame the inner flex row directly: AppKit constraint alignment rounds the
/// browser's fractional text widths and inline whitespace to whole pixels.
final class NotificationHeaderContent: NSView {
    let titleLabel: InheritingTextField
    let readAll = HBtn(L("全部已读"), style: .ghost, sm: true)
    let clear = HBtn(L("清空"), style: .ghost, sm: true)
    private let titleSize: NSSize
    var naturalHeight: CGFloat { max(titleSize.height, readAll.paddedContentSize.height, clear.paddedContentSize.height)+16 }

    override init(frame: NSRect) {
        let title = L("通知中心")
        let font = NotificationTypography.headerFont(for: title)
        let text = NotificationTypography.headerText(title)
        titleLabel = InheritingTextField(labelWithString: title)
        titleSize = NSSize(width: NotificationTypography.width(text),
                           height: NotificationTypography.lineBox(title, font: font))
        super.init(frame: frame)
        setAccessibilityIdentifier("notif-header")
        titleLabel.font = font
        titleLabel.usesGrayscaleText = true
        titleLabel.attributedStringValue = text
        titleLabel.hbText = "inherit"
        titleLabel.setAccessibilityIdentifier("notif-title")
        readAll.setAccessibilityIdentifier("notif-readall")
        clear.setAccessibilityIdentifier("notif-clear")
        for button in [readAll, clear] {
            button.usesMeasuredContent = true
            button.contentFontOverride = NotificationTypography.buttonFont
            button.usesGrayscaleText = true
        }
        [titleLabel, readAll, clear].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let clearSize = clear.paddedContentSize, readSize = readAll.paddedContentSize
        clear.frame = NSRect(x: bounds.maxX-10-clearSize.width,
                             y: (bounds.height-clearSize.height)/2, width: clearSize.width, height: clearSize.height)
        readAll.frame = NSRect(x: clear.frame.minX-NotificationTypography.inlineSpace-readSize.width,
                              y: (bounds.height-readSize.height)/2, width: readSize.width, height: readSize.height)
        titleLabel.frame = titleLabel.frame(forAlignmentRect: NSRect(x: 10, y: (bounds.height-titleSize.height)/2,
                                                                    width: titleSize.width, height: titleSize.height))
    }
}
