import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class PickerDetachTests:XCTestCase {
    private func command(_ command:String,session:Session) {
        command.withCString { hb_session_write(session.sess,$0,command.utf8.count) }
    }
    private func waitFor(_ marker:String,in terminal:TerminalView) -> Bool {
        let deadline=Date(timeIntervalSinceNow:3)
        repeat {
            if (terminal.accessibilityValue() as? String)?.contains(marker) == true { return true }
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        } while Date()<deadline
        return false
    }
    func testEmptyPickerClosesWithoutATabAndRetainsTheLiveTerminalWhenSourceDemotes() throws {
        let leaf=TermTab.local(rows:24,cols:80),source=WsTab(leaf:leaf)
        source.view.frame=NSRect(x:0,y:0,width:1000,height:700);leaf.startSession();defer { source.kill() }
        let session=try XCTUnwrap(leaf.session),terminal=try XCTUnwrap(leaf.term),vt=try XCTUnwrap(session.vt)
        XCTAssertTrue(source.ws.splitFocused(horizontal:true));source.ws.layoutNow()
        let picker=try XCTUnwrap(source.ws.focusedLeaf as? WorkspacePickerTab),id=picker.wsLeafId
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:id))
        XCTAssertEqual(source.ws.paneCount,1);XCTAssertNil(source.ws.pages[id]);XCTAssertNil(source.ws.model.leaf(id))
        XCTAssertTrue(source.ws.focusedLeaf === leaf);XCTAssertTrue(leaf.wsLeaf === source.ws)
        XCTAssertTrue(source.term === terminal);XCTAssertTrue(source.session === session);XCTAssertEqual(source.title,leaf.title)
        XCTAssertTrue(session.alive);XCTAssertEqual(session.vt,vt);XCTAssertTrue(leaf.session === session)
        XCTAssertNil(picker.wsLeaf);XCTAssertNil(picker.session)
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:id));XCTAssertEqual(source.ws.paneCount,1)
    }
    func testPickerRemovalFromThreeSlotsKeepsOtherChoicesAndLastSlotCannotBeDetached() throws {
        let first=WorkspacePickerTab(),source=WsTab(leaf:first)
        source.view.frame=NSRect(x:0,y:0,width:1000,height:700)
        XCTAssertTrue(source.ws.splitFocused(horizontal:true));XCTAssertTrue(source.ws.splitFocused(horizontal:true))
        let leaves=source.ws.leavesList,picker=leaves[1],survivors=[leaves[0],leaves[2]]
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:UUID()))
        XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),leaves.map(\.wsLeafId))
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:picker.wsLeafId))
        XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),survivors.map(\.wsLeafId))
        XCTAssertTrue(source.ws.leavesList.allSatisfy { $0.session==nil && $0.wsLeaf === source.ws })
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:survivors[1].wsLeafId))
        let final=try XCTUnwrap(source.ws.focusedLeaf)
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:final.wsLeafId))
        XCTAssertEqual(source.ws.paneCount,1);XCTAssertTrue(source.ws.focusedLeaf === final)
        XCTAssertTrue(final.wsLeaf === source.ws);XCTAssertNil(final.session)
    }
    func testActualTerminalTransferKeepsBothSessionsVTAndTerminalIdentity() throws {
        let moving=TermTab.local(rows:24,cols:80),remaining=TermTab.local(rows:24,cols:80),source=WsTab(leaves:[remaining,moving])
        source.view.frame=NSRect(x:0,y:0,width:1000,height:700);source.ws.layoutNow()
        moving.startSession();remaining.startSession();defer { source.kill();moving.kill() }
        let session=try XCTUnwrap(moving.session),peer=try XCTUnwrap(remaining.session),terminal=try XCTUnwrap(moving.term),vt=try XCTUnwrap(session.vt)
        command("printf 'HARBOR_%s\\n' BEFORE_DETACH\r",session:session)
        XCTAssertTrue(waitFor("HARBOR_BEFORE_DETACH",in:terminal))
        let detached=try XCTUnwrap(MainWindow.takeDetachedPaneTab(from:source.ws,id:moving.wsLeafId));defer { detached.kill() }
        detached.view.frame=NSRect(x:0,y:0,width:1000,height:700);detached.ws.layoutNow()
        XCTAssertEqual(source.ws.paneCount,1);XCTAssertTrue(source.ws.focusedLeaf === remaining)
        XCTAssertTrue(remaining.session === peer);XCTAssertTrue(peer.alive)
        XCTAssertTrue(detached.ws.focusedLeaf === moving);XCTAssertTrue(moving.wsLeaf === detached.ws)
        XCTAssertTrue(detached.session === session);XCTAssertTrue(detached.term === terminal)
        XCTAssertEqual(session.vt,vt);XCTAssertTrue(session.alive);XCTAssertEqual(detached.ws.paneCount,1)
        XCTAssertTrue((terminal.accessibilityValue() as? String)?.contains("HARBOR_BEFORE_DETACH") == true)
        command("printf 'HARBOR_%s\\n' AFTER_DETACH\r",session:session)
        XCTAssertTrue(waitFor("HARBOR_AFTER_DETACH",in:terminal))
        XCTAssertNil(source.ws.pages[moving.wsLeafId]);XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:moving.wsLeafId))
    }
    func testConnectingTerminalIsNotMistakenForAnEmptyHostChoice() throws {
        let connecting=TermTab(title:"Connecting",view:NSView()),source=WsTab(leaf:connecting)
        source.view.frame=NSRect(x:0,y:0,width:1000,height:700);XCTAssertTrue(source.ws.splitFocused(horizontal:true))
        let detached=try XCTUnwrap(MainWindow.takeDetachedPaneTab(from:source.ws,id:connecting.wsLeafId))
        XCTAssertTrue(detached.ws.focusedLeaf === connecting);XCTAssertNil(connecting.session)
        XCTAssertTrue(source.ws.focusedLeaf is WorkspacePickerTab);XCTAssertEqual(source.ws.paneCount,1)
    }
}
