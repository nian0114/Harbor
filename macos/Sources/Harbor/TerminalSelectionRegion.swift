import CoreGraphics
import simd

/// Nonoverlapping row bands. Round only exposed corners so adjacent rows join
/// without gaps, overlapping alpha or a rounded notch on every grid row.
struct TerminalSelectionRegion {
    let rect: CGRect
    /// Top-left, top-right, bottom-right, bottom-left in terminal coordinates.
    let corners: SIMD4<Float>

    static func joined(_ rectangles: [CGRect], radius: CGFloat = 2) -> [Self] {
        rectangles.enumerated().map { index,rect in
            func neighbor(_ other: Int, above: Bool) -> CGRect? {
                guard rectangles.indices.contains(other) else { return nil }
                let next = rectangles[other]
                let gap = above ? rect.minY-next.maxY : next.minY-rect.maxY
                return abs(gap) < 0.001 && min(rect.maxX,next.maxX) > max(rect.minX,next.minX) ? next : nil
            }
            let above = neighbor(index-1,above:true),below = neighbor(index+1,above:false)
            let r = Float(min(radius,rect.width/2,rect.height/2))
            return Self(rect:rect,corners:SIMD4(
                above.map { $0.minX <= rect.minX } == true ? 0 : r,
                above.map { $0.maxX >= rect.maxX } == true ? 0 : r,
                below.map { $0.maxX >= rect.maxX } == true ? 0 : r,
                below.map { $0.minX <= rect.minX } == true ? 0 : r))
        }
    }

    var path: CGPath {
        let p = CGMutablePath(),k:CGFloat = 0.552284749831
        let a = CGFloat(corners.x),b = CGFloat(corners.y),c = CGFloat(corners.z),d = CGFloat(corners.w)
        let x = rect.minX,y = rect.minY,r = rect.maxX,s = rect.maxY
        p.move(to:CGPoint(x:x+a,y:y));p.addLine(to:CGPoint(x:r-b,y:y))
        p.addCurve(to:CGPoint(x:r,y:y+b),control1:CGPoint(x:r-b+k*b,y:y),control2:CGPoint(x:r,y:y+b-k*b))
        p.addLine(to:CGPoint(x:r,y:s-c))
        p.addCurve(to:CGPoint(x:r-c,y:s),control1:CGPoint(x:r,y:s-c+k*c),control2:CGPoint(x:r-c+k*c,y:s))
        p.addLine(to:CGPoint(x:x+d,y:s))
        p.addCurve(to:CGPoint(x:x,y:s-d),control1:CGPoint(x:x+d-k*d,y:s),control2:CGPoint(x:x,y:s-d+k*d))
        p.addLine(to:CGPoint(x:x,y:y+a))
        p.addCurve(to:CGPoint(x:x+a,y:y),control1:CGPoint(x:x,y:y+a-k*a),control2:CGPoint(x:x+a-k*a,y:y))
        p.closeSubpath();return p
    }
}
