import AppKit
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class RemoteFramePerformanceTests: XCTestCase {
    func testMainThreadCostOfFrameBursts() throws {
        _ = NSApplication.shared
        for (width,height) in [(1920,1080),(3840,2160)] {
            var options = hb_rd_opts(); options.proto = HB_RD_VNC; options.port = 1
            let session = "127.0.0.1".withCString { host -> RdSession in
                options.host = host; return RdSession(opts:&options)
            }
            defer { session.free_() }
            let rd = try XCTUnwrap(session.rd)
            var pixels = [UInt8](repeating:128,count:width*height*4)
            XCTAssertTrue(pixels.withUnsafeMutableBufferPointer {
                hb_test_rd_update(rd,$0.baseAddress,Int32(width),Int32(height),0,0,Int32(width),Int32(height))
            })
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:540),
                                  styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
            let canvas = RdCanvasView(frame:window.contentView!.bounds)
            window.contentView = canvas; canvas.sess = session; canvas.setSize(width,height)
            defer { canvas.detach(); window.close() }
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<32 { canvas.frame(damaged:NSRect(x:0,y:0,width:width,height:height)) }
            let queued = ProcessInfo.processInfo.systemUptime
            if canvas.wantsUpdateLayer { canvas.updateLayer() }
            else {
                let context=CGContext(data:nil,width:960,height:540,bitsPerComponent:8,bytesPerRow:3840,
                                      space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                      bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
                canvas.draw(canvas.bounds); NSGraphicsContext.restoreGraphicsState()
            }
            let flushed = ProcessInfo.processInfo.systemUptime
            print(String(format:"RD frame burst %dx%d: 32 notifications %.3f ms; one display flush %.3f ms",
                         width,height,(queued-start)*1000,(flushed-queued)*1000))
            XCTAssertEqual(canvas.frameCopies,1)
        }
    }
}
