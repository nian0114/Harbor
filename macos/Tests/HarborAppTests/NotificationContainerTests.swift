import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationContainerTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func settle(_ root: NSView) {
        for _ in 0..<4 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)); root.layoutSubtreeIfNeeded() }
    }
    private func topRect(_ view: NSView, in panel: NSView) -> NSRect {
        let r = panel.convert(view.bounds, from: view)
        return NSRect(x: r.minX, y: panel.bounds.maxY - r.maxY, width: r.width, height: r.height)
    }
    func testNotificationPaddingIncludesTheOnePointPanelBorder() throws {
        let center = NotifyCenter(system: NoopSystemNotifier())
        center.post(kind: "info", title: "Fixture", body: "Retained body", targetID: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let panel = NotifyPanel(center: center); window.contentView!.addSubview(panel)
        panel.frame.size = panel.fittedSize(width: 380, maximumHeight: 480); settle(panel)
        let header = try XCTUnwrap(all(panel).first { $0.accessibilityIdentifier() == "notif-header" })
        let row = try XCTUnwrap(all(panel).compactMap { $0 as? NotifRow }.first)
        for view in [header, row] {
            let rect = topRect(view, in: panel)
            XCTAssertEqual(rect.minX, 9)
            XCTAssertEqual(panel.bounds.maxX - rect.maxX, 9)
            XCTAssertEqual(rect.width, 362)
        }
        XCTAssertEqual(topRect(header, in: panel).minY, 9)
        // The native viewport rounds only the popup's outer height upward.
        let outerRounding = ceil(row.bounds.height) - row.bounds.height
        XCTAssertEqual(panel.bounds.maxY - topRect(row, in: panel).maxY, 9 + outerRounding, accuracy: 0.1)
    }
    func testOverflowScrollsTheHeaderWithTheRowsAndClearingRestoresTheTop() throws {
        let center = NotifyCenter(system: NoopSystemNotifier())
        for index in 0..<15 { center.post(kind: "info", title: "Notice \(index)", body: "Retained body", targetID: nil) }
        let panel = NotifyPanel(center: center)
        panel.frame.size = panel.fittedSize(width: 380, maximumHeight: 480); settle(panel)
        let header = try XCTUnwrap(all(panel).first { $0.accessibilityIdentifier() == "notif-header" })
        let scroll = try XCTUnwrap(all(panel).compactMap { $0 as? NSScrollView }.first)
        XCTAssertTrue(header.enclosingScrollView === scroll)
        let doc = try XCTUnwrap(scroll.documentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, doc.bounds.height - scroll.contentView.bounds.height)))
        scroll.reflectScrolledClipView(scroll.contentView); settle(panel)
        XCTAssertLessThan(topRect(header, in: panel).maxY, 0)
        XCTAssertEqual(center.unread, 15)
        center.clear(); settle(panel)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
        XCTAssertEqual(topRect(header, in: panel).minY, 9)
        XCTAssertLessThan(panel.bounds.height, 180)
    }
    func testOpeningTheRealBellMeasuresWrappedMessageBeforeChoosingPanelHeight() throws {
        NotifyCenter.shared.clear()
        defer { NotifyCenter.shared.clear() }
        NotifyCenter.shared.post(kind: "info", title: String(repeating: "Long notification title ", count: 4),
            body: String(repeating: "Notification wrapping words ", count: 12), targetID: nil)
        let window = MainWindow(); window.isReleasedWhenClosed = false; window.setContentSize(NSSize(width: 1400, height: 900))
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        let bell = try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
        bell.performClick(nil); settle(root)
        let panel = try XCTUnwrap(root.subviews.compactMap { $0 as? NotifyPanel }.first)
        let scroll = try XCTUnwrap(all(panel).compactMap { $0 as? NSScrollView }.first)
        let doc = try XCTUnwrap(scroll.documentView)
        XCTAssertLessThan(panel.bounds.height, 480)
        XCTAssertLessThanOrEqual(doc.bounds.height, scroll.contentView.bounds.height + 0.1,
            "An uncapped panel must fit its final wrapped contents when opened, without another resize")
        let time = try XCTUnwrap(all(panel).first { $0.accessibilityIdentifier() == "notif-row-time" })
        XCTAssertLessThanOrEqual(topRect(time, in: panel).maxY, panel.bounds.height - 9)
    }
}
