import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class MenuSurfaceInputTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testBlankAndDisabledMenuPressesDoNotFocusTheUnderlyingTable() throws {
        let reduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = reduce }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("notes.md"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.isMovableByWindowBackground = false
        window.alphaValue = 0; window.contentView = root; window.orderBack(nil)
        let view = SftpView(frame: root.bounds); root.addSubview(view)
        defer { view.closeMenus(); view.teardown(); window.close() }
        let pane = view.panes[0]
        func settle(_ condition: () -> Bool = { true }) {
            let end = Date(timeIntervalSinceNow: 4)
            repeat { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)); root.layoutSubtreeIfNeeded() } while !condition() && Date() < end
        }
        pane.pick(nil); settle { pane.state == .browse }
        pane.browseTo(directory.path, nav: true); settle { pane.shown.count == 1 }
        let actions = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-actions-0" })
        for kind in ["separator", "padding", "disabled"] {
            actions.performClick(nil); settle()
            let panel = try XCTUnwrap(root.subviews.first { $0.accessibilityIdentifier() == "sftp-menu-0" })
            XCTAssertFalse(window.firstResponder === pane.table)
            let target: NSView
            if kind == "separator" { target = try XCTUnwrap(all(panel).first { $0.bounds.height == 11 && $0.subviews.contains { $0.bounds.height == 1 } }) }
            else if kind == "disabled" { target = try XCTUnwrap(all(panel).first { $0.accessibilityIdentifier() == "sftp-menuitem-0-0" }) }
            else { target = panel }
            let point = kind == "padding" ? NSPoint(x: 2, y: 12) : NSPoint(x: target.bounds.midX, y: target.bounds.midY)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: target.convert(point, to: nil), modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 107, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            }
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            NSApp.postEvent(try event(.leftMouseDown), atStart: true)
            NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(matching: .leftMouseDown, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)))
            while let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(up) }
            XCTAssertFalse(window.firstResponder === pane.table, "\(kind) must not route a menu press into the file table")
            XCTAssertTrue(pane.selItems().isEmpty)
            pane.closeActions(restoreFocus: false)
        }
    }
}
