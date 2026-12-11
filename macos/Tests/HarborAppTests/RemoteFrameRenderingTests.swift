import AppKit
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class RemoteFrameRenderingTests: XCTestCase {
    private final class FrameSource {
        let session: RdSession
        let width:Int, height:Int
        var pixels:[UInt8]
        init(width:Int,height:Int) {
            self.width=width; self.height=height
            pixels=Array(repeating:0,count:width*height*4)
            var options=hb_rd_opts(); options.proto=HB_RD_VNC; options.port=1
            session="127.0.0.1".withCString { host in
                options.host=host; return RdSession(opts:&options)
            }
        }
        func pixel(_ x:Int,_ y:Int,_ b:UInt8,_ g:UInt8,_ r:UInt8) {
            let i=(y*width+x)*4; pixels[i]=b; pixels[i+1]=g; pixels[i+2]=r
        }
        func publish(_ damage:NSRect? = nil) {
            let d=damage ?? NSRect(x:0,y:0,width:width,height:height)
            XCTAssertTrue(pixels.withUnsafeBufferPointer {
                hb_test_rd_update(session.rd,$0.baseAddress,Int32(width),Int32(height),
                                  Int32(d.minX),Int32(d.minY),Int32(d.width),Int32(d.height))
            })
        }
        deinit { session.free_() }
    }
    private func bytes(_ image:CGImage) -> [UInt8] {
        let data = image.dataProvider!.data! as Data
        return Array(data)
    }
    private func image(_ canvas:RdCanvasView) throws -> CGImage {
        try XCTUnwrap(canvas.imageLayer?.contents) as! CGImage
    }
    func testAppKitDisplayConsumesDeferredDamageAndReusesTheImageOnResize() throws {
        _ = NSApplication.shared
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:80,height:60),
                            styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let source=FrameSource(width:8,height:6)
        source.pixel(0,0,42,84,126); source.publish()
        let canvas=RdCanvasView(frame:window.contentView!.bounds,composited:true,metal:false)
        window.contentView=canvas; canvas.sess=source.session; canvas.setSize(8,6)
        defer { canvas.detach(); window.close() }
        for _ in 0..<32 { canvas.frame(damaged:nil) }
        XCTAssertEqual(canvas.frameCopies,0)
        canvas.displayIfNeeded()
        XCTAssertEqual(canvas.frameCopies,1)
        let first=try image(canvas)
        XCTAssertEqual(bytes(first).prefix(3),[42,84,126])
        canvas.setFrameSize(NSSize(width:160,height:120)); canvas.displayIfNeeded()
        XCTAssertTrue(try image(canvas) === first)
        XCTAssertEqual(canvas.imageLayer?.frame,NSRect(x:0,y:0,width:160,height:120))
        canvas.isHidden=true
        for value in 1...32 {
            source.pixel(0,0,UInt8(value),0,0); source.publish()
            canvas.frame(damaged:nil)
        }
        XCTAssertEqual(canvas.frameCopies,1)
        canvas.isHidden=false; canvas.displayIfNeeded()
        XCTAssertEqual(canvas.frameCopies,2)
        XCTAssertEqual(bytes(try image(canvas))[0],32)
    }
    func testOriginalPixelScaleKeepsPointerCoordinatesInThePhysicalFramebuffer() throws {
        let canvas = RdCanvasView(frame:NSRect(x:0,y:0,width:800,height:600),composited:false)
        canvas.setSize(480,320); canvas.orig = true; canvas.framebufferScale = 2
        let rect = canvas.drawRect()
        XCTAssertEqual(rect.w,240); XCTAssertEqual(rect.h,160)
        XCTAssertEqual(rect.x,280); XCTAssertEqual(rect.y,220)
        let point = try XCTUnwrap(canvas.fbPoint(NSPoint(x:400,y:300)))
        XCTAssertEqual(point.0,240); XCTAssertEqual(point.1,160)
        XCTAssertNil(canvas.fbPoint(NSPoint(x:279,y:300)))
        canvas.framebufferScale = 1
        XCTAssertEqual(canvas.drawRect().w,480)
    }
    func testCompositedImagePreservesBGRXAndItsSnapshotAcrossUpdates() throws {
        let source=FrameSource(width:2,height:2)
        source.pixel(0,0,0,0,255); source.pixel(1,0,0,255,0)
        source.pixel(0,1,255,0,0); source.pixel(1,1,255,255,255)
        source.publish()
        let canvas=RdCanvasView(frame:NSRect(x:0,y:0,width:20,height:20),composited:true,metal:false)
        canvas.sess=source.session; canvas.setSize(2,2); canvas.frame(damaged:nil)
        canvas.updateLayer()
        let first=try image(canvas), original=bytes(first)
        XCTAssertEqual(original,[0,0,255,0, 0,255,0,0, 255,0,0,0, 255,255,255,0])
        XCTAssertEqual(first.alphaInfo,.noneSkipFirst)
        source.pixel(0,0,42,0,0); source.publish(NSRect(x:0,y:0,width:1,height:1))
        canvas.frame(damaged:NSRect(x:0,y:0,width:1,height:1)); canvas.updateLayer()
        XCTAssertEqual(bytes(try image(canvas))[0],42)
        XCTAssertEqual(bytes(first),original,"The compositor's prior image must remain immutable")
        XCTAssertEqual(canvas.copiedBytes,16+4)
        canvas.detach()
    }
    func testCanvasCoalescesBurstsAndDisjointDamageWithoutLosingLatestPixels() throws {
        let source=FrameSource(width:8,height:6)
        let canvas=RdCanvasView(frame:NSRect(x:0,y:0,width:80,height:60),composited:true,metal:false)
        canvas.sess=source.session; canvas.setSize(8,6)
        for value in 1...32 {
            source.pixel(0,0,UInt8(value),0,0); source.publish()
            canvas.frame(damaged:NSRect(x:0,y:0,width:8,height:6))
        }
        XCTAssertEqual(canvas.frameNotifications,32); XCTAssertEqual(canvas.frameCopies,0)
        canvas.updateLayer()
        XCTAssertEqual(canvas.frameCopies,1); XCTAssertEqual(canvas.copiedBytes,192)
        XCTAssertEqual(bytes(try image(canvas))[0],32)
        source.pixel(1,1,42,0,0); source.publish(NSRect(x:1,y:1,width:1,height:1))
        canvas.frame(damaged:NSRect(x:1,y:1,width:1,height:1))
        source.pixel(6,4,84,0,0); source.publish(NSRect(x:6,y:4,width:1,height:1))
        canvas.frame(damaged:NSRect(x:6,y:4,width:1,height:1)); canvas.updateLayer()
        let result=bytes(try image(canvas))
        XCTAssertEqual(result[0],32); XCTAssertEqual(result[(1*8+1)*4],42); XCTAssertEqual(result[(4*8+6)*4],84)
        XCTAssertEqual(canvas.copiedBytes,192+6*4*4); XCTAssertEqual(canvas.frameCopies,2)
        canvas.detach()
    }
    func testResizeAndDetachRetainTheImageWithoutAnotherFrame() throws {
        let source=FrameSource(width:4,height:2)
        source.pixel(0,0,64,128,192); source.publish()
        let canvas=RdCanvasView(frame:NSRect(x:0,y:0,width:80,height:80),composited:true,metal:false)
        canvas.sess=source.session; canvas.setSize(4,2); canvas.frame(damaged:nil); canvas.updateLayer()
        let first=try image(canvas)
        XCTAssertEqual(canvas.imageLayer?.frame,NSRect(x:0,y:20,width:80,height:40))
        canvas.detach(); canvas.setFrameSize(NSSize(width:160,height:80)); canvas.updateLayer()
        XCTAssertTrue(try image(canvas) === first)
        XCTAssertEqual(canvas.imageLayer?.frame,NSRect(x:0,y:0,width:160,height:80))
        XCTAssertEqual(canvas.frameCopies,1)
        let resized=FrameSource(width:2,height:4)
        resized.pixel(0,0,42,84,126); resized.publish()
        canvas.sess=resized.session; canvas.frame(damaged:NSRect(x:0,y:0,width:1,height:1)); canvas.updateLayer()
        let next=try image(canvas)
        XCTAssertEqual(next.width,2); XCTAssertEqual(next.height,4)
        XCTAssertEqual(bytes(next).prefix(3),[42,84,126])
        XCTAssertEqual(canvas.copiedBytes,32+32,"A new framebuffer requires a full initial copy")
        canvas.detach()
    }
    func testCompositorGeometryAndOrientationMatchTheCPUFallback() throws {
        let source=FrameSource(width:2,height:2)
        source.pixel(0,0,0,0,255); source.pixel(1,0,0,255,0)
        source.pixel(0,1,255,0,0); source.pixel(1,1,255,255,255); source.publish()
        let canvas=RdCanvasView(frame:NSRect(x:0,y:0,width:20,height:20),composited:true,metal:false)
        canvas.frameCornerRadius=0; canvas.sess=source.session
        canvas.setSize(2,2); canvas.frame(damaged:nil); canvas.updateLayer()
        var output=Array(repeating:UInt8(0),count:20*20*4)
        output.withUnsafeMutableBytes { bytes in
            let context=CGContext(data:bytes.baseAddress,width:20,height:20,bitsPerComponent:8,bytesPerRow:80,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
            // render(in:) uses Core Graphics' bottom-left coordinates. Flip
            // the destination to compare top-first pixels with the framebuffer.
            context.translateBy(x:0,y:20); context.scaleBy(x:1,y:-1)
            canvas.layer!.render(in:context)
        }
        func rgb(_ x:Int,_ y:Int)->[UInt8] { Array(output[(y*20+x)*4..<(y*20+x)*4+3]) }
        XCTAssertEqual(rgb(2,2),[0,0,255]); XCTAssertEqual(rgb(17,2),[0,255,0])
        XCTAssertEqual(rgb(2,17),[255,0,0]); XCTAssertEqual(rgb(17,17),[255,255,255])
        canvas.detach()
    }
    func testCoreGraphicsFallbackAlsoCoalescesAndKeepsFramebufferColors() throws {
        let source=FrameSource(width:4,height:4)
        for y in 0..<4 { for x in 0..<4 { source.pixel(x,y,64,128,192) } }
        source.publish()
        let canvas=RdCanvasView(frame:NSRect(x:0,y:0,width:40,height:40),composited:false)
        canvas.frameCornerRadius=0; canvas.sess=source.session; canvas.setSize(4,4)
        for _ in 0..<32 { canvas.frame(damaged:nil) }
        XCTAssertEqual(canvas.frameCopies,0)
        var output=Array(repeating:UInt8(0),count:40*40*4)
        output.withUnsafeMutableBytes { bytes in
            let context=CGContext(data:bytes.baseAddress,width:40,height:40,bitsPerComponent:8,bytesPerRow:160,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
            canvas.draw(canvas.bounds); NSGraphicsContext.restoreGraphicsState()
        }
        XCTAssertEqual(canvas.frameCopies,1)
        XCTAssertEqual(Array(output[(20*40+20)*4..<(20*40+20)*4+3]),[64,128,192])
        canvas.detach()
    }
}
