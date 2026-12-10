import AppKit

/// Drawn controls need color interpolation: animating the backing layer cannot
/// interpolate colors painted inside draw(_:).
final class ControlColorMotion {
    enum ColorSpace { case sRGB, oklab }
    private weak var owner: NSView?
    private var start: [NSColor] = [], target: [NSColor] = []
    private var began: TimeInterval = 0
    private var timer: Timer?
    private let duration: TimeInterval
    private let interpolationSpaces: [ColorSpace]
    private var targetSpaces: [ColorSpace] = [], runningSpaces: [ColorSpace] = []
    private let clock: () -> TimeInterval
    private let reducedMotionPolicy: ViewEntrance.ReducedMotionPolicy
    private var suppressesMotion: Bool { ViewEntrance.reduceMotion && reducedMotionPolicy == .suppress }
    var onUpdate: (() -> Void)?
    private(set) var isAnimating = false
    init(in owner:NSView, duration:TimeInterval = 0.16,
         reducedMotion:ViewEntrance.ReducedMotionPolicy = .suppress,
         interpolationSpaces:[ColorSpace] = [],
         clock:@escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.owner = owner; self.duration = max(0.001,duration); reducedMotionPolicy = reducedMotion
        self.interpolationSpaces = interpolationSpaces; self.clock = clock
    }
    deinit { timer?.invalidate() }
    var colors: [NSColor] {
        guard isAnimating else { return target }
        let progress = min(1,max(0,(clock()-began)/duration))
        func cubic(_ t:Double,_ a:Double,_ b:Double) -> Double { 3*(1-t)*(1-t)*t*a+3*(1-t)*t*t*b+t*t*t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<16 { let t = (lo+hi)/2; if cubic(t,0.25,0.25)<progress { lo = t } else { hi = t } }
        let f = progress <= 0 ? 0 : progress >= 1 ? 1 : CGFloat(cubic((lo+hi)/2,0.1,1))
        return zip(start,target).enumerated().map { index,pair in
            Self.interpolate(pair.0,pair.1,fraction:f,
                             space:index < runningSpaces.count ? runningSpaces[index]:.sRGB)
        }
    }
    static func interpolate(_ first:NSColor,_ last:NSColor,fraction:CGFloat,space:ColorSpace) -> NSColor {
        guard let a = first.usingColorSpace(.sRGB), let b = last.usingColorSpace(.sRGB) else { return last }
        if fraction <= 0 { return a }
        if fraction >= 1 { return b }
        let f = fraction,alpha = a.alphaComponent+(b.alphaComponent-a.alphaComponent)*f
        guard alpha > 0 else { return b.withAlphaComponent(0) }
        func mix(_ x:CGFloat,_ y:CGFloat) -> CGFloat { (x*a.alphaComponent*(1-f)+y*b.alphaComponent*f)/alpha }
        switch space {
        case .sRGB:
            return NSColor(srgbRed:mix(a.redComponent,b.redComponent),green:mix(a.greenComponent,b.greenComponent),
                           blue:mix(a.blueComponent,b.blueComponent),alpha:alpha)
        case .oklab:
            // Modern CSS color endpoints interpolate in Oklab even when a
            // color-mix itself was evaluated in sRGB. Keep legacy slots sRGB.
            func lab(_ c:NSColor) -> (CGFloat,CGFloat,CGFloat) {
                func linear(_ x:CGFloat) -> CGFloat {
                    abs(x) <= 0.04045 ? x/12.92 : CGFloat(copysign(pow((Double(abs(x))+0.055)/1.055,2.4),Double(x)))
                }
                let r=linear(c.redComponent),g=linear(c.greenComponent),b=linear(c.blueComponent)
                let l=CGFloat(cbrt(Double(0.4122214708*r+0.5363325363*g+0.0514459929*b)))
                let m=CGFloat(cbrt(Double(0.2119034982*r+0.6806995451*g+0.1073969566*b)))
                let s=CGFloat(cbrt(Double(0.0883024619*r+0.2817188376*g+0.6299787005*b)))
                return (0.2104542553*l+0.7936177850*m-0.0040720468*s,
                        1.9779984951*l-2.4285922050*m+0.4505937099*s,
                        0.0259040371*l+0.7827717662*m-0.8086757660*s)
            }
            let first=lab(a),last=lab(b)
            let light=mix(first.0,last.0),aa=mix(first.1,last.1),bb=mix(first.2,last.2)
            let l=light+0.3963377774*aa+0.2158037573*bb
            let m=light-0.1055613458*aa-0.0638541728*bb
            let s=light-0.0894841775*aa-1.2914855480*bb
            func encoded(_ x:CGFloat) -> CGFloat {
                abs(x) <= 0.0031308 ? x*12.92 : CGFloat(copysign(1.055*pow(Double(abs(x)),1/2.4)-0.055,Double(x)))
            }
            return NSColor(srgbRed:encoded(4.0767416621*l*l*l-3.3077115913*m*m*m+0.2309699292*s*s*s),
                           green:encoded(-1.2684380046*l*l*l+2.6097574011*m*m*m-0.3413193965*s*s*s),
                           blue:encoded(-0.0041960863*l*l*l-0.7034186147*m*m*m+1.7076147010*s*s*s),alpha:alpha)
        }
    }
    func set(_ colors:[NSColor], animated:Bool, interpolationSpaces:[ColorSpace]? = nil) {
        let resolved = colors.map { $0.usingColorSpace(.sRGB) ?? $0 }
        let requested = interpolationSpaces ?? self.interpolationSpaces
        let spaces = resolved.indices.map { $0 < requested.count ? requested[$0] : .sRGB }
        if resolved == target {
            targetSpaces = spaces
            if isAnimating && (!animated || suppressesMotion) { finish() }
            return
        }
        let current = self.colors
        // A modern endpoint makes this transition modern. Interrupted modern
        // interpolation stays modern until it settles at a legacy endpoint.
        let sourceSpaces = isAnimating && clock()-began < duration ? runningSpaces : targetSpaces
        timer?.invalidate(); timer = nil; target = resolved
        targetSpaces = spaces
        guard animated, !suppressesMotion, let owner, owner.window?.isVisible == true,
              !owner.isHiddenOrHasHiddenAncestor, current.count == resolved.count else { finish(); return }
        runningSpaces = spaces.enumerated().map { index,space in
            space == .oklab || (index < sourceSpaces.count && sourceSpaces[index] == .oklab) ? .oklab : .sRGB
        }
        start = current; began = clock(); isAnimating = true
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] _ in
            guard let self else { return }
            guard let owner = self.owner, owner.window?.isVisible == true, !owner.isHiddenOrHasHiddenAncestor,
                  !self.suppressesMotion, self.clock()-self.began < self.duration else { self.finish(); return }
            owner.needsDisplay = true; self.onUpdate?()
        }
        self.timer = timer; RunLoop.main.add(timer,forMode:.common); owner.needsDisplay = true
    }
    private func finish() {
        timer?.invalidate(); timer = nil; isAnimating = false; start = target
        owner?.needsDisplay = true; onUpdate?()
    }
}
