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
    private var updatingWidth = false
    override func draw(_ dirtyRect: NSRect) {
        guard usesGrayscaleText, let context = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect); return
        }
        context.saveGState()
        context.setShouldSmoothFonts(false)
        super.draw(dirtyRect)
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

func vPanelSubtitle(_ text: String) -> NSTextField {
    let label = vWrappedLabel(text, font: .systemFont(ofSize: 12), token: "text3", lineHeight: 18)
    label.setAccessibilityIdentifier("panel-subtitle")
    return label
}
