import AppKit
import CoreText

/// Glyph masks include the baseline's fractional device-pixel position. Moving
/// an integer-origin mask later with bilinear sampling blurs one-pixel strokes.
enum TerminalGlyphRasterizer {
    struct Placement {
        let pixelScale: CGPoint
        let anchor: CGPoint
        let phaseX: Int, phaseY: Int
        let backingScale: CGFloat
        private static let phases: CGFloat = 64
        init(baseline: CGPoint, fitting: CGPoint, backingScale: CGFloat) {
            self.backingScale = backingScale
            pixelScale = CGPoint(x:backingScale*fitting.x,y:backingScale*fitting.y)
            // CoreText uses y-up coordinates; the terminal's baseline is y-down.
            let x = (baseline.x*backingScale*Self.phases).rounded()/Self.phases
            let y = (-baseline.y*backingScale*Self.phases).rounded()/Self.phases
            anchor = CGPoint(x:floor(x),y:floor(y))
            phaseX = Int(((x-floor(x))*Self.phases).rounded())
            phaseY = Int(((y-floor(y))*Self.phases).rounded())
        }
        var phase: CGPoint { CGPoint(x:CGFloat(phaseX)/Self.phases,y:CGFloat(phaseY)/Self.phases) }
        func rectangle(for bounds: CGRect) -> CGRect {
            CGRect(x:(anchor.x+bounds.minX)/backingScale,
                y:-(anchor.y+bounds.maxY)/backingScale,
                width:bounds.width/backingScale,height:bounds.height/backingScale)
        }
    }
    struct Raster {
        let bounds: CGRect
        let pixels: [UInt8]
        var width: Int { Int(bounds.width) }
        var height: Int { Int(bounds.height) }
    }
    static func rasterize(font: CTFont, glyph: CGGlyph, placement: Placement) -> Raster? {
        var glyph = glyph
        let native = CTFontGetBoundingRectsForGlyphs(font,.default,&glyph,nil,1)
        let scale = placement.pixelScale, phase = placement.phase
        guard !native.isEmpty, native.width.isFinite, native.height.isFinite,
              scale.x > 0, scale.y > 0, scale.x.isFinite, scale.y.isFinite else { return nil }
        let minX = floor(native.minX*scale.x+phase.x)-2, minY = floor(native.minY*scale.y+phase.y)-2
        let maxX = ceil(native.maxX*scale.x+phase.x)+2, maxY = ceil(native.maxY*scale.y+phase.y)+2
        let width = Int(maxX-minX), height = Int(maxY-minY)
        guard width > 0, height > 0, width <= 2048, height <= 2048 else { return nil }
        var pixels = [UInt8](repeating:0,count:width*height*4)
        let ok = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data:bytes.baseAddress,width:width,height:height,bitsPerComponent:8,
                bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            context.setFillColor(NSColor.white.cgColor)
            context.translateBy(x:phase.x-minX,y:phase.y-minY)
            context.scaleBy(x:scale.x,y:scale.y)
            var position = CGPoint.zero
            CTFontDrawGlyphs(font,&glyph,&position,1,context)
            return true
        }
        return ok ? Raster(bounds:CGRect(x:minX,y:minY,width:maxX-minX,height:maxY-minY),pixels:pixels) : nil
    }
}
