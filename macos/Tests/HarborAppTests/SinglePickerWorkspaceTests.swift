import AppKit
import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class SinglePickerWorkspaceTests:XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func lonePicker()->(WsTab,WorkspacePickerTab) {
        let first=TermTab.local(rows:24,cols:80),tab=WsTab(leaf:first)
        tab.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        XCTAssertTrue(tab.ws.splitFocused(horizontal:true))
        let picker=tab.ws.focusedLeaf as! WorkspacePickerTab
        XCTAssertTrue(tab.ws.closeLeaf(first.wsLeafId));tab.ws.layoutNow()
        return (tab,picker)
    }
    private func checkWorkspace(_ tab:WsTab,leaf:TermTab,buttons:Int) throws {
        let pane=try XCTUnwrap(leaf.view.superview as? WorkspacePaneView),header=try XCTUnwrap(pane.subviews.first as? WorkspacePaneHeader)
        XCTAssertEqual(tab.title,L("工作区"));XCTAssertEqual(tab.iconName,"cols")
        XCTAssertFalse(header.isHidden);XCTAssertGreaterThan(header.frame.height,20)
        XCTAssertEqual(header.preferredHeight,buttons==0 ? 28.5 : 31.5)
        XCTAssertEqual(pane.layer?.cornerRadius,8);XCTAssertNotEqual(pane.layer?.borderColor,NSColor.clear.cgColor)
        let status=try XCTUnwrap(all(tab.view).first { $0.accessibilityIdentifier()=="terminal-status" })
        XCTAssertEqual(status.frame.height,33)
        let box=tab.view.convert(pane.bounds,from:pane)
        XCTAssertEqual(box.minX,6);XCTAssertEqual(box.width,1388)
        let visible=try XCTUnwrap(pane.actionGroup).arrangedSubviews.filter { !$0.isHidden }
        XCTAssertEqual(visible.count,buttons)
        XCTAssertFalse(all(tab.view).filter { $0.accessibilityIdentifier()=="workspace-broadcast" }.first!.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(all(pane).filter { $0.accessibilityIdentifier()=="pane-close" }.first!.isHidden)
    }
    func testLastPickerRetainsWorkspaceHeaderBorderFooterAndTabIdentity() throws {
        let (tab,picker)=lonePicker();try checkWorkspace(tab,leaf:picker,buttons:0)
        XCTAssertEqual(tab.ws.paneCount,1);XCTAssertTrue(tab.ws.focusedLeaf === picker)
        XCTAssertTrue(tab.allSessions.isEmpty);XCTAssertFalse(tab.ws.broadcast)
    }
    func testChoosingARealSessionInTheLastPickerRetainsWorkspaceUntilRemovalDemotesIt() throws {
        let (tab,picker)=lonePicker(),real=TermTab.local(rows:24,cols:80);defer { tab.kill() }
        let id=picker.wsLeafId
        tab.ws.replacePicker(picker,with:real);tab.ws.layoutNow()
        try checkWorkspace(tab,leaf:real,buttons:2)
        XCTAssertEqual(real.wsLeafId,id);XCTAssertNotNil(real.session)
        let session=real.session,other=WsTab(leaf:TermTab.local(rows:24,cols:80))
        XCTAssertFalse(MainWindow.terminalTabDragIsEligible(tab.id,tabs:[tab,other]))
        let strip=TabStrip();strip.frame=NSRect(x:0,y:0,width:1400,height:52);strip.tabs=[tab,other];strip.selected=0;strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(all(strip).contains { $0.accessibilityIdentifier()=="tab-watch-"+tab.id.uuidString })
        XCTAssertTrue(tab.ws.splitFocused(horizontal:false))
        let extra=try XCTUnwrap(tab.ws.focusedLeaf as? WorkspacePickerTab)
        XCTAssertTrue(tab.ws.closeLeaf(extra.wsLeafId));tab.ws.layoutNow()
        XCTAssertEqual(tab.title,real.title);XCTAssertTrue(real.view.superview!.subviews.first!.isHidden)
        XCTAssertEqual(all(tab.view).first { $0.accessibilityIdentifier()=="terminal-status" }?.frame.height,27)
        XCTAssertTrue(real.session === session)
        XCTAssertTrue(MainWindow.terminalTabDragIsEligible(tab.id,tabs:[tab,other]))
    }
    func testDirectPickerSeedAlsoUsesWorkspacePresentation() throws {
        let picker=WorkspacePickerTab(),tab=WsTab(leaf:picker)
        tab.view.frame=NSRect(x:0,y:0,width:1400,height:848);tab.ws.layoutNow()
        try checkWorkspace(tab,leaf:picker,buttons:0)
        XCTAssertTrue(tab.ws.isWorkspace);XCTAssertTrue(tab.allSessions.isEmpty)
    }
    func testLonePickerCanSplitAgainAndRetainsItsOriginalSlot() throws {
        let (tab,picker)=lonePicker(),id=picker.wsLeafId
        XCTAssertTrue(tab.ws.splitFocused(horizontal:false));XCTAssertEqual(tab.ws.paneCount,2)
        XCTAssertTrue(tab.ws.pages[id] === picker)
        let extra=try XCTUnwrap(tab.ws.focusedLeaf)
        XCTAssertTrue(tab.ws.closeLeaf(extra.wsLeafId));tab.ws.layoutNow()
        try checkWorkspace(tab,leaf:picker,buttons:0)
        XCTAssertTrue(tab.allSessions.isEmpty)
    }
}

