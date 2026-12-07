import AppKit
import HarborKit

/// Columns share the available width and align their input surfaces at the bottom.
func formRow(_ left: NSView, _ right: NSView, leftWeight: CGFloat = 1, rightWeight: CGFloat = 1) -> NSStackView {
    let row = NSStackView(views: [left, right])
    row.orientation = .horizontal; row.alignment = .bottom; row.distribution = .fill; row.spacing = 11
    left.translatesAutoresizingMaskIntoConstraints = false; right.translatesAutoresizingMaskIntoConstraints = false
    left.widthAnchor.constraint(equalTo: right.widthAnchor, multiplier: leftWeight/rightWeight).isActive = true
    return row
}

func modalSectionLabel(_ title: String) -> NSView {
    let label = vWrappedLabel(title, font: .systemFont(ofSize: 11.5, weight: .semibold), token: "text3")
    label.setContentHuggingPriority(.required, for: .horizontal)
    let line = NSView(); line.wantsLayer = true; line.layer?.hbBg = "line-soft"
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    let row = NSStackView(views: [label, line])
    row.orientation = .horizontal; row.alignment = .centerY; row.distribution = .fill; row.spacing = 8
    return row
}

func formToggleRow(_ title: String, detail: String, toggle: VSwitch) -> NSView {
    let labels = VFlippedStack(views: [CheckRowLabel(title, role: .boldTitle), CheckRowLabel(detail, role: .detail)])
    labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 2
    for label in labels.arrangedSubviews {
        label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
    }
    let row = NSStackView(views: [labels, toggle])
    row.orientation = .horizontal; row.alignment = .centerY; row.distribution = .fill; row.spacing = 10
    toggle.widthAnchor.constraint(equalToConstant: 38).isActive = true
    toggle.heightAnchor.constraint(equalToConstant: 22).isActive = true
    return row
}
