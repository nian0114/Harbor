import AppKit
import CoreText
import Metal
import QuartzCore
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalMetalTests: XCTestCase {
    func testBlankGlyphsReuseTheirEmptyRasterAcrossFrames() throws {
        guard let renderer = TerminalMetalRenderer() else { throw XCTSkip("Metal device/compiler unavailable in this session") }
        let font = try XCTUnwrap(NSFont(name:"Menlo",size:17.125))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string:"     ",attributes:[.font:font]))
        let size = CGSize(width:150,height:60)
        let paint = TerminalPaint.text(line,CGPoint(x:8.125,y:30.375),CGPoint(x:1,y:1),CGRect(origin:.zero,size:size),Theme.RGBA(0xffffff))
        let first = try rgba(XCTUnwrap(renderer.image([paint],background:Theme.RGBA(0x102030),size:size,scale:2)))
        let count = try XCTUnwrap(renderer.presentationDiagnostics["glyphRasterizations"] as? Int)
        let second = try rgba(XCTUnwrap(renderer.image([paint],background:Theme.RGBA(0x102030),size:size,scale:2)))
        XCTAssertEqual(renderer.presentationDiagnostics["glyphRasterizations"] as? Int,count)
        XCTAssertEqual(first,second)
        XCTAssertEqual(Array(first.prefix(4)),[16,32,48,255])
    }
    func testJoinedSelectionCornersMatchTheCPUWithoutSharedRowSeams() throws {
        XCTAssertEqual(MemoryLayout<TerminalMetalRenderer.Vertex>.stride,80)
        guard let renderer = TerminalMetalRenderer() else { throw XCTSkip("Metal device/compiler unavailable in this session") }
        let size = CGSize(width:64,height:80),background = Theme.RGBA(0x18222b),color = Theme.RGBA(0x80b0d0,0.3)
        let regions = TerminalSelectionRegion.joined([
            CGRect(x:12,y:4,width:40,height:19.5),CGRect(x:4,y:23.5,width:48,height:19.5),
            CGRect(x:4,y:43,width:27,height:19.5)])
        for scale: CGFloat in [1,2] {
            let context = try XCTUnwrap(CGContext(data:nil,width:Int(size.width*scale),height:Int(size.height*scale),
                bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x:0,y:size.height*scale);context.scaleBy(x:scale,y:-scale)
            context.setFillColor(background.color.cgColor);context.fill(CGRect(origin:.zero,size:size))
            context.setFillColor(color.color.cgColor)
            for region in regions { context.addPath(region.path) };context.fillPath()
            let cpu = try rgba(XCTUnwrap(context.makeImage()))
            let paints = regions.map { TerminalPaint.selection($0.rect,color,corners:$0.corners) }
            let gpu = try rgba(XCTUnwrap(renderer.image(paints,background:background,size:size,scale:scale)))
            let error = zip(cpu,gpu).reduce(0.0) { $0+abs(Double($1.0)-Double($1.1)) }/Double(cpu.count)
            XCTAssertLessThan(error,1.2,"Selection-only CPU/Metal coverage at \(scale)x")
        }
    }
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
    func testLiveSurfaceIsIndependentOfAppKitContentsAndTracksGeometry() throws {
        let terminal = TerminalView()
        guard terminal.renderBackend.hasPrefix("Metal") else {
            if ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" { XCTFail("Metal required but unavailable"); return }
            throw XCTSkip("Metal unavailable")
        }
        terminal.frame = CGRect(x:0,y:0,width:400,height:180)
        terminal.layoutSubtreeIfNeeded()
        XCTAssertFalse(terminal.layer is CAMetalLayer,"AppKit owns the backing layer's contents")
        let surface = try XCTUnwrap(terminal.layer?.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
        XCTAssertEqual(surface.frame,terminal.bounds)
        terminal.setFrameSize(CGSize(width:640,height:300))
        XCTAssertEqual(surface.frame,terminal.bounds)
        XCTAssertTrue(surface.superlayer === terminal.layer)
    }
    func testVisibleWindowReportsActualDrawablePresentation() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" else {
            throw XCTSkip("On-screen presentation smoke test is enabled by the explicit benchmark command")
        }
        let terminal = TerminalView()
        guard terminal.renderBackend.hasPrefix("Metal") else { XCTFail("Metal required but unavailable"); return }
        let application = NSApplication.shared, oldPolicy = NSApplication.shared.activationPolicy()
        application.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect:CGRect(x:80,y:80,width:400,height:180),styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "Harbor GPU presentation check"; window.isReleasedWhenClosed = false
        terminal.frame = CGRect(x:0,y:0,width:400,height:180); window.contentView = terminal
        defer { window.orderOut(nil); window.close(); application.setActivationPolicy(oldPolicy) }
        window.orderFrontRegardless(); terminal.poke(); terminal.needsDisplay = true
        let deadline = Date(timeIntervalSinceNow:3)
        while terminal.frameStatistics?.latestPresentation == nil, Date() < deadline {
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))
        }
        XCTAssertNotNil(terminal.frameStatistics?.latestPresentation,"A visible CAMetalLayer must present a drawable: \(terminal.presentationDiagnostics)")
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
