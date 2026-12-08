import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalTypographyTests:XCTestCase {
    func testOpacityPaintsOnlyOneTranslucentBackgroundAndPreservesOpaqueText() throws {
        let vt=try XCTUnwrap(hb_vt_new(5,40,10)),terminal=TerminalView()
        terminal.frame=NSRect(x:0,y:0,width:400,height:160);terminal.extVt=vt
        defer { terminal.extVt=nil;hb_vt_free(vt) }
        let text="MACHINE";text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
        terminal.backgroundOpacity=0.5
        var pixels=[UInt8](repeating:0,count:400*160*4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context=try XCTUnwrap(CGContext(data:bytes.baseAddress,width:400,height:160,bitsPerComponent:8,bytesPerRow:1600,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x:0,y:160);context.scaleBy(x:1,y:-1)
            NSGraphicsContext.saveGraphicsState();defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
            terminal.draw(terminal.bounds);terminal.draw(terminal.bounds)
        }
        XCTAssertEqual(Double(pixels[3]),128,accuracy:1)
        XCTAssertGreaterThan(stride(from:3,to:pixels.count,by:4).map { pixels[$0] }.max() ?? 0,240)
        terminal.backgroundOpacity = .nan
        XCTAssertEqual(terminal.backgroundOpacity,1)
    }
    func testLigatureToggleKeepsTerminalColumnsAndSelectionGeometry() throws {
        let vt=try XCTUnwrap(hb_vt_new(5,60,10)),terminal=TerminalView()
        terminal.frame=NSRect(x:0,y:0,width:700,height:160);terminal.extVt=vt
        defer { terminal.extVt=nil;hb_vt_free(vt) }
        let text="a => b != c ffi \u{4e2d}\u{6587} end";text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
        let before=try XCTUnwrap(terminal.renderedRow(0)),generation=hb_vt_generation(vt),size=terminal.cellSizePx()
        terminal.ligatures=true
        let after=try XCTUnwrap(terminal.renderedRow(0))
        XCTAssertEqual(before.runs.flatMap(\.spans).map(\.column),after.runs.flatMap(\.spans).map(\.column))
        XCTAssertEqual(before.runs.flatMap(\.spans).map(\.cells),after.runs.flatMap(\.spans).map(\.cells))
        XCTAssertEqual(terminal.cellSizePx(),size);XCTAssertEqual(hb_vt_generation(vt),generation)
    }
}
