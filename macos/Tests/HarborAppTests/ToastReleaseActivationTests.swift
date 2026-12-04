import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ToastReleaseActivationTests: AppControllerTestCase {
    private final class Clock { var now:TimeInterval=100 }
    private func event(_ type:NSEvent.EventType,point:NSPoint,window:NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:99,clickCount:1,pressure:type == .leftMouseUp ? 0:1))
    }
    private func drain(_ window:NSWindow) {
        while let e=NSApp.nextEvent(matching:[.leftMouseUp,.leftMouseDragged],until:Date(),inMode:.default,dequeue:true) { (e.window ?? window).sendEvent(e) }
    }
    private func fixture(_ body:(NSWindow,NSView,Clock) throws -> Void) throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0;window.isMovableByWindowBackground=false;window.orderBack(nil)
        defer { OperationFeedback.dismissAll(in:window);window.close() }
        try body(window,try XCTUnwrap(window.contentView),Clock())
    }
    private func track(_ card:SftpToast,window:NSWindow,start:NSPoint,end:NSPoint,direct:Bool=false,during:@escaping ()->Void) throws {
        let up=try event(.leftMouseUp,point:end,window:window)
        let down=try event(.leftMouseDown,point:start,window:window)
        let inspect=Timer(timeInterval:0.01,repeats:false) { _ in during() }
        let release=Timer(timeInterval:0.03,repeats:false) { _ in NSApp.postEvent(up,atStart:true) }
        RunLoop.main.add(inspect,forMode:.common);RunLoop.main.add(release,forMode:.common)
        if direct { card.mouseDown(with:down) } else { window.sendEvent(down) }
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.06))
        inspect.invalidate();release.invalidate();drain(window)
    }
    func testTextIconAndPaddingDoNotDispatchBeforeReleaseAndThenFireOnce() throws {
        for part in ["padding","toast-title","toast-body","toast-source","toast-icon"] {
            try fixture { window,root,_ in
                var calls=0
                let card=SftpToast(text:"Message body",title:"Fixture notice",onBody:{calls+=1},reduceMotion:{true})
                OperationFeedback.show(card,from:root);root.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded()
                let point:NSPoint
                if part=="padding" { point=card.convert(NSPoint(x:4,y:30),to:nil) }
                else {
                    let child=try XCTUnwrap(card.subviews.first { $0.accessibilityIdentifier()==part })
                    point=child.convert(NSPoint(x:child.bounds.midX,y:child.bounds.midY),to:nil)
                }
                try track(card,window:window,start:point,end:point) {
                    XCTAssertEqual(calls,0,part);XCTAssertEqual(card.phase,.visible,part)
                }
                XCTAssertEqual(calls,1,part);XCTAssertEqual(card.phase,.removed,part)
            }
        }
    }
    func testDragOutCancelsAndCrossingActionAndBodyUsesTheCommonCardTarget() throws {
        for mode in ["outside","body-to-action","action-to-body","action"] {
            try fixture { window,root,_ in
                var bodies=0,actions=0
                let card=SftpToast(text:"Message body",title:"Fixture notice",action:"Undo",onAction:{actions+=1},onBody:{bodies+=1},reduceMotion:{true})
                OperationFeedback.show(card,from:root);root.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded()
                let bodyPoint=card.convert(NSPoint(x:4,y:30),to:nil),button=try XCTUnwrap(card.actionButton)
                let actionPoint=button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)
                let outside=card.convert(NSPoint(x:-25,y:30),to:nil)
                let start=mode=="action" || mode=="action-to-body" ? actionPoint:bodyPoint
                let end=mode=="outside" ? outside:mode=="action" || mode=="body-to-action" ? actionPoint:bodyPoint
                try track(card,window:window,start:start,end:end) { XCTAssertEqual(bodies,0);XCTAssertEqual(actions,0);XCTAssertEqual(card.phase,.visible) }
                XCTAssertEqual(actions,mode=="action" ? 1:0,mode)
                XCTAssertEqual(bodies,mode=="body-to-action" || mode=="action-to-body" ? 1:0,mode)
                XCTAssertEqual(card.phase,mode=="outside" ? .visible:.removed,mode)
            }
        }
    }
    func testExpiryAndReplacementWhileHeldRejectTheOldBodyCallback() throws {
        for mode in ["expire","replace"] {
            try fixture { window,root,clock in
                var calls=0
                let card=SftpToast(text:"Message body",onBody:{calls+=1},reduceMotion:{true},clock:{clock.now})
                OperationFeedback.show(card,from:root);root.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded()
                let point=card.convert(NSPoint(x:4,y:30),to:nil)
                var replacement:SftpToast?
                try track(card,window:window,start:point,end:point) {
                    if mode=="expire" { clock.now=106;card.tick() }
                    else { card.dismiss();let next=SftpToast(text:"Replacement",onBody:{calls+=100},reduceMotion:{true});OperationFeedback.show(next,from:root);replacement=next }
                }
                XCTAssertEqual(calls,0,mode)
                XCTAssertEqual(card.phase,mode=="expire" ? .exiting:.removed,mode)
                if let replacement { XCTAssertEqual(replacement.phase,.visible);XCTAssertNotNil(replacement.superview) }
            }
        }
    }
    func testHiddenDetachedForeignAndHiddenWindowDirectPressesCannotDispatch() throws {
        for mode in ["hidden","detached","foreign","window-hidden"] {
            try fixture { window,root,_ in
                var calls=0
                let card=SftpToast(text:"Message body",onBody:{calls+=1},reduceMotion:{true})
                OperationFeedback.show(card,from:root);root.layoutSubtreeIfNeeded()
                let point=card.convert(NSPoint(x:4,y:30),to:nil)
                let foreign=NSWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                if mode=="hidden" { card.isHidden=true }
                if mode=="detached" { card.removeFromSuperview() }
                if mode=="window-hidden" { window.orderOut(nil) }
                NSApp.postEvent(try event(.leftMouseUp,point:point,window:window),atStart:true)
                card.mouseDown(with:try event(.leftMouseDown,point:point,window:mode=="foreign" ? foreign:window))
                drain(window);XCTAssertEqual(calls,0,mode)
            }
        }
    }
    func testRealWindowNotificationRouteMarksReadAndSelectsItsTargetOnlyAfterRelease() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.alphaValue=0;window.orderBack(nil)
        defer { OperationFeedback.dismissAll(in:window);window.close();ViewEntrance.devReduceMotion=reduced }
        let root=try XCTUnwrap(window.contentView),center=NotifyCenter(system:NoopSystemNotifier())
        let target=WsTab(leaf:TermTab(title:"Target fixture",view:NSView()))
        window.appendTransferredTab(target);window.select(0)
        let id=center.post(kind:"ok",title:"Task complete",body:"Message body",targetID:target.id)
        let selected=window.tabs[window.selTab].id
        let card=SftpToast(text:"Message body",onBody:{center.markRead(id);window.selectNotificationTarget(target.id)},reduceMotion:{true})
        OperationFeedback.show(card,from:root);root.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded()
        let point=card.convert(NSPoint(x:4,y:30),to:nil)
        XCTAssertTrue(WindowOverlay.hit(in:window,at:point) === card)
        // The hidden themed window can absorb synthetic sendEvent for window
        // activation. Dispatch its proven hit directly; borderless fixtures
        // above verify the actual NSWindow pointer routing/tracking path.
        try track(card,window:window,start:point,end:point,direct:true) {
            XCTAssertEqual(center.unread,1);XCTAssertEqual(window.tabs[window.selTab].id,selected)
        }
        XCTAssertEqual(center.unread,0);XCTAssertTrue(window.tabs[window.selTab] === target);XCTAssertEqual(card.phase,.removed)
    }
}
