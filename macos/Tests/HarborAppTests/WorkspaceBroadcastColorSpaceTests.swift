import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceBroadcastColorSpaceTests:XCTestCase {
    private final class MotionWindow:NSWindow { var simulatedVisible=false;override var isVisible:Bool { simulatedVisible } }
    private func channels(_ color:NSColor) throws -> [CGFloat] {
        let c=try XCTUnwrap(color.usingColorSpace(.sRGB));return[c.redComponent,c.greenComponent,c.blueComponent]
    }
    func testModernEndpointSurvivesReversalThenSettledLegacyHoverUsesRGB() throws {
        let saved=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false;defer { ViewEntrance.devReduceMotion=saved }
        let owner=NSView(frame:NSRect(x:0,y:0,width:100,height:30)),window=MotionWindow(contentRect:owner.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=owner;window.simulatedVisible=true
        defer { window.simulatedVisible=false;window.close() }
        var now:TimeInterval=100
        let motion=ControlColorMotion(in:owner,duration:0.15,clock:{now})
        motion.set([.white,.clear],animated:false)
        motion.set([.black,.white],animated:true,interpolationSpaces:[.oklab,.sRGB])
        now += 0.075
        let first=motion.colors,f=first[1].alphaComponent
        XCTAssertLessThan(try channels(first[0])[0],1-f-0.08)
        motion.set([.white,.clear],animated:true)
        XCTAssertEqual(motion.colors,first)
        now += 0.04
        let interrupted=motion.colors
        motion.set([.black,.white],animated:true)
        XCTAssertEqual(motion.colors,interrupted)
        now += 0.18
        XCTAssertEqual(motion.colors[0],NSColor.black.usingColorSpace(.sRGB))
        // The previous modern trajectory has now settled at a legacy target.
        motion.set([.white,.clear],animated:true)
        now += 0.075
        let legacy=motion.colors,progress=1-legacy[1].alphaComponent
        XCTAssertEqual(try channels(legacy[0])[0],progress,accuracy:0.000001)
        owner.isHidden=true;motion.set([.black,.white],animated:false)
        XCTAssertFalse(motion.isAnimating)
    }
    func testActualBroadcastUsesModernMixTransitionsButLegacyHoverAndForeground() throws {
        let saved=ViewEntrance.devReduceMotion;defer { ViewEntrance.devReduceMotion=saved }
        for reduce in [false,true] { for name in ["harbor","paper-warm","catppuccin"] { for route in ["on","off","hover"] {
            ViewEntrance.devReduceMotion=reduce
            let button=WorkspaceStatusButton("Broadcast",icon:"broadcast",kind:.broadcast,target:nil,action:#selector(NSObject.description))
            button.applyTheme(TermTheme.for(name));button.isOn=route == "off"
            let window=MotionWindow(contentRect:NSRect(x:0,y:0,width:200,height:40),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;let root=try XCTUnwrap(window.contentView);root.addSubview(button)
            defer { window.simulatedVisible=false;window.close() }
            let from=button.visualStyle;window.simulatedVisible=true
            if route == "hover" { button.mouseEntered(with:NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)!) }
            else { button.isOn=route == "on" }
            let to=button.visualStyle
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.045))
            let label=try XCTUnwrap(button.subviews.first as? WorkspaceChromeLabel)
            let start=try channels(from.foreground.color),end=try channels(to.foreground.color),actual=try channels(try XCTUnwrap(label.textColor))
            let index=(0..<3).max { abs(end[$0]-start[$0])<abs(end[$1]-start[$1]) }!
            let progress:CGFloat
            if abs(end[index]-start[index]) > 0.000001 {
                progress=(actual[index]-start[index])/(end[index]-start[index])
            } else {
                // Paper Warm's hover foreground equals its title. Its legacy
                // background still supplies the same eased phase.
                XCTAssertEqual(route,"hover")
                let a=try channels(from.background.color),b=try channels(to.background.color)
                let shown=try channels(try XCTUnwrap(NSColor(cgColor:try XCTUnwrap(button.layer?.backgroundColor))))
                let c=(0..<3).max { abs(b[$0]-a[$0])<abs(b[$1]-a[$1]) }!
                progress=(shown[c]-a[c])/(b[c]-a[c])
            }
            XCTAssertGreaterThan(progress,0);XCTAssertLessThan(progress,1)
            for c in 0..<3 { XCTAssertEqual(actual[c],start[c]+(end[c]-start[c])*progress,accuracy:0.00001,"foreground remains legacy RGB") }
            for (cg,a,b) in [(button.layer?.backgroundColor,from.background,to.background),(button.layer?.borderColor,from.border,to.border)] {
                let value=try channels(try XCTUnwrap(NSColor(cgColor:try XCTUnwrap(cg))))
                let expected=try channels(ControlColorMotion.interpolate(a.color,b.color,fraction:progress,space:route == "hover" ? .sRGB:.oklab))
                for c in 0..<3 { XCTAssertEqual(value[c],expected[c],accuracy:0.00001,"\(name)/\(route)/reduce\(reduce)/channel\(c)") }
            }
        } } }
    }
}
