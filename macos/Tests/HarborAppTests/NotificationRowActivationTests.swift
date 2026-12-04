import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationRowActivationTests: AppControllerTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    private func fixture(_ body: (NSWindow, NotifyCenter, NotifyPanel, NotifRow, UUID, UUID) throws -> Void) throws {
        let center=NotifyCenter(system:NoopSystemNotifier()),target=UUID()
        let id=center.post(kind:"info",title:"Target notice",body:"Full original message",targetID:target)
        let root=FlippedView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let window=NSWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.isMovableByWindowBackground=false;window.alphaValue=0
        window.contentView=root;window.orderBack(nil)
        defer { window.close() }
        let panel=NotifyPanel(center:center);root.addSubview(panel)
        panel.frame=NSRect(origin:NSPoint(x:1008,y:50),size:panel.fittedSize(width:380,maximumHeight:480))
        root.layoutSubtreeIfNeeded()
        let row=try XCTUnwrap(all(panel).compactMap { $0 as? NotifRow }.first)
        try body(window,center,panel,row,id,target)
    }
    private func event(_ type:NSEvent.EventType,at point:NSPoint,in window:NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,
            context:nil,eventNumber:99,clickCount:1,pressure:type == .leftMouseUp ? 0:1))
    }
    private func click(_ row:NotifRow,at local:NSPoint,in window:NSWindow,outside:Bool=false) throws {
        let start=row.convert(local,to:nil)
        let end=outside ? row.convert(NSPoint(x:row.bounds.maxX+30,y:row.bounds.midY),to:nil):start
        NSApp.postEvent(try event(.leftMouseUp,at:end,in:window),atStart:true)
        if outside { NSApp.postEvent(try event(.leftMouseDragged,at:end,in:window),atStart:true) }
        window.sendEvent(try event(.leftMouseDown,at:start,in:window))
        while let pending=NSApp.nextEvent(matching:[.leftMouseUp,.leftMouseDragged],until:Date(),inMode:.default,dequeue:true) { window.sendEvent(pending) }
    }
    private func rejectedPress(_ row:NotifRow,in source:NSWindow) throws {
        let point=row.convert(NSPoint(x:4,y:row.bounds.midY),to:nil)
        // Always supply a release so a future broken guard fails assertions
        // instead of hanging inside native button tracking.
        NSApp.postEvent(try event(.leftMouseUp,at:point,in:row.window ?? source),atStart:true)
        row.mouseDown(with:try event(.leftMouseDown,at:point,in:source))
        while let pending=NSApp.nextEvent(matching:.leftMouseUp,until:Date(),inMode:.default,dequeue:true) {
            (pending.window ?? source).sendEvent(pending)
        }
    }
    func testDraggingOutsideDoesNotMarkReadOrNavigate() throws {
        try fixture { window,center,panel,row,id,_ in
            var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
            try click(row,at:NSPoint(x:4,y:row.bounds.midY),in:window,outside:true)
            XCTAssertEqual(center.items.first { $0.id==id }?.unread,true)
            XCTAssertTrue(jumps.isEmpty)
            XCTAssertTrue(row.window === window)
        }
    }
    func testTextIconAndPaddingEachReleaseOneStableNotification() throws {
        for part in ["padding","notif-row-tile","notif-row-title","notif-row-body","notif-row-time"] {
            try fixture { window,center,panel,row,id,target in
                var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
                let point:NSPoint
                if part=="padding" { point=NSPoint(x:4,y:row.bounds.midY) }
                else {
                    let view=try XCTUnwrap(all(row).first { $0.accessibilityIdentifier()==part })
                    point=row.convert(NSPoint(x:view.bounds.midX,y:view.bounds.midY),from:view)
                }
                let hit=row.hitTest(row.convert(point,to:row.superview))
                XCTAssertTrue(hit === row,"Decorative text/icon must belong to the whole notification click")
                try click(row,at:point,in:window)
                XCTAssertEqual(center.items.first { $0.id==id }?.unread,false)
                XCTAssertEqual(jumps,[target])
            }
        }
    }
    func testDetachedRebuiltAndHiddenRowsCannotDispatchThroughOldCallbacks() throws {
        for state in ["replaced","reparented","cleared","hidden","detached"] {
            try fixture { window,center,panel,row,id,_ in
                var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
                if state=="replaced" || state=="reparented" { center.post(kind:"ok",title:"New notice",body:"Message",targetID:nil) }
                if state=="reparented" { window.contentView!.addSubview(row) }
                if state=="cleared" { center.clear() }
                if state=="hidden" { panel.isHidden=true }
                if state=="detached" { panel.removeFromSuperview() }
                try rejectedPress(row,in:window)
                XCTAssertTrue(jumps.isEmpty,state)
                if state != "cleared" { XCTAssertEqual(center.items.first { $0.id==id }?.unread,true,state) }
                XCTAssertFalse(row.accessibilityPerformPress(),state)
            }
        }
    }
    func testAccessiblePressPreservesSourceTextAndRejectsTheOldRowAfterRebuild() throws {
        try fixture { _,center,panel,row,id,target in
            var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
            XCTAssertEqual(row.accessibilityLabel(),"Target notice")
            XCTAssertTrue(row.accessibilityHelp()?.contains("Full original message") == true)
            XCTAssertTrue(row.accessibilityPerformPress())
            XCTAssertEqual(jumps,[target]);XCTAssertEqual(center.items.first { $0.id==id }?.unread,false)
            XCTAssertFalse(row.accessibilityPerformPress())
            (row as? NSButton)?.performClick(nil)
            XCTAssertEqual(jumps,[target])
        }
    }
    func testDisabledHiddenWindowAndForeignWindowPressesDoNotActivate() throws {
        for state in ["disabled","hidden-window","foreign-window"] {
            try fixture { window,center,panel,row,id,_ in
                var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                if state=="disabled" { row.isEnabled=false }
                if state=="hidden-window" { window.orderOut(nil) }
                let source=state=="foreign-window" ? foreign:window
                try rejectedPress(row,in:source)
                if state != "foreign-window" {
                    XCTAssertFalse(row.accessibilityPerformPress())
                    row.performClick(nil)
                }
                XCTAssertTrue(jumps.isEmpty,state)
                XCTAssertEqual(center.items.first { $0.id==id }?.unread,true,state)
            }
        }
    }
    func testRefreshDuringNativeTrackingCancelsTheOriginalTarget() throws {
        try fixture { window,center,panel,row,id,_ in
            var jumps:[UUID]=[];panel.onJump={ jumps.append($0) }
            let start=row.convert(NSPoint(x:4,y:row.bounds.midY),to:nil)
            let up=try event(.leftMouseUp,at:start,in:window)
            var unreadAtRefresh:Bool?
            let refresh=Timer(timeInterval:0.01,repeats:false) { _ in
                unreadAtRefresh=center.items.first { $0.id==id }?.unread
                center.post(kind:"ok",title:"New while held",body:"Message",targetID:nil)
            }
            let release=Timer(timeInterval:0.03,repeats:false) { _ in NSApp.postEvent(up,atStart:true) }
            RunLoop.main.add(refresh,forMode:.common);RunLoop.main.add(release,forMode:.common)
            window.sendEvent(try event(.leftMouseDown,at:start,in:window))
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.08))
            refresh.invalidate();release.invalidate()
            while let pending=NSApp.nextEvent(matching:.leftMouseUp,until:Date(),inMode:.default,dequeue:true) { window.sendEvent(pending) }
            XCTAssertEqual(unreadAtRefresh,true,"Pressing must not activate before release")
            XCTAssertTrue(jumps.isEmpty)
            XCTAssertEqual(center.items.first { $0.id==id }?.unread,true)
        }
    }
}
