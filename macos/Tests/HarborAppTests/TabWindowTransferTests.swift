import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TabWindowTransferTests:XCTestCase {
    private func fixed(_ title:String) -> TermTab {
        let tab = TermTab(title:title,view:NSView()); tab.closable = false; return tab
    }
    func testTransferAndMoveBackRetainTheLiveSessionVTTerminalIdentityAndOutput() throws {
        let leaf = TermTab.local(rows:24,cols:80), tab = WsTab(leaf:leaf)
        tab.view.frame = NSRect(x:0,y:0,width:1000,height:600); tab.ws.layoutNow()
        leaf.startSession(); defer { tab.kill() }
        let session = try XCTUnwrap(leaf.session), vt = try XCTUnwrap(session.vt), terminal = try XCTUnwrap(leaf.term)
        let output = "transfer-output-fixture"
        output.withCString { hb_vt_feed(vt,$0,output.utf8.count) }
        _ = tab.rename("Custom transferred title"); leaf.watchOn = true
        let a = fixed("Vault A"), b = fixed("SFTP A"), c = fixed("Vault B"), d = fixed("SFTP B")
        let first = try XCTUnwrap(TabWindowTransfer.prepare(tab,source:[a,b,tab],selected:2,destination:[c,d],at:0))
        XCTAssertEqual(first.source.map(\.id),[a.id,b.id]); XCTAssertEqual(first.sourceSelection,0)
        XCTAssertEqual(first.destinationSelection,2); XCTAssertTrue(first.destination[2] === tab)
        let back = try XCTUnwrap(TabWindowTransfer.prepare(tab,source:first.destination,selected:2,destination:first.source,at:2))
        XCTAssertTrue(back.destination[2] === tab); XCTAssertTrue(tab.ws.focusedLeaf === leaf)
        XCTAssertTrue(leaf.session === session); XCTAssertTrue(leaf.term === terminal); XCTAssertEqual(session.vt,vt)
        XCTAssertTrue(session.alive); XCTAssertTrue(leaf.watchOn); XCTAssertEqual(tab.title,"Custom transferred title")
        let text = hb_vt_get_text(vt,0,0,23,79,false)
        let retained = text.map { String(cString:$0) } ?? ""
        if let text { free(text) }
        XCTAssertTrue(retained.contains(output))
    }
    func testAWholeWorkspaceKeepsItsModelPaneOrderAndFocusedPane() throws {
        let first = TermTab(title:"First",view:NSView()), second = TermTab(title:"Second",view:NSView())
        let tab = WsTab(leaves:[first,second]); defer { tab.kill() }
        let ids = tab.ws.leavesList.map(\.wsLeafId), model = tab.ws.model
        tab.ws.focus(try XCTUnwrap(tab.ws.leafById(second.wsLeafId)),grab:false)
        let destination = try XCTUnwrap(TabWindowTransfer.prepare(tab,source:[fixed("Vault"),tab],selected:1,destination:[fixed("Other Vault")],at:1))
        let moved = try XCTUnwrap(destination.destination.last as? WsTab)
        XCTAssertTrue(moved === tab); XCTAssertTrue(moved.ws.model === model)
        XCTAssertEqual(moved.ws.leavesList.map(\.wsLeafId),ids); XCTAssertTrue(moved.ws.focusedLeaf === second)
    }
    func testMovingABackgroundTabPreservesTheActualSourceSelectionAndDestinationOrder() throws {
        let pinned = fixed("Vault"), active = TermTab(title:"Active",view:NSView()), moving = TermTab(title:"Moving",view:NSView())
        let other = TermTab(title:"Destination session",view:NSView()), targetPinned = fixed("Other Vault")
        let plan = try XCTUnwrap(TabWindowTransfer.prepare(moving,source:[pinned,moving,active],selected:2,destination:[targetPinned,other],at:1))
        XCTAssertTrue(plan.source[plan.sourceSelection] === active)
        XCTAssertEqual(plan.destination.map(\.id),[targetPinned.id,moving.id,other.id])
        XCTAssertEqual(plan.destinationSelection,1)
    }
    func testPinnedMissingAndDuplicateTargetsAreRejectedBeforeAnyHandoff() {
        let pinned = fixed("Vault"), moving = TermTab(title:"Moving",view:NSView())
        XCTAssertNil(TabWindowTransfer.prepare(pinned,source:[pinned,moving],selected:0,destination:[],at:0))
        XCTAssertNil(TabWindowTransfer.prepare(moving,source:[pinned],selected:0,destination:[],at:0))
        XCTAssertNil(TabWindowTransfer.prepare(moving,source:[pinned,moving],selected:1,destination:[moving],at:0))
        let replacement = TermTab(title:"Replacement",view:NSView()); replacement.adoptEmptyTabIdentity(moving.id)
        XCTAssertNil(TabWindowTransfer.prepare(moving,source:[replacement],selected:0,destination:[],at:0))
        XCTAssertNil(TabWindowTransfer.prepare(moving,source:[moving],selected:0,destination:[replacement],at:0))
    }
    func testDetachmentRequiresLeavingTheWindowToleranceAndFitsBothScreenOrigins() {
        let original = NSRect(x:100,y:100,width:800,height:600)
        XCTAssertFalse(TabWindowDrag.isDetached(NSPoint(x:92,y:400),from:original))
        XCTAssertTrue(TabWindowDrag.isDetached(NSPoint(x:80,y:400),from:original))
        for screen in [NSRect(x:0,y:24,width:1440,height:876),NSRect(x:-1280,y:0,width:1280,height:800)] {
            for point in [NSPoint(x:screen.minX+1,y:screen.maxY-1),NSPoint(x:screen.maxX-1,y:screen.minY+1)] {
                let frame = TabWindowDrag.newWindowFrame(at:point,size:NSSize(width:1180,height:808),visibleFrame:screen)
                XCTAssertTrue(screen.contains(frame)); XCTAssertGreaterThan(frame.width,0); XCTAssertGreaterThan(frame.height,0)
            }
        }
    }
}
