import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModernColorMotionTests:XCTestCase {
    private final class MotionWindow:NSWindow { override var isVisible:Bool { true } }
    private func color(_ c:[CGFloat])->NSColor { NSColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:c[3]) }
    func testBrowserGoldensDistinguishModernAndLegacyColorInterpolationAndPremultiplyAlpha() throws {
        // Chrome frozen CSS/Canvas sRGB samples; independently generated in stage179.
        let samples:[([CGFloat],[CGFloat],ControlColorMotion.ColorSpace,CGFloat,[Int])] = [
            ([1,1,1,1],[0,0,0,1],.oklab,0.25,[174, 174, 174, 255]), // modern-white-black
            ([1,1,1,1],[0,0,0,1],.oklab,0.5,[99, 99, 99, 255]), // modern-white-black
            ([1,1,1,1],[0,0,0,1],.oklab,0.75,[34, 34, 34, 255]), // modern-white-black
            ([1,1,1,1],[0,0,0,1],.sRGB,0.25,[191, 191, 191, 255]), // legacy-white-black
            ([1,1,1,1],[0,0,0,1],.sRGB,0.5,[128, 128, 128, 255]), // legacy-white-black
            ([1,1,1,1],[0,0,0,1],.sRGB,0.75,[64, 64, 64, 255]), // legacy-white-black
            ([1,0,0,0],[0,0,1,0.5],.oklab,0.25,[0, 0, 255, 32]), // modern-transparent-blue
            ([1,0,0,0],[0,0,1,0.5],.oklab,0.5,[0, 0, 255, 64]), // modern-transparent-blue
            ([1,0,0,0],[0,0,1,0.5],.oklab,0.75,[0, 0, 255, 96]), // modern-transparent-blue
            ([1,0,0,1],[0,0,1,1],.oklab,0.25,[198, 73, 109, 255]), // mixed-red-blue
            ([1,0,0,1],[0,0,1,1],.oklab,0.5,[140, 83, 162, 255]), // mixed-red-blue
            ([1,0,0,1],[0,0,1,1],.oklab,0.75,[81, 71, 210, 255]), // mixed-red-blue
            ([0.2,0.4,0.8,0.25],[0.8,0.1,0.3,0.75],.oklab,0.25,[143, 88, 143, 96]), // modern-fractional-alpha
            ([0.2,0.4,0.8,0.25],[0.8,0.1,0.3,0.75],.oklab,0.5,[175, 68, 112, 128]), // modern-fractional-alpha
            ([0.2,0.4,0.8,0.25],[0.8,0.1,0.3,0.75],.oklab,0.75,[192, 50, 91, 159]), // modern-fractional-alpha
        ]
        for (a,b,space,fraction,expected) in samples {
            let result=try XCTUnwrap(ControlColorMotion.interpolate(color(a),color(b),fraction:fraction,space:space).usingColorSpace(.sRGB))
            let actual=[result.redComponent,result.greenComponent,result.blueComponent,result.alphaComponent]
            for (index,pair) in zip(actual,expected).enumerated() {
                // Canvas premultiplied8bit unpremultiplication can differ by2RGB at low alpha.
                XCTAssertEqual(pair.0*255,CGFloat(pair.1),accuracy:index == 3 ? 0.51:2.1,"sample f=\(fraction) space=\(space) channel=\(index)")
            }
        }
    }
    func testPerPropertySpacesShareOneEaseClockAndKeepReversalAndOrdinarySuppression() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false
        defer { ViewEntrance.devReduceMotion=reduced }
        let owner=NSView(frame:NSRect(x:0,y:0,width:100,height:30)),window=MotionWindow(contentRect:NSRect(x:0,y:0,width:100,height:30),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=owner;defer { window.close() }
        var now:TimeInterval=100
        let motion=ControlColorMotion(in:owner,duration:0.15,interpolationSpaces:[.oklab],clock:{now})
        motion.set([.white,.clear],animated:false);motion.set([.black,.white],animated:true)
        now += 0.075
        let current=motion.colors,a=try XCTUnwrap(current[0].usingColorSpace(.sRGB)),f=current[1].alphaComponent
        XCTAssertEqual(f,0.8024033876,accuracy:0.0001)
        XCTAssertLessThan(a.redComponent,1-f-0.08) // Oklab differs from the default legacyRGB path.
        XCTAssertEqual(current[1].usingColorSpace(.sRGB)?.redComponent,1)
        motion.set([.black,.white],animated:true);XCTAssertEqual(motion.colors,current)
        motion.set([.white,.clear],animated:true)
        XCTAssertEqual(motion.colors,current)
        ViewEntrance.devReduceMotion=true;motion.set([.white,.clear],animated:true)
        XCTAssertFalse(motion.isAnimating);XCTAssertEqual(motion.colors,[NSColor.white.usingColorSpace(.sRGB)!,NSColor.clear.usingColorSpace(.sRGB)!])
    }
    func testActualDetachBackgroundUsesModernInterpolationButItsInsetLinesStayLegacy() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduced }
        for reduce in [false,true] {
            Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply();ViewEntrance.devReduceMotion=reduce
            let bar=WindowChromeBar(strip:TabStrip(),sidebar:TitlebarIconButton(),bell:TitlebarIconButton())
            let window=MotionWindow(contentRect:bar.bounds,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=bar;defer { window.close() }
            let from=Theme.c("titlebar").color,blue=Theme.blue,base=Theme.c("titlebar")
            let to=Theme.RGBA(r:blue.r*0.14+base.r*0.86,g:blue.g*0.14+base.g*0.86,b:blue.b*0.14+base.b*0.86).color
            bar.setPaneDropActive(true);RunLoop.main.run(until:Date(timeIntervalSinceNow:0.06))
            let colors=bar.displayedDropColors,progress=colors[1].alphaComponent
            XCTAssertGreaterThan(progress,0);XCTAssertLessThan(progress,1)
            let expected=ControlColorMotion.interpolate(from,to,fraction:progress,space:.oklab).usingColorSpace(.sRGB)!
            let actual=try XCTUnwrap(colors[0].usingColorSpace(.sRGB))
            XCTAssertEqual(actual.redComponent,expected.redComponent,accuracy:0.00001)
            XCTAssertEqual(actual.greenComponent,expected.greenComponent,accuracy:0.00001)
            XCTAssertEqual(actual.blueComponent,expected.blueComponent,accuracy:0.00001)
            XCTAssertEqual(colors[2].alphaComponent,Theme.c("accent-border").a*progress,accuracy:0.00001)
            bar.setPaneDropActive(false);XCTAssertEqual(bar.displayedDropColors[0],from.usingColorSpace(.sRGB))
        }
    }
}
