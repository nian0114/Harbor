import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WindowOverlayOrderTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func settle(_ root: NSView, until condition: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            root.layoutSubtreeIfNeeded()
        } while !condition() && Date() < end
    }
    private func fixture(_ body: (MainWindow, NSView, NSView, NSButton) throws -> Void) throws {
        let reduce = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        NotifyCenter.shared.clear()
        let window = MainWindow()
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1400, height: 900))
        let root = try XCTUnwrap(window.contentView)
        let anchor = NSView(frame: NSRect(x: 1120, y: root.bounds.maxY - 80, width: 32, height: 32))
        root.addSubview(anchor)
        let bell = try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
        defer {
            Palette.close(in: window, restoreFocus: false); VMenu.close()
            OperationFeedback.dismissAll(in: window)
            window.close(); NotifyCenter.shared.clear()
            ViewEntrance.devReduceMotion = reduce
        }
        for i in 0..<3 { NotifyCenter.shared.post(kind: "info", title: "Notice \(i)", body: "Retained notification body", targetID: nil) }
        try body(window, root, anchor, bell)
    }
    private func panel(_ root: NSView) throws -> NotifyPanel { try XCTUnwrap(root.subviews.compactMap { $0 as? NotifyPanel }.first) }
    private func menu(_ root: NSView) throws -> VMenuPanel { try XCTUnwrap(root.subviews.compactMap { $0 as? VMenuPanel }.first) }
    private func assertAbove(_ upper: NSView, _ lower: NSView, in root: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        let one = try XCTUnwrap(root.subviews.firstIndex(of: upper)), two = try XCTUnwrap(root.subviews.firstIndex(of: lower))
        XCTAssertGreaterThan(one, two, file: file, line: line)
        let overlap = upper.frame.intersection(lower.frame)
        XCTAssertFalse(overlap.isEmpty, file: file, line: line)
        let hit = root.hitTest(NSPoint(x: overlap.midX, y: overlap.midY))
        XCTAssertTrue(hit === upper || hit?.isDescendant(of: upper) == true, file: file, line: line)
    }
    func testNotificationStaysAboveMenusOpenedBeforeOrAfterIt() throws {
        for first in [false, true] {
            try fixture { _, root, anchor, bell in
                var calls = 0
                func openMenu() { VMenu.show(anchor: anchor, entries: [VMenuEntry("Menu fixture", fire: { calls += 1 }), VMenuEntry("Second entry")]) }
                if first { bell.performClick(nil); openMenu() }
                else { openMenu(); bell.performClick(nil) }
                settle(root)
                let notifications = try panel(root), menu = try menu(root)
                try assertAbove(notifications, menu, in: root)
                XCTAssertEqual(NotifyCenter.shared.items.count, 3)
                XCTAssertEqual(NotifyCenter.shared.unread, 3)
                XCTAssertEqual(calls, 0)
            }
        }
    }
    func testToastRemainsAbovePaletteNotificationsAndMenusInBothCreationOrders() throws {
        for toastFirst in [false, true] {
            try fixture { window, root, anchor, bell in
                let toast = SftpToast(text: "Retained feedback", ttl: 600)
                if toastFirst { OperationFeedback.show(toast, from: anchor) }
                VMenu.show(anchor: anchor, entries: [VMenuEntry("Menu fixture"), VMenuEntry("Second entry")])
                Palette.open(in: window)
                let focus = window.firstResponder
                bell.performClick(nil)
                if !toastFirst { OperationFeedback.show(toast, from: anchor) }
                settle(root)
                let notifications = try panel(root), menu = try menu(root)
                let palette = try XCTUnwrap(root.subviews.compactMap { $0 as? Palette }.first)
                let host = try XCTUnwrap(toast.superview)
                XCTAssertGreaterThan(try XCTUnwrap(root.subviews.firstIndex(of: host)), try XCTUnwrap(root.subviews.firstIndex(of: palette)))
                try assertAbove(palette, notifications, in: root)
                // The full-size host must pass through space outside cards.
                let cardPoint = root.convert(NSPoint(x: toast.bounds.midX, y: toast.bounds.midY), from: toast)
                XCTAssertTrue(root.hitTest(cardPoint) === toast)
                XCTAssertNil(host.hitTest(NSPoint(x: 20, y: 200)))
                XCTAssertGreaterThan(try XCTUnwrap(root.subviews.firstIndex(of: notifications)), try XCTUnwrap(root.subviews.firstIndex(of: menu)))
                XCTAssertTrue(window.firstResponder === focus)
                XCTAssertEqual(toast.phase, .visible)
                XCTAssertEqual(NotifyCenter.shared.unread, 3)
            }
        }
    }
    func testRightSftpActionsStayUnderTheOpenNotificationPanel() throws {
        try fixture { window, root, _, bell in
            window.select(1)
            let view = window.sftpTab.sftp, pane = view.panes[1]
            pane.pick(nil); settle(root) { pane.state == .browse }
            XCTAssertEqual(pane.state, .browse)
            bell.performClick(nil)
            let actions = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-actions-1" })
            actions.performClick(nil); settle(root)
            let notifications = try panel(root)
            let menu = try XCTUnwrap(root.subviews.first { $0.accessibilityIdentifier() == "sftp-menu-1" })
            try assertAbove(notifications, menu, in: root)
            XCTAssertEqual(pane.state, .browse)
            XCTAssertTrue(pane.isMenuOpen)
            XCTAssertEqual(NotifyCenter.shared.unread, 3)
        }
    }
}
