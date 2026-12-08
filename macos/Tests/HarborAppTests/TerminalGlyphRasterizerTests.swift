import AppKit
import CoreText
import XCTest
@testable import Harbor

/// Reproduces the atlas regression without a Metal device: the same cached
/// masks are composited on their device-pixel grid and compared with CoreText.
final class TerminalGlyphRasterizerTests: XCTestCase {
    func testFractionalBaselinesAndAdvancesMatchNativeGlyphPixels() throws {
        let fonts = [TerminalPreferences.resolvedFont("SF Mono",size:13),try XCTUnwrap(NSFont(name:"Menlo",size:13))]
        for font in fonts {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:"F_Lpj",attributes:[.font:font,.foregroundColor:NSColor.white,.kern:0,.ligature:0]))
            for scale: CGFloat in [1,2] {
                for fitting in [CGPoint(x:1,y:1),CGPoint(x:0.83,y:0.91)] {
                    let baseline = CGPoint(x:16.173,y:14+font.ascender+(19.5-(font.ascender-font.descender))/2)
                    let width = Int(100*scale), height = Int(60*scale)
                    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                    let reference = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:info))
                    reference.setFillColor(NSColor.black.cgColor); reference.fill(CGRect(x:0,y:0,width:width,height:height))
                    reference.translateBy(x:0,y:CGFloat(height)); reference.scaleBy(x:scale,y:-scale)
                    reference.translateBy(x:baseline.x,y:baseline.y); reference.scaleBy(x:fitting.x,y:-fitting.y)
                    reference.textMatrix = .identity; reference.textPosition = .zero; CTLineDraw(line,reference)
                    let expected = Array(UnsafeBufferPointer(start:reference.data!.assumingMemoryBound(to:UInt8.self),count:width*height*4))
                    var atlas = [UInt8](repeating:0,count:expected.count)
                    for index in stride(from:3,to:atlas.count,by:4) { atlas[index] = 255 }
                    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                        let actualFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                        let count = CTRunGetGlyphCount(run)
                        var glyphs = [CGGlyph](repeating:0,count:count), positions = [CGPoint](repeating:.zero,count:count)
                        CTRunGetGlyphs(run,CFRange(location:0,length:count),&glyphs)
                        CTRunGetPositions(run,CFRange(location:0,length:count),&positions)
                        for index in 0..<count {
                            let origin = CGPoint(x:baseline.x+positions[index].x*fitting.x,y:baseline.y-positions[index].y*fitting.y)
                            let placement = TerminalGlyphRasterizer.Placement(baseline:origin,fitting:fitting,backingScale:scale)
                            let glyph = try XCTUnwrap(TerminalGlyphRasterizer.rasterize(font:actualFont,glyph:glyphs[index],placement:placement))
                            let rect = placement.rectangle(for:glyph.bounds)
                            XCTAssertEqual(rect.minX*scale,(rect.minX*scale).rounded(),accuracy:0.000001)
                            XCTAssertEqual(rect.minY*scale,(rect.minY*scale).rounded(),accuracy:0.000001)
                            let x0 = Int((rect.minX*scale).rounded()), y0 = Int((rect.minY*scale).rounded())
                            for y in 0..<glyph.height { for x in 0..<glyph.width {
                                let tx = x0+x, ty = y0+y
                                guard (0..<width).contains(tx),(0..<height).contains(ty) else { continue }
                                let source = (y*glyph.width+x)*4, target = (ty*width+tx)*4
                                let alpha = Double(glyph.pixels[source+3])/255
                                for channel in 0..<3 {
                                    atlas[target+channel] = UInt8(min(255,(Double(glyph.pixels[source+channel])+Double(atlas[target+channel])*(1-alpha)).rounded()))
                                }
                            } }
                        }
                    }
                    var difference = 0.0, samples = 0
                    for y in Int(14*scale)..<Int(34*scale) { for x in Int(16*scale)..<Int(56*scale) { for channel in 0..<3 {
                        let index = (y*width+x)*4+channel
                        difference += abs(Double(expected[index])-Double(atlas[index])); samples += 1
                    } } }
                    XCTAssertLessThan(difference/Double(samples),2,"\(font.fontName), scale \(scale), fitting \(fitting): atlas masks must retain the fractional baseline and advance")
                }
            }
        }
    }
    func testCachePhaseIncludesPixelPositionAndHandlesIntegerRollover() {
        let a = TerminalGlyphRasterizer.Placement(baseline:CGPoint(x:16.25,y:28.75),fitting:CGPoint(x:1,y:1),backingScale:1)
        let b = TerminalGlyphRasterizer.Placement(baseline:CGPoint(x:16.75,y:28.25),fitting:CGPoint(x:1,y:1),backingScale:1)
        XCTAssertNotEqual(a.phaseX,b.phaseX); XCTAssertNotEqual(a.phaseY,b.phaseY)
        let rollover = TerminalGlyphRasterizer.Placement(baseline:CGPoint(x:16.999,y:28.999),fitting:CGPoint(x:1,y:1),backingScale:1)
        XCTAssertEqual(rollover.anchor,CGPoint(x:17,y:-29)); XCTAssertEqual(rollover.phaseX,0); XCTAssertEqual(rollover.phaseY,0)
    }
}
