import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class MenuOcclusionDismissalTests: AppControllerTestCase {
    private final class Cover: NSView {
        var downs = 0, ups = 0
        override func mouseDown(with event: NSEvent) { downs += 1 }
        override func mouseUp(with event: NSEvent) { ups += 1 }
    }
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func settle(_ root: NSView, until condition: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)); root.layoutSubtreeIfNeeded()
        } while !condition() && Date() < end
    }
    private func click(_ point: NSPoint, in window: NSWindow, root: NSView) throws {
        var observed = 0
        let monitor = try XCTUnwrap(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if event.window === window { observed += 1 }
            return event
        })
        defer { NSEvent.removeMonitor(monitor) }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: root.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 106, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: true)
        NSApp.postEvent(try event(.leftMouseDown), atStart: true)
        let down = try XCTUnwrap(NSApp.nextEvent(matching: .leftMouseDown, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true))
        NSApp.sendEvent(down)
        while let pending = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(pending) }
        XCTAssertEqual(observed, 1, "The real AppKit local-monitor path must receive the test press")
    }
    private func fixture(sftp: Bool, _ body: (NSWindow, NSView, NSView, NSButton, () -> Bool) throws -> Void) throws {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = root; window.orderBack(nil)
        let reduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("notes.md"))
        var view: SftpView?
        var calls = 0
        defer {
            VMenu.close(); OperationFeedback.dismissAll(in: window); view?.closeMenus(); view?.teardown(); window.close()
            ViewEntrance.devReduceMotion = reduce; try? FileManager.default.removeItem(at: directory)
        }
        let panel: NSView
        let isOpen: () -> Bool
        if sftp {
            let browser = SftpView(frame: root.bounds); view = browser; root.addSubview(browser)
            let pane = browser.panes[0]; pane.pick(nil); settle(root) { pane.state == .browse }
            pane.browseTo(directory.path, nav: true); settle(root) { pane.shown.count == 1 }
            let actions = try XCTUnwrap(all(browser).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-actions-0" })
            actions.performClick(nil); settle(root)
            panel = try XCTUnwrap(root.subviews.first { $0.accessibilityIdentifier() == "sftp-menu-0" })
            isOpen = { pane.isMenuOpen }
        } else {
            let anchor = NSView(frame: NSRect(x: 400, y: 164, width: 32, height: 32)); root.addSubview(anchor)
            VMenu.show(anchor: anchor, entries: [VMenuEntry("Disabled", enabled: false), VMenuEntry("Action", fire: { calls += 1 })]); settle(root)
            panel = try XCTUnwrap(root.subviews.compactMap { $0 as? VMenuPanel }.first)
            isOpen = { VMenu.isOpen(in: window) }
        }
        let first = try XCTUnwrap(all(panel).compactMap { $0 as? NSButton }.first)
        XCTAssertFalse(first.isEnabled)
        try body(window, root, panel, first, isOpen)
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("notes.md").path))
        if let pane = view?.panes[0] { XCTAssertEqual(pane.state, .browse); XCTAssertEqual(pane.shown.map(\.name), ["notes.md"]) }
    }
    func testClickOnAnOccludingOverlayDismissesBothMenusAndReachesThatOverlay() throws {
        for sftp in [false, true] {
            try fixture(sftp: sftp) { window, root, panel, _, isOpen in
                let cover = Cover(frame: panel.frame)
                WindowOverlay.attach(cover, to: root, order: .notification)
                let point = NSPoint(x: cover.frame.midX, y: cover.frame.midY)
                XCTAssertTrue(root.hitTest(root.convert(point, to: root.superview)) === cover)
                try click(point, in: window, root: root)
                XCTAssertFalse(isOpen(), "A press outside the menu's actual hit subtree must dismiss it even inside its old rectangle")
                XCTAssertEqual(cover.downs, 1); XCTAssertEqual(cover.ups, 1)
            }
        }
    }
    func testTransparentToastHostGapKeepsTheDisabledMenuItemOpen() throws {
        for sftp in [false, true] {
            try fixture(sftp: sftp) { window, root, panel, first, isOpen in
                let toast = SftpToast(text: "Feedback fixture", ttl: 600, reduceMotion: { true })
                OperationFeedback.show(toast, from: panel); settle(root)
                let point = root.convert(NSPoint(x: first.bounds.midX, y: first.bounds.midY), from: first)
                let hit = root.hitTest(root.convert(point, to: root.superview))
                XCTAssertTrue(hit === first || hit?.isDescendant(of: first) == true)
                try click(point, in: window, root: root)
                XCTAssertTrue(isOpen()); XCTAssertEqual(toast.phase, .visible)
            }
        }
    }
}
