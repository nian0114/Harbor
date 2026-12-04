import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PanePointerLifecycleTests:AppControllerTestCase {
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private func fixture(_ body:(MainWindow,Workspace,TermTab,WorkspacePaneHeader)throws->Void) throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil)
        let source=IdleLeaf(title:"Source",view:NSView()),peer=IdleLeaf(title:"Peer",view:NSView())
        window.openWorkspace(leaves:[source,peer]);window.contentView!.layoutSubtreeIfNeeded()
        let workspace=try XCTUnwrap((window.tabs[window.selTab] as? WsTab)?.ws)
        let pane=try XCTUnwrap(source.view.superview as? WorkspacePaneView),header=try XCTUnwrap(pane.subviews.compactMap { $0 as? WorkspacePaneHeader }.first)
        defer { header.cancelDragTracking();window.cancelDocking();window.close();ViewEntrance.devReduceMotion=reduced }
        try body(window,workspace,source,header)
    }
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,
            context:nil,eventNumber:17,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
    }
    private func start(_ window:MainWindow,_ header:WorkspacePaneHeader) throws -> NSPoint {
        let point=header.convert(NSPoint(x:20,y:header.bounds.midY),to:nil),root=try XCTUnwrap(window.contentView)
        let hit=try XCTUnwrap(root.hitTest(root.convert(point,from:nil)));XCTAssertTrue(hit === header)
        hit.mouseDown(with:event(.leftMouseDown,point,window));return point
    }
    private func offset(_ p:NSPoint,_ x:CGFloat)->NSPoint { NSPoint(x:p.x+x,y:p.y) }
    func testPublicHeaderActivatesAtEightAndCommitsOnlyOnRelease() throws {
        try fixture { window,ws,source,header in
            let ids=ws.leavesList.map(\.wsLeafId),point=try start(window,header)
            header.mouseDragged(with:event(.leftMouseDragged,offset(point,7),window))
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.paneDragFeedback.ghost.superview)
            header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
            XCTAssertTrue(window.hasWorkspaceDragFeedback);XCTAssertTrue(window.paneDragFeedback.isActive)
            XCTAssertNotNil(window.paneDragFeedback.ghost.superview)
            XCTAssertEqual((source.view.superview as? WorkspacePaneView)?.alphaValue,0.42)
            let peer=try XCTUnwrap(ws.leavesList.first { $0 !== source }),pane=try XCTUnwrap(peer.view.superview)
            let target=pane.convert(NSPoint(x:pane.bounds.midX,y:pane.bounds.midY),to:nil)
            header.mouseDragged(with:event(.leftMouseDragged,target,window))
            XCTAssertNotNil(window.dockPreview.superview);XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids)
            header.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids.reversed())
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.dockPreview.superview)
            XCTAssertNil(window.paneDragFeedback.ghost.superview);XCTAssertTrue(window.areCursorRectsEnabled)
        }
    }
    func testResigningBeforeTheThresholdCancelsThePendingHeaderPress() throws {
        try fixture { window,ws,_,header in
            let ids=ws.leavesList.map(\.wsLeafId),point=try start(window,header)
            NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
            header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.paneDragFeedback.ghost.superview)
            header.mouseUp(with:event(.leftMouseUp,offset(point,8),window))
            XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids);XCTAssertTrue(window.areCursorRectsEnabled)
        }
    }
    func testDetachedHiddenAndObscuredHeadersCannotStartAProductionDrag() throws {
        for state in ["detached","hidden","obscured"] {
            try fixture { window,ws,_,header in
                let ids=ws.leavesList.map(\.wsLeafId),point=header.convert(NSPoint(x:20,y:header.bounds.midY),to:nil)
                if state=="detached" { header.removeFromSuperview() }
                if state=="hidden" { header.isHidden=true }
                if state=="obscured" { window.contentView!.addSubview(NSView(frame:window.contentView!.bounds)) }
                header.mouseDown(with:event(.leftMouseDown,point,window));header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
                XCTAssertFalse(window.hasWorkspaceDragFeedback,state);XCTAssertNil(window.paneDragFeedback.ghost.superview,state)
                header.mouseUp(with:event(.leftMouseUp,offset(point,8),window));XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids)
            }
        }
    }
    func testEventsFromAnotherWindowCannotStartOrCommitAPaneDrag() throws {
        for phase in ["press","release"] {
            try fixture { window,ws,source,header in
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                let ids=ws.leavesList.map(\.wsLeafId),point=header.convert(NSPoint(x:20,y:header.bounds.midY),to:nil)
                if phase=="press" {
                    header.mouseDown(with:event(.leftMouseDown,point,foreign));header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
                    XCTAssertFalse(window.hasWorkspaceDragFeedback)
                } else {
                    _=try start(window,header);header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
                    let peer=try XCTUnwrap(ws.leavesList.first { $0 !== source }),pane=try XCTUnwrap(peer.view.superview)
                    let target=pane.convert(NSPoint(x:pane.bounds.midX,y:pane.bounds.midY),to:nil)
                    header.mouseDragged(with:event(.leftMouseDragged,target,window));XCTAssertNotNil(window.dockPreview.superview)
                    header.mouseUp(with:event(.leftMouseUp,target,foreign))
                    XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.dockPreview.superview)
                }
                XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids)
            }
        }
    }
    func testEscapeCancelsAnActiveDragAndALateReleaseCannotChangeTheModel() throws {
        try fixture { window,ws,source,header in
            let ids=ws.leavesList.map(\.wsLeafId),point=try start(window,header)
            header.mouseDragged(with:event(.leftMouseDragged,offset(point,8),window))
            let escape=try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,
                context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
            window.sendEvent(escape)
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.paneDragFeedback.ghost.superview)
            let peer=try XCTUnwrap(ws.leavesList.first { $0 !== source }),pane=try XCTUnwrap(peer.view.superview)
            header.mouseUp(with:event(.leftMouseUp,pane.convert(NSPoint(x:pane.bounds.midX,y:pane.bounds.midY),to:nil),window))
            XCTAssertEqual(ws.leavesList.map(\.wsLeafId),ids);XCTAssertTrue(window.areCursorRectsEnabled)
        }
    }
    func testHoldingBelowThresholdDoesNotActivateAndButtonHitCannotArmTheHeader() throws {
        try fixture { window,_,_,header in
            let point=try start(window,header)
            header.mouseDragged(with:event(.leftMouseDragged,offset(point,7),window))
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.3))
            XCTAssertFalse(window.hasWorkspaceDragFeedback)
            header.mouseUp(with:event(.leftMouseUp,offset(point,7),window))
            func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
            let close=try XCTUnwrap(all(header).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="pane-close" })
            let p=close.convert(NSPoint(x:close.bounds.midX,y:close.bounds.midY),to:nil),root=try XCTUnwrap(window.contentView)
            let pane=try XCTUnwrap(header.superview as? WorkspacePaneView)
            pane.mouseEntered(with:event(.mouseMoved,p,window));root.layoutSubtreeIfNeeded()
            let hit=try XCTUnwrap(root.hitTest(root.convert(p,from:nil)))
            XCTAssertTrue(hit === close || hit.isDescendant(of:close));XCTAssertFalse(hit === header)
            // A late header delivery at a button's point cannot arm a drag.
            header.mouseDown(with:event(.leftMouseDown,p,window));header.mouseDragged(with:event(.leftMouseDragged,offset(p,8),window))
            XCTAssertFalse(window.hasWorkspaceDragFeedback);header.mouseUp(with:event(.leftMouseUp,offset(p,8),window))
        }
    }
}
