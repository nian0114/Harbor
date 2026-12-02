import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalGridAlignmentTests: XCTestCase {
    private func feed(_ text: String, to vt: OpaquePointer) {
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
    }
    private func bitmap(_ term: TerminalView, scale: Int, name: String = "grid") throws -> NSBitmapImageRep {
        let ctx = try XCTUnwrap(CGContext(data:nil,width:Int(term.bounds.width)*scale,
            height:Int(term.bounds.height)*scale,bitsPerComponent:8,bytesPerRow:0,
            space:try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB)),
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x:0,y:term.bounds.height*CGFloat(scale)); ctx.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:true)
        term.draw(term.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let result = NSBitmapImageRep(cgImage:try XCTUnwrap(ctx.makeImage()))
        if let path = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
            try result.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path).appendingPathComponent("\(name)-\(Int(term.fontSize))-\(scale)x.png"))
        }
        return result
    }
    func testTabsAfterCJKAndCombiningTextKeepTheSameColumn() throws {
        let vt = try XCTUnwrap(hb_vt_new(6,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:800,height:240)
        let text = "a\t|next\r\n沙箱检测流量\t\t|next\r\n中文ab\t|next\r\ne\u{301}\t|next"
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
        for row in 0..<4 {
            let layout = try XCTUnwrap(term.renderedRow(row))
            let span = try XCTUnwrap(layout.runs.flatMap(\.spans).first { $0.text.contains("|") })
            let index = (span.text as NSString).range(of:"|").location
            let actual = span.x + CTLineGetOffsetForStringIndex(span.line,index,nil) * span.scaleX
            let column = row == 1 ? 24 : 8
            XCTAssertEqual(actual,term.padX+CGFloat(column)*term.cellSizePx().width,accuracy:0.01,"VT column must determine the marker position on row \(row)")
        }
    }
    func testMixedFilenameColumnsHaveIdenticalMarkerPixelsAtEverySizeAndScale() throws {
        let vt = try XCTUnwrap(hb_vt_new(6,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:1000,height:360)
        feed("\u{1b}[?25la\t\t|\r\n沙箱检测流量\t|\r\n中文ab\t\t|\r\ne\u{301}\t\t|\r\n🙂\t\t|",to:vt)
        for size: CGFloat in [10,13,20] {
            term.fontSize = size
            for scale in [1,2] {
                let image = try bitmap(term,scale:scale), cell = term.cellSizePx()
                let x0 = Int(floor((term.padX+16*cell.width)*CGFloat(scale)))
                let x1 = Int(ceil((term.padX+17*cell.width)*CGFloat(scale)))
                func pixels(_ row:Int) -> [Int] {
                    var values: [Int] = [], pixel = [Int](repeating:0,count:4)
                    let y0 = Int((term.padY+CGFloat(row)*cell.height)*CGFloat(scale))
                    let height = Int(ceil(cell.height*CGFloat(scale)))
                    for y in y0..<(y0+height) {
                        for x in x0..<x1 { image.getPixel(&pixel,atX:x,y:y); values += pixel }
                    }
                    return values
                }
                // Fractional row pitch legitimately changes the glyph's pixel
                // phase at 1x. Compare equal phases (all rows at 2x for 19.5pt)
                // without rounding the actual terminal geometry to whole points.
                var references: [Int: [Int]] = [:]
                for row in 0..<5 {
                    let position = CGFloat(row)*cell.height*CGFloat(scale)
                    let phase = Int(((position-floor(position))*1000).rounded())
                    let actual = pixels(row)
                    XCTAssertGreaterThan(Set(actual).count,4,"Every marker must contain visible ink")
                    if let reference = references[phase] {
                        XCTAssertEqual(actual,reference,"Actual marker pixels drift at size \(size), scale \(scale), row \(row)")
                    } else { references[phase] = actual }
                }
            }
        }
    }
    func testStylesFallbackFontsAndApplicationTabStopsDoNotMoveFollowingCells() throws {
        let vt = try XCTUnwrap(hb_vt_new(6,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:900,height:300)
        feed("\u{1b}[3g\u{1b}[6G\u{1b}H\r中\t|\r\n\u{1b}[1;3m中文🙂e\u{301}\u{1b}[0m\u{1b}[25G|",to:vt)
        let generation = hb_vt_generation(vt)
        for font in ["SF Mono","Menlo","Helvetica"] {
            term.fontName = font
            for (row,column) in [(0,5),(1,24)] {
                let spans = try XCTUnwrap(term.renderedRow(row)).runs.flatMap(\.spans)
                let marker = try XCTUnwrap(spans.first { $0.text.contains("|") })
                let offset = (marker.text as NSString).range(of:"|").location
                XCTAssertEqual(marker.column+offset,column)
                XCTAssertGreaterThanOrEqual(marker.x,term.padX+CGFloat(marker.column)*term.cellSizePx().width-0.01)
                XCTAssertLessThanOrEqual(CGFloat(CTLineGetTypographicBounds(marker.line,nil,nil,nil))*marker.scaleX,CGFloat(marker.cells)*term.cellSizePx().width+0.01)
            }
        }
        var cell = hb_cell(); XCTAssertTrue(hb_vt_get_cell(vt,0,0,&cell)); XCTAssertEqual(cell.width,2)
        XCTAssertTrue(hb_vt_get_cell(vt,0,1,&cell)); XCTAssertEqual(cell.width,0)
        XCTAssertEqual(hb_vt_generation(vt),generation,"Rendering must not rewrite VT content or cursor state")
    }
    func testCJKFallbackKeepsNativeSizeInsteadOfGrowingToFillTwoCells() throws {
        let vt = try XCTUnwrap(hb_vt_new(3,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:900,height:300)
        feed("\u{4e2d}\u{6587}\u{65e5}\u{672c}\u{8a9e}\u{d55c}\u{ad6d}\u{c5b4}\t|",to:vt)
        for font in ["system","SF Mono","Menlo"] {
            term.fontName = font
            let spans = try XCTUnwrap(term.renderedRow(0)).runs.flatMap(\.spans)
            for span in spans where span.cells==2 {
                let width = CGFloat(CTLineGetTypographicBounds(span.line,nil,nil,nil))*span.scaleX
                XCTAssertEqual(span.scaleX,1,accuracy:0.001,"Do not enlarge native CJK glyphs with \(font)")
                XCTAssertLessThanOrEqual(width,2*term.cellSizePx().width+0.01)
                XCTAssertEqual(span.scaleX,span.scaleY,accuracy:0.001,"Keep native glyph proportions")
                for run in CTLineGetGlyphRuns(span.line) as! [CTRun] {
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    let actualFont = try XCTUnwrap(attributes[kCTFontAttributeName]) as! CTFont
                    XCTAssertEqual(CTFontGetSize(actualFont),term.fontSize,accuracy:0.01)
                }
            }
        }
    }
    func testWideFallbackInkFitsTightRowsAndDoesNotChangeVTOrSelection() throws {
        let vt = try XCTUnwrap(hb_vt_new(3,80,0));defer { hb_vt_free(vt) }
        let term = TerminalView();term.extVt = vt;defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:900,height:300)
        feed("\u{1b}[1;3m\u{4e2d}\u{6587}\u{d55c}\u{ad6d}\u{c5b4}\u{1b}[0m\t|",to:vt)
        term.setAccessibilitySelectedTextRange(NSRange(location:0,length:2))
        let selection = term.accessibilitySelectedText()
        let generation = hb_vt_generation(vt),before = term.accessibilityValue() as? String
        for size:CGFloat in [10,13,20] {
            for height:CGFloat in [1.2,1.5] {
                term.fontSize = size;term.lineHeight = height
                let spans = try XCTUnwrap(term.renderedRow(0)).runs.flatMap(\.spans)
                for span in spans where span.cells==2 {
                    let ink = CTLineGetBoundsWithOptions(span.line,.useGlyphPathBounds)
                    let baseline = term.cellSizePx().height/2 + TerminalPreferences.resolvedFont(term.fontName,size:size).ascender/2
                        + TerminalPreferences.resolvedFont(term.fontName,size:size).descender/2 + span.baselineOffset
                    XCTAssertGreaterThanOrEqual(baseline-ink.maxY*span.scaleY,-0.01)
                    XCTAssertLessThanOrEqual(baseline-ink.minY*span.scaleY,term.cellSizePx().height+0.01)
                    XCTAssertLessThanOrEqual(CGFloat(CTLineGetTypographicBounds(span.line,nil,nil,nil))*span.scaleX,2*term.cellSizePx().width+0.01)
                }
            }
        }
        XCTAssertEqual(term.accessibilityValue() as? String,before)
        XCTAssertEqual(term.accessibilitySelectedText(),selection)
        XCTAssertEqual(hb_vt_generation(vt),generation)
    }
    func testCJKSizingAndStrokePixelsMatchNativeCoreTextAtTheSelectedSize() throws {
        let vt = try XCTUnwrap(hb_vt_new(3,40,0));defer { hb_vt_free(vt) }
        let term = TerminalView();term.extVt = vt;defer { term.extVt = nil }
        term.fontName = "system";term.frame = NSRect(x:0,y:0,width:400,height:180)
        feed("\u{1b}[?25l\u{4e2d}",to:vt)
        for size:CGFloat in [12,13] {
            term.fontSize = size
            let font = TerminalPreferences.resolvedFont("system",size:size)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:"\u{4e2d}",attributes:[.font:font,.foregroundColor:term.theme.fg.color,.kern:0,.ligature:0]))
            let advance = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)),cell = term.cellSizePx()
            for scale in [1,2] {
                let actual = try bitmap(term,scale:scale,name:"native-cjk")
                let ctx = try XCTUnwrap(CGContext(data:nil,width:400*scale,height:180*scale,bitsPerComponent:8,bytesPerRow:0,
                    space:try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB)),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.translateBy(x:0,y:CGFloat(180*scale));ctx.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
                ctx.setFillColor(term.theme.bg.color.cgColor);ctx.fill(term.bounds)
                // Reference: a native CoreText glyph at the requested point
                // size. No cell-fill scaling or synthetic weight adjustment.
                let baseline = term.padY+font.ascender+(cell.height-(font.ascender-font.descender))/2
                ctx.translateBy(x:term.padX+(2*cell.width-advance)/2,y:baseline);ctx.scaleBy(x:1,y:-1)
                ctx.textMatrix = .identity;ctx.textPosition = .zero;CTLineDraw(line,ctx)
                let reference = NSBitmapImageRep(cgImage:try XCTUnwrap(ctx.makeImage()))
                var different = 0,a = [Int](repeating:0,count:4),b = a
                for y in Int(term.padY*CGFloat(scale))..<Int((term.padY+cell.height)*CGFloat(scale)) {
                    for x in Int(floor(term.padX*CGFloat(scale)))..<Int(ceil((term.padX+2*cell.width)*CGFloat(scale))) {
                        actual.getPixel(&a,atX:x,y:y);reference.getPixel(&b,atX:x,y:y)
                        if zip(a,b).contains(where:{ abs($0-$1)>1 }) { different += 1 }
                    }
                }
                XCTAssertEqual(different,0,"CJK glyphs must retain native size and stroke weight at \(size)pt / \(scale)x")
            }
        }
    }
}
