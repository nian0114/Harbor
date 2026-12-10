import AppKit
import HarborKit
import UserNotifications
import XCTest
@testable import Harbor

final class NotificationSystemActivationTests:AppControllerTestCase {
    private func fixture(_ run:(App,MainWindow,MainWindow,UNSystemNotifier,NotificationInstanceRouter)throws->Void) throws {
        NotifyCenter.shared.clear()
        let previous = NSApp.delegate, unDelegate = UNUserNotificationCenter.current().delegate
        let app = App(), first = MainWindow(startServices:false)
        first.isReleasedWhenClosed = false; first.alphaValue = 0; app.win = first; NSApp.delegate = app
        let second = app.newSessionWindow(); second.isReleasedWhenClosed = false; second.alphaValue = 0
        let router = NotificationInstanceRouter(), notifier = UNSystemNotifier(router:router)
        defer {
            second.close(); first.close(); NSApp.delegate = previous
            UNUserNotificationCenter.current().delegate = unDelegate; NotifyCenter.shared.clear()
        }
        try run(app,first,second,notifier,router)
    }
    func testSystemResponseFindsTheCurrentWindowAndWorkspacePaneAndRestoresIt() throws {
        try fixture { _,first,second,notifier,router in
            let a = TermTab(title:"a",view:NSView()), target = TermTab(title:"target",view:NSView())
            let workspace = WsTab(leaves:[a,target]); first.appendTransferredTab(workspace)
            let id = NotifyCenter.shared.post(kind:"ok",title:"completed",body:"",targetID:target.id)
            let payload = router.register(notification:id,target:target.id)
            let moved = try XCTUnwrap(MainWindow.takeDetachedPaneTab(from:workspace.ws,id:target.wsLeafId))
            second.appendTransferredTab(moved); second.select(0); second.orderOut(nil)
            notifier.handleResponse(payload)
            XCTAssertTrue(second.isVisible); XCTAssertTrue(second.tabs[second.selTab] === moved)
            XCTAssertEqual((moved as? WsTab)?.ws.focusedLeaf?.id,target.id)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id == id }?.unread,false)
            XCTAssertFalse(workspace.notificationTargetIDs.contains(target.id))
        }
    }
    func testResponseDeliveredToAnotherNotifierDoesNotUseItsLocalActivation() throws {
        try fixture { _,first,second,_,source in
            let target = TermTab(title:"target",view:NSView()), workspace = WsTab(leaf:target)
            first.appendTransferredTab(workspace); first.select(0); second.makeKeyAndOrderFront(nil)
            let id = NotifyCenter.shared.post(kind:"ok",title:"completed",body:"",targetID:target.id)
            let payload = source.register(notification:id,target:target.id)
            let receiver = NotificationInstanceRouter(), notifier = UNSystemNotifier(router:receiver)
            receiver.onActivate = { _ in XCTFail("Only the source notifier may activate a notification") }
            let done = expectation(description:"Original notifier resolves its session")
            notifier.handleResponse(payload) { done.fulfill() }
            wait(for:[done],timeout:4)
            XCTAssertTrue(first.tabs[first.selTab] === workspace)
            XCTAssertEqual(NotifyCenter.shared.items.first { $0.id == id }?.unread,false)
            XCTAssertEqual(first.tabs.filter { $0.notificationTargetIDs.contains(target.id) }.count,1)
        }
    }
    func testRetiredAndNumericTargetsNeverCreateATabOrSelectAnotherSession() throws {
        try fixture { _,first,second,notifier,router in
            let targets = [first.tabs[first.selTab].id,second.tabs[second.selTab].id]
            let counts = [first.tabs.count,second.tabs.count]
            let id = NotifyCenter.shared.post(kind:"ok",title:"retired",body:"",targetID:UUID())
            let payload = router.register(notification:id,target:UUID())
            notifier.handleResponse(payload)
            notifier.handleResponse(["tab":"1"])
            XCTAssertEqual([first.tabs.count,second.tabs.count],counts)
            XCTAssertEqual([first.tabs[first.selTab].id,second.tabs[second.selTab].id],targets)
        }
    }
    func testInAppCenterAlsoFindsANotificationOwnedByAnotherWindow() throws {
        try fixture { _,first,second,_,_ in
            let target = TermTab(title:"target",view:NSView()), workspace = WsTab(leaf:target)
            second.appendTransferredTab(workspace); second.select(0); first.makeKeyAndOrderFront(nil)
            NotifyCenter.shared.post(kind:"ok",title:"other window",body:"",targetID:target.id)
            func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
            let root = try XCTUnwrap(first.contentView)
            let bell = try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
            bell.performClick(nil)
            let row = try XCTUnwrap(all(root).compactMap { $0 as? NotifRow }.first)
            row.performClick(nil)
            XCTAssertTrue(second.tabs[second.selTab] === workspace)
        }
    }
}
