import AppKit
import HarborKit

/// Shared visuals for VSwitch/GSwitch; input and persistence remain with each
/// control. The model is always current, while both presentations share a clock.
final class SwitchMotion {
    private weak var owner: NSView?
    private let track = CALayer(), knob = CALayer()
    private let reduceMotion: () -> Bool
    private var on = false, green = true
    private var bounds = NSRect.zero
    private var motionObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?
    private var visibilityObserver: NSKeyValueObservation?

    init(in owner: NSView, reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.owner = owner; self.reduceMotion = reduceMotion
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.name = "switch-track"; track.cornerRadius = 11
        knob.name = "switch-knob"; knob.cornerRadius = 9
        knob.backgroundColor = NSColor.white.cgColor
        knob.shadowColor = NSColor.black.cgColor; knob.shadowOpacity = 0.25
        knob.shadowRadius = 1.5; knob.shadowOffset = CGSize(width: 0, height: -1)
        owner.layer?.addSublayer(track); owner.layer?.addSublayer(knob)
        CATransaction.commit()
        owner.layer?.hbBgResolver = { [weak self] in self?.render(animated: false); return NSColor.clear.cgColor }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                if self?.reduceMotion() == true { self?.render(animated: false) }
            }
    }
    deinit {
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }
    func update(on: Bool, green: Bool, animated: Bool) {
        self.on = on; self.green = green
        render(animated: animated)
    }
    func layout() {
        if owner?.bounds != bounds { render(animated: false) }
    }
    func finish() { render(animated: false) }
    func windowChanged() {
        visibilityObserver = nil
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        if let window = owner?.window {
            visibilityObserver = window.observe(\.isVisible, options: [.new]) { [weak self] window, _ in
                if !window.isVisible { self?.finish() }
            }
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in self?.finish() }
        }
        finish()
    }
    private func render(animated: Bool) {
        guard let owner else { return }
        let fromColor = track.presentation()?.backgroundColor ?? track.backgroundColor
        let fromX = knob.presentation()?.position.x ?? knob.position.x
        let color = (on ? (green ? Theme.green : Theme.blue) : Theme.RGBA(0xcfd6de)).color.cgColor
        let x: CGFloat = on ? 18 : 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.removeAllAnimations(); knob.removeAllAnimations()
        bounds = owner.bounds
        track.frame = bounds; track.backgroundColor = color
        knob.frame = CGRect(x: x, y: 2, width: 18, height: 18)
        if animated, !reduceMotion(), !owner.isHiddenOrHasHiddenAncestor, owner.window?.isVisible == true {
            let ease = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
            let background = CABasicAnimation(keyPath: "backgroundColor")
            background.fromValue = fromColor ?? color; background.toValue = color
            background.duration = 0.18; background.timingFunction = ease
            let position = CABasicAnimation(keyPath: "position.x")
            position.fromValue = fromX; position.toValue = knob.position.x
            position.duration = 0.18; position.timingFunction = ease
            // Both begin at the same transaction commit, after any layout.
            track.add(background, forKey: "switch-color")
            knob.add(position, forKey: "switch-position")
        }
        CATransaction.commit()
    }
}
