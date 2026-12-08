import AppKit
import CoreText
import Metal
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalMetalTests: XCTestCase {
    private func cpuImage(_ terminal: TerminalView, scale: CGFloat) throws -> CGImage {
        let width = Int(terminal.bounds.width*scale), height = Int(terminal.bounds.height*scale)
        let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x:0,y:CGFloat(height)); context.scaleBy(x:scale,y:-scale)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        terminal.draw(terminal.bounds)
        return try XCTUnwrap(context.makeImage())
    }
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var result = [UInt8](repeating:0,count:image.width*image.height*4)
        try result.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data:buffer.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,
                bytesPerRow:image.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        }
        return result
    }
    func testMetalGlyphOrientationGridFallbackAndHighlightsMatchCPU() throws {
        let vt = try XCTUnwrap(hb_vt_new(8,60,20)); defer { hb_vt_free(vt) }
        let terminal = TerminalView(); terminal.extVt = vt; defer { terminal.extVt = nil }
        terminal.frame = CGRect(x:0,y:0,width:600,height:230)
        let input = "\u{1b}[?25lF_Lpj\r\n\u{1b}[31mRed\u{1b}[0m \u{4e2d}\u{6587} e\u{301}🙂 Z\r\n\u{1b}[44mHarbor background\u{1b}[0m\r\nHarbor\r\nplain"
        input.withCString { hb_vt_feed(vt,$0,input.utf8.count) }
        guard terminal.renderBackend.hasPrefix("Metal") else {
            if ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" { XCTFail("Metal device/compiler required but unavailable"); return }
            throw XCTSkip("Metal device/compiler unavailable in this session")
        }
        for scale: CGFloat in [1,2] {
            for theme in [TermTheme.for("harbor"), TermTheme.all.last!] {
                terminal.theme = theme; _ = terminal.findSet("Harbor")
                let cpu = try rgba(cpuImage(terminal,scale:scale))
                let gpu = try rgba(XCTUnwrap(terminal.metalImage(scale:scale)))
                XCTAssertEqual(cpu.count,gpu.count)
                // Raster antialiasing can differ at glyph edges. Orientation,
                // missing glyphs and misplaced backgrounds cause much larger errors.
                let error = zip(cpu,gpu).reduce(0.0) { $0+abs(Double($1.0)-Double($1.1)) }/Double(cpu.count)
                XCTAssertLessThan(error,2.5,"CPU/Metal pixel mean absolute error at scale \(scale)")
                // First row is asymmetric ASCII: inverted atlas UVs cannot hide
                // in the mostly blank whole-image comparison.
                let width = Int(terminal.bounds.width*scale)
                let y0 = Int(terminal.padY*scale), y1 = Int((terminal.padY+terminal.cellSizePx().height)*scale)
                var rowError = 0.0, rowSamples = 0
                for y in y0..<y1 { for x in Int(terminal.padX*scale)..<Int((terminal.padX+5*terminal.cellSizePx().width)*scale) {
                    for c in 0..<3 { let i = (y*width+x)*4+c; rowError += abs(Double(cpu[i])-Double(gpu[i])); rowSamples += 1 }
                } }
                XCTAssertLessThan(rowError/Double(rowSamples),12,"Glyph pixels must have the CPU orientation and baseline (scale \(scale), theme \(theme.id))")
            }
        }
    }
    func testBGRXTextureHasOpaqueAlphaAndTopFirstRows() throws {
        guard let renderer = TerminalMetalRenderer(), let device = MTLCreateSystemDefaultDevice() else {
            if ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" { XCTFail("Metal required but unavailable"); return }
            throw XCTSkip("Metal unavailable")
        }
        XCTAssertEqual(MemoryLayout<TerminalMetalRenderer.Vertex>.stride,80,"Swift vertex ABI must match MSL")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:2,height:2,mipmapped:false)
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed; descriptor.usage = .shaderRead
        let texture = try XCTUnwrap(device.makeTexture(descriptor:descriptor))
        let pixels: [UInt8] = [0,0,255,0, 0,255,0,0, 255,0,0,0, 255,255,255,0]
        pixels.withUnsafeBytes { texture.replace(region:MTLRegionMake2D(0,0,2,2),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:8) }
        let image = try XCTUnwrap(renderer.image([.image(texture,CGRect(x:0,y:0,width:20,height:20))],background:Theme.RGBA(0),size:CGSize(width:20,height:20)))
        let data = try rgba(image)
        func pixel(_ x:Int,_ y:Int) -> [UInt8] { Array(data[(y*20+x)*4..<(y*20+x+1)*4]) }
        XCTAssertEqual(pixel(1,1),[255,0,0,255]); XCTAssertEqual(pixel(18,1),[0,255,0,255])
        XCTAssertEqual(pixel(1,18),[0,0,255,255]); XCTAssertEqual(pixel(18,18),[255,255,255,255])
    }
    func testUnchangedBlinkSnapshotIsReusedAndThemeAndSourceInvalidate() throws {
        let vt = try XCTUnwrap(hb_vt_new(4,40,10)); defer { hb_vt_free(vt) }
        let terminal = TerminalView(); terminal.extVt = vt; defer { terminal.extVt = nil }
        terminal.frame = CGRect(x:0,y:0,width:400,height:200)
        _ = try cpuImage(terminal,scale:1)
        let copies = terminal.snapshotCopies
        _ = try cpuImage(terminal,scale:1); XCTAssertEqual(terminal.snapshotCopies,copies)
        terminal.theme = TermTheme.all.last!; _ = try cpuImage(terminal,scale:1)
        XCTAssertEqual(terminal.snapshotCopies,copies+1)
        hb_vt_feed(vt,"updated",7); _ = try cpuImage(terminal,scale:1)
        XCTAssertEqual(terminal.snapshotCopies,copies+2)
    }
}
