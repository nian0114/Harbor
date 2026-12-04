import AppKit
import CoreText
import HarborKit

enum NotificationTextRole {
    case title, body, time, emptyTitle, emptySubtitle, toastTitle, toastBody, toastSource
    private static let graphicsFont: CGFont? = {
        let base = NSFont.systemFont(ofSize: 12)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL) else { return nil }
        return CGFont(provider)
    }()
    private static let titleFont = makeFont(size: 12.5, weight: 600)
    private static let bodyFont = makeFont(size: 12, weight: 400)
    private static let timeFont = makeFont(size: 11, weight: 400)
    private static let emptyTitleFont = makeFont(size: 12.5, weight: 400)
    private static let emptySubtitleFont = makeFont(size: 11.5, weight: 400)
    private static let toastTitleFont = makeFont(size: 12.5, weight: 700)
    private static let toastSourceFont = makeFont(size: 10.5, weight: 400)
    private static let toastSourceCJK = NSFont(name: "PingFangSC-Regular", size: 10.5) ?? toastSourceFont
    private static let emptyTitleCJK = NSFont(name: "PingFangSC-Regular", size: 12.5) ?? emptyTitleFont
    private static let emptySubtitleCJK = NSFont(name: "PingFangSC-Regular", size: 11.5) ?? emptySubtitleFont
    private static let titleCJK = NSFont(name: "PingFangSC-Semibold", size: 12.5) ?? titleFont
    private static let bodyCJK = NSFont(name: "PingFangSC-Regular", size: 12) ?? bodyFont
    private static let timeCJK = NSFont(name: "PingFangSC-Regular", size: 11) ?? timeFont
    private static func makeFont(size: CGFloat, weight: Int) -> NSFont {
        let variation = [NSNumber(value: 0x77676874): weight]
        // The UI face excludes Latin punctuation and uses a different emoji
        // fallback. Load the full face behind that same system font descriptor.
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: variation] as CFDictionary)
        if let graphics = Self.graphicsFont {
            return CTFontCreateWithGraphicsFont(graphics, size, nil, descriptor) as NSFont
        }
        return .systemFont(ofSize: size, weight: weight == 700 ? .bold : weight == 600 ? .semibold : .regular)
    }
    var font: NSFont {
        switch self {
        case .title: return Self.titleFont
        case .body: return Self.bodyFont
        case .time: return Self.timeFont
        case .emptyTitle: return Self.emptyTitleFont
        case .emptySubtitle: return Self.emptySubtitleFont
        case .toastTitle: return Self.toastTitleFont
        case .toastBody: return Self.bodyFont
        case .toastSource: return Self.toastSourceFont
        }
    }
    var cjkFont: NSFont {
        switch self {
        case .title: return Self.titleCJK
        case .body: return Self.bodyCJK
        case .time: return Self.timeCJK
        case .emptyTitle: return Self.emptyTitleCJK
        case .emptySubtitle: return Self.emptySubtitleCJK
        case .toastTitle: return Self.titleCJK
        case .toastBody: return Self.bodyCJK
        case .toastSource: return Self.toastSourceCJK
        }
    }
    var isEmptyText: Bool { self == .emptyTitle || self == .emptySubtitle }
    var isToastText: Bool { self == .toastTitle || self == .toastBody || self == .toastSource }
    var usesVisibleHyphenBreaks: Bool { isToastText || self == .title || self == .body }
    var fixedLineHeight: CGFloat? {
        self == .body ? 17.4 : self == .toastBody ? 16.8 : nil
    }
    var inlineStrut: (ascent: CGFloat, descent: CGFloat) {
        guard isEmptyText else { return (0, 0) }
        // The smaller inline subtitle shares its parent's12.5px strut.
        return (CTFontGetAscent(Self.emptyTitleFont).rounded(), CTFontGetDescent(Self.emptyTitleFont).rounded())
    }
    var token: String {
        switch self {
        case .title: return "inherit"
        case .toastTitle: return "text"
        case .body, .toastBody: return "text2"
        default: return "text3"
        }
    }
    func attributed(_ text: String, fromContext: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        if let height = fixedLineHeight { paragraph.minimumLineHeight = height; paragraph.maximumLineHeight = height }
        let value = NSMutableAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        // Assign the actual public CJK face per run. A cascade attached to the
        // hidden UI font can retain its proportional CJK tracking and metrics.
        var offset = 0
        for character in text {
            let string = String(character), length = string.utf16.count
            if string.unicodeScalars.contains(where: {
                (0x3400...0x9fff).contains($0.value) || (0xf900...0xfaff).contains($0.value)
                    || (0x3000...0x303f).contains($0.value) || (0xff00...0xff60).contains($0.value)
                    || (0x20000...0x2ebef).contains($0.value)
            }) { value.addAttribute(.font, value: cjkFont, range: NSRange(location: offset, length: length)) }
            offset += length
        }
        // Disable automatic optical sizing for actual emoji fallback runs.
        // CoreText otherwise expands the 12pt bitmap-font advance to16pt;
        // the browser's unadjusted public emoji face advances15pt instead.
        let shaped = CTLineCreateWithAttributedString(value)
        for run in CTLineGetGlyphRuns(shaped) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let fallback = attributes[kCTFontAttributeName] else { continue }
            let resolved = fallback as! CTFont
            guard (CTFontCopyPostScriptName(resolved) as String) == "AppleColorEmoji" else { continue }
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontOpticalSizeAttribute: 0] as CFDictionary)
            let emoji = CTFontCreateCopyWithAttributes(resolved, font.pointSize, nil, descriptor)
            let range = CTRunGetStringRange(run)
            value.addAttribute(.font, value: emoji, range: NSRange(location: range.location, length: range.length))
        }
        if fromContext {
            value.addAttribute(NSAttributedString.Key(rawValue: kCTForegroundColorFromContextAttributeName as String),
                               value: true, range: NSRange(location: 0, length: value.length))
        }
        return value
    }
}

