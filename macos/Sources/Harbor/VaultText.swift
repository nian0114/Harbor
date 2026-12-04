import AppKit
import HarborKit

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
