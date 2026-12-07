import AppKit
import HarborKit

/// A retained, collapsible body: toggling never replaces its editors or draft.
final class ModalAdvancedSection: NSView {
    let body = VFlippedStack()
    private let column = VFlippedStack()
    private let summary: HBtn
    private(set) var expanded: Bool
    var onResize: (() -> Void)?

    init(_ title: String, icon: String = "sliders", expanded: Bool = false, id: String) {
        self.expanded = expanded
        summary = HBtn(title, style: .ghost, sm: true, icon: icon)
        super.init(frame: .zero)
        setAccessibilityIdentifier(id)
        wantsLayer = true; layer?.cornerRadius = 10; layer?.borderWidth = 1
        layer?.hbBg = "subtle"; layer?.hbBorder = "line"
        summary.setAccessibilityIdentifier(id + "-toggle")
        summary.setAccessibilityLabel(title)
        summary.onTap = { [weak self] in guard let self else { return }; self.setExpanded(!self.expanded) }
        column.orientation = .vertical; column.alignment = .leading; column.spacing = 0
        column.detachesHiddenViews = true
        column.translatesAutoresizingMaskIntoConstraints = false; addSubview(column)
        summary.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(summary)
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 11
        body.edgeInsets = NSEdgeInsets(top: 11, left: 12, bottom: 12, right: 12)
        body.wantsLayer = true; body.layer?.hbBg = "card"
        body.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(body)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            summary.widthAnchor.constraint(equalTo: column.widthAnchor),
            summary.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
            body.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
        applyExpanded()
    }
    required init?(coder: NSCoder) { nil }
    func addBody(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false; body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -24).isActive = true
    }
    func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value; applyExpanded()
        invalidateIntrinsicContentSize(); needsLayout = true
        onResize?()
        (window as? ModalWindow)?.refit()
    }
    private func applyExpanded() {
        body.isHidden = !expanded
        summary.setAccessibilityValue(expanded ? 1 : 0)
        summary.toolTip = expanded ? L("收起") : L("展开")
    }
}
