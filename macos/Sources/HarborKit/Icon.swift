import Foundation
import CoreGraphics

/// The prototype's SVG fragment subset: paths, rounded rectangles, circles and ellipses.
/// Endpoint arcs use cubic segments of at most 90 degrees; control reflection
/// follows the preceding segment's command family, including implicit repeats.
public struct IconPath {
    public struct Sub {
        public var path: CGPath
        public var fill: Bool
        public var stroke: Bool = true
        public var dash: [CGFloat] = []
        public var dashOffset: CGFloat = 0
        public var strokeWidth: CGFloat?
    }
    public var subs: [Sub] = []
    public init(svgFragment: String) {
        var rest = svgFragment[svgFragment.startIndex...]
        while let lt = rest.firstIndex(of: "<") {
            let gt = rest.index(after: lt)
            guard let end = rest[gt...].firstIndex(of: ">") else { break }
            parseTag(String(rest[gt..<end]))
            rest = rest[rest.index(after: end)...]
        }
    }
    private mutating func parseTag(_ tag: String) {
        func attr(_ name: String) -> String? {
            guard let r = tag.range(of: "(?:^|\\s)" + NSRegularExpression.escapedPattern(for: name) + "=\"", options: .regularExpression) else { return nil }
            let s = r.upperBound
            guard let e = tag[s...].firstIndex(of: "\"") else { return nil }
            return String(tag[s..<e])
        }
        func number(_ name: String, _ fallback: Double = 0) -> Double { attr(name).flatMap(Double.init) ?? fallback }
        let p = CGMutablePath()
        if tag.hasPrefix("rect"), let w = attr("width").flatMap(Double.init),
           let h = attr("height").flatMap(Double.init), w > 0, h > 0 {
            let rx = max(0, number("rx", number("ry")))
            let ry = max(0, number("ry", rx))
            p.addRoundedRect(in: CGRect(x: number("x"), y: number("y"), width: w, height: h),
                             cornerWidth: min(rx, w/2), cornerHeight: min(ry, h/2))
        } else if tag.hasPrefix("circle") || tag.hasPrefix("ellipse") {
            let circle = tag.hasPrefix("circle")
            let rx = number(circle ? "r" : "rx"), ry = circle ? rx : number("ry")
            let cx = number("cx"), cy = number("cy")
            guard cx.isFinite, cy.isFinite, rx.isFinite, ry.isFinite, rx > 0, ry > 0 else { return }
            p.addEllipse(in: CGRect(x: cx-rx, y: cy-ry, width: 2*rx, height: 2*ry))
        } else if tag.hasPrefix("path"), let d = attr("d") {
            Self.parseD(d, into: p)
        } else { return }
        var sub = Sub(path: p.copy()!, fill: attr("fill").map { $0 != "none" } ?? false,
                      stroke: attr("stroke") != "none")
        if let value = attr("stroke-dasharray"), value != "none" {
            let words = value.split { $0.isWhitespace || $0 == "," }
            let values = words.compactMap { Double($0) }
            if values.count == words.count && values.allSatisfy({ $0.isFinite && $0 >= 0 }) && values.contains(where: { $0 > 0 }) {
                sub.dash = values.map { CGFloat($0) }
                if sub.dash.count % 2 == 1 { sub.dash += sub.dash }
            }
        }
        sub.dashOffset = number("stroke-dashoffset")
        if let width = attr("stroke-width").flatMap(Double.init), width.isFinite, width > 0 { sub.strokeWidth = CGFloat(width) }
        subs.append(sub)
    }

