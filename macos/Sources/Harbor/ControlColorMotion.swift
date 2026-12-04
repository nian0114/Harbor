import AppKit

/// Drawn controls need color interpolation: animating the backing layer cannot
/// interpolate colors painted inside draw(_:).
final class ControlColorMotion {
    private weak var owner: NSView?
    private var start: [NSColor] = [], target: [NSColor] = []
    private var began: TimeInterval = 0
    private var timer: Timer?
    private let duration: TimeInterval
    private let reducedMotionPolicy: ViewEntrance.ReducedMotionPolicy
    private var suppressesMotion: Bool { ViewEntrance.reduceMotion && reducedMotionPolicy == .suppress }
    var onUpdate: (() -> Void)?
    private(set) var isAnimating = false
    init(in owner:NSView, duration:TimeInterval = 0.16,
         reducedMotion:ViewEntrance.ReducedMotionPolicy = .suppress) {
        self.owner = owner; self.duration = max(0.001,duration); reducedMotionPolicy = reducedMotion
    }
    deinit { timer?.invalidate() }
    var colors: [NSColor] {
        guard isAnimating else { return target }
        let progress = min(1,max(0,(ProcessInfo.processInfo.systemUptime-began)/duration))
        func cubic(_ t:Double,_ a:Double,_ b:Double) -> Double { 3*(1-t)*(1-t)*t*a+3*(1-t)*t*t*b+t*t*t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<16 { let t = (lo+hi)/2; if cubic(t,0.25,0.25)<progress { lo = t } else { hi = t } }
        let f = CGFloat(cubic((lo+hi)/2,0.1,1))
        return zip(start,target).map { first,last in
            guard let a = first.usingColorSpace(.sRGB), let b = last.usingColorSpace(.sRGB) else { return last }
            let alpha = a.alphaComponent+(b.alphaComponent-a.alphaComponent)*f
            guard alpha > 0 else { return b.withAlphaComponent(0) }
            func mix(_ x:CGFloat,_ y:CGFloat) -> CGFloat { (x*a.alphaComponent*(1-f)+y*b.alphaComponent*f)/alpha }
            return NSColor(srgbRed:mix(a.redComponent,b.redComponent),green:mix(a.greenComponent,b.greenComponent),
                blue:mix(a.blueComponent,b.blueComponent),alpha:alpha)
        }
    }
    func set(_ colors:[NSColor], animated:Bool) {
        let resolved = colors.map { $0.usingColorSpace(.sRGB) ?? $0 }
        if resolved == target {
            if !animated || suppressesMotion { finish() }
            return
        }
        let current = self.colors
        timer?.invalidate(); timer = nil; target = resolved
        guard animated, !suppressesMotion, let owner, owner.window?.isVisible == true,
              !owner.isHiddenOrHasHiddenAncestor, current.count == resolved.count else { finish(); return }
        start = current; began = ProcessInfo.processInfo.systemUptime; isAnimating = true
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] _ in
            guard let self else { return }
            guard let owner = self.owner, owner.window?.isVisible == true, !owner.isHiddenOrHasHiddenAncestor,
                  !self.suppressesMotion, ProcessInfo.processInfo.systemUptime-self.began < self.duration else { self.finish(); return }
            owner.needsDisplay = true; self.onUpdate?()
        }
        self.timer = timer; RunLoop.main.add(timer,forMode:.common); owner.needsDisplay = true
    }
    private func finish() {
        timer?.invalidate(); timer = nil; isAnimating = false; start = target
        owner?.needsDisplay = true; onUpdate?()
    }
}
