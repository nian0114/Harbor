import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergePointerTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,WsTab,WsTab,TabCell)throws->Void) throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.alphaValue=1;window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        let leaves=(0..<2).map { _ in TermTab.local(rows:24,cols:80) },sessions=(0..<2).map { _ in Session(shell:"/bin/cat",rows:24,cols:80,scrollback:100) }
        for (leaf,session) in zip(leaves,sessions) { leaf.session=session;leaf.term?.session=session }
        let source=WsTab(leaf:leaves[0]),peer=WsTab(leaf:leaves[1])
        window.appendTransferredTab(source);window.appendTransferredTab(peer);window.selectTab(source);window.applySettings()
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded()
        let cell=try XCTUnwrap(all(window.strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+source.id.uuidString })
        defer { window.cancelDocking();window.close();sessions.forEach { $0.close() };ViewEntrance.devReduceMotion=reduced }
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.15))
        try body(window,source,peer,cell)
    }
    private func event(_ type:NSEvent.EventType,_ p:NSPoint,_ window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:17,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
    }
    private func point(_ window:MainWindow,_ tab:WsTab) throws -> NSPoint {
        let r=try XCTUnwrap(window.strip.rectForTab(tab.id));return NSPoint(x:r.minX+20,y:r.midY)
    }
    private func start(_ window:MainWindow,_ source:WsTab,_ cell:TabCell) throws -> NSPoint {
        let p=try point(window,source),root=try XCTUnwrap(window.contentView),hit=try XCTUnwrap(root.hitTest(root.convert(p,from:nil)))
        XCTAssertTrue(hit === cell);hit.mouseDown(with:event(.leftMouseDown,p,window));return p
    }
    private func shifted(_ p:NSPoint,_ x:CGFloat)->NSPoint { NSPoint(x:p.x+x,y:p.y) }
    func testHoverKeepsTheActiveTabAndReleaseMergesTheOriginalSessionsOnce() throws {
        try fixture { window,source,peer,cell in
            let active=window.tabs[window.selTab].id,leaves=[source.ws.focusedLeaf!,peer.ws.focusedLeaf!],sessions=[source.session,peer.session],terms=[source.term,peer.term]
            let p=try start(window,source,cell)
            cell.mouseDragged(with:event(.leftMouseDragged,shifted(p,9),window));XCTAssertNil(window.strip.terminalDragSource)
            cell.mouseDragged(with:event(.leftMouseDragged,shifted(p,10),window));XCTAssertEqual(window.strip.terminalDragSource,source.id)
            let target=try point(window,peer);cell.mouseDragged(with:event(.leftMouseDragged,target,window))
            XCTAssertEqual(window.tabs[window.selTab].id,active);XCTAssertEqual(window.strip.terminalMergeTarget,peer.id)
            XCTAssertEqual(source.ws.paneCount,1);XCTAssertEqual(peer.ws.paneCount,1)
            cell.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertFalse(window.tabs.contains { $0 === source });XCTAssertTrue(window.tabs[window.selTab] === peer);XCTAssertEqual(peer.ws.paneCount,2)
            for i in 0..<2 { XCTAssertTrue(leaves[i].session === sessions[i]);XCTAssertTrue(leaves[i].term === terms[i]);XCTAssertTrue(leaves[i].wsLeaf === peer.ws);XCTAssertTrue(sessions[i]?.alive == true) }
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.strip.terminalMergeTarget)
            cell.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(peer.ws.paneCount,2)
        }
    }
    func testForeignPressAndReleaseCannotArmOrCommitAMerge() throws {
        for phase in ["press","release"] {
            try fixture { window,source,peer,cell in
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                let p=try point(window,source),target=try point(window,peer),ids=window.tabs.map(\.id)
                if phase=="press" {
                    cell.mouseDown(with:event(.leftMouseDown,p,foreign));cell.mouseDragged(with:event(.leftMouseDragged,target,window))
                    XCTAssertFalse(window.hasWorkspaceDragFeedback)
                } else {
                    _=try start(window,source,cell);cell.mouseDragged(with:event(.leftMouseDragged,target,window));XCTAssertEqual(window.strip.terminalMergeTarget,peer.id)
                    cell.mouseUp(with:event(.leftMouseUp,target,foreign))
                    XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(peer.ws.paneCount,1)
                }
            }
        }
    }
    func testResigningBeforeTenPointsDiscardsThePendingTabPress() throws {
        try fixture { window,source,peer,cell in
            _=try start(window,source,cell)
            NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
            let target=try point(window,peer);cell.mouseDragged(with:event(.leftMouseDragged,target,window))
            XCTAssertFalse(window.hasWorkspaceDragFeedback);XCTAssertNil(window.strip.terminalMergeTarget)
            cell.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(peer.ws.paneCount,1);XCTAssertTrue(window.tabs.contains { $0 === source })
        }
    }
    func testStaleHiddenDisabledDetachedAndObscuredSourceCellsCannotBegin() throws {
        for state in ["hidden","disabled","detached","obscured","same-id-replacement"] {
            try fixture { window,source,peer,cell in
                let p=try point(window,source),target=try point(window,peer)
                switch state {
                case "hidden": cell.isHidden=true
                case "disabled": cell.isEnabled=false
                case "detached": cell.removeFromSuperview()
                case "obscured": window.contentView!.addSubview(NSView(frame:window.contentView!.bounds))
                case "same-id-replacement":
                    let replacement=NewTab();replacement.adoptEmptyTabIdentity(source.id)
                    let i=try XCTUnwrap(window.tabs.firstIndex { $0 === source });window.tabs[i]=replacement;window.strip.tabs=window.tabs
                default: break
                }
                let expectedIDs=window.tabs.map(\.id)
                cell.mouseDown(with:event(.leftMouseDown,p,window));cell.mouseDragged(with:event(.leftMouseDragged,target,window))
                XCTAssertFalse(window.hasWorkspaceDragFeedback,state);XCTAssertNil(window.strip.terminalMergeTarget,state)
                cell.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(peer.ws.paneCount,1,state);XCTAssertEqual(window.tabs.map(\.id),expectedIDs,state)
            }
        }
    }
    func testDisablingThenReenablingTheSourceDuringAHoldCancelsItsOldRelease() throws {
        try fixture { window,source,peer,cell in
            _=try start(window,source,cell);cell.isEnabled=false;cell.isEnabled=true
            let target=try point(window,peer);cell.mouseDragged(with:event(.leftMouseDragged,target,window));cell.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertEqual(peer.ws.paneCount,1);XCTAssertTrue(window.tabs.contains { $0 === source });XCTAssertFalse(window.hasWorkspaceDragFeedback)
        }
    }
    func testCurrentCompactSourceSurvivesMetadataRefreshAndCanStillMerge() throws {
        try fixture { window,source,peer,cell in
            window.selectTab(peer);window.strip.displayMode = .always;window.contentView!.layoutSubtreeIfNeeded()
            XCTAssertEqual(cell.bounds.width,34)
            let p=try start(window,source,cell)
            cell.mouseDragged(with:event(.leftMouseDragged,shifted(p,9),window))
            window.strip.reloadMetadata();window.contentView!.layoutSubtreeIfNeeded()
            cell.mouseDragged(with:event(.leftMouseDragged,shifted(p,10),window))
            XCTAssertEqual(window.strip.terminalDragSource,source.id);XCTAssertEqual(cell.alphaValue,0.45)
            let target=try point(window,peer);cell.mouseDragged(with:event(.leftMouseDragged,target,window))
            XCTAssertTrue(window.tabs[window.selTab] === peer);XCTAssertEqual(window.strip.terminalMergeTarget,peer.id)
            cell.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(peer.ws.paneCount,2)
        }
    }
}
