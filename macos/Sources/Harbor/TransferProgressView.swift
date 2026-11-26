import AppKit

/// Fractional width follows the real track, including window resizing.
final class TransferProgressView: NSView {
    private let fill = NSView()
    private var fillWidth: NSLayoutConstraint!
    private(set) var fraction: CGFloat = 0
    var filledWidth: CGFloat { fill.frame.width }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.hbBg = "line"
        layer?.cornerRadius = 3
        fill.wantsLayer = true
        fill.layer?.hbBg = "blue"
        fill.layer?.cornerRadius = 3
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)
        fillWidth = fill.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor), fillWidth,
        ])
        setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 60, height: 5) }

    func update(percent: Double, color: String) {
        fill.layer?.hbBg = color
        let value = CGFloat(min(100, max(0, percent.isFinite ? percent : 0))) / 100
        guard value != fraction else { return }
        layoutSubtreeIfNeeded()
        fraction = value
        fillWidth.isActive = false
        fillWidth = fill.widthAnchor.constraint(equalTo: widthAnchor, multiplier: value)
        fillWidth.isActive = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            context.allowsImplicitAnimation = true
            layoutSubtreeIfNeeded()
        }
    }
}