final class SinglePickerWorkspaceControllerTests:AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testLateHeadCloseCannotCloseTheLastSlotButExplicitTabClosureStillWorks() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let first=TermTab.local(rows:24,cols:80),source=WsTab(leaf:first)
        window.appendTransferredTab(source);XCTAssertTrue(source.ws.splitFocused(horizontal:true))
        let picker=try XCTUnwrap(source.ws.focusedLeaf as? WorkspacePickerTab)
        let close=try XCTUnwrap(all(picker.view.superview!).first { $0.accessibilityIdentifier()=="pane-close" } as? NSButton)
        XCTAssertTrue(source.ws.closeLeaf(first.wsLeafId))
        let ids=window.tabs.map(\.id)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(close.action),to:close.target,from:close))
        XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertTrue(window.tabs[window.selTab] === source)
        source.ws.closeFocused()
        XCTAssertFalse(window.tabs.contains { $0 === source });XCTAssertFalse(window.isVisible)
    }
    func testMergingATerminalIntoALonePickerRetainsBothSlotsAndItsLiveSession() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let picker=WorkspacePickerTab(),destination=WsTab(leaf:picker)
        let terminal=TermTab.local(rows:24,cols:80),source=WsTab(leaf:terminal)
        window.appendTransferredTab(destination);window.appendTransferredTab(source)
        source.ws.layoutNow();terminal.startSession()
        let session=try XCTUnwrap(terminal.session),vt=session.vt,view=terminal.term
        let slot=picker.wsLeafId
        XCTAssertTrue(window.mergeTerminalTab(source.id,into:destination.id))
        XCTAssertFalse(window.tabs.contains { $0 === source })
        XCTAssertTrue(window.tabs[window.selTab] === destination)
        XCTAssertTrue(destination.ws.isWorkspace);XCTAssertEqual(destination.ws.paneCount,2)
        XCTAssertTrue(destination.ws.pages[slot] === picker);XCTAssertNil(picker.session)
        XCTAssertTrue(terminal.session === session);XCTAssertEqual(session.vt,vt);XCTAssertTrue(terminal.term === view)
        XCTAssertTrue(session.alive);XCTAssertEqual(destination.title,L("工作区"))
        let command="printf 'HARBOR_%s\\n' SINGLE_PICKER_MERGE\r"
        command.withCString { hb_session_write(session.sess,$0,command.utf8.count) }
        let deadline=Date(timeIntervalSinceNow:3)
        while (terminal.term?.accessibilityValue() as? String)?.contains("HARBOR_SINGLE_PICKER_MERGE") != true && Date()<deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        XCTAssertTrue((terminal.term?.accessibilityValue() as? String)?.contains("HARBOR_SINGLE_PICKER_MERGE") == true)
        XCTAssertFalse(window.isVisible)
    }
}
