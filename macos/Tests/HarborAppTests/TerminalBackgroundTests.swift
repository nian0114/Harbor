import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalBackgroundTests:XCTestCase {
    private let rows = 10, cols = 24
    private func fixture(checkerboard:Bool = false,_ body:(TerminalView)throws->Void) throws {
        let vt = try XCTUnwrap(hb_vt_new(Int32(rows),Int32(cols),0))
        let term = TerminalView(); term.extVt = vt; term.fontName = "SF Mono"; term.fontSize = 13
        defer { term.extVt = nil; hb_vt_free(vt) }
        var input = "\u{1b}[?25l"
        for row in 0..<rows {
            input += "\u{1b}[\(row+1);1H"
            for col in 0..<cols {
                let background = checkerboard && (row+col).isMultiple(of:2) ? "170;85;34" : "68;68;68"
                // Blank cells with different foreground attributes make separate
                // runs, exposing vertical seams as well as fractional row edges.
                input += "\u{1b}[48;2;\(background)m\u{1b}[\(col.isMultiple(of:2) ? 31 : 32)m "
            }
        }
        input.withCString { hb_vt_feed(vt,$0,input.utf8.count) }
        let generation = hb_vt_generation(vt)
        try body(term)
        XCTAssertEqual(hb_vt_generation(vt),generation)
    }
    private func size(_ term:TerminalView,pitch:CGFloat) {
        term.lineHeight = pitch
        let cell = term.cellSizePx()
        term.frame = CGRect(x:0,y:0,width:ceil(term.padX*2+CGFloat(cols)*cell.width),
            height:ceil(term.padY*2+CGFloat(rows)*cell.height))
    }
    private func cpuImage(_ term:TerminalView,scale:CGFloat) throws -> CGImage {
        let width = Int(term.bounds.width*scale), height = Int(term.bounds.height*scale)
        let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x:0,y:CGFloat(height)); context.scaleBy(x:scale,y:-scale)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        term.draw(term.bounds)
        return try XCTUnwrap(context.makeImage())
    }
    private func assertSolidCells(_ image:CGImage,term:TerminalView,scale:CGFloat,checkerboard:Bool = false,
                                  file:StaticString = #filePath,line:UInt = #line) {
        let bitmap = NSBitmapImageRep(cgImage:image), cell = term.cellSizePx()
        let left = Int(ceil((term.padX+cell.width/2)*scale))
        let right = Int(floor((term.padX+(CGFloat(cols)-0.5)*cell.width)*scale))
        let top = Int(ceil((term.padY+cell.height/2)*scale))
        let bottom = Int(floor((term.padY+(CGFloat(rows)-0.5)*cell.height)*scale))
        let palette = checkerboard ? [[68,68,68,255],[170,85,34,255]] : [[68,68,68,255]]
        var pixel = [Int](repeating:0,count:4), mismatches = 0, first = ""
        for y in top..<bottom { for x in left..<right {
            bitmap.getPixel(&pixel,atX:x,y:y)
            let rgba = bitmap.bitmapFormat.contains(.alphaFirst) ? [pixel[1],pixel[2],pixel[3],pixel[0]] : pixel
            if !palette.contains(where: { zip(rgba,$0).allSatisfy { abs($0-$1) <= 1 } }) {
                mismatches += 1
                if first.isEmpty { first = "(\(x),\(y)) = \(pixel)" }
            }
        } }
        XCTAssertEqual(mismatches,0,"Background cell seams at \(scale)×, pitch \(cell.height): \(first)",file:file,line:line)
        if let dir = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            let url = URL(fileURLWithPath:dir).appendingPathComponent("terminal-background-\(checkerboard)-\(cell.height)-\(scale)x.png")
            try? FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? bitmap.representation(using:.png,properties:[:])?.write(to:url)
        }
    }
    func testCPUBackgroundRunsHaveNoSeamsAtFractionalRowAndColumnBoundaries() throws {
        try fixture { term in
            for pitch:CGFloat in [1.5,1.15,1.2] {
                size(term,pitch:pitch)
                for scale:CGFloat in [1,2] { assertSolidCells(try cpuImage(term,scale:scale),term:term,scale:scale) }
            }
        }
    }
    func testCPUAdjacentDifferentBackgroundsStaySolidWithoutBlendingAcrossCells() throws {
        try fixture(checkerboard:true) { term in
            for pitch:CGFloat in [1.5,1.15,1.2] {
                size(term,pitch:pitch)
                for scale:CGFloat in [1,2] {
                    assertSolidCells(try cpuImage(term,scale:scale),term:term,scale:scale,checkerboard:true)
                }
            }
        }
    }
    func testMetalBackgroundRunsHaveNoSeamsAtFractionalRowAndColumnBoundaries() throws {
        for checkerboard in [false,true] {
            try fixture(checkerboard:checkerboard) { term in
                guard term.renderBackend.hasPrefix("Metal") else {
                    if ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" { XCTFail("Metal device/compiler required but unavailable"); return }
                    throw XCTSkip("Metal device/compiler unavailable in this session")
                }
                for pitch:CGFloat in [1.5,1.15,1.2] {
                    size(term,pitch:pitch)
                    for scale:CGFloat in [1,2] {
                        assertSolidCells(try XCTUnwrap(term.metalImage(scale:scale)),term:term,scale:scale,checkerboard:checkerboard)
                    }
                }
            }
        }
    }
}
