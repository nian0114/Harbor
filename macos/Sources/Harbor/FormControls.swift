import AppKit
import HarborKit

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
func formField(_ control: NSControl, placeholder: String? = nil, height: CGFloat = 36) -> ModalFieldBox {
    let box = ModalFieldBox(frame: NSRect(x: 0, y: 0, width: 100, height: height))
    control.font = .systemFont(ofSize: 13)
    control.focusRingType = .none
    control.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(control)
    box.heightAnchor.constraint(equalToConstant: height).isActive = true
    let inset: CGFloat
    if let field = control as? NSTextField {
        field.isBordered = false; field.drawsBackground = false
        field.hbText = "text"; field.lineBreakMode = .byTruncatingTail
        if let placeholder { field.placeholderString = placeholder }
        inset = 13 // 1pt border + 12pt CSS padding, at the alignment rect.
        setFormControlHeight(field, 16)
    } else if let popup = control as? NSPopUpButton {
        popup.isBordered = false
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
