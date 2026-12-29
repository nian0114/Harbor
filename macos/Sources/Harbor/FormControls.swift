import AppKit
import CoreText
import HarborKit

/// Multiline fields inherit the application's proportional UI font, just as
/// single-line fields do. A cascade keeps new typing and IME text on the same
/// public Chinese fallback without rewriting the editable text storage.
enum FormEditorTypography {
    // The prototype's14px parent strut reserves its rounded descent below an
    // inline textarea. This belongs to the group, outside the input surface.
    static let textareaBaselineGap = (-NSFont.systemFont(ofSize: 14).descender).rounded()
    static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 13)
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Regular", size: 13)]])
        return NSFont(descriptor: descriptor, size: 13) ?? base
    }()
    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        // CSS tab-size defaults to eight spaces. The graphics-font advance
        // matches Chrome's tab unit; SF's shaped-space width is narrower.
        let space = CTLineCreateWithAttributedString(NSAttributedString(string: " ", attributes: [.font: font]))
        let graphics = CTFontCopyGraphicsFont(font, nil)
        var character: UniChar = 0x20, glyph: CGGlyph = 0, advance: Int32 = 0
        let unit: CGFloat
        if CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), graphics.unitsPerEm > 0,
           graphics.getGlyphAdvances(glyphs: &glyph, count: 1, advances: &advance), advance > 0 {
            unit = CGFloat(advance) * font.pointSize / CGFloat(graphics.unitsPerEm)
        } else {
            unit = CGFloat(CTLineGetTypographicBounds(space, nil, nil, nil))
        }
        // Clear AppKit's28pt stops so the interval repeats beyond twelve tabs.
        style.tabStops = []
        style.defaultTabInterval = unit * 8
        return style.copy() as! NSParagraphStyle
    }()
    static let codeFont: NSFont = {
        let base = vCodeFont(size: 13)
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Regular", size: 13)]])
        return NSFont(descriptor: descriptor, size: 13) ?? base
    }()
    static let codeParagraphStyle: NSParagraphStyle = {
        let style = paragraphStyle.mutableCopy() as! NSMutableParagraphStyle
        style.defaultTabInterval = (" " as NSString).size(withAttributes: [.font: codeFont]).width*8
        return style.copy() as! NSParagraphStyle
    }()
    static func apply(to editor: NSTextView, code: Bool = false) {
        let font = code ? codeFont : Self.font
        let paragraphStyle = code ? codeParagraphStyle : Self.paragraphStyle
        // NSTextView defaults to no undo. Enable it on the real editors,
        // rather than only on test fixtures, so native Undo/Redo retains the
        // exact command/rule text and its paragraph layout.
        editor.allowsUndo = true
        editor.font = font
        editor.defaultParagraphStyle = paragraphStyle
        editor.typingAttributes[.paragraphStyle] = paragraphStyle
        // Watch loads its saved draft before configuring the editor. Existing
        // paragraphs can already carry AppKit's28pt stops; update only their
        // layout metadata, retaining the same storage, characters and selection.
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttribute(.paragraphStyle, value: paragraphStyle,
                range: NSRange(location: 0, length: storage.length))
        }
    }
}

/// The browser resolves CSS600 to the actual weight axis, while AppKit's
/// named semibold currently resolves to590. CJK uses the public web fallback.
final class FormFieldLabel: VWrappingLabel {
    static let contentFont: NSFont = SystemFaceTypography.font(size: 12, weight: 600)
    private var updatingTypography = false
    override var stringValue: String { didSet { refreshTypography() } }
    func refreshTypography() {
        guard !updatingTypography else { return }
        updatingTypography = true
        font = Self.contentFont
        attributedStringValue = vSystemText(stringValue, font: Self.contentFont,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 12) ?? Self.contentFont)
        usesGrayscaleText = true
        invalidateIntrinsicContentSize(); needsDisplay = true
        updatingTypography = false
    }
}

