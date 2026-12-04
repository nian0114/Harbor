import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SharingDotThemeTests:XCTestCase {
    private final class MotionWindow:NSWindow { override var isVisible:Bool { true } }
    func testRetainedDotAndGlowTrackEveryApplicationSkinWithoutRestartingItsPulse() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let root=NSView(frame:NSRect(x:0,y:0,width:300,height:100))
        let window=MotionWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { window.close() }
        let dot=SharingStatusDot(reduceMotion:{ true });dot.frame=NSRect(x:20,y:20,width:8,height:8);root.addSubview(dot);dot.pulsing=true
        let layer=try XCTUnwrap(dot.layer),clock=try XCTUnwrap(layer.animation(forKey:StatusPulseView.animationKey)).beginTime
        for skin in AppTheme.all {
            let id=skin.id
            Theme.appThemeID=id;Theme.mode=skin.isDark ? .dark:.light;Theme.reapply()
            let image=try XCTUnwrap(UICaptureBitmap(width:300,height:100));image.paint(root,in:root.bounds)
            let bitmap=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(image.png)))
            // PNG cache is named sRGB; sample its encoded bytes directly.
            // colorAt(...).usingColorSpace would reinterpret a calibrated color.
            var center=[Int](repeating:0,count:bitmap.samplesPerPixel)
            bitmap.getPixel(&center,atX:24,y:76)
            let blue=Theme.blue.color.usingColorSpace(.sRGB)!
            XCTAssertEqual(Double(center[0])/255,blue.redComponent,accuracy:1.0/255,id)
            XCTAssertEqual(Double(center[1])/255,blue.greenComponent,accuracy:1.0/255,id)
            XCTAssertEqual(Double(center[2])/255,blue.blueComponent,accuracy:1.0/255,id)
            var corner=[Int](repeating:0,count:bitmap.samplesPerPixel)
            bitmap.getPixel(&corner,atX:20,y:72)
            XCTAssertLessThan(corner[3],160,"Circle corner must not become an opaque square")
            XCTAssertEqual(layer.backgroundColor,NSColor.clear.cgColor)
            XCTAssertEqual(layer.shadowColor,Theme.blue.color.cgColor,id)
            XCTAssertEqual(layer.cornerRadius,4);XCTAssertEqual(layer.shadowRadius,3)
            XCTAssertEqual(layer.shadowOpacity,1);XCTAssertEqual(layer.shadowOffset,.zero)
            XCTAssertEqual(layer.animation(forKey:StatusPulseView.animationKey)?.beginTime,clock)
        }
        dot.pulsing=false;XCTAssertNil(layer.animation(forKey:StatusPulseView.animationKey))
    }
}
