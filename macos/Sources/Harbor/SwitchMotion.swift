import AppKit
import HarborKit

/// Prototype 565f778: shared blue tactile rendering; never invokes business actions.
final class SwitchMotion {
    private weak var owner: NSView?
    private let track = CAGradientLayer(), knob = CAGradientLayer()
    private let inset = CAGradientLayer(), halo = CAShapeLayer(), contact = CALayer(), highlight = CAShapeLayer()
    private let reduceMotion: () -> Bool
    private var on = false, hovered = false, pressed = false, enabled = true, focused = false
    private var bounds = NSRect.zero
    private var motionObserver: NSObjectProtocol?, closeObserver: NSObjectProtocol?
    private var visibilityObserver: NSKeyValueObservation?

    init(in owner: NSView, reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.owner = owner; self.reduceMotion = reduceMotion
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.name = "switch-track"; track.cornerRadius = 10; track.borderWidth = 1
        knob.name = "switch-knob"; knob.cornerRadius = 8
        for gradient in [track, knob, inset] {
            gradient.startPoint = CGPoint(x:0.5,y:1); gradient.endPoint = CGPoint(x:0.5,y:0)
        }
        track.addSublayer(inset); track.addSublayer(halo)
        halo.fillColor = NSColor.clear.cgColor; halo.lineWidth = 3
        knob.shadowColor = Self.color(0x0f172a,0.22); knob.shadowOpacity = 1
        knob.shadowRadius = 1.5; knob.shadowOffset = CGSize(width:0,height:-1.5)
        contact.shadowColor = Self.color(0x0f172a,0.12); contact.shadowOpacity = 1
        contact.shadowRadius = 0.5; contact.shadowOffset = CGSize(width:0,height:-0.5)
        knob.addSublayer(contact); knob.addSublayer(highlight)
        highlight.strokeColor = NSColor.white.cgColor; highlight.fillColor = nil; highlight.lineWidth = 1
        owner.layer?.addSublayer(track); owner.layer?.addSublayer(knob)
        CATransaction.commit()
        owner.layer?.hbBgResolver = { [weak self] in self?.render(animated:false); return NSColor.clear.cgColor }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main
        ) { [weak self] _ in if self?.reduceMotion() == true { self?.finish() } }
    }
    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        Theme.RGBA(hex).color.withAlphaComponent(alpha).cgColor
    }
    deinit {
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }
    func update(on:Bool, hovered:Bool = false, pressed:Bool = false, enabled:Bool = true, focused:Bool = false, animated:Bool) {
        self.on = on; self.hovered = hovered; self.pressed = pressed; self.enabled = enabled; self.focused = focused
        render(animated:animated)
    }
    func layout() { if owner?.bounds != bounds { finish() } }
    func finish() { render(animated:false) }
    func windowChanged() {
        visibilityObserver = nil
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        if let window = owner?.window {
            visibilityObserver = window.observe(\.isVisible,options:[.new]) { [weak self] window,_ in
                if !window.isVisible { self?.finish() }
            }
            closeObserver = NotificationCenter.default.addObserver(
                forName:NSWindow.willCloseNotification,object:window,queue:.main
            ) { [weak self] _ in self?.finish() }
        }
        finish()
    }
    private func render(animated:Bool) {
        guard let owner else { return }
        let shouldAnimate = animated && !reduceMotion() && !owner.isHiddenOrHasHiddenAncestor && owner.window?.isVisible == true
        // Retarget each property from its current presentation, including a
        // stretched thumb, so rapid clicks and hover reversals remain continuous.
        let oldTrack = track.presentation() ?? track, oldKnob = knob.presentation() ?? knob
        let oldColors = oldTrack.colors, oldPosition = oldKnob.position.x, oldWidth = oldKnob.bounds.width
        let oldShadow = oldTrack.shadowColor, oldShadowOpacity = oldTrack.shadowOpacity
        let oldShadowRadius = oldTrack.shadowRadius, oldShadowOffset = oldTrack.shadowOffset
        let oldBorder = oldTrack.borderColor, oldInset = (inset.presentation() ?? inset).colors
        let oldThumbPath = oldKnob.shadowPath, oldContactPath = (contact.presentation() ?? contact).shadowPath
        let oldHighlightPath = (highlight.presentation() ?? highlight).path
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for layer in [track as CALayer, knob, inset, halo, contact, highlight] { layer.removeAllAnimations() }
        bounds = owner.bounds
        let frame = CGRect(x:bounds.midX-19,y:bounds.midY-10,width:38,height:20)
        track.frame = frame
        let over = hovered && enabled
        if let skin=Theme.resolvedAppTheme {
            let accent=skin.color("blue"),hover=skin.color("primaryHover")
            let mixed=Theme.RGBA(r:accent.r*0.86+0.14,g:accent.g*0.86+0.14,b:accent.b*0.86+0.14)
            track.colors=on ? [(over ? accent : mixed).color.cgColor,(over ? hover : accent).color.cgColor]
                : [skin.color(over ? "switch-off-hover-top" : "switch-off-top").color.cgColor,
                   skin.color(over ? "switch-off-hover-bottom" : "switch-off-bottom").color.cgColor]
            track.borderColor=on || focused ? skin.color("accentBorder").color.cgColor : Self.color(0,0.06)
            track.shadowColor=skin.color("accent-glow").color.cgColor
        } else {
            track.colors = on ? [Self.color(over ? 0x4b94ff : 0x3c8aff),Self.color(over ? 0x1f68e0 : 0x2470eb)]
                : [Self.color(over ? 0xc0cad8 : 0xcdd5e0),Self.color(over ? 0xcfd8e4 : 0xdbe2eb)]
            track.borderColor = focused && enabled ? Self.color(0x1044a2,0.25) : on ? Self.color(0x1044a2,0.28) : Self.color(0x0f172a,0.06)
            track.shadowColor=Self.color(0x2f7cf6,0.22)
        }
        track.shadowOpacity = on && !focused ? 1 : 0
        track.shadowRadius = 1.5; track.shadowOffset = CGSize(width:0,height:-1)
        track.shadowPath = CGPath(roundedRect:track.bounds,cornerWidth:10,cornerHeight:10,transform:nil)
        // The inset shadow is clipped to the rounded track, without clipping its halo.
        inset.frame = track.bounds
        inset.colors = [Self.color(on ? 0xffffff : 0x0f172a,focused ? 0 : on ? 0.24 : 0.14),Self.color(0x0f172a,0),Self.color(0x0f172a,0)]
        inset.locations = [0,0.15,1]
        let mask = CAShapeLayer(); mask.path = CGPath(roundedRect:inset.bounds,cornerWidth:10,cornerHeight:10,transform:nil); inset.mask = mask
        halo.path = CGPath(roundedRect:track.bounds.insetBy(dx:-1.5,dy:-1.5),cornerWidth:11.5,cornerHeight:11.5,transform:nil)
        halo.strokeColor = Theme.resolvedAppTheme?.color("accentRing").color.cgColor ?? Self.color(0x2f7cf6,0.24); halo.isHidden = !focused || !enabled
        let width: CGFloat = pressed && enabled ? 20 : 16
        let x: CGFloat = on ? 36-width : 2
        knob.anchorPoint = CGPoint(x:0,y:0.5)
        knob.bounds = CGRect(x:0,y:0,width:width,height:16)
        knob.position = CGPoint(x:frame.minX+x,y:frame.midY)
        knob.colors = [Self.color(0xffffff),Self.color(0xf3f6fa)]
        contact.frame = knob.bounds
        contact.shadowPath = CGPath(roundedRect:knob.bounds,cornerWidth:8,cornerHeight:8,transform:nil)
        knob.shadowPath = contact.shadowPath
        let arc = CGMutablePath(); arc.addRoundedRect(in:knob.bounds.insetBy(dx:0.5,dy:0.5),cornerWidth:7.5,cornerHeight:7.5)
        highlight.frame = knob.bounds; highlight.path = arc
        // Only the upper inner edge is highlighted.
        let highlightMask = CALayer(); highlightMask.backgroundColor = NSColor.white.cgColor
        highlightMask.frame = CGRect(x:0,y:15,width:width,height:1); highlight.mask = highlightMask
        track.opacity = enabled ? 1 : 0.5; knob.opacity = enabled ? 1 : 0.5
        if shouldAnimate {
            func add(_ layer:CALayer,_ path:String,_ from:Any?,_ to:Any?,_ duration:Double,_ key:String,_ spring:Bool = false) {
                let animation = CABasicAnimation(keyPath:path)
                animation.fromValue = from; animation.toValue = to; animation.duration = duration
                animation.timingFunction = spring ? CAMediaTimingFunction(controlPoints:0.34,1.32,0.64,1) : CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                layer.add(animation,forKey:key)
            }
            add(track,"colors",oldColors,track.colors,0.22,"switch-color")
            add(track,"borderColor",oldBorder,track.borderColor,0.22,"switch-border")
            add(inset,"colors",oldInset,inset.colors,0.22,"switch-inset")
            add(track,"shadowColor",oldShadow,track.shadowColor,0.22,"switch-shadow-color")
            add(track,"shadowOpacity",oldShadowOpacity,track.shadowOpacity,0.22,"switch-shadow-opacity")
            add(track,"shadowRadius",oldShadowRadius,track.shadowRadius,0.22,"switch-shadow-radius")
            add(track,"shadowOffset",NSValue(size:oldShadowOffset),NSValue(size:track.shadowOffset),0.22,"switch-shadow-offset")
            add(knob,"position.x",oldPosition,knob.position.x,0.24,"switch-position",true)
            add(knob,"bounds.size.width",oldWidth,width,0.16,"switch-width")
            add(knob,"shadowPath",oldThumbPath,knob.shadowPath,0.16,"switch-thumb-shadow-shape")
            add(contact,"shadowPath",oldContactPath,contact.shadowPath,0.16,"switch-contact-shadow-shape")
            add(highlight,"path",oldHighlightPath,highlight.path,0.16,"switch-highlight-shape")
        }
        CATransaction.commit()
    }
}