func makeFormLabel(_ text: String) -> FormFieldLabel {
    let label = FormFieldLabel(wrappingLabelWithString: text)
    label.refreshTypography(); label.hbText = "text2"
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

/// A label belongs to its input, not to the modal's13pt inter-field stack.
/// The input is retained so editing, validation and command targets survive.
func formLabeledGroup(_ title: String, input: NSView, textarea: Bool = false) -> VFlippedStack {
    formLabeledGroup(caption: makeFormLabel(title), input: input, textarea: textarea)
}

/// A caption may include a real action such as pairing-code regeneration.
func formLabeledGroup(caption: NSView, input: NSView, textarea: Bool = false) -> VFlippedStack {
    let group = VFlippedStack()
    group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
    if textarea {
        group.edgeInsets = NSEdgeInsets(top: 0, left: 0,
            bottom: FormEditorTypography.textareaBaselineGap, right: 0)
    }
    for view in [caption, input] {
        view.translatesAutoresizingMaskIntoConstraints = false
        group.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
    }
    return group
}

/// Hand-laid forms must place the text alignment box, rather than adding
/// NSTextField's cell bearings to the field's existing left padding.
@discardableResult
func layoutFormLabel(_ label: NSTextField, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
    label.preferredMaxLayoutWidth = max(1, width)
    let height = ceil(label.intrinsicContentSize.height)
    label.frame = label.frame(forAlignmentRect: NSRect(x: x, y: y, width: width, height: height))
    return height
}

// A label's intrinsic width describes its alignment rect. Manual frames also
// need the cell's side bearings and room for fractional glyph advances.
func singleLineFrameWidth(_ field: NSTextField) -> CGFloat {
    let size = field.intrinsicContentSize
    let width = max(size.width, field.attributedStringValue.size().width)
    let line = NSRect(x: 0, y: 0, width: ceil(width), height: size.height)
    return ceil(field.frame(forAlignmentRect: line).width) + 1
}

/// A tall borderless NSTextField draws its single line at the top, rather than
/// centering it. Center its native line height, keeping AppKit's field editor
/// and alignment-rect side bearings intact (including fractional point sizes).
func layoutSingleLineField(_ field: NSTextField, in rect: NSRect) {
    let height = field.intrinsicContentSize.height
    field.frame = field.frame(forAlignmentRect: NSRect(
        x: rect.minX, y: rect.midY - height / 2,
        width: max(0, rect.width), height: height))
}

private func setFormControlHeight(_ control: NSControl, _ height: CGFloat) {
    if let constraint = control.constraints.first(where: { $0.identifier == "form-control-height" }) {
        constraint.constant = height
    } else {
        let constraint = control.heightAnchor.constraint(equalToConstant: height)
        constraint.identifier = "form-control-height"
        constraint.isActive = true
    }
}

/// Keep native editing, secure entry and menu behavior inside the same field
/// surface. Anchors use alignment rects, including NSTextField's side bearings.
func formField(_ control: NSControl, placeholder: String? = nil, height: CGFloat? = nil) -> ModalFieldBox {
    // Chromium's native select has an18pt normal line rather than the16pt
    // input strut. Include the same9pt padding and1pt border on both sides.
    let surfaceHeight = height ?? (control is NSPopUpButton ? 38 : 36)
    let box = ModalFieldBox(frame: NSRect(x: 0, y: 0, width: 100, height: surfaceHeight))
    control.font = .systemFont(ofSize: 13)
    control.focusRingType = .none
    control.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(control)
    box.heightAnchor.constraint(equalToConstant: surfaceHeight).isActive = true
    let inset: CGFloat
    if let field = control as? NSTextField {
        field.isBordered = false; field.drawsBackground = false
        field.hbText = "text"; field.lineBreakMode = .byTruncatingTail
        if let placeholder { field.placeholderString = placeholder }
        inset = 13 // 1pt border + 12pt CSS padding, at the alignment rect.
        setFormControlHeight(field, 16)
    } else if let popup = control as? NSPopUpButton {
        popup.isBordered = false
        popup.hbContentTint = "text"
        inset = 7 // native menu title/arrow retain their own internal insets.
        setFormControlHeight(popup, 24)
    } else { inset = 13 }
    NSLayoutConstraint.activate([
        control.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: inset),
        control.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -inset),
        control.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}