struct NotificationTextLayout {
    struct Line { let value: CTLine; let range: CFRange; let top: CGFloat; let height: CGFloat; let baseline: CGFloat }
    let text: String
    let lines: [Line]
    let height: CGFloat
    let naturalWidth: CGFloat

    static func normalize(_ text: String) -> String {
        var result = String.UnicodeScalarView(), space = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 9, 10, 12, 13, 32: space = !result.isEmpty
            default:
                if space { result.append(" "); space = false }
                result.append(scalar)
            }
        }
        return String(result)
    }
    init(_ source: String, role: NotificationTextRole, width: CGFloat) {
        text = Self.normalize(source)
        guard !text.isEmpty else { lines = []; height = 0; naturalWidth = 0; return }
        let value = role.attributed(text, fromContext: true)
        let full = CTLineCreateWithAttributedString(value)
        naturalWidth = ceil(CTLineGetTypographicBounds(full, nil, nil, nil)*64)/64
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        var offset = 0, y: CGFloat = 0, result: [Line] = []
        while offset < value.length {
            var count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(max(1, width))))
            var line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: min(count, value.length-offset)))
            if role.isEmptyText {
                (count, line) = Self.emptyLine(value, offset: offset, defaultCount: count, width: width)
            } else if role.usesVisibleHyphenBreaks, let extra = Self.hyphenLine(value, typesetter: typesetter,
                                                                   offset: offset, defaultCount: count, width: width) {
                (count, line) = extra
            }
            let range = CFRange(location: offset, length: min(count, value.length-offset))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            ascent = max(ascent.rounded(), role.inlineStrut.ascent)
            descent = max(descent.rounded(), role.inlineStrut.descent)
            let normal = ascent+descent
            let lineHeight = role.fixedLineHeight.map { floor($0*64)/64 } ?? normal
            let baseline = ascent+floor((lineHeight-normal)/2)
            result.append(Line(value: line, range: range, top: y, height: lineHeight, baseline: baseline))
            offset += range.length; y += lineHeight
        }
        lines = result; height = y
    }
    /// CoreText can group a numeric identifier across visible hyphens. CSS
    /// allows a break after those hyphens, even when part of the token fits
    /// after preceding text. Keep the normal break unless one of these extra
    /// opportunities fills more of the line without overflowing.
    private static func hyphenLine(_ value: NSAttributedString, typesetter: CTTypesetter,
                                   offset: Int, defaultCount: Int, width: CGFloat) -> (Int, CTLine)? {
        let limit = min(value.length, offset + CTTypesetterSuggestClusterBreak(typesetter, offset, Double(max(1, width))))
        guard limit > offset + defaultCount else { return nil }
        let source = value.string as NSString
        // Bound work to the clusters that can fit on this line, rather than
        // repeatedly shaping all remaining text in a long error message.
        for index in stride(from: limit-1, through: offset+defaultCount, by: -1) where source.character(at: index) == 0x2d {
            let count = index+1-offset
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            let advance = CTLineGetTypographicBounds(line, nil, nil, nil)-CTLineGetTrailingWhitespaceWidth(line)
            if ceil(advance*64)/64 <= max(1, width) { return (count, line) }
        }
        return nil
    }
    /// CSS normal spacing can close up a trailing full-width punctuation cell
    /// before wrapping, and permits a break after a visible hyphen. CoreText's
    /// default word grouping keeps the whole parenthesized token together.
    private static func emptyLine(_ value: NSAttributedString, offset: Int,
                                  defaultCount: Int, width: CGFloat) -> (Int, CTLine) {
        let source = value.string as NSString
        let closing: Set<UInt16> = [0xff09, 0xff3d, 0xff5d, 0x3001, 0x3002, 0x3009, 0x300b, 0x300d, 0x300f, 0x3011]
        var ends = Set([min(value.length, offset+defaultCount), value.length])
        for index in offset..<value.length where source.character(at: index) == 0x2d || closing.contains(source.character(at: index)) {
            ends.insert(index+1)
        }
        for end in ends.sorted(by: >) where end > offset {
            let range = NSRange(location: offset, length: end-offset)
            let fragment = NSMutableAttributedString(attributedString: value.attributedSubstring(from: range))
            var line = CTLineCreateWithAttributedString(fragment)
            func fits(_ line: CTLine) -> Bool {
                ceil((CTLineGetTypographicBounds(line, nil, nil, nil)-CTLineGetTrailingWhitespaceWidth(line))*64)/64 <= max(1, width)
            }
            if fits(line) { return (range.length, line) }
            if closing.contains(source.character(at: end-1)),
               let font = fragment.attribute(.font, at: fragment.length-1, effectiveRange: nil) as? NSFont {
                let descriptor = CTFontDescriptorCreateWithAttributes([
                    kCTFontFeatureSettingsAttribute: [[kCTFontOpenTypeFeatureTag: "halt", kCTFontOpenTypeFeatureValue: 1]]
                ] as CFDictionary)
                let compact = CTFontCreateCopyWithAttributes(font, font.pointSize, nil, descriptor)
                fragment.addAttribute(.font, value: compact, range: NSRange(location: fragment.length-1, length: 1))
                line = CTLineCreateWithAttributedString(fragment)
                if fits(line) { return (range.length, line) }
            }
        }
        let count = min(max(1, defaultCount), value.length-offset)
        return (count, CTLineCreateWithAttributedString(value.attributedSubstring(from: NSRange(location: offset, length: count))))
    }

}

