import AppKit
import CoreText

/// Single-line text in account devices, sync scopes, and share participants.
/// Native cells retain truncation and accessibility; their line boxes use the
/// declared Latin face and public CJK fallback instead of hidden UI metrics.
final class PanelRowLabel: VWrappingLabel {
    enum Role { case deviceName, name, detail }
    private let role: Role
    private var updating = false
    private static let deviceFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 13, weight: .semibold)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL), let graphics = CGFont(provider) else { return base }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): 600]] as CFDictionary)
        return CTFontCreateWithGraphicsFont(graphics, 13, nil, descriptor) as NSFont
    }()
    override var stringValue: String { didSet { refresh() } }
    init(_ text: String, role: Role) {
        self.role = role
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBordered = false; drawsBackground = false
        maximumNumberOfLines = 1; lineBreakMode = .byTruncatingTail
        usesGrayscaleText = true; hbText = role == .detail ? "text3" : "text"
        stringValue = text; refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refresh() {
        guard !updating else { return }
        updating = true
        let size: CGFloat = role == .detail ? 11.5 : 13
        let base = role == .deviceName ? Self.deviceFont : NSFont.systemFont(ofSize: size)
        font = base
        attributedStringValue = vSystemText(stringValue, font: base,
            fallbackFont: NSFont(name: role == .deviceName ? "PingFangSC-Semibold" : "PingFangSC-Regular", size: size) ?? base,
            breakMode: .byTruncatingTail)
        invalidateIntrinsicContentSize(); needsDisplay = true
        updating = false
    }
    var naturalTextSize: NSSize {
        let text = stringValue.isEmpty ? NSAttributedString(string: " ", attributes: [.font: font!]) : attributedStringValue
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return NSSize(width: stringValue.isEmpty ? 0 : ceil(width * 64) / 64,
                      height: ascent.rounded() + descent.rounded())
    }
}

enum PanelRowAction {
    private static let font: NSFont = {
        let base = NSFont(name: "Arial", size: 12) ?? .systemFont(ofSize: 12)
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Medium", size: 12)]])
        return NSFont(descriptor: descriptor, size: 12) ?? base
    }()
    static func configure(_ button: HBtn) {
        button.contentFontOverride = font
        button.usesMeasuredContent = true
    }
}