    /// Draw in SVG's 24-unit coordinate space; the caller selects tint/transform.
    public func draw(in context: CGContext, strokeWidth: CGFloat = IconMetrics.strokeWidth) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(strokeWidth)
        context.setLineCap(.round); context.setLineJoin(.round)
        for sub in subs {
            if sub.fill { context.addPath(sub.path); context.fillPath() }
            if sub.stroke {
                context.setLineWidth(sub.strokeWidth ?? strokeWidth)
                context.setLineDash(phase: sub.dashOffset, lengths: sub.dash)
                context.addPath(sub.path); context.strokePath()
            }
        }
    }

    private struct Scanner {
        let text: [Character]
        var index = 0
        init(_ text: String) { self.text = Array(text) }
        mutating func skip() {
            while index < text.count && (text[index].isWhitespace || text[index] == ",") { index += 1 }
        }
        mutating func number() -> Double? {
            skip()
            let start = index
            if index < text.count && (text[index] == "-" || text[index] == "+") { index += 1 }
            var digits = 0
            while index < text.count && text[index].isNumber { index += 1; digits += 1 }
            if index < text.count && text[index] == "." {
                index += 1
                while index < text.count && text[index].isNumber { index += 1; digits += 1 }
            }
            guard digits > 0 else { index = start; return nil }
            if index < text.count && (text[index] == "e" || text[index] == "E") {
                index += 1
                if index < text.count && (text[index] == "-" || text[index] == "+") { index += 1 }
                let exponent = index
                while index < text.count && text[index].isNumber { index += 1 }
                guard index > exponent else { return nil }
            }
            guard let value = Double(String(text[start..<index])), value.isFinite else { return nil }
            return value
        }
        mutating func flag() -> Bool? {
            skip()
            guard index < text.count, text[index] == "0" || text[index] == "1" else { return nil }
            defer { index += 1 }
            return text[index] == "1"
        }
        mutating func point(relativeTo origin: CGPoint) -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: origin.x + x, y: origin.y + y)
        }
    }

    static func parseD(_ d: String, into p: CGMutablePath) {
        var scan = Scanner(d)
        var command: Character = " ", previous: Character = " "
        var current = CGPoint.zero, start = CGPoint.zero
        var cubic = CGPoint.zero, quadratic = CGPoint.zero
        while true {
            scan.skip()
            guard scan.index < scan.text.count else { return }
            if scan.text[scan.index].isLetter { command = scan.text[scan.index]; scan.index += 1 }
            let relative = command.isLowercase
            let origin = relative ? current : .zero
            let kind = Character(command.lowercased())
            switch kind {
            case "m":
                guard let end = scan.point(relativeTo: origin) else { return }
                p.move(to: end); current = end; start = end
                command = relative ? "l" : "L"
            case "l":
                guard let end = scan.point(relativeTo: origin) else { return }
                p.addLine(to: end); current = end
            case "h":
                guard let x = scan.number() else { return }
                current.x = origin.x + x; p.addLine(to: current)
            case "v":
                guard let y = scan.number() else { return }
                current.y = origin.y + y; p.addLine(to: current)
            case "c":
                guard let c1 = scan.point(relativeTo: origin), let c2 = scan.point(relativeTo: origin),
                      let end = scan.point(relativeTo: origin) else { return }
                p.addCurve(to: end, control1: c1, control2: c2); current = end; cubic = c2
            case "s":
                guard let c2 = scan.point(relativeTo: origin), let end = scan.point(relativeTo: origin) else { return }
                let c1 = previous == "c" || previous == "s" ? CGPoint(x: 2*current.x-cubic.x, y: 2*current.y-cubic.y) : current
                p.addCurve(to: end, control1: c1, control2: c2); current = end; cubic = c2
            case "q":
                guard let control = scan.point(relativeTo: origin), let end = scan.point(relativeTo: origin) else { return }
                p.addQuadCurve(to: end, control: control); current = end; quadratic = control
            case "t":
                guard let end = scan.point(relativeTo: origin) else { return }
                let control = previous == "q" || previous == "t" ? CGPoint(x: 2*current.x-quadratic.x, y: 2*current.y-quadratic.y) : current
                p.addQuadCurve(to: end, control: control); current = end; quadratic = control
            case "a":
                guard let rx = scan.number(), let ry = scan.number(), let rotation = scan.number(),
                      let large = scan.flag(), let sweep = scan.flag(), let end = scan.point(relativeTo: origin) else { return }
                Self.arc(from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep, into: p)
                current = end
            case "z":
                p.closeSubpath(); current = start
                command = " " // A trailing number after close cannot repeat Z.
            default: return
            }
            previous = kind
        }
    }

    /// SVG endpoint-to-center conversion (SVG 2, implementation notes F.6).
    private static func arc(from start: CGPoint, to end: CGPoint, rx inputX: Double, ry inputY: Double,
                            rotation: Double, large: Bool, sweep: Bool, into path: CGMutablePath) {
        guard start != end else { return }
        var rx = abs(inputX), ry = abs(inputY)
        guard rx > 0 && ry > 0 else { path.addLine(to: end); return }
        let phi = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let co = cos(phi), si = sin(phi)
        let dx = (start.x-end.x)/2, dy = (start.y-end.y)/2
        let x = co*dx + si*dy, y = -si*dx + co*dy
        let scale = x*x/(rx*rx) + y*y/(ry*ry)
        if scale > 1 { let factor = sqrt(scale); rx *= factor; ry *= factor }
        let denominator = rx*rx*y*y + ry*ry*x*x
        guard denominator > 0 && denominator.isFinite else { path.addLine(to: end); return }
        let factor = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, (rx*rx*ry*ry-denominator)/denominator))
        let cx = factor*rx*y/ry, cy = -factor*ry*x/rx
        let center = CGPoint(x: co*cx-si*cy+(start.x+end.x)/2, y: si*cx+co*cy+(start.y+end.y)/2)
        let ux = (x-cx)/rx, uy = (y-cy)/ry, vx = (-x-cx)/rx, vy = (-y-cy)/ry
        let angle = atan2(uy, ux)
        var delta = atan2(ux*vy-uy*vx, ux*vx+uy*vy)
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        let count = max(1, Int(ceil(abs(delta)/(.pi/2))))
        let step = delta/Double(count)
        func point(_ t: Double) -> CGPoint {
            CGPoint(x: center.x+co*rx*cos(t)-si*ry*sin(t), y: center.y+si*rx*cos(t)+co*ry*sin(t))
        }
        func tangent(_ t: Double) -> CGPoint {
            CGPoint(x: -co*rx*sin(t)-si*ry*cos(t), y: -si*rx*sin(t)+co*ry*cos(t))
        }
        for index in 0..<count {
            let a = angle+Double(index)*step, b = a+step
            let alpha = 4/3 * tan(step/4)
            let first = point(a), last = point(b), t1 = tangent(a), t2 = tangent(b)
            path.addCurve(to: index == count-1 ? end : last,
                          control1: CGPoint(x: first.x+alpha*t1.x, y: first.y+alpha*t1.y),
                          control2: CGPoint(x: last.x-alpha*t2.x, y: last.y-alpha*t2.y))
        }
    }
}

/// Shared SVG user units and CSS class sizes. Context-specific overrides such
/// as the 17pt titlebar icon are intentional in prototype/styles.css.
public enum IconMetrics {
    public static let viewBox: CGFloat = 24
    public static let strokeWidth: CGFloat = 1.7
    public static let small: CGFloat = 13
    public static let regular: CGFloat = 16
    public static let medium: CGFloat = 18
    public static let large: CGFloat = 20
    public static let extraLarge: CGFloat = 26
    public static let titlebar: CGFloat = 17
    public static let tab: CGFloat = 14
}
