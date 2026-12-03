import AppKit
import XCTest
@testable import Harbor

final class VMenuActivationTests: AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture() -> (NSWindow,NSView,NSView) {
        let root=FlippedView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let window=NSWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0;window.contentView=root;window.orderBack(nil)
        let anchor=NSView(frame:NSRect(x:400,y:144,width:40,height:32));root.addSubview(anchor)
        return (window,root,anchor)
    }
    private func click(_ item:NSView,in window:NSWindow,at local:NSPoint,releaseOutside:Bool) throws {
        let start=item.convert(local,to:nil)
        let end=releaseOutside ? item.convert(NSPoint(x:item.bounds.maxX+40,y:item.bounds.midY),to:nil) : start
        func event(_ type:NSEvent.EventType,_ point:NSPoint)->NSEvent {
            NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,
                windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
        }
        NSApp.postEvent(event(.leftMouseUp,end),atStart:true)
        if releaseOutside { NSApp.postEvent(event(.leftMouseDragged,end),atStart:true) }
        window.sendEvent(event(.leftMouseDown,start))
        // A disabled control leaves its queued releases for the application.
        while let pending=NSApp.nextEvent(matching:[.leftMouseUp,.leftMouseDragged],until:Date(),inMode:.default,dequeue:true) { window.sendEvent(pending) }
    }
    func testDraggingOutsideCancelsAndDismissesWithoutRunningTheAction() throws {
        let (window,root,anchor)=fixture();defer { VMenu.close();window.close() }
        var calls=0
        VMenu.show(anchor:anchor,entries:[VMenuEntry("Import fixture",fire:{ calls += 1 })])
        root.layoutSubtreeIfNeeded()
        let item=try XCTUnwrap(all(root).compactMap { $0 as? VMenuItem }.first)
        try click(item,in:window,at:NSPoint(x:4,y:item.bounds.midY),releaseOutside:true)
        XCTAssertEqual(calls,0,"A canceled press must not run the menu action")
        XCTAssertFalse(VMenu.isOpen(in:window),"Canceled click dismisses the menu, as the prototype document click does")
        XCTAssertFalse(item.accessibilityPerformPress())
        VMenu.show(anchor:anchor,entries:[VMenuEntry("Import fixture",fire:{ calls += 1 })]);root.layoutSubtreeIfNeeded()
        let next=try XCTUnwrap(all(root).compactMap { $0 as? VMenuItem }.first)
        let previous=calls
        try click(next,in:window,at:NSPoint(x:4,y:next.bounds.midY),releaseOutside:false)
        XCTAssertEqual(calls,previous+1)
        XCTAssertFalse(VMenu.isOpen(in:window))
        XCTAssertFalse(next.accessibilityPerformPress(),"A stale detached item cannot run again")
        XCTAssertEqual(calls,previous+1)
    }
    func testLabelAndPaddingDispatchOnceAndDisabledPressNeverRuns() throws {
        let (window,root,anchor)=fixture();defer { VMenu.close();window.close() }
        var calls=0
        for enabled in [false,true] {
            for labelHit in [false,true] {
                VMenu.show(anchor:anchor,entries:[VMenuEntry("Export fixture",enabled:enabled,fire:{ calls += 1 })]);root.layoutSubtreeIfNeeded()
                let item=try XCTUnwrap(all(root).compactMap { $0 as? VMenuItem }.first)
                let point=labelHit ? NSPoint(x:item.label.frame.midX,y:item.label.frame.midY) : NSPoint(x:4,y:item.bounds.midY)
                let previous=calls
                try click(item,in:window,at:point,releaseOutside:false)
                XCTAssertEqual(calls,previous+(enabled ? 1:0))
                XCTAssertEqual(VMenu.isOpen(in:window),!enabled)
            }
        }
    }
}