/// Native static-text semantics with one fractional layout for fitting/drawing.
/// Preserve the source string for AX; CSS normal whitespace affects only layout.
final class NotificationTextLabel: VWrappingLabel {
    let role: NotificationTextRole
    private var cached: (String, CGFloat, NotificationTextLayout)?
    private var cachedNaturalWidth: (String, CGFloat)?
    init(_ text: String, role: NotificationTextRole) {
        self.role = role
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBezeled = false; isBordered = false; drawsBackground = false
        font = role.font; attributedStringValue = role.attributed(text)
        lineBreakMode = .byWordWrapping; maximumNumberOfLines = 0
        hbText = role.token; focusRingType = .none
        if #available(macOS 14, *) { clipsToBounds = false }
    }
    required init?(coder: NSCoder) { nil }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
    func textLayout(width: CGFloat) -> NotificationTextLayout {
        let width = max(1, width)
        if let cached, cached.0 == stringValue, cached.1 == width { return cached.2 }
        let result = NotificationTextLayout(stringValue, role: role, width: width)
        cached = (stringValue, width, result)
        return result
    }
    var naturalTextWidth: CGFloat {
        if let cachedNaturalWidth, cachedNaturalWidth.0 == stringValue { return cachedNaturalWidth.1 }
        let width = NotificationTextLayout(stringValue, role: role, width: .greatestFiniteMagnitude).naturalWidth
        cachedNaturalWidth = (stringValue, width)
        return width
    }
    override var intrinsicContentSize: NSSize {
        let width = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : max(1, naturalTextWidth)
        let layout = textLayout(width: width)
        return NSSize(width: min(width, layout.naturalWidth), height: layout.height)
    }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); refreshInheritance() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refreshInheritance() }
    private func refreshInheritance() { if hbText == "inherit" { textColor = Theme.inheritedTextColor(in: self) } }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let layout = textLayout(width: bounds.width)
        context.saveGState()
        if isFlipped { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
        context.textMatrix = .identity
        // Native smoothing visibly darkens the browser-matched font faces.
        // Keep their actual weights and use the same grayscale path as Toast.
        context.setShouldSmoothFonts(false)
        context.setFillColor((textColor ?? Theme.text.color).cgColor)
        for line in layout.lines {
            let advance = ceil((CTLineGetTypographicBounds(line.value, nil, nil, nil)-CTLineGetTrailingWhitespaceWidth(line.value))*64)/64
            let x = alignment == .center ? floor(max(0, (bounds.width-advance)/2)*64)/64 : 0
            context.textPosition = CGPoint(x: x, y: bounds.height-line.top-line.baseline)
            CTLineDraw(line.value, context)
        }
        context.restoreGState()
    }
}
