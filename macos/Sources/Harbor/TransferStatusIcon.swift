import AppKit
import HarborKit

private final class TransferGlyphLayer: CALayer {
    var iconName = "refresh"
    var tint = "blue"
    override init() {
        super.init(); needsDisplayOnBoundsChange = true
        // A glyph changes immediately with its transfer state. Backing-scale
        // and raster updates must not add fades beside the explicit run cycle.
        actions = ["contents": NSNull(), "contentsScale": NSNull(),
                   "bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
    }
    override init(layer: Any) {
        super.init(layer: layer)
        if let original = layer as? TransferGlyphLayer {
            iconName = original.iconName; tint = original.tint
        }
    }
    required init?(coder: NSCoder) { nil }
    override func draw(in context: CGContext) {
        let color = Theme.c(tint).color.cgColor
        context.saveGState(); defer { context.restoreGState() }
        context.setStrokeColor(color); context.setFillColor(color)
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: bounds.width / IconMetrics.viewBox, y: -bounds.height / IconMetrics.viewBox)
        Icons.icon(iconName).draw(in: context)
    }
}

/// Rotate an independent layer around its center. AppKit owns the backing
/// layer's zero anchor; changing that anchor can shift the whole image view.
final class TransferStatusIcon: NSView {
    private let glyph = TransferGlyphLayer()
    private let reduceMotion: () -> Bool
    private let reducedMotionPolicy: ViewEntrance.ReducedMotionPolicy
    private var state: XState = .run
    private var motionObserver: NSObjectProtocol?
    private var visibilityObserver: NSKeyValueObservation?
    private var windowObservers: [NSObjectProtocol] = []
    var iconName: String { glyph.iconName }

    // The running status cycle is outside the reference reduced-motion selector list.
    init(reducedMotion: ViewEntrance.ReducedMotionPolicy = .preserve, reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reduceMotion = reduceMotion; reducedMotionPolicy = reducedMotion
        super.init(frame: .zero)
        wantsLayer = true
        glyph.name = "transfer-glyph"
        glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(glyph)
        layer?.hbBgResolver = { [weak self] in self?.glyph.setNeedsDisplay(); return NSColor.clear.cgColor }
        setAccessibilityElement(false)
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refreshMotion() }
        glyph.setNeedsDisplay()
    }
    required init?(coder: NSCoder) { nil }
    deinit {
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: 13, height: 13) }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyph.bounds = NSRect(origin: .zero, size: bounds.size)
        glyph.position = NSPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }
    func update(state: XState, skipped: Bool = false) {
        self.state = state
        let icon: String
        switch state {
        case .run: icon = "refresh"
        case .paused: icon = "clock"
        case .done: icon = skipped ? "chevron-r" : "check"
        case .fail, .cancel: icon = "x"
        }
        let tint = state == .run ? "blue" : state == .done && !skipped ? "green" : state == .fail ? "red" : "text3"
        if glyph.iconName != icon || glyph.tint != tint {
            glyph.iconName = icon; glyph.tint = tint; glyph.setNeedsDisplay()
        }
        refreshMotion()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibilityObserver = nil
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }; windowObservers = []
        glyph.contentsScale = window?.backingScaleFactor ?? 1
        glyph.setNeedsDisplay()
        if let window {
            visibilityObserver = window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in self?.refreshMotion() }
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                queue: .main) { [weak self] _ in self?.refreshMotion() })
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window,
                queue: .main) { [weak self] _ in self?.stopMotion() })
        }
        refreshMotion()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        glyph.contentsScale = window?.backingScaleFactor ?? 1; glyph.setNeedsDisplay()
    }
    override func viewDidHide() { super.viewDidHide(); refreshMotion() }
    override func viewDidUnhide() { super.viewDidUnhide(); refreshMotion() }
    func refreshMotion() {
        guard state == .run, reducedMotionPolicy == .preserve || !reduceMotion(), !isHiddenOrHasHiddenAncestor,
              let window, window.isVisible, !window.isMiniaturized else { stopMotion(); return }
        guard glyph.animation(forKey: "transfer-running") == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        // AppKit's unflipped layer coordinates invert CSS's screen Y axis.
        spin.fromValue = 0; spin.toValue = -Double.pi * 2
        spin.duration = 1.2; spin.repeatCount = .infinity
        spin.timingFunction = CAMediaTimingFunction(name: .linear)
        glyph.add(spin, forKey: "transfer-running")
    }
    private func stopMotion() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyph.removeAnimation(forKey: "transfer-running"); glyph.transform = CATransform3DIdentity
        CATransaction.commit()
    }
}
