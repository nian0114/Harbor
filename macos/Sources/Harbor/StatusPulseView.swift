import AppKit
import HarborKit

/// A status-only opacity cycle. Repainting metadata must not restart its clock.
/// Hidden/detached views stop. Reduced-motion suppression is selected per role.
class StatusPulseView: NSView {
    static let animationKey = "status-pulse"
    let period: TimeInterval
    var pulsing = false { didSet { refreshMotion() } }
    private let reduceMotion: () -> Bool
    private let reducedMotionPolicy: ViewEntrance.ReducedMotionPolicy
    private var motionObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private var visibilityObserver: NSKeyValueObservation?

    init(period: TimeInterval, reducedMotion: ViewEntrance.ReducedMotionPolicy = .suppress, reduceMotion: @escaping () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }) {
        self.period = period; self.reduceMotion = reduceMotion; reducedMotionPolicy = reducedMotion
        super.init(frame: .zero)
        wantsLayer = true
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refreshMotion() }
    }
    required init?(coder: NSCoder) { nil }
    deinit {
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers = []
        visibilityObserver = nil
        if let window {
            visibilityObserver = window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
                self?.refreshMotion()
            }
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                queue: .main) { [weak self] _ in self?.refreshMotion() })
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window,
                queue: .main) { [weak self] _ in self?.stopMotion() })
        }
        refreshMotion()
    }
    override func viewDidHide() { super.viewDidHide(); refreshMotion() }
    override func viewDidUnhide() { super.viewDidUnhide(); refreshMotion() }

    func refreshMotion() {
        guard pulsing, reducedMotionPolicy == .preserve || !reduceMotion(), !isHiddenOrHasHiddenAncestor,
              let window, window.isVisible, !window.isMiniaturized else {
            stopMotion(); return
        }
        guard let layer, layer.animation(forKey: Self.animationKey) == nil else { return }
        let pulse = makeAnimation()
        pulse.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.add(pulse, forKey: Self.animationKey)
    }
    func makeAnimation() -> CAAnimation {
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [1, 0.45, 1]; pulse.keyTimes = [0, 0.5, 1]
        pulse.duration = period; pulse.repeatCount = .infinity
        // CSS `ease`, applied independently between the 0/50/100% keyframes.
        let ease = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        pulse.timingFunctions = [ease, ease]
        return pulse
    }
    private func stopMotion() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: Self.animationKey)
        layer?.opacity = 1
        CATransaction.commit()
    }
}

final class SharingStatusDot: StatusPulseView {
    init(reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        super.init(period: 1.6, reducedMotion: .preserve, reduceMotion: reduceMotion)
        layer?.hbBgResolver = { [weak self] in
            self?.needsDisplay = true
            return NSColor.clear.cgColor
        }
        layer?.cornerRadius = 4
        // Let AppKit own its backing-layer shadow so mounting/layout cannot
        // clear it. Re-resolve the actual application accent on theme changes.
        hbShadowResolver = {
            let glow = NSShadow(); glow.shadowColor = Theme.blue.color
            glow.shadowBlurRadius = 3 // CSS blur6 uses Gaussian radius3.
            glow.shadowOffset = .zero
            return glow
        }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        Theme.blue.color.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// Clip scrolling status dots at the same viewport as TabStrip's custom art.
final class SharingDotsOverlay: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.masksToBounds = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
