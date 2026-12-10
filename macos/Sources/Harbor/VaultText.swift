import AppKit
import CoreText
import HarborKit

/// Match the prototype's public CSS monospace fallback, rather than the
/// wider private AppKit UI monospace face.
func vCodeFont(size: CGFloat = 12.5) -> NSFont {
    NSFont(name: "SFMono-Regular", size: size)
        ?? NSFont(name: "SF Mono", size: size)
        ?? NSFont(name: "Menlo", size: size)
        ?? .monospacedSystemFont(ofSize: size, weight: .regular)
}

/// Resolve public CJK fallback runs while preserving the declared Latin face.
/// Only calibrated UI callers opt in; ordinary native text is unchanged.
func vSystemText(_ value:String,font:NSFont,fallbackFont:NSFont,lineHeight:CGFloat? = nil,
                 breakMode:NSLineBreakMode = .byWordWrapping)->NSAttributedString {
    let text=NSMutableAttributedString(string:value,attributes:[.font:font])
    var offset=0
    for character in value {
        let part=String(character),length=part.utf16.count
        if part.unicodeScalars.contains(where:{
            (0x3400...0x9fff).contains($0.value) || (0xf900...0xfaff).contains($0.value)
                || (0x3000...0x303f).contains($0.value) || (0xff00...0xff60).contains($0.value)
                || (0x20000...0x2ebef).contains($0.value)
        }) { text.addAttribute(.font,value:fallbackFont,range:NSRange(location:offset,length:length)) }
        offset+=length
    }
    let line=CTLineCreateWithAttributedString(text)
    var ascent:CGFloat=0,descent:CGFloat=0
    CTLineGetTypographicBounds(line,&ascent,&descent,nil)
    let paragraph=NSMutableParagraphStyle()
    paragraph.lineBreakMode=breakMode
    paragraph.minimumLineHeight=lineHeight ?? (ascent.rounded()+descent.rounded())
    paragraph.maximumLineHeight=paragraph.minimumLineHeight
    text.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:text.length))
    return text
}

/// Keep AppKit's multiline intrinsic height tied to the real text width after
/// Auto Layout or a window resize, rather than an unrelated fixed wrap width.
class VWrappingLabel: NSTextField {
    var usesGrayscaleText = false { didSet { needsDisplay = true } }
    /// Opt in only for calibrated, uniformly colored wrapping labels. Keep
    /// the native cell's measurement and AX text, but use CSS font baselines.
    var usesRoundedTextBaseline = false { didSet { needsDisplay = true } }
    private var updatingWidth = false
    override func draw(_ dirtyRect: NSRect) {
        if usesRoundedTextBaseline, let context = NSGraphicsContext.current?.cgContext {
            guard currentEditor() == nil else { return }
            drawRoundedText(in: context); return
        }
        guard usesGrayscaleText, let context = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect); return
        }
        context.saveGState()
        context.setShouldSmoothFonts(false)
        super.draw(dirtyRect)
        context.restoreGState()
    }
    private func drawRoundedText(in context: CGContext) {
        let rect = alignmentRect(forFrame: bounds)
        let text = NSMutableAttributedString(attributedString: attributedStringValue)
        guard rect.width > 0, text.length > 0 else { return }
        text.addAttribute(.foregroundColor, value: textColor ?? NSColor.labelColor,
            range: NSRange(location: 0, length: text.length))
        let whole = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(whole, &ascent, &descent, nil)
        let normalHeight = ascent.rounded()+descent.rounded()
        let paragraph = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let specifiedHeight = paragraph?.minimumLineHeight ?? 0
        let height = max(1, specifiedHeight > 0 ? specifiedHeight : normalHeight)
        let leading = (height-normalHeight)/2
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        context.saveGState(); context.clip(to: bounds); context.textMatrix = .identity
        if usesGrayscaleText { context.setShouldSmoothFonts(false) }
        if isFlipped {
            context.translateBy(x: 0, y: bounds.minY+bounds.maxY); context.scaleBy(x: 1, y: -1)
        }
        let top = isFlipped ? bounds.minY+bounds.maxY-rect.minY : rect.maxY
        var baseline = top-leading-ascent.rounded(), offset = 0
        while offset < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(rect.width)))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            let flush: CGFloat = paragraph?.alignment == .center ? 0.5 : paragraph?.alignment == .right ? 1 : 0
            context.textPosition = NSPoint(x: rect.minX+CTLineGetPenOffsetForFlush(line, flush, Double(rect.width)), y: baseline)
            CTLineDraw(line, context)
            offset += count; baseline -= height
        }
        context.restoreGState()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateWrappingWidth()
    }
    override func layout() {
        super.layout()
        updateWrappingWidth()
    }
    private func updateWrappingWidth() {
        let width = alignmentRect(forFrame: frame).width
        guard !updatingWidth, width > 1, abs(preferredMaxLayoutWidth-width) > 0.25 else { return }
        updatingWidth = true
        preferredMaxLayoutWidth = width
        invalidateIntrinsicContentSize()
        updatingWidth = false
    }
}

final class VTextBox: NSView {
    var isCode = false
}

func vWrappedLabel(_ text: String, font: NSFont, token: String,
                   lineHeight: CGFloat? = nil,
                   breakMode: NSLineBreakMode = .byWordWrapping,
                   alignment: NSTextAlignment = .natural) -> VWrappingLabel {
    let label = VWrappingLabel(wrappingLabelWithString: text)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = breakMode
    paragraph.alignment = alignment
    if let lineHeight {
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
    }
    label.attributedStringValue = NSAttributedString(string: text,
        attributes: [.font: font, .paragraphStyle: paragraph])
    label.font = font
    label.alignment = alignment
    label.lineBreakMode = breakMode
    label.maximumNumberOfLines = 0
    label.hbText = token
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

private final class PanelSubtitleLabel: VWrappingLabel {
    private var updating = false
    override var stringValue: String { didSet { refresh() } }
    init(_ text: String) {
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBordered = false; drawsBackground = false
        maximumNumberOfLines = 0; lineBreakMode = .byWordWrapping
        usesGrayscaleText = true; usesRoundedTextBaseline = true
        hbText = "text3"; setAccessibilityIdentifier("panel-subtitle")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stringValue = text; refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refresh() {
        guard !updating else { return }
        updating = true
        let base = NSFont.systemFont(ofSize: 12)
        font = base
        attributedStringValue = vSystemText(stringValue, font: base,
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 12) ?? base, lineHeight: 18)
        invalidateIntrinsicContentSize(); needsDisplay = true
        updating = false
    }
}

func vPanelSubtitle(_ text: String) -> NSTextField {
    PanelSubtitleLabel(text)
}
