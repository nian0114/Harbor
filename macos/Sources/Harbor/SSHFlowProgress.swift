import AppKit
import QuartzCore
import HarborKit

/// Stable node keys retain their views while the real handshake inserts stages.
/// FLIP changes presentation translation only: AppKit hit geometry stays final.
final class SSHOnboardingProgress: NSView {
    struct Node: Equatable {
        let key: String
        var icon: String
        var done = false
        var pulse = false
        var title = ""
    }
    private(set) var nodes: [NSView] = []
    private(set) var model: [Node] = []
    private(set) var current: Int?
    private(set) var fraction: CGFloat = 0
    private let track = CALayer(), fill = CAGradientLayer(), shimmer = CAGradientLayer()
    private var keyed: [String: SSHStepNode] = [:]
    private var failed = false, working = false, fresh = Set<String>()
    private var animateCompletion = false, stopped = false
    override var isFlipped: Bool { true }
    init() {
        super.init(frame:.zero); wantsLayer = true; layer?.masksToBounds = false
        if #available(macOS 14, *) { clipsToBounds = false }
        track.cornerRadius = 3; track.masksToBounds = true
        fill.cornerRadius = 3; fill.masksToBounds = true
        fill.startPoint = CGPoint(x:0,y:0.5); fill.endPoint = CGPoint(x:1,y:0.5)
        shimmer.colors = [NSColor.white.withAlphaComponent(0).cgColor,NSColor.white.withAlphaComponent(0.55).cgColor,NSColor.white.withAlphaComponent(0).cgColor]
        shimmer.startPoint = CGPoint(x:0,y:0.5); shimmer.endPoint = CGPoint(x:1,y:0.5)
        layer?.addSublayer(track); track.addSublayer(fill); fill.addSublayer(shimmer)
        setAccessibilityIdentifier("ssh-onboarding-progress")
        layer?.hbBgResolver = { [weak self] in self?.needsLayout=true;return NSColor.clear.cgColor }
    }
    required init?(coder:NSCoder) { nil }
    func update(_ model: [Node], fraction: CGFloat, failed: Bool, working: Bool, complete: Bool = false) {
        guard self.model != model || self.fraction != fraction || self.failed != failed || self.working != working || complete else { return }
        stopped = false
        self.model = model; self.fraction = min(1,max(0,fraction)); self.failed = failed; self.working = working
        current = model.lastIndex { $0.done || $0.pulse }; animateCompletion = complete
        let keys = Set(model.map(\.key))
        for key in Array(keyed.keys) where !keys.contains(key) { keyed.removeValue(forKey:key)?.removeFromSuperview() }
        fresh = []
        for item in model where keyed[item.key] == nil {
            let node = SSHStepNode(); keyed[item.key] = node; addSubview(node); fresh.insert(item.key)
            node.setAccessibilityIdentifier("ssh-onboarding-node-"+item.key)
        }
        nodes = model.compactMap { keyed[$0.key] }
        needsLayout = true
    }
    private var canAnimate: Bool { !stopped && window?.isVisible == true && !isHiddenOrHasHiddenAncestor && !ViewEntrance.reduceMotion }
    override func layout() {
        super.layout()
        let animate = canAnimate
        let oldWidth = fill.presentation()?.bounds.width ?? fill.bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.frame = CGRect(x:15,y:16.5,width:max(0,bounds.width-30),height:3)
        track.backgroundColor = (failed ? Theme.c("red-soft").color : (Theme.appThemeID == nil ? Theme.RGBA(0x5a6375) : Theme.c("stepperTrack")).color).cgColor
        let oldColors = fill.presentation()?.colors ?? fill.colors
        fill.anchorPoint = CGPoint(x:0,y:0.5); fill.position = CGPoint(x:0,y:1.5)
        fill.bounds = CGRect(x:0,y:0,width:track.bounds.width*fraction,height:3)
        fill.colors = failed ? [Theme.RGBA(0xdc3b42).color.cgColor,Theme.red.color.cgColor]
            : [Theme.primaryHover.color.cgColor,Theme.blue.color.cgColor]
        shimmer.frame = CGRect(x:0,y:0,width:fill.bounds.width,height:3)
        CATransaction.commit()
        if animate, abs(oldWidth-fill.bounds.width)>0.5 {
            let change = CABasicAnimation(keyPath:"bounds.size.width"); change.fromValue = oldWidth; change.toValue = fill.bounds.width
            change.duration = 0.42; change.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
            ViewEntrance.add(change,to:fill,key:"ssh-step-fill",owner:self)
        }
        if animate, let oldColors {
            let color = CABasicAnimation(keyPath:"colors"); color.fromValue = oldColors; color.toValue = fill.colors
            color.duration = 0.28; color.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(color,to:fill,key:"ssh-step-fill-color",owner:self)
        }
        for (index,item) in model.enumerated() {
            guard let node = keyed[item.key] else { continue }
            let old = node.layer?.presentation()?.frame.midX ?? node.frame.midX
            let frame = NSRect(x:CGFloat(index)*max(0,bounds.width-28)/CGFloat(max(1,model.count-1)),y:4,width:28,height:28)
            let isFresh = fresh.contains(item.key)
            node.frame = frame; node.configure(item,failed:failed,index:index,animate:animate)
            if animate, !isFresh, abs(old-frame.midX)>0.5, let layer = node.layer {
                let flip = CABasicAnimation(keyPath:"transform.translation.x"); flip.fromValue = old-frame.midX; flip.toValue = 0
                flip.duration = 0.30; flip.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
                ViewEntrance.add(flip,to:layer,key:"ssh-step-flip",owner:self)
            }
            if isFresh || (animateCompletion && item.key == "term") {
                ViewEntrance.show(node,duration:0.32,scale:0.45,key:"ssh-step-pop",timingFunction:CAMediaTimingFunction(controlPoints:0.34,1.56,0.64,1))
            }
        }
        fresh.removeAll(); animateCompletion = false
        updateWorking()
    }
    private func updateWorking() {
        shimmer.isHidden = !working
        if working && canAnimate {
            if shimmer.animation(forKey:"ssh-step-shimmer") == nil {
                let a = CABasicAnimation(keyPath:"transform.translation.x"); a.fromValue = -fill.bounds.width; a.toValue = fill.bounds.width
                a.duration = 1.15; a.repeatCount = .infinity; a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                ViewEntrance.add(a,to:shimmer,key:"ssh-step-shimmer",owner:self)
            }
        } else { shimmer.removeAnimation(forKey:"ssh-step-shimmer") }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { ViewEntrance.cancel(in:self) }; needsLayout = true }
    override func viewDidUnhide() { super.viewDidUnhide(); needsLayout = true }
    override func viewDidHide() { super.viewDidHide(); ViewEntrance.cancel(in:self) }
    func stop() { stopped = true; working = false; ViewEntrance.cancel(in:self) }
}

