import AppKit
import HarborKit

private final class TransferFillView: NSView {
    override func makeBackingLayer() -> CALayer { CAGradientLayer() }
}

/// Fractional width follows the real track, including window resizing.
final class TransferProgressView: NSView {
    private let fill = TransferFillView()
    private var style = "blue"
    private var fillWidth: NSLayoutConstraint!
    private var trackSize: NSSize = .zero
    private(set) var fraction: CGFloat = 0
    var filledWidth: CGFloat { fill.frame.width }
    var gradientVisible: Bool { (fill.layer as? CAGradientLayer)?.colors != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.hbBg = "trackBg"
        layer?.cornerRadius = 3
        layer?.masksToBounds = true
        fill.wantsLayer = true
        (fill.layer as? CAGradientLayer)?.startPoint = CGPoint(x: 0, y: 0.5)
        (fill.layer as? CAGradientLayer)?.endPoint = CGPoint(x: 1, y: 0.5)
        fill.layer?.hbBgResolver = { [weak self] in
            self?.resolveFill()
        }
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
        trackSize = bounds.size
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 60, height: 5) }
    override func layout() {
        super.layout()
        if trackSize != bounds.size {
            // A width animation still targets the old viewport. Snap to the
            // constraint's real fraction when the track itself changes size.
            fill.layer?.removeAllAnimations()
            trackSize = bounds.size
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { fill.layer?.removeAllAnimations() }
    }
    override func viewDidHide() { super.viewDidHide(); fill.layer?.removeAllAnimations() }

    private func resolveFill() -> CGColor {
        let color = Theme.c(style == "cancelled" ? "pending" : style).color
        CATransaction.begin(); CATransaction.setDisableActions(true)
        (fill.layer as? CAGradientLayer)?.colors = style == "blue"
            ? [color.cgColor, Theme.c("grad2").color.cgColor] : nil
        CATransaction.commit()
        return color.cgColor
    }

    func update(percent: Double, color: String) {
        style = color
        let running = color == "blue"
        if !running { fill.layer?.removeAllAnimations() }
        // Reapply the resolver even when the percentage has not changed:
        // completion/cancellation must remove the running gradient immediately.
        fill.layer?.backgroundColor = resolveFill()
        let value = CGFloat(min(100, max(0, percent.isFinite ? percent : 0))) / 100
        guard value != fraction else { return }
        layoutSubtreeIfNeeded()
        fraction = value
        fillWidth.isActive = false
        fillWidth = fill.widthAnchor.constraint(equalTo: widthAnchor, multiplier: value)
        fillWidth.isActive = true
        NSAnimationContext.runAnimationGroup { context in
            // Reduced motion does not suppress x-fill in the reference.
            // Only visible running jobs interpolate; terminal states snap.
            context.duration = running && window?.isVisible == true && !isHiddenOrHasHiddenAncestor ? 0.12 : 0
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            context.allowsImplicitAnimation = true
            layoutSubtreeIfNeeded()
        }
        if !running { fill.layer?.removeAllAnimations() }
    }
}
