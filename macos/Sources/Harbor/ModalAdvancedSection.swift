import AppKit
import HarborKit
import QuartzCore

/// A retained, collapsible body: toggling never replaces its editors or draft.
final class ModalAdvancedSection: NSView {
    let body = VFlippedStack()
    private let column = VFlippedStack()
    private let summary: ModalDisclosureButton
    private(set) var expanded: Bool
    var onResize: (() -> Void)?

    init(_ title: String, icon: String = "sliders", expanded: Bool = false, id: String) {
        self.expanded = expanded
        summary = ModalDisclosureButton(title, style: .ghost, sm: true, icon: icon)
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
        body.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        body.wantsLayer = true; body.layer?.hbBg = "card"
        body.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(body)
        let line = NSView(); line.wantsLayer = true; line.layer?.hbBg = "line-soft"
        line.translatesAutoresizingMaskIntoConstraints = false; body.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: body.topAnchor),
            line.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
        ])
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
        if !value, let window, FocusBookmark(window: window).belongs(to: body) {
            window.makeFirstResponder(summary)
        }
        expanded = value; applyExpanded()
        invalidateIntrinsicContentSize(); needsLayout = true
        onResize?()
        (window as? ModalWindow)?.refit()
    }
    private func applyExpanded() {
        summary.expanded = expanded
        body.isHidden = !expanded
        summary.setAccessibilityValue(expanded ? 1 : 0)
        summary.toolTip = expanded ? L("收起") : L("展开")
    }
}

/// Left-aligned summary with a separate route summary and trailing disclosure.
final class ModalDisclosureButton: HBtn {
    var expanded = false {
        didSet { if oldValue != expanded { updateChevron(animated: true) }; needsDisplay = true }
    }
    var detail = "" { didSet { needsDisplay = true } }
    private var summaryHovered = false
    private var themeSignature = ""
    private let chevronLayer = CALayer()
    private lazy var colorMotion: ControlColorMotion = {
        let motion = ControlColorMotion(in: self, duration: 0.14)
        motion.onUpdate = { [weak self] in self?.needsDisplay = true }
        return motion
    }()
    private func refreshColors(animated: Bool) {
        themeSignature = (Theme.appThemeID ?? "") + String(Theme.isDark)
        let hover = Theme.hover.color
        colorMotion.set([summaryHovered ? hover : hover.withAlphaComponent(0),
            Theme.color(summaryHovered ? "text" : "text2")], animated: animated)
        needsDisplay = true
    }
    private func updateChevron(animated: Bool) {
        guard let layer else { return }
        if chevronLayer.superlayer == nil { layer.addSublayer(chevronLayer) }
        let angle: CGFloat = expanded ? .pi : 0
        let from = (chevronLayer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat)
            ?? (chevronLayer.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        chevronLayer.frame = NSRect(x: bounds.width-25, y: (bounds.height-13)/2, width: 13, height: 13)
        chevronLayer.contents = hbIcon("chevDown", size: 13,
            tint: Theme.color(expanded ? "blue" : "text3")).cgImage(forProposedRect: nil, context: nil, hints: nil)
        chevronLayer.setValue(angle, forKeyPath: "transform.rotation.z")
        CATransaction.commit()
        if animated, window?.isVisible == true, !isHiddenOrHasHiddenAncestor, !ViewEntrance.reduceMotion {
            let motion = CABasicAnimation(keyPath: "transform.rotation.z")
            motion.fromValue = from; motion.toValue = angle; motion.duration = 0.18
            motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
            chevronLayer.add(motion, forKey: "harbor-modal-disclosure")
        }
    }
    override func layout() { super.layout(); updateChevron(animated: false) }
    override func draw(_ dirtyRect: NSRect) {
        if colorMotion.colors.count != 2 || themeSignature != (Theme.appThemeID ?? "") + String(Theme.isDark) {
            refreshColors(animated: false); updateChevron(animated: false)
        }
        let colors = colorMotion.colors, color = colors[1]
        colors[0].setFill(); NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        let iconRect = NSRect(x: 12, y: (bounds.height-13)/2, width: 13, height: 13)
        if let icon { hbIcon(icon, size: 13, tint: color).draw(in: iconRect) }
        let chevron = NSRect(x: bounds.width-25, y: (bounds.height-13)/2, width: 13, height: 13)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let detailWidth: CGFloat = detail.isEmpty || bounds.width < 390 ? 0 : min(110, bounds.width/4)
        let titleRect = NSRect(x: 32, y: (bounds.height-17)/2, width: max(0, chevron.minX-40-detailWidth), height: 18)
        (titleText as NSString).draw(in: titleRect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        if detailWidth > 0 {
            paragraph.alignment = .right
            (detail as NSString).draw(in: NSRect(x: chevron.minX-7-detailWidth, y: (bounds.height-15)/2,
                width: detailWidth, height: 16), withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: Theme.text3.color, .paragraphStyle: paragraph])
        }
    }
    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }; summaryHovered = true; refreshColors(animated: true)
    }
    override func mouseExited(with event: NSEvent) { summaryHovered = false; refreshColors(animated: true) }
    override func viewDidHide() {
        super.viewDidHide(); summaryHovered = false; refreshColors(animated: false)
        chevronLayer.removeAllAnimations()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { summaryHovered = false; chevronLayer.removeAllAnimations() }
        refreshColors(animated: false); updateChevron(animated: false)
    }
}
