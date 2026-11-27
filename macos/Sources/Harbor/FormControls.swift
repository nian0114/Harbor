import AppKit
import HarborKit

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
        field.heightAnchor.constraint(equalToConstant: 16).isActive = true
    } else if let popup = control as? NSPopUpButton {
        popup.isBordered = false
        inset = 7 // native menu title/arrow retain their own internal insets.
        popup.heightAnchor.constraint(equalToConstant: 24).isActive = true
    } else { inset = 13 }
    NSLayoutConstraint.activate([
        control.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: inset),
        control.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -inset),
        control.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}