private final class SSHStepNode: ScopedToolTipView {
    private let icon = NSImageView(), ring = CAShapeLayer(), orbit = CAShapeLayer(), surface = CALayer()
    private let pulseRing = CAShapeLayer(), pulseHalo = CAShapeLayer(), orbitRight = CAShapeLayer()
    private let insetHighlight = CAShapeLayer(), highlightClip = CAShapeLayer()
    private var wasFailed = false, wasLit = false, wasPulse = false
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true; layer?.masksToBounds = false
        if #available(macOS 14, *) { clipsToBounds = false }
        surface.cornerRadius = 14
        surface.name = "ssh-step-surface"
        insetHighlight.name = "ssh-step-inset-highlight"
        insetHighlight.fillRule = .evenOdd; insetHighlight.fillColor = NSColor.white.cgColor
        insetHighlight.mask = highlightClip; surface.addSublayer(insetHighlight)
        ring.name = "ssh-step-error-halo"; ring.fillColor = nil; ring.lineWidth = 6
        pulseRing.name = "ssh-step-pulse-ring"; pulseRing.fillColor = nil; pulseRing.lineWidth = 1.5
        pulseHalo.name = "ssh-step-pulse-halo"
        orbit.name = "ssh-step-orbit"; orbit.fillColor = nil; orbit.lineWidth = 2
        orbitRight.name = "ssh-step-orbit-right"; orbitRight.fillColor = nil; orbitRight.lineWidth = 2
        orbit.addSublayer(orbitRight)
        layer?.addSublayer(pulseHalo); layer?.addSublayer(ring); layer?.addSublayer(pulseRing)
        layer?.addSublayer(orbit); layer?.addSublayer(surface); addSubview(icon)
        icon.setAccessibilityElement(false)
    }
    convenience init() { self.init(frame:.zero) }
    required init?(coder:NSCoder) { nil }
    func configure(_ model:SSHOnboardingProgress.Node,failed:Bool,index:Int,animate:Bool) {
        toolTip = model.title.isEmpty ? nil : model.title
        setAccessibilityElement(!model.title.isEmpty)
        setAccessibilityRole(.image)
        setAccessibilityLabel(model.title)
        let oldSurface = surface.presentation() ?? surface, oldRing = ring.presentation() ?? ring
        let oldColor = oldSurface.backgroundColor, oldShadowColor = oldSurface.shadowColor
        let oldShadowOpacity = oldSurface.shadowOpacity, oldShadowRadius = oldSurface.shadowRadius
        let oldRingColor = oldRing.strokeColor, oldRingOpacity = oldRing.opacity
        let oldHighlightOpacity = (insetHighlight.presentation() ?? insetHighlight).opacity
        let lit = model.done || model.pulse
        let pulsing = model.pulse && !failed
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.transform = CATransform3DIdentity
        surface.frame = bounds; surface.backgroundColor = (failed ? Theme.red : lit ? Theme.blue : (Theme.appThemeID == nil ? Theme.RGBA(0x555e70) : Theme.c("pending"))).color.cgColor
        // CSS inset 0 1px 0 white is the upper inner crescent, not a
        // translucent outline around the whole node. Layer Y points upward.
        insetHighlight.frame = bounds; highlightClip.frame = bounds
        let circle = CGPath(ellipseIn:bounds,transform:nil)
        let highlight = CGMutablePath(); highlight.addPath(circle)
        highlight.addEllipse(in:bounds.offsetBy(dx:0,dy:-1))
        insetHighlight.path = highlight; highlightClip.path = circle
        insetHighlight.opacity = failed ? 0 : lit ? 0.24 : 0.14
        surface.shadowColor = (failed ? Theme.RGBA(0xe5484d,0.3) : Theme.c("accent-glow")).color.cgColor
        surface.shadowOpacity = failed || lit ? 1 : 0
        surface.shadowRadius = failed ? 4 : pulsing ? 5 : 3
        // CSS casts 2px downward; this node's nonflipped layer has Y upward.
        surface.shadowOffset = CGSize(width:0,height:-2)
        // A spread shadow is filled underneath the surface. A 6px stroke
        // centered on its edge leaves exactly the CSS 3px error halo outside.
        ring.frame = bounds; ring.path = CGPath(ellipseIn:bounds,transform:nil)
        ring.strokeColor = Theme.c("red-soft").color.cgColor
        ring.opacity = failed ? 1 : 0
        pulseHalo.frame = bounds; pulseHalo.path = CGPath(ellipseIn:bounds.insetBy(dx:-4,dy:-4),transform:nil)
        pulseHalo.fillColor = Theme.c("accent-ring").color.cgColor; pulseHalo.isHidden = !pulsing
        pulseRing.frame = bounds; pulseRing.path = CGPath(ellipseIn:bounds.insetBy(dx:-2.25,dy:-2.25),transform:nil)
        pulseRing.strokeColor = Theme.c("accent-border").color.cgColor; pulseRing.opacity = 0
        orbit.frame = bounds; orbitRight.frame = bounds
        func arc(_ start:CGFloat,_ end:CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addArc(center:CGPoint(x:bounds.midX,y:bounds.midY),radius:bounds.width/2+4,
                        startAngle:start,endAngle:end,clockwise:false)
            return path
        }
        orbit.path = arc(.pi/4,3 * .pi/4); orbitRight.path = arc(-.pi/4,.pi/4)
        orbit.strokeColor = Theme.blue.color.cgColor
        orbitRight.strokeColor = Theme.c("accent-border").color.cgColor
        // Reduced motion stops rotation, retaining the static border arcs.
        orbit.isHidden = !pulsing
        icon.image = hbIcon(model.icon,size:15,tint:.white); icon.frame = NSRect(x:6.5,y:6.5,width:15,height:15)
        CATransaction.commit()
        if pulsing && animate {
            if orbit.animation(forKey:"ssh-step-orbit") == nil {
                let turn = CABasicAnimation(keyPath:"transform.rotation.z"); turn.fromValue = 0; turn.toValue = Double.pi*2; turn.duration = 0.85; turn.repeatCount = .infinity
                ViewEntrance.add(turn,to:orbit,key:"ssh-step-orbit",owner:self)
                let grow = CABasicAnimation(keyPath:"transform"); grow.fromValue = CATransform3DIdentity; grow.toValue = ViewEntrance.transform(for:pulseRing,scale:1.75)
                let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = 0.55; fade.toValue = 0
                let pulse = CAAnimationGroup(); pulse.animations = [grow,fade]; pulse.duration = 1.5; pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
                ViewEntrance.add(pulse,to:pulseRing,key:"ssh-step-ring",owner:self)
            }
        } else { orbit.removeAnimation(forKey:"ssh-step-orbit"); pulseRing.removeAnimation(forKey:"ssh-step-ring") }
        if animate, oldColor != nil, failed != wasFailed || lit != wasLit || model.pulse != wasPulse {
            // The complete error style waits for its node, not just the fill.
            // Capture presentation values above before cancelling the live pulse.
            let delay = failed ? Double(index)*0.045 : 0
            func transition(_ values:[(String,Any?,Any?)],on layer:CALayer,key:String) {
                let style = CAAnimationGroup()
                style.animations = values.map { keyPath,from,to in
                    let value = CABasicAnimation(keyPath:keyPath); value.fromValue = from; value.toValue = to
                    value.duration = 0.28; value.timingFunction = CAMediaTimingFunction(name:.linear)
                    return value
                }
                style.duration = 0.28; style.beginTime = delay; style.fillMode = .backwards
                style.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                let delayed = CAAnimationGroup(); delayed.animations = [style]
                delayed.duration = 0.28+delay; delayed.fillMode = .backwards
                ViewEntrance.add(delayed,to:layer,key:key,owner:self)
            }
            transition([("backgroundColor",oldColor,surface.backgroundColor),
                        ("shadowColor",oldShadowColor,surface.shadowColor),
                        ("shadowOpacity",oldShadowOpacity,surface.shadowOpacity),
                        ("shadowRadius",oldShadowRadius,surface.shadowRadius)],on:surface,key:"ssh-step-color")
            transition([("opacity",oldHighlightOpacity,insetHighlight.opacity)],on:insetHighlight,key:"ssh-step-highlight")
            if failed || wasFailed {
                transition([("strokeColor",oldRingColor,ring.strokeColor),("opacity",oldRingOpacity,ring.opacity)],on:ring,key:"ssh-step-error-ring")
            }
        }
        let scale:CGFloat = model.pulse && !failed ? 1.06 : 1
        if animate, wasPulse != model.pulse {
            let change = CABasicAnimation(keyPath:"sublayerTransform"); change.fromValue = layer?.presentation()?.sublayerTransform ?? layer?.sublayerTransform
            change.toValue = layer.map { ViewEntrance.transform(for:$0,scale:scale) }; change.duration = 0.26
            change.timingFunction = CAMediaTimingFunction(controlPoints:0.34,1.4,0.64,1)
            if let layer { ViewEntrance.add(change,to:layer,key:"ssh-step-scale",owner:self) }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let layer { layer.sublayerTransform = ViewEntrance.transform(for:layer,scale:scale) }
        CATransaction.commit()
        wasFailed = failed; wasLit = lit; wasPulse = model.pulse
    }
}
