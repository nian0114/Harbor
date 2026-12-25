import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShareViewportTests:XCTestCase {
    func testMarginsMatchTerminalWithoutPaintingUnderIt() throws {
        let term = TerminalView()
        let viewport = ShareTerminalViewport(terminal:term)
        viewport.terminalSize = NSSize(width:200,height:100)
        viewport.frame = NSRect(x:0,y:0,width:320,height:240)
        let window = NSWindow(contentRect:viewport.frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        defer { window.close() }
        viewport.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(viewport.documentView)
        for opacity:CGFloat in [1,0.6] {
            canvas.needsDisplay = false
            term.backgroundOpacity = opacity
            if opacity < 1 { XCTAssertTrue(canvas.needsDisplay) }
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:320,pixelsHigh:240,
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
            NSColor.clear.setFill()
            canvas.bounds.fill(using:.copy)
            canvas.draw(canvas.bounds)
            NSGraphicsContext.restoreGraphicsState()
            let expected = try XCTUnwrap(term.terminalBackground.color.usingColorSpace(.deviceRGB))
            for (x,y) in [(1,100),(290,100),(140,1),(140,215)] {
                let pixel = try XCTUnwrap(bitmap.colorAt(x:x,y:y))
                XCTAssertEqual(pixel.alphaComponent,opacity,accuracy:0.01)
                XCTAssertEqual(pixel.redComponent,expected.redComponent,accuracy:0.02)
                XCTAssertEqual(pixel.greenComponent,expected.greenComponent,accuracy:0.02)
                XCTAssertEqual(pixel.blueComponent,expected.blueComponent,accuracy:0.02)
            }
            XCTAssertEqual(bitmap.colorAt(x:140,y:100)?.alphaComponent,0)
        }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testViewerViewportKeepsTheOwnerGridReachableWhenWindowShrinks() {
        let viewport = ShareTerminalViewport(terminal:TerminalView())
        viewport.terminalSize = NSSize(width:1000,height:600)
        for size in [NSSize(width:1200,height:800),NSSize(width:300,height:200)] {
            viewport.frame = NSRect(origin:.zero,size:size); viewport.layoutSubtreeIfNeeded()
            XCTAssertEqual(viewport.terminal.frame.size,NSSize(width:1000,height:600))
            XCTAssertGreaterThanOrEqual(viewport.documentView!.frame.width,1000)
            XCTAssertGreaterThanOrEqual(viewport.documentView!.frame.height,600)
        }
        viewport.contentView.scroll(to:NSPoint(x:700,y:400))
        XCTAssertGreaterThan(viewport.contentView.bounds.minX,0)
    }

}
