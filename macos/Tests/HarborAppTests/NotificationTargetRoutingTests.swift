import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationTargetRoutingTests: AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,NSView) throws -> Void) throws {
        NotifyCenter.shared.clear()
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil)
        defer { window.close();NotifyCenter.shared.clear();ViewEntrance.devReduceMotion=reduce }
        try body(window,try XCTUnwrap(window.contentView))
    }
    private func open(_ root:NSView) throws -> NotifyPanel {
        try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="bell" }).performClick(nil)
        root.layoutSubtreeIfNeeded()
        return try XCTUnwrap(root.subviews.compactMap { $0 as? NotifyPanel }.first)
    }
    private func press(_ panel:NotifyPanel) throws {
        try XCTUnwrap(all(panel).compactMap { $0 as? NotifRow }.first).performClick(nil)
    }
    func testClosedTabNotificationMarksReadAndRetainsTheOpenPanelAndSelectedTab() throws {
        try fixture { window,root in
            let removed=WsTab(leaf:TermTab(title:"Retired fixture",view:NSView()))
            window.appendTransferredTab(removed)
            let id=NotifyCenter.shared.post(kind:"info",title:"Retired session notice",body:"Message body",targetID:removed.id)
            window.select(0);window.closeTab(id:removed.id)
            XCTAssertFalse(window.tabs.contains { $0.id==removed.id })
            let selected=window.tabs[window.selTab].id, tabs=window.tabs.map(\.id)
            let panel=try open(root);try press(panel)
            XCTAssertTrue(panel.superview === root,"A missing target must rerender the read state rather than dismissing the panel")
            XCTAssertEqual(window.tabs[window.selTab].id,selected)
            XCTAssertEqual(window.tabs.map(\.id),tabs)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id==id }?.unread,false)
            XCTAssertEqual(all(panel).compactMap { $0 as? NotifRow }.count,1)
        }
    }
    func testClosedWorkspaceLeafDoesNotNavigateToItsSurvivingContainer() throws {
        try fixture { window,root in
            let first=TermTab(title:"Retained fixture",view:NSView()), removed=TermTab(title:"Retired fixture",view:NSView())
            let source=WsTab(leaves:[first,removed]);window.appendTransferredTab(source)
            let id=NotifyCenter.shared.post(kind:"ok",title:"Retired leaf notice",body:"Message body",targetID:removed.id)
            XCTAssertTrue(source.ws.closeLeaf(removed.wsLeafId))
            window.select(0)
            let selected=window.tabs[window.selTab].id, focus=source.ws.focusedLeaf?.wsLeafId
            let panel=try open(root);try press(panel)
            XCTAssertTrue(panel.superview === root)
            XCTAssertEqual(window.tabs[window.selTab].id,selected)
            XCTAssertEqual(source.ws.focusedLeaf?.wsLeafId,focus)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id==id }?.unread,false)
        }
    }
    func testNoTargetNotificationStillMarksReadAndKeepsThePanel() throws {
        try fixture { window,root in
            let id=NotifyCenter.shared.post(kind:"info",title:"Informational notice",body:"Message body",targetID:nil)
            let selected=window.tabs[window.selTab].id
            let panel=try open(root);try press(panel)
            XCTAssertTrue(panel.superview === root)
            XCTAssertEqual(window.tabs[window.selTab].id,selected)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id==id }?.unread,false)
        }
    }
    func testAnAlreadySelectedLiveTabStillClosesThePanel() throws {
        try fixture { window,root in
            let target=window.tabs[window.selTab].id
            let id=NotifyCenter.shared.post(kind:"ok",title:"Current tab notice",body:"Message body",targetID:target)
            let panel=try open(root);try press(panel)
            XCTAssertNil(panel.superview)
            XCTAssertEqual(window.tabs[window.selTab].id,target)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id==id }?.unread,false)
        }
    }
    func testLiveWorkspaceLeafSelectsItsActualContainerAndFocusedPaneAndClosesThePanel() throws {
        try fixture { window,root in
            let first=TermTab(title:"First fixture",view:NSView()), target=TermTab(title:"Target fixture",view:NSView())
            let source=WsTab(leaves:[first,target]);window.appendTransferredTab(source);window.select(0)
            let id=NotifyCenter.shared.post(kind:"ok",title:"Live leaf notice",body:"Message body",targetID:target.id)
            let panel=try open(root);try press(panel)
            XCTAssertNil(panel.superview)
            XCTAssertTrue(window.tabs[window.selTab] === source)
            XCTAssertEqual(source.ws.focusedLeaf?.wsLeafId,target.wsLeafId)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id==id }?.unread,false)
        }
    }
}
