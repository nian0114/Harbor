import AppKit
import XCTest
@testable import Harbor

final class NotificationIdentityTests: XCTestCase {
    func testReadIdentitySurvivesPrependingNewItems() {
        let center = NotifyCenter(system: RecordingSystemNotifier())
        let target = UUID()
        let older = center.post(kind: "ok", title: "older", body: "", targetID: target)
        let newer = center.post(kind: "ok", title: "newer", body: "", targetID: UUID())
        center.markRead(older)
        XCTAssertEqual(center.items.first(where: { $0.id == older })?.unread, false)
        XCTAssertEqual(center.items.first(where: { $0.id == newer })?.unread, true)
        XCTAssertEqual(center.items.first(where: { $0.id == older })?.targetID, target)
        XCTAssertEqual(center.unread, 1)
    }

    func testReadOnlyMarksExistingUnreadItemsOnce() {
        let center = NotifyCenter(system: RecordingSystemNotifier())
        var changes = 0
        center.onChange = { changes += 1 }
        let id = center.post(kind: "info", title: "no target", body: "", targetID: nil)
        center.markRead(id)
        center.markRead(id)
        center.markRead(UUID())
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(center.unread, 0)
        XCTAssertNil(center.items[0].targetID)
    }

    func testOldIdentityAfterClearDoesNotReadNewItem() {
        let center = NotifyCenter(system: RecordingSystemNotifier())
        let old = center.post(kind: "ok", title: "same title", body: "", targetID: nil)
        center.clear()
        let current = center.post(kind: "ok", title: "same title", body: "", targetID: nil)
        center.markRead(old)
        XCTAssertNotEqual(old, current)
        XCTAssertEqual(center.unread, 1)
    }

    func testTargetResolvesAfterReorder() {
        let first = TermTab(title: "first", view: NSView())
        let second = TermTab(title: "second", view: NSView())
        XCTAssertEqual(MainWindow.notificationTabIndex(target: first.id, tabs: [first, second]), 0)
        XCTAssertEqual(MainWindow.notificationTabIndex(target: first.id, tabs: [second, first]), 1)
    }

    func testClosedTargetNeverFallsBackToAnotherTab() {
        let removed = TermTab(title: "removed", view: NSView())
        let remaining = TermTab(title: "remaining", view: NSView())
        XCTAssertNil(MainWindow.notificationTabIndex(target: removed.id, tabs: [remaining]))
        XCTAssertNil(MainWindow.notificationTabIndex(target: removed.id, tabs: []))
    }

    func testGroupedLeafIdentityResolvesToItsCurrentContainer() {
        final class Container: TermTab {
            let leaf = UUID()
            override var notificationTargetIDs: [UUID] { [id, leaf] }
        }
        let container = Container(title: "workspace", view: NSView())
        let other = TermTab(title: "other", view: NSView())
        XCTAssertEqual(MainWindow.notificationTabIndex(target: container.leaf,
                                                       tabs: [other, container]), 1)
        XCTAssertNil(MainWindow.notificationTabIndex(target: container.leaf, tabs: [other]))
    }
}
